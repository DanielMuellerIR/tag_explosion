import SwiftUI

/// Im Dienst und in Quick Look erreichen Tastendrücke das Vorschaufenster
/// selbst. Der nicht aktivierende Finder-Helfer verwendet seinen eigenen Tap.
struct AudioPreviewKeys: NSViewRepresentable {
    let playback: PreviewPlayback

    func makeNSView(context: Context) -> Receiver { Receiver() }
    func updateNSView(_ view: Receiver, context: Context) { view.playback = playback }
    static func dismantleNSView(_ view: Receiver, coordinator: ()) { view.detach() }

    final class Receiver: NSView {
        weak var playback: PreviewPlayback? {
            didSet { if playback !== oldValue { held.removeAll() } }
        }
        private var monitor: Any?
        private var held: [Int: Double] = [:]

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            detach()
            guard let window, window.canBecomeKey else { return }
            NotificationCenter.default.addObserver(self, selector: #selector(clearHeldKeys),
                name: NSWindow.didResignKeyNotification, object: window)
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
                guard let self else { return event }
                let code = Int(event.keyCode)
                let wasHeld = (event.type == .keyUp || !event.isARepeat) && self.held.removeValue(forKey: code) != nil
                guard let window = self.window, event.window === window,
                      !self.isHiddenOrHasHiddenAncestor, window.attachedSheet == nil,
                      (window.firstResponder as? NSTextView)?.isEditable != true else { return event }
                if event.type == .keyUp { return wasHeld ? nil : event }
                return self.consume(event) ? nil : event
            }
        }

        @objc private func clearHeldKeys() { held.removeAll() }

        deinit {
            MainActor.assumeIsolated { detach() }
        }

        func detach() {
            NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            held.removeAll()
        }

        private func consume(_ event: NSEvent) -> Bool {
            let code = Int(event.keyCode)
            guard let playback, playback.ready else { return false }
            let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
            if code == 40, flags.isEmpty {
                if !event.isARepeat { playback.togglePlayback() }
                return true
            }
            let offset = FinderMedia.jump(key: code, command: flags == .command, showing: .audio)
            if event.isARepeat, let original = held[code] {
                // Nach Loslassen von ⌘ darf der noch gehaltene Pfeil keine
                // Datei wechseln. Erst das Loslassen beendet den Tastendruck.
                if flags.isEmpty || flags == .command, offset == original {
                    playback.seek(original)
                }
                return true
            }
            guard flags.isEmpty || flags == .command, let offset else { return false }
            if !event.isARepeat {
                held[code] = offset
                playback.seek(offset)
            }
            return true
        }
    }
}
