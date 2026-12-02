import Foundation

public enum InspectorError: Error, LocalizedError, Sendable, Equatable {
    case unsupportedFormat
    case stale
    case limitExceeded
    case invalidPage
    case unknownSection(String)
    case unknownTable(String)
    case unknownMember(String)
    case unavailableMember(String)
    case unsafeArchiveMember

    public var errorDescription: String? {
        switch self {
        case .unsupportedFormat: "Unrecognized inspection format"
        case .stale: "The original file has changed since inspection started"
        case .limitExceeded: "Inspection size or nesting limit exceeded"
        case .invalidPage: "Invalid table offset, page size or filter"
        case .unknownSection(let id): "Unknown section: \(id)"
        case .unknownTable(let id): "Unknown table: \(id)"
        case .unknownMember(let id): "Unknown embedded member: \(id)"
        case .unavailableMember(let id): "Embedded member cannot be inspected: \(id)"
        case .unsafeArchiveMember: "Archive contains unsupported or ambiguous member paths"
        }
    }
}

public enum InspectorSource: Sendable {
    case file(URL)
    case embedded(name: String, data: Data)

    public var displayName: String {
        switch self {
        case .file(let url): url.lastPathComponent
        case .embedded(let name, _): name
        }
    }

    public func bytes(upTo limit: Int, cancellation: ExternalToolRunner.Cancellation? = nil) throws -> Data {
        guard limit >= 0, limit < Int.max else { throw InspectorError.limitExceeded }
        try Task.checkCancellation()
        try cancellation?.check()
        switch self {
        case .file(let url):
            guard let stamp = FileStamp.current(of: url), stamp.size <= limit else {
                throw InspectorError.limitExceeded
            }
            let data = try LocalFile.withReadableHandle(at: url) { handle in
                let maximum = limit + 1
                var bytes = Data()
                bytes.reserveCapacity(Int(stamp.size))
                while bytes.count < maximum {
                    try Task.checkCancellation()
                    try cancellation?.check()
                    let size = min(256 * 1024, maximum - bytes.count)
                    guard let chunk = try handle.read(upToCount: size), !chunk.isEmpty else { break }
                    bytes.append(chunk)
                }
                return bytes
            }
            guard data.count <= limit else { throw InspectorError.limitExceeded }
            return data
        case .embedded(_, let data):
            guard data.count <= limit else { throw InspectorError.limitExceeded }
            return data
        }
    }
}

public struct InspectorTable: Sendable {
    public let id: String
    public let title: String
    public let columns: [String]
    private let read: @Sendable (Int, Int, String?, ExternalToolRunner.Cancellation?) throws -> InspectorTablePage

    public init(id: String, title: String, columns: [String],
                read: @escaping @Sendable (Int, Int, String?, ExternalToolRunner.Cancellation?) throws -> InspectorTablePage) {
        self.id = id
        self.title = title
        self.columns = columns
        self.read = read
    }

    public init(id: String, title: String, columns: [String], rows: [[String]]) {
        self.init(id: id, title: title, columns: columns) { offset, limit, filter, cancellation in
            var count = 0
            var page: [[String]] = []
            for row in rows {
                try cancellation?.check()
                if let filter, !row.contains(where: { $0.localizedCaseInsensitiveContains(filter) }) { continue }
                if count >= offset, page.count < limit { page.append(row) }
                count += 1
            }
            return InspectorTablePage(tableID: id, offset: offset, limit: limit, totalRows: count,
                                      hasMore: count > offset + page.count, rows: page)
        }
    }

    func page(offset: Int, limit: Int, filter: String?, cancellation: ExternalToolRunner.Cancellation?)
        throws -> InspectorTablePage {
        guard offset >= 0, offset <= Int.max - InspectorLimits.pageSize, limit > 0,
              filter.map({ $0.utf8.count <= 256 }) ?? true else {
            throw InspectorError.invalidPage
        }
        let limit = min(limit, InspectorLimits.pageSize)
        let result = try read(offset, limit, filter?.isEmpty == true ? nil : filter, cancellation)
        var clipping = InspectorTruncation()
        clipping.record(result.isTruncated)
        let visibleRows = clipping.prefix(result.rows, limit: limit)
        let visibleColumns = clipping.prefix(columns, limit: 12).count
        let rows = visibleRows.map { row in
            clipping.prefix(row, limit: visibleColumns).map { clipping.clip($0, bytes: 640) }
        }
        return InspectorTablePage(tableID: id, offset: offset, limit: limit, totalRows: result.totalRows,
                                  hasMore: result.hasMore, rows: rows, isTruncated: clipping.isTruncated)
    }
}

