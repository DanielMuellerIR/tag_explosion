import Foundation

struct BamDocumentInspector: InspectorProvider {
    static let formatID = "bamdoc"

    static func recognizes(_ data: Data) -> Bool { BamJSON.hasSignature(data) }

    func supports(_ format: DetectedFormat) -> Bool {
        format.kind == .inspector && format.subformat == Self.formatID
    }

    func open(_ source: InspectorSource, format: DetectedFormat,
              cancellation: ExternalToolRunner.Cancellation?) throws -> InspectorContents {
        let data = try source.bytes(upTo: BamJSON.maximumBytes)
        let parsed = try BamJSON.scan(data, cancellation: cancellation)
        let model = Metadata(data: data, version: parsed.version, source: source)
        return try model.inspect(parsed.root, cancellation: cancellation)
    }

    private typealias Value = BamJSON.Value
    private typealias Object = [String: Value]

    private final class Metadata {
        private static let tableRowLimit = 5_000
        private static let extraFieldLimit = 24
        private static let marginsOrder = ["top", "right", "bottom", "left"]
        private static let documentKeys: Set<String> = [
            "fixtureID", "sourceSHA256", "originalArchive", "archiveMembers", "runs", "paragraphs", "references",
            "losses", "expectedPDF", "margins", "firstPageMargins", "recordedTables", "tables", "anchoredImages",
            "referenceImages", "pageBands", "pageBandsAutoFit", "templateState", "firstSectionSettings",
            "followingSections", "firstPageIsRight"
        ]

        let data: Data
        let source: InspectorSource
        var contents: InspectorContents

        init(data: Data, version: String, source: InspectorSource) {
            self.data = data
            self.source = source
            contents = InspectorContents(formatDisplayName: "BAM-Dokument", formatVersion: version)
            if version != "1" {
                contents.warnings.append(InspectorWarning("bamdoc-version", "Diese BAM-Dokumentversion ist neuer oder unbekannt."))
            }
        }

        func inspect(_ root: Object,
                              cancellation: ExternalToolRunner.Cancellation?) throws -> InspectorContents {
            let document = root["document"]?.object ?? [:]
            appendSection("document", "Dokument", fields: [
                InspectorField("Format", "BAM-Dokument", key: "format"),
                InspectorField("Formatversion", contents.formatVersion ?? "", key: "version")
            ] + fields(document, [("fixtureID", "Dokumentkennung"), ("sourceSHA256", "SHA-256 der Quelle")]))
            let template = document["templateState"]?.object
            appendTemplate(template)
            appendLayout(document)
            appendStructure(document)
            try appendMembers(document, cancellation: cancellation)
            try appendValues(root["values"]?.array ?? [], document: document, template: template, cancellation: cancellation)
            try appendExcerpt(document["runs"]?.array ?? [], cancellation: cancellation)
            appendLosses(document["losses"]?.array ?? [])
            appendExtras(root, document: document)
            let backingSource = source
            if ["runs", "pageBands", "tables"].contains(where: { document[$0]?.array?.isEmpty == false }) {
                contents.pagePreview = { cancellation in
                    try BamPagePreview.read(backingSource, cancellation: cancellation)
                }
            }
            if contents.members.first?.item.memberID == "originalArchive" {
                contents.pagePreviewFallbackMember = "originalArchive"
            }
            return contents
        }

        private func text(_ value: Value?, limit: Int = 641) -> String {
            switch value {
            case .string(let token):
                if let string = try? BamJSON.text(token, in: data, upTo: limit) { return string }
                contents.isTruncated = true
                return BamJSON.textPrefix(token, in: data, upTo: limit)
            case .number(let string):
                if string.utf8.count > limit { contents.isTruncated = true }
                return InspectorLimits.clip(string, bytes: limit)
            case .bool(let flag): return flag ? "Ja" : "Nein"
            default: return ""
            }
        }

        private func fields(_ object: Object, _ keysAndLabels: [(String, String)]) -> [InspectorField] {
            keysAndLabels.compactMap { key, label in
                let value = text(object[key])
                return value.isEmpty ? nil : InspectorField(label, value, key: key)
            }
        }

