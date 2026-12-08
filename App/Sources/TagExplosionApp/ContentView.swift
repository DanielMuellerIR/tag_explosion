// Hauptfenster: Sidebar mit Dateiliste, rechts der Editor.
import SwiftUI
import TagExplosionApplication
import TagExplosionCore
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(AppModel.self) private var model
    /// Seitenleiste: Grundeinstellung nach Anzahl der Dateien (siehe
    /// `SidebarRule`). Wer sie von Hand ein- oder ausblendet, behält das —
    /// bis sich die Anzahl der geöffneten Dateien wieder ändert.
    @State private var columnVisibility = SidebarRule.visibility(fileCount: 0)
    @State private var inspectorURL: URL?

    var body: some View {
        @Bindable var model = model
        let selected = model.selectedEntries
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebar
                .navigationSplitViewColumnWidth(min: 220, ideal: 280)
        } detail: {
            if selected.count == 1, let entry = selected.first {
                VStack(spacing: 0) {
                    if entry.detectedFormat.hasExtensionMismatch {
                        Label("Schreibgeschützt: Die Dateiendung fehlt oder passt nicht zum Inhalt.",
                              systemImage: "lock.fill")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                    }
                    if entry.kind == .inspector {
                        InspectorView(entry: entry).id(entry.url)
                    } else {
                        ZStack {
                            editor(for: entry)
                                .opacity(inspectorURL == entry.url ? 0 : 1)
                                .allowsHitTesting(inspectorURL != entry.url)
                                .accessibilityHidden(inspectorURL == entry.url)
                            if inspectorURL == entry.url { InspectorView(entry: entry) }
                        }
                        .id(entry.url)
                    }
                }
            } else if selected.count > 1 {
                if selected.contains(where: { $0.detectedFormat.hasExtensionMismatch }) {
                    ContentUnavailableView(
                        "Dateien einzeln auswählen",
                        systemImage: "lock",
                        description: Text("Die Auswahl enthält schreibgeschützte Dateien."))
                } else {
                    batchEditor(for: selected)
                }
            } else {
                DropPlaceholder()
            }
        }
        .navigationTitle(chrome.title)
        .navigationSubtitle(chrome.subtitle)
        .onChange(of: model.selection) { _, _ in inspectorURL = nil }
        .onChange(of: model.entries.count) { _, count in
            columnVisibility = SidebarRule.visibility(fileCount: count)
        }
        // Die Brücke trägt Fenster und Modell zusammen: Schließen-Rückfrage,
        // Anmeldung bei WindowSessions und die vertretene Datei (Datei-Icon
        // plus Pfadmenü bei Command-Klick auf den Fenstertitel).
        .background(WindowBridge(model: model, documentURL: chrome.documentURL)
            .frame(width: 0, height: 0))
        // Drop überall im Fenster: Dateien/Ordner laden
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            handleDrop(providers)
        }
        .toolbar {
            ToolbarItemGroup {
                Button {
                    model.presentOpenPanel()
                } label: {
                    Label("Öffnen", systemImage: "folder")
                }
                .help("Dateien oder Ordner öffnen (⌘O)")

                if let entry = model.selectedEntry, entry.kind != .inspector {
                    Button {
                        inspectorURL = inspectorURL == entry.url ? nil : entry.url
                    } label: {
                        Label(inspectorURL == entry.url ? LocalizedStringKey("Editor") : "Inspektor",
                              systemImage: inspectorURL == entry.url ? "pencil" : "doc.text.magnifyingglass")
                    }
                    .accessibilityIdentifier("inspector.toggle")
                }

                Button {
                    Task { await model.saveSelected() }
                } label: {
                    Label(model.selectionNeedsSaveReadBack ? LocalizedStringKey("Neu einlesen") : "Speichern",
                          systemImage: model.selectionNeedsSaveReadBack ? "arrow.clockwise" : "checkmark.circle.fill")
                }
                .disabled(inspectorURL != nil || (!model.selectionIsDirty && !model.selectionNeedsSaveReadBack) || model.selectionIsSaving
                          || model.isDestructiveActionLocked)
                .help(model.selectionNeedsSaveReadBack ? Text("Gespeicherten Stand neu einlesen (⌘S)")
                      : Text("Änderungen der Auswahl speichern (⌘S)"))

                if model.entries.lazy.filter(\.isDirty).prefix(2).count == 2 {
                    Button {
                        Task { await model.saveAll() }
                    } label: {
                        Label("Alle speichern", systemImage: "checkmark.circle.badge.questionmark")
                    }
                    .disabled(model.hasSavingEntries || model.isDestructiveActionLocked)
                    .help("Alle geänderten Dateien speichern (⌥⌘S)")
                }

                if !model.batchResults.isEmpty {
                    Button("Speicherergebnisse") { model.showBatchResults = true }
                }
                // Konsistenzprüfung über alle geladenen Dateien (nur lesend).
                Button {
                    model.libraryCheckTargets = model.entries
                } label: {
                    Label("Prüfen", systemImage: "checkmark.seal")
                }
                .disabled(model.entries.isEmpty)
                .help("Alle geladenen Dateien auf Konsistenz prüfen")
            }
        }
        .sheet(isPresented: .init(
            get: { model.libraryCheckTargets != nil },
            set: { if !$0 { model.libraryCheckTargets = nil } }
        )) {
            LibraryCheckSheet(entries: model.libraryCheckTargets ?? [])
        }
        .sheet(isPresented: $model.showBatchResults) {
            BatchSaveResultsView()
        }
        .onChange(of: model.pendingStaleWrite) { _, pending in
            if pending != nil { model.showBatchResults = false }
        }
        // Während der tatsächlichen Entscheidung darf kein Editor-Puffer noch
        // eine weitere Eingabe annehmen. Der Dialog selbst bleibt außerhalb
        // dieses Modifiers bedienbar.
        .disabled(model.isEditorInteractionLocked)
        .overlay {
            if model.isResolvingConflict {
                ProgressView("Speichere Änderungen …")
                    .padding(20)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .modifier(ApplicationDialogs())
        // Startangebot: fehlende Brew-Werkzeuge (mediainfo, exiftool) erkennen
        // und auf Wunsch installieren; Details in BrewToolInstallOffer.swift.
        .modifier(BrewToolInstallOffer())
    }

    /// Titel, Untertitel und vertretene Datei — die Regeln stehen in
    /// `WindowChrome` und sind dort ohne Fenster geprüft.
    @ViewBuilder
    private func editor(for entry: FileEntry) -> some View {
        switch entry.kind {
        case .audio:
            EditorView(entry: entry)
        case .image:
            ImageEditorView(entry: entry)
        case .ebook:
            EbookEditorView(entry: entry)
        case .invoice:
            InvoiceView(entry: entry)
        case .document:
            DocumentEditorView(entry: entry)
        case .sidecar:
            SidecarEditorView(entry: entry)
        case .playlist:
            PlaylistEditorView(entry: entry)
        case .inspector:
            InspectorView(entry: entry)
        }
    }

    @ViewBuilder
    private func batchEditor(for selected: [FileEntry]) -> some View {
        if selected.allSatisfy({ $0.kind == .audio }) {
            BatchEditorView(entries: selected)
                .id(model.selection)
        } else if selected.allSatisfy({ $0.kind == .image }) {
            ImageBatchEditorView(entries: selected)
                .id(model.selection)
        } else if selected.allSatisfy({ $0.kind == .ebook }) {
            EbookBatchEditorView(entries: selected)
                .id(model.selection)
        } else if selected.allSatisfy({ $0.kind == .document }) {
            DocumentBatchEditorView(entries: selected)
                .id(model.selection)
        } else if selected.allSatisfy({ $0.kind == .sidecar }) {
            // NFO und Untertitel haben keine Stapelbearbeitung.
            ContentUnavailableView(
                "Sidecars einzeln auswählen",
                systemImage: "doc.badge.gearshape",
                description: Text("NFO- und Untertiteldateien werden einzeln bearbeitet.")
            )
        } else if selected.allSatisfy({ $0.kind == .invoice }) {
            // Rechnungen sind reine Anzeige — eine Stapelbearbeitung
            // gibt es nicht, also einzeln auswählen.
            ContentUnavailableView(
                "E-Rechnungen einzeln auswählen",
                systemImage: "doc.text.magnifyingglass",
                description: Text("E-Rechnungen werden nur angezeigt und einzeln geöffnet.")
            )
        } else if selected.allSatisfy({ $0.kind == .playlist }) {
            // Jede Playlist hat ihre eigene Eintragsliste — eine
            // Stapelbearbeitung über mehrere Listen ergibt keinen Sinn.
            ContentUnavailableView(
                "Playlists einzeln auswählen",
                systemImage: "music.note.list",
                description: Text("Playlists und Cue-Sheets werden einzeln bearbeitet.")
            )
        } else {
            ContentUnavailableView(
                "Gemischte Auswahl",
                systemImage: "rectangle.on.rectangle.slash",
                description: Text("Wählen Sie eine Datei aus. Audio, Bilder, E-Books und Dokumente lassen sich auch je Typ gemeinsam bearbeiten.")
            )
        }
    }

    private var chrome: WindowChrome {
        WindowChrome.make(
            selected: model.selectedEntries.map(\.chromeEntry),
            totalCount: model.entries.count)
    }

    @ViewBuilder
    private var sidebar: some View {
        @Bindable var model = model
        List(selection: $model.visibleSelection) {
            ForEach(model.visibleEntries) { entry in
                FileRow(entry: entry)
                    .tag(entry.url)
                    .contextMenu {
                        Button("Aus Liste entfernen") {
                            Task { await model.remove(urls: [entry.url]) }
                        }
                        Button("Im Finder zeigen") {
                            NSWorkspace.shared.activateFileViewerSelecting([entry.url])
                        }
                    }
            }
        }
        .overlay {
            if model.entries.isEmpty && !model.isLoading {
                ContentUnavailableView(
                    "Keine Dateien",
                    systemImage: "music.note.list",
                    description: Text("Mediendateien hierher ziehen\noder mit ⌘O öffnen")
                )
            }

        }
        .safeAreaInset(edge: .top) { FileListControls() }
        .safeAreaInset(edge: .bottom) {
            if model.isBatchSaving {
                HStack {
                    ProgressView(value: Double(model.batchCompletedCount), total: Double(max(1, model.batchResults.count)))
                    Text("\(model.batchCompletedCount) / \(model.batchResults.count)").monospacedDigit()
                    Button("Abbrechen") { model.cancelBatchSave() }
                }.padding().background(.regularMaterial)
            }

            if model.isLoading {
                HStack {
                    ProgressView(value: Double(model.loadingCompleted), total: Double(max(1, model.loadingTotal)))
                    Text("\(model.loadingCompleted) / \(model.loadingTotal)")
                        .monospacedDigit()
                    Button("Abbrechen") { model.cancelLoading() }
                }.padding().background(.regularMaterial)
            }
        }

    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        let collector = URLCollector(count: providers.count)
        let group = DispatchGroup()
        for (index, provider) in providers.enumerated() {
            group.enter()
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                if let url { collector.set(url, at: index) }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            Task { await model.open(urls: collector.snapshot()) }
        }
        return !providers.isEmpty
    }
}

