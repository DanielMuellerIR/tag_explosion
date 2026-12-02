import ArgumentParser
import Foundation
import TagExplosionCore

struct Inspect: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Read a file's recognized format, metadata, tables and embedded items.")

    @Argument(help: "Local file to inspect.") var file: String
    @Flag(help: "Output deterministic JSON.") var json = false
    @Option(help: "Return only this section ID.") var section: String?
    @Option(help: "Return a page of this table ID.") var table: String?
    @Option(help: "Skip this many matching rows.") var offset: Int?
    @Option(help: "Maximum rows on the page (up to 64).") var limit: Int?
    @Option(help: "Keep rows containing this text.") var filter: String?
    @Flag(help: "List embedded items without opening them.") var listMembers = false
    @Option(name: .customLong("member"), parsing: .singleValue,
            help: "Open an embedded member ID. Repeat to descend through nested items.")
    var members: [String] = []
    @Option(help: "Maximum characters across text previews (up to 64000).")
    var maxText = InspectorLimits.defaultTextCharacters

    func run() throws {
        guard [section != nil, table != nil, listMembers].filter({ $0 }).count <= 1,
              (offset == nil && limit == nil && filter == nil) || table != nil,
              maxText >= 0 else { throw InspectorError.invalidPage }
        var inspection = try InspectorSession.open(url: resolveFile(file))
        for id in members { inspection = try inspection.child(id) }

        if let table {
            let page = try inspection.page(table, offset: offset ?? 0,
                                           limit: limit ?? InspectorLimits.firstPageSize, filter: filter)
            if json { try printJSON(page) }
            else { printPage(page) }
            return
        }

        let document = try inspection.document(maxText: maxText, includeInitialPages: section == nil && !listMembers)
        if let section {
            guard let selected = document.sections.first(where: { $0.id == section }) else {
                throw InspectorError.unknownSection(section)
            }
            if json { try printJSON(selected) }
            else { printSection(selected) }
        } else if listMembers {
            if json { try printJSON(document.embeddedItems) }
            else { printMembers(document.embeddedItems) }
        } else if json {
            try printJSON(document)
        } else {
            printLine(document.formatDisplayName + (document.formatVersion.map { " \($0)" } ?? ""))
            if let note = document.detectionNote { printLine(note) }
            for warning in document.warnings { printLine("WARNING [\(warning.code)]: \(warning.message)") }
            if document.isTruncated { print("Some values or previews were truncated.") }
            for section in document.sections { printSection(section) }
            for table in document.tables {
                printLine("\n\(table.title) [\(table.id)]")
                printLine(table.columns.joined(separator: "\t"))
                printPage(table.firstPage)
            }
            for preview in document.textPreviews {
                printLine("\n\(preview.title)\n\(preview.text)")
            }
            if !document.embeddedItems.isEmpty {
                print("\nEmbedded items")
                printMembers(document.embeddedItems)
            }
        }
    }

    private func printSection(_ section: InspectorSection) {
        printLine("\n\(section.title) [\(section.id)]")
        for field in section.fields { printLine("\(field.label): \(field.value)") }
    }

    private func printPage(_ page: InspectorTablePage) {
        for row in page.rows { printLine(row.joined(separator: "\t")) }
        if page.isTruncated { print("Some table values were truncated.") }
        if page.hasMore { print("More rows at --offset \(page.offset + page.rows.count).") }
    }

    private func printMembers(_ items: [InspectorEmbeddedItem]) {
        for item in items {
            printLine([item.memberID, item.displayName, item.formatID ?? "", item.byteSize.map(String.init) ?? ""]
                .joined(separator: "\t"))
        }
    }

    private func printLine(_ line: String) {
        let printable = line.unicodeScalars.filter {
            $0 == "\n" || $0 == "\t" || ($0.value >= 32 && !(127...159).contains($0.value))
        }
        print(String(String.UnicodeScalarView(printable)))
    }
}
