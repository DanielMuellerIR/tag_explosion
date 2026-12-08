import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

enum FourDWriteProXHTML {
    private static let xhtmlURI = "http://www.w3.org/1999/xhtml"
    private static let writeProURI = "http://www.4D.com"
    static let byteLimit = 8 * 1024 * 1024

    enum Signature: Equatable {
        case writePro, other, incomplete
    }

    static func hasSignature(_ data: Data) -> Bool { signature(data, requiresNamespace: false) == .writePro }

    static func looseSignature(_ data: Data) -> Signature { signature(data, requiresNamespace: true) }

    private static func signature(_ data: Data, requiresNamespace: Bool) -> Signature {
        guard data.count <= byteLimit else { return .other }
        let xml = String(decoding: data, as: UTF8.self)
        guard let safeEnd = safeDeclarationPrefixEnd(xml) else { return .other }
        let prefix = safeEnd == xml.endIndex ? data : Data(xml[..<safeEnd].utf8)
        let reader = Reader(signatureOnly: true, cancellation: nil, requiresNamespace: requiresNamespace)
        _ = parse(prefix, reader: reader)
        if reader.failure == nil, reader.recognized { return .writePro }
        return reader.sawRoot ? .other : .incomplete
    }

    static func inspect(_ data: Data, cancellation: ExternalToolRunner.Cancellation?,
                        requiresNamespace: Bool = false) throws -> InspectorContents {
        let reader = Reader(signatureOnly: false, cancellation: cancellation, requiresNamespace: requiresNamespace)
        try read(data, into: reader)
        return try reader.contents()
    }

    static func pagePreview(_ data: Data, cancellation: ExternalToolRunner.Cancellation?,
                            requiresNamespace: Bool = false) throws -> InspectorPagePreview {
        let pages = PageBuilder()
        let reader = Reader(signatureOnly: false, cancellation: cancellation,
                            requiresNamespace: requiresNamespace, pageBuilder: pages)
        try read(data, into: reader)
        return pages.result()
    }

    private static func read(_ data: Data, into reader: Reader) throws {
        try Task.checkCancellation()
        try reader.cancellation?.check()
        guard data.count <= byteLimit else { throw InspectorError.limitExceeded }
        guard let xml = String(data: data, encoding: .utf8), safeDeclarationPrefixEnd(xml) == xml.endIndex else {
            throw InspectorError.unsupportedFormat
        }
        let complete = parse(data, reader: reader)
        if let failure = reader.failure { throw failure }
        guard complete, reader.recognized else { throw InspectorError.unsupportedFormat }
        try reader.cancellation?.check()
        try Task.checkCancellation()
    }

    private static func parse(_ data: Data, reader: Reader) -> Bool {
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldReportNamespacePrefixes = true
        parser.externalEntityResolvingPolicy = .never
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        return parser.parse() && parser.parserError == nil
    }

    // Unvollständige Deklarationen nicht an XMLParser übergeben. Die Probe
    // kann einen davor liegenden Wurzelstart trotzdem auswerten.
    private static func safeDeclarationPrefixEnd(_ xml: String) -> String.Index? {
        guard !xml.utf8.contains(0) else { return nil }
        var rest = xml[...]
        if rest.first == "\u{FEFF}" { rest.removeFirst() }
        if rest.hasPrefix("<?xml"), rest.dropFirst(5).first?.isWhitespace == true {
            guard let end = rest.range(of: "?>") else { return rest.startIndex }
            let declaration = rest[..<end.lowerBound]
            if declaration.contains("encoding"),
               declaration.range(of: #"\bencoding\s*=\s*(?:"[Uu][Tt][Ff]-8"|'[Uu][Tt][Ff]-8')"#,
                                 options: .regularExpression) == nil { return nil }
        }
        while let start = rest.range(of: "<[!?]", options: .regularExpression) {
            rest = rest[start.lowerBound...]
            let terminator: String
            if rest.hasPrefix("<!--") {
                rest = rest.dropFirst(4)
                terminator = "-->"
            } else if rest.hasPrefix("<![CDATA[") {
                rest = rest.dropFirst(9)
                terminator = "]]>"
            } else if rest.hasPrefix("<?") {
                rest = rest.dropFirst(2)
                terminator = "?>"
            } else {
                guard let end = rest.firstIndex(of: ">") else { return start.lowerBound }
                guard rest[...end].range(of: #"^<!DOCTYPE[ \t\r\n]+html[ \t\r\n]*>$"#,
                                         options: .regularExpression) != nil else { return nil }
                rest = rest[rest.index(after: end)...]
                continue
            }
            guard let end = rest.range(of: terminator) else { return start.lowerBound }
            rest = rest[end.upperBound...]
        }
        return xml.endIndex
    }

    private enum Place: String {
        case body = "Rumpf"
        case firstHeader = "Kopfzeile der ersten Seite"
        case header = "Kopfzeile der Folgeseiten"
        case firstFooter = "Fußzeile der ersten Seite"
        case footer = "Fußzeile der Folgeseiten"

