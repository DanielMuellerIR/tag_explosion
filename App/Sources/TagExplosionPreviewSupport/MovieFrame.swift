import AVFoundation
import SwiftUI
import TagExplosionCore

/// Der Film bleibt beim Ein- und Ausklappen im selben Zweig der Ansicht.
public struct MovieFrame<Surface: View>: View {
    private let player: AVPlayer?
    private let url: URL
    private let stamp: FileStamp
    private let size: CGSize
    private let duration: Double?
    private let expanded: Bool
    private let hasCustomSize: Bool
    private let toggle: () -> Void
    private let resetSize: (() -> Void)?
    private let surface: Surface
    @State private var data = PreviewData()

    public init(player: AVPlayer? = nil, url: URL, stamp: FileStamp, size: CGSize, duration: Double?, expanded: Bool,
                hasCustomSize: Bool = false, toggle: @escaping () -> Void,
                resetSize: (() -> Void)? = nil, @ViewBuilder surface: () -> Surface) {
        self.player = player
        self.url = url
        self.stamp = stamp
        self.size = size
        self.duration = duration
        self.expanded = expanded
        self.hasCustomSize = hasCustomSize
        self.toggle = toggle
        self.resetSize = resetSize
        self.surface = surface()
    }

    public var body: some View {
        let info = PreviewTechnicalInfo(preview: data.preview, report: data.report,
                                        presentationSize: size, seconds: duration)
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                surface.frame(maxWidth: .infinity, maxHeight: .infinity).background(.black).clipped()
                if expanded {
                    inspector(info)
                        .frame(width: MovieLayout.sidebar)
                        .overlay(alignment: .leading) { Divider() }
                }
            }
            HStack(spacing: 0) {
                Button(action: toggle) {
                    ViewThatFits(in: .horizontal) {
                        if size.width >= size.height {
                            summary(info, audio: true, fileSize: true)
                            summary(info, audio: true, fileSize: false)
                        }
                        summary(info, audio: false, fileSize: false)
                        summary(info, audio: false, fileSize: false, minimal: true)
                    }
                    .padding(.leading, 14)
                    .padding(.trailing, resetSize == nil ? 14 : 10)
                    .frame(maxWidth: .infinity, minHeight: MovieLayout.strip, maxHeight: MovieLayout.strip)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(expanded ? Text("Weniger") : Text("Details"))
                .accessibilityValue([info.duration.map(MetadataPreview.time), info.videoSummary,
                                      info.audioSummary, info.size].compactMap { $0 }.joined(separator: ", "))
                if let player { MovieTrackMenu(player: player) }
                if let resetSize {
                    Divider().frame(height: 16)
                    Button(action: resetSize) {
                        Image(systemName: "aspectratio")
                            .font(.body)
                            .frame(width: 34, height: MovieLayout.strip)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(hasCustomSize ? Color.accentColor : Color.secondary)
                    .disabled(!hasCustomSize)
                    .help(String(localized: "Standardgröße (⌘0)"))
                    .accessibilityLabel(Text("Standardgröße"))
                }
            }
            .overlay(alignment: .top) { Divider() }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .task { await data.load(url, expecting: stamp) }
    }

    private func summary(_ info: PreviewTechnicalInfo, audio: Bool, fileSize: Bool, minimal: Bool = false) -> some View {
        HStack(spacing: fileSize ? 24 : 12) {
            HStack(spacing: 6) {
                if audio { Image(systemName: "clock").foregroundStyle(.secondary) }
                let time = info.duration.map(MetadataPreview.time) ?? "–:––"
                Text(time.hasPrefix("00:") ? String(time.dropFirst(3)) : time).fontWeight(.semibold)
            }
            if !minimal, !info.videoSummary.isEmpty { Text(info.videoSummary) }
            if audio, !info.audioSummary.isEmpty { Text(info.audioSummary) }
            if fileSize, let size = info.size { Text(size) }
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                if fileSize { expanded ? Text("Weniger") : Text("Details") }
                Image(systemName: "sidebar.right").font(.body)
            }
            .foregroundStyle(expanded ? Color.accentColor : Color.primary)
        }
        .lineLimit(1).font(.system(size: 12, weight: .medium)).monospacedDigit()
    }

    private func inspector(_ info: PreviewTechnicalInfo) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text("Informationen").font(.headline)
                Spacer()
                Button(action: toggle) {
                    Image(systemName: "xmark").frame(width: 32, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Informationen schließen")
            }
            .padding(.leading, 14).padding(.trailing, 6).frame(height: 40)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(spacing: 7) {
                        row("Laufzeit", info.duration.map(MetadataPreview.time))
                        row("Dateigröße", info.size)
                    }.padding(.vertical, 11)
                    Divider()
                    VStack(spacing: 7) {
                        row("Video", info.video)
                        row("Auflösung", info.resolution)
                        row("Container", info.container)
                        row("Audio", info.codec)
                        row("Audiobitrate", info.audioRate)
                        row("Abtastrate", info.sampleRate)
                        row("Kanäle", info.channels)
                    }.padding(.vertical, 11)
                    if let status = data.status {
                        Text(status).foregroundStyle(.secondary).padding(.bottom, 10)
                    }
                    if let preview = data.preview {
                        MetadataPreviewView(details: preview, report: data.report)
                    }
                }
                .font(.system(size: 12)).padding(.horizontal, 14)
            }
        }
    }

    @ViewBuilder private func row(_ key: LocalizedStringKey, _ value: String?) -> some View {
        if let value {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(key).foregroundStyle(.secondary).fixedSize()
                Spacer(minLength: 0)
                Text(value).fontWeight(.medium).monospacedDigit().multilineTextAlignment(.trailing)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
