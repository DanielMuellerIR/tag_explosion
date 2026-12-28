import Foundation
import Testing
#if os(Windows)
import WinSDK
#endif
@testable import TagExplosionCore

@Suite("Windows-Dateisicherheit (P2)")
struct WindowsFileSafetyTests {

    @Test("Windows-Dateinamen-Bereinigung entschärft reservierte Namen und verbotene Zeichen")
    func windowsStemSanitization() {
        #expect(FilenamePattern.sanitizeWindowsStem(#"A/B\C:D<E>F"G|H?I*J"#) == "A-B-C-D-E-F-G-H-I-J")
        #expect(FilenamePattern.sanitizeWindowsStem("...Titel... ") == "Titel")
        #expect(FilenamePattern.finalizeWindowsStem("CON", budget: 250) == "CON_")
        let stem = FilenamePattern.finalizeWindowsStem("lpt9.backup", budget: 250)
        #expect(stem == "lpt9_.backup")
        #expect(FileRenamer.windowsFilenameValidationError(for: stem + ".mp3") == nil)
        #expect(FilenamePattern.finalizeWindowsStem("lpt9.backup", budget: 6) == "lpt9_")
        #expect(FilenamePattern.finalizeWindowsStem("Normaler Titel", budget: 250) == "Normaler Titel")
    }

    @Test("Windows-Dateinamen-Validierung lehnt reservierte Namen, Endpunkte und Sonderzeichen ab")
    func windowsFilenameValidation() {
        #expect(FileRenamer.windowsFilenameValidationError(for: "CON.mp3") != nil)
        #expect(FileRenamer.windowsFilenameValidationError(for: "prn") != nil)
        #expect(FileRenamer.windowsFilenameValidationError(for: "COM1.flac") != nil)
        #expect(FileRenamer.windowsFilenameValidationError(for: "NUL.xmp") != nil)
        #expect(FileRenamer.windowsFilenameValidationError(for: "Lied.") != nil)
        #expect(FileRenamer.windowsFilenameValidationError(for: "Lied ") != nil)
        #expect(FileRenamer.windowsFilenameValidationError(for: "A?B.mp3") != nil)
        #expect(FileRenamer.windowsFilenameValidationError(for: "A:B.mp3") != nil)
        #expect(FileRenamer.windowsFilenameValidationError(for: "Ärger_Übung_日本語_🎵.mp3") == nil)
        #expect(FileRenamer.windowsFilenameValidationError(for: "CON_.mp3") == nil)
    }

    @Test("Journal-Prune löscht abgelaufene Sicherungen nur strikt innerhalb des Windows-Backup-Ordners")
    func journalPruneDeletesOnlyInsideBackupRoot() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-p2-prune-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let backupsRoot = root.appendingPathComponent("Backups", isDirectory: true)
        let sessionDir = backupsRoot
            .appendingPathComponent("2026-12-25_12-00-00_1234_abcd1234", isDirectory: true)
            .appendingPathComponent("Album", isDirectory: true)
        try FileManager.default.createDirectory(at: sessionDir, withIntermediateDirectories: true)

        let expiredCopy = sessionDir.appendingPathComponent("old.mp3")
        let keptCopy = sessionDir.appendingPathComponent("recent.mp3")
        let outsideFile = root.appendingPathComponent("foreign.mp3")
        try Data("old".utf8).write(to: expiredCopy)
        try Data("recent".utf8).write(to: keptCopy)
        try Data("foreign".utf8).write(to: outsideFile)

        let journalURL = root.appendingPathComponent("backup-journal.json")
        let journal = BackupJournal(url: journalURL)
        let oldDate = Date().addingTimeInterval(-10 * 86_400)
        let nowDate = Date()