        private func appendSection(_ id: String, _ title: String, fields: [InspectorField],
                                             collapsible: Bool = false) {
            guard !fields.isEmpty else { return }
            contents.sections.append(InspectorSection(id: id, title: title, fields: fields, isCollapsible: collapsible))
        }

        private func appendTable(_ id: String, _ title: String, columns: [String], rows: [[String]]) {
            guard !rows.isEmpty else { return }
            contents.tables.append(InspectorTable(id: id, title: title, columns: columns, rows: rows))
        }

        private func body(_ value: Value?) -> Object? {
            value?.array?.first?.object ?? value?.object
        }

        private func appendTemplate(_ template: Object?) {
            guard let template else { return }
            let origin = template["origin"]?.object ?? [:]
            var details = fields(origin, [("templateKey", "Vorlagenkennung"), ("name", "Vorlagenname"),
                                          ("catalogID", "Katalogkennung"), ("revision", "Revision")])
            details += fields(template, [("appliedAt", "Angewendet am")])
            details += [
                InspectorField("Vorlage eingebettet", body(template["template"]) == nil ? "Nein" : "Ja", key: "template"),
                InspectorField("Vergleichsbasis eingebettet", body(template["baseline"]) == nil ? "Nein" : "Ja",
                               key: "baseline")
            ]
            appendSection("template", "Vorlagenstatus", fields: details)
        }

        private func margins(_ value: Value?) -> String {
            let sides = Self.marginsOrder.map { text(value?[$0]) }
            return sides.allSatisfy(\.isEmpty) ? "" : sides.map { $0.isEmpty ? "–" : $0 }.joined(separator: " / ")
        }

        private func appendLayout(_ document: Object) {
            var details = fields(document["expectedPDF"]?.object ?? [:], [
                ("width", "Blattbreite (pt)"), ("height", "Blatthöhe (pt)"), ("pageCount", "Erwartete PDF-Seiten")
            ])
            details += fields(document, [("pageBandsAutoFit", "Automatische Bandhöhe"), ("firstPageIsRight", "Erste Seite rechts")])
            for (key, label) in [("margins", "Ränder (O/R/U/L, pt)"), ("firstPageMargins", "Ränder der ersten Seite (O/R/U/L, pt)")] {
                let value = margins(document[key])
                if !value.isEmpty { details.append(InspectorField(label, value, key: key)) }
            }
            appendSection("layout", "Seitenlayout", fields: details)

            let sections = document["followingSections"]?.array ?? []
            if document["firstSectionSettings"]?.object != nil || !sections.isEmpty {
                var rows = [sectionRow(id: "s1", orientation: nil, margins: document["margins"],
                                       firstMargins: document["firstPageMargins"], settings: document["firstSectionSettings"])]
                for section in sections.prefix(Self.tableRowLimit - 1) {
                    rows.append(sectionRow(id: text(section["id"]), orientation: section["orientation"],
                                           margins: section["margins"], firstMargins: section["firstPageMargins"],
                                           settings: section["settings"]))
                }
                if sections.count >= Self.tableRowLimit { contents.isTruncated = true }
                appendTable("sections", "Abschnitte", columns: [
                    "Kennung", "Ausrichtung", "Erste Seite abweichend", "Links/rechts abweichend", "Erste Seitenzahl",
                    "Ränder (O/R/U/L, pt)", "Ränder der ersten Seite (O/R/U/L, pt)",
                    "Ränder links (O/R/U/L, pt)", "Ränder rechts (O/R/U/L, pt)"
                ], rows: rows)
            }
            var bands: [[String]] = []
            var bandsOmitted = false
            visitBands(document) { section, _, band in
                guard bands.count < Self.tableRowLimit else { bandsOmitted = true; return }
                bands.append([section, text(band["kind"]), margins(band["margin"]), String(band["runs"]?.array?.count ?? 0)])
            }
            if bandsOmitted { contents.isTruncated = true }
            appendTable("page-bands", "Kopf- und Fußbänder",
                        columns: ["Abschnitt", "Typ", "Ränder (O/R/U/L, pt)", "Textläufe"], rows: bands)
        }

