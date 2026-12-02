import Foundation
import TagExplosionCore
import TagExplosionTestSupport
import Testing

@Suite("tagx inspect")
struct InspectCommandTests {
    @Test("4D Write Pro wird mit falscher Endung geöffnet und schützt das Original")
    func writePro() throws {
        let fixture = try TagxFixtures.url("writepro.4wp")
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("tagx-4wp-\(UUID()).epub")
        try FileManager.default.copyItem(at: fixture, to: source)
        defer { try? FileManager.default.removeItem(at: source) }
        let shown = try runTagx(arguments: ["inspect", source.path, "--json"])
        #expect(shown.status == 0, Comment(rawValue: shown.stderr))
        let document = try JSONDecoder().decode(InspectorDocument.self, from: Data(shown.stdout.utf8))
        #expect(document.formatID == "fourDWritePro" && document.detectionNote != nil)
        let image = try runTagx(arguments: ["inspect", source.path, "--member", "assets/sample.png", "--json"])
        #expect(image.status == 0, Comment(rawValue: image.stderr))
        #expect(image.stdout.contains("image/png"))
        let set = try runTagx(arguments: ["ebook", "set", source.path, "--title", "Überschreiben", "--no-backup"])
        #expect(set.status == 1 && set.stderr.contains("read-only"))
    }

