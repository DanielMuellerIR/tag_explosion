import Foundation
import Testing
@testable import TagExplosionApp
import TagExplosionCore

@Suite("Lesepfad")
@MainActor
struct AppModelReadTests {
    @Test("Falsch benanntes Audio und Office-Dokument öffnen mit ihren Feldern")
    func opensDetectedMedia() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tagx-detected-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let audio = folder.appendingPathComponent("aufnahme.docx")
        let document = folder.appendingPathComponent("dokument.flac")
        try FileManager.default.copyItem(at: AppTestFixtures.directory.appendingPathComponent("sample.flac"), to: audio)
        try FileManager.default.copyItem(at: AppTestFixtures.directory.appendingPathComponent("doc.docx"), to: document)
        let model = AppModel()
        await model.open(urls: [audio, document])
        let audioEntry = try #require(model.entries.first(where: { $0.kind == .audio }))
        let documentEntry = try #require(model.entries.first(where: { $0.kind == .document }))
        #expect(audioEntry.isReadOnly && audioEntry.detectedFormat.subformat == "flac")
        #expect(documentEntry.isReadOnly && documentEntry.detectedFormat.subformat == "docx")
        let inspected = try InspectorSession.open(url: document).document()
        #expect(inspected.sections.contains { $0.id == "document" && !$0.fields.isEmpty })
    }

    @Test("4D Write Pro öffnet bei falscher Endung direkt im Inspektor")
    func opensWritePro() async throws {
        let source = AppTestFixtures.directory.appendingPathComponent("writepro.4wp")
        let disguised = FileManager.default.temporaryDirectory.appendingPathComponent("tagx-4wp-\(UUID()).epub")
        try FileManager.default.copyItem(at: source, to: disguised)
        defer { try? FileManager.default.removeItem(at: disguised) }
        let model = AppModel()
        await model.open(urls: [disguised])
        let entry = try #require(model.selectedEntry)
        let inspection = try #require(entry.inspectorSession)
        #expect(entry.kind == .inspector && entry.isReadOnly && !entry.canArchiveTags)
        #expect(try inspection.document().formatID == "fourDWritePro")
        #expect(try inspection.child("assets/sample.png").previewImage() != nil)
        #expect(await !model.save(entry: entry))
    }

    @Test("Loses 4DWP-XHTML ohne Endung öffnet mit Vorschau und Schreibschutz")
    func opensLooseWritePro() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tagx-xhtml-\(UUID())")
        let bytes = Data("""
            <html xmlns="http://www.w3.org/1999/xhtml" xmlns:w="http://www.4D.com">
              <head><title>Seitenprobe</title></head>
              <body><p>Loses Dokument</p></body>
            </html>
            """.utf8)
        try bytes.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let model = AppModel()
        await model.open(urls: [url])
        let entry = try #require(model.selectedEntry)
        let session = try #require(entry.inspectorSession)
        #expect(entry.kind == .inspector && entry.isReadOnly && !entry.canArchiveTags)
        #expect(try session.document().formatID == "fourDWritePro")
        #expect(try session.pagePreview()?.pages.first?.blocks.first?.text == "Loses Dokument")
        #expect(await !model.save(entry: entry))
        #expect(try Data(contentsOf: url) == bytes)
    }

    @Test("Hörbuch und wwwWörter-Begleitdatei bleiben getrennte Einträge")
    func opensCompanionFromFolder() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tagx-companion-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let companion = folder.appendingPathComponent("probe.wwwoerter")
        let audio = folder.appendingPathComponent("probe.m4b")
        try FileManager.default.copyItem(at: AppTestFixtures.directory.appendingPathComponent("companion-xz.wwwoerter"),
                                         to: companion)
        try FileManager.default.copyItem(at: AppTestFixtures.directory.appendingPathComponent("sample.m4b"), to: audio)
        let model = AppModel()
        await model.open(urls: [folder])
        #expect(model.entries.map(\.kind) == [.audio, .inspector])
        let entry = try #require(model.entries.first(where: { $0.kind == .inspector }))
        #expect(entry.isReadOnly && !entry.canArchiveTags)
        let root = try #require(entry.inspectorSession)
        let cover = try root.child("epub_0.epub").child("cover")
        #expect(try cover.previewImage() != nil && cover.memberPath.count == 2)
    }

    @Test("BAM-Dokument öffnet Archiv und Bild schreibgeschützt")
    func opensBamDocument() async throws {
        let source = AppTestFixtures.directory.appendingPathComponent("office.bamdoc")
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("tagx-bamdoc-\(UUID())")
        try FileManager.default.copyItem(at: source, to: path)
        defer { try? FileManager.default.removeItem(at: path) }
        let model = AppModel()
        await model.open(urls: [path])
        let entry = try #require(model.selectedEntry)
        #expect(entry.kind == .inspector && entry.isReadOnly && !entry.canArchiveTags)
        let root = try #require(entry.inspectorSession)
        let archive = try root.child("originalArchive")
        #expect(try archive.document().formatID == "fourDWritePro")
        #expect(try archive.child("assets/sample.png").previewImage() != nil)
        #expect(await !model.save(entry: entry))
    }

    @Test("Explizit erkannte NFO lädt schreibgeschützt mit erhaltenem Format")
    func opensMislabeledSidecarReadOnly() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-read-only-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("film.epub")
        let bytes = Data("<movie><title>Probe</title></movie>".utf8)
        try bytes.write(to: url)
        let model = AppModel()
        await model.open(urls: [url])
        let entry = try #require(model.selectedEntry)
        #expect(entry.nfoFields.title == "Probe")
        #expect(entry.kind == .sidecar && entry.detectedFormat.subformat == "nfo")
        #expect(entry.isReadOnly && !entry.supportsFilenamePatterns)
        entry.nfoFields.title = "Änderung"
        #expect(await !model.save(entry: entry, ignoringDiskChange: true))
        #expect(try Data(contentsOf: url) == bytes)
    }

    /// Sun-AU und Ogg-Video haben in TagLib keinen Leser — derselbe
    /// schreibgeschützte Anzeige-Weg wie bei AVI. Unlesbare Attrappen ohne
    /// passende Container-Signatur werden dagegen abgewiesen.
    @Test("Anzeige-Formate ohne TagLib-Leser öffnen schreibgeschützt",
          arguments: ["clip.avi", "ton.au", "clip.ogv"])
    func displayOnlyFormatsOpenReadOnly(name: String) throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-display-only-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try Data("nicht lesbar".utf8).write(to: url)
        #expect(throws: TagError.cannotOpen(path: url.path)) {
            _ = try AppModel.readLoaded(url: url, kind: .audio)
        }

        let validBytes: Data = switch url.pathExtension {
        case "avi":
            Data("RIFF".utf8) + Data([24, 0, 0, 0]) + Data("AVI ".utf8)
                + Data("LIST".utf8) + Data([8, 0, 0, 0]) + Data("hdrl".utf8)
                + Data(repeating: 0, count: 4)
        case "au":
            try Data(contentsOf: AppTestFixtures.directory.appendingPathComponent("sample.au"))
        case "ogv":
            // Reine Ogg-Theora-BOS-Seite mit vollständigem 42-Byte-Identifikationskopf
            // (ohne Vorbis-Tonspur, damit TagLib ablehnt).
            Data("OggS".utf8) + Data([0, 2]) + Data(repeating: 0, count: 20)
                + Data([1, 42, 0x80]) + Data("theora".utf8) + Data([3, 2, 0])
                + Data(repeating: 0, count: 32)
        default:
            Data()
        }
        try validBytes.write(to: url)

        let loaded = try AppModel.readLoaded(url: url, kind: .audio)
        guard case .audio(let data, _) = loaded else {
            Issue.record("Erwartet wurde ein Audio-Zustand")
            return
        }
        #expect(data.isReadOnly)
        #expect(data.properties.isEmpty)
    }

    @Test("Eine kaputte Audiodatei meldet weiterhin einen Fehler")
    func brokenAudioStillFails() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-broken-audio-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("kaputt.flac")
        try Data("kein FLAC".utf8).write(to: url)

        #expect(throws: (any Error).self) {
            _ = try AppModel.readLoaded(url: url, kind: .audio)
        }
    }
}