public struct InspectorMember: Sendable {
    public let item: InspectorEmbeddedItem
    let format: DetectedFormat?
    let read: @Sendable (Int, ExternalToolRunner.Cancellation?) throws -> Data

    public init(item: InspectorEmbeddedItem, format: DetectedFormat? = nil,
                read: @escaping @Sendable (Int, ExternalToolRunner.Cancellation?) throws -> Data) {
        self.item = item
        self.format = format
        self.read = read
    }
}

public struct InspectorContents: Sendable {
    public var formatDisplayName: String
    public var formatVersion: String?
    public var isTruncated = false
    public var warnings: [InspectorWarning] = []
    public var sections: [InspectorSection] = []
    public var tables: [InspectorTable] = []
    public var textPreviews: [InspectorTextPreview] = []
    public var members: [InspectorMember] = []
    public var image: (@Sendable () throws -> Artwork?)?
    var pagePreview: (@Sendable (ExternalToolRunner.Cancellation?) throws -> InspectorPagePreview?)?
    var pagePreviewFallbackMember: String?

    public init(formatDisplayName: String, formatVersion: String? = nil) {
        self.formatDisplayName = formatDisplayName
        self.formatVersion = formatVersion
    }
}

public protocol InspectorProvider: Sendable {
    func supports(_ format: DetectedFormat) -> Bool
    func open(_ source: InspectorSource, format: DetectedFormat,
              cancellation: ExternalToolRunner.Cancellation?) throws -> InspectorContents
}

/// Ein Wert bezeichnet genau eine Ebene innerhalb derselben Fassung der
/// Stammdaten. Eingebettete IDs werden ausschließlich beim Provider aufgelöst.
public struct InspectorSession: Sendable {
    public let displayName: String
    public let format: DetectedFormat
    public let memberPath: [String]
    public var formatDisplayName: String { contents.formatDisplayName }
    public var hasPreview: Bool { contents.image != nil }
    public var hasPagePreview: Bool { contents.pagePreview != nil || contents.pagePreviewFallbackMember != nil }
    private let root: URL
    private let stamp: FileStamp
    private let totalMemberBytes: Int
    private let contents: InspectorContents
    private let providers: [any InspectorProvider]

    public static func open(url: URL, format: DetectedFormat? = nil, expecting expected: FileStamp? = nil,
                            providers: [any InspectorProvider]? = nil,
                            cancellation: ExternalToolRunner.Cancellation? = nil) throws -> Self {
        try LocalFile.requireReadable(url)
        let providers = providers ?? defaultProviders
        let snapshot: FileSnapshot<(DetectedFormat, InspectorContents)>
        do {
            snapshot = try FileSnapshot.capture(at: url, expecting: expected) {
                try check(cancellation)
                guard let actual = try format ?? MediaFormats.detect(url) else {
                    throw InspectorError.unsupportedFormat
                }
                return (actual, try load(.file(url), format: actual, providers: providers, cancellation: cancellation))
            }
        } catch TagError.fileChangedOnDisk {
            throw InspectorError.stale
        }
        return Self(displayName: url.lastPathComponent, format: snapshot.value.0, memberPath: [],
                    root: url, stamp: snapshot.stamp, totalMemberBytes: 0,
                    contents: snapshot.value.1, providers: providers)
    }

    public func requireCurrent() throws {
        guard FileStamp.current(of: root) == stamp else { throw InspectorError.stale }
        try LocalFile.requireReadable(root)
    }

