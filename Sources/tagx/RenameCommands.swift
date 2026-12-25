// tagx rename / tagx parse — Dateiname ↔ Tags über Muster im kid3-Stil.
//
// Beide Befehle sind per Voreinstellung ein Probelauf (dry run) und ändern
// erst mit --apply etwas. Exit-Codes: 0 = ok, 1 = Fehler, 2 = Konflikt oder
// Muster passt nicht (dann wird bewusst NICHTS geändert, auch nicht die
// Dateien ohne Konflikt — halb umbenannte Alben sind schlimmer als keine).
import ArgumentParser
import Foundation
import TagExplosionCore

/// Exit-Code für „Vorschau zeigt Konflikte" beziehungsweise „Muster passt
/// nicht" — unterscheidbar von echten Fehlern (1), damit Skripte reagieren können.
let conflictExitCode = ExitCode(2)

/// Kurzhilfe zu den Platzhaltern, in beiden Befehlen gleich.
private let patternHelp = """
    Pattern with placeholders such as %{artist}, %{title}, %{album}, %{albumartist}, \
    %{track}, %{disc}, %{year}, %{genre}, %{composer}, %{comment} or any tag key \
    (%{isrc}). %{track:2} pads numbers with zeros. Images: %{title}, %{creator} \
    (also %{artist}), %{description}, %{keywords}, %{copyright}, %{date}/%{year}. \
    E-books: %{title}, %{author}, %{series}, %{seriesindex} (also %{track}), \
    %{publisher}, %{language}, %{isbn}, %{date}/%{year}, %{subjects} (also %{genre}). \
    Documents: %{title}, %{author}, %{subject}, %{keywords}, %{publisher}, %{language}, \
    %{category}, %{created}/%{date}, %{modified}, plus custom fields by key (%{series}).
    """

/// Liest die Feldwerte einer Datei passend zu ihrer Medienart.
func readPatternFields(at url: URL, format: DetectedFormat? = nil) throws -> [String: String] {
    guard let format = try format ?? MediaFormats.detect(url) else {
        throw ValidationError("Not a taggable media file: \(url.path)")
    }
    switch format.kind {
    case .audio:
        return PatternFields.fields(from: try TagFile.read(at: url, format: format))
    case .image:
        return PatternFields.fields(
            from: try ExifTool.readCoreReading(url: url, includeSidecar: format.allowsWriting).fields)
    case .ebook:
        return PatternFields.fields(
            from: try EbookTool.readSnapshot(url: url, includeCover: false, format: format).value.fields)
    case .sidecar:
        switch try SidecarTool.read(url: url, format: format) {
        case .nfo(let contents): return PatternFields.fields(from: contents.fields)
        case .subtitle(let contents): return PatternFields.fields(from: contents, url: url)
        }
    case .document:
        return PatternFields.fields(
            from: try DocumentTool.readSnapshot(url: url, includeCover: false, format: format).value.fields)
    case .invoice, .playlist, .inspector:
        throw ValidationError("Not a taggable media file: \(url.path)")
    }
}

/// Muster aus der Kommandozeile lesen; Fehler als Eingabefehler melden.
func parsePattern(_ text: String) throws -> FilenamePattern {
    do {
        return try FilenamePattern(text)
    } catch let error as FilenamePattern.ParseError {
        throw ValidationError(error.localizedDescription)
    }
}

// MARK: - rename

