import Foundation

/// Enthält ausschließlich Darstellungstext und begrenzte numerische Layoutwerte.
public struct InspectorPagePreview: Encodable, Sendable {
    public struct Margins: Encodable, Sendable {
        public let top: Double
        public let right: Double
        public let bottom: Double
        public let left: Double

        init(top: Double? = nil, right: Double? = nil, bottom: Double? = nil, left: Double? = nil) {
            self.top = Self.clamp(top)
            self.right = Self.clamp(right)
            self.bottom = Self.clamp(bottom)
            self.left = Self.clamp(left)
        }

        private static func clamp(_ value: Double?) -> Double {
            guard let value, value.isFinite else { return 48 }
            return min(max(value, 12), 144)
        }
    }

    public struct Block: Encodable, Sendable {
        public enum Kind: String, Encodable, Sendable {
            case paragraph, heading, table
        }

        public let kind: Kind
        public let text: String?
        public let rows: [[String]]?

        init(_ text: String, heading: Bool = false) {
            kind = heading ? .heading : .paragraph
            self.text = text
            rows = nil
        }

        init(rows: [[String]]) {
            kind = .table
            text = nil
            self.rows = rows
        }
    }

    public struct Page: Encodable, Sendable {
        public let width: Double
        public let height: Double
        public let margins: Margins
        public let header: String?
        public let footer: String?
        public let blocks: [Block]
        private let following: Following?

        struct Following: Sendable {
            let margins: Margins
            let header: String?
            let footer: String?
        }

        private enum CodingKeys: String, CodingKey {
            case width, height, margins, header, footer, blocks
        }

        init(width: Double? = nil, height: Double? = nil, margins: Margins = Margins(),
             header: String? = nil, footer: String? = nil, blocks: [Block], following: Following? = nil) {
            self.width = Self.dimension(width, fallback: 595)
            self.height = Self.dimension(height, fallback: 842)
            self.margins = margins
            self.header = header
            self.footer = footer
            self.blocks = blocks
            self.following = following
        }

        private static func dimension(_ value: Double?, fallback: Double) -> Double {
            guard let value, value.isFinite, (216...1728).contains(value) else { return fallback }
            return value
        }

        func sheets(limit: Int, remainingText: inout Int) -> (pages: [Page], isTruncated: Bool) {
            var pages: [Page] = []
            var current: [Block] = []
            var used: Double = 0
            var sheetMargins = margins
            var sheetHeader = header
            var sheetFooter = footer
            var clipping = InspectorTruncation()
            var usableWidth: Double { max(100, width - sheetMargins.left - sheetMargins.right) }
            var capacity: Double {
                let bandHeight = (sheetHeader == nil ? 0.0 : 25.0) + (sheetFooter == nil ? 0.0 : 25.0)
                return max(120, height - sheetMargins.top - sheetMargins.bottom - bandHeight)
            }

            func sheet() -> Page {
                Page(width: width, height: height, margins: sheetMargins,
                     header: sheetHeader, footer: sheetFooter,
                     blocks: current)
            }

            func band(_ text: String?) -> String? {
                guard let text else { return nil }
                let value = clipping.clip(text, bytes: min(remainingText, InspectorPagePreview.maximumBlockBytes))
                remainingText -= value.utf8.count
                return value.isEmpty ? nil : value
            }

            func advance() -> Bool {
                pages.append(sheet())
                guard pages.count < limit else { return false }
                current.removeAll(keepingCapacity: true)
                used = 0
                sheetMargins = following?.margins ?? margins
                sheetHeader = band(following?.header)
                sheetFooter = band(following?.footer)
                return true
            }

            // Textmenge und Maße dienen als Schätzung, unabhängig von Schrift und Betriebssystem.
            for block in blocks {
                if let rows = block.rows {
                    var chunk: [[String]] = []
                    for row in rows {
                        let needed = Block.estimatedHeight(of: row, in: usableWidth)
                        if used + needed > capacity, !current.isEmpty || !chunk.isEmpty {
                            if !chunk.isEmpty { current.append(Block(rows: chunk)) }
                            guard advance() else { return (pages, true) }
                            chunk.removeAll(keepingCapacity: true)
                        }
                        used += Block.estimatedHeight(of: row, in: usableWidth)
                        chunk.append(row)
                    }
                    if !chunk.isEmpty { current.append(Block(rows: chunk)) }
                } else {
                    if !current.isEmpty, used + block.estimatedHeight(in: usableWidth) > capacity {
                        guard advance() else { return (pages, true) }
                    }
                    current.append(block)
                    used += block.estimatedHeight(in: usableWidth)
                }
            }
            pages.append(sheet())
            return (pages, clipping.isTruncated)
        }

