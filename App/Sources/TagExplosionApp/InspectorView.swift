import AppKit
import Observation
import SwiftUI
import TagExplosionApplication
import TagExplosionCore

@MainActor
@Observable
private final class InspectorFrame {
    let inspection: InspectorSession
    let document: InspectorDocument
    var pages: [String: InspectorTablePage] = [:]
    var filters: [String: String] = [:]
    var appliedFilters: [String: String] = [:]
    var image: NSImage?
    var selectedMember: String?
    var tab: Tab = .inspector
    var pagePreview: InspectorPagePreviewState = .pending
    var detailAnchor: String?
    var pageAnchor: Int?

    enum Tab: Hashable {
        case inspector, pagePreview
    }

    init(_ inspection: InspectorSession, document: InspectorDocument) {
        self.inspection = inspection
        self.document = document
    }
}

struct InspectorView: View {
    let entry: FileEntry
    @State private var frames: [InspectorFrame] = []
    @State private var work: Task<Void, Never>?
    @State private var operation: UUID?
    @State private var error: String?
    @State private var stale = false

    var body: some View {
        VStack(spacing: 0) {
            if stale || (frames.isEmpty && error != nil) {
                ContentUnavailableView {
                    Label("Inspektor", systemImage: "doc.text.magnifyingglass")
                } description: {
                    if stale {
                        Text("Die Datei wurde seit dem Öffnen des Inspektors geändert.")
                    } else if let error {
                        Text(error)
                    }
                } actions: {
                    Button("Erneut öffnen") { open(reload: true) }
                }
            } else if let active = frames.last {
                if frames.count > 1 {
                    breadcrumbs
                    Divider()
                }
                if let error {
                    Text(error)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                }
                ZStack {
                    ForEach(frames, id: \.inspection.memberPath) { frame in
                        frameView(frame, isActive: frame === active)
                            .opacity(frame === active ? 1 : 0)
                            .allowsHitTesting(frame === active)
                            .disabled(frame !== active)
                            .accessibilityHidden(frame !== active)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if operation != nil {
                        ProgressView().controlSize(.small).padding(8)
                            .allowsHitTesting(false)
                    }
                }
            } else {
                ProgressView("Inspektor wird geladen …")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(.background)
        .onAppear { open(reload: false) }
        .onDisappear { work?.cancel() }
        .task {
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                guard let frame = frames.last, !stale else { continue }
                let inspection = frame.inspection
                let current = try? await BlockingWork.run { try inspection.requireCurrent() }
                if current == nil, !Task.isCancelled, frame === frames.last {
                    stale = true
                    work?.cancel()
                }
            }
        }
    }

    private var breadcrumbs: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(Array(frames.enumerated()), id: \.offset) { index, frame in
                    if index > 0 { Image(systemName: "chevron.right").imageScale(.small) }
                    if index == frames.count - 1 {
                        Text(frame.inspection.displayName)
                            .fontWeight(.semibold)
                    } else {
                        Button(frame.inspection.displayName) { navigateBack(to: index) }
                            .buttonStyle(.link)
                            .accessibilityIdentifier("inspector.ancestor.\(index)")
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .accessibilityLabel("Übergeordnete Dateien")
    }

    @ViewBuilder
    private func frameView(_ frame: InspectorFrame, isActive: Bool) -> some View {
        if frame.inspection.hasPagePreview {
            @Bindable var frame = frame
            let previewSelected = frame.tab == .pagePreview
            VStack(spacing: 0) {
                Picker("Inspektoransicht", selection: $frame.tab) {
                    Text("Inspektor").tag(InspectorFrame.Tab.inspector)
                        .accessibilityIdentifier("inspector.tab.inspector")
                    Text("Seitenvorschau").tag(InspectorFrame.Tab.pagePreview)
                        .accessibilityIdentifier("inspector.tab.pagePreview")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityIdentifier("inspector.tabs")
                .frame(maxWidth: 280)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                Divider()

                if previewSelected {
                    InspectorPagePreviewView(state: frame.pagePreview, scrollAnchor: $frame.pageAnchor)
                } else {
                    detail(for: frame)
                }
            }
            .task(id: previewSelected && isActive) {
                guard previewSelected, isActive else { return }
                await loadPagePreview(in: frame)
            }
        } else {
            detail(for: frame)
        }
    }

    private func loadPagePreview(in frame: InspectorFrame) async {
        guard case .pending = frame.pagePreview else { return }
        let inspection = frame.inspection
        do {
            let preview = try await Self.background { cancellation in
                try inspection.pagePreview(cancellation: cancellation)
            }
            try Task.checkCancellation()
            frame.pagePreview = preview.map { $0.pages.isEmpty ? .unavailable : .ready($0) } ?? .unavailable
        } catch is CancellationError {
        } catch InspectorError.stale {
            guard !Task.isCancelled, frame === frames.last else { return }
            stale = true
            work?.cancel()
        } catch {
            guard !Task.isCancelled else { return }
            frame.pagePreview = .failed(error.localizedDescription)
        }
    }

    private func detail(for frame: InspectorFrame) -> some View {
        @Bindable var frame = frame
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                header(frame).id("header")
                if frame.inspection.hasPreview {
                    imagePreview(frame).id("preview")
                }
                ForEach(frame.document.sections) { section in
                    group(section.title, collapsible: section.isCollapsible) {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(Array(section.fields.enumerated()), id: \.offset) { _, field in
                                HStack(alignment: .firstTextBaseline, spacing: 12) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(LocalizedStringKey(field.label)).fontWeight(.medium)
                                        if let key = field.key, key != field.label {
                                            Text(key).font(.caption).foregroundStyle(.secondary)
                                        }
                                        if let type = field.type {
                                            Text(type).font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                    .frame(width: 170, alignment: .leading)
                                    Text(field.value).textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                    }.id("section:" + section.id)
                }
                ForEach(frame.document.textPreviews) { text in
                    group(text.title, collapsible: text.isCollapsible) {
                        Text(text.text).textSelection(.enabled)
                        if text.isTruncated {
                            Text("Die Vorschau ist gekürzt. \(text.totalCharacters) Zeichen insgesamt.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }.id("text:" + text.id)
                }
                ForEach(frame.document.tables) { table in
                    tableView(table, in: frame).id("table:" + table.id)
                }
                if !frame.document.embeddedItems.isEmpty {
                    members(frame).id("members")
                }
            }
            .scrollTargetLayout()
            .padding(20)
            .frame(maxWidth: 940, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollPosition(id: $frame.detailAnchor)
    }

    private func header(_ frame: InspectorFrame) -> some View {
        let document = frame.document
        return VStack(alignment: .leading, spacing: 6) {
            Text(frame.inspection.displayName).font(.title2.weight(.semibold))
                .textSelection(.enabled)
            Text([document.formatDisplayName, document.formatVersion].compactMap { $0 }.joined(separator: " · "))
                .foregroundStyle(.secondary)
            if let note = document.detectionNote { Text(LocalizedStringKey(note)).foregroundStyle(.secondary) }
            if document.isTruncated { Text("Die Anzeige ist gekürzt.").foregroundStyle(.secondary) }
            ForEach(Array(document.warnings.enumerated()), id: \.offset) { _, warning in
                Label {
                    Text(LocalizedStringKey(warning.message)).textSelection(.enabled)
                } icon: {
                    Image(systemName: "exclamationmark.triangle")
                }
                .foregroundStyle(.secondary)
            }
        }
    }

    private func group<Content: View>(_ title: String, collapsible: Bool = false,
                                      @ViewBuilder content: @escaping () -> Content) -> some View {
        GroupBox {
            if collapsible {
                DisclosureGroup(LocalizedStringKey(title), content: content)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text(LocalizedStringKey(title)).font(.headline)
                    content()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func tableView(_ table: InspectorTableSummary, in frame: InspectorFrame) -> some View {
        let page = frame.pages[table.id] ?? table.firstPage
        let filter = Binding(get: { frame.filters[table.id, default: ""] },
                             set: { frame.filters[table.id] = $0 })
        return group(table.title) {
            HStack {
                TextField("Tabellenzeilen filtern", text: filter)
                    .onSubmit { loadPage(table, in: frame, offset: 0, applyFilter: true) }
                Button("Filtern") { loadPage(table, in: frame, offset: 0, applyFilter: true) }
                    .disabled(operation != nil)
            }
            HStack {
                Button("Vorherige Seite") { loadPage(table, in: frame, offset: max(0, page.offset - page.limit)) }
                    .disabled(page.offset == 0 || operation != nil)
                    .accessibilityIdentifier("inspector.table.\(table.id).previous")
                Button("Nächste Seite") { loadPage(table, in: frame, offset: page.offset + page.limit) }
                    .disabled(!page.hasMore || operation != nil)
                    .accessibilityIdentifier("inspector.table.\(table.id).next")
                if !page.rows.isEmpty {
                    Text(pageRange(page)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            if page.rows.isEmpty {
                Text("Keine Zeilen").foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal) {
                    Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 6) {
                        GridRow {
                            ForEach(Array(table.columns.enumerated()), id: \.offset) { _, column in
                                Text(LocalizedStringKey(column)).fontWeight(.medium)
                            }
                        }
                        Divider()
                        ForEach(Array(page.rows.enumerated()), id: \.offset) { _, row in
                            GridRow {
                                ForEach(table.columns.indices, id: \.self) { column in
                                    Text(row.indices.contains(column) ? row[column] : "")
                                        .frame(minWidth: 65, maxWidth: 310, alignment: .leading)
                                        .textSelection(.enabled)
                                }
                            }
                        }
                    }
                }
            }
            if page.isTruncated {
                Text("Die Anzeige ist gekürzt.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func pageRange(_ page: InspectorTablePage) -> String {
        let range = "\((page.offset + 1).formatted())–\((page.offset + page.rows.count).formatted())"
        return page.totalRows.map { "\(range) / \($0.formatted())" } ?? range
    }

    private func members(_ frame: InspectorFrame) -> some View {
        group("Eingebettete Dateien") {
            ForEach(frame.document.embeddedItems) { item in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.displayName).textSelection(.enabled)
                        Text([item.formatID, item.mimeType, item.byteSize.map { "\($0.formatted()) B" }]
                            .compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 12)
                    if item.canDrillDown {
                        Button("Öffnen") { openMember(item, in: frame) }
                            .accessibilityIdentifier("inspector.member.\(item.memberID)")
                            .disabled(operation != nil)
                    }
                }
                .padding(4)
                .background(frame.selectedMember == item.id ? Color.accentColor.opacity(0.10) : .clear,
                            in: RoundedRectangle(cornerRadius: 4))
            }
        }
    }

    private func imagePreview(_ frame: InspectorFrame) -> some View {
        group("Bildvorschau") {
            if let image = frame.image {
                Image(nsImage: image).resizable().scaledToFit()
                    .frame(maxWidth: min(420, image.size.width), maxHeight: min(420, image.size.height))
                    .accessibilityLabel("Bildvorschau")
            } else {
                Button("Bildvorschau laden") {
                    let inspection = frame.inspection
                    perform {
                        let artwork = try await Self.background { _ in try inspection.previewImage() }
                        try Task.checkCancellation()
                        guard let artwork, let image = NSImage(data: artwork.data) else {
                            error = String(localized: "Die Bildvorschau ist nicht verfügbar.")
                            return
                        }
                        frame.image = image
                    }
                }
                .disabled(operation != nil)
                .accessibilityIdentifier("inspector.image.preview")
            }
        }
    }

    private func open(reload: Bool) {
        let source = entry.url
        let knownSession = reload ? nil : entry.inspectorSession
        let format = reload ? nil : entry.detectedFormat
        let stamp = reload ? nil : entry.diskStamp
        frames.removeAll()
        stale = false
        perform {
            let (inspection, document) = try await Self.background { cancellation in
                let inspection = try knownSession ?? InspectorSession.open(
                    url: source, format: format, expecting: stamp, cancellation: cancellation)
                return (inspection, try inspection.document(cancellation: cancellation))
            }
            try Task.checkCancellation()
            frames = [InspectorFrame(inspection, document: document)]
        }
    }

    private func openMember(_ item: InspectorEmbeddedItem, in frame: InspectorFrame) {
        let inspection = frame.inspection
        perform {
            let (child, document) = try await Self.background { cancellation in
                let child = try inspection.child(item.id, cancellation: cancellation)
                return (child, try child.document(cancellation: cancellation))
            }
            try Task.checkCancellation()
            frame.selectedMember = item.id
            frames.append(InspectorFrame(child, document: document))
        }
    }

    private func navigateBack(to index: Int) {
        let inspection = frames[index].inspection
        perform {
            try await Self.background { _ in try inspection.requireCurrent() }
            try Task.checkCancellation()
            frames.removeSubrange((index + 1)...)
        }
    }

    private func loadPage(_ table: InspectorTableSummary, in frame: InspectorFrame,
                          offset: Int, applyFilter: Bool = false) {
        let inspection = frame.inspection
        let filter = applyFilter ? frame.filters[table.id] : frame.appliedFilters[table.id]
        let limit = table.firstPage.limit
        perform {
            let page = try await Self.background { cancellation in
                try inspection.page(table.id, offset: offset, limit: limit,
                                    filter: filter, cancellation: cancellation)
            }
            try Task.checkCancellation()
            frame.pages[table.id] = page
            frame.appliedFilters[table.id] = filter
        }
    }

    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        work?.cancel()
        error = nil
        let token = UUID()
        operation = token
        work = Task {
            defer {
                if operation == token { operation = nil; work = nil }
            }
            do { try await action() } catch is CancellationError {
            } catch InspectorError.stale {
                if operation == token { stale = true }
            } catch let failure {
                if operation == token { error = failure.localizedDescription }
            }
        }
    }

    private nonisolated static func background<T: Sendable>(
        _ action: @escaping @Sendable (ExternalToolRunner.Cancellation) throws -> T
    ) async throws -> T {
        let cancellation = ExternalToolRunner.Cancellation()
        return try await withTaskCancellationHandler {
            try await BlockingWork.run { try action(cancellation) }
        } onCancel: { cancellation.cancel() }
    }
}
