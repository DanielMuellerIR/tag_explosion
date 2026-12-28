#if os(Windows)
import CWin32Shim
import Foundation
import WinSDK
import ucrt

/// Win32-Plattformbrücke für TagExplosionCore (P2-Dateisicherheit: NTFS & exFAT).
/// Sämtliche Win32-Aufrufe laufen über `CWin32Shim`, das `GetLastError()`
/// unmittelbar am API-Aufruf erfasst und Langpfade (`\\?\`) automatisch behandelt.
package enum WindowsPlatform {
    /// Windows FILETIME-Epoche (1601-01-01) bis Unix-Epoche (1970-01-01) in 100-ns-Ticks.
    private static let fileTimeUnixEpochTicks: Double = 116_444_736_000_000_000.0
    private static let ticksPerSecond: Double = 10_000_000.0

    enum ExclusiveCreateOutcome {
        case created
        case alreadyExists
    }

    static func nativePath(from path: String) -> String {
        var effective = path
        if effective.hasPrefix("/"), effective.count >= 3 {
            let chars = Array(effective)
            if chars[1].isLetter && chars[2] == ":" {
                effective.removeFirst()
            }
        }
        return effective.replacingOccurrences(of: "/", with: "\\")
    }

    static func withWidePath<T>(_ path: String, _ body: (UnsafePointer<WCHAR>) throws -> T) throws -> T {
        let normalized = nativePath(from: path)
        var utf16 = Array(normalized.utf16)
        utf16.append(0)
        return try utf16.withUnsafeBufferPointer { buffer in
            try body(buffer.baseAddress!)
        }
    }

    static func formatError(_ code: UInt32) -> String {
        var buffer = [CChar](repeating: 0, count: 512)
        tx_win_format_error(code, &buffer, buffer.count)
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        let text = String(decoding: bytes, as: UTF8.self)
        return text.isEmpty ? "Win32 error \(code)" : text
    }

    static func inspect(_ path: String, followSymlinks: Bool = true) -> (info: tx_win_file_info?, error: UInt32) {
        var info = tx_win_file_info()
        var err: UInt32 = 0
        let rc = tx_win_inspect_file(path, followSymlinks ? 1 : 0, &info, &err)
        return rc == 0 ? (info, 0) : (nil, err)
    }

    /// Prüft ohne Öffnen von Inhaltsbytes (kein Cloud-Download).
    static func isCloudPlaceholder(_ path: String) -> Bool {
        if let link = inspect(path, followSymlinks: false).info, link.is_cloud_placeholder != 0 {
            return true
        }
        if let target = inspect(path, followSymlinks: true).info, target.is_cloud_placeholder != 0 {
            return true
        }
        return false
    }

    static func isRegularFile(_ path: String) -> Bool {
        guard let info = inspect(path, followSymlinks: true).info else { return false }
        return info.is_cloud_placeholder == 0 && info.is_directory == 0 && info.is_disk_file != 0
    }

    static func isReadOnly(_ path: String) -> Bool? {
        guard let info = inspect(path, followSymlinks: true).info else { return nil }
        return info.is_readonly != 0
    }

    /// Handle-basierter Dateistempel für NTFS & exFAT:
    /// Auf NTFS/ReFS liefert `FileStamp` zusätzlich `device` (`volume_serial`) und
    /// `inode` (`file_index`). Auf exFAT/FAT bleibt `inode` bewusst `nil`, damit
    /// instabile Dateisystem-Indizes keine falschen Stale-Konflikte auslösen.
    static func fileStamp(of path: String) -> FileStamp? {
        guard let info = inspect(path, followSymlinks: true).info else { return nil }
        guard info.is_cloud_placeholder == 0, info.is_directory == 0, info.is_disk_file != 0 else {
            return nil
        }
        let size = Int64(bitPattern: info.file_size)
        guard size >= 0 else { return nil }
        let modified = (Double(info.mtime_100ns) - fileTimeUnixEpochTicks) / ticksPerSecond
        let device = UInt64(info.volume_serial)
        let inode: UInt64? = (info.has_stable_file_id != 0 && info.file_index != 0)
            ? info.file_index : nil
        return FileStamp(size: size, modified: modified, device: device, inode: inode)
    }

    /// Öffnet eine lokale reguläre Datei lesend und verifiziert Dateityp sowie
    /// Cloud-Verfügbarkeit am tatsächlich geöffneten Handle (ohne Hydratisierung).
    static func withReadableHandle<Value>(
        at url: URL,
        target: URL,
        _ read: (FileHandle) throws -> Value
    ) throws -> Value {
        var rawHandle: UnsafeMutableRawPointer?
        var isCloud: Int32 = 0
        var err: UInt32 = 0
        guard tx_win_open_readonly_regular(target.path, &rawHandle, &isCloud, &err) == 0,
              let opened = rawHandle else {
            if isCloud != 0 {
                throw TagError.notLocallyAvailable(path: url.path)
            }
            throw TagError.cannotOpen(path: url.path)
        }
        let fd = _open_osfhandle(Int(bitPattern: opened), _O_RDONLY | _O_BINARY)
        guard fd >= 0 else {
            tx_win_close_handle(opened)
            throw TagError.cannotOpen(path: url.path)
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        return try read(handle)
    }

    struct ReplaceFailure: Error {
        let error: TagError
        let preserveSourceForRecovery: Bool
    }

    /// Tauscht `destination` gegen `source` aus. Bei temporärer Sharing-/Lock-Violation
    /// ruft die Schleife vor jedem erneuten Versuch `beforeRetry` (Stempel-Neukontrolle!)
    /// auf, damit fremde Änderungen während der Wartezeit nie überschrieben werden.
    static func replaceFile(
        source: URL,
        destination: URL,
        reportedAt: URL? = nil,
        allowMissingDestination: Bool = false,
        preserveSourceOnPartialFailure: Bool = false,
        beforeRetry: () throws -> Void = {}
    ) throws {
        let backoffMilliseconds: [UInt32] = [25, 50, 100, 200, 300, 400]
        let reportURL = reportedAt ?? destination
        for attempt in 0...backoffMilliseconds.count {
            if attempt > 0 {
                Sleep(backoffMilliseconds[attempt - 1])
                try beforeRetry()
            }
            var isSharing: Int32 = 0
            var preserveSource: Int32 = 0
            var err: UInt32 = 0
            if tx_win_replace_file_once(
                source.path,
                destination.path,
                allowMissingDestination ? 1 : 0,
                &isSharing,
                &preserveSource,
                &err
            ) == 0 {
                return
            }
            if isSharing != 0 && attempt < backoffMilliseconds.count {
                continue
            }
            if preserveSourceOnPartialFailure && preserveSource != 0 {
                let reason = "\(formatError(err)); replacement file preserved for recovery at \(source.path)"
                throw ReplaceFailure(
                    error: TagError.fileSystemWriteFailed(path: reportURL.path, reason: reason),
                    preserveSourceForRecovery: true
                )
            }
            throw TagError.fileSystemWriteFailed(path: reportURL.path, reason: formatError(err))
        }
    }

    static func moveExclusive(source: URL, destination: URL, reportedAt: URL? = nil) throws {
        var exists: Int32 = 0
        var err: UInt32 = 0
        guard tx_win_move_exclusive(source.path, destination.path, &exists, &err) == 0 else {
            let reportPath = (reportedAt ?? destination).path
            if exists != 0 {
                throw TagError.fileChangedOnDisk(path: reportPath)
            }
            throw TagError.fileSystemWriteFailed(path: reportPath, reason: formatError(err))
        }
    }

    static func renameFile(source: URL, destination: URL, caseOnlySameFile: Bool) throws {
        var stranded = [CChar](repeating: 0, count: 4096)
        var err: UInt32 = 0
        guard tx_win_rename_file(
            source.path,
            destination.path,
            caseOnlySameFile ? 1 : 0,
            &stranded,
            stranded.count,
            &err
        ) == 0 else {
            let strandedBytes = stranded.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
            let strandedPath = String(decoding: strandedBytes, as: UTF8.self)
            var reason = formatError(err)
            if !strandedPath.isEmpty {
                reason += "; rollback failed, file remains at \(strandedPath)"
            }
            throw TagError.fileSystemWriteFailed(path: destination.path, reason: reason)
        }
    }

    static func actualFileName(_ url: URL) -> String? {
        var name = [CChar](repeating: 0, count: 1024)
        guard tx_win_actual_file_name(url.path, &name, name.count) == 0 else { return nil }
        return String(decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    static func regularFileIdentity(_ url: URL) -> tx_win_file_info? {
        guard let info = inspect(url.path, followSymlinks: false).info,
              info.is_directory == 0, info.is_reparse_point == 0,
              info.is_cloud_placeholder == 0, info.is_disk_file != 0,
              info.has_stable_file_id != 0, info.file_index != 0 else { return nil }
        return info
    }

    static func deleteRegularFile(_ url: URL, expecting identity: tx_win_file_info? = nil) -> Bool {
        var err: UInt32 = 0
        if var identity {
            return tx_win_delete_regular_file(url.path, &identity, &err) == 0
        }
        return tx_win_delete_regular_file(url.path, nil, &err) == 0
    }

    static func removeEmptyDirectory(_ url: URL) -> Bool {
        var err: UInt32 = 0
        return tx_win_remove_empty_dir(url.path, &err) == 0
    }

    static func flushFile(_ url: URL, reportedAt: URL? = nil) throws {
        var err: UInt32 = 0
        guard tx_win_flush_file(url.path, &err) == 0 else {
            throw TagError.fileSystemWriteFailed(
                path: (reportedAt ?? url).path,
                reason: formatError(err)
            )
        }
    }

    static func createExclusiveDirectory(
        at url: URL,
        restrictToOwner: Bool
    ) throws -> ExclusiveCreateOutcome {
        var exists: Int32 = 0
        var err: UInt32 = 0
        if tx_win_create_exclusive_dir(url.path, restrictToOwner ? 1 : 0, &exists, &err) == 0 {
            return .created
        }
        if exists != 0 {
            return .alreadyExists
        }
        throw TagError.fileSystemWriteFailed(path: url.path, reason: formatError(err))
    }

    static func availableBytes(at directory: URL) -> Int64? {
        var available: UInt64 = 0
        var err: UInt32 = 0
        guard tx_win_free_space(directory.path, &available, &err) == 0 else { return nil }
        return available > UInt64(Int64.max) ? Int64.max : Int64(available)
    }

    static func isCaseSensitiveDirectory(_ directory: URL) -> Bool {
        tx_win_is_case_sensitive_dir(directory.path) == 1
    }

    /// Liefert `true` bei nachweislich case-sensitivem NTFS-Verzeichnis,
    /// `false` bei nachweislich case-insensitivem Verzeichnis (inkl. exFAT)
    /// und `nil`, wenn die Eigenschaft nicht sicher abgefragt werden konnte.
    static func directoryCaseSensitivity(_ directory: URL) -> Bool? {
        switch tx_win_is_case_sensitive_dir(directory.path) {
        case 1: return true
        case 0: return false
        default: return nil
        }
    }

    static func localAppDataDirectory(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let local = environment["LOCALAPPDATA"], !local.isEmpty {
            return URL(fileURLWithPath: local, isDirectory: true)
                .appendingPathComponent("TagExplosion", isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("AppData", isDirectory: true)
            .appendingPathComponent("Local", isDirectory: true)
            .appendingPathComponent("TagExplosion", isDirectory: true)
    }

    static func backupsRootDirectory(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        localAppDataDirectory(environment: environment)
            .appendingPathComponent("Backups", isDirectory: true)
    }

    static func fullPath(_ path: String) -> String? {
        try? withWidePath(path) { wide in
            let needed = GetFullPathNameW(wide, 0, nil, nil)
            guard needed > 0 else { return nil }
            var buffer = [WCHAR](repeating: 0, count: Int(needed))
            let written = GetFullPathNameW(wide, needed, &buffer, nil)
            guard written > 0 else { return nil }
            return String(decoding: buffer.prefix(Int(written)), as: UTF16.self)
        }
    }

    package static func executablePath() -> String? {
        var buffer = [WCHAR](repeating: 0, count: 32_768)
        let length = GetModuleFileNameW(nil, &buffer, DWORD(buffer.count))
        guard length > 0, length < DWORD(buffer.count) else { return nil }
        return String(decoding: buffer.prefix(Int(length)), as: UTF16.self)
    }

    // MARK: - Prozesse & Job Objects (P3)

    struct SpawnedProcess: @unchecked Sendable {
        let processHandle: UnsafeMutableRawPointer
        let jobHandle: UnsafeMutableRawPointer
        let stdoutHandle: FileHandle
        let stderrHandle: FileHandle
    }

    static func spawnProcess(
        executable: String,
        arguments: [String],
        environment: [String: String]
    ) throws -> SpawnedProcess {
        let argPointers = arguments.map { _strdup($0) }
        let envStrings = environment.map { "\($0.key)=\($0.value)" }
        let envPointers = envStrings.map { _strdup($0) }
        defer {
            for p in argPointers { free(p) }
            for p in envPointers { free(p) }
        }
        guard argPointers.allSatisfy({ $0 != nil }), envPointers.allSatisfy({ $0 != nil }) else {
            throw TagError.fileSystemWriteFailed(path: executable, reason: "out of memory")
        }
        let cArgs = argPointers.map { UnsafePointer($0) }
        let cEnvs = envPointers.map { UnsafePointer($0) }

        var procHandle: UnsafeMutableRawPointer?
        var jobHandle: UnsafeMutableRawPointer?
        var stdoutRaw: UnsafeMutableRawPointer?
        var stderrRaw: UnsafeMutableRawPointer?
        var err: UInt32 = 0

        let rc = executable.withCString { exeC in
            cArgs.withUnsafeBufferPointer { argsBuf in
                cEnvs.withUnsafeBufferPointer { envBuf in
                    tx_win_spawn_process(
                        exeC,
                        argsBuf.baseAddress,
                        argsBuf.count,
                        envBuf.baseAddress,
                        envBuf.count,
                        &procHandle,
                        &jobHandle,
                        &stdoutRaw,
                        &stderrRaw,
                        &err
                    )
                }
            }
        }
        guard rc == 0,
              let proc = procHandle,
              let job = jobHandle,
              let outPipe = stdoutRaw,
              let errPipe = stderrRaw else {
            if let h = stdoutRaw { tx_win_close_handle(h) }
            if let h = stderrRaw { tx_win_close_handle(h) }
            if let h = jobHandle { tx_win_terminate_job(h); tx_win_close_handle(h) }
            if let h = procHandle { tx_win_close_handle(h) }
            throw NSError(domain: "Win32Process", code: Int(err),
                          userInfo: [NSLocalizedDescriptionKey: formatError(err)])
        }

        let outFD = _open_osfhandle(Int(bitPattern: outPipe), _O_RDONLY | _O_BINARY)
        let errFD = _open_osfhandle(Int(bitPattern: errPipe), _O_RDONLY | _O_BINARY)
        guard outFD >= 0, errFD >= 0 else {
            if outFD >= 0 { _close(outFD) } else { tx_win_close_handle(outPipe) }
            if errFD >= 0 { _close(errFD) } else { tx_win_close_handle(errPipe) }
            tx_win_terminate_job(job)
            tx_win_close_handle(job)
            tx_win_close_handle(proc)
            throw NSError(domain: "Win32Process", code: Int(ERROR_INVALID_HANDLE),
                          userInfo: [NSLocalizedDescriptionKey: "cannot wrap Win32 pipe handle"])
        }

        return SpawnedProcess(
            processHandle: proc,
            jobHandle: job,
            stdoutHandle: FileHandle(fileDescriptor: outFD, closeOnDealloc: true),
            stderrHandle: FileHandle(fileDescriptor: errFD, closeOnDealloc: true)
        )
    }

    static func terminateJob(_ jobHandle: UnsafeMutableRawPointer) {
        tx_win_terminate_job(jobHandle)
    }

    static func waitProcess(_ processHandle: UnsafeMutableRawPointer) throws -> Int32 {
        var exitCode: UInt32 = 0
        var err: UInt32 = 0
        guard tx_win_wait_process(processHandle, &exitCode, &err) == 0 else {
            throw NSError(domain: "Win32Process", code: Int(err),
                          userInfo: [NSLocalizedDescriptionKey: formatError(err)])
        }
        return Int32(bitPattern: exitCode)
    }

    static func closeHandle(_ handle: UnsafeMutableRawPointer) {
        tx_win_close_handle(handle)
    }

    /// Liefert für OpenJDK `java.exe` und ExifTool (`-@`) bei Nicht-ASCII-Pfaden
    /// den 8.3-Kurzpfad, sofern verfügbar; sonst den normalen Windows-Pfad.
    static func asciiSafeToolPath(for url: URL) -> String {
        let native = nativePath(from: url.path)
        if native.utf8.allSatisfy({ $0 < 0x80 }) { return native }
        var buf = [CChar](repeating: 0, count: 4096)
        if tx_win_short_path(native, &buf, buf.count) == 0 {
            let bytes = buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
            let shortPath = String(decoding: bytes, as: UTF8.self)
            if !shortPath.isEmpty { return shortPath }
        }
        return native
    }

    /// Erzeugt ein exklusives, eigentümergeschütztes Arbeitsverzeichnis, dessen
    /// `asciiSafeToolPath` auch bei nichtlateinischen Windows-Benutzernamen und
    /// deaktivierten 8.3-Kurznamen rein ASCII bleibt (für `java.exe` / `exiftool -@`).
    static func createASCIISafeTempDirectory(prefix: String) throws -> URL {
        let defaultTemp = FileManager.default.temporaryDirectory
        var candidates: [URL] = []
        if asciiSafeToolPath(for: defaultTemp).utf8.allSatisfy({ $0 < 0x80 }) {
            candidates.append(defaultTemp)
        }
        let env = ProcessInfo.processInfo.environment
        let envValue: (String) -> String? = { name in
            env[name] ?? env.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
        }
        if let programData = envValue("PROGRAMDATA"), !programData.isEmpty {
            let base = URL(fileURLWithPath: programData, isDirectory: true)
                .appendingPathComponent("TagExplosion", isDirectory: true)
                .appendingPathComponent("Temp", isDirectory: true)
            if asciiSafeToolPath(for: base).utf8.allSatisfy({ $0 < 0x80 }) {
                candidates.append(base)
            }
        }
        if let systemRoot = envValue("SystemRoot") ?? envValue("WINDIR"), !systemRoot.isEmpty {
            let base = URL(fileURLWithPath: systemRoot, isDirectory: true)
                .appendingPathComponent("Temp", isDirectory: true)
            if asciiSafeToolPath(for: base).utf8.allSatisfy({ $0 < 0x80 }) {
                candidates.append(base)
            }
        }
        if !candidates.contains(defaultTemp) {
            candidates.append(defaultTemp)
        }
        var lastError: (any Error)?
        for base in candidates {
            try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
            let dir = base.appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
            do {
                if try createExclusiveDirectory(at: dir, restrictToOwner: true) == .created {
                    return dir
                }
            } catch {
                lastError = error
            }
        }
        if let lastError { throw lastError }
        throw TagError.fileSystemWriteFailed(
            path: defaultTemp.path,
            reason: "cannot create exclusive temporary directory"
        )
    }

    // MARK: - WIC-Cover-Codec (P3)

    static func wicProbe(_ data: Data) -> (width: Int, height: Int, hasAlpha: Bool)? {
        var w: Int32 = 0
        var h: Int32 = 0
        var alpha: Int32 = 0
        let rc = data.withUnsafeBytes { raw -> Int32 in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return -1 }
            return tx_win_wic_probe(base, raw.count, &w, &h, &alpha)
        }
        guard rc == 0, w > 0, h > 0 else { return nil }
        return (Int(w), Int(h), alpha != 0)
    }

    static func wicConvert(
        _ data: Data,
        maxPixelSize: Int?,
        format: CoverTools.OutputFormat,
        jpegQuality: Double
    ) throws -> Data {
        var outBytes: UnsafeMutablePointer<UInt8>?
        var outSize: Int = 0
        var errBuf = [CChar](repeating: 0, count: 256)
        let rc = data.withUnsafeBytes { raw -> Int32 in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return -1 }
            return tx_win_wic_convert(
                base,
                raw.count,
                Int32(maxPixelSize ?? 0),
                format == .png ? 1 : 0,
                jpegQuality,
                &outBytes,
                &outSize,
                &errBuf,
                errBuf.count
            )
        }
        guard rc == 0, let bytes = outBytes, outSize > 0 else {
            if let bytes = outBytes { tx_win_free(bytes) }
            if rc == -2 {
                throw CoverToolError.unsupportedImage
            }
            let msgBytes = errBuf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
            let reason = String(decoding: msgBytes, as: UTF8.self)
            throw CoverToolError.conversionFailed(reason: reason.isEmpty ? "WIC conversion failed" : reason)
        }
        defer { tx_win_free(bytes) }
        return Data(bytes: bytes, count: outSize)
    }

    // MARK: - WinHTTP-Systemproxy (P3)

    static func resolveSystemProxyRaw(for url: URL) throws -> (isDirect: Bool, proxyList: String) {
        var buf = [CChar](repeating: 0, count: 2048)
        var isDirect: Int32 = 1
        var err: UInt32 = 0
        guard tx_win_resolve_proxy(url.absoluteString, &buf, buf.count, &isDirect, &err) == 0 else {
            throw NSError(
                domain: "WinHTTPProxy",
                code: Int(err),
                userInfo: [NSLocalizedDescriptionKey: formatError(err)]
            )
        }
        if isDirect != 0 { return (true, "") }
        let bytes = buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return (false, String(decoding: bytes, as: UTF8.self))
    }
}
#endif
