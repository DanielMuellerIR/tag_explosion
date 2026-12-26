#if canImport(CoreFoundation)
import CoreFoundation
#endif
import Foundation
import ZIPFoundation

struct WwwWoerterInspector: InspectorProvider {
    private static let formatID = "wwwoerter"
    private static let manifestLimit = 2 * 1024 * 1024
    private static let summaryLimit = 2 * 1024 * 1024
    private static let jsonlLimit = 128 * 1024 * 1024
    private static let zipLimit = 512 * 1024 * 1024
    private static let lineLimit = 128 * 1024
    private static let manifestPath = "manifest.json"
    private static let markdownPath = "summary.md"
    private static let summaryPath = "summary.json"

    static func sniff(_ source: InspectorSource, prefix: Data) -> Bool {
        guard let transport = Transport(prefix: prefix) else { return false }
        do {
            switch transport {
            case .zip:
                try requireZipSize(source)
                return try InspectorZip.withArchive(source) { archive in
                    for entry in archive.prefix(InspectorZip.probeEntryLimit) where entry.path == manifestPath {
                        guard entry.type == .file, entry.uncompressedSize <= manifestLimit,
                              entry.compressedSize <= manifestLimit else { return false }
                        let data = try ZipContainer.data(of: entry, in: archive, maximumSize: manifestLimit)
                        return (try? manifest(from: data)) != nil
                    }
                    return false
                }
            case .tarXZ:
                let limits = InspectorTar.Limits(maximumCompressedBytes: 8 * 1024 * 1024,
                                                 maximumExpandedBytes: 6 * 1024 * 1024,
                                                 maximumHeaders: 16)
                let reader = try InspectorTar.Reader(source: source, limits: limits)
                while let member = try reader.next() {
                    guard member.path == manifestPath else { continue }
                    let data = try reader.readPayload(upTo: manifestLimit)
                    return (try? manifest(from: data)) != nil
                }
            }
        } catch {
            return false
        }
        return false
    }

    func supports(_ format: DetectedFormat) -> Bool {
        format.kind == .inspector && format.subformat == Self.formatID
    }

    func open(_ source: InspectorSource, format: DetectedFormat,
              cancellation: ExternalToolRunner.Cancellation?) throws -> InspectorContents {
        let prefix: Data
        switch source {
        case .file(let url): prefix = try LocalFile.prefix(of: url, limit: 6)
        case .embedded(_, let data): prefix = data.prefix(6)
        }
        guard let transport = Transport(prefix: prefix) else { throw InspectorError.unsupportedFormat }

        var result = InspectorContents(formatDisplayName: "wwwWörter")
        var manifest: [String: Any]?
        var summaries: [String: Data] = [:]
        var tables: [String: JSONLPage] = [:]
        var omittedTables = Set<String>()

        try Self.scan(source, transport: transport, verifyInventory: true,
                      cancellation: cancellation) { path, size, read, consume in
            if path == Self.manifestPath {
                manifest = try Self.manifest(from: read(Self.manifestLimit))
            } else if path == Self.summaryPath || path == Self.markdownPath {
                if size <= Self.summaryLimit {
                    summaries[path] = try read(Self.summaryLimit)
                } else {
                    Self.addLimitWarning(path, to: &result)
                }
            } else if let spec = Self.jsonlTables.first(where: { $0.path == path }) {
                if size <= Self.jsonlLimit {
                    tables[path] = try Self.readJSONL(spec, offset: 0, limit: InspectorLimits.pageSize,
                                                      filter: nil, consume: consume)
                } else {
                    omittedTables.insert(path)
                    Self.addLimitWarning(path, to: &result)
                }
            } else if let member = Self.embeddedMember(path: path, size: size, source: source, transport: transport) {
                if result.members.count < InspectorLimits.maximumMembers {
                    result.members.append(member)
                } else {
                    result.isTruncated = true
                }
            }
            return true
        }

        guard let manifest else { throw InspectorError.unsupportedFormat }
        Self.addManifest(manifest, container: transport.rawValue, to: &result)
        Self.addJSONLTables(tables, omitted: omittedTables, manifest: manifest,
                            source: source, transport: transport, to: &result)
        Self.addSummary(summaries, to: &result)
        result.members.sort { $0.item.memberID < $1.item.memberID }
        return result
    }

    private enum Transport: String, Sendable {
        case zip = "ZIP"
        case tarXZ = "TAR+XZ"

