import ServiceManagement
import SwiftUI
import TagExplosionPreviewSupport

struct FinderSettings: View {
    private let service = SMAppService.loginItem(identifier: FinderMedia.helperID)
    @State private var status = SMAppService.Status.notRegistered
    @State private var helperStatus: String?
    @State private var error: String?

    private var registered: Bool { status == .enabled || status == .requiresApproval }

    var body: some View {
        Section("Finder") {
            Toggle("Leertaste für Audio und Video übernehmen", isOn: Binding(
                get: { registered }, set: change))
            Text("Der Helfer startet bei der Anmeldung und benötigt Zugriff auf die Bedienungshilfen. Er prüft die Auswahl im Finder und speichert keine Tasteneingaben.")
                .font(.caption).foregroundStyle(.secondary)
            if status == .requiresApproval {
                Button("Anmeldeobjekte öffnen …") { SMAppService.openSystemSettingsLoginItems() }
            } else if status == .enabled {
                if helperStatus == "ready" {
                    Label("Finder-Vorschau aktiv", systemImage: "checkmark.circle")
                } else if helperStatus == "permission" {
                    Text("Erlauben Sie „Tag Explosion Finder“ den Zugriff unter Datenschutz & Sicherheit → Bedienungshilfen.")
                    Button("Bedienungshilfen öffnen …") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                } else {
                    Text("Warte auf den Finder-Helfer …")
                }
            }
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
        }
        .task {
            while !Task.isCancelled {
                refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func change(_ enabled: Bool) {
        error = nil
        do {
            if enabled { try service.register() } else { try service.unregister() }
        } catch { self.error = error.localizedDescription }
        refresh()
    }

    private func refresh() {
        status = service.status
        let details = UserDefaults(suiteName: FinderMedia.helperID)?.dictionary(forKey: "finderStatus")
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: FinderMedia.helperID)
        helperStatus = running.contains { $0.processIdentifier == details?["pid"] as? pid_t }
            ? details?["status"] as? String : nil
    }
}
