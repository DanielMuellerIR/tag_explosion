import Foundation
import XCTest
@testable import TagExplosionCore

final class FourDWriteProXHTMLTests: XCTestCase {
    func testNamespaceAndStylesheetSignatures() throws {
        let prefix = "<x:html xmlns:x='http://www.w3.org/1999/xhtml' xmlns:other='http://www.4D.com'><x:head>"
        XCTAssertTrue(FourDWriteProXHTML.hasSignature(Data(prefix.utf8)))
        XCTAssertThrowsError(try FourDWriteProXHTML.inspect(Data(prefix.utf8), cancellation: nil))
        XCTAssertTrue(FourDWriteProXHTML.hasSignature(xhtml("<style>body{-d4-version:'21.2'}</style>")))
        XCTAssertFalse(FourDWriteProXHTML.hasSignature(xhtml("<style>body{color:red} /* -d4-version:99 */</style>")))
        XCTAssertFalse(FourDWriteProXHTML.hasSignature(xhtml("<style>body{content:'-d4-version:99'}</style>")))
        XCTAssertFalse(FourDWriteProXHTML.hasSignature(xhtml("<style>body{-d4-version:}</style>")))
        XCTAssertFalse(FourDWriteProXHTML.hasSignature(xhtml("<title>4D Write Pro / -d4-version</title>")))
        XCTAssertFalse(FourDWriteProXHTML.hasSignature(Data("<html xmlns:d='http://www.4D.com'/>".utf8)))
    }