        init?(prefix: Data) {
            if prefix.starts(with: InspectorZip.zipMagic) {
                self = .zip
            } else if prefix.starts(with: InspectorTar.xzMagic) {
                self = .tarXZ
            } else {
                return nil
            }
        }
    }

    private typealias ReadMember = (Int) throws -> Data
    private typealias ConsumeMember = (Int, (Data) throws -> Void) throws -> Void

    private static func requireZipSize(_ source: InspectorSource) throws {
        switch source {
        case .file(let url):
            guard let stamp = FileStamp.current(of: url), stamp.size <= zipLimit else {
                throw InspectorError.limitExceeded
            }
        case .embedded(_, let bytes):
            guard bytes.count <= zipLimit else { throw InspectorError.limitExceeded }
        }
    }

    private static func scan(_ source: InspectorSource, transport: Transport, verifyInventory: Bool = false,
                             cancellation: ExternalToolRunner.Cancellation?,
                             visit: (String, Int, ReadMember, ConsumeMember) throws -> Bool) throws {
        switch transport {
        case .zip:
            try requireZipSize(source)
            try InspectorZip.withArchive(source) { archive in
                let entries = verifyInventory
                    ? try AnySequence(InspectorZip.verifiedEntries(in: archive, source: source, cancellation: cancellation))
                    : AnySequence(archive)
                var seen = Set<String>()
                for (index, entry) in entries.enumerated() {
                    try Task.checkCancellation()
                    try cancellation?.check()
                    guard index < InspectorZip.openEntryLimit else { throw InspectorError.limitExceeded }
                    let path = entry.type == .directory && entry.path.hasSuffix("/")
                        ? String(entry.path.dropLast()) : entry.path
                    guard InspectorZip.safePath(path), seen.insert(path).inserted else {
                        throw InspectorError.unsupportedFormat
                    }
                    if entry.type == .directory { continue }
                    guard entry.type == .file, let size = Int(exactly: entry.uncompressedSize),
                          entry.compressedSize <= zipLimit else { throw InspectorError.unsupportedFormat }
                    let keepGoing = try visit(path, size, { limit in
                        guard size <= limit else { throw InspectorError.limitExceeded }
                        return try ZipContainer.data(of: entry, in: archive, maximumSize: limit, cancellation: cancellation)
                    }, { limit, readChunk in
                        guard size <= limit else { throw InspectorError.limitExceeded }
                        try ZipContainer.extract(entry, in: archive) { chunk in
                            try Task.checkCancellation()
                            try cancellation?.check()
                            try readChunk(chunk)
                        }
                    })
                    if !keepGoing { return }
                }
            }
        case .tarXZ:
            let reader = try InspectorTar.Reader(source: source, cancellation: cancellation)
            var seen = Set<String>()
            while let member = try reader.next() {
                guard seen.insert(member.path).inserted else { throw InspectorError.unsupportedFormat }
                let keepGoing = try visit(member.path, member.byteSize, { limit in
                    try reader.readPayload(upTo: limit)
                }, { limit, readChunk in
                    try reader.consumePayload(upTo: limit, readChunk)
                })
                if !keepGoing { return }
            }
        }
    }

    private static func embeddedMember(path: String, size: Int, source: InspectorSource,
                                       transport: Transport) -> InspectorMember? {
        if path.hasPrefix("epub_"), path.hasSuffix(".epub") {
            let digits = path.dropFirst(5).dropLast(5)
            guard !digits.isEmpty, digits.utf8.allSatisfy({ (48...57).contains($0) }),
                  digits == "0" || digits.first != "0", Int(digits) != nil else { return nil }
            let item = InspectorEmbeddedItem(memberID: path, displayName: path, formatID: "epub",
                                             byteSize: size, mimeType: "application/epub+zip")
            let format = DetectedFormat(kind: .ebook, subformat: "epub", detectionSource: .extensionMatch,
                                        hasExtensionMismatch: false)
            return InspectorMember(item: item, format: format) { limit, cancellation in
                var bytes: Data?
                try scan(source, transport: transport, cancellation: cancellation) { name, _, read, _ in
                    guard name == path else { return true }
                    bytes = try read(limit)
                    return false
                }
                guard let bytes, bytes.starts(with: InspectorZip.zipMagic) else {
                    throw InspectorError.unavailableMember(path)
                }
                return bytes
            }
        }
        if path.hasPrefix("summary_audio/"), path.hasSuffix(".m4a") {
            let item = InspectorEmbeddedItem(memberID: path, displayName: path, formatID: "m4a",
                                             byteSize: size, mimeType: "audio/mp4", canDrillDown: false)
            return InspectorMember(item: item) { _, _ in throw InspectorError.unavailableMember(path) }
        }
        return nil
    }

