import Foundation

public struct InspectorDocument: Codable, Equatable, Sendable {
    public let formatID: String
    public let formatDisplayName: String
    public let formatVersion: String?
    public let detectionNote: String?
    public let isTruncated: Bool
    public let warnings: [InspectorWarning]
    public let sections: [InspectorSection]
    public let tables: [InspectorTableSummary]
    public let textPreviews: [InspectorTextPreview]
    public let embeddedItems: [InspectorEmbeddedItem]
}

public struct InspectorWarning: Codable, Equatable, Sendable {
    public let code: String
    public let message: String

    public init(_ code: String, _ message: String) {
        self.code = code
        self.message = message
    }
}

public struct InspectorField: Codable, Equatable, Sendable {
    public let label: String
    public let value: String
    public let key: String?
    public let type: String?

    public init(_ label: String, _ value: String, key: String? = nil, type: String? = nil) {
        self.label = label
        self.value = value
        self.key = key
        self.type = type
    }
}

public struct InspectorSection: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let fields: [InspectorField]
    public let isCollapsible: Bool

    public init(id: String, title: String, fields: [InspectorField], isCollapsible: Bool = false) {
        self.id = id
        self.title = title
        self.fields = fields
        self.isCollapsible = isCollapsible
    }
}

public struct InspectorTableSummary: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let columns: [String]
    public let firstPage: InspectorTablePage
}

public struct InspectorTablePage: Codable, Equatable, Sendable {
    public let tableID: String
    public let offset: Int
    public let limit: Int
    public let totalRows: Int?
    public let hasMore: Bool
    public let rows: [[String]]
    public let isTruncated: Bool

    public init(tableID: String, offset: Int, limit: Int, totalRows: Int?, hasMore: Bool,
                rows: [[String]], isTruncated: Bool = false) {
        self.tableID = tableID
        self.offset = offset
        self.limit = limit
        self.totalRows = totalRows
        self.hasMore = hasMore
        self.rows = rows
        self.isTruncated = isTruncated
    }
}

public struct InspectorTextPreview: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let text: String
    public let totalCharacters: Int
    public let isTruncated: Bool
    public let isCollapsible: Bool

    public init(id: String, title: String, text: String, totalCharacters: Int? = nil,
                isTruncated: Bool = false, isCollapsible: Bool = false) {
        self.id = id
        self.title = title
        self.text = text
        self.totalCharacters = totalCharacters ?? text.count
        self.isTruncated = isTruncated
        self.isCollapsible = isCollapsible
    }
}

public struct InspectorEmbeddedItem: Codable, Equatable, Identifiable, Sendable {
    public var id: String { memberID }
    public let memberID: String
    public let displayName: String
    public let formatID: String?
    public let byteSize: Int?
    public let mimeType: String?
    public let canDrillDown: Bool

    public init(memberID: String, displayName: String, formatID: String?, byteSize: Int?,
                mimeType: String? = nil, canDrillDown: Bool = true) {
        self.memberID = memberID
        self.displayName = displayName
        self.formatID = formatID
        self.byteSize = byteSize
        self.mimeType = mimeType
        self.canDrillDown = canDrillDown
    }
}

public enum InspectorLimits {
    public static let responseBytes = 8 * 1024 * 1024
    public static let memberBytes = 32 * 1024 * 1024
    public static let totalMemberBytes = 64 * 1024 * 1024
    public static let maximumMembers = 512
    public static let maximumDepth = 4
    public static let pageSize = 64
    public static let firstPageSize = 12
    public static let defaultTextCharacters = 4_000
    public static let maximumTextCharacters = 64_000

    static func clip(_ value: String, bytes: Int) -> String {
        guard bytes > 0 else { return "" }
        let utf8 = value.utf8
        guard let boundary = utf8.index(utf8.startIndex, offsetBy: bytes, limitedBy: utf8.endIndex),
              boundary != utf8.endIndex else { return value }
        var end = boundary
        while utf8[end] & 0xC0 == 0x80 {
            utf8.formIndex(before: &end)
        }
        return String(decoding: utf8[..<end], as: UTF8.self)
    }
}

struct InspectorTruncation {
    private(set) var isTruncated = false

    mutating func record(_ truncated: Bool) {
        isTruncated = isTruncated || truncated
    }

    mutating func prefix<Element>(_ values: [Element], limit: Int) -> ArraySlice<Element> {
        record(values.count > limit)
        return values.prefix(limit)
    }

    mutating func clip(_ value: String, bytes: Int) -> String {
        let clipped = InspectorLimits.clip(value, bytes: bytes)
        record(clipped.utf8.count < value.utf8.count)
        return clipped
    }

    mutating func clip(_ value: String?, bytes: Int) -> String? {
        value.map { clip($0, bytes: bytes) }
    }
}