        var bandFields: [(String, String)] {
            switch self {
            case .body: []
            case .firstHeader: [("margin", "Kopfband der ersten Seite"), ("height", "Höhe des Kopfbandes der ersten Seite")]
            case .header: [("margin", "Kopfband der Folgeseiten"), ("height", "Höhe des Kopfbandes der Folgeseiten")]
            case .firstFooter: [("margin", "Fußband der ersten Seite"), ("height", "Höhe des Fußbandes der ersten Seite")]
            case .footer: [("margin", "Fußband der Folgeseiten"), ("height", "Höhe des Fußbandes der Folgeseiten")]
            }
        }
    }

    private struct SectionClass {
        let number: Int
        let first: Bool
        let place: Place

        init?(_ name: String) {
            guard name.hasPrefix("section") else { return nil }
            let suffix = name.dropFirst("section".count)
            let digits = suffix.prefix(while: { $0.isASCII && $0.isNumber })
            guard let number = Int(digits) else { return nil }
            let variant = suffix.dropFirst(digits.count)
            self.number = number
            self.first = variant.hasPrefix("First")
            switch variant {
            case "", "First": place = .body
            case "FirstHeader": place = .firstHeader
            case "Header": place = .header
            case "FirstFooter": place = .firstFooter
            case "Footer": place = .footer
            default: return nil
            }
        }
    }

    private struct Frame {
        let isXHTML: Bool
        let inBody: Bool
        let showsText: Bool
        let place: Place
        let previewSection: Int?
        let table: Int?
        let capture: String?
    }

    private struct Table {
        let id: String?
        let classes: [String]
        let place: Place
        let source: String?
        let identifier: String

        init(id: String?, classes: [String], place: Place, source: String?) {
            self.id = id.map { "#" + $0 }
            self.classes = classes.map { "." + $0 }
            self.place = place
            self.source = source.map(CSS.unquote)
            let label = (self.id ?? "") + self.classes.joined()
            identifier = label.isEmpty ? "table" : label
        }
    }

    private struct Reference {
        let value: String
        let place: Place
        let table: Int?
    }

    private final class Reader: NSObject, XMLParserDelegate {
        let signatureOnly: Bool
        let pageBuilder: PageBuilder?
        let cancellation: ExternalToolRunner.Cancellation?
        private let requiresNamespace: Bool
        var failure: (any Error)?
        var recognized = false
        private(set) var sawRoot = false
        private var declaresWritePro = false
        private var stack: [Frame] = []
        private var nodes = 0
        private var metadata: [InspectorField] = []
        private var captured = ""
        private var styleBlocks: [String] = []
        private var cssBytes = 0
        private var preview = ""
        private var previewCharacters = 0
        private var pendingSpace = false
        private var pendingBreak = false
        private var counts: [String: Int] = [:]
        private var sections = Set<Int>()
        private var fonts = Set<String>()
        private var tables: [Table] = []
        private var references: [Reference] = []
        private var inlineLayout: [String: [String: String]] = [:]
        private var inlineVersion: String?
        private var imageReferences: [[String]] = []
        private var omittedImageReference = false

        init(signatureOnly: Bool, cancellation: ExternalToolRunner.Cancellation?,
             requiresNamespace: Bool = false, pageBuilder: PageBuilder? = nil) {
            self.signatureOnly = signatureOnly
            self.pageBuilder = pageBuilder
            self.cancellation = cancellation
            self.requiresNamespace = requiresNamespace
        }