    private static func manifest(from data: Data) throws -> [String: Any] {
        let manifest = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let manifest, let version = manifest["schema_version"] as? String,
              version == "0.1-prototype" || validMajorOne(version),
              let kind = manifest["kind"] as? String,
              ["wwwoerter-sidecar", "wwwoerter-sidecar-prototype", "audiobook_epub_alignment"].contains(kind),
              let date = manifest["created_at"] as? String, !date.isEmpty,
              isJSONBoolean(manifest["has_parallel_texts"]),
              let audio = manifest["audio"] as? [String: Any],
              ["logical_path", "rel_path", "title_guess", "language_hint", "media_kind"].allSatisfy({
                  audio[$0] is String
              }),
              manifest["chapters"] is [[String: Any]],
              manifest["candidates"] is [[String: Any]],
              manifest["anchors"] is [[String: Any]] else {
            throw InspectorError.unsupportedFormat
        }
        return manifest
    }

    private static func validMajorOne(_ version: String) -> Bool {
        guard version.hasPrefix("1.") else { return false }
        let minor = version.utf8.dropFirst(2)
        return !minor.isEmpty && minor.allSatisfy { (48...57).contains($0) }
    }

    private static let chapterSpec = TableSpec(
        path: "", id: "chapters", title: "Audiokapitel",
        keys: ["title", "start_time", "end_time"], columns: ["Titel", "Start (s)", "Ende (s)"])
    private static let candidateSpec = TableSpec(
        path: "candidates.jsonl", id: "candidates", title: "Mögliche Ausgaben",
        keys: ["candidate_index", "title", "creator", "language", "original_title", "rel_path", "score", "block_count"],
        columns: ["Index", "Titel", "Autor", "Sprache", "Originaltitel", "Relativer Pfad", "Trefferwert", "Blöcke"])
    private static let anchorSpec = TableSpec(
        path: "anchors.jsonl", id: "anchors", title: "Audioanker",
        keys: ["audio_time", "candidate_index", "block_index", "confidence"],
        columns: ["Audiozeit (s)", "Kandidat", "Block", "Konfidenz"])
    private static let textSpec = TableSpec(
        path: "text_blocks.jsonl", id: "text-blocks", title: "Textblöcke",
        keys: ["candidate_index", "block_index", "chapter_index", "chapter_source", "word_start", "word_end", "text"],
        columns: ["Kandidat", "Block", "Kapitel", "Kapitelquelle", "Erstes Wort", "Letztes Wort", "Text"])
    private static let parallelSpec = TableSpec(
        path: "parallel_texts.jsonl", id: "parallel-texts", title: "Paralleltexte",
        keys: ["source_candidate_index", "source_block_index", "target_candidate_index", "target_block_index", "confidence"],
        columns: ["Quellausgabe", "Quellblock", "Zielausgabe", "Zielblock", "Konfidenz"])
    private static let wordSpec = TableSpec(
        path: "word_alignments.jsonl", id: "word-alignments", title: "Wortzuordnungen",
        keys: ["source_candidate_index", "source_chapter", "source_word",
               "target_candidate_index", "target_chapter", "target_word"],
        columns: ["Quellausgabe", "Quellkapitel", "Quellwort", "Zielausgabe", "Zielkapitel", "Zielwort"])
    private static let uncertaintySpec = TableSpec(
        path: "", id: "text-uncertainty-regions", title: "Unsichere Textbereiche",
        keys: ["candidate_index", "audio_start", "audio_end", "reason", "sample_count", "max_score"],
        columns: ["Kandidat", "Start (s)", "Ende (s)", "Grund", "Stichproben", "Bester Trefferwert"])
    private static let jsonlTables = [candidateSpec, textSpec, anchorSpec, parallelSpec, wordSpec]

    private struct TableSpec: Sendable {
        let path: String
        let id: String
        let title: String
        let keys: [String]
        let columns: [String]

