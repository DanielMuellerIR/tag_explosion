// Unversehrtheit der bearbeiteten Dateien — der Kern des abgesicherten Modus.
//
// Diese Tests prüfen nicht, ob ein Tag richtig ankommt (das machen die
// Roundtrip-Tests), sondern ob die Datei einen Schreibvorgang unbeschadet
// übersteht: Nutzdaten unverändert, Original bytegleich bei jedem Fehler,
// keine halb geschriebenen Zustände. Sie ersetzen das, was sonst nur
// menschliches Ausprobieren finden würde.
import Foundation
import TagExplosionTestSupport
import Testing
@testable import TagExplosionCore

@Suite("Unversehrtheit", .serialized)
struct FileIntegrityTests {

    // MARK: - Nutzdaten

    private static let ffmpegPath: String? = {
        #if os(Windows)
        return try? ExternalToolRunner.locateTool(
            candidates: ExternalToolRunner.windowsToolCandidates("ffmpeg"),
            name: "ffmpeg"
        )
        #else
        return ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/usr/bin/ffmpeg"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
        #endif
    }()

    /// Nur ein fehlendes Werkzeug darf Prüfungen deaktivieren. Ein installiertes
    /// ffmpeg, das die Datei nicht dekodieren kann, lässt die Prüfung scheitern.
    static let ffmpegAvailable = ffmpegPath != nil

    /// Prüfsumme des reinen Audiostreams (ohne Tags/Container-Metadaten).
    static func audioStreamChecksum(of url: URL) -> String? {
        guard let ffmpeg = ffmpegPath,
              let result = try? runCapturedProcess(executable: ffmpeg,
                  arguments: ["-nostdin", "-v", "error", "-i", url.path, "-map", "0:a", "-f", "md5", "-"],
                  currentDirectory: TagxTestProcess.repoRoot),
              result.status == 0 else { return nil }
        return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @Test("Tag-Schreiben lässt den Audiostream unverändert",
          .enabled(if: Self.ffmpegAvailable, "ffmpeg fehlt"),
          arguments: ["sample.mp3", "sample.m4a", "sample.flac", "sample.ogg", "sample.wav"])
    func audioPayloadSurvivesTagWrite(format: String) throws {
        let url = try Fixtures.workingCopy(format)
        let before = try #require(Self.audioStreamChecksum(of: url))

        try TagFile.write(properties: [
            TagProperty(key: "ARTIST", value: "Nach dem Schreiben gleich"),
            TagProperty(key: "TITLE", value: "Ümläute und 🎧"),
        ], artworks: [Artwork(data: try Fixtures.coverData("cover.jpg"),
                              pictureType: "Front Cover")], to: url)

        // Genau das ist der Kern: Die Tags ändern sich, die Musik nicht.
        #expect(Self.audioStreamChecksum(of: url) == before)
        #expect(try TagFile.read(at: url).firstValue(for: "ARTIST") == "Nach dem Schreiben gleich")
    }

    // MARK: - Fehler während des Schreibens

    @Test("Abbruch in der Prüfung lässt das Original bytegleich",
          arguments: ["sample.mp3", "sample.flac", "sample.m4a"])
    func failedValidationKeepsOriginal(format: String) throws {
        let url = try Fixtures.workingCopy(format)
        let before = try Data(contentsOf: url)

        #expect(throws: TagError.self) {
            try AtomicFileRewrite.run(url: url) { temp in
                // Vollständig gültiger Schreibvorgang auf der Kopie …
                try TagFile.write(properties: [TagProperty(key: "ARTIST", value: "X")], to: temp)
            } validate: { _ in
                // … der erst in der Prüfung scheitert.
                throw TagError.saveFailed(path: url.path)
            }
        }

        #expect(try Data(contentsOf: url) == before)
    }

