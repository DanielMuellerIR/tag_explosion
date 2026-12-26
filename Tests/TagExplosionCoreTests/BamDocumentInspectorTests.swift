import Foundation
import TagExplosionTestSupport
import Testing
import ZIPFoundation
@testable import TagExplosionCore

@Suite("BAM-Dokument")
struct BamDocumentInspectorTests {
    @Test("Dokument und Archivkette unabhängig von der Endung lesen",
          arguments: ["bericht.bamdoc", "bericht", "bericht.epub"])
    func readsDocument(name: String) throws {
        let bytes = try fixture()
        try withFile(name, bytes) { url in
            let format = try #require(try MediaFormats.detect(url))
            #expect(format.kind == .inspector && format.subformat == "bamdoc")
            #expect(format.hasExtensionMismatch == (name != "bericht.bamdoc"))
            #expect(!format.allowsWriting && !format.allowsArchiving)
            let root = try InspectorSession.open(url: url)
            let document = try root.document()
            #expect(document.formatID == "bamdoc" && document.formatVersion == "1")
            #expect(document.sections.first(where: { $0.id == "document" })?.fields
                .contains(where: { $0.value == "synthetischer-brief" }) == true)
            #expect(document.sections.first(where: { $0.id == "layout" })?.fields
                .contains(where: { $0.value.contains("595") }) == true)
            #expect(document.sections.first(where: { $0.id == "template" })?.fields
                .contains(where: { $0.key == "templateKey" && $0.value == "synthetische-vorlage" }) == true)
            #expect(try root.page("page-bands").rows.count == 1)
            #expect(try root.page("losses", filter: "Synthetischer Layoutverlust").rows.count == 1)
            let values = try root.page("values", filter: "ref-ernte")
            let row = try #require(values.rows.first)
            #expect(row.contains("Probe.Wert"))
            #expect(row.contains("Violette Probe"))
            #expect(row.contains("Wert aus Testquelle"))
            #expect(document.textPreviews.first(where: { $0.id == "excerpt" })?.text
                .contains("Synthetischer Brief für die Dokumentprüfung.") == true)

            let extra = try #require(document.sections.first { $0.id == "additional-fields" })
            #expect(extra.isCollapsible)
            #expect(extra.fields.contains { $0.value.contains("Zusatz im Dateikopf") })
            #expect(extra.fields.contains { $0.value.contains("Rasterbogen") })

            let member = try #require(document.embeddedItems.first { $0.memberID == "originalArchive" })
            #expect(member.displayName == "originalArchive.4wp")
            #expect(member.canDrillDown && (member.byteSize ?? 0) > 0)
            let original = try root.child(member.memberID)
            let archive = try original.document()
            #expect(archive.formatID == "fourDWritePro")
            #expect(archive.sections.flatMap(\.fields).contains { $0.value == "Formularprobe" })
            let nestedImage = try original.child("assets/sample.png")
            #expect(nestedImage.memberPath == ["originalArchive", "assets/sample.png"])
            let nestedPreview = try #require(try nestedImage.previewImage())
            let archivedImage = try root.child("archiveMembers/0")
            let archivedPreview = try #require(try archivedImage.previewImage())
            #expect(nestedPreview.mimeType == "image/png")
            #expect(try root.child("anchoredImages/0").previewImage()?.data == nestedPreview.data)
            #expect(try root.child("referenceImages/ref-bild").previewImage()?.data == nestedPreview.data)
            #expect(archivedPreview.data == nestedPreview.data)
            #expect(throws: TagError.readOnly(path: url.path)) {
                try FileExport.write(Data(), to: url)
            }
            #expect(try Data(contentsOf: url) == bytes)
        }
    }

    @Test("Künftige Version bleibt sichtbar und zeigt einen Versionshinweis")
    func futureVersion() throws {
        try withFile("future.bamdoc", fixture("office-future.bamdoc")) { url in
            let document = try InspectorSession.open(url: url).document()
            #expect(document.formatVersion == "99")
            #expect(!document.warnings.isEmpty)
            #expect(document.sections.contains { $0.id == "additional-fields" })
            #expect(document.embeddedItems.contains { $0.memberID == "originalArchive" })
        }
    }

    @Test("Zusatzfelder zeigen einen begrenzten Textauszug und melden Kürzung")
    func boundsFutureText() throws {
        let extra = "Probe " + String(repeating: "🙂", count: 10_000)
        let bytes = try JSONSerialization.data(withJSONObject: [
            "format": "BAM-Dokument", "version": 99, "document": ["unknownText": extra], "values": []
        ])
        try withFile("zusatz.bamdoc", bytes) { url in
            let document = try InspectorSession.open(url: url).document()
            let section = try #require(document.sections.first { $0.id == "additional-fields" })
            let text = try #require(section.fields.first?.value)
            #expect(document.isTruncated)
            #expect(text.hasPrefix("Probe ") && extra.hasPrefix(text) && text.utf8.count <= 160)
        }
    }

    @Test("Seitenvorschau zeigt aufgezeichneten BAM-Inhalt und Umbrüche ohne Archivzugriff")
    func showsRecordedPages() throws {
        let literal = "<em>Wortlaut</em> · https://example.invalid/probe"
        let document: [String: Any] = [
            "originalArchive": "%%%=",
            "runs": [
                ["text": "Befund: "], ["text": literal + "\n"],
                ["text": "\u{FFFC}", "tableAnchorID": "probe"],
                ["text": "\u{000C}", "sectionStartID": "anhang"],
                ["text": "Zweite Seite"]
            ],
            "expectedPDF": ["width": 595, "height": 842],
            "firstPageMargins": ["left": 44.0, "top": -200.0, "right": 100_000.0],
            "pageBands": [["kind": "firstHeader", "runs": [["text": "Briefkopf"]]]],
            "followingSections": [
                ["id": "anhang", "orientation": "landscape", "margins": ["left": 38.0],
                 "pageBands": [["kind": "footer", "runs": [["text": "Anhangfuß"]]]]]
            ],
            "tables": [["id": "probe", "rows": [["cells": [
                ["runs": [["text": "Aufgezeichnet"]], "computedRuns": [["text": "Verworfen"]]],
                ["isCovered": true, "runs": [["text": "Verdeckt"]]],
                ["runs": [["text": "Tabellenspalte"]]]
            ]]]]]
        ]
        let bytes = try JSONSerialization.data(withJSONObject: [
            "format": "BAM-Dokument", "version": 1, "document": document, "values": []
        ])
        try withFile("seiten.bamdoc", bytes) { url in
            let session = try InspectorSession.open(url: url)
            #expect(session.hasPagePreview)
            let preview = try #require(try session.pagePreview())
            #expect(!preview.isTruncated)
            #expect(preview.pages.count == 2)
            let first = try #require(preview.pages.first)
            let second = try #require(preview.pages.last)
            #expect(first.header == "Briefkopf")
            #expect(first.width == 595 && first.height == 842)
            #expect(first.margins.left == 44 && first.margins.top == 12 && first.margins.right == 144)
            #expect(first.blocks.first?.text == "Befund: " + literal)
            #expect(first.blocks.last?.rows == [["Aufgezeichnet", "", "Tabellenspalte"]])
            #expect(second.width == 842 && second.height == 595)
            #expect(second.margins.left == 38 && second.header == nil && second.footer == "Anhangfuß")
            #expect(second.blocks.first?.text == "Zweite Seite")
            #expect(throws: (any Error).self) { try session.child("originalArchive") }
            #expect(try Data(contentsOf: url) == bytes)
        }
    }

    @Test("BAM-Seitenvorschau nutzt das enthaltene 4DWP erst bei Bedarf")
    func fallsBackToArchive() throws {
        let original = try fixture("writepro.4wp")
        try withFile("nur-archiv.bamdoc", documentContainingArchive(original.base64EncodedString())) { url in
            let session = try InspectorSession.open(url: url)
            #expect(session.hasPagePreview)
            let preview = try #require(try session.pagePreview())
            #expect(preview.pages.flatMap(\.blocks).contains { $0.text?.contains("Prüfungstext") == true })
            try Data().write(to: url)
            #expect(throws: InspectorError.stale) { try session.pagePreview() }
        }
    }

    @Test("Ein langer BAM-Textlauf erhält seine kurzen Absätze und den späteren Seitenumbruch")
    func preservesLongRunWithShortParagraphs() throws {
        let paragraphs = (1...24).map { "Absatz \($0) " + String(repeating: "Wort ", count: 37) }
        let text = paragraphs.joined(separator: "\n") + "\u{000C}Text nach dem Seitenumbruch"
        #expect(text.utf8.count > InspectorPagePreview.maximumBlockBytes)
        let bytes = try JSONSerialization.data(withJSONObject: [
            "format": "BAM-Dokument", "version": 1,
            "document": ["runs": [["text": text]]], "values": []
        ])
        try withFile("text.bamdoc", bytes) { url in
            let preview = try #require(try InspectorSession.open(url: url).pagePreview())
            #expect(!preview.isTruncated)
            #expect(preview.pages.flatMap(\.blocks).compactMap(\.text) == paragraphs + ["Text nach dem Seitenumbruch"])
            #expect(preview.pages.last?.blocks.first?.text == "Text nach dem Seitenumbruch")
        }
    }

    @Test("Ein langer BAM-Textlauf nach einem frühen Umbruch verdrängt den ersten Seitenkopf nicht")
    func keepsFirstPageBandWithLongRun() throws {
        let text = "Erste Seite\u{000C}" + String(repeating: "Fortsetzung ", count: 5_000)
        let document: [String: Any] = [
            "runs": [["text": text]],
            "pageBands": [["kind": "firstHeader", "runs": [["text": "Briefkopf"]]]]
        ]
        let bytes = try JSONSerialization.data(withJSONObject: [
            "format": "BAM-Dokument", "version": 1, "document": document, "values": []
        ])
        try withFile("lang.bamdoc", bytes) { url in
            let preview = try #require(try InspectorSession.open(url: url).pagePreview())
            #expect(preview.isTruncated)
            #expect(preview.pages.first?.header == "Briefkopf")
            #expect(preview.pages.first?.blocks.first?.text == "Erste Seite")
        }
    }

    @Test("Leere Blätter und fortlaufende Abschnitte behalten die Reihenfolge der Seitenbänder")
    func preservesBlankPagesAndFollowingBand() throws {
        let document: [String: Any] = [
            "runs": [
                ["text": "Erstes Blatt\n"],
                ["text": "\u{2060}", "sectionStartID": "abschnitt-zwei"],
                ["text": "Fortsetzung auf demselben Blatt"],
                ["text": "\u{000C}\u{000C}"],
                ["text": "Drittes Blatt"]
            ],
            "margins": ["left": 40],
            "pageBands": [["kind": "rightHeader", "runs": [["text": "Erster Kopf"]]]],
            "followingSections": [
                ["id": "abschnitt-zwei", "margins": ["left": 60], "pageBands": [
                    ["kind": "leftHeader", "runs": [["text": "Linker Kopf"]]],
                    ["kind": "rightHeader", "runs": [["text": "Rechter Kopf"]]]
                ]]
            ]
        ]
        let bytes = try JSONSerialization.data(withJSONObject: [
            "format": "BAM-Dokument", "version": 1, "document": document, "values": []
        ])
        try withFile("umbruch.bamdoc", bytes) { url in
            let session = try InspectorSession.open(url: url)
            let preview = try #require(try session.pagePreview())
            #expect(preview.pages.map(\.header) == ["Erster Kopf", "Linker Kopf", "Rechter Kopf"])
            #expect(preview.pages.map { $0.margins.left } == [40, 60, 60])
            #expect(preview.pages.map { $0.blocks.compactMap(\.text) } ==
                    [["Erstes Blatt", "Fortsetzung auf demselben Blatt"], [], ["Drittes Blatt"]])
        }
    }

    @Test("Unvollständiges JSON wird auch mit passender Endung nicht als BAM-Dokument erkannt")
    func rejectsMalformedJSON() throws {
        try withFile("unvollstaendig.bamdoc", fixture("office-malformed.bamdoc")) { url in
            let format = try MediaFormats.detect(url)
            #expect(format == nil)
            #expect(throws: InspectorError.unsupportedFormat) {
                try InspectorSession.open(url: url)
            }
        }
    }

    @Test("JSON-Escapes im Base64-Archiv bleiben beim Drill-down erhalten")
    func escapedArchive() throws {
        let input = String(decoding: try fixture(), as: UTF8.self)
        let prefix = #""originalArchive":""#
        let key = try #require(input.range(of: prefix))
        // Jedes hier erzeugte ZIP beginnt mit PK und damit mit U im Base64-Text.
        #expect(input[key.upperBound...].first == "U")
        var escaped = input
        escaped.replaceSubrange(key.upperBound...key.upperBound, with: #"\u0055"#)
        try withFile("escape.bamdoc", Data(escaped.utf8)) { url in
            let image = try InspectorSession.open(url: url).child("originalArchive").child("assets/sample.png")
            #expect(try image.previewImage() != nil)
        }
    }

    @Test("Fehlerhafte Archivbytes werden erst beim Zugriff benötigt")
    func invalidArchiveIsLazy() throws {
        let bytes = documentContainingArchive(#"%%%="#)
        try withFile("binärfehler.bamdoc", bytes) { url in
            let root = try InspectorSession.open(url: url)
            #expect(try root.document().embeddedItems.contains { $0.memberID == "originalArchive" })
            #expect(throws: (any Error).self) { try root.child("originalArchive") }
            #expect(try Data(contentsOf: url) == bytes)
        }
    }

    @Test("Die entpackte XHTML-Grenze gilt beim Drill-down aus BAM")
    func expandedArchiveIsLimited() throws {
        let zipURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-bam-limit-\(UUID().uuidString).zip")
        defer { try? FileManager.default.removeItem(at: zipURL) }
        let source = Data(#"<html xmlns="http://www.w3.org/1999/xhtml" xmlns:w="http://www.4D.com"><body>"#.utf8)
            + Data(repeating: 65, count: FourDWriteProXHTML.byteLimit) + Data("</body></html>".utf8)
        do {
            let archive = try Archive(url: zipURL, accessMode: .create)
            try archive.addEntry(with: "main.html", type: .file, uncompressedSize: Int64(source.count),
                                 compressionMethod: .deflate) { position, length in
                source.subdata(in: Int(position)..<(Int(position) + length))
            }
        }
        let zip = try Data(contentsOf: zipURL)
        let bytes = documentContainingArchive(zip.base64EncodedString())
        try withFile("grosses-mitglied.bamdoc", bytes) { url in
            let root = try InspectorSession.open(url: url)
            #expect(try root.document().embeddedItems.contains { $0.memberID == "originalArchive" })
            #expect(throws: InspectorError.limitExceeded) { try root.child("originalArchive") }
        }
    }

    @Test("JSON oberhalb der BAM-Dateigrenze wird nicht geöffnet")
    func fileSizeLimit() throws {
        var bytes = try fixture()
        bytes.append(Data(repeating: 32, count: 32 * 1024 * 1024 - bytes.count + 1))
        try withFile("ueber-limit.bamdoc", bytes) { url in
            let format = try MediaFormats.detect(url)
            #expect(format == nil)
            #expect(throws: InspectorError.unsupportedFormat) { try InspectorSession.open(url: url) }
        }
    }

    private func fixture(_ name: String = "office.bamdoc") throws -> Data {
        try Data(contentsOf: MediaTestFixtures.directory().appendingPathComponent(name))
    }

    private func documentContainingArchive(_ encoded: String) -> Data {
        Data(#"{"format":"BAM-Dokument","version":1,"document":{"originalArchive":""#.utf8)
            + Data(encoded.utf8) + Data(#""},"values":[]}"#.utf8)
    }

    private func withFile(_ name: String, _ bytes: Data, _ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("tagx-bamdoc-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent(name)
        try bytes.write(to: url)
        try body(url)
    }
}
