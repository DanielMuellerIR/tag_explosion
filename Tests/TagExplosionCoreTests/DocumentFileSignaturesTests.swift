import Foundation
import Testing
import ZIPFoundation
@testable import TagExplosionCore

@Suite("Dokument-Signaturen")
struct DocumentFileSignaturesTests {
    @Test("Text- und XML-Dateien mit eindeutiger Signatur", arguments: [
        ("%PDF-1.7\n", "pdf"),
        ("\u{feff}#EXTM3U\r\n#EXTINF:7,Probe\r\nprobe.ogg\r\n", "m3u"),
        ("[playlist]\nFile1=https://example.invalid/audio\n", "pls"),
        ("<p:playlist xmlns:p=\"http://xspf.org/ns/0/\"><p:trackList/></p:playlist>", "xspf"),
        ("FILE \"test.flac\" WAVE\n  TRACK 01 AUDIO\n    INDEX 01 00:01:02\n", "cue"),
        ("1\r\n00:00:00,000 --> 00:00:01,000\r\nProbe\r\n", "srt"),
        ("WEBVTT Probetext\n\n00:00.000 --> 00:01.000\nProbe\n", "vtt"),
        ("---\n# Kommentar\ntitle: Probe\n---\n# Dokument\n", "md"),
        ("<?xml version=\"1.0\"?><s:svg xmlns:s=\"http://www.w3.org/2000/svg\"/>", "svg"),
        ("<x:xmpmeta xmlns:x=\"adobe:ns:meta/\"/>", "xmp"),
        ("<?xpacket begin=\"\"?><rdf:RDF xmlns:rdf=\"http://www.w3.org/1999/02/22-rdf-syntax-ns#\"/>", "xmp"),
    ])
    func textSignatures(text: String, expected: String) throws {
        for ext in ["", "txt"] {
            let signature = try sniff(text, extension: ext)
            #expect(signature?.subformat == expected)
            #expect(signature?.extensions.contains(ext) == false)
        }
    }

    @Test("Alternative Endungen bleiben kompatibel")
    func compatibleExtensions() throws {
        let playlist = try #require(try sniff("#EXTM3U\nprobe.ogg\n", extension: "m3u8"))
        #expect(playlist.subformat == "m3u8" && playlist.extensions == ["m3u", "m3u8"])
        let markdown = try #require(try sniff("---\ntitle: Probe\n---\nText", extension: "markdown"))
        #expect(markdown.subformat == "markdown" && markdown.extensions == ["md", "markdown"])
    }

    @Test("Generische oder nur ähnlich beginnende Dateien bleiben unerkannt", arguments: [
        "https://example.invalid/audio\nmedia/song.mp3",
        "{\"title\":\"Text\"}", "WEBVTTish", "[playlist]\ncomment=Probe\n",
        "<svg/>", "<svg xmlns=\"urn:test\"/>", "<playlist xmlns=\"urn:test\"/>",
        "<rdf:RDF xmlns:rdf=\"http://www.w3.org/1999/02/22-rdf-syntax-ns#\"/>",
        "<html xmlns=\"http://www.w3.org/1999/xhtml\" xmlns:d4=\"http://www.4D.com\"/>",
        "<!DOCTYPE svg [<!ENTITY probe SYSTEM \"https://example.invalid/never\">]><svg xmlns=\"http://www.w3.org/2000/svg\"/>",
        "---\nname: Nur YAML\n---\nProsa", "---\ntitle: Noch nicht geschlossen\nText",
        "FILE \"probe.flac\" WAVE\nTRACK 01 AUDIO\nINDEX 01 00:60:00\n",
        "1\n00:00:00,000 --> 00:00:01,000\n", "%PDF-foo",
    ])
    func rejectsSimilarText(text: String) throws {
        #expect(try sniff(text) == nil)
    }

    @Test("OOXML erfordert passenden Inhaltstyp und Primärdatei", arguments: [
        ("docx", "word/document.xml", "wordprocessingml.document.main+xml"),
        ("xlsx", "xl/workbook.xml", "spreadsheetml.sheet.main+xml"),
        ("pptx", "ppt/presentation.xml", "presentationml.presentation.main+xml"),
    ])
    func office(ext: String, path: String, mime: String) throws {
        let xml = """
        <o:Types xmlns:o="http://schemas.openxmlformats.org/package/2006/content-types">
          <o:Override PartName="/\(path)" ContentType="application/vnd.openxmlformats-officedocument.\(mime)"/>
        </o:Types>
        """
        #expect(try sniffArchive([("[Content_Types].xml", xml), (path, "<payload/>")]) == ext)
        #expect(try sniffArchive([("[Content_Types].xml", xml), ("other.xml", "<payload/>")]) == nil)
        #expect(try sniffArchive([("[Content_Types].xml", "<Types/>"), (path, "<payload/>")]) == nil)
        #expect(try sniffArchive([("[Content_Types].xml", String(xml.dropLast())), (path, "<payload/>")]) == nil)
        #expect(try sniffArchive([("[Content_Types].xml", xml), ("../payload", ""), (path, "<payload/>")]) == nil)
    }

