import Foundation
import Testing
import TagExplosionCore
@testable import TagExplosionPreviewSupport
import TagExplosionTestSupport

@Suite("Quick-Look-Metadaten")
struct MetadataPreviewTests {
    @Test("MP3 und EPUB liefern echte Tags und Cover", arguments: ["sample.mp3", "book2.epub"])
    func nativePreview(_ fixture: String) throws {
        let url = try MediaTestFixtures.workingCopy(fixture)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        if fixture == "sample.mp3" {
            let cover = try Data(contentsOf: MediaTestFixtures.directory().appendingPathComponent("cover.jpg"))
            try TagFile.write(properties: [TagProperty(key: "TITLE", value: "Vorschau-Test")],
                              artworks: [Artwork(data: cover, mimeType: "image/jpeg", pictureType: "Front Cover")], to: url)
        }
        let before = try Data(contentsOf: url)
        let preview = try MetadataPreview.read(url: url)
        #expect(preview.rows.contains { $0.0 == "TITLE" && !$0.1.isEmpty })
        #expect(preview.cover != nil)
        #expect(try Data(contentsOf: url) == before)
    }

    @Test("Codec, Größe und Laufzeit ohne externe Programme",
          arguments: ["sample.m4a", "sample.m4b", "sample.mp3", "sample.flac", "chapters.m4b"])
    func audioPreview(_ fixture: String) throws {
        let url = try MediaTestFixtures.directory().appendingPathComponent(fixture)
        let preview = try MetadataPreview.read(url: url)
        #expect(preview.stamp?.size == Int64(try Data(contentsOf: url).count))
        #expect((preview.audio?.lengthMilliseconds ?? 0) > 0)
        switch url.pathExtension {
        case "m4a", "m4b": #expect(preview.codec?.hasPrefix("AAC") == true)
        case "mp3": #expect(preview.codec == "MP3")
        case "flac": #expect(preview.codec == "FLAC")
        default: break
        }
        if fixture == "chapters.m4b" { #expect(!preview.chapters.isEmpty) }
    }

    @Test("Lange Hörbücher, doppelte Autoren und getrennte Audio-/Containerbitraten")
    func audiobook() {
        let preview = MetadataPreview(fileName: "Buch.m4b", rows: [
            ("TITLE", "Titel"), ("ALBUM", "Titel"), ("artist", "A"), ("ARTIST", "B"),
            ("COMPOSER", "C"), ("DATE", "2026")
        ])
        #expect(preview.creator == "A, B")
        #expect(preview.subtitle == "2026")
        #expect(preview.tag("NARRATOR") == nil)
        #expect(MetadataPreview.time(100_800_000) == "28:00:00")
        let report = MediaInfoReport(tracks: [
            MediaInfoTrack(type: "General", fields: [.init(key: "OverallBitRate", value: "84000")]),
            MediaInfoTrack(type: "Audio", fields: [.init(key: "BitRate", value: "63985"),
                                                   .init(key: "BitRate_Mode", value: "VBR")])
        ], text: "")
        let info = PreviewTechnicalInfo(preview: preview, report: report)
        #expect(info.details.contains { $0.1 == "64 kbit/s · VBR" })
    }
}