struct Rename: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Rename files from their tags using a pattern (dry run unless --apply).",
        discussion: """
            Files stay in their folder; only the name changes, the extension is kept. \
            The preview lists every file as RENAME, KEEP or CONFLICT. Conflicts \
            (two files with the same target, a target that already exists, an empty \
            name) block the whole run with exit code 2.
            """
    )

    @Option(name: .shortAndLong, help: ArgumentHelp("Rename pattern", discussion: patternHelp))
    var pattern: String
    @Argument(help: "Media file(s)") var files: [String]
    @Flag(name: .long, help: "Actually rename (default: preview only)") var apply = false
    @Flag(name: .long, help: "Output as JSON") var json = false

    struct Report: Codable {
        var pattern: String
        var applied: Bool
        var items: [FileRenamer.Item]
        /// Nur nach --apply: je umbenannter Datei das Ergebnis.
        var results: [FileRenamer.Outcome]?
    }

    func run() throws {
        let compiled = try parsePattern(pattern)
        guard !files.isEmpty else { throw ValidationError("Provide at least one file.") }
        let requests = try files.map { path -> FileRenamer.Request in
            let url = try apply ? resolveWritableFile(path) : resolveFile(path)
            return FileRenamer.Request(url: url, fields: try readPatternFields(at: url))
        }
        let plan = FileRenamer.plan(requests, pattern: compiled)

        guard apply, !plan.hasConflicts else {
            // Vorschau (oder --apply mit Konflikten: dann zeigt die Vorschau,
            // woran es hängt, und nichts wird angefasst).
            if json {
                try printJSON(Report(pattern: pattern, applied: false, items: plan.items, results: nil))
            } else {
                printPlan(plan)
                let summary = "\(plan.renames.count) to rename, "
                    + "\(plan.items.count - plan.renames.count - plan.conflicts.count) unchanged, "
                    + "\(plan.conflicts.count) conflict(s)"
                print(apply ? "Nothing renamed: \(summary)" : "Dry run: \(summary) — use --apply to rename")
            }
            if plan.hasConflicts { throw conflictExitCode }
            return
        }

        let outcomes = try FileRenamer.apply(plan)
        if json {
            try printJSON(Report(pattern: pattern, applied: true, items: plan.items, results: outcomes))
        } else {
            for outcome in outcomes {
                if let error = outcome.error {
                    print("FAILED \(outcome.source): \(error)")
                } else {
                    var line = "OK \(outcome.source) -> \(URL(fileURLWithPath: outcome.target).lastPathComponent)"
                    for sidecar in outcome.sidecarTargets {
                        line += " (+ sidecar \(URL(fileURLWithPath: sidecar).lastPathComponent))"
                    }
                    print(line)
                }
            }
            print("Renamed \(outcomes.filter(\.succeeded).count) of \(outcomes.count) file(s)")
        }
        for outcome in outcomes {
            if let warning = outcome.warning {
                FileHandle.standardError.write(Data("WARNING \(outcome.source): \(warning)\n".utf8))
            }
        }
        if outcomes.contains(where: { !$0.succeeded }) { throw ExitCode(1) }
    }

    private func printPlan(_ plan: FileRenamer.Plan) {
        for item in plan.items {
            switch item.status {
            case .rename:
                var line = "RENAME \(item.source) -> \(item.target)"
                for move in item.sidecarMoves {
                    line += " (+ sidecar \(move.sourceURL.lastPathComponent) -> \(move.target))"
                }
                print(line)
            case .unchanged: print("KEEP \(item.source)")
            case .conflict: print("CONFLICT \(item.source) -> \(item.target): \(item.reason ?? "")")
            }
        }
    }
}

// MARK: - parse