    func testMetadataLayoutTextAndExpressions() throws {
        let input = Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:w="http://www.4D.com">
        <head w:custom="Custom value">
          <title>Example &amp; document</title>
          <meta name="author" content="Example author"/>
          <meta name="subject" content="Example subject"/>
          <meta name="company" content="Example company"/>
          <meta name="notes" content="Example note"/>
          <meta name="datetimeCreation" content="2026-01-02T03:04:05Z"/>
          <meta name="datetimeModified" content="2026-02-03T04:05:06Z"/>
          <style><![CDATA[
            body { -d4-version:'21.2'; -d4-font-default:'{"default":[]}'; -d4-hf-autofit:false;
                   background-image:url('paper;{1}.png'); background-size:210mm 297mm }
            div.section0 { -d4-page-width:210mm; -d4-page-orientation:portrait; -d4-page-margin:1cm 2cm }
            div.section1First { -d4-page-margin:3cm }
            div.section1FirstHeader { margin:2cm; height:12pt }
            table.data, table#alternate { -d4-ref:"DataSource({a:\\"b;c\\"})" }
            p { font-family: "Font, One", Serif }
          ]]></style>
        </head>
        <body>
          <div class="section1FirstHeader">
            <table class="data"><tr><td><span style="-d4-ref:'String(x; &quot;0&quot;)'">Header value</span></td></tr></table>
          </div>
          <p>Body <span style="-d4-ref:'Value'">value</span><br/>second line.</p>
          <p><a name="bookmark"/><a href="#bookmark">Link</a></p>
          <div class="section1Footer"><table id="alternate"><tr style="-d4-ref:'Row'"><td>Footer</td></tr></table></div>
        </body></html>
        """.utf8)
        let result = try FourDWriteProXHTML.inspect(input, cancellation: nil)
        XCTAssertEqual(result.formatVersion, "21.2")
        let metadata = try XCTUnwrap(result.sections.first { $0.id == "metadata" })
        XCTAssertEqual(metadata.fields.first { $0.label == "Titel" }?.value, "Example & document")
        XCTAssertEqual(metadata.fields.first { $0.label == "Autor" }?.value, "Example author")
        XCTAssertEqual(metadata.fields.first { $0.label == "Betreff" }?.value, "Example subject")
        XCTAssertEqual(metadata.fields.first { $0.label == "Firma" }?.value, "Example company")
        XCTAssertEqual(metadata.fields.first { $0.label == "Notizen" }?.value, "Example note")
        XCTAssertEqual(metadata.fields.first { $0.label == "Erstellt" }?.value, "2026-01-02T03:04:05Z")
        XCTAssertEqual(metadata.fields.first { $0.label == "Geändert" }?.value, "2026-02-03T04:05:06Z")
        XCTAssertEqual(metadata.fields.first { $0.key == "w:custom" }?.value, "Custom value")

        let layout = try XCTUnwrap(result.sections.first { $0.id == "layout" })
        XCTAssertEqual(layout.fields.first { $0.label == "Abschnitte" }?.value, "1")
        XCTAssertEqual(layout.fields.first { $0.label == "Blattbreite" }?.value, "210mm")
        XCTAssertFalse(layout.fields.contains { $0.key?.hasSuffix("-d4-page-height") == true })
        XCTAssertEqual(layout.fields.first { $0.key == "div.section1First:-d4-page-margin" }?.value, "3cm")
        XCTAssertEqual(layout.fields.first { $0.key == "div.section1FirstHeader:margin" }?.value, "2cm")
        XCTAssertEqual(layout.fields.first { $0.key == "body:-d4-hf-autofit" }?.value, "false")
        XCTAssertEqual(layout.fields.first { $0.key == "body:background-image" }?.value, "url('paper;{1}.png')")

        let structure = try XCTUnwrap(result.sections.first { $0.id == "structure" })
        XCTAssertEqual(structure.fields.map(\.value), ["2", "2", "1", "1", "Font, One, Serif"])
        XCTAssertEqual(result.textPreviews.first?.text, "Header value\nBody value\nsecond line.\nLink\nFooter")

        let expressions = try XCTUnwrap(result.tables.first)
        let page = try expressions.page(offset: 0, limit: 10, filter: nil, cancellation: nil)
        XCTAssertEqual(page.rows, [
            ["DataSource({a:\"b;c\"})", "Kopfzeile der ersten Seite", "Tabellen-Datenquelle", ".data"],
            ["DataSource({a:\"b;c\"})", "Fußzeile der Folgeseiten", "Tabellen-Datenquelle", "#alternate"],
            ["String(x; \"0\")", "Kopfzeile der ersten Seite", "Tabellenzeile", ".data"],
            ["Value", "Rumpf", "", ""],
            ["Row", "Fußzeile der Folgeseiten", "Tabellenzeile", "#alternate"],
        ])
    }

    func testRejectsUnsafeXMLAndEnforcesDepth() throws {
        let valid = "<html xmlns='http://www.w3.org/1999/xhtml' xmlns:d='http://www.4D.com'>"
        let hostile = [
            "<!DOCTYPE html SYSTEM 'file:///example.dtd'>\(valid)</html>",
            "<!DOCTYPE html PUBLIC 'name' 'file:///example.dtd'>\(valid)</html>",
            "<!DOCTYPE html [<!ENTITY example 'unsafe'>]>\(valid)&example;</html>",
            "<!DOCTYPE html>\(valid)<!ENTITY forbidden 'unsafe'></html>",
            "<?xml version='1.0' encoding='UTF-16'?>\(valid)</html>",
            "\(valid)&unknown;</html>",
            "\(valid)<body></html>",
            "\(valid)</html><extra/>",
        ]
        for (index, xml) in hostile.enumerated() {
            if index < 5 { XCTAssertFalse(FourDWriteProXHTML.hasSignature(Data(xml.utf8)), xml) }
            XCTAssertThrowsError(try FourDWriteProXHTML.inspect(Data(xml.utf8), cancellation: nil), xml)
        }
        let nested = valid + String(repeating: "<div>", count: 128) + String(repeating: "</div>", count: 128) + "</html>"
        XCTAssertThrowsError(try FourDWriteProXHTML.inspect(Data(nested.utf8), cancellation: nil)) {
            XCTAssertEqual($0 as? InspectorError, .limitExceeded)
        }

        let cancellation = ExternalToolRunner.Cancellation()
        cancellation.cancel()
        XCTAssertThrowsError(try FourDWriteProXHTML.inspect(xhtml(""), cancellation: cancellation)) {
            XCTAssertTrue($0 is CancellationError)
        }
    }

    func testCountsFullPreviewAndBoundsItsText() throws {
        let count = InspectorLimits.maximumTextCharacters + 100
        let text = String(repeating: "ä", count: count)
        let xml = "<html xmlns='http://www.w3.org/1999/xhtml' xmlns:w='http://www.4D.com'><body><p>\(text)</p><script>hidden</script></body></html>"
        let result = try FourDWriteProXHTML.inspect(Data(xml.utf8), cancellation: nil)
        let preview = try XCTUnwrap(result.textPreviews.first)
        XCTAssertEqual(preview.text.count, InspectorLimits.maximumTextCharacters)
        XCTAssertEqual(preview.totalCharacters, count)
        XCTAssertTrue(preview.isTruncated)
    }

    private func xhtml(_ head: String) -> Data {
        Data("<html xmlns='http://www.w3.org/1999/xhtml'><head>\(head)</head><body/></html>".utf8)
    }
}
