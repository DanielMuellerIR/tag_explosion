import CTagShim
import Foundation
import Testing
@testable import TagExplosionCore

@Suite("TagLib-C-Schnittstelle")
struct TagShimContractTests {
    @Test("Der Inspektor begrenzt UTF-8-Felder bereits beim Übernehmen aus TagLib")
    func boundedProperties() throws {
        let url = try Fixtures.workingCopy("sample.mp3")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let value = "Ä" + String(repeating: "🙂", count: 800)
        try TagFile.write(properties: [TagProperty(key: "TITLE", value: value)], to: url)
        let file = try TagFile(url: url)
        let ordinary = try file.properties()
        #expect(ordinary.contains { $0.key == "TITLE" && $0.value == value })
        let inspected = try file.inspectionProperties()
        file.close()
        let clipped = try #require(inspected.properties.first { $0.key == "TITLE" }?.value)
        #expect(inspected.isTruncated)
        #expect(clipped.utf8.count <= 640 && value.hasPrefix(clipped))
        #expect(!clipped.contains("\u{FFFD}"))
        #expect(try InspectorSession.open(url: url).document().isTruncated)

        let raw = try #require(tx_open(url.path))
        defer { tx_close(raw) }
        var count: Int32 = -1
        var truncated: Int32 = 0
        let rejected = tx_inspect_properties(raw, 10, 640, 1, &count, &truncated)
        defer { tx_free_properties(rejected, count) }
        #expect(rejected == nil && count == 0 && truncated == 1)
    }

    @Test("Lesefehler melden keine Teilresultate")
    func readErrorOutputs() {
        var count: Int32 = 0
        #expect(tx_get_properties(nil, &count) == nil)
        #expect(count == -1)

        count = 0
        #expect(tx_get_pictures(nil, &count) == nil)
        #expect(count == -1)

        count = 0
        #expect(tx_get_chapters(nil, &count) == nil)
        #expect(count == -1)

        count = 0
        #expect(tx_layers_get(nil, &count) == nil)
        #expect(count == -1)

        let previousLanguage = strdup("deu")
        defer { free(previousLanguage) }
        var language = previousLanguage
        count = 0
        #expect(tx_get_synced_lyrics(nil, &count, &language) == nil)
        #expect(count == -1)
        #expect(language == nil)
    }

    @Test("Ungültige Arraylängen werden ohne Tag-Änderung abgelehnt", arguments: [Int32(-1), 1])
    func invalidWriteCount(count: Int32) throws {
        let url = try Fixtures.workingCopy("sample.mp3")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try TagFile.write(
            properties: [TagProperty(key: "TITLE", value: "Titel")],
            artworks: [Artwork(data: try Fixtures.coverData("cover.jpg"), mimeType: "image/jpeg")],
            chapters: [Chapter(title: "Intro", startMilliseconds: 0, endMilliseconds: 200)],
            syncedLyrics: [SyncedLyricLine(milliseconds: 50, text: "Zeile")],
            to: url
        )
        let before = try TagFile.read(at: url)
        let handle = try #require(tx_open(url.path))
        do {
            #expect(tx_set_properties(handle, nil, count) == -1)
            #expect(tx_set_pictures(handle, nil, count) == 0)
            #expect(tx_set_chapters(handle, nil, count) == 0)
            #expect(tx_set_synced_lyrics(handle, nil, count, nil, 0) == 0)
            try #require(tx_save(handle) == 1)
        } catch {
            tx_close(handle)
            throw error
        }
        tx_close(handle)

        let after = try TagFile.read(at: url)
        #expect(after.properties == before.properties)
        #expect(after.artworks == before.artworks)
        #expect(after.chapters == before.chapters)
        #expect(after.syncedLyrics == before.syncedLyrics)
    }

