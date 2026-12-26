import Foundation
import Testing
import ZIPFoundation
@testable import TagExplosionCore

@Suite("4D Write Pro Seitenvorschau")
struct FourDWriteProPagePreviewTests {
    @Test("Seitenformat, Abschnitte, Kopf-/Fußzeilen, Überschrift und Tabelle")
    func layoutAndBlocks() throws {
        let data = document(style: """
            div.section0 { -d4-page-width:400pt; -d4-page-height:700pt; -d4-page-margin:30pt 40pt }
            div.section1First { -d4-page-margin:50pt 60pt 70pt }
            div.section2 { -d4-page-orientation:landscape; -d4-page-margin:0.5in }
            p.next { page-break-before:always }
            """, body: """
            <div class="section1FirstHeader"><p>Erste Kopfzeile</p></div>
            <div class="section1Header"><p>Weitere Kopfzeile</p></div>
            <div class="section1FirstFooter"><p>Erster Fuß</p></div>
            <div class="section1Footer"><p>Weiterer Fuß</p></div>
            <div class="section2Header"><p>Zweiter Abschnitt</p></div>
            <div class="section1">
                <h1>Überschrift</h1>
                <p>Text <span>mit</span><br/>Umbruch</p>
                <table><tbody><tr><th>Spalte A</th><th>Spalte B</th></tr>
                    <tr><td>Links</td><td><p>Eins</p><p>Zwei</p></td></tr></tbody></table>
                <p class="next">Seite 2</p>
                <p style="break-after:page"/>
                <p>Seite 3</p>
            </div>
            <div class="section2"><p>Seite 4</p></div>
            """)
        let preview = try FourDWriteProXHTML.pagePreview(data, cancellation: nil)
        #expect(!preview.isTruncated)
        try #require(preview.pages.count == 4)
        let first = preview.pages[0]
        #expect(first.width == 400 && first.height == 700)
        #expect(first.margins.top == 50 && first.margins.right == 60 &&
                first.margins.bottom == 70 && first.margins.left == 60)
        #expect(first.header == "Erste Kopfzeile")
        #expect(first.footer == "Erster Fuß")
        #expect(first.blocks.map(\.kind) == [.heading, .paragraph, .table])
        #expect(first.blocks[1].text == "Text mit\nUmbruch")
        #expect(first.blocks[2].rows == [["Spalte A", "Spalte B"], ["Links", "Eins\nZwei"]])
        let second = preview.pages[1]
        #expect(second.margins.top == 30 && second.margins.left == 40)
        #expect(second.header == "Weitere Kopfzeile" && second.footer == "Weiterer Fuß")
        #expect(preview.pages.dropFirst().compactMap { $0.blocks.first?.text } == ["Seite 2", "Seite 3", "Seite 4"])
        let fourth = preview.pages[3]
        #expect(fourth.width == 700 && fourth.height == 400 && fourth.margins.top == 36)
        #expect(fourth.header == "Zweiter Abschnitt")
    }

    @Test("Ressourcenreferenzen und aktive oder fremde Elemente gelangen nicht in die Vorschau")
    func inertContent() throws {
        let data = document(style: """
            body { -d4-version:2.20;background:url('https://example.invalid/css') }
            """, body: """
            <p onclick="hidden-handler"><a href="javascript:hiddenURI">Sichtbar</a>
              <img src="file:///not-an-image" alt="hiddenImage"/>
              <script>hiddenScript</script><style>hiddenStyle</style>
              <iframe src="https://example.invalid/archive">hiddenFrame</iframe>
              <f:div xmlns:f="urn:example"><p>hiddenForeign</p></f:div>
              <span style="-d4-ref:'hiddenExpression'"> &lt;mark&gt;</span>
            </p>
            <table><tr><td>Eins<table><tr><td>hiddenNested</td></tr></table> Zwei</td><td>Drei</td></tr></table>
            """, namespace: false)
        let preview = try FourDWriteProXHTML.pagePreview(data, cancellation: nil)
        #expect(preview.isTruncated)
        #expect(preview.pages.first?.blocks.first?.text == "Sichtbar <mark>")
        #expect(preview.pages.first?.blocks.last?.rows == [["Eins Zwei", "Drei"]])
        let encoded = String(decoding: try JSONEncoder().encode(preview), as: UTF8.self)
        for hidden in ["hidden", "https:", "javascript:", "file:"] {
            #expect(!encoded.contains(hidden))
        }
        let externalDTD = Data(#"<!DOCTYPE html SYSTEM "file:///example.dtd">"#.utf8)
        #expect(throws: InspectorError.unsupportedFormat) {
            try FourDWriteProXHTML.pagePreview(externalDTD + data, cancellation: nil)
        }
    }

    @Test("Eine lange Tabelle fließt mit regulären Rändern und Bändern auf Folgeseiten")
    func continuesTableAcrossPages() throws {
        let rows = (1...25).map { "<tr><td>Zeile \($0)</td></tr>" }.joined()
        let data = document(style: """
            div.section1 { -d4-page-width:400pt; -d4-page-height:350pt; -d4-page-margin:25pt }
            div.section1First { -d4-page-margin:75pt }
            """, body: """
            <div class="section1FirstHeader">Erster Kopf</div>
            <div class="section1Header">Regulärer Kopf</div>
            <div class="section1"><table>\(rows)</table></div>
            """)
        let preview = try FourDWriteProXHTML.pagePreview(data, cancellation: nil).bounded()
        #expect(!preview.isTruncated)
        #expect(preview.pages.count > 1)
        #expect(preview.pages.first?.header == "Erster Kopf" && preview.pages.first?.margins.top == 75)
        #expect(preview.pages.dropFirst().allSatisfy { $0.header == "Regulärer Kopf" && $0.margins.top == 25 })
        let text = preview.pages.flatMap(\.blocks).flatMap { ($0.rows ?? []).flatMap { $0 } }
        #expect(text == (1...25).map { "Zeile \($0)" })
    }

    @Test("Vorschau begrenzt Text, Tabellengröße und Seitenzahl")
    func bounded() throws {
        let paragraphs = String(repeating: #"<p style="break-before:page">Neue Seite</p>"#,
                                count: InspectorPagePreview.maximumPages + 2)
        let cells = String(repeating: "<td>Zelle</td>", count: InspectorPagePreview.maximumColumns + 2)
        let rows = String(repeating: "<tr>\(cells)</tr>", count: InspectorPagePreview.maximumRows + 2)
        let text = String(repeating: "ä", count: InspectorPagePreview.maximumBlockBytes)
        let data = document(body: "<p>\(text)</p><table>\(rows)</table>\(paragraphs)")
        let preview = try FourDWriteProXHTML.pagePreview(data, cancellation: nil)
        #expect(preview.isTruncated)
        #expect(preview.pages.count == InspectorPagePreview.maximumPages)
        #expect(preview.pages.first?.blocks.first?.text?.utf8.count == InspectorPagePreview.maximumBlockBytes)
        #expect(preview.pages.first?.blocks.last?.rows?.count == InspectorPagePreview.maximumRows)
        #expect(preview.pages.first?.blocks.last?.rows?.first?.count == InspectorPagePreview.maximumColumns)
        let cancellation = ExternalToolRunner.Cancellation()
        cancellation.cancel()
        #expect(throws: CancellationError.self) {
            try FourDWriteProXHTML.pagePreview(data, cancellation: cancellation)
        }
    }

    @Test("Zusammengeführte Zellen erhalten die Spaltenposition der Werte")
    func preservesTableSpans() throws {
        let data = document(body: """
            <table><tbody>
              <tr><th>Artikel</th><th>Menge</th><th>Preis</th></tr>
              <tr><td colspan="2" rowspan="2">Set</td><td>12 Euro</td></tr>
              <tr><td>18 Euro</td></tr>
              <tr><td rowspan="0">Einzelstück</td><td>1</td><td>7 Euro</td></tr>
              <tr><td>2</td><td>14 Euro</td></tr>
            </tbody><tbody>
              <tr><td>Neuer Artikel</td><td>1</td><td>3 Euro</td></tr>
            </tbody></table>
            """)
        let preview = try FourDWriteProXHTML.pagePreview(data, cancellation: nil)
        let rows = preview.pages.flatMap(\.blocks).flatMap { $0.rows ?? [] }
        #expect(rows == [["Artikel", "Menge", "Preis"], ["Set", "", "12 Euro"], ["", "", "18 Euro"],
                         ["Einzelstück", "1", "7 Euro"], ["", "2", "14 Euro"], ["Neuer Artikel", "1", "3 Euro"]])
        #expect(!preview.isTruncated)
    }

    @Test("ZIP-Vorschau wird über die Sitzung geladen und verwirft veraltete Quellen")
    func archiveSession() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("document.4wp")
        do {
            let archive = try Archive(url: url, accessMode: .create)
            let bytes = document(body: "<p>Archivseite</p>")
            try archive.addEntry(with: "main.html", type: .file, uncompressedSize: Int64(bytes.count)) { offset, count in
                bytes.subdata(in: Int(offset)..<(Int(offset) + count))
            }
        }
        let session = try InspectorSession.open(url: url)
        #expect(try session.pagePreview()?.pages.first?.blocks.first?.text == "Archivseite")
        try Data().write(to: url, options: .atomic)
        #expect(throws: InspectorError.stale) { try session.pagePreview() }
    }

    @Test("Loses XHTML bleibt ohne passende Endung schreibgeschützt und löst keine Bildverweise auf",
          arguments: ["probe.xhtml", "probe.HTML", "probe", "probe.mp3"])
    func looseXHTML(name: String) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent(name)
        let doctype = #"<!DOCTYPE html>"#
        let bytes = Data([0xef, 0xbb, 0xbf]) + Data(doctype.utf8) + document(body: """
          <div class="section1"><p style="-d4-ref:'Probe.wert'">Loses Dokument</p>
            <img src="nachbar.png" alt="Farbprobe"/>
            <img src=" &#x9;data:image/png;base64,YQ==" alt="Inline"/>
          </div>
          """)
        try bytes.write(to: url)
        let format = try #require(try MediaFormats.detect(url))
        #expect(format.subformat == "fourDWritePro" && format.kind == .inspector)
        #expect(format.hasExtensionMismatch == !["probe.xhtml", "probe.HTML"].contains(name))
        #expect(!format.allowsWriting && !format.allowsArchiving)

        let session = try InspectorSession.open(url: url)
        #expect(session.hasPagePreview)
        let contents = try session.document()
        #expect(contents.embeddedItems.isEmpty)
        let rows = try session.page("image-references").rows
        #expect(rows == [["nachbar.png", "Farbprobe"], ["data:", "Inline"]])
        #expect(try session.page("expressions").rows.first?.first == "Probe.wert")
        #expect(try session.pagePreview()?.pages.first?.blocks.first?.text == "Loses Dokument")
        #expect(throws: InspectorError.unknownMember("nachbar.png")) { try session.child("nachbar.png") }
        #expect(throws: TagError.readOnly(path: url.path)) { try FileExport.write(Data(), to: url) }
        #expect(try Data(contentsOf: url) == bytes)
    }

    @Test("Loses XHTML erzwingt die Größen- und XML-Prüfung auch bei bekanntem Format")
    func looseXHTMLLimits() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("probe.xhtml")
        let large = document(body: String(repeating: "a", count: FourDWriteProXHTML.byteLimit))
        try large.write(to: url)
        let detected = try #require(try MediaFormats.detect(url))
        #expect(detected.kind == .inspector && detected.subformat == "fourDWritePro")
        #expect(throws: InspectorError.limitExceeded) { try InspectorSession.open(url: url) }
        #expect(throws: TagError.readOnly(path: url.path)) { try MediaFormats.requireWritable(url) }

        let ordinary = document(style: "html { -d4-version: 2.20 }", body: "<p>Anderer Typ</p>", namespace: false)
        try ordinary.write(to: url)
        #expect(try MediaFormats.detect(url) == nil)
        #expect(throws: InspectorError.unsupportedFormat) {
            try InspectorSession.open(url: url, format: detected)
        }

        try document(body: "<p>Defekt").write(to: url)
        #expect(throws: InspectorError.unsupportedFormat) { try InspectorSession.open(url: url) }
    }

    @Test("Späte XHTML-Wurzel bleibt unabhängig von der Endung geschützt",
          arguments: ["probe.xhtml", "probe.md"])
    func extendedXMLHead(name: String) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent(name)
        for prefix in [
            "<!--" + String(repeating: "a", count: 72_000) + "-->",
            String(repeating: " ", count: 65_530) + "<!DOCTYPE html>",
            String(repeating: "\n", count: 70_000)
        ] {
            let bytes = Data(prefix.utf8) + document(body: "<p>Späte Wurzel</p>")
            try bytes.write(to: url)
            let format = try #require(try MediaFormats.detect(url))
            #expect(format.subformat == "fourDWritePro" && format.hasExtensionMismatch == (name == "probe.md"))
            #expect(try InspectorSession.open(url: url).document().textPreviews.first?.text == "Späte Wurzel")
            #expect(throws: TagError.readOnly(path: url.path)) { try MediaFormats.requireWritable(url) }
            #expect(try Data(contentsOf: url) == bytes)
        }
    }

    @Test("Unvollständiger XML-Kopf an der Probegrenze erteilt keine Schreibfreigabe")
    func unresolvedXMLHead() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).md")
        let bytes = Data("<!--".utf8) + Data(repeating: 97, count: FourDWriteProXHTML.byteLimit) +
            Data("-->".utf8) + document(body: "<p>Späte Wurzel</p>")
        try bytes.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(throws: TagError.readOnly(path: url.path)) { try MediaFormats.requireWritable(url) }
        #expect(throws: TagError.readOnly(path: url.path)) { try FileExport.write(Data(), to: url) }
        #expect(try Data(contentsOf: url) == bytes)
    }

    @Test("Eine Ordnerzuordnung für ZIP gibt den losen XHTML-Leser nicht frei")
    func explicitSelectionOfMislabeledXHTML() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("probe.4wp")
        try document(body: "<p>Loses Dokument</p>").write(to: url)
        let folderCandidate = try #require(MediaFormats.expandDetectedFiles([directory]).files.first)
        #expect(throws: (any Error).self) {
            try InspectorSession.open(url: folderCandidate.url, format: folderCandidate.format)
        }
        let direct = try InspectorSession.open(url: url)
        #expect(direct.format.hasExtensionMismatch)
        #expect(try direct.pagePreview()?.pages.first?.blocks.first?.text == "Loses Dokument")
    }

    private func document(style: String = "", body: String, namespace: Bool = true) -> Data {
        let declaration = namespace ? #" xmlns:w="http://www.4D.com""# : ""
        return Data("""
            <html xmlns="http://www.w3.org/1999/xhtml"\(declaration)>
            <head><style><![CDATA[\(style)]]></style></head>
            <body>\(body)</body></html>
            """.utf8)
    }
}
