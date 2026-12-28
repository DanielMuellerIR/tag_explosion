import Foundation
import Testing
@testable import TagExplosionCore

struct EpubReadingTests {
    @Test("Kapitel und Cover dürfen die Archivwurzel nicht verlassen")
    func archivePaths() {
        #expect(EpubFile.resolve("../Bild%201.jpg?x#y", from: "OPS/book.opf") == "Bild 1.jpg")
        #expect(EpubFile.resolve("Images/cover%3Afront.jpg", from: "OPS/book.opf") == "OPS/Images/cover:front.jpg")
        for path in ["../../bild", "%2e%2e/../bild", "/bild", "file%3Abild", "C%3A/bild.jpg", "http://example.org/a.jpg", "a%5Cb", "a%00b", "bad%"] {
            #expect(EpubFile.resolve(path, from: "OPS/book.opf") == nil)
        }
    }

    @Test("Leere DTD-Teilmenge zulassen und CDATA wörtlich lesen")
    func literalText() throws {
        let url = try Fixtures.workingCopy("book2.epub")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let text = """
            <!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.1//EN" "urn:unused" [ ]>
            <html><body><!-- &foo; --><p>\u{0600}<![CDATA[&nbsp; &foo;]]> &copy;</p></body></html>
            """
        try ZipContainer.rewrite(url: url, replacing: ["OEBPS/text.xhtml": Data(text.utf8)])
        let book = try EpubReading.open(url, expecting: #require(FileStamp.current(of: url)))
        #expect(try book.pages() == ["\u{0600}&nbsp; &foo; ©"])

        let withRules = text.replacingOccurrences(of: "[ ]", with: #" [<!ENTITY x "nicht laden">]"#)
        try ZipContainer.rewrite(url: url, replacing: ["OEBPS/text.xhtml": Data(withRules.utf8)])
        let unsafe = try EpubReading.open(url, expecting: #require(FileStamp.current(of: url)))
        #expect(try unsafe.pages().isEmpty)
    }

    @Test("Viele kurze Kommentare vor dem Text bleiben ohne Wirkung")
    func manyComments() throws {
        let url = try Fixtures.workingCopy("book2.epub")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let text = "<html><body>" + String(repeating: "<!--x-->", count: 20_000) + "<p>Ende</p></body></html>"
        try ZipContainer.rewrite(url: url, replacing: ["OEBPS/text.xhtml": Data(text.utf8)])
        let book = try EpubReading.open(url, expecting: #require(FileStamp.current(of: url)))
        #expect(try book.pages() == ["Ende"])
    }

    @Test("Gültige XML-Verarbeitungsanweisungen mit <! im Inhalt werden unverändert gelesen")
    func processingInstructionContainingDeclarationPrefix() throws {
        let url = try Fixtures.workingCopy("book2.epub")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let text = """
            <?xml version="1.0" encoding="utf-8"?>
            <?probe <!example ?>
            <html xmlns="http://www.w3.org/1999/xhtml"><body><p>Kapitel nach PI &copy;</p></body></html>
            """
        try ZipContainer.rewrite(url: url, replacing: ["OEBPS/text.xhtml": Data(text.utf8)])
        let book = try EpubReading.open(url, expecting: #require(FileStamp.current(of: url)))
        #expect(try book.pages() == ["Kapitel nach PI ©"])
    }

    @Test("EPUB 2 und 3 lösen Kapitelziele relativ zur Navigation auf", arguments: [false, true])
    func contents(ncx: Bool) throws {
        let url = try Fixtures.workingCopy("book2.epub")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let nav = ncx ? """
            <!DOCTYPE ncx PUBLIC "-//NISO//DTD ncx 2005-1//EN" "urn:unused">
            <ncx xmlns="http://www.daisy.org/z3986/2005/ncx/"><navMap>
            <navPoint><navLabel><text>Teil zwei</text></navLabel><content src="../text.xhtml#zwei"/></navPoint>
            </navMap></ncx>
            """ : """
            <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
            <body><nav epub:type="toc"><ol><li><a href="../text.xhtml#zwei">Teil zwei</a></li>
            <li><a href="https://invalid.example/">Web</a></li></ol></nav></body></html>
            """
        let item = ncx ? #"media-type="application/x-dtbncx+xml""# : #"media-type="application/xhtml+xml" properties="nav""#
        let opf = """
            <package xmlns="http://www.idpf.org/2007/opf"><manifest>
            <item id="toc" href="toc/index.xml" \(item)/>
            <item id="main" href="text.xhtml" media-type="application/xhtml+xml"/>
            </manifest><spine><itemref idref="main"/></spine></package>
            """
        let anchor = ncx ? #"<a name="zwei"/>"# : #"<span id="zwei"/>"#
        let body = """
            <html xmlns="http://www.w3.org/1999/xhtml"><body><p>Erster <b>Absatz</b>.</p>
            <script>Unsichtbar</script><style>Unsichtbar</style>\(anchor)<p>&bdquo;Gr&uuml;&szlig;e&ldquo; &amp; mehr&hellip;</p></body></html>
            """
        try ZipContainer.rewrite(url: url, replacing: ["OEBPS/content.opf": Data(opf.utf8),
            "OEBPS/toc/index.xml": Data(nav.utf8), "OEBPS/text.xhtml": Data(body.utf8)])
        let book = try EpubReading.open(url, expecting: #require(FileStamp.current(of: url)))
        #expect(book.contents.map(\.title) == ["Teil zwei"])
        #expect(try book.pages() == ["Erster Absatz.\n\n„Grüße“ & mehr…"])
        #expect(try book.pages(section: 0) == ["„Grüße“ & mehr…"])
        let missing = body.replacingOccurrences(of: anchor, with: "")
        try ZipContainer.rewrite(url: url, replacing: ["OEBPS/text.xhtml": Data(missing.utf8)])
        let changed = try EpubReading.open(url, expecting: #require(FileStamp.current(of: url)))
        #expect(try changed.pages(section: 0) == changed.pages())
        try Data().write(to: url, options: .atomic)
        #expect(throws: TagError.self) { try book.pages() }
    }

    @Test("Lesereihenfolge ohne eigenes Inhaltsverzeichnis und begrenzte Textprobe")
    func fallback() throws {
        let url = try Fixtures.workingCopy("book2.epub")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let text = "<html><body><p>" + String(repeating: "Wort ", count: 3000) + "</p></body></html>"
        try ZipContainer.rewrite(url: url, replacing: ["OEBPS/text.xhtml": Data(text.utf8)])
        let book = try EpubReading.open(url, expecting: #require(FileStamp.current(of: url)))
        #expect(book.contents.count == 1)
        let pages = try book.pages()
        #expect(pages.count == 4)
        #expect(pages.allSatisfy { $0.count <= 1100 && $0.hasSuffix("Wort") })
    }
}