        private func sectionRow(id: String, orientation: Value?, margins normalMargins: Value?,
                                firstMargins: Value?, settings: Value?) -> [String] {
            [id, text(orientation), text(settings?["firstPageDifferent"]), text(settings?["leftRightDifferent"]),
             text(settings?["pageNumberStart"]), margins(normalMargins), margins(firstMargins),
             margins(settings?["leftPageMargins"]), margins(settings?["rightPageMargins"])]
        }

        private func visitBands(_ document: Object, _ visit: (String, String, Value) throws -> Void) rethrows {
            for (index, band) in (document["pageBands"]?.array ?? []).enumerated() {
                try visit("s1", "pageBands/\(index)", band)
            }
            for (sectionIndex, section) in (document["followingSections"]?.array ?? []).enumerated() {
                let id = text(section["id"])
                for (bandIndex, band) in (section["pageBands"]?.array ?? []).enumerated() {
                    try visit(id, "followingSections/\(sectionIndex)/pageBands/\(bandIndex)", band)
                }
            }
        }

        private func visitRuns(_ document: Object, _ visit: (String, Value) throws -> Void) rethrows {
            for (index, run) in (document["runs"]?.array ?? []).enumerated() {
                try visit("runs/\(index)", run)
            }
            for (tableIndex, table) in (document["tables"]?.array ?? []).enumerated() {
                for (rowIndex, row) in (table["rows"]?.array ?? []).enumerated() {
                    for (cellIndex, cell) in (row["cells"]?.array ?? []).enumerated() {
                        for key in ["runs", "computedRuns"] {
                            for (runIndex, run) in (cell[key]?.array ?? []).enumerated() {
                                try visit("tables/\(tableIndex)/rows/\(rowIndex)/cells/\(cellIndex)/\(key)/\(runIndex)", run)
                            }
                        }
                    }
                }
            }
            try visitBands(document) { _, path, band in
                for (index, run) in (band["runs"]?.array ?? []).enumerated() {
                    try visit("\(path)/runs/\(index)", run)
                }
            }
        }

        private func appendStructure(_ document: Object) {
            // Dem Dokumentkopf entsprechen Textläufe des Haupttexts. Bänder
            // und Tabellen weisen ihre eigenen Inhalte separat aus.
            let counts = [
                ("paragraphs", "Absätze"), ("runs", "Textläufe"), ("tables", "Tabellen"),
                ("anchoredImages", "Verankerte Bilder"), ("referenceImages", "Referenzbilder"),
                ("archiveMembers", "Archivmitglieder"), ("losses", "Konvertierungsverluste"),
                ("recordedTables", "Aufgezeichnete Tabellen")
            ]
            appendSection("structure", "Dokumentstruktur", fields: counts.map { key, label in
                let value = document[key]
                return InspectorField(label, String(value?.array?.count ?? value?.object?.count ?? 0), key: key)
            })
        }

        private func appendMembers(_ document: Object,
                                            cancellation: ExternalToolRunner.Cancellation?) throws {
            if let archive = document["originalArchive"]?.string, archive.decodedUTF8Bytes > 0 {
                let format = DetectedFormat(kind: .inspector, subformat: FourDWriteProInspector.formatID,
                                            detectionSource: .extensionMatch, hasExtensionMismatch: false)
                appendMember("originalArchive", "originalArchive.4wp", token: archive, format: format,
                             mime: "application/zip")
            }

            for key in ["anchoredImages", "archiveMembers"] {
                let items = document[key]?.array ?? []
                for (index, item) in items.enumerated() {
                    try check(cancellation)
                    let path = text(item[key == "archiveMembers" ? "path" : "assetPath"])
                    appendImageOrFile("\(key)/\(index)", path: path, token: item["data"]?.string,
                                      declaredImage: key == "anchoredImages")
                    if contents.members.count == InspectorLimits.maximumMembers {
                        if index + 1 < items.count { contents.isTruncated = true }
                        break
                    }
                }
            }
            if let references = document["referenceImages"]?.object {
                for (index, key) in references.keys.sorted().enumerated() {
                    try check(cancellation)
                    let entry = references[key]
                    let path = text(entry?["assetPath"])
                    appendImageOrFile("referenceImages/\(key)", path: path, token: entry?["data"]?.string,
                                      declaredImage: true)
                    if contents.members.count == InspectorLimits.maximumMembers {
                        if index + 1 < references.count { contents.isTruncated = true }
                        break
                    }
                }
            }
            let remaining = InspectorLimits.maximumMembers - contents.members.count
            var attachments: [(String, String, BamJSON.StringToken)] = []
            try visitRuns(document) { path, run in
                try check(cancellation)
                guard attachments.count <= remaining, let token = run["attachment"]?["data"]?.string,
                      token.decodedUTF8Bytes > 0 else { return }
                attachments.append(("\(path)/attachment", text(run["attachment"]?["assetPath"]), token))
            }
            for (id, path, token) in attachments {
                appendImageOrFile(id, path: path, token: token, declaredImage: true)
            }
        }

