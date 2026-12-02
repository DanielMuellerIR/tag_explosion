import Foundation

enum BamPagePreview {
    static func read(_ source: InspectorSource, cancellation: ExternalToolRunner.Cancellation?) throws
        -> InspectorPagePreview? {
        let data = try source.bytes(upTo: BamJSON.maximumBytes, cancellation: cancellation)
        let parsed = try BamJSON.scan(data, cancellation: cancellation)
        guard let document = parsed.root["document"]?.object else { return nil }
        var reader = Reader(data: data, document: document, cancellation: cancellation)
        return try reader.preview()
    }

    private typealias Value = BamJSON.Value
    private typealias Object = [String: Value]
    private typealias Page = InspectorPagePreview.Page
    private typealias Block = InspectorPagePreview.Block
    private typealias Margins = InspectorPagePreview.Margins

    private struct Reader {
        let data: Data
        let document: Object
        let cancellation: ExternalToolRunner.Cancellation?
        private let maximumRuns = 8_192
        private var remainingText = InspectorPagePreview.maximumTextBytes
        private var remainingBlocks = InspectorPagePreview.maximumBlocks
        private var remainingCells = InspectorPagePreview.maximumCells
        private var truncated = false
        private var pages: [Page] = []
        private var blocks: [Block] = []
        private var paragraph = ""
        private var section: Object?
        private var sectionOnNextPage: Object?
        private var firstInSection = true
        private var seenTables = Set<Int>()

        init(data: Data, document: Object, cancellation: ExternalToolRunner.Cancellation?) {
            self.data = data
            self.document = document
            self.cancellation = cancellation
        }

        private var reachedLimit: Bool {
            pages.count >= InspectorPagePreview.maximumPages || remainingBlocks == 0 || remainingText == 0
        }

        mutating func preview() throws -> InspectorPagePreview? {
            let runs = document["runs"]?.array ?? []
            let tables = document["tables"]?.array ?? []
            let sections = document["followingSections"]?.array ?? []
            let tableIndexes = indexes(tables)
            let sectionIndexes = indexes(sections)
            truncated = runs.count > maximumRuns || tables.count > InspectorPagePreview.maximumBlocks
                || sections.count > InspectorPagePreview.maximumBlocks
            runLoop: for run in runs.prefix(maximumRuns) {
                try check()
                guard !reachedLimit else { truncated = true; break }
                let sectionID = identifier(run["sectionStartID"])
                let nextSection = sectionIndexes[sectionID].flatMap { sections[$0].object }
                let tableID = identifier(run["tableAnchorID"])
                if let index = tableIndexes[tableID] {
                    flushParagraph()
                    if seenTables.insert(index).inserted {
                        try appendTable(tables[index])
                    }
                }
                let content = try readText(run["text"], limit: remainingText)
                for scalar in content.unicodeScalars {
                    let bytes = scalar.utf8.count
                    guard bytes <= remainingText else { truncated = true; break runLoop }
                    remainingText -= bytes
                    switch scalar.value {
                    case 10:
                        flushParagraph()
                    case 12:
                        flushParagraph()
                        try finishPage(explicitBreak: true)
                        if let transition = sectionID.isEmpty ? sectionOnNextPage : (nextSection ?? [:]) {
                            section = transition
                            firstInSection = true
                        }
                        sectionOnNextPage = nil
                    case 0x2060 where !sectionID.isEmpty:
                        sectionOnNextPage = nextSection ?? [:]
                    case 0xFFFC:
                        break
                    default:
                        if paragraph.utf8.count + bytes > InspectorPagePreview.maximumBlockBytes {
                            flushParagraph()
                        }
                        paragraph.unicodeScalars.append(scalar)
                    }
                    if pages.count >= InspectorPagePreview.maximumPages || remainingBlocks == 0 {
                        truncated = true
                        break
                    }
                }
            }
            flushParagraph()
            for (index, table) in tables.prefix(InspectorPagePreview.maximumBlocks).enumerated()
                where !seenTables.contains(index) {
                guard !reachedLimit else { truncated = true; break }
                try appendTable(table)
            }
            try finishPage(includeBandsOnly: pages.isEmpty)
            return pages.isEmpty ? nil : InspectorPagePreview(pages: pages, isTruncated: truncated)
        }

        private func check() throws {
            try Task.checkCancellation()
            try cancellation?.check()
        }

        private func identifier(_ value: Value?) -> String {
            guard let token = value?.string else { return "" }
            return (try? BamJSON.text(token, in: data, upTo: 256)) ?? ""
        }

        private func indexes(_ items: [Value]) -> [String: Int] {
            var result: [String: Int] = [:]
            for (index, item) in items.prefix(InspectorPagePreview.maximumBlocks).enumerated() {
                let id = identifier(item["id"])
                if !id.isEmpty, result[id] == nil { result[id] = index }
            }
            return result
        }

        private mutating func readText(_ value: Value?, limit: Int) throws -> String {
            guard let token = value?.string, token.decodedUTF8Bytes > 0 else { return "" }
            let budget = min(limit, remainingText)
            if token.decodedUTF8Bytes <= budget {
                return try BamJSON.text(token, in: data, upTo: budget)
            }
            truncated = true
            return BamJSON.textPrefix(token, in: data, upTo: budget)
        }

