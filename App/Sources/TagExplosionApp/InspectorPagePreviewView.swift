import SwiftUI
import TagExplosionCore

enum InspectorPagePreviewState {
    case pending, ready(InspectorPagePreview), unavailable, failed(String)
}

struct InspectorPagePreviewView: View {
    let state: InspectorPagePreviewState
    @Binding var scrollAnchor: Int?
    @State private var restoredPosition = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Label("Vereinfachte Vorschau ohne Druck- oder Layoutgarantie.", systemImage: "info.circle")
                Spacer(minLength: 0)
                if case .ready(let preview) = state, preview.isTruncated {
                    Text("Die Anzeige ist gekürzt.")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            Divider()
            content
        }
        .background(.primary.opacity(0.045))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("inspector.pagePreview")
    }

    @ViewBuilder
    private var content: some View {
        switch state {
        case .pending:
            ProgressView("Seitenvorschau wird geladen …")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .unavailable:
            status(Text("Die Seitenvorschau ist nicht verfügbar."))
        case .failed(let reason):
            status(Text(verbatim: reason))
        case .ready(let preview):
            GeometryReader { geometry in
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(spacing: 24) {
                            ForEach(Array(preview.pages.enumerated()), id: \.offset) { index, page in
                                InspectorPaperPage(page: page, number: index + 1,
                                                   availableWidth: max(1, geometry.size.width - 40))
                                    .id(index)
                                    .background {
                                        GeometryReader { sheet in
                                            Color.clear.preference(
                                                key: PaperPositions.self,
                                                value: [index: sheet.frame(in: .named("papers")).minY])
                                        }
                                    }
                            }
                        }
                        .padding(20)
                        .frame(maxWidth: .infinity)
                    }
                    .coordinateSpace(name: "papers")
                    .onPreferenceChange(PaperPositions.self) { positions in
                        guard !positions.isEmpty else { return }
                        if !restoredPosition {
                            restoredPosition = true
                            if let scrollAnchor {
                                reader.scrollTo(scrollAnchor, anchor: .top)
                                return
                            }
                        }
                        scrollAnchor = positions.min { abs($0.value) < abs($1.value) }?.key
                    }
                }
            }
        }
    }

    private func status(_ text: Text) -> some View {
        text.font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct PaperPositions: PreferenceKey {
    static let defaultValue: [Int: CGFloat] = [:]

    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) {
        value.merge(nextValue()) { _, position in position }
    }
}

private struct InspectorPaperPage: View {
    let page: InspectorPagePreview.Page
    let number: Int
    let availableWidth: CGFloat

    var body: some View {
        let width = min(availableWidth, min(760, max(300, CGFloat(page.width))))
        let scale = width / CGFloat(page.width)
        let height = min(1_100, max(250, CGFloat(page.height) * scale))
        let left = min(width * 0.22, CGFloat(page.margins.left) * scale)
        let right = min(width * 0.22, CGFloat(page.margins.right) * scale)
        let top = min(96, CGFloat(page.margins.top) * scale)
        let bottom = min(96, CGFloat(page.margins.bottom) * scale)
        let label = Text("Seite \(number)")

        VStack(alignment: .leading, spacing: 6) {
            label.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 12) {
                if let header = page.header, !header.isEmpty {
                    band(header)
                    Divider()
                }
                ForEach(Array(page.blocks.enumerated()), id: \.offset) { _, block in
                    blockView(block)
                }
                Spacer(minLength: 0)
                if let footer = page.footer, !footer.isEmpty {
                    Divider()
                    band(footer)
                }
            }
            .font(.system(.body, design: .serif))
            .foregroundStyle(Color(white: 0.12))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, left)
            .padding(.trailing, right)
            .padding(.top, top)
            .padding(.bottom, bottom)
            .frame(width: width)
            .frame(minHeight: height, alignment: .topLeading)
            .background {
                RoundedRectangle(cornerRadius: 2).fill(.white)
                    .shadow(color: .black.opacity(0.16), radius: 5, y: 2)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 2)
                    .strokeBorder(.black.opacity(0.13))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(label)
            .accessibilityIdentifier("inspector.pagePreview.page.\(number)")
        }
    }

    private func band(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.caption)
            .foregroundStyle(Color(white: 0.34))
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func blockView(_ block: InspectorPagePreview.Block) -> some View {
        switch block.kind {
        case .paragraph:
            Text(verbatim: block.text ?? "")
                .fixedSize(horizontal: false, vertical: true)
        case .heading:
            Text(verbatim: block.text ?? "")
                .font(.system(.title3, design: .serif, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        case .table:
            if let rows = block.rows, let count = rows.map(\.count).max(), count > 0 {
                previewTable(rows, columns: count)
            }
        }
    }

    private func previewTable(_ rows: [[String]], columns: Int) -> some View {
        let tracks = Array(repeating: GridItem(.flexible(minimum: 1), spacing: 1, alignment: .topLeading),
                           count: columns)
        return VStack(spacing: 1) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                LazyVGrid(columns: tracks, alignment: .leading, spacing: 1) {
                    ForEach(0..<columns, id: \.self) { column in
                        Text(verbatim: row.indices.contains(column) ? row[column] : "")
                            .font(.caption)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(4)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                }
                .background(index.isMultiple(of: 2) ? Color(white: 0.95) : .white)
                .accessibilityElement(children: .contain)
            }
        }
        .padding(1)
        .background(Color(white: 0.82))
    }
}
