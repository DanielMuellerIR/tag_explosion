// Sicherungs-Journal: Welche Papierkorb-Kopie gehört zu welcher Originaldatei?
//
// Warum ein Journal? `TrashBackup` legt pro Sitzung und Datenträger EINEN
// Ordner im Papierkorb an und kopiert die Sicherungen direkt hinein
// (Unterordner = Name des Quellordners, Dubletten als "Name (2).ext"). Der
// exakte Ablageort ist nur im Moment der Sicherung bekannt: Der Papierkorb
// liegt je Datenträger woanders (`~/.Trash`, `/Volumes/X/.Trashes/<uid>`),
// gleichnamige Quellordner verschiedener Pfade teilen sich einen Unterordner-
// namen, und die Kopie trägt weder Zeitstempel noch Herkunftspfad im Namen.
// Vom Original zurück auf seine Sicherungen zu schließen, wäre deshalb Raten.
// Das Journal hält pro Sicherung fest: Originalpfad, Sicherungspfad, Zeit,
// Größe, Prüfsumme und Auslöser.
//
// Das Journal ist nur ein Index. Die Wahrheit sind die Kopien im Papierkorb:
// Ein Eintrag, dessen Kopie nicht mehr existiert (Papierkorb geleert), gilt
// als verfallen und wird beim Lesen ausgefiltert. Umgekehrt löscht das
// Journal NIE etwas aus dem Papierkorb.
import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif os(Windows)
import WinSDK
#endif

/// Ein Eintrag im Sicherungs-Journal: eine Kopie im Papierkorb samt Herkunft.
public struct BackupJournalEntry: Codable, Sendable, Equatable, Identifiable {
    /// Eindeutige Kennung (UUID); stabil über Journal-Umbauten hinweg.
    public var id: String
    /// Kanonischer Pfad der Originaldatei (Symlinks aufgelöst).
    public var originalPath: String
    /// Pfad der Kopie im Papierkorb.
    public var backupPath: String
    /// Zeitpunkt der Sicherung.
    public var date: Date
    /// Größe der Kopie in Bytes.
    public var size: Int64
    /// SHA-256 der Kopie (hex, Kleinbuchstaben). nil, wenn die Datei größer als
    /// `BackupJournal.checksumSizeLimit` ist oder keine Hash-Bibliothek
    /// verfügbar war — dann prüft ein Restore nur die Größe.
    public var sha256: String?
    /// Auslöser der Sicherung (siehe `BackupReason`), frei erweiterbar.
    public var reason: String

    public init(id: String = UUID().uuidString, originalPath: String, backupPath: String,
                date: Date, size: Int64, sha256: String?, reason: String) {
        self.id = id
        self.originalPath = originalPath
        self.backupPath = backupPath
        self.date = date
        self.size = size
        self.sha256 = sha256
        self.reason = reason
    }

    /// Existiert die Kopie noch im Papierkorb? Sonst ist der Eintrag verfallen.
    public var backupExists: Bool {
        FileManager.default.fileExists(atPath: backupPath)
    }
}

/// Übliche Auslöser einer Sicherung. Bewusst Strings statt Enum: App und CLI
/// dürfen eigene Werte anfügen, ohne dass alte Journale unlesbar werden.
public enum BackupReason {
    /// Allgemeines Speichern (Standard, wenn der Aufrufer nichts angibt).
    public static let save = "save"
    public static let tags = "tags"
    public static let cover = "cover"
    public static let chapters = "chapters"
    public static let layers = "layers"
    public static let `import` = "import"
    /// Nur für alte Journale: Umbenennen legt keine Sicherung an, sondern
    /// zieht den vorhandenen Journaleintrag über `BackupJournal.relocate` auf
    /// den neuen Pfad um. Der Wert bleibt, damit die Historie ihn weiterhin
    /// übersetzt, wenn er in einem älteren Journal steht.
    public static let rename = "rename"
    public static let sidecar = "sidecar"
    public static let playlist = "playlist"
    /// Sicherung des Standes VOR einem Zurückspielen aus der Historie —
    /// so bleibt auch ein Undo selbst rückgängig machbar.
    public static let restore = "restore"
}