        private func check(_ cancellation: ExternalToolRunner.Cancellation?) throws {
            try Task.checkCancellation()
            try cancellation?.check()
        }

        private func appendImageOrFile(_ id: String, path: String, token: BamJSON.StringToken?,
                                               declaredImage: Bool) {
            guard let token, token.decodedUTF8Bytes > 0 else { return }
            let name = path.isEmpty ? id : path
            let mime: String?
            switch (path as NSString).pathExtension.lowercased() {
            case "jpg", "jpeg": mime = "image/jpeg"
            case "png": mime = "image/png"
            case "gif": mime = "image/gif"
            case "webp": mime = "image/webp"
            case "bmp": mime = "image/bmp"
            case "svg": mime = "image/svg+xml"
            default: mime = nil
            }
            let format = mime != nil || declaredImage
                ? DetectedFormat(kind: .image, subformat: mime.map { String($0.dropFirst(6)) } ?? "image",
                                 detectionSource: .contentSniff, hasExtensionMismatch: false)
                : nil
            appendMember(id, name, token: token, format: format, mime: mime)
        }

        private func appendMember(_ id: String, _ name: String, token: BamJSON.StringToken,
                                          format: DetectedFormat?, mime: String?) {
            guard id.utf8.count <= 1024, contents.members.count < InspectorLimits.maximumMembers else {
                contents.isTruncated = true
                return
            }
            let item = InspectorEmbeddedItem(memberID: id, displayName: name, formatID: format?.subformat,
                                             byteSize: token.estimatedBase64Bytes, mimeType: mime,
                                             canDrillDown: format != nil)
            let backingSource = source
            contents.members.append(InspectorMember(item: item, format: format) { limit, cancellation in
                try BamJSON.decodeBase64(token, from: backingSource, upTo: limit, cancellation: cancellation)
            })
        }

        private func appendValues(_ recorded: [Value], document: Object, template: Object?,
                                           cancellation: ExternalToolRunner.Cancellation?) throws {
            var references: [String: Value] = [:]
            var order: [String] = []
            var capped = false
            func collect(_ reference: Value) {
                guard let token = reference["id"]?.string, token.decodedUTF8Bytes <= 1024 else { return }
                let id = text(reference["id"], limit: 1024)
                guard !id.isEmpty, references[id] == nil else { return }
                guard references.count < Self.tableRowLimit else {
                    capped = true
                    return
                }
                references[id] = reference
                order.append(id)
            }
            for body in [document, body(template?["template"]), body(template?["baseline"])].compactMap({ $0 }) {
                for reference in body["references"]?.array ?? [] {
                    try check(cancellation)
                    collect(reference)
                }
                try visitRuns(body) { _, run in
                    try check(cancellation)
                    if let reference = run["reference"] { collect(reference) }
                }
            }

            var rows: [[String]] = []
            var recordedIDs = Set<String>()
            for entry in recorded.prefix(Self.tableRowLimit) {
                try check(cancellation)
                let id = text(entry["referenceID"], limit: 1024)
                if !id.isEmpty { recordedIDs.insert(id) }
                rows.append(valueRow(id, reference: references[id], recorded: entry))
            }
            for id in order where !recordedIDs.contains(id) {
                guard rows.count < Self.tableRowLimit else { capped = true; break }
                rows.append(valueRow(id, reference: references[id], recorded: nil))
            }
            if capped || recorded.count > Self.tableRowLimit { contents.isTruncated = true }
            appendTable("values", "Referenzen und aufgezeichnete Werte",
                        columns: ["Referenzkennung", "Ausdruck", "Modus", "Werttyp", "Aufgezeichneter Wert",
                                  "Herkunft des Werts", "Herkunft der Referenz"], rows: rows)
        }

