// tagx — CLI von Tag Explosion. Headless-steuerbar, maschinenlesbare Ausgabe.
// Exit-Codes: 0 = ok, 1 = Verarbeitungsfehler, 2 = Konflikt/Muster, 3 = Validierung/strict,
// 4 = Check/nicht unterstützt, 5 = Lookup leer/partial, 6 = Quelle geändert, 64 = Eingabe,
// 124 = Timeout, 130 = Abbruch (vollständiger Vertrag: `tagx capabilities --json`).
import ArgumentParser
import Foundation
import TagExplosionCore
#if os(Windows)
import ucrt
#endif

// Async, weil `tagx lookup` auf Netzantworten wartet; die übrigen
// Unterbefehle bleiben synchron und laufen unter einer Async-Wurzel unverändert.
@main
struct Tagx: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "tagx",
        abstract: "Show and edit media metadata (Tag Explosion CLI).",
        version: tagxVersion,
        subcommands: [Capabilities.self, Show.self, Inspect.self, Set.self, Cover.self, Chapters.self, Lyrics.self, Layers.self,
                      Info.self, Exif.self, Ebook.self, Doc.self, Invoice.self, ValidateXRechnung.self, ValidateInvoice.self, Export.self,
                      Import.self, Rename.self, Parse.self, Apply.self, Playlist.self, Cue.self,
                      Nfo.self, Subtitle.self, Check.self, History.self, Lookup.self],
        defaultSubcommand: Show.self
    )

    static func main() async {
        #if os(Windows)
        // Einheitliche LF-Ausgabe (JSON, LRC, Kapitel, Tabellen) ohne CRT-CRLF-Umschreibung.
        _ = _setmode(1, _O_BINARY)
        _ = _setmode(2, _O_BINARY)
        #endif
        do {
            var command = try parseAsRoot()
            if var asyncCommand = command as? AsyncParsableCommand {
                try await asyncCommand.run()
            } else {
                try command.run()
            }
        } catch {
            #if os(Windows)
            // swift-argument-parser liefert unter Windows ExitCode.validationFailure = 160
            // (ERROR_BAD_ARGUMENTS); der dokumentierte tagx-Vertrag nutzt plattformübergreifend 64.
            if exitCode(for: error) == .validationFailure {
                let message = fullMessage(for: error)
                if !message.isEmpty {
                    let line = message.hasSuffix("\n") ? message : message + "\n"
                    FileHandle.standardError.write(Data(line.utf8))
                }
                exit(withError: ExitCode(64))
            }
            #endif
            exit(withError: error)
        }
    }
}

/// Eingebettete Release-Version aus `VERSION` (über `TagxVersionPlugin`).
let tagxVersion: String = CLIRuntime.version

// MARK: - Gemeinsame Helfer

/// Datei-Argument prüfen und als URL liefern.
func resolveFile(_ path: String) throws -> URL {
    let url = URL(fileURLWithPath: path)
    try LocalFile.requireAvailable(url)
    guard FileManager.default.fileExists(atPath: url.path) else {
        throw ValidationError("File not found: \(path)")
    }
    return url
}

func resolveWritableFile(_ path: String, kind: MediaFormats.Kind? = nil) throws -> URL {
    let url = try resolveFile(path)
    try MediaFormats.requireWritable(url, kind: kind)
    return url
}

/// Gemeinsame Optionen aller ändernden Unterbefehle.
///
/// Abgesicherter Modus: Vor jeder Änderung wandert eine unveränderte Kopie der
/// Datei in den Papierkorb. Standard ist an; abschalten per `--no-backup` oder
/// `TAGX_NO_BACKUP=1` (für Skripte, die selbst sichern).
struct SafeModeOptions: ParsableArguments {
    @Flag(name: .long, help: "Do not copy files to the trash before changing them")
    var noBackup = false

    /// Muss zu Beginn jedes ändernden `run()` aufgerufen werden.
    func apply() {
        let envDisabled = ProcessInfo.processInfo.environment["TAGX_NO_BACKUP"]
            .map { $0 == "1" || $0.lowercased() == "true" } ?? false
        TrashBackup.shared.isEnabled = !(noBackup || envDisabled)
    }
}

/// Objekt als hübsches JSON auf stdout schreiben.
func printJSON<T: Encodable>(_ value: T) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    let data = try encoder.encode(value)
    print(String(decoding: data, as: UTF8.self))
}

// MARK: - show