        private mutating func takeText(_ value: Value?, limit: Int) throws -> String {
            let text = try readText(value, limit: limit)
            remainingText -= text.utf8.count
            return text
        }

        private mutating func joinedRuns(_ value: Value?, limit: Int) throws -> String {
            let runs = value?.array ?? []
            if runs.count > 256 { truncated = true }
            var result = ""
            for run in runs.prefix(256) {
                try check()
                result += try takeText(run["text"], limit: limit - result.utf8.count)
            }
            return result.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        private mutating func flushParagraph() {
            if !paragraph.isEmpty { append(Block(paragraph)) }
            paragraph.removeAll(keepingCapacity: true)
        }

        private mutating func append(_ block: Block) {
            guard pages.count < InspectorPagePreview.maximumPages, remainingBlocks > 0 else {
                truncated = true
                return
            }
            blocks.append(block)
            remainingBlocks -= 1
        }

        private mutating func appendTable(_ table: Value) throws {
            let sourceRows = table["rows"]?.array ?? []
            if sourceRows.count > InspectorPagePreview.maximumRows { truncated = true }
            var rows: [[String]] = []
            for sourceRow in sourceRows.prefix(InspectorPagePreview.maximumRows) {
                try check()
                let cells = sourceRow["cells"]?.array ?? []
                let limit = min(remainingCells, InspectorPagePreview.maximumColumns)
                if cells.count > limit { truncated = true }
                guard limit > 0 else { break }
                var row: [String] = []
                for cell in cells.prefix(limit) {
                    let runs = cell["runs"] ?? cell["computedRuns"]
                    row.append(cell["isCovered"]?.boolValue == true ? "" : try joinedRuns(runs, limit: 768))
                }
                remainingCells -= row.count
                if !row.isEmpty { rows.append(row) }
            }
            if !rows.isEmpty { append(Block(rows: rows)) }
        }

        private mutating func finishPage(includeBandsOnly: Bool = false, explicitBreak: Bool = false) throws {
            guard !blocks.isEmpty || includeBandsOnly || explicitBreak else { return }
            guard pages.count < InspectorPagePreview.maximumPages else { truncated = true; return }
            let layout = section ?? document
            let settings = (section == nil ? document["firstSectionSettings"] : layout["settings"])?.object
            let bands = layout["pageBands"]?.array ?? []
            let right = pages.count.isMultiple(of: 2) == (document["firstPageIsRight"]?.boolValue ?? true)
            let firstVariant = firstInSection && settings?["firstPageDifferent"]?.boolValue != false
            let sidedVariant = settings?["leftRightDifferent"]?.boolValue != false
            let prefix = right ? "right" : "left"
            let normalMargins = layout["margins"] ?? document["margins"]
            let margins = (firstVariant ? layout["firstPageMargins"] : nil)
                ?? (sidedVariant ? settings?[prefix + "PageMargins"] : nil)
                ?? normalMargins
            let header = try bandText(bands, type: "Header", first: firstVariant, side: sidedVariant ? prefix : nil)
            let footer = try bandText(bands, type: "Footer", first: firstVariant, side: sidedVariant ? prefix : nil)
            guard !blocks.isEmpty || header != nil || footer != nil || explicitBreak else { return }
            let followingHeader = try bandText(bands, type: "Header", first: false, side: nil)
            let followingFooter = try bandText(bands, type: "Footer", first: false, side: nil)
            let pdf = document["expectedPDF"]
            var width = pdf?["width"]?.doubleValue ?? 595
            var height = pdf?["height"]?.doubleValue ?? 842
            switch identifier(layout["orientation"]) {
            case "landscape" where width < height, "portrait" where width > height:
                swap(&width, &height)
            default:
                break
            }
            pages.append(Page(width: width, height: height,
                              margins: Self.margins(margins), header: header, footer: footer, blocks: blocks,
                              following: .init(margins: Self.margins(normalMargins),
                                               header: followingHeader, footer: followingFooter)))
            blocks.removeAll(keepingCapacity: true)
            firstInSection = false
        }

        private static func margins(_ value: Value?) -> Margins {
            Margins(top: value?["top"]?.doubleValue, right: value?["right"]?.doubleValue,
                    bottom: value?["bottom"]?.doubleValue, left: value?["left"]?.doubleValue)
        }

        private mutating func bandText(_ bands: [Value], type: String, first: Bool, side: String?) throws -> String? {
            if bands.count > 24 { truncated = true }
            let candidates = [first ? "first" + type : nil, side.map { $0 + type }, type.lowercased()]
            for kind in candidates.compactMap({ $0 }) {
                if let band = bands.prefix(24).first(where: { identifier($0["kind"]) == kind }) {
                    let text = try joinedRuns(band["runs"], limit: InspectorPagePreview.maximumBlockBytes)
                    return text.isEmpty ? nil : text
                }
            }
            return nil
        }
    }
}

private extension BamJSON.Value {
    var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    var doubleValue: Double? {
        if case .number(let value) = self { return Double(value) }
        return nil
    }
}
