import Foundation
import TagExplosionApplication
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif os(Windows)
import ucrt
import WinSDK
#endif

@main
struct DesktopMain {
    @MainActor static func main() async {
        #if os(Windows)
        // Verhindert CRLF-Übersetzung (\n -> \r\n) und Ctrl-Z-EOF auf JSONL-Pipes.
        _ = _setmode(0, _O_BINARY)
        _ = _setmode(1, _O_BINARY)
        let descriptor = _dup(1)
        guard descriptor >= 0, _dup2(2, 1) >= 0 else { exit(2) }
        _ = _setmode(descriptor, _O_BINARY)
        let output = DesktopOutput(descriptor: descriptor)
        #else
        let descriptor = dup(STDOUT_FILENO)
        guard descriptor >= 0, dup2(STDERR_FILENO, STDOUT_FILENO) >= 0 else { exit(2) }
        let output = DesktopOutput(handle: FileHandle(fileDescriptor: descriptor, closeOnDealloc: true))
        #endif
        let service = DesktopService(version: TagxBuildInfo.version)
        var failed = false
        await withTaskGroup(of: Void.self) { group in
            var framer = DesktopFramer()
            var outstanding = 0
            do {
                while let chunk = try await BlockingInput.read(), !chunk.isEmpty {
                    for line in try framer.append(chunk) {
                        let request = try JSONDecoder().decode(DesktopRequest.self, from: line)
                        if outstanding >= 64 {
                            await group.next()
                            outstanding -= 1
                        }
                        outstanding += 1
                        group.addTask {
                            let response = await service.handle(request)
                            await output.send(response)
                        }
                    }
                }
            } catch { failed = true }
            // EOF oder ein Protokollfehler schneidet keine bereits angenommene
            // Dateiersetzung ab. Alle Aufträge werden vor dem Prozessende geerntet.
            await group.waitForAll()
        }
        #if os(Windows)
        await output.close()
        #endif
        if failed { exit(2) }
    }
}

private actor DesktopOutput {
    #if os(Windows)
    private var descriptor: Int32
    init(descriptor: Int32) { self.descriptor = descriptor }
    func close() {
        if descriptor >= 0 {
            _ = _close(descriptor)
            descriptor = -1
        }
    }
    #else
    let handle: FileHandle
    init(handle: FileHandle) { self.handle = handle }
    #endif
    func send(_ response: DesktopResponse) {
        do {
            var bytes = try JSONEncoder().encode(response)
            if bytes.count > DesktopFramer.maximumBytes {
                // Ein zu großer Bericht darf die Engine und ihre Editierpuffer
                // nicht beenden; der Aufrufer erhält einen strukturierten Fehler.
                bytes = Data("{\"id\":\(response.id),\"error\":{\"code\":\"message_too_large\",\"message\":\"Response exceeds the IPC size limit\"}}".utf8)
            }
            bytes.append(10)
            #if os(Windows)
            guard descriptor >= 0 else { throw CocoaError(.fileWriteUnknown) }
            try bytes.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                var offset = 0
                while offset < raw.count {
                    let remaining = UInt32(min(raw.count - offset, 65_536))
                    let written = _write(descriptor, base.advanced(by: offset), remaining)
                    guard written > 0 else { throw CocoaError(.fileWriteUnknown) }
                    offset += Int(written)
                }
            }
            #else
            try handle.write(contentsOf: bytes)
            #endif
        } catch { FileHandle.standardError.write(Data("Tag Explosion engine: disconnected output\n".utf8)) }
    }
}

private enum BlockingInput {
    static func read() async throws -> Data? {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                var buffer = [UInt8](repeating: 0, count: 65_536)
                while true {
                    #if canImport(Darwin)
                    let count = Darwin.read(STDIN_FILENO, &buffer, buffer.count)
                    #elseif canImport(Glibc)
                    let count = Glibc.read(STDIN_FILENO, &buffer, buffer.count)
                    #elseif os(Windows)
                    let count = Int(_read(0, &buffer, UInt32(buffer.count)))
                    #endif
                    if count >= 0 {
                        continuation.resume(returning: count == 0 ? nil : Data(buffer.prefix(count)))
                        return
                    }
                    if errno == EINTR { continue }
                    continuation.resume(throwing: CocoaError(.fileReadUnknown))
                    return
                }
            }
        }
    }
}