        try journal.append(BackupJournalEntry(
            originalPath: root.appendingPathComponent("a.mp3").path,
            backupPath: expiredCopy.path,
            date: oldDate, size: 3, sha256: nil, reason: BackupReason.save))
        try journal.append(BackupJournalEntry(
            originalPath: root.appendingPathComponent("b.mp3").path,
            backupPath: outsideFile.path,
            date: oldDate, size: 7, sha256: nil, reason: BackupReason.save))
        try journal.append(BackupJournalEntry(
            originalPath: root.appendingPathComponent("c.mp3").path,
            backupPath: keptCopy.path,
            date: nowDate, size: 6, sha256: nil, reason: BackupReason.save))

        let cutoff = Date().addingTimeInterval(-5 * 86_400)
        let pruned = try journal.prune(olderThan: cutoff, windowsBackupRoot: backupsRoot)
        #expect(pruned == 2)
        // Abgelaufene Kopie im Backup-Ordner wurde entfernt.
        #expect(!FileManager.default.fileExists(atPath: expiredCopy.path))
        // Aktuelle Kopie bleibt erhalten.
        #expect(FileManager.default.fileExists(atPath: keptCopy.path))
        // Datei außerhalb des Backup-Ordners wird niemals angetastet.
        #expect(FileManager.default.fileExists(atPath: outsideFile.path))

