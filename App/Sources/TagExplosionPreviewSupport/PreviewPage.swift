import SwiftUI
import TagExplosionCore

/// Gemeinsame Seite für Finder-Dienst und Leertastenvorschau.
/// In der Quick-Look-Erweiterung werden keine externen Werkzeuge gestartet.
public struct PreviewPage: View {
    public init(url: URL) {
        self.url = url
        stamp = nil
        _playback = State(initialValue: PreviewPlayback())
        onReady = { _ in }
    }

    package init(url: URL, stamp: FileStamp, playback: PreviewPlayback, onReady: @escaping (Bool) -> Void) {
        self.url = url
        self.stamp = stamp
        _playback = State(initialValue: playback)
        self.onReady = onReady
    }

    let url: URL
    private let stamp: FileStamp?
    private let onReady: (Bool) -> Void
    @State private var playback: PreviewPlayback
    @State private var data = PreviewData()

    public var body: some View {
        VStack(spacing: 0) {
            Group {
                if let preview = data.preview {
                    MetadataPreviewView(preview: preview, report: data.report, status: data.status, playback: playback, url: url)
                } else if let status = data.status {
                    ContentUnavailableView("Vorschau nicht verfügbar", systemImage: "doc.badge.ellipsis",
                                           description: Text(url.lastPathComponent + "\n" + status))
                } else {
                    ProgressView("Metadaten werden gelesen …")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            AudioControls(playback: playback, chapters: data.preview?.chapters ?? [])
        }
        .onChange(of: playback.audioState) { onReady(playback.ready) }
        .onDisappear { playback.stop() }
        .task {
            // Im Dienst fehlt der Stempel der Finder-Auswahl. Ton, Tags und
            // Kapitelliste müssen sich auch dort auf dieselbe Fassung beziehen.
            var expected = stamp
            if expected == nil, FinderMedia.kind(for: url) != nil {
                expected = try? await BlockingWork.run { FileStamp.current(of: url) }
            }
            guard !Task.isCancelled else { return }
            if let expected { playback.startAudio(at: url, expecting: expected, allowExternal: true) }
            await data.load(url, expecting: expected)
        }
    }
}

@MainActor @Observable
final class PreviewData {
    private(set) var preview: MetadataPreview?
    private(set) var report: MediaInfoReport?
    private(set) var status: String?

    /// Ermittelt den MediaInfo-Pfad: im Finder-Helfer gilt TAGX_MEDIAINFO vor den
    /// App-Einstellungen vor automatischer Suche, in der Haupt-App die reguläre Einstellung.
    nonisolated static func resolveMediaInfoExecutablePath(
        bundleID: String? = Bundle.main.bundleIdentifier,
        environmentPath: String? = MediaInfoReader.environmentExecutablePath,
        appDefaults: UserDefaults? = UserDefaults(suiteName: FinderMedia.appID),
        defaultConfiguredPath: () -> String = { MediaInfoReader.effectiveConfiguredExecutablePath }
    ) -> String {
        if bundleID == FinderMedia.helperID {
            return environmentPath
                ?? appDefaults?.string(forKey: MediaInfoReader.executablePathDefaultsKey)
                ?? ""
        }
        return defaultConfiguredPath()
    }

    func load(_ url: URL, expecting expected: FileStamp? = nil) async {
        do {
            let (native, stamp) = try await BlockingWork.run { () -> (MetadataPreview?, FileStamp?) in
                try FileStamp.requireUnchanged(expected, at: url)
                do {
                    let result = try MetadataPreview.read(url: url)
                    try FileStamp.requireUnchanged(expected, at: url)
                    return (result, expected ?? result.stamp)
                } catch TagError.cannotOpen where url.pathExtension.lowercased() != "epub" {
                    // Für reine MediaInfo-Formate wie AU gibt es keinen TagLib-Leser.
                    try LocalFile.requireReadable(url)
                    return (nil, expected ?? FileStamp.current(of: url))
                }
            }
            try Task.checkCancellation()
            preview = native
            guard url.pathExtension.lowercased() != "epub" else { return }
            if native != nil { status = String(localized: "MediaInfo wird geladen …") }
            let configuredPath = Self.resolveMediaInfoExecutablePath()
            let details = try await MediaInfoCache.shared.read(url: url, output: .json, configuredPath: configuredPath)
            try Task.checkCancellation()
            try await BlockingWork.run { try FileStamp.requireUnchanged(stamp, at: url) }
            try Task.checkCancellation()
            if native == nil {
                guard details.tracks.contains(where: { $0.type == "Audio" || $0.type == "Video" }) else {
                    throw TagError.cannotOpen(path: url.path)
                }
                let tags = details.tracks.first { $0.type == "General" }?.fields ?? []
                preview = MetadataPreview(fileName: url.lastPathComponent,
                    rows: tags.filter { ["Title", "Album", "Performer", "Genre"].contains($0.key) }
                        .map { ($0.key == "Performer" ? "ARTIST" : $0.key, $0.value) }, stamp: stamp)
            }
            report = details
            status = nil
        } catch {
            guard !Task.isCancelled else { return }
            if case TagError.fileChangedOnDisk = error { preview = nil }
            status = error.localizedDescription
        }
    }
}
