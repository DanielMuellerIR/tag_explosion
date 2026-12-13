// Dateiauswahl darf nicht vom Aufrufweg abhängen: Finder-Ordner, einzelne
// Datei und Symlink müssen dieselbe, sortierte Liste ergeben.
import Foundation
import Testing
@testable import TagExplosionCore

@Suite("MediaFormats")
struct MediaFormatsTests {
    @Test("Nur explizites Öffnen erkennt NFO ohne oder mit falscher Endung")
    func explicitDetectionAndWriteBoundary() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-detection-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let bytes = Data("<movie><title>Probe</title></movie>".utf8)
        let matching = directory.appendingPathComponent("normal.nfo")
        let extensionless = directory.appendingPathComponent("ohne-endung")
        let mismatch = directory.appendingPathComponent("falsche-endung.epub")
        for url in [matching, extensionless, mismatch] { try bytes.write(to: url) }

        #expect(MediaFormats.expandDetectedFiles([directory]).files.count == 2)
        let correct = try #require(try MediaFormats.detect(matching))
        #expect(correct.kind == .sidecar && correct.detectionSource == .extensionMatch)
        #expect(correct.allowsWriting && correct.allowsArchiving)

        for url in [extensionless, mismatch] {
            let detected = try #require(try MediaFormats.detect(url))
            #expect(detected.kind == .sidecar && detected.subformat == "nfo")
            #expect(detected.hasExtensionMismatch && detected.detectionSource == .contentSniff)
            #expect(!detected.allowsWriting && !MediaFormats.isArchivable(url: url))
            let archive = try TagArchiveIO.build(files: [url], baseDirectory: directory, includeCovers: false)
            #expect(archive.files.isEmpty)
            let original = try KodiNFOFile.read(url: url).fields
            var changed = original
            changed.title = "Fremde Änderung"
            #expect(throws: TagError.readOnly(path: url.path)) {
                try KodiNFOFile.write(url: url, fields: changed, original: original)
            }
            #expect(throws: TagError.readOnly(path: url.path)) {
                try FileExport.write(Data(), to: url)
            }
            #expect(try Data(contentsOf: url) == bytes)
        }
    }

    @Test("Nextcloud-Platzhalter und Symlinks dorthin werden vor der Probe erkannt")
    func placeholdersAreSkipped() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-offline-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let placeholder = directory.appendingPathComponent("film.nfo.NEXTCLOUD")
        let alias = directory.appendingPathComponent("alias.nfo")
        try Data("<movie/>".utf8).write(to: placeholder)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: placeholder)
        for url in [placeholder, alias] {
            #expect(throws: TagError.notLocallyAvailable(path: url.path)) {
                try MediaFormats.detect(url)
            }
            #expect(MediaFormats.kind(of: url) == nil)
            let expanded = MediaFormats.expandDetectedFiles([url])
            #expect(expanded.files.isEmpty && expanded.unavailable == [url])
        }
        #expect(MediaFormats.expandMediaFiles([directory]).isEmpty)
    }

    @Test("Ordner, Einzeldatei und Doppelaufruf werden kanonisch dedupliziert")
    func expansionFiltersAndDeduplicatesStably() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-mediaformats-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let music = root.appendingPathComponent("Musik")
        try FileManager.default.createDirectory(at: music, withIntermediateDirectories: true)
        let first = music.appendingPathComponent("A.mp3")
        let second = music.appendingPathComponent("B.flac")
        try Data("a".utf8).write(to: first)
        try Data("b".utf8).write(to: second)

        // Eine Endung macht aus einem Verzeichnis noch keine abspielbare Datei.
        let misleadingDirectory = music.appendingPathComponent("Archiv.mp3")
        try FileManager.default.createDirectory(at: misleadingDirectory,
                                                withIntermediateDirectories: true)
        try Data("kein Medium".utf8).write(
            to: misleadingDirectory.appendingPathComponent("notiz.txt"))

        let alias = root.appendingPathComponent("Alias-zu-A.mp3")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: first)

        let expanded = MediaFormats.expandMediaFiles([
            first, music, music, alias, misleadingDirectory,
        ])
        #expect(expanded == [
            MediaFormats.canonicalFileURL(first),
            MediaFormats.canonicalFileURL(second),
        ])
    }

    @Test("Explizite Symlink-Auswahl schützt widersprüchliche Namen bei kanonischer Deduplizierung",
          arguments: [("nfo", "mp3"), ("mp3", "nfo")])
    func explicitAliasKeepsReadOnly(targetExtension: String, aliasExtension: String) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let target = directory.appendingPathComponent("film").appendingPathExtension(targetExtension)
        let alias = directory.appendingPathComponent("alias").appendingPathExtension(aliasExtension)
        try Data("<movie><title>Probe</title></movie>".utf8).write(to: target)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: target)

        for selection in [[alias], [target, alias], [alias, target]] {
            let files = MediaFormats.expandDetectedFiles(selection).files
            #expect(files.map(\.url) == [MediaFormats.canonicalFileURL(target)])
            let file = try #require(files.first)
            #expect(file.format.kind == .sidecar && file.format.subformat == "nfo")
            #expect(file.format.hasExtensionMismatch && !file.format.allowsWriting)
            #expect(file.stamp == FileStamp.current(of: target))
        }
        let scanned = try #require(MediaFormats.expandDetectedFiles([directory]).files.first)
        #expect(scanned.format.kind == (targetExtension == "nfo" ? .sidecar : .audio))
        #expect(!scanned.format.hasExtensionMismatch && scanned.stamp == nil)
    }

    @Test("Passende Endungsaliase bleiben beim Öffnen und als Archivziel freigegeben")
    func compatibleAliasIsWritable() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let target = directory.appendingPathComponent("bild.jpg")
        let alias = directory.appendingPathComponent("alias.jpeg")
        try Data([0xff, 0xd8, 0xff]).write(to: target)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: target)
        let file = try #require(MediaFormats.expandDetectedFiles([alias]).files.first)
        #expect(file.url == MediaFormats.canonicalFileURL(target))
        #expect(file.format.subformat == "jpeg" && file.format.allowsWriting)

        let archive = TagArchive(created: "2026-10-06T00:00:00Z", files: [
            .init(path: alias.lastPathComponent, kind: .image, image: ImageCoreFields(title: "Probe"))
        ])
        #expect(try TagArchiveIO.validatedTargets(archive, relativeTo: directory) == [file.url])
    }

    @Test("Kamera-RAW, neue Bildformate und .xmp zählen als Bild")
    func rawAndSidecarExtensionsAreImages() {
        for ext in ["cr2", "cr3", "nef", "arw", "raf", "orf", "rw2", "pef",
                    "avif", "jxl", "bmp", "psd", "svg", "xmp", "NEF"] {
            let url = URL(fileURLWithPath: "/tmp/foto.\(ext)")
            #expect(MediaFormats.kind(of: url) == .image, Comment(rawValue: ext))
        }
        #expect(MediaFormats.isRawImage(URL(fileURLWithPath: "/tmp/a.CR2")))
        #expect(!MediaFormats.isRawImage(URL(fileURLWithPath: "/tmp/a.dng")))
        #expect(MediaFormats.sidecarURL(for: URL(fileURLWithPath: "/tmp/IMG_1.CR2")).path == "/tmp/IMG_1.xmp")
        #expect(MediaFormats.sidecarURL(for: URL(fileURLWithPath: "/tmp/IMG_1.xmp")).path == "/tmp/IMG_1.xmp")
    }

    @Test("Mitgelesene Sidecars werden versteckt, eigenständige Sidecars bleiben",
          arguments: [("nef", "xmp"), ("nef", "XMP"), ("mp4", "nfo"), ("mp4", "NFO")])
    func sidecarsOfListedImagesAreHidden(format: (String, String)) throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-sidecars-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let raw = root.appendingPathComponent("IMG_1").appendingPathExtension(format.0)
        let rawSidecar = root.appendingPathComponent("IMG_1").appendingPathExtension(format.1)
        let lone = root.appendingPathComponent("notiz.xmp")
        for url in [raw, rawSidecar, lone] {
            try Data("<movie/>".utf8).write(to: url)
        }
        let expanded = MediaFormats.expandMediaFiles([root])
        // Ausblenden nur, wenn der Backend-Pfad dieselbe Sidecar tatsächlich
        // findet; auf case-sensitiven Volumes bleibt eine .XMP eigenständig.
        let backendPath = raw.deletingPathExtension().appendingPathExtension(format.1.lowercased())
        let isReadByOwner = FileManager.default.fileExists(atPath: backendPath.path)
        #expect(expanded.contains(MediaFormats.canonicalFileURL(rawSidecar)) == !isReadByOwner)
        #expect(expanded.contains(MediaFormats.canonicalFileURL(raw)))
        #expect(expanded.contains(MediaFormats.canonicalFileURL(lone)))
        #expect(expanded.count == (isReadByOwner ? 2 : 3))
        // Direkt angegeben wird die Sidecar geöffnet (als eigenes Format).
        #expect(MediaFormats.expandMediaFiles([rawSidecar]) == [MediaFormats.canonicalFileURL(rawSidecar)])
    }

    @Test("Neue Audio-/Container-Endungen laufen über den TagLib-Weg",
          arguments: ["mod", "s3m", "xm", "it", "au", "aifc", "mp2", "mka",
                      "3gp", "3g2", "ogv"])
    func newExtensionsAreAudioKind(ext: String) {
        let url = URL(fileURLWithPath: "/nirgends/datei.\(ext)")
        #expect(MediaFormats.kind(of: url) == .audio, Comment(rawValue: ext))
        // Großschreibung der Endung darf nichts ändern.
        #expect(MediaFormats.kind(of: URL(fileURLWithPath: "/nirgends/DATEI.\(ext.uppercased())")) == .audio)
    }

    @Test("Format-Regeln: Feldliste, Cover und Anzeige-Toleranz")
    func formatRules() {
        func url(_ ext: String) -> URL { URL(fileURLWithPath: "/nirgends/datei.\(ext)") }
        // Tracker-Module: nur Titel/Kommentar/Tracker-Name, kein Cover.
        for ext in ["mod", "s3m", "xm", "it"] {
            #expect(MediaFormats.writableTagKeys(for: url(ext)) == ["TITLE", "COMMENT", "TRACKERNAME"], Comment(rawValue: ext))
            #expect(!MediaFormats.supportsEmbeddedArtwork(url(ext)), Comment(rawValue: ext))
            #expect(!MediaFormats.toleratesMissingTagReader(url(ext)), Comment(rawValue: ext))
        }
        // Volle PropertyMap-Formate: keine Einschränkung, Cover möglich.
        for ext in ["mp3", "mp2", "aifc", "3gp", "3g2", "m4a"] {
            #expect(MediaFormats.writableTagKeys(for: url(ext)) == nil, Comment(rawValue: ext))
            #expect(MediaFormats.supportsEmbeddedArtwork(url(ext)), Comment(rawValue: ext))
        }
        // Matroska: Tags ja, Cover nein.
        for ext in ["mka", "mkv", "webm"] {
            #expect(!MediaFormats.supportsEmbeddedArtwork(url(ext)), Comment(rawValue: ext))
        }
        // Ohne TagLib-Leser: öffnen erlaubt, aber nur zur Anzeige.
        for ext in ["au", "ogv", "avi", "mov", "aac"] {
            #expect(MediaFormats.toleratesMissingTagReader(url(ext)), Comment(rawValue: ext))
        }
        // TagLib-schreibbare Videoformate dürfen bei Lesefehlern nicht in den Fallback rutschen.
        for ext in ["mkv", "webm", "m4v", "3gp", "3g2", "flac"] {
            #expect(!MediaFormats.toleratesMissingTagReader(url(ext)), Comment(rawValue: ext))
        }
        #expect(!MediaFormats.supportsEmbeddedArtwork(url("au")))
    }

    @Test("Read-Only-Fallback prüft Container nativ ohne MediaInfo und weist Attrappen ab")
    func readOnlyFallbackUsesNativeSignatures() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-fallback-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let au = Fixtures.directory.appendingPathComponent("sample.au")
        let ogv = Fixtures.directory.appendingPathComponent("sample.ogv")
        #expect(MediaFormats.allowsReadOnlyFallback(for: au, format: nil, after: TagError.cannotOpen(path: au.path)))
        #expect(MediaFormats.allowsReadOnlyFallback(for: ogv, format: nil, after: TagError.cannotOpen(path: ogv.path)))

        // Unvollständige AVI-Attrappe ohne Headerliste darf nicht durchgehen.
        let stubAVI = directory.appendingPathComponent("stub.avi")
        try (Data("RIFF".utf8) + Data([16, 0, 0, 0]) + Data("AVI ".utf8) + Data(repeating: 0, count: 16)).write(to: stubAVI)
        #expect(!MediaFormats.allowsReadOnlyFallback(for: stubAVI, format: nil, after: TagError.cannotOpen(path: stubAVI.path)))

        // Umbenanntes PNG als .avi darf nicht als lesbares Video durchgehen.
        let fakeAVI = directory.appendingPathComponent("bild.avi")
        try Fixtures.coverData("cover.png").write(to: fakeAVI)
        #expect(!MediaFormats.allowsReadOnlyFallback(for: fakeAVI, format: nil, after: TagError.cannotOpen(path: fakeAVI.path)))

        // Beschädigtes MKV (TagLib-Format) darf nicht als Read-Only durchrutschen.
        let brokenMKV = directory.appendingPathComponent("broken.mkv")
        let mkvPrefix = try Data(contentsOf: Fixtures.directory.appendingPathComponent("sample.mkv")).prefix(64)
        try mkvPrefix.write(to: brokenMKV)
        #expect(!MediaFormats.allowsReadOnlyFallback(for: brokenMKV, format: nil, after: TagError.cannotOpen(path: brokenMKV.path)))
    }
}
