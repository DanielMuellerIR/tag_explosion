import Foundation
import Testing
@testable import TagExplosionCore

@Suite("Inspektor-Sitzung")
struct InspectorSessionTests {
    private enum ClippedPart: CaseIterable {
        case formatName, formatVersion, warning, sectionTitle, fieldLabel, fieldKey, fieldType
        case columns, columnTitle, tableTitle, previewTitle, memberName, memberFormat, memberMimeType
    }

    private struct FixtureProvider: InspectorProvider {
        static let format = DetectedFormat(kind: .inspector, subformat: "fixture",
                                           detectionSource: .contentSniff, hasExtensionMismatch: true)

        var clippedPart: ClippedPart?
        var pagePreview: (@Sendable (ExternalToolRunner.Cancellation?) throws -> InspectorPagePreview?)?
        var previews: [InspectorTextPreview]? = nil

        func supports(_ format: DetectedFormat) -> Bool { format == Self.format }

        func open(_ source: InspectorSource, format: DetectedFormat,
                  cancellation: ExternalToolRunner.Cancellation?) throws -> InspectorContents {
            if let clippedPart {
                let longText = String(repeating: "abc🙂", count: 100)
                var result = InspectorContents(
                    formatDisplayName: clippedPart == .formatName ? longText : "Probe",
                    formatVersion: clippedPart == .formatVersion ? longText : nil)
                switch clippedPart {
                case .formatName, .formatVersion: break
                case .warning: result.warnings = [InspectorWarning("probe", longText)]
                case .sectionTitle, .fieldLabel, .fieldKey, .fieldType:
                    result.sections = [InspectorSection(
                        id: "section", title: clippedPart == .sectionTitle ? longText : "Abschnitt",
                        fields: [InspectorField(clippedPart == .fieldLabel ? longText : "Feld", "Wert",
                                                key: clippedPart == .fieldKey ? longText : nil,
                                                type: clippedPart == .fieldType ? longText : nil)])]
                case .columns, .columnTitle, .tableTitle:
                    let columns = clippedPart == .columns
                        ? (1...13).map { String($0) } : [clippedPart == .columnTitle ? longText : "Spalte"]
                    result.tables = [InspectorTable(id: "rows", title: clippedPart == .tableTitle ? longText : "Tabelle",
                                                    columns: columns, rows: [["Zelle"]])]
                case .previewTitle:
                    result.textPreviews = [InspectorTextPreview(id: "text", title: longText, text: "Text")]
                case .memberName, .memberFormat, .memberMimeType:
                    let item = InspectorEmbeddedItem(
                        memberID: "member", displayName: clippedPart == .memberName ? longText : "Mitglied",
                        formatID: clippedPart == .memberFormat ? longText : nil, byteSize: 1,
                        mimeType: clippedPart == .memberMimeType ? longText : nil)
                    result.members = [InspectorMember(item: item) { _, _ in Data([65]) }]
                }
                return result
            }
            var result = InspectorContents(formatDisplayName: "Synthetisches Dokument")
            let longCell = String(repeating: "\"\\\u{0001}", count: 2_000)
            let rows = (0..<150).map { [$0.isMultiple(of: 2) ? "ABC" : "XY", String($0), longCell] }
            result.tables = [InspectorTable(id: "rows", title: "Zeilen", columns: ["A", "B", "C"], rows: rows)]
            result.textPreviews = previews ?? [InspectorTextPreview(id: "example", title: "Probe", text: "abcdef")]
            let item = InspectorEmbeddedItem(memberID: "sub/../member", displayName: "Mitglied",
                                             formatID: "fixture", byteSize: 1)
            result.members = [InspectorMember(item: item, format: Self.format) { _, allow in
                try allow?.check()
                return Data([65])
            }]
            result.pagePreview = pagePreview
            return result
        }
    }

    @Test("UTF-8-Kürzung hält das Bytebudget und erhält vollständige Skalare",
          arguments: [0, 1, 2, 3, 4, 5, 6, 7])
    func utf8Clipping(_ bytes: Int) {
        let expected = ["", "A", "A", "A", "A", "A🙂", "A🙂B", "A🙂B"]
        let clipped = InspectorLimits.clip("A🙂B", bytes: bytes)
        #expect(clipped == expected[bytes])
        #expect(clipped.utf8.count <= bytes)
    }

    @Test("Jede gekürzte Beschriftung markiert das Dokument", arguments: ClippedPart.allCases)
    private func reportsClippedDocument(_ part: ClippedPart) throws {
        try inspect(provider: FixtureProvider(clippedPart: part)) { _, session in
            let document = try session.document()
            #expect(document.isTruncated)
            #expect(try JSONEncoder().encode(document).count <= InspectorLimits.responseBytes)
            if part == .columns {
                let page = try session.page("rows")
                #expect(page.isTruncated)
                #expect(document.tables[0].columns.count == 12)
            }
        }
    }