/// Das Journal wird von App und CLI unter einer Dateisperre gemeinsam
/// verwendet. Windows nutzt einen nach Originalpfad indexierten Speicher,
/// auf den anderen Plattformen wird die begrenzte JSON-Datei atomar ersetzt.
public final class BackupJournal: @unchecked Sendable {

    /// Das Journal am Standardort — App und CLI teilen es sich.
    public static let standard = BackupJournal(url: defaultURL)

    /// Grenze für Papierkorb-Verweise bzw. die Versionsanzeige je Datei unter Windows.
    public static let defaultMaxEntries = 5000

    /// Oberhalb dieser Größe wird keine Prüfsumme berechnet (das Hashen einer
    /// mehrere Gigabyte großen Videodatei würde jedes Speichern spürbar
    /// bremsen). Ein Restore prüft dann nur die Größe der Kopie.
    public static let checksumSizeLimit: Int64 = 512 * 1024 * 1024

    /// Dateiformat-Version des Journals.
    static let formatVersion = 1

    /// Speicherort der JSON-Datei. Windows übernimmt Altbestände von diesem Pfad.
    public let url: URL
    /// Obergrenze dieses Journals (Tests setzen sie klein).
    public let maxEntries: Int

    private let lock = NSLock()

    public init(url: URL, maxEntries: Int = BackupJournal.defaultMaxEntries) {
        self.url = url
        self.maxEntries = maxEntries
    }