/// Thread-sicherer URL-Sammler für die NSItemProvider-Callbacks
/// (die auf beliebigen Queues eintreffen).
final class URLCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL?]

    init(count: Int) {
        urls = Array(repeating: nil, count: count)
    }

    /// Jeder Provider behält seinen Platz; fehlgeschlagene Antworten bleiben nil.
    func set(_ url: URL, at index: Int) {
        lock.lock()
        urls[index] = url
        lock.unlock()
    }

    func snapshot() -> [URL] {
        lock.lock()
        defer { lock.unlock() }
        return urls.compactMap { $0 }
    }
}

/// Eine Zeile in der Dateiliste: Titel, Untertitel, Dirty-Punkt.
struct FileRow: View {
    let entry: FileEntry

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.displayTitle)
                    .lineLimit(1)
                Text(entry.displaySubtitle.isEmpty ? entry.url.lastPathComponent : entry.displaySubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if entry.isSaving {
                ProgressView()
                    .controlSize(.small)
                    .help("Speichert …")
            }
            if entry.isDirty {
                Circle()
                    .fill(.orange)
                    .frame(width: 8, height: 8)
                    .help("Ungespeicherte Änderungen")
            }
        }
        .padding(.vertical, 2)
    }
}

/// Platzhalter, solange nichts ausgewählt/geladen ist: erklärt, welche
/// Medientypen die App annimmt, und listet alle unterstützten Formate auf.
struct DropPlaceholder: View {
    // Anzeige-Gruppen aus den echten Endungs-Sets abgeleitet, damit die Liste
    // nicht von der tatsächlichen Unterstützung wegdriften kann. Einzige
    // Kosmetik: mp4 zeigen wir bei Video (dort erwarten es Nutzer), technisch
    // läuft es über denselben TagLib-Weg wie Audio (siehe MediaKind).
    private static let audioDisplay = audioExtensions.subtracting(["mp4"]).sorted()
    private static let imageDisplay = imageExtensions.sorted()
    /// Sidecars (nfo, srt, vtt) stehen bei Video, wo sie hingehören.
    private static let videoDisplay = videoExtensions.union(["mp4"]).union(MediaFormats.sidecar).sorted()
    private static let ebookDisplay = ebookExtensions.sorted()
    private static let documentDisplay = documentExtensions.sorted()
    private static let playlistDisplay = playlistExtensions.sorted()
    /// pdf zusätzlich zeigen: ZUGFeRD-/Factur-X-Rechnungen stecken in PDFs
    /// (geöffnet werden sie über die E-Book-Schiene, der Rechnungsteil
    /// erscheint dort als eigener Tab).
    private static let invoiceDisplay = MediaFormats.invoice.union(["pdf"]).sorted()
    /// Hinweis auf die nur-mit-Calibre-Formate, falls Calibre fehlt.
    private static let ebookTagFormats: LocalizedStringKey = EbookTool.calibreAvailable
        ? "EPUB-OPF · PDF Info/XMP · Calibre (mobi/azw3/fb2)"
        : "EPUB-OPF · PDF Info/XMP (mobi/azw3/fb2 mit Calibre)"

