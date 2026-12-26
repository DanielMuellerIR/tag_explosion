import Foundation
import TagExplosionTestSupport
import Testing
@testable import TagExplosionCore

@Suite("Windows-Werkzeuge, Proxy & Validatoren (P3)")
struct WindowsP3ToolsTests {

    @Test("WindowsLookupProxy parst Windows-Proxy-Listen korrekt nach Schema")
    func windowsProxyParsing() {
        let single = WindowsLookupProxy.parseProxyList("proxy.example:8080", for: "https")
        #expect(single == [CurlLookupProxy(address: "http://proxy.example:8080")])

        let perScheme = WindowsLookupProxy.parseProxyList(
            "http=proxy-http:8080;https=proxy-https:8443;socks=socks.local:1080",
            for: "https"
        )
        #expect(perScheme == [
            CurlLookupProxy(address: "http://proxy-https:8443"),
            CurlLookupProxy(address: "socks5h://socks.local:1080"),
        ])

        let httpRoutes = WindowsLookupProxy.parseProxyList(
            "http=proxy-http:8080;https=proxy-https:8443",
            for: "http"
        )
        #expect(httpRoutes == [CurlLookupProxy(address: "http://proxy-http:8080")])

        let explicitURL = WindowsLookupProxy.parseProxyList("https://secure.proxy:3128", for: "https")
        #expect(explicitURL == [CurlLookupProxy(address: "https://secure.proxy:3128")])

        let empty = WindowsLookupProxy.parseProxyList("   ", for: "https")
        #expect(empty == [CurlLookupProxy(address: "")])
    }

    @Test("KoSIT-Komponentenliste enthält windows-x86_64 und passt zu trustedInventorySHA256")
    func kositLockfileContainsWindowsRuntimeAndMatchesDigest() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let lockURL = repoRoot.appendingPathComponent("licenses/validation/components.lock.json")
        let data = try Data(contentsOf: lockURL)
        #expect(validationDigest(data) == InvoiceValidationRuleSet.trustedInventorySHA256)

        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let runtimes = try #require(json["runtimeTreeSHA256"] as? [String: String])
        #expect(runtimes["windows-x86_64"] == "f753f1bce3b43741a6e3ab065658aba83a380b5dffff7eb2db233db938eb9481")
        #expect(runtimes["macos-arm64"] != nil)
        #expect(runtimes["linux-x86_64"] != nil)
    }

    @Test("ExifTool-Argfile-Vorbereitung aktiviert UTF-8-Dateinamen, belässt -config auf CLI und lagert mehrzeilige Werte aus")
    func exifToolWindowsArgfilePreparation() throws {
        var writtenValues: [String] = []
        let invocation = try ExifTool.prepareWindowsInvocation([
            "-config",
            "",
            "-use",
            "MWG",
            "-XMP-dc:Title=日本語 🎵",
            "-MWG:Description=Zeile 1\nZeile 2",
            "-MWG:Keywords+=Stichwort\r\nUmbruch",
            #"C:\tmp\Über_日本語_🎵.jpg"#,
        ]) { value in
            writtenValues.append(value)
            return #"C:\temp\val-\#(writtenValues.count).txt"#
        }
        #expect(invocation.cliPrefix == ["-config", ""])
        #expect(invocation.argfileLines == [
            "-charset",
            "filename=UTF8",
            "-use",
            "MWG",
            "-XMP-dc:Title=日本語 🎵",
            #"-MWG:Description<=C:\temp\val-1.txt"#,
            #"-MWG:Keywords+<=C:\temp\val-2.txt"#,
            #"C:\tmp\Über_日本語_🎵.jpg"#,
        ])
        #expect(writtenValues == ["Zeile 1\nZeile 2", "Stichwort\r\nUmbruch"])
    }

    @Test("Proxy-Umgebungsvariablen gelten schemaabhängig")
    func proxyEnvironmentMatchesScheme() {
        #expect(!WindowsLookupProxy.hasExplicitEnvironmentProxy(for: "https", in: ["HTTP_PROXY": "http://p:8080"]))
        #expect(WindowsLookupProxy.hasExplicitEnvironmentProxy(for: "http", in: ["http_proxy": "http://p:8080"]))
        #expect(WindowsLookupProxy.hasExplicitEnvironmentProxy(for: "https", in: ["HTTPS_PROXY": "http://p:8443"]))
        #expect(WindowsLookupProxy.hasExplicitEnvironmentProxy(for: "https", in: ["All_Proxy": "socks5://p:1080"]))
    }

    @Test("Laufwerksübergreifende Windows-Pfade liefern keinen relativen Archivpfad")
    func crossVolumeWindowsPathsHaveNoRelativePath() {
        #expect(TagArchiveIO.windowsVolumeRoot(of: #"C:\Musik\a.mp3"#) == "c:")
        #expect(TagArchiveIO.windowsVolumeRoot(of: "/E:/Exfat/a.mp3") == "e:")
        #expect(TagArchiveIO.windowsVolumeRoot(of: #"\\Server\Share\a.mp3"#) == "//server/share")
        #expect(TagArchiveIO.windowsVolumeRoot(of: "/Users/test/a.mp3") == nil)

        let onC = URL(fileURLWithPath: "/C:/Musik/archiv")
        let onE = URL(fileURLWithPath: "/E:/exfat/lied.mp3")
        #expect(TagArchiveIO.tryRelativePath(of: onE, to: onC) == nil)
    }

    @Test("Entfernen von Umgebungsvariablen arbeitet unter allen Systemen case-insensitiv")
    func caseInsensitiveEnvironmentRemoval() {
        let cleaned = ExternalToolRunner.removingEnvironmentVariables(
            namedCaseInsensitive: ["JAVA_TOOL_OPTIONS", "CLASSPATH"],
            from: [
                "PATH": "/usr/bin",
                "java_tool_options": "-Xmx16m",
                "ClassPath": "/evil.jar",
                "LANG": "en_US.UTF-8",
            ]
        )
        #expect(cleaned == ["PATH": "/usr/bin", "LANG": "en_US.UTF-8"])
    }

    @Test("ExifTool-Argfile trennt auch Werte mit führendem kombinierendem Zeichen und lehnt rohe Umbrüche ab")
    func exifToolArgfileCombiningCharacterAndRawNewlineRejection() throws {
        var written: [String] = []
        let combiningArg = "-XMP-dc:Description=\u{0301}Zeile 1\r\n-P\nZeile 2"
        let lines = try ExifTool.prepareWindowsArgfileLines([combiningArg]) { value in
            written.append(value)
            return "C:\\Temp\\val-\(written.count).txt"
        }
        #expect(written == ["\u{0301}Zeile 1\r\n-P\nZeile 2"])
        #expect(lines.contains("-XMP-dc:Description<=C:\\Temp\\val-1.txt"))
        #expect(lines.allSatisfy { !$0.unicodeScalars.contains(where: { $0 == "\n" || $0 == "\r" }) })

        #expect(throws: TagError.self) {
            _ = try ExifTool.prepareWindowsArgfileLines(["/pfad/mit\numbruch.jpg"]) { _ in "C:\\Temp\\v.txt" }
        }
    }

    @Test("Archiv-Zielprüfung respektiert case-sensitive NTFS-Verzeichnisse und unbekannte Semantik (fail-closed)")
    func archiveTargetsRespectPerDirectoryCaseSensitivity() {
        // Case-insensitiver Standardordner: Musik und musik gelten als gleich.
        #expect(TagArchiveIO.isDescendantPath(
            "/C:/musik/album/track.mp3",
            of: "/C:/Musik",
            caseSensitivity: { _ in false }
        ))
        // Case-sensitives NTFS-Verzeichnis oder unklare Abfrage (nil):
        // Musik != musik -> externe Freigabe bleibt zwingend!
        #expect(!TagArchiveIO.isDescendantPath(
            "/C:/musik/album/track.mp3",
            of: "/C:/Musik",
            caseSensitivity: { _ in true }
        ))
        #expect(!TagArchiveIO.isDescendantPath(
            "/C:/musik/album/track.mp3",
            of: "/C:/Musik",
            caseSensitivity: { _ in nil }
        ))
        #expect(TagArchiveIO.tryRelativePath(
            of: "/C:/musik/track.mp3",
            to: "/C:/Musik",
            caseSensitivity: { _ in true }
        ) == "../musik/track.mp3")
        #expect(TagArchiveIO.canonicalPathKey("/C:/Musik/A.mp3", caseSensitivity: { _ in true })
                != TagArchiveIO.canonicalPathKey("/C:/musik/a.mp3", caseSensitivity: { _ in true }))
    }

    #if os(Windows)
    @Test("Windows Job Objects beenden auch Enkelprozesse mit offenen Ausgabepipes", .timeLimit(.minutes(1)))
    func windowsJobObjectTerminatesGrandchildWithInheritedPipe() throws {
        let python = try #require(TestProcessTools.pythonExecutable())
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-win-job-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let pidFile = root.appendingPathComponent("grandchild.pid")
        // Kind startet einen Enkel, der stdout erbt und 30 s schläft.
        // Ohne Job Object bliebe drainGroup.wait() auf dem offenen Pipe-Ende hängen.
        let script = """
        import pathlib, subprocess, sys, time
        child = subprocess.Popen(
            [sys.executable, "-c", "import time; time.sleep(30)"],
            stdout=sys.stdout,
            stderr=sys.stderr,
        )
        pathlib.Path(sys.argv[1]).write_text(str(child.pid), encoding="utf-8")
        sys.stdout.write("ready\\n")
        sys.stdout.flush()
        time.sleep(30)
        """
        let start = ContinuousClock.now
        #expect(throws: ExternalToolRunner.ProcessTimeoutError.exceeded) {
            _ = try ExternalToolRunner.run(python, ["-c", script, pidFile.path], processTimeout: 0.4)
        }
        let elapsed = start.duration(to: .now)
        #expect(elapsed < .seconds(3))
        // Die PID-Datei muss vom Kind angelegt worden sein, sonst wurde der Enkel nicht geprüft.
        let pidText = try String(contentsOf: pidFile, encoding: .utf8)
        let pid = try #require(UInt32(pidText.trimmingCharacters(in: .whitespacesAndNewlines)))
        let check = try ExternalToolRunner.run(
            python,
            ["-c", "import ctypes, sys; h = ctypes.windll.kernel32.OpenProcess(0x1000, False, int(sys.argv[1])); code = ctypes.c_ulong(0); alive = bool(h and ctypes.windll.kernel32.GetExitCodeProcess(h, ctypes.byref(code)) and code.value == 259); (h and ctypes.windll.kernel32.CloseHandle(h)); sys.stdout.write('alive' if alive else 'dead')", String(pid)],
            processTimeout: 5
        )
        #expect(String(decoding: check, as: UTF8.self) == "dead")
    }

    @Test("Parallele Windows-Prozessstarts vererben sich keine fremden Pipe-Handles", .timeLimit(.minutes(1)))
    func windowsParallelSpawnsIsolatePipeHandles() async throws {
        let python = try #require(TestProcessTools.pythonExecutable())
        // Ein laufender 3-Sekunden-Prozess darf niemals die Ausgabepipe eines
        // parallel gestarteten kurzen Prozesses offen halten.
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                _ = try ExternalToolRunner.run(python, ["-c", "import time; time.sleep(3)"], processTimeout: 10)
            }
            try await Task.sleep(for: .milliseconds(50))
            group.addTask {
                let start = ContinuousClock.now
                let out = try ExternalToolRunner.run(python, ["-c", "print('fast')"], processTimeout: 5)
                let duration = start.duration(to: .now)
                #expect(String(decoding: out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) == "fast")
                #expect(duration < .seconds(2))
            }
            try await group.waitForAll()
        }
    }

    @Test("Windows CreateProcessW-Quoting erhält Sonderzeichen, Backslashes und Unicode exakt")
    func windowsProcessQuotingAndUnicodeRoundtrip() throws {
        let python = try #require(TestProcessTools.pythonExecutable())
        let expected = [
            "mit leerzeichen",
            "\"anfuehrungszeichen\"",
            #"pfad\mit\ende\"#,
            #"doppelt\\vor\"quote"#,
            "Äöüß 日本語 🎵",
            "",
        ]
        let out = try ExternalToolRunner.run(
            python,
            ["-c", "import json, sys; sys.stdout.buffer.write(json.dumps(sys.argv[1:], ensure_ascii=False).encode('utf-8'))"] + expected,
            processTimeout: 10
        )
        let decoded = try JSONDecoder().decode([String].self, from: out)
        #expect(decoded == expected)
    }

    @Test("Windows WIC CoverTools wandelt PNG mit Alpha nach JPEG und JPEG nach PNG ohne ImageMagick")
    func windowsWICCoverConversionRoundtrip() throws {
        #expect(CoverTools.isConversionAvailable)
        let pngData = try Fixtures.coverData("cover-alpha.png")
        let jpeg = try WindowsPlatform.wicConvert(pngData, maxPixelSize: 32, format: .jpeg, jpegQuality: 0.85)
        let jpegInfo = CoverTools.analyze(jpeg)
        #expect(jpegInfo.mimeType == "image/jpeg")
        #expect(jpegInfo.pixelWidth == 32)
        #expect(jpegInfo.pixelHeight == 32)

        let pngBack = try WindowsPlatform.wicConvert(jpeg, maxPixelSize: 16, format: .png, jpegQuality: 0.9)
        let pngInfo = CoverTools.analyze(pngBack)
        #expect(pngInfo.mimeType == "image/png")
        #expect(pngInfo.pixelWidth == 16)
        #expect(pngInfo.pixelHeight == 16)
    }

    @Test("Windows WinHTTP System-Proxy-Auflösung läuft ohne Absturz")
    func windowsSystemProxyResolution() throws {
        let routes = try WindowsLookupProxy.systemRoutes(
            for: URL(string: "https://musicbrainz.org/ws/2/")!,
            isCancelled: { false }
        )
        #expect(!routes.isEmpty)
    }
    #endif
}