        func parser(_ parser: XMLParser, didStartMappingPrefix prefix: String, toURI namespaceURI: String) {
            if stack.isEmpty, namespaceURI == writeProURI { declaresWritePro = true }
        }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String]) {
            nodes += 1
            guard nodes <= 100_000, stack.count < 128 else {
                fail(parser, InspectorError.limitExceeded)
                return
            }
            do {
                try Task.checkCancellation()
                try cancellation?.check()
            } catch {
                fail(parser, error)
                return
            }
            let isXHTML = namespaceURI == xhtmlURI
            if stack.isEmpty {
                sawRoot = true
                guard isXHTML, name == "html", !requiresNamespace || declaresWritePro else {
                    fail(parser, InspectorError.unsupportedFormat)
                    return
                }
                recognized = declaresWritePro
                if recognized, signatureOnly {
                    parser.abortParsing()
                    return
                }
                if !signatureOnly, pageBuilder == nil { appendHeadAttributes(attributes) }
            }
            let parent = stack.last
            let capture: String?
            if isXHTML, stack.count == 2, parent?.capture == "head", (name == "style" || (name == "title" && pageBuilder == nil)) {
                captured = ""
                capture = name
            } else if isXHTML, stack.count == 1, name == "head" {
                capture = name
                if !signatureOnly, pageBuilder == nil { appendHeadAttributes(attributes) }
            } else {
                capture = nil
            }

            if isXHTML, name == "meta", stack.count == 2, parent?.capture == "head", !signatureOnly, pageBuilder == nil,
               let key = attributes["name"] ?? attributes["property"], let value = attributes["content"] {
                appendMetadata(key, value: value)
            }

            let inBody = parent?.inBody == true || (isXHTML && stack.count == 1 && name == "body")
            var place = parent?.place ?? .body
            var table = parent?.table
            var previewSection = parent?.previewSection
            let showsText = isXHTML && parent?.showsText != false && name != "script" && name != "style"
                && (pageBuilder == nil || !PageBuilder.hiddenElements.contains(name))
            if isXHTML, inBody, !signatureOnly, pageBuilder == nil || showsText {
                let classAttribute = attributes["class"] ?? ""
                guard classAttribute.utf8.count <= 4_096, (attributes["id"]?.utf8.count ?? 0) <= 1_024 else {
                    fail(parser, InspectorError.limitExceeded)
                    return
                }
                let classes = classAttribute.split(whereSeparator: \.isWhitespace).map(String.init)
                let style = attributes["style"].map(CSS.declarations) ?? [:]
                if let pageBuilder {
                    let marker = name == "div" ? classes.lazy.compactMap(SectionClass.init).first : nil
                    if let marker {
                        previewSection = marker.number
                        if marker.place != .body { place = marker.place }
                    }
                    pageBuilder.start(name, depth: stack.count, place: place, section: previewSection,
                                      marker: marker, classes: classes, attributes: attributes, inline: style)
                } else {
                    if name == "div" {
                        for className in classes {
                            guard let section = SectionClass(className) else { continue }
                            sections.insert(section.number)
                            if section.place != .body { place = section.place }
                            if !style.isEmpty { mergeLayout(style, selector: "div." + className) }
                        }
                    } else if name == "body" {
                        inlineVersion = CSS.version(style)
                        mergeLayout(style, selector: "body")
                    }
                    collectFonts(style)
                    switch name {
                    case "p": counts["Absätze", default: 0] += 1
                    case "table":
                        counts["Tabellen", default: 0] += 1
                        table = tables.count
                        tables.append(Table(id: attributes["id"], classes: classes, place: place, source: style["-d4-ref"]))
                    case "a":
                        if attributes["name"] != nil || attributes["id"] != nil { counts["Lesezeichen", default: 0] += 1 }
                        if attributes["href"] != nil { counts["Links", default: 0] += 1 }
                    case "img" where requiresNamespace && showsText:
                        appendImageReference(attributes)
                    default: break
                    }
                    if name != "table", let reference = style["-d4-ref"] {
                        references.append(Reference(value: CSS.unquote(reference), place: place, table: table))
                    }
                    if Self.blockElements.contains(name) { pendingBreak = true }
                }
            }
            stack.append(Frame(isXHTML: isXHTML, inBody: inBody, showsText: showsText, place: place,
                               previewSection: previewSection, table: table, capture: capture))
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            guard let frame = stack.popLast() else { return }
            if frame.capture == "style" {
                if let pageBuilder {
                    if pageBuilder.addStyles(captured) { recognized = true }
                } else if signatureOnly {
                    if CSS.rules(captured).contains(where: { CSS.version($0.declarations) != nil }) {
                        recognized = true
                        parser.abortParsing()
                    }
                } else {
                    if !recognized {
                        recognized = CSS.rules(captured).contains { CSS.version($0.declarations) != nil }
                    }
                    styleBlocks.append(captured)
                }
                captured = ""
            } else if frame.capture == "title", !signatureOnly {
                appendMetadata("title", value: captured)
                captured = ""
            }
            if let pageBuilder {
                if frame.inBody, frame.showsText {
                    pageBuilder.end(name, depth: stack.count, place: frame.place, section: frame.previewSection)
                }
            } else if frame.inBody, frame.isXHTML {
                if Self.blockElements.contains(name) { pendingBreak = true }
                if name == "td" || name == "th" { pendingSpace = true }
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            appendText(string, parser: parser)
        }

        func parser(_ parser: XMLParser, foundCDATA data: Data) {
            appendText(String(decoding: data, as: UTF8.self), parser: parser)
        }

        func parser(_ parser: XMLParser, resolveExternalEntityName name: String, systemID: String?) -> Data? {
            fail(parser, InspectorError.unsupportedFormat)
            return nil
        }

        private func fail(_ parser: XMLParser, _ error: any Error) {
            failure = error
            parser.abortParsing()
        }

        private static let blockElements: Set<String> = [
            "p", "div", "br", "li", "tr", "h1", "h2", "h3", "h4", "h5", "h6", "blockquote", "pre"
        ]

        private func appendText(_ string: String, parser: XMLParser) {
            guard let frame = stack.last else { return }
            if frame.capture == "style" || frame.capture == "title" {
                cssBytes += string.utf8.count
                guard cssBytes <= 2 * 1024 * 1024 else {
                    fail(parser, InspectorError.limitExceeded)
                    return
                }
                captured.append(string)
            } else if !signatureOnly, frame.inBody, frame.showsText {
                if let pageBuilder {
                    pageBuilder.appendText(string, place: frame.place, section: frame.previewSection)
                    return
                }
                for character in string {
                    if character.isWhitespace {
                        pendingSpace = true
                        continue
                    }
                    if previewCharacters > 0, pendingBreak || pendingSpace {
                        appendPreview(pendingBreak ? "\n" : " ")
                    }
                    pendingBreak = false
                    pendingSpace = false
                    appendPreview(character)
                }
            }
        }

        private func appendPreview(_ character: Character) {
            if previewCharacters < InspectorLimits.maximumTextCharacters {
                preview.append(character)
            }
            previewCharacters += 1
        }

        private func appendHeadAttributes(_ attributes: [String: String]) {
            for (key, value) in attributes.sorted(by: { $0.key < $1.key })
            where key != "xmlns" && !key.hasPrefix("xmlns:") {
                appendMetadata(key, value: value)
            }
        }

        private func appendMetadata(_ key: String, value: String) {
            let name = key.split(separator: ":").last.map(String.init) ?? key
            let labels = [
                "title": "Titel", "author": "Autor", "subject": "Betreff", "company": "Firma",
                "notes": "Notizen", "datetimecreation": "Erstellt", "datetimemodified": "Geändert"
            ]
            let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { return }
            metadata.append(InspectorField(labels[name.lowercased()] ?? key, value, key: key))
        }

        private func appendImageReference(_ attributes: [String: String]) {
            guard let source = attributes["src"], !source.isEmpty else { return }
            guard imageReferences.count < InspectorLimits.maximumMembers else {
                omittedImageReference = true
                return
            }
            let beginning = source.utf8.drop(while: { [9, 10, 12, 13, 32].contains($0) }).prefix(5)
            let value = String(decoding: beginning, as: UTF8.self).lowercased() == "data:" ? "data:" : source
            let alt = attributes["alt"] ?? ""
            if value.utf8.count > 640 || alt.utf8.count > 640 { omittedImageReference = true }
            imageReferences.append([InspectorLimits.clip(value, bytes: 640), InspectorLimits.clip(alt, bytes: 640)])
        }

        private func collectFonts(_ style: [String: String]) {
            for key in ["font-family", "-d4-font", "-d4-list-font"] {
                guard let family = style[key] else { continue }
                for name in CSS.split(family, at: [","]).map(CSS.unquote) where !name.isEmpty {
                    fonts.insert(name)
                }
            }
        }

        private func mergeLayout(_ style: [String: String], selector: String) {
            inlineLayout[selector, default: [:]].merge(style) { _, last in last }
        }

        func contents() throws -> InspectorContents {
            var version: String?
            var layout: [String: [String: String]] = [:]
            var tableRules: [String: String] = [:]
            for block in styleBlocks {
                try cancellation?.check()
                try Task.checkCancellation()
                for rule in CSS.rules(block) {
                    version = CSS.version(rule.declarations) ?? version
                    collectFonts(rule.declarations)
                    for selector in rule.selectors {
                        if selector == "body" || Self.sectionSelector(selector) != nil {
                            layout[selector, default: [:]].merge(rule.declarations) { _, last in last }
                        }
                        if let source = rule.declarations["-d4-ref"],
                           selector.hasPrefix("table") || selector.hasPrefix(".") || selector.hasPrefix("#") {
                            tableRules[selector] = CSS.unquote(source)
                        }
                    }
                }
            }
            for (selector, style) in inlineLayout {
                layout[selector, default: [:]].merge(style) { _, last in last }
            }
            var result = InspectorContents(formatDisplayName: "4D Write Pro",
                                           formatVersion: inlineVersion ?? version)
            if !metadata.isEmpty {
                result.sections.append(InspectorSection(id: "metadata", title: "Dokumentmetadaten", fields: metadata))
            }
            let fields = layoutFields(layout)
            if !fields.isEmpty {
                result.sections.append(InspectorSection(id: "layout", title: "Seitenlayout", fields: fields))
            }
            let countLabels = ["Absätze", "Tabellen", "Lesezeichen", "Links"]
            var structure = countLabels.map { InspectorField($0, String(counts[$0, default: 0])) }
            if !fonts.isEmpty { structure.append(InspectorField("Schriften", fonts.sorted().joined(separator: ", "))) }
            result.sections.append(InspectorSection(id: "structure", title: "Struktur", fields: structure))
            let rows = try referenceRows(tableRules)
            if !rows.isEmpty {
                result.tables.append(InspectorTable(id: "expressions", title: "4D-Ausdrücke",
                                                    columns: ["Ausdruck", "Fundort", "Art", "Tabellenkennung"], rows: rows))
            }
            if !imageReferences.isEmpty {
                result.tables.append(InspectorTable(id: "image-references", title: "Bildverweise",
                                                    columns: ["Pfad", "Beschreibung"], rows: imageReferences))
                result.isTruncated = omittedImageReference
            }
            if !preview.isEmpty {
                result.textPreviews = [InspectorTextPreview(id: "text", title: "Textvorschau", text: preview,
                    totalCharacters: previewCharacters, isTruncated: previewCharacters > InspectorLimits.maximumTextCharacters,
                    isCollapsible: true)]
            }
            return result
        }

        private static func sectionSelector(_ selector: String) -> SectionClass? {
            guard selector.hasPrefix("div.") || selector.hasPrefix("."),
                  let name = selector.split(separator: ".").last else { return nil }
            return SectionClass(String(name))
        }

        private func layoutFields(_ layout: [String: [String: String]]) -> [InspectorField] {
            var fields: [InspectorField] = []
            let pageLabels = [
                ("-d4-page-width", "Blattbreite"), ("-d4-page-height", "Blatthöhe"),
                ("-d4-page-orientation", "Ausrichtung")
            ]
            let backgroundLabels = [
                ("background-image", "Hintergrundbild"), ("background-size", "Hintergrundbildgröße"),
                ("-d4-hf-autofit", "Kopf-/Fußzeilen-Autofit")
            ]
            for selector in layout.keys.sorted() {
                guard let style = layout[selector] else { continue }
                let section = Self.sectionSelector(selector)
                if let section { sections.insert(section.number) }
                let place = section?.place ?? .body
                let suffix = section.flatMap { $0.number > 1 ? " (\($0.number))" : nil } ?? ""
                var labels = pageLabels + backgroundLabels
                if place == .body {
                    labels.append(("-d4-page-margin", section?.first == true ? "Ränder der ersten Seite" : "Standardränder"))
                } else {
                    labels += place.bandFields
                }
                for (key, label) in labels {
                    guard let value = style[key] else { continue }
                    fields.append(InspectorField(label + suffix, CSS.unquote(value), key: selector + ":" + key))
                }
            }
            if sections.count > 1 { sections.remove(0) }
            if !sections.isEmpty {
                fields.insert(InspectorField("Abschnitte", String(sections.count)), at: 0)
            }
            return fields
        }

        private func referenceRows(_ tableRules: [String: String]) throws -> [[String]] {
            var rows: [[String]] = []
            var matched = Set<String>()
            for (index, table) in tables.enumerated() {
                if index.isMultiple(of: 256) {
                    try Task.checkCancellation()
                    try cancellation?.check()
                }
                var selectors: Set<String> = ["table"]
                for name in table.classes {
                    selectors.formUnion([name, "table" + name])
                    if let id = table.id {
                        selectors.formUnion(["table" + name + id, "table" + id + name, name + id, id + name])
                    }
                }
                if let id = table.id { selectors.formUnion([id, "table" + id]) }
                for selector in selectors.sorted() {
                    guard let source = tableRules[selector] else { continue }
                    matched.insert(selector)
                    rows.append([source, table.place.rawValue, "Tabellen-Datenquelle", table.identifier])
                    guard rows.count <= 100_000 else { throw InspectorError.limitExceeded }
                }
                if let source = table.source {
                    rows.append([source, table.place.rawValue, "Tabellen-Datenquelle", table.identifier])
                }
            }
            for selector in tableRules.keys.sorted() where selector.hasPrefix("table") && !matched.contains(selector) {
                if let source = tableRules[selector] {
                    rows.append([source, "", "Tabellen-Datenquelle", selector])
                }
            }
            for reference in references {
                let table = reference.table.map { tables[$0].identifier } ?? ""
                rows.append([reference.value, reference.place.rawValue, reference.table == nil ? "" : "Tabellenzeile",
                             table])
            }
            return rows
        }
    }

    private final class PageBuilder {
        static let hiddenElements: Set<String> = [
            "iframe", "object", "embed", "img", "link", "meta", "template", "noscript", "svg", "math"
        ]
        private static let paragraphs: Set<String> = [
            "p", "div", "li", "h1", "h2", "h3", "h4", "h5", "h6", "blockquote", "pre"
        ]
        private static let headings: Set<String> = ["h1", "h2", "h3", "h4", "h5", "h6"]
        private static let pageProperties = [
            "-d4-page-width", "-d4-page-height", "-d4-page-orientation", "-d4-page-margin"
        ]

        private struct Draft {
            let section: Int
            let first: Bool
            var blocks: [InspectorPagePreview.Block] = []
        }

        private struct Text {
            var value = ""
            var bytes = 0
            var separator = ""
            var full = false

            mutating func add(_ source: String, limit: Int, remaining: inout Int) -> Bool {
                for scalar in source.unicodeScalars {
                    if scalar.properties.isWhitespace {
                        if !value.isEmpty, separator.isEmpty { separator = " " }
                        continue
                    }
                    let needed = separator.utf8.count + scalar.utf8.count
                    guard !full, needed <= remaining, bytes + needed <= limit else {
                        full = true
                        return false
                    }
                    value.append(separator)
                    value.unicodeScalars.append(scalar)
                    separator = ""
                    bytes += needed
                    remaining -= needed
                }
                return true
            }

            mutating func newline() {
                if !value.isEmpty { separator = "\n" }
            }
        }

        private struct TableDraft {
            let depth: Int
            var rows: [[String]] = []
            var row: [String]?
            var rowDepth: Int?
            var cell: Text?
            var cellDepth: Int?
            var column = 0
            var occupiedUntil = Array(repeating: 0, count: InspectorPagePreview.maximumColumns)
            var ignoredDepth: Int?

            mutating func beginCell(columnSpan: Int, rowSpan: Int, available: Int) -> (used: Int, clipped: Bool) {
                guard let count = row?.count else { return (0, false) }
                let limit = min(occupiedUntil.count, count + available)
                guard count < limit, let start = (count..<limit).first(where: { occupiedUntil[$0] <= rows.count })
                else { return (0, true) }
                let freeEnd = (start..<limit).first(where: { occupiedUntil[$0] > rows.count }) ?? limit
                let width = min(columnSpan, freeEnd - start)
                let end = start + width
                let rowLimit = InspectorPagePreview.maximumRows
                let until = rowSpan == 0 ? rowLimit : rows.count + min(rowSpan, rowLimit - rows.count)
                for position in start..<end { occupiedUntil[position] = until }
                row?.append(contentsOf: repeatElement("", count: end - count))
                column = start
                cell = Text()
                return (end - count, width < columnSpan)
            }

            mutating func finishCell() {
                if let cell, row?.indices.contains(column) == true { row?[column] = cell.value }
                cell = nil
                cellDepth = nil
            }

            mutating func finishRow(available: Int) -> (used: Int, clipped: Bool) {
                finishCell()
                rowDepth = nil
                guard var current = row else { return (0, false) }
                row = nil
                let last = occupiedUntil.lastIndex { $0 > rows.count }.map { $0 + 1 } ?? 0
                let needed = max(0, last - current.count)
                let used = min(available, needed)
                current.append(contentsOf: repeatElement("", count: used))
                if !current.isEmpty { rows.append(current) }
                return (used, used < needed)
            }

            mutating func endRowGroup() {
                occupiedUntil = Array(repeating: 0, count: occupiedUntil.count)
            }
        }

        private struct Breaks {
            var before: Bool?
            var after: Bool?

            mutating func merge(_ style: [String: String]) {
                if let before = Self.value(style["break-before"] ?? style["page-break-before"]) { self.before = before }
                if let after = Self.value(style["break-after"] ?? style["page-break-after"]) { self.after = after }
            }

            private static func value(_ raw: String?) -> Bool? {
                switch raw?.lowercased() {
                case "always", "page", "left", "right", "recto", "verso": true
                case "auto", "avoid", "avoid-page": false
                default: nil
                }
            }
        }

        private var pageStyles: [String: [String: String]] = [:]
        private var breakStyles: [String: Breaks] = [:]
        private var breakAfterDepths = Set<Int>()
        private var bands: [Int: [Place: Text]] = [:]
        private var drafts: [Draft] = []
        private var section = 1
        private var startsPage = false
        private var heading = false
        private var block = Text()
        private var table: TableDraft?
        private var remainingText = InspectorPagePreview.maximumTextBytes
        private var remainingBlocks = InspectorPagePreview.maximumBlocks
        private var remainingCells = InspectorPagePreview.maximumCells
        private var clipped = false

        func addStyles(_ css: String) -> Bool {
            var recognized = false
            for rule in CSS.rules(css) {
                if CSS.version(rule.declarations) != nil { recognized = true }
                for selector in rule.selectors {
                    let name = selector.hasPrefix("div.") ? String(selector.dropFirst(4))
                        : selector.hasPrefix(".") ? String(selector.dropFirst()) : selector
                    if selector == "body" || SectionClass(name)?.place == .body {
                        addGeometry(rule.declarations, for: name)
                    }
                    var breaks = breakStyles[selector] ?? Breaks()
                    breaks.merge(rule.declarations)
                    if breaks.before != nil || breaks.after != nil {
                        breakStyles[selector] = breaks
                    }
                }
            }
            return recognized
        }

        func start(_ name: String, depth: Int, place: Place, section: Int?, marker: SectionClass?,
                   classes: [String], attributes: [String: String], inline: [String: String]) {
            if place != .body {
                bandBreak(name, place: place, section: section)
                return
            }
            if name == "body" {
                addGeometry(inline, for: "body")
            } else if let marker, marker.place == .body {
                addGeometry(inline, for: "section" + String(marker.number) + (marker.first ? "First" : ""))
                if marker.number > 0, self.section != marker.number {
                    finishBlock()
                    self.section = marker.number
                    startsPage = true
                }
            }

            if table != nil {
                if table?.ignoredDepth != nil { return }
                let opensCell = name == "td" || name == "th"
                if name == "table" || (name == "tr" && table?.rowDepth != nil)
                    || (opensCell && (table?.cellDepth != nil || table?.rowDepth == nil)) {
                    table?.ignoredDepth = depth
                    clipped = true
                    return
                }
                if name == "tr" {
                    table?.rowDepth = depth
                    if (table?.rows.count ?? 0) < InspectorPagePreview.maximumRows { table?.row = [] }
                    else { clipped = true }
                }
                if opensCell {
                    table?.cellDepth = depth
                    let columnSpan = max(1, Int(attributes["colspan"] ?? "") ?? 1)
                    let rowSpan = max(0, Int(attributes["rowspan"] ?? "") ?? 1)
                    if let allocation = table?.beginCell(columnSpan: columnSpan, rowSpan: rowSpan,
                                                         available: remainingCells) {
                        remainingCells -= allocation.used
                        clipped = clipped || allocation.clipped
                    }
                }
                if Self.paragraphs.contains(name) || name == "br" { table?.cell?.newline() }
                return
            }

            let breaks = breaks(for: name, classes: classes, id: attributes["id"], inline: inline)
            if breaks.before == true { requestBreak() }
            if breaks.after == true { breakAfterDepths.insert(depth) }
            if Self.paragraphs.contains(name) || name == "table" {
                finishBlock()
                heading = Self.headings.contains(name)
            }
            if name == "table" { table = TableDraft(depth: depth) }
            if name == "br" { block.newline() }
        }

        func end(_ name: String, depth: Int, place: Place, section: Int?) {
            if place != .body {
                bandBreak(name, place: place, section: section)
                return
            }
            if let hiddenDepth = table?.ignoredDepth {
                if hiddenDepth == depth { table?.ignoredDepth = nil }
                return
            }
            if let tableDepth = table?.depth {
                if table?.cellDepth == depth {
                    table?.finishCell()
                } else if table?.rowDepth == depth, let allocation = table?.finishRow(available: remainingCells) {
                    remainingCells -= allocation.used
                    clipped = clipped || allocation.clipped
                } else if table?.rowDepth == nil, name == "thead" || name == "tbody" || name == "tfoot" {
                    table?.endRowGroup()
                } else if name == "table", tableDepth == depth {
                    if let rows = table?.rows, !rows.isEmpty { appendBlock(.init(rows: rows)) }
                    table = nil
                }
            } else if Self.paragraphs.contains(name) {
                finishBlock()
            }
            if breakAfterDepths.remove(depth) != nil { requestBreak() }
        }

        func appendText(_ text: String, place: Place, section: Int?) {
            let limit = InspectorPagePreview.maximumBlockBytes
            let complete: Bool
            if place != .body {
                let key = section ?? 1
                guard bands[key] != nil || bands.count < InspectorPagePreview.maximumPages + 1 else {
                    clipped = true
                    return
                }
                complete = bands[key, default: [:]][place, default: Text()]
                    .add(text, limit: limit, remaining: &remainingText)
            } else if table != nil {
                if table?.ignoredDepth != nil { return }
                complete = table?.cell?.add(text, limit: 768, remaining: &remainingText) ?? true
            } else {
                complete = block.add(text, limit: limit, remaining: &remainingText)
            }
            if !complete { clipped = true }
        }

        private func addGeometry(_ style: [String: String], for name: String) {
            for property in Self.pageProperties {
                if let value = style[property], value.utf8.count <= 128 {
                    pageStyles[name, default: [:]][property] = value
                }
            }
        }

        private func bandBreak(_ name: String, place: Place, section: Int?) {
            if Self.paragraphs.contains(name) || name == "br" || name == "tr" || name == "td" || name == "th" {
                bands[section ?? 1]?[place]?.newline()
            }
        }

        private func requestBreak() {
            finishBlock()
            if !drafts.isEmpty { startsPage = true }
        }

        private func finishBlock() {
            if !block.value.isEmpty { appendBlock(.init(block.value, heading: heading)) }
            block = Text()
            heading = false
        }

        private func appendBlock(_ block: InspectorPagePreview.Block) {
            guard remainingBlocks > 0 else { clipped = true; return }
            if drafts.isEmpty || startsPage {
                guard drafts.count < InspectorPagePreview.maximumPages else { clipped = true; return }
                drafts.append(Draft(section: section, first: drafts.last?.section != section))
                startsPage = false
            }
            drafts[drafts.count - 1].blocks.append(block)
            remainingBlocks -= 1
        }

        private func breaks(for name: String, classes: [String], id: String?, inline: [String: String]) -> Breaks {
            var result = breakStyles[name] ?? Breaks()
            func add(_ selector: String) {
                guard let rule = breakStyles[selector] else { return }
                result.before = rule.before ?? result.before
                result.after = rule.after ?? result.after
            }
            for className in classes { add("." + className); add(name + "." + className) }
            if let id { add("#" + id); add(name + "#" + id) }
            result.merge(inline)
            return result
        }

        func result() -> InspectorPagePreview {
            finishBlock()
            if drafts.isEmpty { drafts.append(Draft(section: section, first: true)) }
            let pages = drafts.map { draft in
                let base = "section" + String(draft.section)
                var style: [String: String] = [:]
                for key in ["body", "section0", base] {
                    style.merge(pageStyles[key] ?? [:]) { _, new in new }
                }
                let regularMargins = Self.margins(style["-d4-page-margin"])
                if draft.first { style.merge(pageStyles[base + "First"] ?? [:]) { _, new in new } }
                var width = Self.points(style["-d4-page-width"]) ?? 595
                var height = Self.points(style["-d4-page-height"]) ?? 842
                switch style["-d4-page-orientation"]?.lowercased() {
                case "landscape" where width < height, "portrait" where width > height: swap(&width, &height)
                default: break
                }
                let commonBands = bands[0] ?? [:]
                let band = commonBands.merging(bands[draft.section] ?? [:]) { _, sectionBand in sectionBand }
                func text(_ fallback: Place, first: Place? = nil) -> String? {
                    let buffer = first.flatMap { band[$0] } ?? band[fallback]
                    guard let buffer, !buffer.value.isEmpty else { return nil }
                    return buffer.value
                }
                return InspectorPagePreview.Page(width: width, height: height,
                    margins: Self.margins(style["-d4-page-margin"]),
                    header: text(.header, first: draft.first ? .firstHeader : nil),
                    footer: text(.footer, first: draft.first ? .firstFooter : nil),
                    blocks: draft.blocks,
                    following: .init(margins: regularMargins, header: text(.header), footer: text(.footer)))
            }
            return InspectorPagePreview(pages: pages, isTruncated: clipped)
        }

        private static func points(_ value: String?) -> Double? {
            guard let value else { return nil }
            let factors: [(String, Double)] = [
                ("mm", 72 / 25.4), ("cm", 72 / 2.54), ("in", 72), ("pt", 1), ("px", 0.75)
            ]
            for (unit, multiplier) in factors where value.hasSuffix(unit) {
                return Double(value.dropLast(unit.count)).map { $0 * multiplier }
            }
            return Double(value)
        }

        private static func margins(_ value: String?) -> InspectorPagePreview.Margins {
            let tokens = value?.split(whereSeparator: \.isWhitespace) ?? []
            let numbers = tokens.compactMap { points(String($0)) }
            guard numbers.count == tokens.count else { return .init() }
            switch numbers.count {
            case 1: return .init(top: numbers[0], right: numbers[0], bottom: numbers[0], left: numbers[0])
            case 2: return .init(top: numbers[0], right: numbers[1], bottom: numbers[0], left: numbers[1])
            case 3: return .init(top: numbers[0], right: numbers[1], bottom: numbers[2], left: numbers[1])
            case 4: return .init(top: numbers[0], right: numbers[1], bottom: numbers[2], left: numbers[3])
            default: return .init()
            }
        }
    }

    private enum CSS {
        struct Rule {
            let selectors: [String]
            let declarations: [String: String]
        }

        static func rules(_ stylesheet: String) -> [Rule] {
            var result: [Rule] = []
            var selectors: [String] = []
            var depth = 0
            scan(stylesheet, delimiters: ["{", "}"]) { text, separator in
                switch separator {
                case "{":
                    if depth == 0 { selectors = split(text, at: [","]) }
                    depth += 1
                case "}":
                    depth -= 1
                    if depth == 0, selectors.first?.hasPrefix("@") == false {
                        result.append(Rule(selectors: selectors, declarations: declarations(text)))
                    }
                default: break
                }
            }
            return result
        }

        static func declarations(_ text: String) -> [String: String] {
            var result: [String: String] = [:]
            scan(text, delimiters: [";"]) { declaration, _ in
                guard let colon = declaration.firstIndex(of: ":") else { return }
                let key = declaration[..<colon].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let value = declaration[declaration.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
                if !key.isEmpty, !value.isEmpty { result[key] = value }
            }
            return result
        }

        static func split(_ text: String, at delimiters: Set<Character>) -> [String] {
            var result: [String] = []
            scan(text, delimiters: delimiters) { segment, _ in
                let value = segment.trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty { result.append(value) }
            }
            return result
        }

        static func version(_ declarations: [String: String]) -> String? {
            guard let raw = declarations["-d4-version"] else { return nil }
            let value = unquote(raw)
            let parts = value.split(separator: ".", omittingEmptySubsequences: false)
            return parts.allSatisfy { !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } } ? value : nil
        }

        static func unquote(_ value: String) -> String {
            guard let quote = value.first, quote == "'" || quote == "\"",
                  value.last == quote, value.count > 1 else { return value }
            let body = value.dropFirst().dropLast()
            guard body.contains("\\") else { return String(body) }
            var unescaped = ""
            var index = body.startIndex
            while index < body.endIndex {
                let character = body[index]
                index = body.index(after: index)
                if character == "\\", index < body.endIndex, body[index] == quote || body[index] == "\\" {
                    unescaped.append(body[index])
                    index = body.index(after: index)
                } else {
                    unescaped.append(character)
                }
            }
            return unescaped
        }

        // Ausdrücke, JSON-Schriftangaben und url(...) dürfen CSS-Trennzeichen enthalten.
        private static func scan(_ text: String, delimiters: Set<Character>,
                                 emit: (String, Character?) -> Void) {
            var segment = ""
            var index = text.startIndex
            var quote: Character?
            var escaped = false
            var parentheses = 0
            var brackets = 0
            while index < text.endIndex {
                let character = text[index]
                index = text.index(after: index)
                if escaped {
                    escaped = false
                } else if character == "\\" {
                    escaped = true
                } else if let opened = quote {
                    if character == opened { quote = nil }
                } else {
                    switch character {
                    case "'", "\"": quote = character
                    case "/" where index < text.endIndex && text[index] == "*":
                        let start = text.index(after: index)
                        index = text[start...].range(of: "*/")?.upperBound ?? text.endIndex
                        segment.append(" ")
                        continue
                    case "(": parentheses += 1
                    case ")": parentheses = max(0, parentheses - 1)
                    case "[": brackets += 1
                    case "]": brackets = max(0, brackets - 1)
                    default:
                        if parentheses == 0, brackets == 0, delimiters.contains(character) {
                            emit(segment, character)
                            segment = ""
                            continue
                        }
                    }
                }
                segment.append(character)
            }
            if quote == nil, !escaped, parentheses == 0, brackets == 0 {
                emit(segment, nil)
            }
        }
    }
}
