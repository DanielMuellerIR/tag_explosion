import AppKit
import SwiftUI
import TagExplosionCore

@MainActor
open class MetadataPreviewController: NSViewController {
    public typealias Reader = @Sendable (URL) async throws -> MetadataPreview
    private let reader: Reader
    let playback = PreviewPlayback()
    private var visible = false
    private var preparedURL: URL?
    private var requestID = UUID()
    private var preparation: Task<Void, Never>?
    private(set) var preview: MetadataPreview?

    public init(reader: @escaping Reader = { url in
        try await BlockingWork.run { try MetadataPreview.read(url: url) }
    }) {
        self.reader = reader
        super.init(nibName: nil, bundle: nil)
    }

    public required init?(coder: NSCoder) {
        reader = { url in try await BlockingWork.run { try MetadataPreview.read(url: url) } }
        super.init(coder: coder)
    }

    public override init(nibName nibNameOrNil: NSNib.Name?, bundle nibBundleOrNil: Bundle?) {
        reader = { url in try await BlockingWork.run { try MetadataPreview.read(url: url) } }
        super.init(nibName: nibNameOrNil, bundle: nibBundleOrNil)
    }

    open override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 680, height: 600))
        preferredContentSize = NSSize(width: 680, height: 600)
    }

    // Quick Look darf unsichtbare Vorschauen vorladen. Nur die angezeigte
    // Datei darf Ton ausgeben, auch bei Wiederverwendung des Controllers.
    open override func viewDidAppear() {
        super.viewDidAppear()
        visible = true
        if let preparedURL, let stamp = preview?.stamp {
            playback.startAudio(at: preparedURL, expecting: stamp)
        }
    }

    open override func viewWillDisappear() {
        visible = false
        playback.stop()
        super.viewWillDisappear()
    }

    public func prepare(at url: URL, completionHandler handler: @escaping (Error?) -> Void) {
        playback.stop()
        preparedURL = nil
        preparation?.cancel()
        requestID = UUID()
        let request = requestID
        preview = nil
        view.subviews.forEach { $0.removeFromSuperview() }
        preparation = Task { @MainActor in
            defer { if requestID == request { preparation = nil } }
            do {
                let preview = try await reader(url)
                guard requestID == request, !Task.isCancelled else {
                    handler(CocoaError(.userCancelled))
                    return
                }
                self.preview = preview
                preparedURL = url
                let content = NSHostingView(rootView: VStack(spacing: 0) {
                    MetadataPreviewView(preview: preview, playback: playback, url: url)
                    AudioControls(playback: playback, chapters: preview.chapters)
                })
                content.sizingOptions = []
                content.translatesAutoresizingMaskIntoConstraints = false
                view.addSubview(content)
                NSLayoutConstraint.activate([
                    content.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                    content.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                    content.topAnchor.constraint(equalTo: view.topAnchor),
                    content.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                ])
                if visible, let stamp = preview.stamp { playback.startAudio(at: url, expecting: stamp) }
                handler(nil)
            } catch {
                handler(requestID == request && !Task.isCancelled ? error : CocoaError(.userCancelled))
            }
        }
    }
}
