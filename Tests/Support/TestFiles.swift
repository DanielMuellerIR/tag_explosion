// Dateihelfer für Tests, die plattformabhängige Foundation-Lücken umgehen.
import Foundation
#if canImport(Glibc)
import Glibc
#elseif os(Windows)
import WinSDK
#endif

public enum TestFiles {
    /// Ersetzt `url` atomar durch `replacement` — so wie ein fremdes Programm
    /// eine Datei austauscht (neue Inode, gleicher Pfad). Unter macOS über
    /// `replaceItemAt`; Linux-Foundation wirft dort „file doesn't exist",
    /// deshalb dort ein direktes `rename(2)`, das dasselbe bewirkt.
    @discardableResult
    public static func replaceAtomically(_ url: URL, with replacement: URL) throws -> URL {
        #if canImport(Darwin)
        return try FileManager.default.replaceItemAt(url, withItemAt: replacement) ?? url
        #elseif os(Windows)
        let src = replacement.withUnsafeFileSystemRepresentation { String(cString: $0!) }
        let dst = url.withUnsafeFileSystemRepresentation { String(cString: $0!) }
        let ok = src.withCString(encodedAs: UTF16.self) { wSrc in
            dst.withCString(encodedAs: UTF16.self) { wDst in
                MoveFileExW(wSrc, wDst, DWORD(MOVEFILE_REPLACE_EXISTING) | DWORD(MOVEFILE_WRITE_THROUGH))
            }
        }
        guard ok else {
            throw NSError(domain: "Win32Error", code: Int(GetLastError()),
                          userInfo: [NSFilePathErrorKey: url.path])
        }
        return url
        #else
        guard rename(replacement.path, url.path) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno),
                          userInfo: [NSFilePathErrorKey: url.path])
        }
        return url
        #endif
    }

    /// Setzt oder löscht den Schreibschutz einer Testdatei plattformgerecht:
    /// POSIX `0o444`/`0o644` unter macOS/Linux, `FILE_ATTRIBUTE_READONLY` unter Windows.
    public static func setReadOnly(_ url: URL, _ readOnly: Bool) throws {
        #if os(Windows)
        let path = url.withUnsafeFileSystemRepresentation { String(cString: $0!) }
        let ok = path.withCString(encodedAs: UTF16.self) { wide -> Bool in
            let current = GetFileAttributesW(wide)
            guard current != INVALID_FILE_ATTRIBUTES else { return false }
            let updated = readOnly
                ? (current | DWORD(FILE_ATTRIBUTE_READONLY))
                : (current & ~DWORD(FILE_ATTRIBUTE_READONLY))
            return SetFileAttributesW(wide, updated)
        }
        guard ok else {
            throw NSError(domain: "Win32Error", code: Int(GetLastError()),
                          userInfo: [NSFilePathErrorKey: url.path])
        }
        #else
        try FileManager.default.setAttributes([.posixPermissions: readOnly ? 0o444 : 0o644],
                                              ofItemAtPath: url.path)
        #endif
    }

    /// Legt einen echten Hardlink an (`CreateHardLinkW` unter Windows, da
    /// `FileManager.linkItem` unter Swift-Windows einen Symlink anlegen kann).
    public static func createHardLink(at linkURL: URL, to targetURL: URL) throws {
        #if os(Windows)
        let linkPath = linkURL.withUnsafeFileSystemRepresentation { String(cString: $0!) }
        let targetPath = targetURL.withUnsafeFileSystemRepresentation { String(cString: $0!) }
        let ok = linkPath.withCString(encodedAs: UTF16.self) { wLink in
            targetPath.withCString(encodedAs: UTF16.self) { wTarget in
                CreateHardLinkW(wLink, wTarget, nil)
            }
        }
        guard ok else {
            throw NSError(domain: "Win32Error", code: Int(GetLastError()),
                          userInfo: [NSFilePathErrorKey: linkURL.path])
        }
        #else
        try FileManager.default.linkItem(at: targetURL, to: linkURL)
        #endif
    }

    /// Prüft, ob eine Testdatei schreibgeschützt markiert ist.
    public static func isReadOnly(_ url: URL) throws -> Bool {
        #if os(Windows)
        let path = url.withUnsafeFileSystemRepresentation { String(cString: $0!) }
        let attrs = path.withCString(encodedAs: UTF16.self) { GetFileAttributesW($0) }
        guard attrs != INVALID_FILE_ATTRIBUTES else {
            throw NSError(domain: "Win32Error", code: Int(GetLastError()),
                          userInfo: [NSFilePathErrorKey: url.path])
        }
        return (attrs & DWORD(FILE_ATTRIBUTE_READONLY)) != 0
        #else
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        return mode?.intValue == 0o444
        #endif
    }
}