    /// Standardort: `TAGX_BACKUP_JOURNAL` (Umgebung, für Skripte und Tests),
    /// sonst unter macOS `~/Library/Application Support/TagExplosion/`, unter
    /// Linux das XDG-Datenverzeichnis (`$XDG_DATA_HOME` bzw. `~/.local/share`).
    public static var defaultURL: URL {
        let environment = ProcessInfo.processInfo.environment
        if let override = environment["TAGX_BACKUP_JOURNAL"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        return defaultDirectory.appendingPathComponent("backup-journal.json")
    }

    private static var defaultDirectory: URL {
        #if os(macOS)
        let fileManager = FileManager.default
        if let support = try? fileManager.url(for: .applicationSupportDirectory,
                                              in: .userDomainMask,
                                              appropriateFor: nil, create: false) {
            return support.appendingPathComponent("TagExplosion", isDirectory: true)
        }
        let base = XDGTrash.defaultDataHome(environment: ProcessInfo.processInfo.environment)
        return base.appendingPathComponent("TagExplosion", isDirectory: true)
        #elseif os(Windows)
        return WindowsPlatform.localAppDataDirectory()
        #else
        let base = XDGTrash.defaultDataHome(environment: ProcessInfo.processInfo.environment)
        return base.appendingPathComponent("TagExplosion", isDirectory: true)
        #endif
    }

    static func comparablePath(_ path: String) -> String {
        FilePathComparison.canonicalPathKey(path)
    }

    // MARK: - Lesen

    /// Alle Einträge, deren Kopie noch existiert — chronologisch, älteste zuerst.
    /// Verfallene Einträge bleiben in der Datei stehen, bis `prune` sie
    /// entfernt; nur die Anzeige filtert sie.
    public func liveEntries() -> [BackupJournalEntry] {
        rawEntries().filter(\.backupExists)
    }

    /// Alle Einträge ohne Existenzprüfung (für Tests und `prune`).
    public func rawEntries() -> [BackupJournalEntry] {
        lock.withLock {
            (try? withFileLock {
                #if os(Windows)
                try indexedJournal().entries(decode: Self.decodeEntry)
                #else
                try readUnlocked()
                #endif
            }) ?? []
        }
    }

    func entries(for paths: Set<String>) -> [BackupJournalEntry] {
        #if os(Windows)
        return lock.withLock {
            (try? withFileLock { try indexedJournal().entries(for: paths, decode: Self.decodeEntry) }) ?? []
        }
        #else
        return rawEntries().filter { paths.contains(Self.comparablePath($0.originalPath)) }
        #endif
    }

    // MARK: - Schreiben

    /// Windows braucht auch ältere Verweise zur Bereinigung des eigenen Speichers.
    public func append(_ entry: BackupJournalEntry) throws {
        #if os(Windows)
        try appendWindows(entry, onNotRecorded: {})
        #else
        try lock.withLock {
            try withFileLock {
                var entries = try readUnlocked()
                entries.append(entry)
                if entries.count > maxEntries {
                    entries.removeFirst(entries.count - maxEntries)
                }
                try writeUnlocked(entries)
            }
        }
        #endif
    }

    /// Bequemer Weg für `TrashBackup`: Prüfsumme der Kopie berechnen und
    /// den Eintrag anlegen. Die Kopie ist zu diesem Zeitpunkt byte-gleich mit
    /// dem Original, gehasht wird aber die Kopie — sie ist es, die später
    /// zurückgespielt wird.
    @discardableResult
    public func record(original: URL, backup: URL, size: Int64, reason: String,
                       date: Date = Date()) throws -> BackupJournalEntry {
        let entry = try Self.makeEntry(original: original, backup: backup, size: size, reason: reason, date: date)
        try append(entry)
        return entry
    }

    private static func makeEntry(
        original: URL, backup: URL, size: Int64, reason: String, date: Date
    ) throws -> BackupJournalEntry {
        let checksum = size <= Self.checksumSizeLimit ? try Self.sha256(of: backup) : nil
        return BackupJournalEntry(
            originalPath: MediaFormats.canonicalFileURL(original).path,
            backupPath: backup.path,
            date: date, size: size, sha256: checksum, reason: reason)
    }

    #if os(Windows)
    func recordWindows(original: URL, backup: URL, size: Int64, reason: String, onNotRecorded: () -> Void) throws {
        let entry: BackupJournalEntry
        do {
            entry = try Self.makeEntry(original: original, backup: backup, size: size, reason: reason, date: Date())
        } catch {
            onNotRecorded()
            throw error
        }
        try appendWindows(entry, onNotRecorded: onNotRecorded)
    }

    private func appendWindows(_ entry: BackupJournalEntry, onNotRecorded: () -> Void) throws {
        var commitAttempted = false
        do {
            try lock.withLock {
                try withFileLock {
                    let store = try indexedJournal()
                    try store.transaction(beforeCommit: { commitAttempted = true }) {
                        try store.insert(entry, receipt: Self.encodeEntry(entry))
                    }
                }
            }
        } catch {
            // Vor COMMIT kann diese Publikation die neue Kopie nicht referenzieren.
            // Bei einem E/A-Fehler während COMMIT bleibt sie zur Rettung erhalten.
            if !commitAttempted { onNotRecorded() }
            throw error
        }
    }

    private func indexedJournal() throws -> WindowsBackupJournal {
        let store = try WindowsBackupJournal(location: url.appendingPathExtension("sqlite3"))
        let old = WindowsPlatform.inspect(url.path, followSymlinks: false)
        let stamp: String
        if let info = old.info, info.is_disk_file != 0, info.is_directory == 0, info.is_reparse_point == 0 {
            stamp = "\(info.volume_serial):\(info.file_index):\(info.file_size):\(info.mtime_100ns)"
        } else if old.error == ERROR_FILE_NOT_FOUND || old.error == ERROR_PATH_NOT_FOUND {
            stamp = "missing"
        } else {
            throw TagError.backupFailed(path: url.path, reason: "legacy journal is unavailable")
        }
        try store.migrateLegacy(stamp: stamp, load: readUnlocked, encode: Self.encodeEntry)
        return store
    }

    private static func encodeEntry(_ entry: BackupJournalEntry) throws -> String {
        String(decoding: try encoder.encode(entry), as: UTF8.self)
    }

    private static func decodeEntry(_ receipt: String) throws -> BackupJournalEntry {
        try decoder.decode(BackupJournalEntry.self, from: Data(receipt.utf8))
    }
    #endif

    /// Nach einer Umbenennung: Alle Einträge, deren Original `from` war,
    /// zeigen auf `to` — die Kopien im Papierkorb bleiben, wo sie sind.
    /// Liefert die Zahl der umgeschriebenen Einträge (0, wenn die Datei
    /// nie gesichert wurde; das ist kein Fehler).
    @discardableResult
    public func relocate(from: URL, to: URL) throws -> Int {
        let oldPath = MediaFormats.canonicalFileURL(from).path
        let newPath = MediaFormats.canonicalFileURL(to).path
        let oldKey = Self.comparablePath(oldPath)
        guard oldPath != newPath else { return 0 }
        return try lock.withLock {
            try withFileLock {
                #if os(Windows)
                return try indexedJournal().relocate(key: oldKey, to: newPath)
                #else
                var entries = try readUnlocked()
                var changed = 0
                for index in entries.indices where Self.comparablePath(entries[index].originalPath) == oldKey {
                    entries[index].originalPath = newPath
                    changed += 1
                }
                if changed > 0 { try writeUnlocked(entries) }
                return changed
                #endif
            }
        }
    }

    /// Entfernt Journal-Einträge: verfallene (Kopie fehlt) immer, dazu alle,
    /// die älter als `olderThan` sind. Auf macOS und Linux bleiben Dateien im
    /// Papierkorb unangetastet. Unter Windows (E1) entfernt `prune` zusätzlich
    /// die zugehörigen abgelaufenen Sicherungsdateien strikt innerhalb des
    /// Windows-Sicherungsspeichers und räumt danach leere Unterordner auf.
    /// Liefert die Zahl der entfernten Einträge.
    @discardableResult
    public func prune(olderThan cutoff: Date? = nil) throws -> Int {
        #if os(Windows)
        return try prune(olderThan: cutoff, windowsBackupRoot: WindowsPlatform.backupsRootDirectory())
        #else
        return try prune(olderThan: cutoff, windowsBackupRoot: nil)
        #endif
    }

    /// Variante mit expliziter Begrenzung des Windows-Sicherungsspeichers
    /// (Tests und Sitzungs-Cleanup). Bei `windowsBackupRoot == nil` werden
    /// ausschließlich Journal-Einträge entfernt.
    @discardableResult
    public func prune(olderThan cutoff: Date? = nil, windowsBackupRoot: URL?) throws -> Int {
        try lock.withLock {
            try withFileLock {
                #if os(Windows)
                let store = try indexedJournal()
                let entries = try store.entries(decode: Self.decodeEntry)
                #else
                let entries = try readUnlocked()
                #endif
                var kept: [BackupJournalEntry] = []
                var expiredPaths: [String] = []
                for entry in entries {
                    if !entry.backupExists {
                        #if os(Windows)
                        let status = WindowsPlatform.inspect(entry.backupPath, followSymlinks: false)
                        if let info = status.info {
                            // Tote Links und Verzeichnisse sind keine Kopien. Bei einer
                            // inzwischen wieder erreichbaren Datei den Verweis behalten.
                            if info.is_directory == 0 && info.is_reparse_point == 0 { kept.append(entry) }
                            continue
                        }
                        guard status.error == ERROR_FILE_NOT_FOUND || status.error == ERROR_PATH_NOT_FOUND else {
                            throw TagError.backupFailed(path: entry.backupPath, reason: "cannot inspect backup")
                        }
                        #endif
                        continue
                    }
                    if let cutoff, entry.date < cutoff {
                        expiredPaths.append(entry.backupPath)
                        continue
                    }
                    kept.append(entry)
                }
                // Erst löschen. Schlägt das fehl, bleibt das Journal für einen
                // erneuten Versuch vollständig, fehlende Kopien filtert prune.
                if let root = windowsBackupRoot, !expiredPaths.isEmpty {
                    let keptPaths = Set(kept.map { Self.comparablePath($0.backupPath) })
                    let deletable = expiredPaths.filter { !keptPaths.contains(Self.comparablePath($0)) }
                    try Self.deleteWindowsBackupCopies(deletable, within: root)
                }
                if kept.count != entries.count {
                    #if os(Windows)
                    try store.replaceAll(kept, encode: Self.encodeEntry)
                    #else
                    try writeUnlocked(kept)
                    #endif
                }
                return entries.count - kept.count
            }
        }
    }

    /// Entfernt ausschließlich reguläre Sicherungsdateien strikt unterhalb von `root`
    /// (niemals Ordner oder Verknüpfungen, niemals rekursiv) und räumt danach nur
    /// tatsächlich leere Elternordner nicht-rekursiv (`RemoveDirectoryW`/`rmdir`)
    /// bis unterhalb von `root` auf.
    private static func deleteWindowsBackupCopies(_ paths: [String], within root: URL) throws {
        guard !paths.isEmpty else { return }
        let canonicalRoot = MediaFormats.canonicalFileURL(root).standardizedFileURL
        var rootBase = comparablePath(canonicalRoot.path)
        while rootBase.hasSuffix("\\") || rootBase.hasSuffix("/") {
            rootBase.removeLast()
        }
        let rootPrefix = rootBase + "/"
        for rawPath in paths {
            let rawURL = URL(fileURLWithPath: rawPath).standardizedFileURL
            // Nur das Elternverzeichnis kanonisieren (z. B. /var -> /private/var),
            // den Dateinamen selbst aber NICHT über Symlinks auflösen — sonst
            // könnte ein abgelaufener Symlink eine noch gültige Sicherung löschen.
            let canonicalParent = MediaFormats.canonicalFileURL(
                rawURL.deletingLastPathComponent()).standardizedFileURL
            let fileURL = canonicalParent.appendingPathComponent(rawURL.lastPathComponent)
            let candidateKey = comparablePath(fileURL.path)
            guard candidateKey.hasPrefix(rootPrefix) else { continue }
            guard deleteRegularBackupFile(fileURL) else {
                #if os(Windows)
                let check = WindowsPlatform.inspect(fileURL.path, followSymlinks: false)
                if let info = check.info, info.is_directory != 0 || info.is_reparse_point != 0 { continue }
                if check.error == ERROR_FILE_NOT_FOUND || check.error == ERROR_PATH_NOT_FOUND { continue }
                #else
                var st = stat()
                if lstat(fileURL.path, &st) == 0 {
                    if (st.st_mode & S_IFMT) != S_IFREG { continue }
                } else if errno == ENOENT { continue }
                #endif
                throw TagError.backupFailed(path: fileURL.path, reason: "cannot delete expired backup")
            }
            // Nur tatsächlich leere Elternordner nicht-rekursiv entfernen.
            var parent = canonicalParent
            while comparablePath(parent.path).hasPrefix(rootPrefix) {
                guard removeEmptyBackupDirectory(parent) else { break }
                let next = parent.deletingLastPathComponent().standardizedFileURL
                if next.path == parent.path { break }
                parent = next
            }
        }
    }

    private static func deleteRegularBackupFile(_ url: URL) -> Bool {
        #if os(Windows)
        return WindowsPlatform.deleteRegularFile(url)
        #else
        var st = stat()
        guard lstat(url.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else {
            return false
        }
        return unlink(url.path) == 0
        #endif
    }

    private static func removeEmptyBackupDirectory(_ url: URL) -> Bool {
        #if os(Windows)
        return WindowsPlatform.removeEmptyDirectory(url)
        #else
        return rmdir(url.path) == 0
        #endif
    }

    // MARK: - Prüfsumme

    /// SHA-256 einer Datei als Hex-String. Unter macOS über CryptoKit, sonst
    /// über `PortableSHA256` (reines Swift, Linux). Liest die Datei
    /// stückweise, damit auch große Dateien nicht komplett in den Speicher
    /// müssen. Optional bleibt der Rückgabetyp für Aufrufer, die ohne
    /// Prüfsumme weiterarbeiten können.
    public static func sha256(of url: URL) throws -> String? {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        #if canImport(CryptoKit)
        var hasher = SHA256()
        #else
        var hasher = PortableSHA256()
        #endif
        while true {
            let chunk = try handle.read(upToCount: 4 * 1024 * 1024) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        #if canImport(CryptoKit)
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
        #else
        return hasher.finalizeHex()
        #endif
    }

    // MARK: - Intern

    private struct UnsupportedVersion: Error { var version: Int }

    private struct Document: Codable {
        var version: Int
        var entries: [BackupJournalEntry]

        init(version: Int, entries: [BackupJournalEntry]) {
            self.version = version
            self.entries = entries
        }

        private enum CodingKeys: String, CodingKey { case version, entries }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            version = try container.decode(Int.self, forKey: .version)
            // Vor den Einträgen prüfen, deren Schema sich geändert haben kann.
            guard version == BackupJournal.formatVersion else {
                throw UnsupportedVersion(version: version)
            }
            entries = try container.decode([BackupJournalEntry].self, forKey: .entries)
        }
    }

    /// Zeiten als ISO 8601 MIT Sekundenbruchteilen: Zwei Sicherungen derselben
    /// Datei innerhalb einer Sekunde (Save, sofort Undo) müssen sich in der
    /// Reihenfolge noch unterscheiden lassen — auch prozessübergreifend.
    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(date.formatted(.iso8601.year().month().day()
                .time(includingFractionalSeconds: true)))
        }
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            if let date = try? Date(text, strategy: .iso8601.year().month().day()
                .time(includingFractionalSeconds: true)) {
                return date
            }
            // Ältere/handgeschriebene Einträge ohne Bruchteile.
            return try Date(text, strategy: .iso8601)
        }
        return decoder
    }()

    /// Liest die Datei; fehlt sie, ist das Journal leer. Eine unlesbare Datei
    /// wird beiseitegelegt (`.corrupt`), statt still überschrieben zu werden —
    /// die Kopien im Papierkorb bleiben davon unberührt.
    private func readUnlocked() throws -> [BackupJournalEntry] {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: url.path) else { return [] }
        let data = try Data(contentsOf: url)
        do {
            return try Self.decoder.decode(Document.self, from: data).entries
        } catch let error as UnsupportedVersion {
            throw TagError.backupFailed(path: url.path,
                reason: "unsupported journal version \(error.version)")
        } catch {
            var aside = url.appendingPathExtension("corrupt")
            if fileManager.fileExists(atPath: aside.path) {
                aside = url.appendingPathExtension("corrupt-\(UUID().uuidString)")
            }
            // Frühere Defekte bleiben erhalten. Scheitert das Beiseitelegen,
            // darf ein anschließendes append die Quelldatei nicht überschreiben.
            try fileManager.moveItem(at: url, to: aside)
            return []
        }
    }

    #if !os(Windows)
    /// Schreibt atomar: erst eine Temp-Datei im selben Ordner, dann `rename`.
    private func writeUnlocked(_ entries: [BackupJournalEntry]) throws {
        let temp = url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).tmp-\(UUID().uuidString)")
        try Self.encoder.encode(Document(version: Self.formatVersion, entries: entries)).write(to: temp)
        guard rename(temp.path, url.path) == 0 else {
            try? FileManager.default.removeItem(at: temp)
            throw TagError.backupFailed(path: url.path, reason: "journal could not be written")
        }
    }
    #endif

    /// Prozessübergreifende Sperre über eine Nachbardatei `<journal>.lock`.
    /// `flock` gibt die Sperre beim Schließen des Deskriptors automatisch
    /// frei — auch wenn der Prozess mittendrin stirbt.
    private func withFileLock<T>(_ body: () throws -> T) throws -> T {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: url.deletingLastPathComponent(),
                                        withIntermediateDirectories: true)
        let lockPath = url.path + ".lock"
        #if os(Windows)
        let handle = try WindowsPlatform.withWidePath(lockPath) { wide in
            CreateFileW(
                wide,
                DWORD(GENERIC_READ) | DWORD(GENERIC_WRITE),
                DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE),
                nil,
                DWORD(OPEN_ALWAYS),
                DWORD(FILE_ATTRIBUTE_NORMAL),
                nil
            )
        }
        guard handle != INVALID_HANDLE_VALUE else {
            throw TagError.backupFailed(path: url.path, reason: "journal lock not available")
        }
        defer { CloseHandle(handle) }
        var overlapped = OVERLAPPED()
        guard LockFileEx(handle, DWORD(LOCKFILE_EXCLUSIVE_LOCK), 0, 1, 0, &overlapped) else {
            throw TagError.backupFailed(path: url.path, reason: "journal lock failed")
        }
        defer { _ = UnlockFileEx(handle, 0, 1, 0, &overlapped) }
        return try body()
        #else
        let descriptor = open(lockPath, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else {
            throw TagError.backupFailed(path: url.path, reason: "journal lock not available")
        }
        defer { close(descriptor) }
        guard flock(descriptor, LOCK_EX) == 0 else {
            throw TagError.backupFailed(path: url.path, reason: "journal lock failed")
        }
        defer { flock(descriptor, LOCK_UN) }
        return try body()
        #endif
    }
}