struct Show: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Show tags, cover art, and audio properties of a file."
    )

    @Argument(help: "Media file(s)") var files: [String]
    @Flag(name: .long, help: "Output as JSON") var json = false

    /// JSON-Struktur für --json (Cover nur als Metadaten, nicht die Bytes).
    struct FileReport: Codable {
        struct ArtworkMeta: Codable {
            var mimeType: String
            var pictureType: String
            var description: String
            var bytes: Int
        }
        var file: String
        var readOnly: Bool
        var audio: AudioInfo?
        var properties: [TagProperty]
        var artworks: [ArtworkMeta]
        /// Kapitel (ms); leer bei Formaten ohne Kapitel — Details `tagx chapters`.
        var chapters: [Chapter]
        /// Sprache der Lyrics (ISO 639-2, nur ID3v2) und SYLT-Zeilen —
        /// Details und Sidecar: `tagx lyrics`.
        var lyricsLanguage: String
        var syncedLyrics: [SyncedLyricLine]
    }

    func run() throws {
        var reports: [FileReport] = []
        for path in files {
            let url = try resolveFile(path)
            guard let format = try MediaFormats.detect(url), format.kind == .audio else {
                throw TagError.cannotOpen(path: url.path)
            }
            let data: TagData
            do {
                data = try TagFile.read(at: url, format: format)
            } catch {
                guard MediaFormats.allowsReadOnlyFallback(for: url, format: format, after: error) else {
                    throw error
                }
                data = TagData(properties: [], artworks: [], audio: nil, isReadOnly: true)
            }
            let report = FileReport(
                file: url.path,
                readOnly: data.isReadOnly,
                audio: data.audio,
                properties: data.properties,
                artworks: data.artworks.map {
                    .init(mimeType: $0.resolvedMimeType, pictureType: $0.pictureType,
                          description: $0.description, bytes: $0.data.count)
                },
                chapters: data.chapters,
                lyricsLanguage: data.lyricsLanguage,
                syncedLyrics: data.syncedLyrics
            )
            reports.append(report)
        }

        if json {
            try printJSON(reports)
            return
        }
        for report in reports {
            if reports.count > 1 { print("== \(report.file)") }
            if let a = report.audio {
                let seconds = Double(a.lengthMilliseconds) / 1000.0
                print(String(format: "# %.1f s · %d kbps · %d Hz · %d channel(s)%@",
                             seconds, a.bitrateKbps, a.sampleRateHz, a.channels,
                             report.readOnly ? " · READ-ONLY" : ""))
            } else if report.readOnly {
                print("# READ-ONLY")
            }
            for prop in report.properties {
                print("\(prop.key)=\(prop.value)")
                // R128 ist eine Q7.8-Ganzzahl — den dB-Wert daneben zeigen.
                if [FixedFields.r128TrackGain, FixedFields.r128AlbumGain].contains(prop.key),
                   let raw = Loudness.parseR128(prop.value) {
                    print("# \(prop.key) = \(Loudness.formatGain(Loudness.r128ToDecibel(raw)))")
                }
            }
            if !report.lyricsLanguage.isEmpty {
                print("LYRICS-LANGUAGE: \(report.lyricsLanguage)")
            }
            for line in report.syncedLyrics {
                print("SYNCED: [\(LRC.formatTimestamp(line.milliseconds))] \(line.text)")
            }
            for art in report.artworks {
                print("COVER: \(art.pictureType.isEmpty ? "?" : art.pictureType) · \(art.mimeType) · \(art.bytes) bytes")
            }
            for chapter in report.chapters {
                print("CHAPTER: \(ChapterList.formatTimestamp(chapter.startMilliseconds))–"
                      + "\(ChapterList.formatTimestamp(chapter.endMilliseconds)) \(chapter.title)")
            }
        }
    }
}

// MARK: - set