    public func child(_ id: String, cancellation: ExternalToolRunner.Cancellation? = nil) throws -> Self {
        try requireCurrent()
        try Self.check(cancellation)
        guard id.utf8.count <= 1024, memberPath.count < InspectorLimits.maximumDepth else {
            throw InspectorError.limitExceeded
        }
        guard let member = contents.members.prefix(InspectorLimits.maximumMembers).first(where: { $0.item.memberID == id })
        else { throw InspectorError.unknownMember(id) }
        guard let format = member.format, member.item.canDrillDown else {
            throw InspectorError.unavailableMember(id)
        }
        let limit = min(InspectorLimits.memberBytes, InspectorLimits.totalMemberBytes - totalMemberBytes)
        guard member.item.byteSize.map({ (0...limit).contains($0) }) ?? true else {
            throw InspectorError.limitExceeded
        }
        let data = try member.read(limit, cancellation)
        guard data.count <= limit else { throw InspectorError.limitExceeded }
        try Self.check(cancellation)
        let name = member.item.displayName
        let contents = try Self.load(.embedded(name: name, data: data), format: format,
                                     providers: providers, cancellation: cancellation)
        try requireCurrent()
        return Self(displayName: InspectorLimits.clip(name, bytes: 512), format: format, memberPath: memberPath + [id],
                    root: root, stamp: stamp, totalMemberBytes: totalMemberBytes + data.count,
                    contents: contents, providers: providers)
    }

    public func document(maxText: Int = InspectorLimits.defaultTextCharacters, includeInitialPages: Bool = true,
                         cancellation: ExternalToolRunner.Cancellation? = nil) throws -> InspectorDocument {
        try requireCurrent()
        try Self.check(cancellation)
        var clipping = InspectorTruncation()
        clipping.record(contents.isTruncated)
        let sections = clipping.prefix(contents.sections, limit: 16).map { section in
            let fields = clipping.prefix(section.fields, limit: 24).map { field in
                InspectorField(clipping.clip(field.label, bytes: 256), clipping.clip(field.value, bytes: 768),
                               key: clipping.clip(field.key, bytes: 128), type: clipping.clip(field.type, bytes: 64))
            }
            return InspectorSection(id: section.id, title: clipping.clip(section.title, bytes: 256),
                                    fields: fields, isCollapsible: section.isCollapsible)
        }
        let tables = try clipping.prefix(contents.tables, limit: 12).map { table in
            let columns = clipping.prefix(table.columns, limit: 12).map { clipping.clip($0, bytes: 128) }
            let page = includeInitialPages
                ? try table.page(offset: 0, limit: InspectorLimits.firstPageSize,
                                 filter: nil, cancellation: cancellation)
                : InspectorTablePage(tableID: table.id, offset: 0, limit: 0,
                                     totalRows: nil, hasMore: false, rows: [])
            clipping.record(page.isTruncated)
            return InspectorTableSummary(id: table.id, title: clipping.clip(table.title, bytes: 256),
                                         columns: columns, firstPage: page)
        }
        var remainingText = min(max(0, maxText), InspectorLimits.maximumTextCharacters)
        let previews = Array(clipping.prefix(contents.textPreviews, limit: 8))
        var budgets = Array(repeating: 0, count: previews.count)
        let shortestFirst = previews.indices.sorted { previews[$0].text.count < previews[$1].text.count }
        for (position, index) in shortestFirst.enumerated() {
            let parts = previews.count - position
            let share = (remainingText + parts - 1) / parts
            budgets[index] = min(share, previews[index].text.count)
            remainingText -= budgets[index]
        }
        let text = previews.enumerated().map { index, preview in
            let budget = budgets[index]
            let text = String(InspectorLimits.clip(preview.text, bytes: budget * 4).prefix(budget))
            let truncated = preview.isTruncated || text.count < preview.totalCharacters
                         || text.utf8.count < preview.text.utf8.count
            clipping.record(truncated)
            return InspectorTextPreview(id: preview.id, title: clipping.clip(preview.title, bytes: 256),
                                        text: text, totalCharacters: preview.totalCharacters, isTruncated: truncated,
                                        isCollapsible: preview.isCollapsible)
        }
        let members = clipping.prefix(contents.members, limit: InspectorLimits.maximumMembers).compactMap { member
            -> InspectorEmbeddedItem? in
            let item = member.item
            let oversizedID = item.memberID.utf8.count > 1024
            clipping.record(oversizedID)
            guard !oversizedID else { return nil }
            return InspectorEmbeddedItem(memberID: item.memberID,
                                         displayName: clipping.clip(item.displayName, bytes: 512),
                                         formatID: clipping.clip(item.formatID, bytes: 128),
                                         byteSize: item.byteSize, mimeType: clipping.clip(item.mimeType, bytes: 128),
                                         canDrillDown: item.canDrillDown && member.format != nil
                                             && memberPath.count < InspectorLimits.maximumDepth
                                             && (item.byteSize.map {
                                                 (0...min(InspectorLimits.memberBytes, InspectorLimits.totalMemberBytes - totalMemberBytes)).contains($0)
                                             } ?? true))
        }
        let warnings = clipping.prefix(contents.warnings, limit: 30).map {
            InspectorWarning(clipping.clip($0.code, bytes: 128), clipping.clip($0.message, bytes: 512))
        }
        let document = InspectorDocument(
            formatID: clipping.clip(format.subformat, bytes: 128),
            formatDisplayName: clipping.clip(contents.formatDisplayName, bytes: 256),
            formatVersion: clipping.clip(contents.formatVersion, bytes: 128),
            detectionNote: format.hasExtensionMismatch ? "Schreibgeschützt: Die Dateiendung fehlt oder passt nicht zum Inhalt." : nil,
            isTruncated: clipping.isTruncated, warnings: warnings, sections: sections, tables: tables,
            textPreviews: text, embeddedItems: members)
        try Self.requireResponseBudget(document)
        try requireCurrent()
        return document
    }

