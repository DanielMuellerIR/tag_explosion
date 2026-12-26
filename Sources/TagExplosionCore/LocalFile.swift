import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif os(Windows)
import WinSDK
#endif

/// Prüft Metadaten, bevor eine Probe die Datei öffnet. Dateigröße oder
/// belegte Blöcke allein unterscheiden Platzhalter und Sparse-Dateien nicht.
public enum LocalFile {
    public static func requireAvailable(_ url: URL) throws {
        guard url.isFileURL else { throw TagError.cannotOpen(path: url.path) }
        if isPlaceholderName(url) { throw TagError.notLocallyAvailable(path: url.path) }
        let target = MediaFormats.canonicalFileURL(url)
        if isPlaceholderName(target) { throw TagError.notLocallyAvailable(path: url.path) }
        #if canImport(Darwin)
        var metadata = stat()
        if lstat(target.path, &metadata) == 0,
           metadata.st_flags & UInt32(SF_DATALESS) != 0 {
            throw TagError.notLocallyAvailable(path: url.path)
        }
        #elseif os(Windows)
        if WindowsPlatform.isCloudPlaceholder(url.path) || WindowsPlatform.isCloudPlaceholder(target.path) {
            throw TagError.notLocallyAvailable(path: url.path)
        }
        #endif
    }

    public static func requireReadable(_ url: URL) throws {
        try requireAvailable(url)
        #if os(Windows)
        let target = MediaFormats.canonicalFileURL(url)
        guard WindowsPlatform.isRegularFile(target.path) else {
            throw TagError.cannotOpen(path: url.path)
        }
        #else
        var metadata = stat()
        guard fstatat(AT_FDCWD, url.path, &metadata, 0) == 0,
              metadata.st_mode & S_IFMT == S_IFREG else {
            throw TagError.cannotOpen(path: url.path)
        }
        #endif
    }

    static func prefix(of url: URL, limit: Int, offset: UInt64 = 0) throws -> Data {
        try withReadableHandle(at: url) { handle in
            if offset != 0 { try handle.seek(toOffset: offset) }
            return try handle.read(upToCount: limit) ?? Data()
        }
    }

    static func withReadableHandle<Value>(at url: URL, _ read: (FileHandle) throws -> Value) throws -> Value {
        let target = MediaFormats.canonicalFileURL(url)
        try requireReadable(url)
        #if os(Windows)
        return try WindowsPlatform.withReadableHandle(at: url, target: target, read)
        #else
        // Ein zwischenzeitlich eingesetztes FIFO darf hier niemals blockieren.
        let descriptor = open(target.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
        guard descriptor >= 0 else { throw TagError.cannotOpen(path: url.path) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var metadata = stat()
        guard fstat(descriptor, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFREG else {
            throw TagError.cannotOpen(path: url.path)
        }
        #if canImport(Darwin)
        if metadata.st_flags & UInt32(SF_DATALESS) != 0 {
            throw TagError.notLocallyAvailable(path: url.path)
        }
        #endif
        return try read(handle)
        #endif
    }

    private static func isPlaceholderName(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        #if canImport(Darwin)
        return ext == "nextcloud" || (ext == "icloud" && url.lastPathComponent.hasPrefix("."))
        #else
        return ext == "nextcloud"
        #endif
    }
}
