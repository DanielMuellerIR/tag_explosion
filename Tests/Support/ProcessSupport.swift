// Gemeinsame Prozessausführung für Core- und CLI-Integrationstests.
import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif os(Windows)
import WinSDK
#endif

public struct CapturedProcessResult: Sendable {
    public let status: Int32
    public let stdout: String
    public let stderr: String
}

public enum TestProcessError: Error {
    case timedOut(executable: String)
    case missingCLI(beside: String)
}

public enum TestProcessTools {
    /// Sucht eine ausführbare Python-3-Laufzeit im PATH (für plattformneutrale
    /// Prozess-, Fixture- und Limit-Tests unter Windows).
    public static func pythonExecutable() -> String? {
        let env = ProcessInfo.processInfo.environment
        #if os(Windows)
        let pathValue = env["PATH"] ?? env["Path"] ?? ""
        let names = ["python.exe", "python3.exe"]
        let separator: Character = ";"
        #else
        let pathValue = env["PATH"] ?? ""
        let names = ["python3", "python"]
        let separator: Character = ":"
        #endif
        for rawDir in pathValue.split(separator: separator) {
            let dir = rawDir.trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
            if dir.isEmpty { continue }
            #if os(Windows)
            // WindowsApps-Store-Aliases sind keine echten lokalen Binaries.
            if dir.lowercased().contains("\\microsoft\\windowsapps") { continue }
            #endif
            for name in names {
                let candidate = URL(fileURLWithPath: dir).appendingPathComponent(name).path
                if FileManager.default.isExecutableFile(atPath: candidate) {
                    return candidate
                }
            }
        }
        return nil
    }
}

