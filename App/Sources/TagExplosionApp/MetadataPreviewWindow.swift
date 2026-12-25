import AppKit
import SwiftUI
import TagExplosionCore
import TagExplosionPreviewSupport

/// Die Leertaste kann den Systemplayer öffnen. Dieser Finder-Dienst zeigt
/// dieselbe Metadatenansicht unabhängig von der Wahl des Quick-Look-Hosts.
@MainActor
final class MetadataPreviewWindow: NSWindow {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 680, height: 660),
                   styleMask: [.titled, .closable, .resizable, .miniaturizable],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isRestorable = false
        contentMinSize = NSSize(width: 440, height: 320)
        title = String(localized: "Metadatenvorschau")
        center()
    }

    func show(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        contentView = NSHostingView(rootView: PreviewSelection(urls: urls))
        makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    override func cancelOperation(_ sender: Any?) { performClose(sender) }

    override func close() {
        // Das Fenster bleibt für den nächsten Aufruf erhalten. Der Austausch
        // beendet SwiftUI-Aufträge und gibt den letzten Dateiinhalt frei.
        contentView = nil
        super.close()
    }
}

private struct PreviewSelection: View {
    let urls: [URL]
    @State private var index = 0

    var body: some View {
        VStack(spacing: 0) {
            if urls.count > 1 {
                HStack {
                    Button { index -= 1 } label: { Label("Zurück", systemImage: "chevron.left") }
                        .disabled(index == 0).keyboardShortcut(.upArrow, modifiers: [])
                    Text("\(index + 1) / \(urls.count)").monospacedDigit()
                    Button { index += 1 } label: { Label("Weiter", systemImage: "chevron.right") }
                        .disabled(index == urls.count - 1).keyboardShortcut(.downArrow, modifiers: [])
                    Text(urls[index].lastPathComponent).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }.labelStyle(.iconOnly).padding(10)
                Divider()
            }
            PreviewPage(url: urls[index]).id(index)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
