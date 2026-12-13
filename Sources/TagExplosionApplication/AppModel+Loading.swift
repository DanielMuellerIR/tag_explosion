// Laden, Reihenfolge, Reservierungen und Fortschritt eines Fensters.
import Foundation
#if !os(Linux)
import Observation
#endif
import TagExplosionCore

#if !os(Linux)
@Observable
#endif
@MainActor
public final class FileLoadingState {
    public init() {}
    public var operationCount = 0
    public var generation = 0
    public var completed = 0
    public var total = 0
    // Jede Reservierung gehört zu der Generation, die sie angelegt hat.
    public var urls: [URL: Int] = [:]
}

extension AppModel {
    /// Laufende Leser dürfen fertig werden; weitere Starts und Übernahmen enden.
    public func cancelLoading() {
        loading.generation += 1
        loading.completed = 0
        loading.total = 0
    }

    // MARK: - Öffnen

    /// Lädt Dateien/Ordner (rekursiv), liest Tags im Hintergrund.
    public func open(urls: [URL]) async {
        // Nicht über Task.detached: Das Lesen wartet auf TagLib, exiftool und
        // mediainfo und belegt so lange einen Executor-Thread. Der Fächer unten
        // startet acht Leser gleichzeitig und liefe sonst nur so breit wie die
        // Maschine Kerne hat.
        await openDetected(urls: urls) { file in
            try await BlockingWork.run {
                try AppFileIO.readDetected(url: file.url, format: file.format, expecting: file.stamp)
            }
        }
    }

    /// Testbarer Öffnen-Pfad. Der Leser wird nur für die eigentliche Datei-IO
    /// ausgetauscht; Auswahl, Reservierung und Ergebnisreihenfolge bleiben
    /// derselbe Produktionscode. Der Leser liefert Inhalt UND den dazu
    /// konsistenten Stempel (Tests dürfen nil geben — dann entfällt die
    /// Konfliktprüfung für diesen Eintrag).
    public func open(urls: [URL],
              read: @escaping @Sendable (URL, MediaKind) async throws -> (LoadedData, FileStamp?)) async {
        await openDetected(urls: urls) { file in
            let (loaded, stamp) = try await read(file.url, file.format.kind)
            return (loaded, stamp, file.format)
        }
    }

    private func openDetected(urls: [URL],
                read: @escaping @Sendable (DetectedFile) async throws -> (LoadedData, FileStamp?, DetectedFormat)) async {
        if loading.operationCount == 0 { loading.completed = 0; loading.total = 0 }
        let generation = loading.generation
        loading.operationCount += 1
        defer { loading.operationCount -= 1 }

        // Verzeichnisse expandieren und auf Medien-Endungen filtern (Hintergrund).
        let candidates = await Task.detached(priority: .userInitiated) {
            MediaFormats.expandDetectedFiles(urls)
        }.value

        guard generation == loading.generation, !Task.isCancelled else { return }

        // Bereits geladene UND gerade ladende Dateien in einem MainActor-Schritt
        // vergleichen und reservieren. Zwischen Prüfung und Eintragen kann kein
        // zweiter `open`-Aufruf dazwischenfunken.
        let existing = Set(entries.map { MediaFormats.canonicalFileURL($0.url) })
        let newFiles = candidates.files.filter { file in
            let url = file.url
            guard !existing.contains(url), loading.urls[url] != generation else { return false }
            loading.urls[url] = generation
            return true
        }
        let unavailable = candidates.unavailable.map(\.lastPathComponent)
        defer {
            // Ein abgebrochener Leser darf inzwischen erneuerte Reservierungen
            // nicht freigeben, während deren neuer Auftrag noch läuft.
            for file in newFiles where loading.urls[file.url] == generation {
                loading.urls.removeValue(forKey: file.url)
            }
        }

        loading.total += newFiles.count
        var failures: [String] = []
        var settled = Set<Int>()
        var selectionCursor = 0
        // Jeder Abschluss ist ein kleines Paket. Bereits sichtbare Einträge
        // bleiben dieselben Objekte, damit Bearbeitungspuffer erhalten bleiben.
        let positions = Dictionary(uniqueKeysWithValues: newFiles.enumerated().map { ($1.url, $0) })
        await withTaskGroup(of: (Int, Result<(LoadedData, FileStamp?, DetectedFormat), Error>).self) { group in
            var next = 0
            @MainActor func addNext() {
                guard next < newFiles.count, generation == loading.generation, !Task.isCancelled else { return }
                let index = next
                let file = newFiles[index]
                next += 1
                group.addTask {
                    do { return (index, .success(try await read(file))) }
                    catch { return (index, .failure(error)) }
                }
            }
            for _ in 0..<min(8, newFiles.count) { addNext() }
            for await (index, result) in group {
                guard generation == loading.generation, !Task.isCancelled else {
                    group.cancelAll()
                    continue
                }
                loading.completed += 1
                let file = newFiles[index]
                let url = file.url
                switch result {
                case .success(let (loaded, stamp, format)):
                    let entry = FileEntry(url: url, loaded: loaded, stamp: stamp, format: format)
                    let insertion = entries.firstIndex { (positions[$0.url] ?? -1) > index } ?? entries.endIndex
                    entries.insert(entry, at: insertion)

                case .failure: failures.append(url.lastPathComponent)
                }
                settled.insert(index)
                // Automatische Auswahl erst am ersten lesbaren Eingabepfad.
                // Eine zwischenzeitliche Benutzerauswahl hat Vorrang.
                while selection.isEmpty, settled.contains(selectionCursor) {
                    let candidate = newFiles[selectionCursor].url
                    if entries.contains(where: { $0.url == candidate }) { selection = [candidate] }
                    selectionCursor += 1
                }
                addNext()
            }
        }
        if generation == loading.generation, !Task.isCancelled {
            var messages: [String] = []
            if !unavailable.isEmpty {
                messages.append(String(localized: "Datei ist nicht lokal verfügbar")
                    + "\n" + unavailable.joined(separator: "\n"))
            }
            if !failures.isEmpty {
                messages.append(String(localized: "Nicht lesbar (Format unbekannt?):")
                    + "\n" + failures.joined(separator: "\n"))
            }
            if !messages.isEmpty { alertMessage = messages.joined(separator: "\n\n") }
        }
    }

}
