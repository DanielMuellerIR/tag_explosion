import Foundation
import TagExplosionTestSupport
import Testing
import ZIPFoundation
@testable import TagExplosionCore

@Suite("4D Write Pro ZIP")
struct FourDWriteProArchiveTests {
    @Test("Archiv und Mitglieder werden bei passender, fehlender und falscher Endung gelesen",
          arguments: ["bericht.4wp", "bericht", "bericht.epub"])
    func readsArchive(name: String) throws {
        let directory = try workspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent(name)
        let fixture = try MediaTestFixtures.directory().appendingPathComponent("writepro.4wp")
        try FileManager.default.copyItem(at: fixture, to: url)
        let format = try #require(try MediaFormats.detect(url))
        #expect(format.kind == .inspector && format.subformat == "fourDWritePro")
        #expect(format.hasExtensionMismatch == (name != "bericht.4wp"))
        #expect(!format.allowsWriting && !format.allowsArchiving)

        let root = try InspectorSession.open(url: url, format: format)
        let document = try root.document()
        #expect(document.formatVersion == "2.20")
        #expect(document.sections.flatMap(\.fields).contains { $0.value == "Formularprobe" })
        #expect(document.tables.first(where: { $0.id == "images" })?.firstPage.rows.count == 2)
        let child = try root.child("assets/sample.png")
        #expect(try child.previewImage() != nil)
        let vector = try root.child("assets/vector.svg")
        #expect(try vector.document().sections.flatMap(\.fields).contains { $0.value == "image/svg+xml" })
        #expect(try vector.previewImage() == nil)
        #expect(throws: TagError.readOnly(path: url.path)) {
            try FileExport.write(Data(), to: url)
        }
    }

    @Test("Gewöhnliches XHTML und andere ZIP-Typen werden abgegrenzt")
    func excludesOtherArchives() throws {
        let directory = try workspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        let ordinary = directory.appendingPathComponent("ordinary.4wp")
        try write([
            ("main.html", Data(#"<html xmlns="http://www.w3.org/1999/xhtml"><body>Normal</body></html>"#.utf8)),
        ], to: ordinary)
        #expect(try MediaFormats.detect(ordinary) == nil)
        let epub = directory.appendingPathComponent("book.epub")
        try write([("META-INF/container.xml", Data("<container/>".utf8)), ("main.html", archiveXHTML())], to: epub)
        #expect(try MediaFormats.detect(epub)?.kind == .ebook)
    }

    @Test("DTD, zu großes XHTML und unsichere ZIP-Pfade werden abgelehnt")
    func rejectsHostileInput() throws {
        let directory = try workspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        let dtd = directory.appendingPathComponent("external.4wp")
        let declaration = Data(#"<!DOCTYPE html SYSTEM "https://example.invalid/fixture.dtd">"#.utf8)
        try write([("main.html", declaration + archiveXHTML())], to: dtd)
        #expect(try MediaFormats.detect(dtd) == nil)

        let bomb = directory.appendingPathComponent("large.4wp")
        let xhtml = archiveXHTML(text: String(repeating: "a", count: FourDWriteProXHTML.byteLimit + 1))
        try write([("main.html", xhtml)], to: bomb)
        #expect(try MediaFormats.detect(bomb)?.kind == .inspector)
        #expect(throws: InspectorError.limitExceeded) { try InspectorSession.open(url: bomb) }

        let traversal = directory.appendingPathComponent("unsafe.4wp")
        try write([("main.html", archiveXHTML()), ("../sample.png", Data([0]))], to: traversal)
        #expect(throws: InspectorError.unsafeArchiveMember) { try InspectorSession.open(url: traversal) }
    }

    @Test("Ein beschädigter Eintragskopf darf kein unvollständiges ZIP-Inventar liefern")
    func rejectsIncompleteInventory() throws {
        let directory = try workspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("document.4wp")
        try write([("main.html", archiveXHTML()), ("note.txt", Data("Probe".utf8))], to: url)
        let valid = try Data(contentsOf: url)
        let source = InspectorSource.embedded(name: "document.4wp", data: valid)
        #expect(try InspectorZip.withArchive(source) { archive in
            try InspectorZip.verifiedEntries(in: archive, source: source, cancellation: nil).count
        } == 2)
        #expect(try InspectorSession.open(url: url).document().embeddedItems.count == 1)

        var damaged = valid
        let second = try #require(damaged.range(of: Data(InspectorZip.zipMagic), in: 4..<damaged.count))
        damaged[second.lowerBound] = 0
        try damaged.write(to: url)
        #expect(throws: InspectorError.unsupportedFormat) { try InspectorSession.open(url: url) }
        let embedded = InspectorSource.embedded(name: "document.4wp", data: damaged)
        #expect(throws: InspectorError.unsupportedFormat) {
            try InspectorZip.withArchive(embedded) { archive in
                try InspectorZip.verifiedEntries(in: archive, source: embedded, cancellation: nil)
            }
        }

        // Dateisystem-Öffnungsfehler dürfen nicht als unsupportedFormat maskiert werden.
        let missing = directory.appendingPathComponent("gone.4wp")
        try write([("main.html", archiveXHTML())], to: missing)
        #if os(Windows)
        // Unter Windows lässt sich eine geöffnete Datei nicht löschen; eine zweite
        // geöffnete Archiv-Instanz prüft denselben `cannotOpen`-Pfad gegen die entfernte Datei.
        let openCopy = directory.appendingPathComponent("open.4wp")
        try FileManager.default.copyItem(at: missing, to: openCopy)
        try FileManager.default.removeItem(at: missing)
        try InspectorZip.withArchive(.file(openCopy)) { archive in
            #expect(throws: TagError.cannotOpen(path: missing.path)) {
                try InspectorZip.verifiedEntries(in: archive, source: .file(missing), cancellation: nil)
            }
        }
        #else
        try InspectorZip.withArchive(.file(missing)) { archive in
            try FileManager.default.removeItem(at: missing)
            #expect(throws: TagError.cannotOpen(path: missing.path)) {
                try InspectorZip.verifiedEntries(in: archive, source: .file(missing), cancellation: nil)
            }
        }
        #endif
    }

    private func archiveXHTML(text: String = "probe") -> Data {
        Data(#"<html xmlns="http://www.w3.org/1999/xhtml" xmlns:w="http://www.4D.com"><body>"#.utf8)
            + Data(text.utf8) + Data("</body></html>".utf8)
    }

    private func workspace() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tagx-4wp-\(UUID())")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func write(_ items: [(String, Data)], to url: URL) throws {
        let archive = try Archive(url: url, accessMode: .create)
        for (path, data) in items {
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count),
                                 compressionMethod: .deflate) { position, length in
                data.subdata(in: Int(position)..<(Int(position) + length))
            }
        }
    }
}