    public func page(_ tableID: String, offset: Int = 0, limit: Int = InspectorLimits.firstPageSize,
                     filter: String? = nil, cancellation: ExternalToolRunner.Cancellation? = nil)
        throws -> InspectorTablePage {
        try requireCurrent()
        try Self.check(cancellation)
        guard let table = contents.tables.first(where: { $0.id == tableID }) else {
            throw InspectorError.unknownTable(tableID)
        }
        let page = try table.page(offset: offset, limit: limit, filter: filter, cancellation: cancellation)
        try Self.requireResponseBudget(page)
        try requireCurrent()
        return page
    }

    public func previewImage() throws -> Artwork? {
        try requireCurrent()
        let image = try contents.image?()
        try requireCurrent()
        guard let image, image.data.count <= 3 * 1024 * 1024,
              Artwork.sniffMimeType(from: image.data) != nil else { return nil }
        return image
    }

    public func pagePreview(cancellation: ExternalToolRunner.Cancellation? = nil) throws -> InspectorPagePreview? {
        try requireCurrent()
        try Self.check(cancellation)
        var preview = try contents.pagePreview?(cancellation)?.bounded()
        if preview == nil, let member = contents.pagePreviewFallbackMember,
           memberPath.count < InspectorLimits.maximumDepth {
            preview = try child(member, cancellation: cancellation).pagePreview(cancellation: cancellation)
        }
        try Self.check(cancellation)
        if let preview { try Self.requireResponseBudget(preview) }
        try requireCurrent()
        return preview
    }

    private static let defaultProviders: [any InspectorProvider] = [
        FourDWriteProInspector(), WwwWoerterInspector(), BamDocumentInspector(), BuiltinInspectorProvider()
    ]

    private static func load(_ source: InspectorSource, format: DetectedFormat, providers: [any InspectorProvider],
                             cancellation: ExternalToolRunner.Cancellation?) throws -> InspectorContents {
        guard let provider = providers.first(where: { $0.supports(format) }) else {
            throw InspectorError.unsupportedFormat
        }
        let contents = try provider.open(source, format: format, cancellation: cancellation)
        try check(cancellation)
        return contents
    }

    private static func check(_ cancellation: ExternalToolRunner.Cancellation?) throws {
        try Task.checkCancellation()
        try cancellation?.check()
    }

    private static func requireResponseBudget(_ value: some Encodable) throws {
        guard try JSONEncoder().encode(value).count <= InspectorLimits.responseBytes else {
            throw InspectorError.limitExceeded
        }
    }
}
