import SwiftUI
import TagExplosionCore
import UniformTypeIdentifiers

struct MediaInfoSettingsSection: View {
    @AppStorage(MediaInfoReader.executablePathDefaultsKey) private var executablePath = ""
    @State private var draftPath = ""
    @State private var choosingFile = false
    @State private var error: String?

    var body: some View {
        Section("Externe Werkzeuge") {
            TextField("MediaInfo-Pfad", text: $draftPath, prompt: Text("Automatisch suchen"))
                .onSubmit { apply(draftPath) }
                .onChange(of: draftPath) { error = nil }
            Text("Vollständiger Pfad zur MediaInfo-Programmdatei. Ein leeres Feld aktiviert die automatische Suche.")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Button("Auswählen …") {
                    error = nil
                    choosingFile = true
                }
                Button("Übernehmen") { apply(draftPath) }
                    .disabled(draftPath == executablePath)
                Button("Zurücksetzen") { apply("") }
                    .disabled(draftPath.isEmpty && executablePath.isEmpty)
            }
            .controlSize(.small)
            if let error {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .onAppear {
            draftPath = executablePath
            error = nil
        }
        .onChange(of: executablePath) { oldValue, newValue in
            if draftPath == oldValue {
                draftPath = newValue
                error = nil
            }
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.item]) { result in
            switch result {
            case .success(let url): apply(url.path)
            case .failure(let failure): error = failure.localizedDescription
            }
        }
    }

    private func apply(_ path: String) {
        guard path.isEmpty || (try? MediaInfoReader.locateExecutable(configuredPath: path)) != nil else {
            error = String(localized: "Wählen Sie eine ausführbare MediaInfo-Programmdatei.")
            return
        }
        executablePath = path
        draftPath = path
        error = nil
    }
}