        private func valueRow(_ id: String, reference: Value?, recorded: Value?) -> [String] {
            [id, text(reference?["source"]), text(reference?["mode"]), text(reference?["valueType"]),
             text(recorded?["value"]), text(recorded?["provenance"]), text(reference?["provenance"])]
        }

        private func appendLosses(_ losses: [Value]) {
            if losses.count > Self.tableRowLimit { contents.isTruncated = true }
            appendTable("losses", "Konvertierungsverluste", columns: ["Pfad", "Merkmal", "Grund"],
                        rows: losses.prefix(Self.tableRowLimit).map {
                [text($0["path"]), text($0["feature"]), text($0["reason"])]
            })
        }

        private func appendExcerpt(_ runs: [Value],
                                            cancellation: ExternalToolRunner.Cancellation?) throws {
            var text = ""
            var remainingBytes = InspectorLimits.maximumTextCharacters * 4
            var truncated = false
            for run in runs {
                try check(cancellation)
                guard let token = run["text"]?.string, token.decodedUTF8Bytes > 0 else { continue }
                if token.decodedUTF8Bytes > remainingBytes {
                    text += BamJSON.textPrefix(token, in: data, upTo: remainingBytes)
                    truncated = true
                    break
                }
                text += try BamJSON.text(token, in: data, upTo: remainingBytes)
                remainingBytes -= token.decodedUTF8Bytes
            }
            let preview = String(text.prefix(InspectorLimits.maximumTextCharacters))
            if truncated || preview.count < text.count { contents.isTruncated = true }
            if !preview.isEmpty {
                contents.textPreviews.append(InspectorTextPreview(id: "excerpt", title: "Textauszug", text: preview,
                    totalCharacters: text.count, isTruncated: truncated || preview.count < text.count))
            }
        }

        private func appendExtras(_ root: Object, document: Object) {
            let atRoot = root.keys.filter { !["format", "version", "document", "values"].contains($0) }.sorted()
            let inDocument = document.keys.filter { !Self.documentKeys.contains($0) }.sorted()
            let extras = atRoot.map { ($0, root[$0]) }
                + inDocument.map { ("document.\($0)", document[$0]) }
            if extras.count > Self.extraFieldLimit { contents.isTruncated = true }
            appendSection("additional-fields", "Zusatzfelder", fields: extras.prefix(Self.extraFieldLimit).map { key, value in
                InspectorField(key, compact(value, depth: 0), key: key)
            }, collapsible: true)
        }

        private func compact(_ value: Value?, depth: Int) -> String {
            switch value {
            case .object(let object):
                if depth >= 2, !object.isEmpty {
                    contents.isTruncated = true
                    return "{…}"
                }
                let entries = object.keys.sorted().prefix(4).map { key in
                    if key.utf8.count > 48 { contents.isTruncated = true }
                    return "\(InspectorLimits.clip(key, bytes: 48)): \(compact(object[key], depth: depth + 1))"
                }
                if object.count > entries.count { contents.isTruncated = true }
                return "{" + entries.joined(separator: ", ") + (object.count > entries.count ? ", …}" : "}")
            case .array(let array):
                if depth >= 2, !array.isEmpty {
                    contents.isTruncated = true
                    return "[…]"
                }
                let entries = array.prefix(4).map { compact($0, depth: depth + 1) }
                if array.count > entries.count { contents.isTruncated = true }
                return "[" + entries.joined(separator: ", ") + (array.count > entries.count ? ", …]" : "]")
            case .null, nil: return "null"
            default: return text(value, limit: 160)
            }
        }
    }
}
