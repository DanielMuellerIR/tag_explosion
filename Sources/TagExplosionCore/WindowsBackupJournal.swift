#if os(Windows)
import CWin32Shim
import Foundation

/// Windows braucht alle Sicherungsverweise für prune. Die Systembibliothek
/// WinSQLite3 speichert sie einzeln und indexiert den Originalpfad.
final class WindowsBackupJournal {
    private final class Connection {
        let handle: OpaquePointer

        init(_ handle: OpaquePointer) { self.handle = handle }
        deinit { sqlite3_close(handle) }
    }

    private let connection: Connection
    private var database: OpaquePointer { connection.handle }
    private let location: URL

    init(location: URL) throws {
        self.location = location
        var opened: OpaquePointer?
        let status = sqlite3_open_v2(
            WindowsPlatform.nativePath(from: location.path),
            &opened, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil
        )
        guard status == SQLITE_OK, let opened else {
            if let opened { sqlite3_close(opened) }
            throw TagError.backupFailed(path: location.path, reason: "cannot open backup database (SQLite \(status))")
        }
        connection = Connection(opened)
        let version = try statement("PRAGMA user_version") { statement in
            guard sqlite3_step(statement) == SQLITE_ROW else { throw error() }
            return sqlite3_column_int(statement, 0)
        }
        if version == 0 {
            try transaction {
                try execute("""
                    CREATE TABLE backups (
                        seq INTEGER PRIMARY KEY,
                        original_key TEXT NOT NULL,
                        original_path TEXT NOT NULL,
                        receipt TEXT NOT NULL
                    );
                    CREATE INDEX original_lookup ON backups (original_key, seq);
                    CREATE TABLE legacy_receipts (id TEXT PRIMARY KEY);
                    CREATE TABLE legacy_source (stamp TEXT NOT NULL);
                    PRAGMA user_version = 1;
                    """)
            }
        } else if version != 1 {
            throw TagError.backupFailed(path: location.path, reason: "unsupported backup database version \(version)")
        }
    }

    func transaction<T>(beforeCommit: () -> Void = {}, _ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do {
            let result = try body()
            beforeCommit()
            try execute("COMMIT")
            return result
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    func migrateLegacy(
        stamp: String, load: () throws -> [BackupJournalEntry], encode: (BackupJournalEntry) throws -> String
    ) throws {
        let oldStamp = try statement("SELECT stamp FROM legacy_source") { query -> String? in
            let status = sqlite3_step(query)
            if status == SQLITE_DONE { return nil }
            guard status == SQLITE_ROW, let text = sqlite3_column_text(query, 0) else { throw error() }
            return String(cString: text)
        }
        guard oldStamp != stamp else { return }
        let legacy = try load()
        try transaction {
            for entry in legacy {
                let added = try write("INSERT OR IGNORE INTO legacy_receipts (id) VALUES (?)", [entry.id])
                if added > 0 { try insert(entry, receipt: encode(entry)) }
            }
            try execute("DELETE FROM legacy_source")
            try write("INSERT INTO legacy_source VALUES (?)", [stamp])
        }
    }

    func insert(_ entry: BackupJournalEntry, receipt: String) throws {
        try write("INSERT INTO backups (original_key, original_path, receipt) VALUES (?, ?, ?)", [
            BackupJournal.comparablePath(entry.originalPath), entry.originalPath, receipt,
        ])
    }

    func entries(
        for paths: Set<String>? = nil, decode: (String) throws -> BackupJournalEntry
    ) throws -> [BackupJournalEntry] {
        let keys = paths.map(Array.init) ?? []
        let placeholders = Array(repeating: "?", count: keys.count).joined(separator: ", ")
        let whereClause = paths == nil ? "" : "WHERE original_key IN (\(placeholders))"
        return try statement("SELECT original_path, receipt FROM backups \(whereClause) ORDER BY seq", keys) { query in
            var entries: [BackupJournalEntry] = []
            while true {
                let status = sqlite3_step(query)
                if status == SQLITE_DONE { return entries }
                guard status == SQLITE_ROW,
                      let path = sqlite3_column_text(query, 0),
                      let receipt = sqlite3_column_text(query, 1) else { throw error() }
                var entry = try decode(String(cString: receipt))
                entry.originalPath = String(cString: path)
                entries.append(entry)
            }
        }
    }

    func relocate(key: String, to path: String) throws -> Int {
        try write("UPDATE backups SET original_key = ?, original_path = ? WHERE original_key = ?", [
            BackupJournal.comparablePath(path), path, key,
        ])
    }

    func replaceAll(_ entries: [BackupJournalEntry], encode: (BackupJournalEntry) throws -> String) throws {
        try transaction {
            try execute("DELETE FROM backups")
            for entry in entries { try insert(entry, receipt: encode(entry)) }
        }
    }

    @discardableResult
    private func write(_ sql: String, _ arguments: [String]) throws -> Int {
        try statement(sql, arguments) { query in
            guard sqlite3_step(query) == SQLITE_DONE else { throw error() }
            return Int(sqlite3_changes(database))
        }
    }

    private func statement<T>(
        _ sql: String, _ arguments: [String] = [], _ run: (OpaquePointer) throws -> T
    ) throws -> T {
        var prepared: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &prepared, nil) == SQLITE_OK,
              let prepared else { throw error() }
        defer { sqlite3_finalize(prepared) }
        for (index, text) in arguments.enumerated() {
            guard let length = Int32(exactly: text.utf8.count),
                  tx_win_sqlite_bind_text(prepared, Int32(index + 1), text, length) == SQLITE_OK else { throw error() }
        }
        return try run(prepared)
    }

    private func execute(_ sql: String) throws {
        guard sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK else { throw error() }
    }

    private func error() -> TagError {
        TagError.backupFailed(path: location.path, reason: String(cString: sqlite3_errmsg(database)))
    }
}
#endif
