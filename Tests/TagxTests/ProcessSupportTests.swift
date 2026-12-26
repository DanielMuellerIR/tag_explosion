import Foundation
import Testing
import TagExplosionTestSupport

@Suite("Test-Prozessausführung")
struct ProcessSupportTests {
    @Test("Prozesshelfer erfasst große stdout- und stderr-Ausgaben vollständig")
    func processHelperCapturesBothStreams() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let byteCount = 1_048_576
        #if os(Windows)
        let python = try #require(TestProcessTools.pythonExecutable())
        let code = "import sys; b = b'\\x00' * \(byteCount); sys.stdout.buffer.write(b); sys.stdout.buffer.flush(); sys.stderr.buffer.write(b); sys.stderr.buffer.flush()"
        let result = try runCapturedProcess(
            executable: python, arguments: ["-c", code], currentDirectory: root)
        #else
        let command = """
        dd if=/dev/zero bs=\(byteCount) count=1 2>/dev/null
        dd if=/dev/zero bs=\(byteCount) count=1 1>&2 2>/dev/null
        """

        let result = try runCapturedProcess(
            executable: "/bin/sh", arguments: ["-c", command], currentDirectory: root)
        #endif

        #expect(result.status == 0)
        #expect(result.stdout.utf8.count == byteCount)
        #expect(result.stderr.utf8.count == byteCount)
    }

    @Test("Ein hängender Testprozess endet mit einem Fristfehler")
    func processDeadline() throws {
        let start = ContinuousClock.now
        #expect(throws: TestProcessError.self) {
            #if os(Windows)
            let python = try #require(TestProcessTools.pythonExecutable())
            try runCapturedProcess(executable: python, arguments: ["-c", "import time; time.sleep(10)"],
                currentDirectory: TagxTestProcess.repoRoot, timeout: 0.05)
            #else
            try runCapturedProcess(executable: "/bin/sleep", arguments: ["10"],
                currentDirectory: TagxTestProcess.repoRoot, timeout: 0.05)
            #endif
        }
        #expect(start.duration(to: .now) < .seconds(3))
    }
}
