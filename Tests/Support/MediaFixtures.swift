import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif os(Windows)
import WinSDK
#endif

/// Ein Fixture-Aufbau je Testprozess; die Dateisperre koordiniert zusätzlich
/// gleichzeitig gestartete Core-, CLI- und App-Testprozesse.
public enum MediaTestFixtures {
    private static let generated: Result<URL, any Error> = Result {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let folder = root.appendingPathComponent("Tests/TagExplosionCoreTests/Fixtures/generated")
        #if os(Windows)
        let generator = root.appendingPathComponent("Tests/TagExplosionCoreTests/Fixtures/generate_fixtures.py")
        #else
        let generator = root.appendingPathComponent("Tests/TagExplosionCoreTests/Fixtures/generate_fixtures.sh")
        #endif
        return try prepare(directory: folder, generator: generator)
    }

    /// Gleicher Einstieg für die Prozess- und Fehlernachweise mit einem kleinen
    /// kontrollierten Generator statt eines zweiten vollständigen Mediensatzes.
    static func prepare(directory folder: URL, generator: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #if os(Windows)
        let lockURL = folder.appendingPathComponent(".generation.lock")
        let lockPath = lockURL.withUnsafeFileSystemRepresentation { String(cString: $0!) }
        let handle: HANDLE? = lockPath.withCString(encodedAs: UTF16.self) { wide in
            CreateFileW(
                wide,
                DWORD(GENERIC_READ) | DWORD(GENERIC_WRITE),
                DWORD(FILE_SHARE_READ) | DWORD(FILE_SHARE_WRITE),
                nil,
                DWORD(OPEN_ALWAYS),
                DWORD(FILE_ATTRIBUTE_NORMAL),
                nil
            )
        }
        guard let handle, handle != INVALID_HANDLE_VALUE else { throw FixtureError.lockUnavailable }
        defer { CloseHandle(handle) }
        var overlapped = OVERLAPPED()
        guard LockFileEx(handle, DWORD(LOCKFILE_EXCLUSIVE_LOCK), 0, 1, 0, &overlapped) else {
            throw FixtureError.lockUnavailable
        }
        defer {
            var unlockOverlapped = OVERLAPPED()
            _ = UnlockFileEx(handle, 0, 1, 0, &unlockOverlapped)
        }
        guard let python = TestProcessTools.pythonExecutable() else {
            throw FixtureError.generationFailed(-1, "python not found in PATH")
        }
        let result = try runCapturedProcess(
            executable: python,
            arguments: [generator.path, folder.path],
            currentDirectory: generator.deletingLastPathComponent(),
            timeout: 180
        )
        #else
        let descriptor = open(folder.appendingPathComponent(".generation.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw FixtureError.lockUnavailable }
        defer { close(descriptor) }
        guard flock(descriptor, LOCK_EX) == 0 else { throw FixtureError.lockUnavailable }
        defer { flock(descriptor, LOCK_UN) }
        let result = try runCapturedProcess(executable: "/bin/sh",
            arguments: [generator.path, folder.path],
            currentDirectory: generator.deletingLastPathComponent(), timeout: 180)
        #endif
        guard result.status == 0 else {
            throw FixtureError.generationFailed(result.status, result.stderr)
        }
        return folder
    }

    public enum FixtureError: Error {
        case lockUnavailable
        case generationFailed(Int32, String)
    }

    public static func directory() throws -> URL { try generated.get() }
    public static var availableDirectory: URL? { try? directory() }
    public static var isAvailable: Bool { availableDirectory != nil }

    /// Nur die Kopie darf ein Test verändern; ihr Ordner gehört seinem Cleanup.
    public static func workingCopy(_ name: String = "sample.mp3") throws -> URL {
        let source = try directory().appendingPathComponent(name)
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-fixture-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent(name)
        do {
            try FileManager.default.copyItem(at: source, to: target)
            return target
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }
}
