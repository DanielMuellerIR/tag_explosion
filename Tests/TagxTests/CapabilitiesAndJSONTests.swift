// CLI-Regressionen für Selbstbeschreibung (`capabilities`), eingebettete Version,
// durchgängiges `--json`, `set --dry-run`, MediaInfo-/Validator-Overrides und stdin-Grenzen.
import ArgumentParser
import Foundation
import TagExplosionCore
import TagExplosionTestSupport
import Testing
@testable import tagx

@Suite("tagx capabilities und JSON-Vertrag", .serialized)
struct CapabilitiesAndJSONTests {

    private struct CapabilitiesPayload: Decodable {
        struct Command: Decodable {
            var path: [String]
            var json: Bool
            var mutates: Bool
            var writesByDefault: Bool
            var previewFlag: String?
            var applyFlag: String?
        }
        struct Tool: Decodable {
            var name: String
            var available: Bool
            var source: String
        }
        var schemaVersion: Int
        var version: String
        var platform: String
        var architecture: String
        var externalTools: [Tool]
        var commands: [Command]
    }

    private struct WriteReport: Decodable {
        struct Item: Decodable {
            var file: String
            var target: String?
            var status: String
            var changedKeys: [String]?
            var backupCreated: Bool?
            var details: [String: String]?
        }
        var schemaVersion: Int
        var command: String
        var dryRun: Bool
        var results: [Item]
        var warnings: [String]
    }

    private static var repoVersion: String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let raw = (try? String(contentsOf: root.appendingPathComponent("VERSION"), encoding: .utf8)) ?? ""
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @Test("Eingebettete Version stimmt unabhängig vom Arbeitsverzeichnis mit VERSION überein")
    func versionMatchesRepoFileOutsideRepoDirectory() throws {
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-version-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        // Fremde VERSION-Datei im Arbeitsverzeichnis darf das Ergebnis nicht verfälschen.
        try "99.99.99\n".write(to: temp.appendingPathComponent("VERSION"), atomically: true, encoding: .utf8)

        let result = try runCapturedProcess(
            executable: TagxTestProcess.binaryURL().path,
            arguments: ["--version"],
            currentDirectory: temp)
        #expect(result.status == 0)
        #expect(result.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == Self.repoVersion)
    }

    private static func executableCommandPaths(
        from subcommands: [ParsableCommand.Type],
        prefix: [String] = []
    ) -> [[String]] {
        var paths: [[String]] = []
        for command in subcommands {
            let name = command._commandName
            let path = prefix + [name]
            let children = command.configuration.subcommands
            if children.isEmpty {
                paths.append(path)
            } else {
                paths.append(contentsOf: executableCommandPaths(from: children, prefix: path))
            }
        }
        return paths
    }