    @Test("Seiten filtern vor dem Offset und begrenzen Zeilen sowie JSON")
    func pagesRemainBounded() throws {
        try inspect { _, session in
            let document = try session.document(maxText: 4)
            #expect(document.textPreviews.first?.text == "abcd")
            #expect(document.isTruncated)
            #expect(document.tables[0].firstPage.rows.count == 12)
            let page = try session.page("rows", offset: 4, limit: 1_000, filter: "abc")
            #expect(page.rows.count == 64 && page.totalRows == 75 && page.hasMore)
            #expect(page.rows.first?[1] == "8")
            #expect(page.isTruncated)
            #expect(try JSONEncoder().encode(page).count < 1024 * 1024)
            #expect(throws: InspectorError.invalidPage) {
                try session.page("rows", offset: Int.max)
            }
        }
    }

    @Test("Mitglieds-IDs werden am Elternstand aufgelöst und Tiefengrenzen gelten")
    func validatesRootVersionAndDepth() throws {
        try inspect { url, root in
            let id = "sub/../member"
            let child = try root.child(id).child(id)
            #expect(child.memberPath == [id, id])
            var deepest = child
            for _ in 2..<InspectorLimits.maximumDepth { deepest = try deepest.child(id) }
            #expect(throws: InspectorError.limitExceeded) { try deepest.child(id) }
            #expect(try deepest.document().embeddedItems.first?.canDrillDown == false)
            let cancellation = ExternalToolRunner.Cancellation()
            cancellation.cancel()
            #expect(throws: CancellationError.self) { try root.child(id, cancellation: cancellation) }
            try Data("neuer Stand".utf8).write(to: url, options: .atomic)
            #expect(throws: InspectorError.stale) { try child.page("rows") }
            #expect(throws: InspectorError.stale) { try root.child(id) }
        }
    }

    @Test("Eine lange Synopsis verdrängt spätere Kapiteltexte nicht")
    func sharesTextBudget() throws {
        let long = String(repeating: "S", count: 8_000)
        let chapter = "Inhalt des Kapitels"
        let previews = [InspectorTextPreview(id: "synopsis", title: "Synopsis", text: long),
                        InspectorTextPreview(id: "chapters", title: "Kapitel", text: chapter)]
        try inspect(provider: FixtureProvider(previews: previews)) { _, session in
            let document = try session.document()
            #expect(document.textPreviews.map(\.id) == ["synopsis", "chapters"])
            #expect(document.textPreviews[0].isTruncated)
            #expect(document.textPreviews[1].text == chapter && !document.textPreviews[1].isTruncated)
            #expect(document.textPreviews.map { $0.text.count }.reduce(0, +) == InspectorLimits.defaultTextCharacters)
            #expect(try session.document(maxText: 0).textPreviews.allSatisfy { $0.text.isEmpty && $0.isTruncated })
        }
    }

    @Test("Seitenvorschau wird separat und nur für den aktuellen Dateistand angefordert")
    func lazyPagePreview() throws {
        let provider = FixtureProvider(pagePreview: { _ in throw InspectorError.unsupportedFormat })
        try inspect(provider: provider) { url, session in
            #expect(session.hasPagePreview)
            #expect(try session.document().formatID == "fixture")
            let cancelled = ExternalToolRunner.Cancellation()
            cancelled.cancel()
            #expect(throws: CancellationError.self) { try session.pagePreview(cancellation: cancelled) }
            #expect(throws: InspectorError.unsupportedFormat) { try session.pagePreview() }
            try Data([67, 68]).write(to: url)
            #expect(throws: InspectorError.stale) { try session.pagePreview() }
        }
    }

    @Test("Langer Inhalt wird auf begrenzte Vorschauseiten verteilt")
    func paginatesPaperByEstimatedHeight() throws {
        let provider = FixtureProvider(pagePreview: { _ in
            let blocks = (0..<140).map { InspectorPagePreview.Block("Absatz \($0)") }
            return InspectorPagePreview(pages: [.init(width: 350, height: 300, header: "Titel", blocks: blocks)])
        })
        try inspect(provider: provider) { _, session in
            let preview = try #require(try session.pagePreview())
            #expect(preview.pages.count == InspectorPagePreview.maximumPages)
            #expect(preview.pages.first?.header == "Titel")
            #expect(preview.pages.dropFirst().allSatisfy { $0.header == nil })
            #expect(preview.pages.flatMap(\.blocks).map(\.text).first == "Absatz 0")
            #expect(preview.isTruncated)
            #expect(try JSONEncoder().encode(preview).count < 512 * 1_024)
        }
    }

    private func inspect(provider: FixtureProvider = FixtureProvider(),
                         _ test: (URL, InspectorSession) throws -> Void) throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tagx-inspect-\(UUID())")
        try Data([66]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let session = try InspectorSession.open(url: url, format: FixtureProvider.format,
                                               providers: [provider])
        try test(url, session)
    }
}