        // Zweiter Prune löscht auch die letzte Datei und räumt leere Sitzungsordner auf,
        // behält aber das Wurzelverzeichnis selbst.
        let prunedAll = try journal.prune(olderThan: Date().addingTimeInterval(60), windowsBackupRoot: backupsRoot)
        #expect(prunedAll == 1)
        #expect(!FileManager.default.fileExists(atPath: keptCopy.path))
        #expect(!FileManager.default.fileExists(atPath: sessionDir.path))
        #expect(FileManager.default.fileExists(atPath: backupsRoot.path))
    }

    @Test("Journal-Prune löscht niemals ein Verzeichnis am Sicherungspfad oder nicht-leere Elternordner")
    func journalPruneNeverDeletesDirectoriesOrNonEmptyParents() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-p2-prune-dir-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let backupsRoot = root.appendingPathComponent("Backups", isDirectory: true)
        let sessionDir = backupsRoot.appendingPathComponent("session-1", isDirectory: true)
        let decoyDir = sessionDir.appendingPathComponent("replaced-by-folder")
        let innerFile = decoyDir.appendingPathComponent("keep-me.txt")
        let siblingKeep = sessionDir.appendingPathComponent("untracked.txt")
        let realExpired = sessionDir.appendingPathComponent("expired.mp3")
        try FileManager.default.createDirectory(at: decoyDir, withIntermediateDirectories: true)
        try Data("precious".utf8).write(to: innerFile)
        try Data("keep".utf8).write(to: siblingKeep)
        try Data("old".utf8).write(to: realExpired)

        let journal = BackupJournal(url: root.appendingPathComponent("backup-journal.json"))
        let oldDate = Date().addingTimeInterval(-10 * 86_400)
        try journal.append(BackupJournalEntry(
            originalPath: root.appendingPathComponent("a.mp3").path,
            backupPath: decoyDir.path,
            date: oldDate, size: 1, sha256: nil, reason: BackupReason.save))
        try journal.append(BackupJournalEntry(
            originalPath: root.appendingPathComponent("b.mp3").path,
            backupPath: realExpired.path,
            date: oldDate, size: 3, sha256: nil, reason: BackupReason.save))

        let pruned = try journal.prune(olderThan: Date().addingTimeInterval(-1 * 86_400),
                                       windowsBackupRoot: backupsRoot)
        #expect(pruned == 2)
        // Reguläre abgelaufene Sicherung wurde entfernt.
        #expect(!FileManager.default.fileExists(atPath: realExpired.path))
        // Verzeichnis am früheren Sicherungspfad samt Inhalt bleibt unangetastet!
        #expect(FileManager.default.fileExists(atPath: decoyDir.path))
        #expect(FileManager.default.fileExists(atPath: innerFile.path))
        // Nicht-leerer Elternordner samt fremder Datei bleibt unangetastet!
        #expect(FileManager.default.fileExists(atPath: sessionDir.path))
        #expect(FileManager.default.fileExists(atPath: siblingKeep.path))
    }

    #if !os(Windows)
    @Test("Journal-Prune folgt keinen Symlinks und löscht dadurch keine gültige Sicherung")
    func journalPruneDoesNotFollowSymlinkToActiveBackup() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-p2-prune-symlink-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let backupsRoot = root.appendingPathComponent("Backups", isDirectory: true)
        let sessionDir = backupsRoot.appendingPathComponent("session-1", isDirectory: true)
        try FileManager.default.createDirectory(at: sessionDir, withIntermediateDirectories: true)

        let activeBackup = sessionDir.appendingPathComponent("active.mp3")
        let expiredSymlink = sessionDir.appendingPathComponent("expired-link.mp3")
        try Data("active-data".utf8).write(to: activeBackup)
        try FileManager.default.createSymbolicLink(at: expiredSymlink, withDestinationURL: activeBackup)

        let journal = BackupJournal(url: root.appendingPathComponent("backup-journal.json"))
        let oldDate = Date().addingTimeInterval(-10 * 86_400)
        try journal.append(BackupJournalEntry(
            originalPath: root.appendingPathComponent("a.mp3").path,
            backupPath: expiredSymlink.path,
            date: oldDate, size: 11, sha256: nil, reason: BackupReason.save))

        let pruned = try journal.prune(olderThan: Date().addingTimeInterval(-86_400),
                                       windowsBackupRoot: backupsRoot)
        #expect(pruned == 1)
        // Die verlinkte aktive Sicherung bleibt vollständig erhalten!
        #expect(FileManager.default.fileExists(atPath: activeBackup.path))
        #expect(try Data(contentsOf: activeBackup) == Data("active-data".utf8))
    }
    #endif

    #if os(Windows)
    @Test("NTFS & exFAT: AtomicFileRewrite, FileStamp, Sharing Violations, Langpfade und Case-only-Rename")
    func ntfsAndExfatContract() throws {
        var roots: [(label: String, url: URL, expectStableInode: Bool)] = []
        let ntfsRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-p2-ntfs-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: ntfsRoot, withIntermediateDirectories: true)
        roots.append(("NTFS", ntfsRoot, true))
        if let exfatEnv = ProcessInfo.processInfo.environment["TAGX_WIN_EXFAT_TEST_DIR"], !exfatEnv.isEmpty {
            let exfatRoot = URL(fileURLWithPath: exfatEnv, isDirectory: true)
                .appendingPathComponent("tagx-p2-exfat-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: exfatRoot, withIntermediateDirectories: true)
            roots.append(("exFAT", exfatRoot, false))
        }
        defer {
            for entry in roots { try? FileManager.default.removeItem(at: entry.url) }
        }

        for entry in roots {
            let dir = entry.url
            // 1. AtomicFileRewrite.run + FileStamp (NTFS stable inode vs. exFAT nil inode)
            let file = dir.appendingPathComponent("Lied_Ärger_日本語.txt")
            try Data("v1-original".utf8).write(to: file)
            let stamp1 = try #require(FileStamp.current(of: file))
            if entry.expectStableInode {
                #expect(stamp1.inode != nil)
            } else {
                #expect(stamp1.inode == nil)
            }

            try AtomicFileRewrite.run(url: file, expecting: stamp1, mutate: { temp in
                try Data("v2-updated-content".utf8).write(to: temp)
            }, validate: { temp in
                let data = try Data(contentsOf: temp)
                #expect(String(decoding: data, as: UTF8.self) == "v2-updated-content")
            })
            #expect(try String(decoding: Data(contentsOf: file), as: UTF8.self) == "v2-updated-content")

            // Stale-Konflikt nach Änderung
            #expect(throws: TagError.fileChangedOnDisk(path: file.path)) {
                try AtomicFileRewrite.run(url: file, expecting: stamp1, mutate: { temp in
                    try Data("v3".utf8).write(to: temp)
                }, validate: { _ in })
            }

            // 2. AtomicFileRewrite.create (exklusiv ohne Hardlink-Zwang)
            let createdURL = dir.appendingPathComponent("sidecar_neu.xmp")
            try AtomicFileRewrite.create(url: createdURL, replacingOriginal: true, beforeReplace: {}, mutate: { temp in
                try Data("<xmp/>".utf8).write(to: temp)
            }, validate: { _ in })
            #expect(FileManager.default.fileExists(atPath: createdURL.path))

            // Zweiter exklusiver Create-Versuch muss mit fileChangedOnDisk abbrechen und Ziel schützen.
            #expect(throws: TagError.fileChangedOnDisk(path: createdURL.path)) {
                try AtomicFileRewrite.create(url: createdURL, replacingOriginal: true, beforeReplace: {}, mutate: { temp in
                    try Data("<overwrite/>".utf8).write(to: temp)
                }, validate: { _ in })
            }
            #expect(try String(decoding: Data(contentsOf: createdURL), as: UTF8.self) == "<xmp/>")

            // 3. Case-only-Rename + Journal-Umzug (echtes unterstütztes Markdown-Dokumentformat)
            let renameSource = dir.appendingPathComponent("lied.md")
            try Data("---\ntitle: Alt\n---\nText\n".utf8).write(to: renameSource)
            let journal = BackupJournal(url: dir.appendingPathComponent("rename-journal.json"))
            let backupFile = dir.appendingPathComponent("fake-backup.md")
            try Data("---\ntitle: Alt\n---\nText\n".utf8).write(to: backupFile)
            try journal.record(original: renameSource, backup: backupFile, size: 24, reason: BackupReason.save)

            let pattern = try FilenamePattern("%{title}")
            let plan = FileRenamer.plan([FileRenamer.Request(url: renameSource, fields: ["TITLE": "Lied"])], pattern: pattern)
            #expect(!plan.hasConflicts)
            #expect(plan.renames.count == 1)
            let outcomes = try FileRenamer.apply(plan, journal: journal)
            #expect(outcomes.count == 1 && outcomes[0].succeeded)
            let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
            #expect(names.contains("Lied.md"))
            let versions = BackupHistory.versions(of: dir.appendingPathComponent("Lied.md"), journal: journal)
            #expect(versions.count == 1)

            // 4. Reservierter Windows-Name wird bereinigt (CON -> CON_) und Validierung lehnt CON ab.
            let reservedPattern = try FilenamePattern("%{title}")
            let renderedReserved = reservedPattern.renderFileName(fields: ["TITLE": "CON"], extension: "mp3")
            #expect(renderedReserved == "CON_.mp3")

            // 5a. Sharing Violation (transient, FILE_SHARE_READ wie Mediaplayer):
            //     Kurze Sperre wird per Backoff sauber überwunden.
            let transientFile = dir.appendingPathComponent("transient-locked.txt")
            try Data("transient-v1".utf8).write(to: transientFile)
            let transientHandle: HANDLE? = try WindowsPlatform.withWidePath(transientFile.path) { wide in
                CreateFileW(wide, DWORD(GENERIC_READ), DWORD(FILE_SHARE_READ), nil,
                            DWORD(OPEN_EXISTING), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
            }
            #expect(transientHandle != nil && transientHandle != INVALID_HANDLE_VALUE)
            let rawTransientBits = UInt(bitPattern: transientHandle)
            let releaseQueue = DispatchQueue(label: "tagx.p2.unlock")
            releaseQueue.asyncAfter(deadline: .now() + .milliseconds(120)) {
                if let ptr = UnsafeMutableRawPointer(bitPattern: rawTransientBits) {
                    CloseHandle(ptr)
                }
            }
            try AtomicFileRewrite.run(url: transientFile, mutate: { temp in
                try Data("transient-v2".utf8).write(to: temp)
            }, validate: { _ in })
            #expect(try String(decoding: Data(contentsOf: transientFile), as: UTF8.self) == "transient-v2")

            // 5b. Sharing Violation + fremde Änderung während des Backoffs:
            //     Handle 1 sperrt ReplaceFileW per FILE_SHARE_READ; nach 60ms schließt
            //     es, schreibt fremde Daten in die Datei und gibt sie frei.
            //     Retry prüft FileStamp erneut und wirft fileChangedOnDisk ohne Überschreiben.
            let raceFile = dir.appendingPathComponent("backoff-race.txt")
            try Data("race-v1".utf8).write(to: raceFile)
            let raceStamp = try #require(FileStamp.current(of: raceFile))
            let raceHandle: HANDLE? = try WindowsPlatform.withWidePath(raceFile.path) { wide in
                CreateFileW(wide, DWORD(GENERIC_READ), DWORD(FILE_SHARE_READ), nil,
                            DWORD(OPEN_EXISTING), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
            }
            #expect(raceHandle != nil && raceHandle != INVALID_HANDLE_VALUE)
            let rawRaceBits = UInt(bitPattern: raceHandle)
            let raceFilePath = raceFile.path
            DispatchQueue(label: "tagx.p2.race").asyncAfter(deadline: .now() + .milliseconds(60)) {
                if let ptr = UnsafeMutableRawPointer(bitPattern: rawRaceBits) {
                    CloseHandle(ptr)
                }
                try? Data("race-v1-other-writer".utf8).write(to: URL(fileURLWithPath: raceFilePath))
            }
            #expect(throws: TagError.fileChangedOnDisk(path: raceFile.path)) {
                try AtomicFileRewrite.run(url: raceFile, expecting: raceStamp, mutate: { temp in
                    try Data("must-not-overwrite".utf8).write(to: temp)
                }, validate: { _ in })
            }
            #expect(try String(decoding: Data(contentsOf: raceFile), as: UTF8.self) == "race-v1-other-writer")

            // 5b. Sharing Violation (dauerhaft, FILE_SHARE_READ): copyItem gelingt,
            //     ReplaceFileW scheitert nach Backoff sauber; Original & Ordner bleiben intakt.
            let lockedFile = dir.appendingPathComponent("locked.txt")
            try Data("locked-original".utf8).write(to: lockedFile)
            let lockHandle: HANDLE? = try WindowsPlatform.withWidePath(lockedFile.path) { wide in
                CreateFileW(wide, DWORD(GENERIC_READ), DWORD(FILE_SHARE_READ), nil,
                            DWORD(OPEN_EXISTING), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
            }
            #expect(lockHandle != nil && lockHandle != INVALID_HANDLE_VALUE)
            do {
                defer { if let h = lockHandle, h != INVALID_HANDLE_VALUE { CloseHandle(h) } }
                var sawLockFailure = false
                do {
                    try AtomicFileRewrite.run(url: lockedFile, mutate: { temp in
                        try Data("cannot-replace".utf8).write(to: temp)
                    }, validate: { _ in })
                } catch TagError.fileSystemWriteFailed(_, let reason) {
                    sawLockFailure = reason.lowercased().contains("locked") || reason.contains("32")
                }
                #expect(sawLockFailure)
            }
            #expect(try String(decoding: Data(contentsOf: lockedFile), as: UTF8.self) == "locked-original")
            let leftovers = try FileManager.default.contentsOfDirectory(atPath: dir.path)
                .filter { $0.contains(".tagx-") }
            #expect(leftovers.isEmpty)

            // 6. Langpfad > 260 Zeichen auf NTFS & exFAT.
            let deepDir = dir
                .appendingPathComponent(String(repeating: "a", count: 70), isDirectory: true)
                .appendingPathComponent(String(repeating: "b", count: 70), isDirectory: true)
                .appendingPathComponent(String(repeating: "c", count: 70), isDirectory: true)
            try FileManager.default.createDirectory(at: deepDir, withIntermediateDirectories: true)
            let deepFile = deepDir.appendingPathComponent(String(repeating: "d", count: 60) + ".txt")
            #expect(deepFile.path.count > 260)
            try Data("deep-v1".utf8).write(to: deepFile)
            let deepStamp = try #require(FileStamp.current(of: deepFile))
            try AtomicFileRewrite.run(url: deepFile, expecting: deepStamp, mutate: { temp in
                try Data("deep-v2".utf8).write(to: temp)
            }, validate: { _ in })
            #expect(try String(decoding: Data(contentsOf: deepFile), as: UTF8.self) == "deep-v2")
        }
    }

    @Test("Cloud-Platzhalter (FILE_ATTRIBUTE_OFFLINE) werden ohne Hydratisierung abgelehnt")
    func cloudPlaceholderBlockedWithoutHydration() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-p2-cloud-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let file = dir.appendingPathComponent("cloud-track.mp3")
        try Data("ID3placeholder".utf8).write(to: file)
        let setOK = try WindowsPlatform.withWidePath(file.path) { wide in
            SetFileAttributesW(wide, DWORD(FILE_ATTRIBUTE_NORMAL | FILE_ATTRIBUTE_OFFLINE))
        }
        #expect(setOK)
        defer {
            _ = try? WindowsPlatform.withWidePath(file.path) { wide in
                SetFileAttributesW(wide, DWORD(FILE_ATTRIBUTE_NORMAL))
            }
        }

        #expect(throws: TagError.notLocallyAvailable(path: file.path)) {
            try LocalFile.requireAvailable(file)
        }
        #expect(throws: TagError.notLocallyAvailable(path: file.path)) {
            _ = try LocalFile.prefix(of: file, limit: 16)
        }
        // Auch CTagShim tx_open lehnt Cloud-Platzhalter ab.
        #expect(throws: TagError.self) {
            _ = try TagFile.read(at: file)
        }
    }

    @Test("Beschädigtes EPUB bleibt beim Schreibversuch unverändert und hinterlässt keine Temp-Ordner")
    func corruptEpubLeavesOriginalIntact() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-p2-epub-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let corrupt = dir.appendingPathComponent("broken.epub")
        let bytes = Data("PK\u{03}\u{04}not-a-valid-zip-archive".utf8)
        try bytes.write(to: corrupt)

        #expect(throws: TagError.self) {
            try EbookTool.write(url: corrupt, fields: EbookCoreFields(title: "Neu"),
                                original: EbookCoreFields(), coverUpdate: .unchanged)
        }
        #expect(try Data(contentsOf: corrupt) == bytes)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: dir.path)
            .filter { $0.contains(".tagx-") || $0.contains(".zip-rebuild-") }
        #expect(leftovers.isEmpty)
    }

    @Test("Beim Warten auf die Umbenennung geänderte Datei bleibt am Quellpfad")
    func renameChecksSourceOnRetry() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source.txt")
        let target = root.appendingPathComponent("target.txt")
        try Data([1]).write(to: source)
        // Schreiben bleibt möglich, Umbenennen erst nach dem Schließen des Handles.
        let opened: HANDLE? = try WindowsPlatform.withWidePath(source.path) {
            CreateFileW($0, DWORD(GENERIC_READ), DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE), nil,
                        DWORD(OPEN_EXISTING), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        }
        let handle = try #require(opened)
        try #require(handle != INVALID_HANDLE_VALUE)
        let raw = UInt(bitPattern: handle)
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(100)) {
            try? Data([2, 3]).write(to: source)
            CloseHandle(UnsafeMutableRawPointer(bitPattern: raw))
            done.signal()
        }
        #expect(throws: TagError.self) {
            try WindowsPlatform.renameFile(source: source, destination: target, caseOnlySameFile: false)
        }
        #expect(done.wait(timeout: .now() + 3) == .success)
        #expect(try Data(contentsOf: source) == Data([2, 3]))
        #expect(!FileManager.default.fileExists(atPath: target.path))
    }

    @Test("Gesperrte Sicherung bleibt bis zum erfolgreichen Bereinigen im Journal")
    func lockedBackupSurvivesPrune() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let journal = BackupJournal(url: root.appendingPathComponent("journal.json"))
        let copy = root.appendingPathComponent("backup.mp3")
        try Data([1]).write(to: copy)
        try journal.record(original: root.appendingPathComponent("song.mp3"), backup: copy, size: 1, reason: "tags")
        let cutoff = Date().addingTimeInterval(60)
        let opened: HANDLE? = try WindowsPlatform.withWidePath(copy.path) {
            CreateFileW($0, DWORD(GENERIC_READ), DWORD(FILE_SHARE_READ), nil,
                        DWORD(OPEN_EXISTING), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        }
        let handle = try #require(opened)
        try #require(handle != INVALID_HANDLE_VALUE)
        do {
            defer { CloseHandle(handle) }
            #expect(throws: TagError.self) { try journal.prune(olderThan: cutoff, windowsBackupRoot: root) }
            #expect(journal.rawEntries().count == 1)
            #expect(FileManager.default.fileExists(atPath: copy.path))
        }
        #expect(try journal.prune(olderThan: cutoff, windowsBackupRoot: root) == 1)
        #expect(!FileManager.default.fileExists(atPath: copy.path))
    }

    @Test("Fehlgeschlagener Journaleintrag lässt keine unregistrierten Kopien zurück")
    func rejectedJournalDiscardsUnregisteredCopy() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let manager = FileManager.default
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        let journal = BackupJournal(url: root.appendingPathComponent("journal.json"))
        try Data(#"{"version":99,"entries":[]}"#.utf8).write(to: journal.url)
        let backups = root.appendingPathComponent("backups")
        let current = root.appendingPathComponent("media.bin")
        try Data([1]).write(to: current)
        let session = TrashBackup(journal: journal, windowsBackupRoot: backups)
        session.isEnabled = true
        for _ in 0..<2 {
            #expect(throws: TagError.self) { try session.backUp(current) }
        }
        let folder = try #require(session.currentFolders.first)
        let contents = try manager.subpathsOfDirectory(atPath: folder.path)
        #expect(!contents.contains { $0.hasSuffix("media.bin") })
        #expect(try Data(contentsOf: current) == Data([1]))
    }

    @Test("Datenträger bestimmt die Schreibweise und Identität von Sidecars")
    func windowsSidecarLookupDoesNotApplyUnicodeExpansion() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let manager = FileManager.default
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        let audio = root.appendingPathComponent("STRASSE.mp3")
        try Data([1]).write(to: root.appendingPathComponent("Straße.lrc"))
        #expect(FileRenamer.companionSidecars(of: audio).isEmpty)
        let intended = root.appendingPathComponent("STRASSE.LRC")
        try Data([2]).write(to: intended)
        #expect(FileRenamer.companionSidecars(of: audio).map(\.lastPathComponent) == ["STRASSE.LRC"])
    }

    @Test("Löschvormerkung erhält eine nach der Identitätsprüfung ersetzte Sicherung")
    func backupDeletionRequiresSameIdentity() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let manager = FileManager.default
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        let copy = root.appendingPathComponent("copy.bin")
        try Data([1]).write(to: copy)
        let expected = try #require(WindowsPlatform.regularFileIdentity(copy))
        try manager.moveItem(at: copy, to: root.appendingPathComponent("moved.bin"))
        try Data([2]).write(to: copy)
        #expect(!WindowsPlatform.deleteRegularFile(copy, expecting: expected))
        #expect(try Data(contentsOf: copy) == Data([2]))
    }

    @Test("Windows-Historie liest die Treffer aus vielen Sitzungen gezielt")
    func windowsJournalIndexesManySessions() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let journal = BackupJournal(url: root.appendingPathComponent("journal.json"))
        let origin = root.appendingPathComponent("song.mp3")
        let copy = root.appendingPathComponent("copy.mp3")
        try Data([1]).write(to: copy)
        let started = ContinuousClock.now
        for session in 0..<500 {
            let original = root.appendingPathComponent("source-\(session).mp3")
            try journal.append(.init(originalPath: original.path,
                backupPath: root.appendingPathComponent("session-\(session)/copy.mp3").path,
                date: Date(), size: 1, sha256: nil, reason: "test"))
        }
        try journal.record(original: origin, backup: copy, size: 1, reason: "test")
        let lookup = ContinuousClock.now
        for _ in 0..<50 {
            #expect(BackupHistory.versions(of: origin, journal: journal).map(\.entry.backupPath) == [copy.path])
        }
        print("Windows-Journal: 501 Einträge in \(lookup - started), 50 Abfragen in \(ContinuousClock.now - lookup)")
        #expect(journal.rawEntries().count == 501)
    }

    @Test("Windows E1 Sicherungsspeicher: Sitzungs-Isolation, Exit-Cleanup und Absturz-Erhalt")
    func windowsSessionBackupLifecycle() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-p2-session-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let backupsRoot = root.appendingPathComponent("Backups", isDirectory: true)
        let journal = BackupJournal(url: root.appendingPathComponent("backup-journal.json"))
        let media = root.appendingPathComponent("song.txt")
        try Data("original-bytes-v1".utf8).write(to: media)

        let sessionA = TrashBackup(journal: journal, windowsBackupRoot: backupsRoot)
        let sessionB = TrashBackup(journal: journal, windowsBackupRoot: backupsRoot)
        sessionA.isEnabled = true
        sessionB.isEnabled = true

        try sessionA.backUp(media, reason: BackupReason.save)
        try sessionB.backUp(media, reason: BackupReason.save)

        let foldersA = sessionA.currentFolders
        let foldersB = sessionB.currentFolders
        #expect(foldersA.count == 1 && foldersB.count == 1)
        // Parallele Sitzungen teilen niemals denselben Sicherungsordner.
        #expect(foldersA[0].path.lowercased() != foldersB[0].path.lowercased())

        // Reguläres Beenden von Sitzung A räumt ausschließlich A auf; B bleibt erhalten (Absturz/CLI).
        let removed = sessionA.cleanUpSessionOnExit()
        #expect(removed == 1)
        #expect(!FileManager.default.fileExists(atPath: foldersA[0].path))
        #expect(FileManager.default.fileExists(atPath: foldersB[0].path))

        // Restore aus verbliebener Sicherung B stellt Original byte-identisch wieder her.
        try Data("modified-bytes-v2".utf8).write(to: media)
        let versions = BackupHistory.versions(of: media, journal: journal)
        #expect(versions.count == 1)
        sessionB.isEnabled = false
        try BackupHistory.restore(versions[0], expecting: FileState.current(of: media),
                                  backup: sessionB, requireBackup: true)
        #expect(journal.liveEntries().count == 2)
        let foreign = foldersB[0].appendingPathComponent("foreign.txt")
        try Data("keep".utf8).write(to: foreign)
        #expect(sessionB.cleanUpSessionOnExit() == 0)
        #expect(try Data(contentsOf: foreign) == Data("keep".utf8))
        #expect(journal.liveEntries().isEmpty)
        #expect(try String(decoding: Data(contentsOf: media), as: UTF8.self) == "original-bytes-v1")
    }
    #endif
}