    @Test("capabilities --json deckt dynamisch alle registrierten Tagx-Befehlspfade ab und jeder kennt --json")
    func capabilitiesCoversEveryCommandWithJSON() throws {
        let registeredPaths = Self.executableCommandPaths(from: Tagx.configuration.subcommands)
        let catalogPaths = Capabilities.commandCatalog().map(\.path)
        // Duplikate und vergessene/umbenannte Unterbefehle direkt gegen Tagx.configuration prüfen.
        #expect(Swift.Set(registeredPaths).count == registeredPaths.count)
        #expect(Swift.Set(catalogPaths).count == catalogPaths.count)
        #expect(Swift.Set(catalogPaths) == Swift.Set(registeredPaths))

        let result = try runTagx(arguments: ["capabilities", "--json"])
        #expect(result.status == 0, Comment(rawValue: result.stderr))
        let payload = try JSONDecoder().decode(CapabilitiesPayload.self, from: Data(result.stdout.utf8))
        #expect(payload.schemaVersion == 1)
        #expect(payload.version == Self.repoVersion)
        let payloadPaths = payload.commands.map(\.path)
        #expect(payloadPaths.count == registeredPaths.count)
        #expect(Swift.Set(payloadPaths) == Swift.Set(registeredPaths))

        for command in payload.commands {
            #expect(command.json == true, Comment(rawValue: "\(command.path.joined(separator: " ")) muss json=true tragen"))
            let help = try runTagx(arguments: command.path + ["--help"])
            #expect(help.status == 0, Comment(rawValue: "help fehlgeschlagen für \(command.path): \(help.stderr)"))
            #expect(help.stdout.contains("--json"),
                    Comment(rawValue: "tagx \(command.path.joined(separator: " ")) bietet --json nicht in --help an"))
        }
    }

    @Test("tagx set unterstützt --dry-run und --json ohne ungewollte Dateiänderung",
          .enabled(if: TagxFixtures.isAvailable, "Audio-Fixture fehlt (ffmpeg?)"))
    func setDryRunAndJSONContract() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-set-json-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("song.mp3")
        try FileManager.default.copyItem(at: try TagxFixtures.url("sample.mp3"), to: file)
        let originalBytes = try Data(contentsOf: file)

        let preview = try runTagx(arguments: [
            "set", file.path, "--no-backup", "-t", "ARTIST=Miles Davis", "--dry-run", "--json",
        ])
        #expect(preview.status == 0, Comment(rawValue: preview.stderr))
        #expect(try Data(contentsOf: file) == originalBytes)
        let previewReport = try JSONDecoder().decode(WriteReport.self, from: Data(preview.stdout.utf8))
        #expect(previewReport.command == "set")
        #expect(previewReport.dryRun == true)
        #expect(previewReport.results.first?.status == "would-change")
        #expect(previewReport.results.first?.changedKeys == ["ARTIST"])
        #expect(previewReport.results.first?.backupCreated == false)

        let written = try runTagx(arguments: [
            "set", file.path, "--no-backup", "-t", "ARTIST=Miles Davis", "--json",
        ])
        #expect(written.status == 0, Comment(rawValue: written.stderr))
        let writeReport = try JSONDecoder().decode(WriteReport.self, from: Data(written.stdout.utf8))
        #expect(writeReport.dryRun == false)
        #expect(writeReport.results.first?.status == "changed")
        #expect(writeReport.results.first?.changedKeys == ["ARTIST"])

        let unchanged = try runTagx(arguments: [
            "set", file.path, "--no-backup", "-t", "ARTIST=Miles Davis", "--json",
        ])
        #expect(unchanged.status == 0, Comment(rawValue: unchanged.stderr))
        let unchangedReport = try JSONDecoder().decode(WriteReport.self, from: Data(unchanged.stdout.utf8))
        #expect(unchangedReport.results.first?.status == "unchanged")
        #expect(unchangedReport.results.first?.changedKeys == [])
    }

    @Test("lookup --privacy --json liefert strukturiertes JSON ohne Netzzugriff")
    func lookupPrivacyJSON() throws {
        let result = try runTagx(arguments: ["lookup", "--privacy", "--json"])
        #expect(result.status == 0, Comment(rawValue: result.stderr))
        let object = try #require(
            try JSONSerialization.jsonObject(with: Data(result.stdout.utf8)) as? [String: Any])
        #expect(object["command"] as? String == "lookup")
        #expect(object["requiredEnvironment"] as? String == "TAGX_ONLINE=1")
        #expect((object["privacyNoticeEnglish"] as? String)?.isEmpty == false)
        #expect((object["privacyNoticeGerman"] as? String)?.isEmpty == false)
    }

    @Test("export --json und import --dry-run/--json liefern gültige JSON-Berichte",
          .enabled(if: TagxFixtures.isAvailable, "Audio-Fixture fehlt (ffmpeg?)"))
    func exportAndImportJSON() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-archive-json-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("song.mp3")
        try FileManager.default.copyItem(at: try TagxFixtures.url("sample.mp3"), to: file)
        let archive = directory.appendingPathComponent("tags.json")

        let exported = try runTagx(arguments: [
            "export", file.path, "-o", archive.path, "--no-backup", "--json",
        ])
        #expect(exported.status == 0, Comment(rawValue: exported.stderr))
        let exportReport = try JSONDecoder().decode(WriteReport.self, from: Data(exported.stdout.utf8))
        #expect(exportReport.command == "export")
        #expect(exportReport.results.first?.status == "exported")

        let imported = try runTagx(arguments: [
            "import", archive.path, "--dry-run", "--no-backup", "--json",
        ])
        #expect(imported.status == 0, Comment(rawValue: imported.stderr))
        let importObject = try #require(
            try JSONSerialization.jsonObject(with: Data(imported.stdout.utf8)) as? [String: Any])
        #expect(importObject["command"] as? String == "import")
        #expect(importObject["dryRun"] as? Bool == true)
    }

    @Test("TAGX_MEDIAINFO überschreibt die Werkzeugsuche und schlägt bei ungültigem Pfad fehl")
    func mediaInfoEnvironmentOverride() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-mediainfo-env-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        #if os(Windows)
        let fake = directory.appendingPathComponent("fake-mediainfo.exe")
        try FileManager.default.copyItem(at: try TagxTestProcess.binaryURL(), to: fake)
        #else
        let fake = directory.appendingPathComponent("fake-mediainfo")
        try "#!/bin/sh\necho '{\"media\":{\"track\":[]}}'\n".write(to: fake, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
        #endif

        let valid = try runTagx(
            arguments: ["capabilities", "--json"],
            environment: ["TAGX_MEDIAINFO": fake.path])
        #expect(valid.status == 0)
        let validPayload = try JSONDecoder().decode(CapabilitiesPayload.self, from: Data(valid.stdout.utf8))
        let validTool = try #require(validPayload.externalTools.first { $0.name == "mediainfo" })
        #expect(validTool.available == true)
        #expect(validTool.source == "environment")

        let invalid = try runTagx(
            arguments: ["capabilities", "--json"],
            environment: ["TAGX_MEDIAINFO": directory.appendingPathComponent("missing").path])
        #expect(invalid.status == 0)
        let invalidPayload = try JSONDecoder().decode(CapabilitiesPayload.self, from: Data(invalid.stdout.utf8))
        let invalidTool = try #require(invalidPayload.externalTools.first { $0.name == "mediainfo" })
        #expect(invalidTool.available == false)
    }

    @Test("validate-invoice ohne gebündelten Prüfer meldet einen klaren Fehler ohne Rückfall")
    func validateInvoiceWithoutBundleFailsCleanly() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-validate-missing-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let sample = directory.appendingPathComponent("invoice.xml")
        try "<Invoice/>".write(to: sample, atomically: true, encoding: .utf8)

        let missing = try runTagx(
            arguments: ["validate-invoice", sample.path, "--json"],
            environment: ["TAGX_VALIDATOR_BUNDLE": ""])
        #expect(missing.status == 64)
        #expect(missing.stderr.contains("TAGX_VALIDATOR_BUNDLE"))

        let badEnv = try runTagx(
            arguments: ["validate-invoice", sample.path, "--json"],
            environment: ["TAGX_VALIDATOR_BUNDLE": directory.appendingPathComponent("nope").path])
        #expect(badEnv.status != 0)

        // Leeres Verzeichnis darf in capabilities nicht als einsatzbereiter Prüfer gelten.
        let emptyBundle = directory.appendingPathComponent("empty-kosit")
        try FileManager.default.createDirectory(at: emptyBundle, withIntermediateDirectories: true)
        let caps = try runTagx(
            arguments: ["capabilities", "--json"],
            environment: ["TAGX_VALIDATOR_BUNDLE": emptyBundle.path])
        #expect(caps.status == 0)
        let capsObj = try #require(
            try JSONSerialization.jsonObject(with: Data(caps.stdout.utf8)) as? [String: Any])
        let validators = try #require(capsObj["validators"] as? [String: Any])
        #expect(validators["kositAvailable"] as? Bool == false)
        // Ohne vorhandenes Geschwisterverzeichnis PDFValidator muss pdfSource "unavailable" sein.
        #expect(validators["pdfAvailable"] as? Bool == false)
        #expect(validators["pdfSource"] as? String == "unavailable")
    }

    @Test("set --dry-run lehnt nicht speicherbare Tracker-Felder bereits in der Vorschau ab",
          .enabled(if: TagxFixtures.isAvailable, "Fixture fehlt"))
    func setDryRunRejectsUnsupportedTrackerKeys() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-mod-dryrun-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        // Minimale gültige ProTracker-MOD-Datei (1084 Bytes + M.K. Signatur ab Offset 1080).
        var modData = Data(count: 2048)
        modData.replaceSubrange(1080..<1084, with: Data("M.K.".utf8))
        let modFile = directory.appendingPathComponent("track.mod")
        try modData.write(to: modFile)

        let result = try runTagx(arguments: [
            "set", modFile.path, "--no-backup", "-t", "ARTIST=Unsupported", "--dry-run", "--json",
        ])
        #expect(result.status != 0)
    }
}
