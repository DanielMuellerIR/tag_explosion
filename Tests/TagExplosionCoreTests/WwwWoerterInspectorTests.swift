import Foundation
import TagExplosionTestSupport
import Testing
@testable import TagExplosionCore

@Suite("wwwWörter-Inspektor")
struct WwwWoerterInspectorTests {
    @Test("ZIP und TAR+XZ zeigen dieselben Tabellen und EPUB-Daten",
          arguments: ["companion-zip.wwwoerter", "companion-xz.wwwoerter"])
    func archive(name: String) throws {
        let fixtures = try MediaTestFixtures.directory()
        let url = fixtures.appendingPathComponent(name)
        let root = try InspectorSession.open(url: url)
        #expect(root.format.subformat == "wwwoerter")
        #expect(!root.format.allowsWriting && !root.format.allowsArchiving)
        let document = try root.document()
        #expect(document.formatVersion == "1.0")
        #expect(document.sections.first?.fields.first?.value == (name.contains("xz") ? "TAR+XZ" : "ZIP"))
        #expect(document.sections.contains { section in
            section.id == "summary" && section.fields.contains { $0.key == "translations" && $0.value == "en" }
        })
        #expect(document.textPreviews.first(where: { $0.id == "teaser" })?.isCollapsible == false)
        #expect(document.textPreviews.first(where: { $0.id == "synopsis" })?.isCollapsible == true)
        #expect(document.tables.first(where: { $0.id == "text-blocks" })?.firstPage.totalRows == 145)
        let page = try root.page("text-blocks", offset: 75, limit: 3)
        #expect(page.rows.compactMap(\.last) == ["Probe 075", "Probe 076", "Probe 077"])
        #expect(page.totalRows == 145 && page.hasMore)
        let search = try root.page("text-blocks", offset: 2, limit: 3, filter: "probe 13")
        #expect(search.rows.compactMap(\.last) == ["Probe 132", "Probe 133", "Probe 134"])
        #expect(search.totalRows == 10 && search.hasMore)
        #expect(document.embeddedItems.contains { $0.memberID == "summary_audio/intro.m4a" && !$0.canDrillDown })
        #expect(throws: InspectorError.unavailableMember("summary_audio/intro.m4a")) {
            try root.child("summary_audio/intro.m4a")
        }

        let child = try root.child("epub_0.epub")
        let direct = try InspectorSession.open(url: fixtures.appendingPathComponent("book-inspector.epub"))
        let childDocument = try child.document()
        let directDocument = try direct.document()
        #expect(childDocument.sections == directDocument.sections)
        #expect(childDocument.formatVersion == directDocument.formatVersion)
        #expect(childDocument.embeddedItems == directDocument.embeddedItems)
        #expect(child.memberPath == ["epub_0.epub"])
        let cover = try child.child("cover")
        let directCover = try direct.child("cover")
        #expect(try cover.previewImage() == directCover.previewImage())
        #expect(cover.memberPath == ["epub_0.epub", "cover"])
    }

    @Test("Falsche Endung, Ordnerliste und unsicherer TAR-Pfad")
    func safeguards() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixtures = try MediaTestFixtures.directory()
        let xz = fixtures.appendingPathComponent("companion-xz.wwwoerter")
        for name in ["probe", "probe.mp3", "probe.wwwoerter"] {
            let url = directory.appendingPathComponent(name)
            try FileManager.default.copyItem(at: xz, to: url)
            #expect(try MediaFormats.detect(url)?.hasExtensionMismatch == (name != "probe.wwwoerter"))
            #expect(throws: TagError.readOnly(path: url.path)) {
                try FileExport.write(Data(), to: url)
            }
        }
        let bad = fixtures.appendingPathComponent("companion-unsafe.wwwoerter")
        #expect(try MediaFormats.detect(bad)?.subformat == "wwwoerter")
        #expect(throws: InspectorError.unsupportedFormat) { try InspectorSession.open(url: bad) }
        #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("outside.txt").path))
    }
}