extension AppModelSaveTests {
    @Test("Überlappende Öffnen-Aufträge reservieren Dateien einmal und behalten Auswahl")
    func openReservesInFlightFilesAndKeepsStableSelection() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-app-open-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("Musik")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let first = folder.appendingPathComponent("A.mp3")
        let second = folder.appendingPathComponent("B.flac")
        try Data("a".utf8).write(to: first)
        try Data("b".utf8).write(to: second)

        let model = AppModel()
        let gate = SaveGate()
        let secondOpenCalls = CallCounter()
        let firstOpen = Task { @MainActor in
            await model.open(urls: [first, folder]) { url, _ in
                await gate.markStarted()
                await gate.waitForRelease()
                return (.audio(TagData(
                    properties: [TagProperty(key: "TITLE", value: url.lastPathComponent)],
                    artworks: [], audio: nil
                )), nil)
            }
        }
        await gate.waitUntilStarted()
        #expect(model.isLoading)

        // Dieser Auftrag sieht beide URLs bereits in `openingURLs` und darf
        // deshalb weder einen zweiten Leser starten noch den Fortschritt beenden.
        let overlappingOpen = Task { @MainActor in
            await model.open(urls: [folder, folder]) { _, _ in
                await secondOpenCalls.increment()
                return (.audio(TagData(properties: [], artworks: [], audio: nil)), nil)
            }
        }
        await overlappingOpen.value
        #expect(await secondOpenCalls.value == 0)
        #expect(model.isLoading)