    @Test("OpenDocument erfordert exakten MIME-Typ und content.xml", arguments: [
        ("text", "odt"), ("spreadsheet", "ods"), ("presentation", "odp"),
    ])
    func openDocument(mime: String, ext: String) throws {
        let mime = "application/vnd.oasis.opendocument." + mime
        #expect(try sniffArchive([("mimetype", mime), ("content.xml", "<payload/>")]) == ext)
        #expect(try sniffArchive([("mimetype", mime)]) == nil)
        #expect(try sniffArchive([("content.xml", "<payload/>"), ("mimetype", mime)]) == nil)
    }

    @Test("EPUB erfordert einen vorhandenen Paketpfad im Container")
    func epub() throws {
        let entries = [("mimetype", "application/epub+zip"), ("META-INF/container.xml", """
        <container xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
          <rootfiles><rootfile full-path="Book/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
        </container>
        """)]
        #expect(try sniffArchive(entries + [("Book/content.opf", "<package/>")]) == "epub")
        #expect(try sniffArchive(entries) == nil)
    }

    @Test("Ein Comic braucht ComicInfo und eine erkennbare Bildseite")
    func comics() throws {
        let gif = try #require(Data(base64Encoded: "R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7"))
        let picture = ("pages/1.gif", gif)
        let info = ("metadata/comicinfo.xml", Data("<ComicInfo><Title>Probe</Title></ComicInfo>".utf8))
        #expect(try sniffArchive([info, picture]) == "cbz")
        #expect(try sniffArchive([picture]) == nil)
        #expect(try sniffArchive([info, ("1.gif", Data("Nur Text".utf8))]) == nil)
        #expect(try sniffArchive([("ComicInfo.xml", Data("<other/>".utf8)), picture]) == nil)
    }

    @Test("Calibre-Signaturen erfordern bei MOBI und AZW3 den ersten Datensatz")
    func calibre() throws {
        let fiction = try sniff("<FictionBook xmlns=\"http://www.gribuser.ru/xml/fictionbook/2.0\"/>")
        #expect(fiction?.subformat == (EbookTool.calibreAvailable ? "fb2" : nil))
        #expect(try sniff("<FictionBook/>") == nil)
        for version in [6, 8] {
            var mobi = Data(repeating: 0, count: 93 * 1024)
            mobi.replaceSubrange(60..<68, with: "BOOKMOBI".utf8)
            mobi[77] = 1
            let offset = 90 * 1024
            mobi[79] = UInt8(offset >> 16)
            mobi[80] = UInt8(truncatingIfNeeded: offset >> 8)
            mobi[81] = UInt8(truncatingIfNeeded: offset)
            mobi[offset + 1] = 2
            mobi.replaceSubrange((offset + 16)..<(offset + 20), with: "MOBI".utf8)
            mobi[offset + 23] = 32
            mobi[offset + 39] = UInt8(version)
            #expect(try sniffFile(mobi) == (EbookTool.calibreAvailable ? (version == 8 ? "azw3" : "mobi") : nil))
            #expect(try sniffFile(Data(mobi.prefix(90))) == nil)
        }
    }

    private func sniff(_ text: String, extension ext: String = "") throws -> MediaFileSignature? {
        try DocumentFileSignatures.sniff(Data(text.utf8), url: URL(fileURLWithPath: "/probe"), extension: ext)
    }

    private func sniffArchive(_ files: [(String, String)]) throws -> String? {
        try sniffArchive(files.map { ($0.0, Data($0.1.utf8)) })
    }

    private func sniffArchive(_ files: [(String, Data)]) throws -> String? {
        let zipURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-sniff-zip-\(UUID().uuidString).zip")
        defer { try? FileManager.default.removeItem(at: zipURL) }
        do {
            let archive = try Archive(url: zipURL, accessMode: .create)
            for (path, bytes) in files {
                try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(bytes.count),
                                     compressionMethod: .none) { position, count in
                    bytes.subdata(in: Int(position)..<(Int(position) + count))
                }
            }
        }
        return try sniffFile(try Data(contentsOf: zipURL))
    }

    private func sniffFile(_ bytes: Data) throws -> String? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tagx-signature-\(UUID()).txt")
        try bytes.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        return try DocumentFileSignatures.sniff(Data(bytes.prefix(64 * 1024)), url: url, extension: "txt")?.subformat
    }
}