    @Test("Schreibgeschützte Datei wird nicht angefasst")
    func readOnlyFileIsRejected() throws {
        let url = try Fixtures.workingCopy("sample.mp3")
        let before = try Data(contentsOf: url)
        try TestFiles.setReadOnly(url, true)
        defer {
            try? TestFiles.setReadOnly(url, false)
        }

        #expect(throws: TagError.self) {
            try TagFile.write(properties: [TagProperty(key: "ARTIST", value: "X")], to: url)
        }
        #expect(try Data(contentsOf: url) == before)
    }

    #if os(macOS)
    @Test("Finder-Sperre bleibt erhalten und wird vor der Mutation erkannt")
    func finderLockedFileIsRejected() throws {
        let url = try Fixtures.workingCopy("sample.mp3")
        let before = try Data(contentsOf: url)
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: url.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: url.path) }

        #expect(throws: TagError.readOnly(path: url.path)) {
            try AtomicFileRewrite.run(url: url) { _ in
                Issue.record("Backend darf eine gesperrte Datei nicht vorbereiten")
            } validate: { _ in }
        }
        #expect(try Data(contentsOf: url) == before)
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        #expect((attributes[.immutable] as? NSNumber)?.boolValue == true)
    }
    #endif

    @Test("Spät entzogene Schreibrechte verhindern den Austausch")
    func permissionsChangeBeforeReplace() throws {
        let url = try Fixtures.workingCopy("sample.mp3")
        let before = try Data(contentsOf: url)
        defer { try? TestFiles.setReadOnly(url, false) }

        #expect(throws: TagError.readOnly(path: url.path)) {
            try AtomicFileRewrite.run(url: url, replacingOriginal: true) {
                try TestFiles.setReadOnly(url, true)
            } mutate: { temporary in
                try Data("geprüfte Ersatzbytes".utf8).write(to: temporary)
            } validate: { _ in }
        }
        #expect(try Data(contentsOf: url) == before)
    }

    #if !os(Windows)
    @Test("Schreibgeschützter Ordner bricht vor jeder Änderung ab")
    func readOnlyDirectoryIsRejected() throws {
        let url = try Fixtures.workingCopy("sample.mp3")
        let directory = url.deletingLastPathComponent()
        let before = try Data(contentsOf: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o555],
                                              ofItemAtPath: directory.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755],
                                                   ofItemAtPath: directory.path)
        }

        // Die Geschwisterkopie kann nicht entstehen — also wird gar nicht erst
        // geschrieben.
        #expect(throws: TagError.self) {
            try TagFile.write(properties: [TagProperty(key: "ARTIST", value: "X")], to: url)
        }
        #expect(try Data(contentsOf: url) == before)
    }
    #endif

    @Test("Voller Datenträger bricht ab, statt die Datei zu beschädigen",
          .enabled(if: TestVolume.isSupported, "hdiutil nicht verfügbar"))
    func fullVolumeIsRejected() throws {
        let volume = try TestVolume(megabytes: 12)
        defer { volume.detach() }

        let url = volume.mountPoint.appendingPathComponent("sample.mp3")
        try FileManager.default.copyItem(
            at: Fixtures.directory.appendingPathComponent("sample.mp3"), to: url)
        let before = try Data(contentsOf: url)
        try volume.fillRemainingSpace()

        #expect(throws: TagError.self) {
            try TagFile.write(properties: [TagProperty(key: "ARTIST", value: "X")], to: url)
        }
        #expect(try Data(contentsOf: url) == before)
    }

    @Test("Atomare Neuanlage erhält fremde Ziele und räumt jeden Zwischenstand auf",
          arguments: ["success", "dry-run", "mutation", "validation", "hook", "collision", "symlink"])
    func createPublishesOnlyValidatedNewFiles(scenario: String) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-create-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let target = directory.appendingPathComponent("neu.txt")
        let foreign = directory.appendingPathComponent("fremd.txt")
        let bytes = Data("neuer Stand".utf8)
        let foreignBytes = Data("fremder Stand".utf8)
        var hookCalled = false
        do {
            try AtomicFileRewrite.create(url: target, replacingOriginal: scenario != "dry-run") {
                hookCalled = true
                if scenario == "hook" { throw TagError.saveFailed(path: target.path) }
                if scenario == "collision" { try foreignBytes.write(to: target) }
                if scenario == "symlink" {
                    try foreignBytes.write(to: foreign)
                    try FileManager.default.createSymbolicLink(at: target, withDestinationURL: foreign)
                }
            } mutate: {
                try bytes.write(to: $0)
                if scenario == "mutation" { throw TagError.saveFailed(path: target.path) }
            } validate: {
                let actual = try Data(contentsOf: $0)
                #expect(actual == bytes)
                if scenario == "validation" { throw TagError.saveFailed(path: target.path) }
            }
            #expect(scenario == "success" || scenario == "dry-run")
        } catch let error as TagError {
            let expected: TagError = ["collision", "symlink"].contains(scenario)
                ? .fileChangedOnDisk(path: target.path) : .saveFailed(path: target.path)
            #expect(error == expected)
            #expect(scenario != "success" && scenario != "dry-run")
        }
        #expect(hookCalled == ["success", "hook", "collision", "symlink"].contains(scenario))
        if scenario == "success" {
            #expect(try Data(contentsOf: target) == bytes)
        } else if ["collision", "symlink"].contains(scenario) {
            #expect(try Data(contentsOf: target) == foreignBytes)
        } else {
            #expect(!FileManager.default.fileExists(atPath: target.path))
        }
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(!names.contains { $0.contains(".tagx-") })
    }

    // MARK: - Kaputte und feindselige Eingaben

    @Test("Unbrauchbare Dateien werfen einen Fehler, statt zu beschädigen",
          arguments: ["leer", "abgeschnitten", "zufall", "falsche-endung"])
    func brokenInputsFailCleanly(variant: String) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-broken-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("kaputt.mp3")

        let source = try Data(contentsOf: Fixtures.directory.appendingPathComponent("sample.mp3"))
        let content: Data
        switch variant {
        case "leer": content = Data()
        case "abgeschnitten": content = source.prefix(source.count / 3)
        case "zufall": content = Data((0..<4096).map { _ in UInt8.random(in: 0...255) })
        default: content = try Data(contentsOf: Fixtures.directory
            .appendingPathComponent("cover.png")) // PNG mit .mp3-Endung
        }
        try content.write(to: url)

        // Lesen darf scheitern, aber niemals abstürzen.
        _ = try? TagFile.read(at: url)

        // Beim Schreiben gilt entweder-oder: Entweder der Versuch scheitert und
        // die Datei bleibt bytegleich, oder er gelingt — dann muss das Ergebnis
        // auch wieder lesbar sein. Ein Zustand dazwischen wäre der Datenverlust,
        // den es zu verhindern gilt.
        do {
            try TagFile.write(properties: [TagProperty(key: "ARTIST", value: "X")], to: url)
            #expect(throws: Never.self) { _ = try TagFile.read(at: url) }
        } catch {
            #expect(try Data(contentsOf: url) == content)
        }
    }

    @Test("Dateinamen mit führendem Bindestrich werden nicht als Option gelesen")
    func leadingDashFileNameIsSafe() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-dash-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("-delete_original.jpg")
        try FileManager.default.copyItem(
            at: Fixtures.directory.appendingPathComponent("cover.jpg"), to: url)

        // exiftool würde ein Argument mit führendem "-" als Option lesen. Der
        // Core übergibt deshalb immer den absoluten Pfad.
        let toolArg = MediaInfoReader.toolArgument(for: url)
        #if os(Windows)
        #expect(!toolArg.hasPrefix("-"))
        #expect(toolArg.count >= 3 && toolArg[toolArg.index(after: toolArg.startIndex)] == ":")
        #else
        #expect(toolArg.hasPrefix("/"))
        #endif
        var fields = try ExifTool.readCoreFields(url: url)
        fields.title = "Bindestrich"
        try ExifTool.writeCoreFields(url: url, fields: fields,
                                     original: try ExifTool.readCoreFields(url: url))
        #expect(try ExifTool.readCoreFields(url: url).title == "Bindestrich")
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test("Sonderzeichen im Pfad und in den Werten überstehen den Schreibweg")
    func unusualPathsAndValues() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-öäü 漢字 🎵-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("stück nr. 1.mp3")
        try FileManager.default.copyItem(
            at: Fixtures.directory.appendingPathComponent("sample.mp3"), to: url)

        let value = String(repeating: "Straße 🎼 ", count: 200)
        try TagFile.write(properties: [TagProperty(key: "TITLE", value: value)], to: url)
        #expect(try TagFile.read(at: url).firstValue(for: "TITLE") == value)
    }

    // MARK: - Fremde Änderungen

    @Test("Eine von außen geänderte Datei wird erkannt")
    func externalChangeIsDetected() throws {
        let url = try Fixtures.workingCopy("sample.mp3")
        let stamp = try #require(FileStamp.current(of: url))
        try FileStamp.requireUnchanged(stamp, at: url) // unverändert: kein Fehler

        // Fremdes Programm schreibt dazwischen.
        try TagFile.write(properties: [TagProperty(key: "ARTIST", value: "Fremd")], to: url)

        #expect(throws: TagError.fileChangedOnDisk(path: url.path)) {
            try FileStamp.requireUnchanged(stamp, at: url)
        }
    }

    @Test("Auch eine gleich große Ersetzung mit erhaltener Änderungszeit fällt auf")
    func sameSizeSameMtimeReplacementIsDetected() throws {
        // Größe + Änderungszeit allein reichen nicht: Ein Programm kann eine
        // Datei atomar durch eine gleich große ersetzen und die mtime exakt
        // wiederherstellen. Erst die Inode im Stempel macht das sichtbar.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("tagx-stamp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("original.bin")
        let originalData = Data("gleicher Inhalt".utf8)
        try originalData.write(to: url)

        // Fremde Ersetzung: gleicher Inhalt und damit gleiche Größe. Beide
        // Dateien bekommen dieselbe ganzzahlige Sekunde als mtime (identische
        // Rundung im Dateisystem), erst DANACH wird der Stempel erhoben —
        // Größe und Zeit sind damit garantiert gleich, nur die Inode wechselt.
        let replacement = url.deletingLastPathComponent()
            .appendingPathComponent("ersatz.mp3")
        try originalData.write(to: replacement)
        let sharedDate = Date(timeIntervalSince1970: 1_700_000_000)
        for path in [url.path, replacement.path] {
            try FileManager.default.setAttributes([.modificationDate: sharedDate],
                                                  ofItemAtPath: path)
        }
        let snapshot = try FileSnapshot.capture(at: url) { try Data(contentsOf: url) }
        let stamp = snapshot.stamp
        try TestFiles.replaceAtomically(url, with: replacement)

        let after = try #require(FileStamp.current(of: url))
        #expect(after.size == stamp.size)
        #expect(after.modified == stamp.modified)
        #expect(throws: TagError.fileChangedOnDisk(path: url.path)) {
            try snapshot.requireCurrent(at: url)
        }
    }

    @Test("Atomarer Schreibweg ändert keinen zweiten Hardlink")
    func atomicRewriteLeavesSecondHardlinkOnPreviousVersion() throws {
        let url = try Fixtures.workingCopy("sample.mp3")
        let link = url.deletingLastPathComponent().appendingPathComponent("zweiter-link.mp3")
        try TestFiles.createHardLink(at: link, to: url)
        let linkedBytesBefore = try Data(contentsOf: link)
        let sharedStamp = try #require(FileStamp.current(of: url))
        #expect(FileStamp.current(of: link)?.hasSameFileIdentity(as: sharedStamp) == true)

        try TagFile.write(
            properties: [TagProperty(key: "TITLE", value: "Nur am Zielpfad neu")],
            to: url, expecting: sharedStamp)

        // rename ersetzt nur den Verzeichniseintrag von `url`. Der zweite
        // Hardlink bleibt bewusst auf der vorigen Inode und ist bytegleich.
        #expect(try Data(contentsOf: link) == linkedBytesBefore)
        #expect(try TagFile.read(at: url).firstValue(for: "TITLE") == "Nur am Zielpfad neu")
        #expect(try TagFile.read(at: link).firstValue(for: "TITLE")
                != "Nur am Zielpfad neu")
        let newStamp = try #require(FileStamp.current(of: url))
        #expect(!newStamp.hasSameFileIdentity(as: sharedStamp))
        #expect(FileStamp.current(of: link)?.hasSameFileIdentity(as: sharedStamp) == true)
    }

    @Test("Über eine Verknüpfung geöffnete Datei meldet keinen Scheinkonflikt")
    func stampOfSymlinkDescribesTheTargetFile() throws {
        // Der Stempel enthält jetzt auch die Inode. `attributesOfItem` folgt
        // einer Verknüpfung aber nicht — ohne Auflösung beschriebe der Stempel
        // die Verknüpfung (eigene Inode, eigene Größe), während der atomare
        // Austausch am aufgelösten Ziel prüft. Jedes Speichern über eine
        // Verknüpfung meldete dann einen Konflikt, den es nicht gibt.
        let real = try Fixtures.workingCopy("sample.mp3")
        let link = real.deletingLastPathComponent().appendingPathComponent("verweis.mp3")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)

        let viaLink = try #require(FileStamp.current(of: link))
        #expect(viaLink == FileStamp.current(of: real))

        // Und der Schreibweg läuft mit genau diesem Stempel durch.
        try TagFile.write(properties: [TagProperty(key: "ARTIST", value: "Über Verweis")],
                          to: link, expecting: viaLink)
        #expect(try TagFile.read(at: link).firstValue(for: "ARTIST") == "Über Verweis")
        // Geschrieben wurde die Zieldatei; die Verknüpfung bleibt eine.
        #expect(try TagFile.read(at: real).firstValue(for: "ARTIST") == "Über Verweis")
        let linkTarget = try FileManager.default.destinationOfSymbolicLink(atPath: link.path)
        #expect(URL(fileURLWithPath: linkTarget).standardizedFileURL == real.standardizedFileURL)
    }

    @Test("Fremde Änderung während des Schreibvorgangs bricht vor dem Austausch ab")
    func externalChangeDuringRewriteAbortsBeforeRename() throws {
        // Die frühe Stempel-Prüfung vor dem Backup deckt nur den Beginn ab.
        // Ändert ein anderes Programm die Datei, WÄHREND die Geschwisterkopie
        // beschrieben und geprüft wird, muss der Austausch trotzdem
        // unterbleiben — sonst verwirft rename genau diese fremde Änderung.
        let url = try Fixtures.workingCopy("sample.mp3")
        let stamp = try #require(FileStamp.current(of: url))
        let foreignContent = Data("fremder Stand während der Mutation".utf8)

        #expect(throws: TagError.fileChangedOnDisk(path: url.path)) {
            try AtomicFileRewrite.run(url: url, expecting: stamp) { temp in
                // Gültige Mutation auf der Kopie …
                try TagFile.write(properties: [TagProperty(key: "ARTIST", value: "X")], to: temp)
                // … und genau jetzt schreibt ein anderes Programm das Original.
                try foreignContent.write(to: url)
            } validate: { _ in }
        }

        // Die fremde Änderung hat überlebt; unser Stand wurde nicht daraufgelegt.
        #expect(try Data(contentsOf: url) == foreignContent)

        // Gegenprobe: Ohne fremde Änderung läuft derselbe Weg durch.
        let calm = try Fixtures.workingCopy("sample.mp3")
        let calmStamp = try #require(FileStamp.current(of: calm))
        try TagFile.write(properties: [TagProperty(key: "ARTIST", value: "Ruhig")],
                          to: calm, expecting: calmStamp)
        #expect(try TagFile.read(at: calm).firstValue(for: "ARTIST") == "Ruhig")
    }
}

