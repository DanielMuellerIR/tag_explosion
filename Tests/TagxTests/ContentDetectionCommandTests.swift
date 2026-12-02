import Foundation
import TagExplosionCore
import TagExplosionTestSupport
import Testing

@Suite("Inhaltsbasierte CLI-Leser")
struct ContentDetectionCommandTests {
    @Test("Falsch benanntes Audio liefert echte Tags und verweigert Änderungen")
    func audio() throws {
        let directory = try workspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("signal.flac")
        let fixture = try TagxFixtures.url("sample.flac")
        try FileManager.default.copyItem(at: fixture, to: source)
        let set = try runTagx(arguments: ["set", source.path, "-t", "TITLE=Kontrollton", "--no-backup"])
        #expect(set.status == 0, Comment(rawValue: set.stderr))
        let original = try Data(contentsOf: source)
        for name in ["signal", "signal.mp3"] {
            let url = directory.appendingPathComponent(name)
            try original.write(to: url)
            let shown = try runTagx(arguments: ["show", url.path, "--json"])
            #expect(shown.status == 0, Comment(rawValue: shown.stderr))
            #expect(shown.stdout.contains("Kontrollton") && shown.stdout.contains("\"readOnly\" : true"))
            let tags = try runTagx(arguments: ["inspect", url.path, "--table", "tags", "--json"])
            #expect(tags.status == 0, Comment(rawValue: tags.stderr))
            #expect(tags.stdout.contains("Kontrollton"))
            let info = try runTagx(arguments: ["info", url.path, "--json"])
            #expect(info.status == 0 && info.stdout.contains("FLAC"), Comment(rawValue: info.stderr))
            let rejected = try runTagx(arguments: ["set", url.path, "-t", "TITLE=Verändert", "--no-backup"])
            #expect(rejected.status == 1 && rejected.stderr.contains("read-only"))
            #expect(try Data(contentsOf: url) == original)
        }
    }

    @Test("Dokument, EPUB und Bild bleiben mit falsch benannter Datei lesbar",
          arguments: [
              ("doc.docx", "probe.mp3", ["doc"], "supportedFields"),
              ("book2.epub", "probe.docx", ["ebook"], "title"),
              ("cover.png", "probe.epub", ["exif"], "read-only"),
          ])
    func containers(fixture: String, name: String, command: [String], expected: String) throws {
        let directory = try workspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent(name)
        try FileManager.default.copyItem(at: TagxFixtures.url(fixture), to: url)
        let result = try runTagx(arguments: command + [url.path, "--json"])
        #expect(result.status == 0, Comment(rawValue: result.stderr))
        #expect(result.stdout.contains(expected))
    }

    @Test("Untertitel und Playlist verwenden den Inhalt und schützen ihre Quelldatei")
    func textReaders() throws {
        let directory = try workspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        let subtitle = directory.appendingPathComponent("untertitel.srt")
        let vtt = Data("WEBVTT Synthetische Probe\n\n00:00:00.000 --> 00:00:02.000\nBeispiel\n".utf8)
        try vtt.write(to: subtitle)
        let shown = try runTagx(arguments: ["subtitle", subtitle.path, "--json"])
        #expect(shown.status == 0 && shown.stdout.contains("Synthetische Probe"), Comment(rawValue: shown.stderr))
        let rejected = try runTagx(arguments: ["subtitle", "set", subtitle.path, "--title", "Verändert", "--no-backup"])
        #expect(rejected.status == 1 && rejected.stderr.contains("read-only"))
        #expect(try Data(contentsOf: subtitle) == vtt)

        let playlist = directory.appendingPathComponent("audio.flac")
        let m3u = Data("#EXTM3U\n#EXTINF:4,Testtitel\nsignal.mp3\n".utf8)
        try m3u.write(to: playlist)
        let list = try runTagx(arguments: ["playlist", playlist.path, "--json"])
        #expect(list.status == 0 && list.stdout.contains("Testtitel"), Comment(rawValue: list.stderr))
        let write = try runTagx(arguments: ["playlist", "set", playlist.path, "--title", "Verändert", "--no-backup"])
        #expect(write.status == 1 && write.stderr.contains("read-only"))
        #expect(try Data(contentsOf: playlist) == m3u)
    }

    @Test("Calibre liest ein EPUB-Derivat am typisierten privaten Eingabepfad")
    func calibre() throws {
        guard (try? EbookTool.locateCalibre()) != nil else { return }
        let source = try TagxFixtures.url("book.azw3")
        guard FileManager.default.fileExists(atPath: source.path) else { return }
        let directory = try workspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("buch")
        try FileManager.default.copyItem(at: source, to: url)
        let result = try runTagx(arguments: ["ebook", url.path, "--json"])
        #expect(result.status == 0, Comment(rawValue: result.stderr))
        let normal = try runTagx(arguments: ["ebook", source.path, "--json"])
        #expect(normal.status == 0, Comment(rawValue: normal.stderr))
        let direct = try #require(JSONSerialization.jsonObject(with: Data(normal.stdout.utf8)) as? [String: Any])
        let content = try #require(JSONSerialization.jsonObject(with: Data(result.stdout.utf8)) as? [String: Any])
        let contentTitle = (content["core"] as? [String: Any])?["title"] as? String
        let directTitle = (direct["core"] as? [String: Any])?["title"] as? String
        #expect(contentTitle != nil && contentTitle == directTitle)
    }

    private func workspace() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("tagx-types-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        return directory
    }
}