        func replacing(blocks: [Block], header: String?, footer: String?) -> Page {
            Page(width: width, height: height, margins: margins, header: header, footer: footer,
                 blocks: blocks, following: following)
        }
    }

    public let pages: [Page]
    public let isTruncated: Bool

    static let maximumPages = 12
    static let maximumBlocks = 160
    static let maximumTextBytes = 48 * 1024
    static let maximumBlockBytes = 4 * 1024
    static let maximumRows = 32
    static let maximumColumns = 12
    static let maximumCells = 2_048

    init(pages: [Page], isTruncated: Bool = false) {
        self.pages = pages
        self.isTruncated = isTruncated
    }

    func bounded() -> Self {
        var clipping = InspectorTruncation()
        clipping.record(isTruncated)
        var remainingText = Self.maximumTextBytes
        var remainingBlocks = Self.maximumBlocks
        var remainingCells = Self.maximumCells

        func clipText(_ text: String, limit: Int = Self.maximumBlockBytes) -> String {
            let result = clipping.clip(text, bytes: min(remainingText, limit))
            remainingText -= result.utf8.count
            return result
        }

        let visible = clipping.prefix(pages, limit: Self.maximumPages).map { page in
            let header = page.header.map { clipText($0) }
            let blocks = clipping.prefix(page.blocks, limit: remainingBlocks).map { block in
                remainingBlocks -= 1
                switch block.kind {
                case .paragraph, .heading:
                    return Block(clipText(block.text ?? ""), heading: block.kind == .heading)
                case .table:
                    var rows: [[String]] = []
                    for row in clipping.prefix(block.rows ?? [], limit: Self.maximumRows) {
                        guard remainingCells > 0 else {
                            clipping.record(true)
                            break
                        }
                        let cells = clipping.prefix(row, limit: min(Self.maximumColumns, remainingCells))
                            .map { clipText($0, limit: 768) }
                        remainingCells -= cells.count
                        rows.append(cells)
                    }
                    return Block(rows: rows)
                }
            }
            let footer = page.footer.map { clipText($0) }
            return page.replacing(blocks: blocks, header: header, footer: footer)
        }
        var sheets: [Page] = []
        for page in visible {
            let remaining = Self.maximumPages - sheets.count
            guard remaining > 0 else {
                clipping.record(true)
                break
            }
            let estimate = page.sheets(limit: remaining, remainingText: &remainingText)
            sheets.append(contentsOf: estimate.pages)
            clipping.record(estimate.isTruncated)
        }
        remainingBlocks = Self.maximumBlocks
        let boundedSheets = sheets.map { page in
            let blocks = Array(clipping.prefix(page.blocks, limit: remainingBlocks))
            remainingBlocks -= blocks.count
            return page.replacing(blocks: blocks, header: page.header, footer: page.footer)
        }
        return Self(pages: boundedSheets, isTruncated: clipping.isTruncated)
    }
}

private extension InspectorPagePreview.Block {
    func estimatedHeight(in width: Double) -> Double {
        switch kind {
        case .paragraph:
            9 + 17 * Self.estimatedLines(text ?? "", in: width, characterWidth: 7)
        case .heading:
            10 + 22 * Self.estimatedLines(text ?? "", in: width, characterWidth: 10)
        case .table: 0
        }
    }

    static func estimatedHeight(of row: [String], in width: Double) -> Double {
        let cellWidth = width / Double(max(1, row.count)) - 8
        let lines = row.map { estimatedLines($0, in: cellWidth, characterWidth: 6) }.max() ?? 1
        return 9 + 14 * lines
    }

    private static func estimatedLines(_ text: String, in width: Double, characterWidth: Double) -> Double {
        let characters = max(4, Int(width / characterWidth))
        return text.split(separator: "\n", omittingEmptySubsequences: false).reduce(0.0) {
            $0 + max(1, ceil(Double($1.count) / Double(characters)))
        }
    }
}
