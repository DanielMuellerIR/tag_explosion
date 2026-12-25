import AppKit
import ImageIO
import SwiftUI
import TagExplosionCore

public struct MetadataPreviewView: View {
    private let preview: MetadataPreview
    private let report: MediaInfoReport?
    private let status: String?
    @State private var image: NSImage?
    private var compact = false
    private var playback: PreviewPlayback?
    private var sourceURL: URL?

    init(preview: MetadataPreview, report: MediaInfoReport? = nil, status: String? = nil, playback: PreviewPlayback, url: URL) {
        self.init(preview: preview, report: report, status: status)
        self.playback = playback
        sourceURL = url
    }

    public init(preview: MetadataPreview, report: MediaInfoReport? = nil, status: String? = nil) {
        self.preview = preview
        self.report = report
        self.status = status
    }

    init(details preview: MetadataPreview, report: MediaInfoReport?) {
        self.init(preview: preview, report: report)
        compact = true
    }

    public var body: some View {
        Group {
            if compact {
                VStack(alignment: .leading, spacing: 0) { sections }
            } else {
                fullPage
            }
        }
        .disclosureGroupStyle(PreviewDisclosureStyle())
        .task { await loadCover() }
    }

    private var fullPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                header
                if preview.isBook, let sourceURL, let stamp = preview.stamp {
                    EpubExcerpt(url: sourceURL, stamp: stamp)
                }
                let info = PreviewTechnicalInfo(preview: preview, report: report)
                metrics(info)
                let details = info.details
                if !details.isEmpty {
                    fields(details).padding(14).background(.quaternary.opacity(0.45), in: .rect(cornerRadius: 12))
                }
                if let status {
                    Text(status).font(.callout).foregroundStyle(.secondary)
                }
                sections
                Text(preview.fileName).font(.caption).foregroundStyle(.secondary)
                    .textSelection(.enabled).lineLimit(2).truncationMode(.middle)
            }
            .padding(20).frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func loadCover() async {
        guard let data = preview.cover?.data else { return }
        // Große eingebettete Bilder nicht bei jedem Aufklappen erneut dekodieren.
        let thumbnail = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 400,
                kCGImageSourceShouldCacheImmediately: true
            ] as CFDictionary)
        }.value
        if !Task.isCancelled, let thumbnail { image = NSImage(cgImage: thumbnail, size: .zero) }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 18) {
            Group {
                if let image {
                    Image(nsImage: image).resizable().scaledToFit()
                        .clipShape(.rect(cornerRadius: 8)).shadow(color: .black.opacity(0.16), radius: 4, y: 2)
                        .accessibilityLabel("Cover")
                } else {
                    RoundedRectangle(cornerRadius: 10).fill(Color.accentColor.opacity(0.09))
                        .overlay {
                            Image(systemName: preview.isBook ? "book.closed" : "waveform")
                                .font(.largeTitle).foregroundStyle(.tint)
                        }.accessibilityHidden(true)
                }
            }
            .frame(width: 116, height: preview.isBook ? 152 : 116)
            VStack(alignment: .leading, spacing: 5) {
                Text(preview.fileType).font(.caption.bold()).foregroundStyle(.tint)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Color.accentColor.opacity(0.1), in: .capsule)
                Text(preview.title).font(.title2.bold()).lineLimit(3).textSelection(.enabled)
                if let creator = preview.creator {
                    Text(creator).font(.headline).lineLimit(2).textSelection(.enabled)
                }
                if let narrator = preview.tag("NARRATOR", "READER") {
                    Text("Gelesen von \(narrator)").lineLimit(2)
                } else if let composer = preview.tag("COMPOSER"), composer != preview.creator {
                    Text("Mitwirkende: \(composer)").lineLimit(2)
                }
                if !preview.subtitle.isEmpty {
                    Text(preview.subtitle).foregroundStyle(.secondary).lineLimit(2)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func metrics(_ info: PreviewTechnicalInfo) -> some View {
        HStack(spacing: 10) {
            if let duration = info.duration {
                metric("Laufzeit", "clock", MetadataPreview.time(duration))
            }
            if !preview.chapters.isEmpty {
                metric("Kapitel", "list.bullet", preview.chapters.count.formatted())
            } else if let track = preview.tag("TRACKNUMBER") {
                metric("Titelnummer", "number", track)
            } else if preview.isBook, let language = preview.tag("LANGUAGE") {
                metric("Sprache", "globe", language)
            }
            if let size = preview.stamp?.size {
                metric("Dateigröße", "doc", size.formatted(.byteCount(style: .file)))
            }
        }
    }

    private func metric(_ label: LocalizedStringKey, _ symbol: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(label, systemImage: symbol).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
        .background(Color.accentColor.opacity(0.07), in: .rect(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var sections: some View {
        if let description = preview.tag("DESCRIPTION", "LONGDESCRIPTION", "SYNOPSIS") {
            section("Beschreibung") { Text(description).textSelection(.enabled) }
        }
        if !preview.chapters.isEmpty {
            section("Kapitel") {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(preview.chapters.indices, id: \.self) { i in
                        let chapter = preview.chapters[i]
                        let row = HStack(alignment: .top, spacing: 14) {
                            Text(MetadataPreview.time(chapter.startMilliseconds)).monospacedDigit()
                                .foregroundStyle(.secondary)
                            Text(chapter.displayTitle(i))
                        }
                        if let playback, playback.ready, playback.duration != nil {
                            Button { playback.seek(to: Double(chapter.startMilliseconds) / 1000) } label: {
                                row.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }.buttonStyle(.plain).foregroundStyle(.tint)
                        } else {
                            row.textSelection(.enabled)
                        }
                    }
                }
            }
        }
        if let cover = preview.cover {
            section("Cover") {
                if let image { Image(nsImage: image).resizable().scaledToFit().frame(maxHeight: 200) }
                Text("Bilder: \(preview.artworkCount) · \(cover.resolvedMimeType) · \(Int64(cover.data.count).formatted(.byteCount(style: .file)))")
                    .foregroundStyle(.secondary)
            }
        }
        if !preview.rows.isEmpty {
            section("Alle Tags") { fields(preview.rows) }
        }
        if let report, !report.tracks.isEmpty {
            section("MediaInfo") {
                ForEach(report.tracks.indices, id: \.self) { i in
                    let track = report.tracks[i]
                    DisclosureGroup("\(i + 1) · \(track.type)") {
                        fields(track.fields.map { ($0.key, $0.value) }).padding(.vertical, 8)
                    }
                    .disclosureGroupStyle(PreviewDisclosureStyle())
                }
            }
        }
    }

    private func section<Content: View>(_ title: LocalizedStringKey,
                                        @ViewBuilder content: @escaping () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Divider()
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 10, content: content)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 10)
            } label: { Text(title).font(.headline) }
        }
    }

    private func fields(_ rows: [(String, String)]) -> some View {
        LazyVStack(alignment: .leading, spacing: 8) {
            ForEach(rows.indices, id: \.self) { i in
                let layout = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                                     : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 14))
                layout {
                    Text(rows[i].0).foregroundStyle(.secondary).frame(width: compact ? nil : 126, alignment: .leading)
                    Text(rows[i].1).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

/// Der ganze Kopf ist ein Schalter, auch bei den einzelnen MediaInfo-Spuren.
private struct PreviewDisclosureStyle: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                configuration.isExpanded.toggle()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: configuration.isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption.bold()).foregroundStyle(.secondary).frame(width: 11)
                        .accessibilityHidden(true)
                    configuration.label
                }
                .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(configuration.isExpanded ? Text("Ausgeklappt") : Text("Eingeklappt"))
            if configuration.isExpanded { configuration.content }
        }
    }
}