struct Parse: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Set tags from the file name using a pattern (dry run unless --apply).",
        discussion: """
            Text between placeholders must appear literally in the file name; \
            %{track}, %{disc} and %{year} match digits only. A file that does not \
            match the pattern blocks the whole run with exit code 2. Writing uses \
            the same safe path as `tagx set` (trash copy, atomic replace).
            """
    )

    @Option(name: .shortAndLong, help: ArgumentHelp("Parse pattern", discussion: patternHelp))
    var pattern: String
    @Argument(help: "Media file(s)") var files: [String]
    @Flag(name: .long, help: "Actually write the tags (default: preview only)") var apply = false
    @Flag(name: .long, help: "Output as JSON") var json = false
    @OptionGroup var safeMode: SafeModeOptions

    struct Item: Codable {
        var file: String
        var matched: Bool
        var fields: [String: String]
        /// Nur nach --apply: Zahl der wirklich geänderten Felder.
        var changed: Int?
        var error: String?
    }

    struct Report: Codable {
        var pattern: String
        var applied: Bool
        var items: [Item]
    }

    func run() throws {
        safeMode.apply()
        let compiled = try parsePattern(pattern)
        guard !files.isEmpty else { throw ValidationError("Provide at least one file.") }

        // Erst alle Dateien lesen und parsen; geschrieben wird erst, wenn
        // jedes Muster passt. Bei --apply wandert der geprüfte Dateistempel
        // bis zum Schreibweg mit, damit ein Austausch dazwischen auffällt.
        var items: [Item] = []
        var stamps: [FileStamp?] = []
        for path in files {
            let url = try resolveFile(path)
            guard let format = try MediaFormats.detect(url), format.kind != .invoice,
                  format.kind != .playlist, format.kind != .inspector else {
                throw ValidationError("Not a taggable media file: \(url.path)")
            }
            if format.kind == .sidecar {
                guard format.subformat == SidecarTool.nfoExtension,
                      try !KodiNFOFile.read(url: url).isURLOnly else {
                    throw ValidationError("Not a taggable media file: \(url.path)")
                }
            }
            let stamp = apply ? try MediaFormats.requireWritable(url) : nil
            let stem = url.deletingPathExtension().lastPathComponent
            let parsed = compiled.extract(fromStem: stem)
            items.append(Item(file: url.path, matched: parsed != nil, fields: parsed ?? [:],
                              changed: nil, error: nil))
            stamps.append(stamp)
        }
        let unmatched = items.filter { !$0.matched }

        guard apply, unmatched.isEmpty else {
            if json {
                try printJSON(Report(pattern: pattern, applied: false, items: items))
            } else {
                for item in items { printPreview(item) }
                if !unmatched.isEmpty {
                    print("Nothing written: \(unmatched.count) file(s) do not match the pattern")
                } else {
                    print("Dry run: \(items.count) file(s) — use --apply to write the tags")
                }
            }
            if !unmatched.isEmpty { throw conflictExitCode }
            return
        }

        var failed = false
        for index in items.indices {
            let url = URL(fileURLWithPath: items[index].file)
            do {
                items[index].changed = try Self.write(
                    fields: items[index].fields, to: url, expecting: stamps[index])
            } catch {
                items[index].error = describeCLIError(error)
                failed = true
            }
        }
        if json {
            try printJSON(Report(pattern: pattern, applied: true, items: items))
        } else {
            for item in items {
                if let error = item.error {
                    print("FAILED \(item.file): \(error)")
                } else {
                    print("OK \(URL(fileURLWithPath: item.file).lastPathComponent): \(item.changed ?? 0) field(s) changed")
                }
            }
        }
        if failed { throw ExitCode(1) }
    }

    private func printPreview(_ item: Item) {
        guard item.matched else {
            print("NOMATCH \(item.file)")
            return
        }
        let assignments = item.fields.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        print("\(item.file): \(assignments)")
    }

    private enum JSONValue: Decodable, Equatable {
        case null
        case bool(Bool)
        case int(Int64)
        case double(Double)
        case string(String)
        case array([JSONValue])
        case object([String: JSONValue])

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if container.decodeNil() {
                self = .null
            } else if let value = try? container.decode(Bool.self) {
                self = .bool(value)
            } else if let value = try? container.decode(Int64.self) {
                self = .int(value)
            } else if let value = try? container.decode(Double.self) {
                self = .double(value)
            } else if let value = try? container.decode(String.self) {
                self = .string(value)
            } else if let value = try? container.decode([JSONValue].self) {
                self = .array(value)
            } else if let value = try? container.decode([String: JSONValue].self) {
                self = .object(value)
            } else {
                throw DecodingError.dataCorruptedError(
                    in: container, debugDescription: "Unsupported JSON value")
            }
        }
    }

    /// Plattformunabhängiger Feldvergleich über codiertes JSON (ohne Obj-C-Bridging
    /// wie `NSObject`, das unter Linux scheitert).
    static func changedFieldCount<T: Encodable>(_ fields: T, original: T) throws -> Int {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        func values(_ item: T) throws -> [String: JSONValue] {
            var object = try decoder.decode([String: JSONValue].self, from: encoder.encode(item))
            if case .array(let custom) = object.removeValue(forKey: "custom") {
                for entry in custom {
                    if case .object(let field) = entry,
                       case .string(let key) = field["key"] {
                        object["custom:" + key] = field["value"]
                    }
                }
            }
            return object
        }
        let before = try values(original), after = try values(fields)
        return Swift.Set(before.keys).union(after.keys).filter { before[$0] != after[$0] }.count
    }

    /// Schreibt die geparsten Werte auf dem bestehenden Weg der Medienart:
    /// Lese-Schnappschuss, No-op-Erkennung, Papierkorb-Sicherung, atomarer
    /// Austausch. Liefert die Zahl der geänderten Felder.
    ///
    /// `expecting` ist der Stempel, aus dem der Aufrufer geplant hat, und geht
    /// deshalb in JEDEN Zweig: Ein Schnappschuss, der ihn nicht kennt, liest
    /// eine inzwischen fremde Datei einfach neu ein und schreibt die aus dem
    /// alten Stand geplanten Werte hinein.
    static func write(fields parsed: [String: String], to url: URL, ruleValues: [String: [String]]? = nil, expecting: FileStamp? = nil, imageReading: ImageCoreReading? = nil) throws -> Int {
        let confirmedStamp = try MediaFormats.requireWritable(url, expecting: expecting)
        guard let format = try MediaFormats.detect(url), format.allowsWriting else {
            throw TagError.readOnly(path: url.path)
        }
        switch format.kind {
        case .audio:
            let snapshot = try FileSnapshot.capture(at: url, expecting: confirmedStamp) { try TagFile.read(at: url) }
            var properties = snapshot.value.properties
            if let ruleValues { TagRuleFields.apply(ruleValues, to: &properties) }
            else { PatternFields.apply(parsed, to: &properties) }
            let before = TagProperty.valuesByKey(snapshot.value.properties)
            let after = TagProperty.valuesByKey(properties)
            let changed = Swift.Set(before.keys).union(after.keys)
                .filter { (before[$0] ?? []) != (after[$0] ?? []) }
            guard !changed.isEmpty else {
                try snapshot.requireCurrent(at: url)
                return 0
            }
            try FixedFields.validate(properties, changedFrom: snapshot.value.properties)
            try snapshot.requireCurrent(at: url)
            try TrashBackup.shared.backUp(url)
            try TagFile.write(properties: properties, to: url, expecting: snapshot.stamp)
            return changed.count

        case .image:
            // Regeln haben bereits aus diesen Werten geplant. Ihr vollständiger
            // Lesestand darf nicht durch ein erneutes Lesen ersetzt werden;
            // Stempel- und Sidecar-Prüfung bleiben die des Core-Schnappschusses.
            let snapshot = try ExifTool.readCoreFieldsSnapshot(
                url: url, expecting: confirmedStamp, reading: imageReading)
            let original = snapshot.value.fields
            var fields = original
            do {
                try PatternFields.apply(parsed, to: &fields)
                try ExifTool.requireValidCoreFields(fields, original: original)
            } catch let error as PatternFields.ApplyError {
                throw ValidationError(error.localizedDescription)
            } catch let error as ImageMetadataValidationError {
                throw ValidationError(error.localizedDescription)
            }
            guard fields != original else {
                try snapshot.requireCurrent(at: url)
                try snapshot.value.requireUnchangedSidecar(for: url)
                return 0
            }
            let changedFields = try Self.changedFieldCount(fields, original: original)
            try snapshot.requireCurrent(at: url)
            try snapshot.value.requireUnchangedSidecar(for: url)
            // Kamera-RAW, bmp/svg und eine vorhandene Sidecar schreiben in die
            // XMP-Sidecar; gesichert wird dann diese (siehe `tagx exif set`).
            let destination = ExifTool.writeDestination(for: url, preferSidecar: false)
            if destination.url != url { try MediaFormats.requireUnprotectedDestination(destination.url) }
            try TrashBackup.shared.backUp(destination.url)
            try ExifTool.writeCoreFields(url: url, fields: fields, original: original,
                                         expecting: snapshot.stamp, to: destination,
                                         sidecar: snapshot.value.sidecar)
            return changedFields

        case .ebook:
            let snapshot = try EbookTool.readSnapshot(url: url, includeCover: false,
                                                      expecting: confirmedStamp)
            let original = snapshot.value.fields
            var fields = original
            do {
                try PatternFields.apply(parsed, to: &fields)
            } catch let error as PatternFields.ApplyError {
                throw ValidationError(error.localizedDescription)
            }
            do {
                try EbookTool.requireStorableSeries(fields, original: original, url: url)
            } catch TagError.seriesUnsupported {
                throw ValidationError("This format cannot store a series.")
            } catch TagError.seriesIndexWithoutSeries {
                throw ValidationError("A series index needs a series name (%{series}).")
            }
            guard fields != original else {
                try snapshot.requireCurrent(at: url)
                return 0
            }
            let changedFields = try Self.changedFieldCount(fields, original: original)
            try snapshot.requireCurrent(at: url)
            try TrashBackup.shared.backUp(url)
            try EbookTool.write(url: url, fields: fields, original: original,
                                coverUpdate: .unchanged, expecting: snapshot.stamp)
            return changedFields

        case .document:
            let snapshot = try DocumentTool.readSnapshot(url: url, includeCover: false,
                                                         expecting: confirmedStamp)
            let original = snapshot.value.fields
            var fields = original
            do {
                try PatternFields.apply(parsed, to: &fields)
                // Felder ohne Speicherort im Zielformat vor Sicherung ablehnen.
                try DocumentTool.requireWritable(fields, original: original, url: url)
            } catch let error as PatternFields.ApplyError {
                throw ValidationError(error.localizedDescription)
            } catch let error as TagError {
                switch error {
                case .unsupportedDocumentField, .invalidDocumentValue:
                    throw ValidationError(error.localizedDescription)
                default: throw error
                }
            }
            guard fields != original else {
                try snapshot.requireCurrent(at: url)
                return 0
            }
            let changedFields = try Self.changedFieldCount(fields, original: original)
            try snapshot.requireCurrent(at: url)
            try TrashBackup.shared.backUp(url)
            try DocumentTool.write(url: url, fields: fields, original: original,
                                   expecting: snapshot.stamp)
            return changedFields

        case .sidecar:
            // Nur NFO-Felder haben einen Speicherort; bei Untertiteln steckt
            // die Sprache im Dateinamen selbst (Richtung `rename`).
            let snapshot = try SidecarTool.readSnapshot(url: url, expecting: confirmedStamp)
            guard case .nfo(let contents) = snapshot.value, !contents.isURLOnly else {
                throw ValidationError("Not a taggable media file: \(url.path)")
            }
            let original = contents.fields
            var fields = original
            do {
                try PatternFields.apply(parsed, to: &fields)
                try KodiNFOFile.validate(fields, original: original)
            } catch let error as PatternFields.ApplyError {
                throw ValidationError(error.localizedDescription)
            } catch TagError.invalidDocumentValue(let field, let reason) {
                throw ValidationError(TagError.invalidDocumentValue(field: field, reason: reason).localizedDescription)
            }
            guard fields != original else {
                try snapshot.requireCurrent(at: url)
                return 0
            }
            let changedFields = try Self.changedFieldCount(fields, original: original)
            try snapshot.requireCurrent(at: url)
            try TrashBackup.shared.backUp(url)
            try KodiNFOFile.write(url: url, fields: fields, original: original,
                                  expecting: snapshot.stamp)
            return changedFields

        case .invoice, .playlist, .inspector:
            throw ValidationError("Not a taggable media file: \(url.path)")
        }
    }
}
