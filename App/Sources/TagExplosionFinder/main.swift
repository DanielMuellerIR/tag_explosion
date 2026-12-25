import AppKit
import TagExplosionPreviewSupport

@MainActor
final class FinderHelper: NSObject, NSApplicationDelegate {
    private var keys: FinderKeys?
    private var panel: FinderPanel?
    private var previousStatus = ""
    private var monitor: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(focusChanged), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        monitor = Task {
            while !Task.isCancelled {
                refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    // Auch bei blockiertem Dateisystem darf der Ton nicht weiterlaufen.
    @objc private func focusChanged(_ note: Notification) {
        if let keys, panel?.current != nil,
           NSWorkspace.shared.frontmostApplication?.processIdentifier != keys.selection.pid {
            panel?.close()
        }
    }

    private func refresh() {
        guard AXIsProcessTrusted() else {
            stop()
            publish("permission")
            #if !DEBUG
            // Einmalig beim ersten Start. Bei abgelehnter Freigabe bleiben
            // weitere Anmeldungen still. Die Einstellungen bieten den Link an.
            if !UserDefaults.standard.bool(forKey: "accessibilityRequested") {
                UserDefaults.standard.set(true, forKey: "accessibilityRequested")
                _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            }
            #endif
            return
        }
        guard let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first else {
            stop()
            publish("waiting")
            return
        }
        if let keys, keys.selection.pid == finder.processIdentifier, !keys.state.withLock({ $0.stopped }) {
            publish(keys.state.withLock { $0.listening } ? "ready" : "waiting")
            return
        }
        stop()
        let pid = finder.processIdentifier
        let input = FinderKeys(pid: pid) { [weak self] action in
            guard let self, let keys, keys.selection.pid == pid,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
            if panel == nil { panel = FinderPanel(keys: keys) }
            panel?.handle(action)
        }
        keys = input
        input.start()
        publish("waiting")
    }

    private func stop() {
        keys?.state.withLock { $0.stopped = true }
        panel?.close()
        panel = nil
        keys = nil
    }

    private func publish(_ status: String) {
        guard previousStatus != status else { return }
        previousStatus = status
        UserDefaults.standard.set(["pid": ProcessInfo.processInfo.processIdentifier, "status": status],
                                  forKey: "finderStatus")
    }
}

let app = NSApplication.shared
let helper = FinderHelper()
app.delegate = helper
app.run()