        func row(_ object: [String: Any]) -> [String] {
            keys.map { key in
                let value = WwwWoerterInspector.text(object[key])
                if key == "rel_path", value.isEmpty { return WwwWoerterInspector.text(object["path"]) }
                return value
            }
        }

        func manifestTable(_ objects: [[String: Any]]) -> InspectorTable {
            InspectorTable(id: id, title: title, columns: columns, rows: objects.map(row))
        }
    }

    private struct JSONLPage: Sendable {
        let count: Int
        let rows: [[String]]
        let invalidRows: Int

        func page(tableID: String, offset: Int, limit: Int, rows: [[String]]) -> InspectorTablePage {
            InspectorTablePage(tableID: tableID, offset: offset, limit: limit, totalRows: count,
                               hasMore: count > offset + rows.count, rows: rows, isTruncated: invalidRows > 0)
        }
    }

    private struct JSONLReader {
        var pending = Data()
        var oversized = false
        var count = 0
        var invalidRows = 0
        var rows: [[String]] = []
        let spec: TableSpec
        let offset: Int
        let limit: Int
        let filter: String?

        mutating func receive(_ chunk: Data) {
            var rest = chunk[...]
            while let newline = rest.firstIndex(of: 10) {
                let part = rest[..<newline]
                if pending.isEmpty, !oversized {
                    record(part, oversized: part.count > WwwWoerterInspector.lineLimit)
                } else {
                    append(part)
                    flush()
                }
                rest = rest[rest.index(after: newline)...]
            }
            append(rest)
        }

        private mutating func append(_ bytes: Data) {
            guard !oversized else { return }
            if bytes.count <= WwwWoerterInspector.lineLimit - pending.count {
                pending.append(bytes)
            } else {
                pending.removeAll(keepingCapacity: true)
                oversized = true
            }
        }

        mutating func flush() {
            record(pending, oversized: oversized)
            pending.removeAll(keepingCapacity: true)
            oversized = false
        }

        private mutating func record(_ bytes: Data, oversized: Bool) {
            guard oversized || bytes.contains(where: { $0 != 9 && $0 != 13 && $0 != 32 }) else { return }
            if filter == nil, !((offset..<(offset + limit)).contains(count)) {
                if oversized { invalidRows += 1 }
                count += 1
                return
            }
            let row: [String]
            if !oversized, let object = (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any] {
                row = spec.row(object)
            } else {
                let reason = oversized ? "[Record exceeds 128 KiB]" : "[Invalid JSON record]"
                row = [reason] + Array(repeating: "", count: spec.columns.count - 1)
                invalidRows += 1
            }
            if let filter, !row.contains(where: { $0.localizedCaseInsensitiveContains(filter) }) { return }
            if count >= offset, rows.count < limit {
                // Vier zusätzliche Bytes erhalten auch beim Kürzen an einer
                // UTF-8-Skalargrenze ein Zeichen jenseits der Anzeigegrenze.
                rows.append(row.map { InspectorLimits.clip($0, bytes: 644) })
            }
            count += 1
        }
    }

    private static func readJSONL(_ spec: TableSpec, offset: Int, limit: Int, filter: String?,
                                  consume: ConsumeMember) throws -> JSONLPage {
        var reader = JSONLReader(spec: spec, offset: offset, limit: limit, filter: filter)
        try consume(jsonlLimit) { reader.receive($0) }
        reader.flush()
        return JSONLPage(count: reader.count, rows: reader.rows, invalidRows: reader.invalidRows)
    }

