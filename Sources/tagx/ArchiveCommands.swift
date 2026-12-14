// tagx export / tagx import — Tags aller Medienarten als selbständige
// JSON-Datei sichern und wiederherstellen (Cover Base64-eingebettet).
import ArgumentParser
import Foundation
import TagExplosionCore

struct Export: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "export",
        abstract: "Export tags of the given files/folders as JSON (covers embedded).")

    @Argument(help: "Media files or folders (recursive)") var paths: [String]
    @Option(name: [.short, .customLong("output")], help: "Target JSON file") var output: String
    @Flag(name: .customLong("without-covers"),
          help: "Omit covers (much smaller file)") var withoutCovers = false
    @Flag(name: .long, help: "Output report as JSON") var json = false
    @OptionGroup var safeMode: SafeModeOptions

    func run() throws {
        safeMode.apply()
        let urls = paths.map { URL(fileURLWithPath: $0) }
        for url in urls where !FileManager.default.fileExists(atPath: url.path) {
            throw ValidationError("File not found: \(url.path)")
        }
        // Nur archivierbare Medienarten zählen und exportieren — sonst
        // meldete "OK n file(s)" auch Dateien, die das Archiv überspringt
        // (E-Rechnungen sind reine Anzeige).
        let candidates = MediaFormats.expandDetectedFiles(urls).files
        let files = candidates.filter {
            $0.format.allowsArchiving && MediaFormats.isArchivable(url: $0.url)
        }.map(\.url)
        guard !files.isEmpty else {
            let note = candidates.contains { $0.format.kind == .invoice } ? " (e-invoices are display-only)" : ""
            throw ValidationError("No archivable media files found\(note).")
        }
        let jsonURL = URL(fileURLWithPath: output)
        let backupTracker = CLIBackupTracker()
        do {
            // Die Core-Grenze prüft das Ziel genau einmal und weiterhin vor dem
            // ersten Medien-Lesezugriff.
            try TagArchiveIO.export(files: files, to: jsonURL, includeCovers: !withoutCovers)
        } catch {
            throw ValidationError(error.localizedDescription)
        }
        if json {
            try printJSON(CLIWriteReport(
                command: "export", dryRun: false,
                results: [CLIWriteItem(
                    file: jsonURL.path, status: "exported",
                    backupCreated: backupTracker.created,
                    details: [
                        "files": String(files.count),
                        "includesCovers": String(!withoutCovers),
                    ])]))
        } else {
            print("OK \(files.count) file(s) → \(jsonURL.path)")
        }
    }
}

struct Import: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "import",
        abstract: "Write tags back from an export/backup JSON file (matched via relative paths).")

    @Argument(help: "Export/backup JSON") var file: String
    @Flag(name: .long, help: "Only show what would change") var dryRun = false
    @Flag(name: .customLong("allow-external-targets"), help: "Allow resolved targets outside the archive directory after printing the complete target list")
    var allowExternalTargets = false
    @Flag(name: .long, help: "Output report as JSON") var json = false
    @OptionGroup var safeMode: SafeModeOptions

    struct ImportJSONReport: Codable {
        var schemaVersion: Int = 1
        var command: String = "import"
        var archive: String
        var dryRun: Bool
        var backupCreated: Bool
        var changed: [String]
        var unchanged: [String]
        var missing: [String]
        var extra: [String]
        var failures: [Failure]

        struct Failure: Codable {
            var file: String
            var message: String
        }
    }

    func run() throws {
        safeMode.apply()
        let jsonURL = try resolveFile(file)
        let archive = try TagArchiveIO.load(jsonURL)
        let base = jsonURL.deletingLastPathComponent()
        // Die Zielliste wird immer vorab aufgelöst und anschließend an `apply`
        // weitergereicht: Nur so fällt auf, wenn zwischen Prüfung und
        // Schreibweg ein Symlink auf eine andere Datei umgebogen wird.
        let targets = try TagArchiveIO.validatedTargets(
            archive, relativeTo: base, allowExternalTargets: allowExternalTargets)
        if allowExternalTargets {
            FileHandle.standardError.write(Data("Resolved import targets:\n".utf8))
            for target in targets {
                FileHandle.standardError.write(Data("  \(target.path)\n".utf8))
            }
        }
        let backupTracker = CLIBackupTracker()
        let report = try TagArchiveIO.apply(
            archive, relativeTo: base, dryRun: dryRun,
            approvedTargets: targets, allowExternalTargets: allowExternalTargets)

        if json {
            try printJSON(ImportJSONReport(
                archive: jsonURL.path,
                dryRun: dryRun,
                backupCreated: backupTracker.created,
                changed: report.applied,
                unchanged: report.unchanged,
                missing: report.missing,
                extra: report.extra,
                failures: report.failures.map { .init(file: $0.path, message: $0.message) }))
        } else {
            let verb = dryRun ? "WOULD CHANGE" : "CHANGED"
            for path in report.applied { print("\(verb) \(path)") }
            for path in report.unchanged { print("UNCHANGED \(path)") }
            for path in report.missing { print("MISSING \(path)") }
            for path in report.extra { print("NOT IN ARCHIVE \(path)") }
            for failure in report.failures {
                FileHandle.standardError.write(Data("ERROR \(failure.path): \(failure.message)\n".utf8))
            }
            print("\(report.applied.count) changed\(dryRun ? " (dry-run)" : ""), "
                + "\(report.unchanged.count) unchanged, \(report.missing.count) missing, "
                + "\(report.extra.count) not in archive, \(report.failures.count) failed")
        }

        // Skript-tauglich: unvollständige Wiederherstellung => Exit-Code 1.
        if !report.missing.isEmpty || !report.failures.isEmpty {
            throw ExitCode(1)
        }
    }
}