    var body: some View {
        VStack(spacing: 28) {
            Image(systemName: "tag.circle")
                .font(.system(size: 56))
                .foregroundStyle(.tertiary)

            VStack(spacing: 8) {
                Text("Tag Explosion")
                    .font(.title2.bold())
                Text("Audio-, Bild-, Video-, E-Book-, Dokument-, Playlist- und E-Rechnungs-Dateien oder Ordner hierher ziehen,\num Metadaten anzuzeigen und zu bearbeiten.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            }

            HStack(alignment: .top, spacing: 30) {
                FormatColumn(title: "Audio", systemImage: "music.note",
                             formats: Self.audioDisplay,
                             tagFormats: "ID3v1/v2 · MP4-Atome · Vorbis Comments · APEv2 · ASF · RIFF-Info · Matroska-Tags · Tracker-Titel (au nur Anzeige)")
                FormatColumn(title: "Bilder", systemImage: "photo",
                             formats: Self.imageDisplay,
                             tagFormats: "EXIF · IPTC · XMP (MWG-harmonisiert)")
                FormatColumn(title: "Video", systemImage: "film",
                             formats: Self.videoDisplay,
                             tagFormats: "MP4-Atome · Matroska-Tags (mov/avi/ogv nur Anzeige) · Kodi/Jellyfin-NFO · Untertitel srt/vtt")
                FormatColumn(title: "E-Books", systemImage: "book",
                             formats: Self.ebookDisplay,
                             tagFormats: Self.ebookTagFormats)
                FormatColumn(title: "Dokumente", systemImage: "doc.richtext",
                             formats: Self.documentDisplay,
                             tagFormats: "OOXML core.xml · ODF meta.xml · ComicInfo.xml · YAML-Frontmatter")
                FormatColumn(title: "Playlists", systemImage: "music.note.list",
                             formats: Self.playlistDisplay,
                             tagFormats: "Cue-Sheet · Extended M3U · PLS · XSPF (Beschriftung editierbar)")
                FormatColumn(title: "E-Rechnungen", systemImage: "doc.text.magnifyingglass",
                             formats: Self.invoiceDisplay,
                             tagFormats: "ZUGFeRD · Factur-X · XRechnung · Peppol (CII + UBL, nur Anzeige)")
            }
        }
        .padding(32)
    }
}

/// Eine Spalte der Formatübersicht: Medientyp-Überschrift, alle Datei-Endungen
/// und die unterstützten Tag-Formate.
private struct FormatColumn: View {
    let title: LocalizedStringKey
    let systemImage: String
    let formats: [String]
    let tagFormats: LocalizedStringKey

    var body: some View {
        VStack(spacing: 8) {
            Label(title, systemImage: systemImage)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(formats.joined(separator: " · "))
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 240)
            Text(tagFormats)
                .font(.footnote)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 240)
        }
    }
}
