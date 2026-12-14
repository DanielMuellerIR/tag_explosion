// Einstellungen für das mitgelieferte Kommandozeilenwerkzeug `tagx`.
import AppKit
import SwiftUI
import TagExplosionCore

struct CLISettingsSection: View {
    @AppStorage(CLIInstallation.autoInstallDisabledDefaultsKey) private var autoInstallDisabled = false
    @State private var status: CLIInstallation.Status = CLIInstallation.inspect()

    var body: some View {
        Section("Kommandozeile (tagx)") {
            Toggle(
                "CLI-Link automatisch beim Start einrichten",
                isOn: Binding(
                    get: { !autoInstallDisabled },
                    set: { autoInstallDisabled = !$0 }
                )
            )

            statusView

            if let command = directCommandPath {
                HStack {
                    Text(command)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .lineLimit(2)
                    Spacer()
                    Button("Kopieren") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(command, forType: .string)
                    }
                    .controlSize(.small)
                }
            }

            HStack {
                if canInstall {
                    Button("Installieren") {
                        autoInstallDisabled = false
                        status = CLIInstallation.ensureInstalled()
                    }
                }
                Button("Erneut prüfen") {
                    status = CLIInstallation.inspect()
                }
                if isInstalled {
                    Button("Entfernen") {
                        autoInstallDisabled = true
                        status = CLIInstallation.uninstall()
                    }
                }
            }
            .controlSize(.small)
        }
        .onAppear {
            status = CLIInstallation.inspect()
        }
    }

    @ViewBuilder
    private var statusView: some View {
        switch status {
        case .installed(let linkPath, _):
            Text("Installiert unter \(linkPath)")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .notInstalled(_, let preferredDirectory):
            Text("Nicht verlinkt. Empfohlener Zielordner: \(preferredDirectory)")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .conflict(let existingPath, _):
            Text("Konflikt: \(existingPath) gehört nicht zu Tag Explosion und wurde unverändert gelassen.")
                .font(.caption)
                .foregroundStyle(.orange)
        case .ineligible(let reason, _):
            Text(reason)
                .font(.caption)
                .foregroundStyle(.secondary)
        case .failed(let message, _):
            Text(message)
                .font(.caption)
                .foregroundStyle(.red)
        }
    }

    private var directCommandPath: String? {
        switch status {
        case .installed(_, let cli), .notInstalled(let cli, _), .conflict(_, let cli):
            return cli
        case .ineligible(_, let cli), .failed(_, let cli):
            return cli
        }
    }

    private var isInstalled: Bool {
        if case .installed = status { return true }
        return false
    }

    private var canInstall: Bool {
        switch status {
        case .notInstalled, .failed: return true
        default: return false
        }
    }
}