    @Test("Später 4DWP-Namensraum sperrt Markdown-Schreibbefehle")
    func protectsLooseWriteProBehindLongPrologue() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).md")
        let prologue = "<!--" + String(repeating: "a", count: 72_000) + "-->"
        let bytes = Data((prologue + """
            <html xmlns="http://www.w3.org/1999/xhtml" xmlns:w="http://www.4D.com">
              <body><p>Späte Wurzel</p></body>
            </html>
            """).utf8)
        try bytes.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let inspected = try runTagx(arguments: ["inspect", url.path, "--json"])
        try #require(inspected.status == 0, Comment(rawValue: inspected.stderr))
        let report = try JSONDecoder().decode(InspectorDocument.self, from: Data(inspected.stdout.utf8))
        #expect(report.formatID == "fourDWritePro" && report.detectionNote != nil)
        let result = try runTagx(arguments: ["doc", "set", url.path, "--title", "Überschreiben", "--no-backup"])
        #expect(result.status == 1 && result.stderr.contains("read-only"))
        #expect(try Data(contentsOf: url) == bytes)
    }
    @Test("Loses 4DWP-XHTML ist mit und ohne passende Endung lesbar und schreibgeschützt",
          arguments: [("html", false), ("xhtml", false), ("", true), ("epub", true)])
    func looseWritePro(suffix: String, mismatch: Bool) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-xhtml-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent(suffix.isEmpty ? "document" : "document.\(suffix)")
        let original = Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:w="http://www.4D.com">
          <head><title>Metadatenprobe</title><meta name="author" content="Testperson"/></head>
          <body><p style="-d4-ref: 'Example()'">Prüfungstext</p><img src="neighbour.nfo" alt="Probe"/></body>
        </html>
        """.utf8)
        try original.write(to: source)
        try Data("<movie><title>Nachbarinhalt</title></movie>".utf8)
            .write(to: directory.appendingPathComponent("neighbour.nfo"))

        let shown = try runTagx(arguments: ["inspect", source.path, "--json"])
        try #require(shown.status == 0, Comment(rawValue: shown.stderr))
        let document = try JSONDecoder().decode(InspectorDocument.self, from: Data(shown.stdout.utf8))
        #expect(document.formatID == "fourDWritePro")
        #expect((document.detectionNote != nil) == mismatch)
        #expect(document.textPreviews.contains { $0.text.contains("Prüfungstext") })
        let imageReferences = try #require(document.tables.first { $0.id == "image-references" })
        #expect(imageReferences.firstPage.rows == [["neighbour.nfo", "Probe"]])
        #expect(document.embeddedItems.isEmpty)
        #expect(!shown.stdout.contains("Nachbarinhalt"))

        let section = try runTagx(arguments: ["inspect", source.path, "--section", "metadata", "--json"])
        try #require(section.status == 0, Comment(rawValue: section.stderr))
        let metadata = try JSONDecoder().decode(InspectorSection.self, from: Data(section.stdout.utf8))
        #expect(metadata.fields.contains { $0.value == "Metadatenprobe" })
        #expect(metadata.fields.contains { $0.value == "Testperson" })

        let table = try runTagx(arguments: ["inspect", source.path, "--table", "expressions",
                                           "--filter", "Example()", "--limit", "1", "--json"])
        try #require(table.status == 0, Comment(rawValue: table.stderr))
        let page = try JSONDecoder().decode(InspectorTablePage.self, from: Data(table.stdout.utf8))
        #expect(page.rows.first?.first == "Example()")
        #expect(page.rows.count == 1)

        let child = try runTagx(arguments: ["inspect", source.path, "--member", "neighbour.nfo", "--json"])
        #expect(child.status == 1 && child.stderr.contains("Unknown embedded member"))
        let rename = try runTagx(arguments: ["rename", "--apply", "--pattern", "%{title}", source.path])
        #expect(rename.status == 1 && rename.stderr.contains("read-only"))
        #expect(try Data(contentsOf: source) == original)
    }

    @Test("Generisches XHTML und vorgetäuschte 4DWP-Signaturen bleiben unerkannt", arguments: [
        #"<html xmlns="http://www.w3.org/1999/xhtml"><body><p>Probe</p></body></html>"#,
        #"<html xmlns="http://www.w3.org/1999/xhtml"><body xmlns:w="http://www.4D.com">Probe</body></html>"#,
        #"<!-- <html xmlns="http://www.w3.org/1999/xhtml" xmlns:w="http://www.4D.com"> --><html xmlns="http://www.w3.org/1999/xhtml"><body>Probe</body></html>"#,
        #"<!DOCTYPE html [<!ENTITY probe 'Probe'>]><html xmlns="http://www.w3.org/1999/xhtml" xmlns:w="http://www.4D.com"><body>&probe;</body></html>"#,
    ])
    func rejectsNonWriteProXHTML(_ xhtml: String) throws {
        let source = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-not-4dwp-\(UUID()).xhtml")
        try Data(xhtml.utf8).write(to: source)
        defer { try? FileManager.default.removeItem(at: source) }
        let shown = try runTagx(arguments: ["inspect", source.path, "--json"])
        #expect(shown.status == 1, Comment(rawValue: shown.stderr))
        #expect(shown.stdout.isEmpty)
    }

    @Test("TAR+XZ erreicht das Cover eines eingebetteten EPUB mit wiederholtem --member")
    func companion() throws {
        let fixture = try TagxFixtures.url("companion-xz.wwwoerter")
        let page = try runTagx(arguments: ["inspect", fixture.path, "--table", "text-blocks",
                                          "--offset", "74", "--limit", "3", "--json"])
        #expect(page.status == 0, Comment(rawValue: page.stderr))
        let result = try JSONDecoder().decode(InspectorTablePage.self, from: Data(page.stdout.utf8))
        #expect(result.rows.compactMap(\.last) == ["Probe 074", "Probe 075", "Probe 076"])
        let cover = try runTagx(arguments: ["inspect", fixture.path, "--member", "epub_0.epub",
                                           "--member", "cover", "--json"])
        #expect(cover.status == 0, Comment(rawValue: cover.stderr))
        let document = try JSONDecoder().decode(InspectorDocument.self, from: Data(cover.stdout.utf8))
        #expect(document.formatID == "png")
        #expect(document.sections.first?.id == "image")
    }

    @Test("BAM-Dokument lädt 4D Write Pro und ein Bild erst über --member")
    func bamDocument() throws {
        let fixture = try TagxFixtures.url("office.bamdoc")
        let values = try runTagx(arguments: ["inspect", fixture.path, "--table", "values", "--json"])
        #expect(values.status == 0, Comment(rawValue: values.stderr))
        let page = try JSONDecoder().decode(InspectorTablePage.self, from: Data(values.stdout.utf8))
        #expect(page.rows.contains { $0.contains("Violette Probe") })
        let child = try runTagx(arguments: ["inspect", fixture.path, "--member", "originalArchive",
                                           "--member", "assets/sample.png", "--json"])
        #expect(child.status == 0, Comment(rawValue: child.stderr))
        let document = try JSONDecoder().decode(InspectorDocument.self, from: Data(child.stdout.utf8))
        #expect(document.formatID == "png")
        #expect(document.sections.first?.id == "image")
    }

    @Test("Einheitliches JSON mit erkanntem Format, Textlimit und ausgewähltem Abschnitt")
    func mismatchedInput() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-inspect-\(UUID()).epub")
        let original = Data("<movie><title>Probe</title><plot>Beispieltext</plot></movie>".utf8)
        try original.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let run = try runTagx(arguments: ["inspect", url.path, "--json", "--max-text", "3"])
        #expect(run.status == 0, Comment(rawValue: run.stderr))
        let report = try JSONDecoder().decode(InspectorDocument.self, from: Data(run.stdout.utf8))
        #expect(report.formatID == "nfo" && report.detectionNote != nil)
        #expect(report.textPreviews.first?.text == "Bei")
        let section = try runTagx(arguments: ["inspect", url.path, "--json", "--section", "nfo"])
        #expect(section.status == 0)
        let item = try JSONDecoder().decode(InspectorSection.self, from: Data(section.stdout.utf8))
        #expect(item.fields.contains { $0.value == "Probe" })
        let missing = try runTagx(arguments: ["inspect", url.path, "--table", "unknown"])
        #expect(missing.status == 1 && missing.stderr.contains("Unknown table"))
        #expect(try Data(contentsOf: url) == original)
    }

    @Test("Ein EPUB-Cover ist ein lesbares Kind mit Bildmetadaten")
    func embeddedImage() throws {
        guard TagxFixtures.isAvailable else { return }
        let url = try TagxFixtures.url("book2.epub")
        let list = try runTagx(arguments: ["inspect", url.path, "--list-members", "--json"])
        #expect(list.status == 0, Comment(rawValue: list.stderr))
        let items = try JSONDecoder().decode([InspectorEmbeddedItem].self, from: Data(list.stdout.utf8))
        let cover = try #require(items.first)
        #expect(cover.canDrillDown && (cover.byteSize ?? 0) > 0)
        let child = try runTagx(arguments: ["inspect", url.path, "--member", cover.memberID, "--json"])
        #expect(child.status == 0, Comment(rawValue: child.stderr))
        let document = try JSONDecoder().decode(InspectorDocument.self, from: Data(child.stdout.utf8))
        #expect(document.sections.first?.id == "image")
        #expect(!child.stdout.contains("base64"))
    }
}