    private static func addJSONLTables(_ tables: [String: JSONLPage], omitted: Set<String>, manifest: [String: Any],
                                       source: InspectorSource, transport: Transport, to result: inout InspectorContents) {
        let fallback: [String: [[String: Any]]] = [
            candidateSpec.path: (manifest["candidates"] as? [[String: Any]]) ?? [],
            anchorSpec.path: (manifest["anchors"] as? [[String: Any]]) ?? []
        ]
        for spec in jsonlTables {
            if let first = tables[spec.path] {
                if first.invalidRows > 0 {
                    result.warnings.append(InspectorWarning("invalid-jsonl", "\(spec.path) contains invalid or oversized records."))
                }
                result.tables.append(InspectorTable(id: spec.id, title: spec.title, columns: spec.columns) {
                    offset, limit, filter, cancellation in
                    if filter == nil, offset + limit <= InspectorLimits.pageSize || offset >= first.count {
                        let rows = Array(first.rows.dropFirst(offset).prefix(limit))
                        return first.page(tableID: spec.id, offset: offset, limit: limit, rows: rows)
                    }
                    var page: JSONLPage?
                    try scan(source, transport: transport, cancellation: cancellation) { path, _, _, consume in
                        guard path == spec.path else { return true }
                        page = try readJSONL(spec, offset: offset, limit: limit, filter: filter, consume: consume)
                        return false
                    }
                    guard let page else { throw InspectorError.unknownTable(spec.id) }
                    return page.page(tableID: spec.id, offset: offset, limit: limit, rows: page.rows)
                })
            } else if let rows = fallback[spec.path], !rows.isEmpty {
                result.tables.append(spec.manifestTable(rows))
            }
        }
        let countFields = [textSpec, anchorSpec, parallelSpec, wordSpec].map { spec in
            let count = tables[spec.path]?.count ?? fallback[spec.path]?.count ?? 0
            return InspectorField(spec.title, omitted.contains(spec.path) ? "Unavailable" : String(count), key: spec.id)
        }
        result.sections.append(InspectorSection(id: "alignment", title: "Zuordnungsstatistik", fields: countFields))
    }

    private static func isJSONBoolean(_ value: Any?) -> Bool {
        #if canImport(CoreFoundation)
        guard let number = value as? NSNumber else { return false }
        return CFGetTypeID(number) == CFBooleanGetTypeID()
        #else
        return value is Bool
        #endif
    }

    private static func text(_ value: Any?) -> String {
        if let value = value as? String { return value }
        if isJSONBoolean(value), let flag = value as? Bool {
            return flag ? "Yes" : "No"
        }
        if let value = value as? NSNumber {
            #if canImport(CoreFoundation)
            if CFGetTypeID(value) == CFBooleanGetTypeID() { return value.boolValue ? "Yes" : "No" }
            #endif
            return value.stringValue
        }
        return ""
    }

    private static func fields(_ object: [String: Any], _ keysAndLabels: [(String, String)]) -> [InspectorField] {
        keysAndLabels.compactMap { key, label in
            let value = text(object[key])
            return value.isEmpty ? nil : InspectorField(label, value, key: key)
        }
    }

    private static func addManifest(_ manifest: [String: Any], container: String, to result: inout InspectorContents) {
        let version = text(manifest["schema_version"])
        result.formatVersion = version
        result.sections.append(InspectorSection(id: "manifest", title: "Manifest", fields:
            [InspectorField("Container", container, key: "container")] + fields(manifest, [
                ("schema_version", "Schemaversion"), ("builder_version", "Version des Erstellungswerkzeugs"),
                ("created_at", "Erstellt"), ("kind", "Typ"), ("has_parallel_texts", "Paralleltexte vorhanden"),
                ("has_word_alignments", "Wortzuordnungen vorhanden")
            ])
        ))
        if let audio = manifest["audio"] as? [String: Any] {
            result.sections.append(InspectorSection(id: "audio", title: "Verknüpftes Audio", fields: fields(audio, [
                ("logical_path", "Logischer Pfad"), ("rel_path", "Relativer Pfad"), ("title_guess", "Vermuteter Titel"),
                ("language_hint", "Sprachhinweis"), ("media_kind", "Medienart"), ("duration_seconds", "Dauer (s)")
            ])))
        }
        if let chapters = manifest["chapters"] as? [[String: Any]], !chapters.isEmpty {
            result.tables.append(chapterSpec.manifestTable(chapters))
        }
        if let backmatter = manifest["backmatter"] as? [String: Any] {
            result.sections.append(InspectorSection(id: "backmatter", title: "Nachspann", fields: fields(backmatter, [
                ("verdict", "Befund"), ("start_time", "Start (s)"), ("candidate_index", "Kandidat"),
                ("sample_count", "Stichproben"), ("max_score", "Bester Trefferwert")
            ])))
        }
        if let uncertain = manifest["text_uncertainty_regions"] as? [[String: Any]], !uncertain.isEmpty {
            result.tables.append(uncertaintySpec.manifestTable(uncertain))
        }
        if let notes = manifest["notes"] as? [String], !notes.isEmpty {
            result.tables.append(InspectorTable(id: "diagnostics", title: "Hinweise im Manifest", columns: ["Hinweis"],
                                               rows: notes.map { [$0] }))
        }
    }