/// Ausgaben landen in eigenen temporären Dateien. Damit können weder volle
/// Pipes noch von Kindprozessen geerbte Pipe-Enden den Test blockieren.
/// Die Frist gilt für den gestarteten Prozess; sie wird nicht als Erfolg gewertet.
public func runCapturedProcess(
    executable: String,
    arguments: [String],
    currentDirectory: URL,
    environment: [String: String] = [:],
    timeout: TimeInterval = 30
) throws -> CapturedProcessResult {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("tagx-process-\(UUID().uuidString)", isDirectory: true)
    #if os(Windows)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    #else
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700])
    #endif
    defer { try? FileManager.default.removeItem(at: directory) }
    let outputURL = directory.appendingPathComponent("stdout")
    let errorURL = directory.appendingPathComponent("stderr")
    try Data().write(to: outputURL)
    try Data().write(to: errorURL)

    #if os(Windows)
    // Foundation.Process unter Windows verschluckt leere Argumente ("") beim
    // Quoting. Direkter CreateProcessW-Aufruf mit exaktem MSVCRT-Quoting
    // erhält leere Strings, Leerzeichen, Backslashes und Unicode verlustfrei.
    func quoteMSVCRT(_ arg: String) -> String {
        if arg.isEmpty { return "\"\"" }
        if !arg.contains(where: { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\u{0B}" || $0 == "\"" }) {
            return arg
        }
        var out = "\""
        var backslashes = 0
        for ch in arg {
            if ch == "\\" {
                backslashes += 1
            } else if ch == "\"" {
                out.append(String(repeating: "\\", count: backslashes * 2 + 1))
                out.append("\"")
                backslashes = 0
            } else {
                if backslashes > 0 {
                    out.append(String(repeating: "\\", count: backslashes))
                    backslashes = 0
                }
                out.append(ch)
            }
        }
        if backslashes > 0 {
            out.append(String(repeating: "\\", count: backslashes * 2))
        }
        out.append("\"")
        return out
    }

    let nativeExe = executable.replacingOccurrences(of: "/", with: "\\")
    let cmdLine = ([nativeExe] + arguments).map(quoteMSVCRT).joined(separator: " ")
    let nativeCwd = currentDirectory.withUnsafeFileSystemRepresentation { String(cString: $0!) }
    let nativeOut = outputURL.withUnsafeFileSystemRepresentation { String(cString: $0!) }
    let nativeErr = errorURL.withUnsafeFileSystemRepresentation { String(cString: $0!) }

    // Case-insensitives Mergen der Umgebung, sortiert für CreateProcessW.
    var mergedEnv: [String: (key: String, value: String)] = [:]
    for (k, v) in ProcessInfo.processInfo.environment { mergedEnv[k.uppercased()] = (k, v) }
    for (k, v) in environment { mergedEnv[k.uppercased()] = (k, v) }
    var envBlock: [UInt16] = []
    for entry in mergedEnv.values.sorted(by: { $0.key.uppercased() < $1.key.uppercased() }) {
        envBlock.append(contentsOf: "\(entry.key)=\(entry.value)".utf16)
        envBlock.append(0)
    }
    envBlock.append(0)

    var sa = SECURITY_ATTRIBUTES()
    sa.nLength = DWORD(MemoryLayout<SECURITY_ATTRIBUTES>.size)
    sa.bInheritHandle = true

    func openOutputHandle(_ path: String) throws -> HANDLE {
        let h: HANDLE? = path.withCString(encodedAs: UTF16.self) { wide in
            CreateFileW(
                wide,
                DWORD(GENERIC_WRITE),
                DWORD(FILE_SHARE_READ) | DWORD(FILE_SHARE_WRITE),
                &sa,
                DWORD(CREATE_ALWAYS),
                DWORD(FILE_ATTRIBUTE_NORMAL),
                nil
            )
        }
        guard let h, h != INVALID_HANDLE_VALUE else {
            throw NSError(domain: "Win32Error", code: Int(GetLastError()))
        }
        return h
    }

    var hOut: HANDLE? = try openOutputHandle(nativeOut)
    defer { if let h = hOut { CloseHandle(h) } }
    var hErr: HANDLE? = try openOutputHandle(nativeErr)
    defer { if let h = hErr { CloseHandle(h) } }
    var hInRead: HANDLE? = nil
    var hInWrite: HANDLE? = nil
    guard CreatePipe(&hInRead, &hInWrite, &sa, 0), let inRead = hInRead, let inWriteInitial = hInWrite else {
        throw NSError(domain: "Win32Error", code: Int(GetLastError()))
    }
    var inWrite: HANDLE? = inWriteInitial
    _ = SetHandleInformation(inWriteInitial, DWORD(HANDLE_FLAG_INHERIT), 0)
    defer { CloseHandle(inRead) }
    defer { if let h = inWrite { CloseHandle(h) } }

    var si = STARTUPINFOW()
    si.cb = DWORD(MemoryLayout<STARTUPINFOW>.size)
    si.dwFlags = DWORD(STARTF_USESTDHANDLES)
    si.hStdInput = inRead
    si.hStdOutput = hOut
    si.hStdError = hErr

    var pi = PROCESS_INFORMATION()
    var cmdUnits = Array(cmdLine.utf16) + [0]
    let created: Bool = nativeExe.withCString(encodedAs: UTF16.self) { wExe in
        nativeCwd.withCString(encodedAs: UTF16.self) { wCwd in
            cmdUnits.withUnsafeMutableBufferPointer { cmdBuf in
                envBlock.withUnsafeMutableBufferPointer { envBuf in
                    CreateProcessW(
                        wExe,
                        cmdBuf.baseAddress,
                        nil,
                        nil,
                        true,
                        DWORD(CREATE_NO_WINDOW) | DWORD(CREATE_UNICODE_ENVIRONMENT),
                        envBuf.baseAddress,
                        wCwd,
                        &si,
                        &pi
                    )
                }
            }
        }
    }
    guard created, let hProcess = pi.hProcess else {
        throw NSError(domain: "Win32Error", code: Int(GetLastError()))
    }
    if let hThread = pi.hThread { CloseHandle(hThread) }
    defer { CloseHandle(hProcess) }
    if let h = inWrite {
        CloseHandle(h)
        inWrite = nil
    }

    let waitMs = DWORD(min(max(timeout * 1000.0, 1.0), Double(DWORD.max - 1)))
    let waitRes = WaitForSingleObject(hProcess, waitMs)
    if waitRes == WAIT_TIMEOUT {
        _ = TerminateProcess(hProcess, 1)
        _ = WaitForSingleObject(hProcess, 2000)
        throw TestProcessError.timedOut(executable: executable)
    }
    var exitCode: DWORD = 0
    _ = GetExitCodeProcess(hProcess, &exitCode)
    if let h = hOut {
        CloseHandle(h)
        hOut = nil
    }
    if let h = hErr {
        CloseHandle(h)
        hErr = nil
    }
    return CapturedProcessResult(
        status: Int32(bitPattern: exitCode),
        stdout: String(decoding: try Data(contentsOf: outputURL), as: UTF8.self),
        stderr: String(decoding: try Data(contentsOf: errorURL), as: UTF8.self)
    )
    #else
    let output = try FileHandle(forWritingTo: outputURL)
    defer { try? output.close() }
    let errors = try FileHandle(forWritingTo: errorURL)
    defer { try? errors.close() }

    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    process.currentDirectoryURL = currentDirectory
    process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, override in override }
    process.standardOutput = output
    process.standardError = errors
    let exited = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in exited.signal() }
    try process.run()
    if exited.wait(timeout: .now() + timeout) == .timedOut {
        if process.isRunning { process.terminate() }
        if exited.wait(timeout: .now() + 1) == .timedOut, process.isRunning {
            // Nur das von diesem Aufruf gestartete und noch laufende Kind.
            kill(process.processIdentifier, SIGKILL)
            process.waitUntilExit()
        }
        throw TestProcessError.timedOut(executable: executable)
    }
    try? output.close()
    try? errors.close()
    return CapturedProcessResult(status: process.terminationStatus,
        stdout: String(decoding: try Data(contentsOf: outputURL), as: UTF8.self),
        stderr: String(decoding: try Data(contentsOf: errorURL), as: UTF8.self))
    #endif
}