struct Set: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Set/delete tag fields (KEY=VALUE; an empty value deletes the field)."
    )

    @Argument(help: "Media file") var file: String
    @Option(name: .shortAndLong, parsing: .upToNextOption,
            help: "Field assignments, e.g. -t ARTIST=Miles TITLE='So What'") var tag: [String] = []
    @Option(name: .shortAndLong, parsing: .upToNextOption,
            help: "Copy the value of another field (TARGET=SOURCE), e.g. -c ALBUMARTIST=ARTIST")
    var copy: [String] = []
    @Flag(name: .long, help: "Remove all existing fields first") var replaceAll = false
    @Flag(name: .customLong("id3v23"),
          help: "Write ID3v2.3 instead of ID3v2.4 (for old players; MP3, WAV, AIFF, DSF)")
    var id3v23 = false
    @Flag(name: .long, help: "Preview changes without writing") var dryRun = false
    @Flag(name: .long, help: "Output as JSON") var json = false
    @OptionGroup var safeMode: SafeModeOptions

    func run() throws {
        safeMode.apply()
        guard !tag.isEmpty || !copy.isEmpty else {
            throw ValidationError("Provide at least one -t KEY=VALUE or -c TARGET=SOURCE.")
        }
        let url = try resolveWritableFile(file, kind: .audio)
        // Gelesen wird vorab; geschrieben wird ausschließlich über den
        // atomaren Weg in `TagFile.write`, nie in-place auf dem Original.
        // Inhalt und Stempel gehören zusammen: Verändert ein anderes Programm
        // die Datei WÄHREND des Lesens, passt der Stempel zu einer neueren
        // Fassung als der gelesene Inhalt — dann lieber abbrechen als auf
        // unklarer Grundlage entscheiden.
        let snapshot = try FileSnapshot.capture(at: url) {
            try TagFile.read(at: url)
        }
        let existing = snapshot.value

        var properties: [TagProperty] = replaceAll ? [] : existing.properties
        for assignment in tag {
            guard let eq = assignment.firstIndex(of: "=") else {
                throw ValidationError("Invalid assignment (expected KEY=VALUE): \(assignment)")
            }
            let rawKey = String(assignment[..<eq])
            guard !rawKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ValidationError("Invalid assignment (the key must not be empty): \(assignment)")
            }
            let key = rawKey.uppercased()
            var value = String(assignment[assignment.index(after: eq)...])
            // Feste Felder (ReplayGain, R128, Podcast) prüfen und in die
            // Speicherform bringen — ein ungültiger Wert endet hier mit
            // Feldname und Exit 1, bevor Sicherung oder Datei angefasst werden.
            if !value.isEmpty {
                value = try FixedFields.normalized(key: key, value: value)
            }
            // Bestehende Werte des Keys entfernen; nicht-leerer Wert wird neu gesetzt.
            properties.removeAll { $0.key == key }
            if !value.isEmpty {
                properties.append(TagProperty(key: key, value: value))
            }
        }
        // Kopier-Zuweisungen NACH den direkten Zuweisungen: pro Datei werden
        // ALLE Werte der Quelle übernommen (mehrwertige Felder bleiben ganz).
        var warnings: [String] = []
        for assignment in copy {
            guard let eq = assignment.firstIndex(of: "=") else {
                throw ValidationError("Invalid copy assignment (expected TARGET=SOURCE): \(assignment)")
            }
            let rawTarget = String(assignment[..<eq])
            let rawSource = String(assignment[assignment.index(after: eq)...])
            guard !rawTarget.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !rawSource.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ValidationError(
                    "Invalid copy assignment (target and source must not be empty): \(assignment)")
            }
            let target = rawTarget.uppercased()
            let source = rawSource.uppercased()
            let values = properties.filter { $0.key == source }.map(\.value)
            guard !values.isEmpty else {
                let note = "source \(source) is empty — \(target) unchanged"
                warnings.append(note)
                if !json {
                    FileHandle.standardError.write(Data("Note: \(note)\n".utf8))
                }
                continue
            }
            properties.removeAll { $0.key == target }
            properties.append(contentsOf: values.map { TagProperty(key: target, value: $0) })
        }

        // Gezählt und geschrieben wird nur, was sich wirklich ändert: Ein
        // semantischer No-op (alle Sollwerte entsprechen dem Dateizustand)
        // darf weder Dateiidentität/Zeitstempel anfassen noch eine Sicherung
        // erzeugen — und die Meldung soll die echte Änderungszahl nennen.
        let before = TagProperty.valuesByKey(existing.properties)
        let after = TagProperty.valuesByKey(properties)
        // Swift.Set: "Set" ist in dieser Datei der Name des CLI-Befehls.
        let changedKeys = Swift.Set(before.keys).union(after.keys)
            .filter { (before[$0] ?? []) != (after[$0] ?? []) }
            .sorted()
        // Eine ausdrücklich verlangte ID3-Version ist selbst eine Änderung,
        // auch wenn die Tagwerte schon passen. Andere Formate bleiben unberührt.
        let changesID3Version = id3v23 && existing.layers.contains {
            $0.kind == .id3v2 && $0.present && $0.version != 3
        }
        guard !changedKeys.isEmpty || changesID3Version else {
            // Der Vergleich beruht auf dem Lesestand von oben. Erst die
            // Stempel-Prüfung macht die Erfolgsmeldung ehrlich: Hat ein anderes
            // Programm die Datei inzwischen auf einen abweichenden Wert
            // gesetzt, wäre "0 field(s) changed" eine falsche Zusicherung —
            // der gewünschte Sollwert stünde gar nicht in der Datei.
            try snapshot.requireCurrent(at: url)
            if json {
                try printJSON(CLIWriteReport(
                    command: "set", dryRun: dryRun,
                    results: [CLIWriteItem(
                        file: url.path, status: "unchanged",
                        changedKeys: [], backupCreated: false)],
                    warnings: warnings))
            } else {
                print("OK \(url.lastPathComponent): 0 field(s) changed")
            }
            return
        }
        // Bekannte Formatbeschränkungen (z. B. Tracker-Module) bereits vor dem
        // Dry-Run-Zweig prüfen, damit `--dry-run` keine später abgelehnten Felder zusichert.
        if let allowedKeys = MediaFormats.writableTagKeys(for: url) {
            let unsupported = changedKeys.filter { key in
                !allowedKeys.contains(key) && !(after[key] ?? []).isEmpty
            }
            if !unsupported.isEmpty {
                throw TagError.propertiesRejected(count: unsupported.count)
            }
        }
        try snapshot.requireCurrent(at: url)
        let details: [String: String]? = changesID3Version ? ["id3Version": "2.3"] : nil
        if dryRun {
            if json {
                try printJSON(CLIWriteReport(
                    command: "set", dryRun: true,
                    results: [CLIWriteItem(
                        file: url.path, status: "would-change",
                        changedKeys: changedKeys, backupCreated: false, details: details)],
                    warnings: warnings))
            } else {
                let versionNote = changesID3Version ? "; would write ID3v2.3" : ""
                print("DRY RUN \(url.lastPathComponent): \(changedKeys.count) field(s) would change\(versionNote)")
            }
            return
        }
        let backupTracker = CLIBackupTracker()
        try TrashBackup.shared.backUp(url, reason: BackupReason.tags)
        try TagFile.write(properties: properties, to: url, expecting: snapshot.stamp,
                          id3Version: id3v23 ? .v23 : .v24)
        if json {
            try printJSON(CLIWriteReport(
                command: "set", dryRun: false,
                results: [CLIWriteItem(
                    file: url.path, status: "changed",
                    changedKeys: changedKeys, backupCreated: backupTracker.created, details: details)],
                warnings: warnings))
        } else {
            let versionNote = changesID3Version ? "; ID3v2.3 written" : ""
            print("OK \(url.lastPathComponent): \(changedKeys.count) field(s) changed\(versionNote)")
        }
    }
}