    @Test("Typisierter Leser erhält Tags und sperrt alle Änderungen")
    func typedReadOnlyContract() throws {
        let named = try Fixtures.workingCopy("sample.mp3")
        defer { try? FileManager.default.removeItem(at: named.deletingLastPathComponent()) }
        let title = TagProperty(key: "TITLE", value: "Synthetischer Titel")
        let chapter = Chapter(title: "Intro", startMilliseconds: 0, endMilliseconds: 200)
        let lyric = SyncedLyricLine(milliseconds: 50, text: "Zeile")
        try TagFile.write(properties: [title], chapters: [chapter], syncedLyrics: [lyric], to: named)
        let url = named.deletingPathExtension().appendingPathExtension("aiff")
        try FileManager.default.moveItem(at: named, to: url)
        let bytes = try Data(contentsOf: url)
        let format = DetectedFormat(kind: .audio, subformat: "mp3", detectionSource: .contentSniff,
                                    hasExtensionMismatch: true)
        let file = try TagFile(url: url, format: format)
        defer { file.close() }
        let before = try TagFile.read(at: url, format: format)
        #expect(before.properties.contains(title))
        #expect(before.chapters == [chapter])
        #expect(before.syncedLyrics == [lyric])
        #expect(before.isReadOnly)
        #expect(before.supportsChapters)
        #expect(before.supportsSyncedLyrics)
        #expect(throws: TagError.readOnly(path: url.path)) { try file.setProperties([]) }
        #expect(throws: TagError.readOnly(path: url.path)) { try file.setArtworks([]) }
        #expect(throws: TagError.readOnly(path: url.path)) { try file.setChapters([]) }
        #expect(throws: TagError.readOnly(path: url.path)) { try file.setLyricsLanguage("deu") }
        #expect(throws: TagError.readOnly(path: url.path)) { try file.setSyncedLyrics([], language: "") }
        #expect(throws: TagError.readOnly(path: url.path)) { try file.save() }
        #expect(throws: TagError.readOnly(path: url.path)) { try file.stripLayers([.id3v2]) }

        let handle = try #require(tx_open_readonly(url.path, TX_FILE_MPEG))
        defer { tx_close(handle) }
        #expect(tx_is_readonly(handle) == 1)
        #expect(tx_chapters_supported(handle) == 1)
        #expect(tx_id3v2_supported(handle) == 1)
        #expect(tx_native_field_supported(handle, "TKWD", nil) == 1)
        #expect(tx_set_properties(handle, nil, 0) == -1)
        #expect(tx_set_pictures(handle, nil, 0) == 0)
        #expect(tx_set_chapters(handle, nil, 0) == 0)
        #expect(tx_set_lyrics_language(handle, "deu") == 0)
        #expect(tx_set_synced_lyrics(handle, nil, 0, nil, 0) == 0)
        #expect(tx_set_native_field(handle, "TKWD", nil, "Test") == 0)
        #expect(tx_save(handle) == 0)
        #expect(tx_save_id3v2(handle, 3) == 0)
        #expect(tx_layers_strip(handle, Int32(TX_LAYER_ID3V2.rawValue)) == 0)
        #expect(try TagFile.read(at: url, format: format) == before)
        #expect(try Data(contentsOf: url) == bytes)
    }

    @Test("Typisierte Leser für Container und Module", arguments: ["ogg", "opus", "flac", "m4a", "mkv", "wav", "mod"])
    func typedReaders(subformat: String) throws {
        let named = try Fixtures.workingCopy("sample." + subformat)
        defer { try? FileManager.default.removeItem(at: named.deletingLastPathComponent()) }
        let expected = try TagFile.read(at: named)
        let url = named.deletingPathExtension()
        try FileManager.default.moveItem(at: named, to: url)
        let format = DetectedFormat(kind: .audio, subformat: subformat, detectionSource: .contentSniff,
                                    hasExtensionMismatch: true)
        let actual = try TagFile.read(at: url, format: format)
        #expect(actual.properties == expected.properties)
        #expect(actual.audio == expected.audio)
        #expect(actual.isReadOnly)
    }

    @Test("Leere SYLT-Frames behalten die Sprache")
    func emptySyncedFrameLanguage() throws {
        let url = try Fixtures.workingCopy("sample.mp3")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let handle = try #require(tx_open(url.path))
        defer { tx_close(handle) }
        try #require(tx_set_synced_lyrics(handle, nil, 0, "deu", 1) == 1)

        var count: Int32 = -1
        var language: UnsafeMutablePointer<CChar>?
        let lines = tx_get_synced_lyrics(handle, &count, &language)
        defer {
            tx_free_synced_lyrics(lines, count)
            free(language)
        }
        #expect(lines == nil)
        #expect(count == 0)
        #expect(language.map { String(cString: $0) } == "deu")
    }

    @Test("Native ID3-Felder verlangen eine vier Byte lange Frame-ID")
    func nativeID3FrameLength() throws {
        let url = try Fixtures.workingCopy("sample.mp3")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let handle = try #require(tx_open(url.path))
        defer { tx_close(handle) }
        #expect(tx_native_field_supported(handle, "TKWD", nil) == 1)
        #expect(tx_native_field_supported(handle, "TKW", nil) == 0)
        #expect(tx_set_native_field(handle, "TKW", nil, nil) == 0)
    }
}
