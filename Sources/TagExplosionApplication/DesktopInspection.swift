import Foundation
import TagExplosionCore

@MainActor
final class DesktopInspection {
    private struct Frame {
        let parent: String?
        let inspection: InspectorSession
    }

    private struct View: Encodable, Sendable {
        let handle: String
        let displayName: String
        let document: InspectorDocument
        let hasPreview: Bool
        let hasPagePreview: Bool
    }

    private struct Preview: Encodable, Sendable {
        let data: Data
        let mimeType: String
    }

    private var frames: [String: [String: Frame]] = [:]
    private var jobs: [String: [UUID: ExternalToolRunner.Cancellation]] = [:]

    func cancel(window: String) {
        jobs[window]?.values.forEach { $0.cancel() }
    }

    func close(window: String) {
        cancel(window: window)
        frames.removeValue(forKey: window)
    }

    func open(entry: FileEntry, window: String, reload: Bool) async throws -> DesktopValue {
        close(window: window)
        let url = entry.url
        let knownSession = reload ? nil : entry.inspectorSession
        let format = reload ? nil : entry.detectedFormat
        let stamp = reload ? nil : entry.diskStamp
        let handle = UUID().uuidString
        let (inspection, view) = try await perform(window: window) { cancellation in
            let inspection = try knownSession ?? InspectorSession.open(
                url: url, format: format, expecting: stamp, cancellation: cancellation)
            return (inspection, try Self.view(inspection, handle: handle, cancellation: cancellation))
        }
        frames[window] = [handle: Frame(parent: nil, inspection: inspection)]
        return try .encoding(view)
    }

    func request(_ method: String, params: DesktopValue, window: String) async throws -> DesktopValue {
        guard let handle = params["handle"].text,
              let frame = frames[window]?[handle] else {
            if method == "inspectorClose" { return .null }
            throw DesktopFailure("inspector_closed", String(localized: "Der Inspektor ist geschlossen."))
        }
        let inspection = frame.inspection
        switch method {
        case "inspectorChild":
            guard frames[window, default: [:]].count <= InspectorLimits.maximumDepth,
                  let id = params["memberID"].text else {
                throw InspectorError.limitExceeded
            }
            let childHandle = UUID().uuidString
            let (child, view) = try await perform(window: window) { cancellation in
                let child = try inspection.child(id, cancellation: cancellation)
                return (child, try Self.view(child, handle: childHandle, cancellation: cancellation))
            }
            guard frames[window]?[handle] != nil,
                  frames[window, default: [:]].count <= InspectorLimits.maximumDepth else {
                throw InspectorError.limitExceeded
            }
            frames[window]?[childHandle] = Frame(parent: handle, inspection: child)
            return try .encoding(view)
        case "inspectorPage":
            let offsetValue = params["offset"]
            let limitValue = params["limit"]
            let filterValue = params["filter"]
            guard let table = params["tableID"].text,
                  let offset = offsetValue == .null ? 0 : offsetValue.integer,
                  let limit = limitValue == .null ? InspectorLimits.firstPageSize : limitValue.integer,
                  filterValue == .null || filterValue.text != nil else {
                throw InspectorError.invalidPage
            }
            let filter = filterValue.text
            return try await .encoding(perform(window: window) { cancellation in
                try inspection.page(table, offset: offset, limit: limit, filter: filter, cancellation: cancellation)
            })
        case "inspectorPreview":
            return try await .encoding(perform(window: window) { _ in
                try inspection.previewImage().map { Preview(data: $0.data, mimeType: $0.resolvedMimeType) }
            })
        case "inspectorPagePreview":
            return try await .encoding(perform(window: window) { cancellation in
                try inspection.pagePreview(cancellation: cancellation)
            })
        case "inspectorCurrent":
            return await .bool((try? BlockingWork.run { try inspection.requireCurrent() }) != nil)
        case "inspectorClose":
            cancel(window: window)
            var removed: Set<String> = [handle]
            for _ in 0..<InspectorLimits.maximumDepth {
                let descendants = frames[window, default: [:]].filter { _, item in
                    item.parent.map { removed.contains($0) } ?? false
                }
                removed.formUnion(descendants.keys)
            }
            for key in removed { frames[window]?.removeValue(forKey: key) }
            if frames[window]?.isEmpty == true { frames.removeValue(forKey: window) }
            return .null
        default:
            throw DesktopFailure("unknown_method", String(localized: "Unbekannte Desktop-Operation."))
        }
    }

    private func perform<T: Sendable>(
        window: String, work: @escaping @Sendable (ExternalToolRunner.Cancellation) throws -> T
    ) async throws -> T {
        guard jobs[window, default: [:]].count < 4 else {
            throw DesktopFailure("busy", String(localized: "Eine Dateioperation läuft gerade."))
        }
        let id = UUID()
        let cancellation = ExternalToolRunner.Cancellation()
        jobs[window, default: [:]][id] = cancellation
        defer {
            jobs[window]?.removeValue(forKey: id)
            if jobs[window]?.isEmpty == true { jobs.removeValue(forKey: window) }
        }
        return try await withTaskCancellationHandler {
            let value = try await BlockingWork.run { try work(cancellation) }
            try cancellation.check()
            return value
        } onCancel: { cancellation.cancel() }
    }

    private nonisolated static func view(_ inspection: InspectorSession, handle: String,
                                         cancellation: ExternalToolRunner.Cancellation) throws -> View {
        View(handle: handle, displayName: inspection.displayName,
             document: try inspection.document(cancellation: cancellation),
             hasPreview: inspection.hasPreview, hasPagePreview: inspection.hasPagePreview)
    }
}