// MARK: - cover

struct Cover: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Export, set, remove, analyze, convert cover art; folder covers.",
        subcommands: [Export.self, CoverSet.self, Remove.self,
                      // Cover-Werkzeuge, Code in CoverToolCommands.swift
                      CoverInfo.self, CoverConvert.self, CoverFromFolder.self, CoverToFolder.self]
    )

    struct Export: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "export", abstract: "Export embedded images to files.")

        @Argument(help: "Media file") var file: String
        @Option(name: .shortAndLong, help: "Target directory (default: next to the file)") var output: String?
        @Flag(name: .long, help: "Output as JSON") var json = false

        func run() throws {
            let url = try resolveFile(file)
            let data = try TagFile.read(at: url)
            guard !data.artworks.isEmpty else {
                throw ValidationError("No embedded images in \(url.lastPathComponent)")
            }
            let outDir = output.map { URL(fileURLWithPath: $0) }
                ?? url.deletingLastPathComponent()
            let exports = data.artworks.enumerated().map { i, art in
                let ext: String
                switch art.resolvedMimeType {
                case "image/png": ext = "png"
                case "image/gif": ext = "gif"
                case "image/webp": ext = "webp"
                case "image/bmp": ext = "bmp"
                case "image/jpeg": ext = "jpg"
                default: ext = "bin"
                }
                let base = url.deletingPathExtension().lastPathComponent
                let suffix = data.artworks.count > 1 ? "-\(i + 1)" : ""
                let target = outDir.appendingPathComponent("\(base)-cover\(suffix).\(ext)")
                return (art: art, target: target)
            }
            // Erst alle Kollisionen prüfen, damit ein späteres Cover nicht nach
            // bereits geschriebenen Vorgängern zum Teil-Export führt.
            for export in exports where FileManager.default.fileExists(atPath: export.target.path) {
                throw ValidationError("Output file already exists: \(export.target.path)")
            }
            var items: [CLIWriteItem] = []
            for export in exports {
                do {
                    // Die exklusive Schreiboption schließt auch das Rennen
                    // zwischen Vorprüfung und tatsächlichem Anlegen der Datei.
                    try export.art.data.write(to: export.target, options: .withoutOverwriting)
                } catch where FileManager.default.fileExists(atPath: export.target.path) {
                    throw ValidationError("Output file already exists: \(export.target.path)")
                }
                if json {
                    items.append(CLIWriteItem(
                        file: url.path, target: export.target.path, status: "exported",
                        backupCreated: false,
                        details: ["bytes": String(export.art.data.count), "mimeType": export.art.resolvedMimeType]))
                } else {
                    print(export.target.path)
                }
            }
            if json {
                try printJSON(CLIWriteReport(command: "cover export", dryRun: false, results: items))
            }
        }
    }

    struct CoverSet: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "set", abstract: "Set cover art (replaces existing images).")

        @Argument(help: "Media file") var file: String
        @Argument(help: "Image file (jpg/png/…)") var image: String
        @Flag(name: .long, help: "Output as JSON") var json = false
        @OptionGroup var safeMode: SafeModeOptions

        func run() throws {
            safeMode.apply()
            let url = try resolveWritableFile(file, kind: .audio)
            let imageURL = try resolveFile(image)
            // Ausgangsstand der Zieldatei, bevor irgendetwas anderes gelesen
            // wird. Der Stempel wandert bis in den atomaren Austausch: Wird die
            // Datei zwischen Sicherung und rename ersetzt (oder ein Symlink
            // umgebogen), bricht das Schreiben ab, statt eine fremde, nicht
            // gesicherte Fassung zu überschreiben.
            guard let stamp = FileStamp.current(of: url) else {
                throw TagError.cannotOpen(path: url.path)
            }
            let imageData = try Data(contentsOf: imageURL)
            guard let mime = Artwork.sniffMimeType(from: imageData) else {
                throw ValidationError("Unsupported cover image: \(imageURL.path)")
            }
            let artwork = Artwork(data: imageData, pictureType: "Front Cover")
            try FileStamp.requireUnchanged(stamp, at: url)
            let backupTracker = CLIBackupTracker()
            try TrashBackup.shared.backUp(url, reason: BackupReason.cover)
            try TagFile.write(artworks: [artwork], to: url, expecting: stamp)
            if json {
                try printJSON(CLIWriteReport(
                    command: "cover set", dryRun: false,
                    results: [CLIWriteItem(
                        file: url.path, status: "changed", backupCreated: backupTracker.created,
                        details: ["bytes": String(imageData.count), "mimeType": mime])]))
            } else {
                print("OK \(url.lastPathComponent): cover set (\(imageData.count) bytes)")
            }
        }
    }

    struct Remove: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "remove", abstract: "Remove all embedded images.")

        @Argument(help: "Media file") var file: String
        @Flag(name: .long, help: "Output as JSON") var json = false
        @OptionGroup var safeMode: SafeModeOptions

        func run() throws {
            safeMode.apply()
            let url = try resolveWritableFile(file, kind: .audio)
            // Gleiche Absicherung wie bei `cover set`: Gesichert und
            // geschrieben werden muss dieselbe Dateifassung.
            guard let stamp = FileStamp.current(of: url) else {
                throw TagError.cannotOpen(path: url.path)
            }
            let backupTracker = CLIBackupTracker()
            try TrashBackup.shared.backUp(url, reason: BackupReason.cover)
            try TagFile.write(artworks: [], to: url, expecting: stamp)
            if json {
                try printJSON(CLIWriteReport(
                    command: "cover remove", dryRun: false,
                    results: [CLIWriteItem(file: url.path, status: "removed", backupCreated: backupTracker.created)]))
            } else {
                print("OK \(url.lastPathComponent): images removed")
            }
        }
    }
}

// MARK: - info

struct Info: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Show the full technical report via mediainfo."
    )

    @Argument(help: "Media file") var file: String
    @Flag(name: .long, help: "Output as JSON") var json = false

    func run() throws {
        let url = try resolveFile(file)
        let detected = try MediaFormats.detect(url)
        let output: MediaInfoReader.Output = json ? .json : (detected == nil ? .both : .text)
        let report = try MediaInfoReader.read(url: url, output: output)
        if detected == nil, !report.hasRecognizedFormat {
            throw TagError.cannotOpen(path: url.path)
        }
        if json {
            try printJSON(report.tracks)
        } else {
            print(report.text)
        }
    }
}