/// Ein kleines, im Test erzeugtes Dateisystem — nur so lässt sich „Datenträger
/// voll" ohne Rateversuche prüfen.
struct TestVolume {
    let image: URL
    let mountPoint: URL

    static var isSupported: Bool {
        FileManager.default.isExecutableFile(atPath: "/usr/bin/hdiutil")
    }

    init(megabytes: Int) throws {
        image = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-volume-\(UUID().uuidString).dmg")
        let name = "TagxTest\(UUID().uuidString.prefix(8))"
        try TestVolume.run("/usr/bin/hdiutil",
                           ["create", "-quiet", "-size", "\(megabytes)m", "-fs", "HFS+",
                            "-volname", name, image.path])
        let output = try TestVolume.run("/usr/bin/hdiutil",
                                        ["attach", "-quiet", "-nobrowse", image.path])
        _ = output
        mountPoint = URL(fileURLWithPath: "/Volumes/\(name)")
        guard FileManager.default.fileExists(atPath: mountPoint.path) else {
            throw TagError.cannotOpen(path: mountPoint.path)
        }
    }

    /// Belegt den restlichen Platz, damit keine Kopie mehr entstehen kann.
    func fillRemainingSpace() throws {
        let filler = mountPoint.appendingPathComponent("filler.bin")
        let handle = FileManager.default.createFile(atPath: filler.path, contents: nil)
        guard handle, let file = FileHandle(forWritingAtPath: filler.path) else { return }
        defer { try? file.close() }
        let block = Data(repeating: 0, count: 256 * 1024)
        while true {
            do { try file.write(contentsOf: block) } catch { break }
        }
    }

    func detach() {
        _ = try? TestVolume.run("/usr/bin/hdiutil", ["detach", "-quiet", "-force", mountPoint.path])
        try? FileManager.default.removeItem(at: image)
    }

    @discardableResult
    static func run(_ executable: String, _ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw TagError.toolFailed(name: executable, exitCode: process.terminationStatus,
                                      stderr: "")
        }
        return String(decoding: data, as: UTF8.self)
    }
}