private final class TestBundleMarker: NSObject {}

public enum TagxTestProcess {
    public static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private static let executable: Result<URL, any Error> = Result {
        // Swift Testing kann unter einem SwiftPM-Helfer laufen; argv[0]
        // bezeichnet dann nicht das Testbinary. Die Markerklasse liegt im
        // geladenen Testbundle und liefert dessen tatsächlichen Buildordner.
        let bundle = Bundle(for: TestBundleMarker.self).bundleURL
        #if os(Windows)
        let executableName = "tagx.exe"
        let searchDirs = [
            bundle,
            bundle.deletingLastPathComponent(),
            URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent(),
        ]
        for dir in searchDirs {
            let candidate = dir.appendingPathComponent(executableName)
            if FileManager.default.isExecutableFile(atPath: candidate.path) {
                return candidate
            }
        }
        throw TestProcessError.missingCLI(beside: bundle.path)
        #else
        #if os(macOS)
        let directory = bundle.deletingLastPathComponent()
        #else
        // Corelibs-Foundation liefert das Verzeichnis des Testbinarys direkt.
        let directory = bundle
        #endif
        let candidate = directory.appendingPathComponent("tagx")
        guard FileManager.default.isExecutableFile(atPath: candidate.path) else {
            throw TestProcessError.missingCLI(beside: bundle.path)
        }
        return candidate
        #endif
    }

    public static func binaryURL() throws -> URL { try executable.get() }
}

/// Führt das durch die Testtarget-Abhängigkeit gebaute CLI aus.
public func runTagx(arguments: [String], environment: [String: String] = [:]) throws -> CapturedProcessResult {
    try runCapturedProcess(executable: TagxTestProcess.binaryURL().path,
        arguments: arguments, currentDirectory: TagxTestProcess.repoRoot, environment: environment)
}