        await gate.release()
        await firstOpen.value
        #expect(!model.isLoading)
        #expect(model.entries.map(\.url) == [
            MediaFormats.canonicalFileURL(first),
            MediaFormats.canonicalFileURL(second),
        ])
        #expect(model.selection == [MediaFormats.canonicalFileURL(first)])
    }

    @Test("Eine verschwundene Videodatei wird nicht als read-only Platzhalter geöffnet")
    func readStampedRejectsAVanishedFile() {
        // `readLoaded` fängt für Video-Container einen Lesefehler bewusst als
        // read-only-Platzhalter ab. Ohne die Stempel-Pflicht landete eine gar
        // nicht mehr vorhandene .avi als scheinbar erfolgreich geöffneter
        // Eintrag in der Liste.
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("verschwunden-\(UUID().uuidString).avi")
        #expect(throws: TagError.cannotOpen(path: url.path)) {
            _ = try AppModel.readStamped(url: url, kind: .audio)
        }
    }

    @Test("Lesen liefert Inhalt und Stempel als konsistenten Schnappschuss")
    func readStampedRetriesUntilContentAndStampMatch() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-read-stamped-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("wackelig.mp3")
        try Data("erster Stand".utf8).write(to: url)

        // Der erste Leseversuch wird von einer "fremden" Änderung überlappt:
        // Der Leser verändert die Datei nach dem Lesen selbst. Ein getrennt
        // erhobener Stempel gehörte dann zur neuen Datei, der Inhalt zur alten.
        var reads = 0
        let (loaded, stamp) = try AppModel.readStamped(url: url, kind: .audio) { _, _ in
            reads += 1
            let title = try String(contentsOf: url, encoding: .utf8)
            let loaded = LoadedData.audio(TagData(
                properties: [TagProperty(key: "TITLE", value: title)], artworks: [], audio: nil))
            if reads == 1 {
                try Data("fremde Änderung mit anderer Länge".utf8).write(to: url)
            }
            return loaded
        }

        // Genau ein Wiederholungsversuch, und der Stempel passt zum Endstand.
        #expect(reads == 2)
        guard case .audio(let data, _) = loaded else {
            Issue.record("Audio-Schnappschuss fehlt")
            return
        }
        #expect(data.firstValue(for: "TITLE") == "fremde Änderung mit anderer Länge")
        #expect(stamp == FileStamp.current(of: url))

        // Kommt die Datei nie zur Ruhe, bricht das Lesen ab, statt einen
        // inkonsistenten Zustand zu liefern.
        var restlessReads = 0
        #expect(throws: TagError.fileChangedOnDisk(path: url.path)) {
            _ = try AppModel.readStamped(url: url, kind: .audio) { _, _ in
                restlessReads += 1
                try Data(repeating: 65, count: restlessReads).write(to: url)
                return LoadedData.audio(TagData(properties: [], artworks: [], audio: nil))
            }
        }
    }
}