    private static func addSummary(_ summaries: [String: Data], to result: inout InspectorContents) {
        if let data = summaries[summaryPath] {
            if let summary = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
               ["title", "author", "language", "teaser", "kurz", "synopsis"].contains(where: { summary[$0] is String })
                || summary["chapters"] is [[String: Any]] {
                addStructuredSummary(summary, to: &result)
                return
            }
            result.warnings.append(InspectorWarning("invalid-summary", "summary.json could not be read as a book summary."))
        }
        if let data = summaries[markdownPath] {
            if let markdown = String(data: data, encoding: .utf8) {
                addText("summary-markdown", "Markdown-Zusammenfassung", markdown, spoilers: true, to: &result)
            } else {
                result.warnings.append(InspectorWarning("invalid-summary", "summary.md is not valid UTF-8."))
            }
        }
    }

    private static func addStructuredSummary(_ summary: [String: Any], to result: inout InspectorContents) {
        let translations = summary["translations"] as? [String: [String: Any]] ?? [:]
        let chapters = summary["chapters"] as? [[String: Any]] ?? []
        let chapterLanguages = chapters.flatMap { chapter in
            (chapter["translations"] as? [String: [String: Any]] ?? [:]).keys
        }
        let languages = Set(translations.keys).union(chapterLanguages).sorted()
        var summaryFields = fields(summary, [
            ("title", "Titel"), ("author", "Autor"), ("language", "Sprache"), ("candidate_index", "Kandidat")
        ])
        if !languages.isEmpty {
            summaryFields.append(InspectorField("Übersetzungen", languages.joined(separator: ", "), key: "translations"))
        }
        if !summaryFields.isEmpty {
            result.sections.append(InspectorSection(id: "summary", title: "Buchzusammenfassung", fields: summaryFields))
        }
        addText("teaser", "Teaser", text(summary["teaser"]), to: &result)
        addText("short-summary", "Kurzfassung", text(summary["kurz"]), to: &result)

        let briefs = translations.keys.sorted().compactMap { language -> String? in
            guard let translation = translations[language] else { return nil }
            let segments = [text(translation["teaser"]), text(translation["kurz"])].filter { !$0.isEmpty }
            guard !segments.isEmpty else { return nil }
            return ([language] + segments).joined(separator: "\n\n")
        }
        addText("summary-translations", "Übersetzungen von Teaser und Kurzfassung",
                briefs.joined(separator: "\n\n"), to: &result)

        var synopses = [text(summary["synopsis"])].filter { !$0.isEmpty }
        for language in translations.keys.sorted() {
            let translation = text(translations[language]?["synopsis"])
            if !translation.isEmpty { synopses.append(language + "\n\n" + translation) }
        }
        addText("synopsis", "Synopsis", synopses.joined(separator: "\n\n"), spoilers: true, to: &result)

        let chapterSummaries = chapters.compactMap { chapter -> String? in
            let translations = chapter["translations"] as? [String: [String: Any]] ?? [:]
            let paragraphs = translations.keys.sorted().compactMap { language -> String? in
                let translation = text(translations[language]?["summary"])
                return translation.isEmpty ? nil : language + "\n\n" + translation
            }
            let content = ([text(chapter["summary"])] + paragraphs).filter { !$0.isEmpty }
            guard !content.isEmpty else { return nil }
            let title = [text(chapter["n"]), text(chapter["title"])].filter { !$0.isEmpty }.joined(separator: " · ")
            return ([title] + content).filter { !$0.isEmpty }.joined(separator: "\n\n")
        }
        addText("chapter-summaries", "Kapitelzusammenfassungen", chapterSummaries.joined(separator: "\n\n"),
                spoilers: true, to: &result)
    }

    private static func addText(_ id: String, _ title: String, _ value: String, spoilers: Bool = false,
                                to result: inout InspectorContents) {
        guard !value.isEmpty else { return }
        let count = value.count
        let text = String(value.prefix(InspectorLimits.maximumTextCharacters))
        result.textPreviews.append(InspectorTextPreview(id: id, title: title, text: text,
            totalCharacters: count, isTruncated: text.count < count, isCollapsible: spoilers))
    }

    private static func addLimitWarning(_ path: String, to result: inout InspectorContents) {
        result.isTruncated = true
        result.warnings.append(InspectorWarning("member-limit", "\(path) exceeds the inspection size limit."))
    }
}
