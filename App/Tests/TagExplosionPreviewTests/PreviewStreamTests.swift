import AVFoundation
import Testing
import TagExplosionCore
import TagExplosionTestSupport
@testable import TagExplosionPreviewSupport

private let ffmpeg = ["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin"].first {
    FileManager.default.isExecutableFile(atPath: $0 + "/ffmpeg") &&
    FileManager.default.isExecutableFile(atPath: $0 + "/ffprobe")
}

@MainActor
@Suite("Lokale Medienwiedergabe", .serialized, .timeLimit(.minutes(1)))
struct PreviewStreamTests {
    @Test("Nur gültige einzelne Byte-Bereiche annehmen")
    func ranges() {
        #expect(LocalPreviewStream.byteRange("0-", count: 100) == 0..<100)
        #expect(LocalPreviewStream.byteRange("-23", count: 100) == 77..<100)
        #expect(LocalPreviewStream.byteRange("90-120", count: 100) == 90..<100)
        for value in ["-0", "100-", "7-2", "0-1,4-5", "1--2", "3-99999999999999999999999"] {
            #expect(LocalPreviewStream.byteRange(value, count: 100) == nil)
        }
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(12)
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        try #require(condition())
    }

    @Test("Gleiche Pfade teilen Arbeit, nur der letzte Abbruch stoppt sie")
    func sharedResources() async throws {
        var requests: [String] = []
        var cancelled = false
        let resources = PreviewResources { path in
            requests.append(path)
            if path == "slow.ts", !cancelled {
                do { try await Task.sleep(for: .seconds(20)) }
                catch { cancelled = true; throw error }
            }
            return PreviewPlaylist.Resource(type: "video/mp2t", data: Data([1]))
        }
        defer { resources.stop() }
        let a = NSObject(), b = NSObject()
        let first = ObjectIdentifier(a), second = ObjectIdentifier(b)
        var replies = 0
        let reply: PreviewResources.Completion = { result in
            if case .success(let value?) = result, value.data == Data([1]) { replies += 1 }
            else { Issue.record("Fehlende Ressource") }
        }
        resources.request("0.ts", for: first, completion: reply)
        resources.request("0.ts", for: second, completion: reply)
        try await waitUntil { replies == 2 }
        #expect(requests == ["0.ts"])
        for i in 0..<6 {
            resources.request("index.m3u8", for: first, completion: reply)
            try await waitUntil { replies == i + 3 }
        }
        resources.request("0.ts", for: first, completion: reply)
        #expect(replies == 9)
        #expect(requests.count == 7)
        resources.request("slow.ts", for: first, completion: reply)
        resources.request("slow.ts", for: second, completion: reply)
        resources.cancel(first)
        try await waitUntil { requests.last == "slow.ts" }
        #expect(!cancelled)
        resources.cancel(second)
        try await waitUntil { cancelled }
        resources.request("slow.ts", for: second, completion: reply)
        try await waitUntil { replies == 10 }
        #expect(requests.suffix(2) == ["slow.ts", "slow.ts"])
    }

    private func request(_ link: URL, resetConnection: Bool = false) throws -> Int32 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        try #require(fd >= 0)
        var sent = false
        defer { if !sent { close(fd) } }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = UInt16(try #require(link.port)).bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        try #require(connected == 0)
        if resetConnection {
            var reset = linger(l_onoff: 1, l_linger: 0)
            try #require(setsockopt(fd, SOL_SOCKET, SO_LINGER, &reset, socklen_t(MemoryLayout<linger>.size)) == 0)
        }
        let request = "GET \(link.path) HTTP/1.1\r\nHost: 127.0.0.1:\(try #require(link.port))\r\n\r\n"
        try #require(request.withCString { write(fd, $0, request.utf8.count) } == request.utf8.count)
        sent = true
        return fd
    }

    @Test("Acht aufgegebene Anfragen blockieren den nächsten Sprung nicht")
    func clientLimit() async throws {
        var started = 0
        var cancelled = 0
        let resources = PreviewResources { path in
            if path == "index.m3u8" { return PreviewPlaylist.Resource(type: "text/plain", data: Data("OK".utf8)) }
            started += 1
            do { try await Task.sleep(for: .seconds(20)) }
            catch { cancelled += 1; throw error }
            return nil
        }
        let server = try LocalPreviewStream(resources: resources)
        defer { server.stop() }
        let link = try await server.start()
        for index in 0..<8 {
            let segment = link.deletingLastPathComponent().appendingPathComponent("0-\(index).ts")
            let fd = try request(segment)
            close(fd)
        }
        try await waitUntil { started == 8 }
        let (data, _) = try await URLSession.shared.data(for: URLRequest(url: link, timeoutInterval: 3))
        #expect(data == Data("OK".utf8))
        try await waitUntil { cancelled > 0 }
        server.stop()
        try await waitUntil { cancelled == 8 }
    }

    @Test("TCP-Reset stoppt den Auftrag, halber Schluss lässt die Antwort zu", arguments: [false, true])
    func disconnect(resetConnection: Bool) async throws {
        var started = false
        var cancelled = false
        let resources = PreviewResources { _ in
            started = true
            if !resetConnection {
                try await Task.sleep(for: .milliseconds(100))
                return PreviewPlaylist.Resource(type: "video/mp2t", data: Data("OK".utf8))
            }
            do { try await Task.sleep(for: .seconds(20)) }
            catch { cancelled = true; throw error }
            return nil
        }
        let server = try LocalPreviewStream(resources: resources)
        defer { server.stop() }
        let link = try await server.start()
        let fd = try request(link, resetConnection: resetConnection)
        var open = true
        defer { if open { close(fd) } }
        if resetConnection {
            try await waitUntil { started }
            close(fd)
            open = false
            try await waitUntil { cancelled }
        } else {
            try #require(shutdown(fd, SHUT_WR) == 0)
            var timeout = timeval(tv_sec: 3, tv_usec: 0)
            try #require(setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size)) == 0)
            let data = await Task.detached {
                var response = Data()
                var buffer = [UInt8](repeating: 0, count: 512)
                while true {
                    let count = read(fd, &buffer, 512)
                    if count <= 0 { return response }
                    response.append(contentsOf: buffer.prefix(count))
                }
            }.value
            let response = String(decoding: data, as: UTF8.self)
            #expect(response.hasPrefix("HTTP/1.1 200") && response.hasSuffix("\r\n\r\nOK"))
        }
    }

    @Test("Die Quick-Look-Erweiterung startet keinen externen Decoder")
    func extensionUsesOnlyNativeAudio() throws {
        let url = try MediaTestFixtures.directory().appendingPathComponent("chapters.mkv")
        let stamp = try #require(FileStamp.current(of: url))
        let session = PreviewPlayback()
        session.player.isMuted = true
        defer { session.stop() }
        session.startAudio(at: url, expecting: stamp)
        #expect(session.source == nil)
        #expect(session.player.currentItem == nil)
        #expect(session.audioState == .inactive)
        #expect(session.decoder == nil)
    }

    @Test("WavPack über den Dienst mit Zeitachse und Wellenform", .enabled(if: ffmpeg != nil))
    func audio() async throws {
        let url = try MediaTestFixtures.directory().appendingPathComponent("sample.wv")
        let stamp = try #require(FileStamp.current(of: url))
        let decoder = try await PreviewDecoder.inspect(url, expecting: stamp)
        let peaks = try await decoder.waveform()
        #expect(peaks.count >= 600)
        #expect(peaks.max() == 1)
        let session = PreviewPlayback()
        session.player.isMuted = true
        defer { session.stop() }
        session.startAudio(at: url, expecting: stamp, allowExternal: true)
        try await waitUntil { session.ready && session.duration != nil }
        session.togglePlayback()
        session.seek(to: 1)
        try await waitUntil { abs(session.player.currentTime().seconds - 1) < 0.1 }
        #expect(session.player.rate == 0)
    }

    @Test("Fremde Pfade und ersetzte Quelldateien liefern keine Segmente", .enabled(if: ffmpeg != nil))
    func isolation() async throws {
        let url = try MediaTestFixtures.workingCopy("sample.mka")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let stamp = try #require(FileStamp.current(of: url))
        let decoder = try await PreviewDecoder.inspect(url, expecting: stamp)
        let playlist = PreviewPlaylist(decoder: decoder)
        for name in ["../sample.mka", "0--1.ts", "0-2.ts", "0-0.ts?x", "-1.m3u8", "0.vtt"] {
            let resource = try await playlist.resource(name)
            #expect(resource == nil)
        }
        let server = try LocalPreviewStream(decoder)
        defer { server.stop() }
        let link = try await server.start()
        #expect(link.host == "127.0.0.1")
        let client = URLSession(configuration: .ephemeral)
        defer { client.invalidateAndCancel() }
        let unknown = link.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("index.m3u8")
        let (_, response) = try await client.data(from: unknown)
        #expect((response as? HTTPURLResponse)?.statusCode == 404)
        var request = URLRequest(url: link)
        request.setValue("bytes=0-6", forHTTPHeaderField: "Range")
        let (data, partial) = try await client.data(for: request)
        #expect((partial as? HTTPURLResponse)?.statusCode == 206)
        #expect(String(decoding: data, as: UTF8.self) == "#EXTM3U")
        try Data().write(to: url, options: .atomic)
        await #expect(throws: TagError.self) { try await playlist.resource("0-0.ts") }
    }

    @Test("Kurze Tonspur ohne leeres Endsegment und Titel mit kombinierenden Zeichen", .enabled(if: ffmpeg != nil))
    func shorterTrack() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("short.mkv")
        let build = try runCapturedProcess(executable: #require(ffmpeg) + "/ffmpeg", arguments: [
            "-v", "error", "-nostdin", "-f", "lavfi", "-i", "testsrc2=s=160x96:r=10:d=10",
            "-f", "lavfi", "-i", "anullsrc=r=48000:cl=mono:d=2",
            "-metadata:s:a:0", "title=A\"\u{301}B\\\u{301}C",
            "-c:v", "mpeg4", "-c:a", "aac", url.path
        ], currentDirectory: dir)
        try #require(build.status == 0, "\(build.stderr)")
        let stamp = try #require(FileStamp.current(of: url))
        let decoder = try await PreviewDecoder.inspect(url, expecting: stamp)
        let playlist = PreviewPlaylist(decoder: decoder)
        func text(_ path: String) async throws -> String {
            let resource = try await playlist.resource(path)
            return String(decoding: try #require(resource).data, as: UTF8.self)
        }
        let master = try await text("index.m3u8")
        #expect(master.contains("NAME=\"1 · A\u{301}B\u{301}C\""))
        let video = try await text("0.m3u8")
        let audio = try await text("1.m3u8")
        #expect(video.contains("0-2.ts"))
        #expect(audio.contains("1-0.ts") && !audio.contains("1-1.ts"))
        let beyond = try await playlist.resource("1-1.ts")
        #expect(beyond == nil)
        let last = try await playlist.resource("1-0.ts")
        #expect(last?.data.isEmpty == false)
    }

    @Test("Eine als Film geöffnete Audiodatei spielt nach der Spurprüfung", .enabled(if: ffmpeg != nil))
    func audioFallback() async throws {
        let url = try MediaTestFixtures.directory().appendingPathComponent("chapters.mkv")
        let media = FinderSelectedMedia(url: url, stamp: try #require(FileStamp.current(of: url)))
        let playback = PreviewPlayback()
        playback.player.isMuted = true
        defer { playback.stop() }
        let movie = try await playback.movieItem(media)
        #expect(movie == nil)
        playback.startAudio(at: url, expecting: media.stamp, allowExternal: true)
        try await waitUntil { playback.ready }
        #expect(playback.decoder?.audio.isEmpty == false)
    }

    @Test("Ein Film ohne Untertitel bietet keine leere CC-Spur an", .enabled(if: ffmpeg != nil))
    func movieWithoutSubtitles() async throws {
        let url = try MediaTestFixtures.directory().appendingPathComponent("sample.mkv")
        let stamp = try #require(FileStamp.current(of: url))
        let sound = try await PreviewDecoder.inspect(url, expecting: stamp, audioOnly: true)
        #expect(sound.video == nil && !sound.audio.isEmpty && sound.subtitles.isEmpty)
        let session = PreviewPlayback()
        session.player.isMuted = true
        defer { session.stop() }
        let result = try await session.movieItem(FinderSelectedMedia(url: url, stamp: stamp))
        let item = try #require(result)
        session.player.replaceCurrentItem(with: item)
        try await waitUntil { item.status == .readyToPlay }
        let tracks = MovieTracks()
        tracks.observe(session.player)
        try await waitUntil { tracks.audio != nil }
        #expect(tracks.subtitles?.options.isEmpty != false)
    }

    @Test("Matroska mit zwei Tonspuren und Textuntertiteln", .enabled(if: ffmpeg != nil))
    func movie() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("tracks.mkv")
        try "1\n00:00:00,000 --> 00:00:08,000\nTest\n".write(
            to: dir.appendingPathComponent("test.srt"), atomically: true, encoding: .utf8)
        let build = try runCapturedProcess(executable: #require(ffmpeg) + "/ffmpeg", arguments: [
            "-v", "error", "-nostdin", "-f", "lavfi", "-i", "testsrc2=s=160x96:r=10",
            "-f", "lavfi", "-i", "anullsrc=r=48000:cl=mono", "-i", "test.srt",
            "-map", "0:v", "-map", "1:a", "-map", "1:a", "-map", "2:s", "-t", "13",
            "-metadata:s:a:0", "language=deu", "-metadata:s:a:1", "language=eng",
            "-metadata:s:s:0", "language=deu", "-c:v", "mpeg4", "-c:a", "aac", "-c:s", "srt", url.path
        ], currentDirectory: dir)
        try #require(build.status == 0, "\(build.stderr)")
        let stamp = try #require(FileStamp.current(of: url))
        let session = PreviewPlayback()
        session.player.isMuted = true
        defer { session.stop() }
        let result = try await session.movieItem(FinderSelectedMedia(url: url, stamp: stamp))
        #expect(session.sourceVideoSize == CGSize(width: 160, height: 96))
        session.seek(to: 7)
        #expect(session.position == 0)
        let item = try #require(result)
        session.player.replaceCurrentItem(with: item)
        try await waitUntil { item.status == .readyToPlay && session.duration != nil }
        session.player.play()
        try await waitUntil { session.position > 0.05 }
        let tracks = MovieTracks()
        tracks.observe(session.player)
        try await waitUntil { tracks.audio != nil && tracks.subtitles != nil }
        let audio = try #require(tracks.audio)
        let subtitles = try #require(tracks.subtitles)
        try #require(audio.options.count == 2 && subtitles.options.count == 1)
        tracks.select(audio.options[1], in: audio)
        tracks.select(subtitles.options[0], in: subtitles)
        try await waitUntil {
            item.currentMediaSelection.selectedMediaOption(in: audio) == audio.options[1] &&
            item.currentMediaSelection.selectedMediaOption(in: subtitles) == subtitles.options.first
        }
        tracks.select(nil, in: subtitles)
        session.togglePlayback()
        session.seek(to: 1)
        session.seek(10)
        try await waitUntil { abs(session.player.currentTime().seconds - 11) < 0.15 }
        #expect(item.currentMediaSelection.selectedMediaOption(in: subtitles) == nil)
        #expect(session.player.rate == 0)
        session.togglePlayback()
        try await waitUntil { session.player.currentTime().seconds > 11.1 }
        session.player.replaceCurrentItem(with: nil)
        try await waitUntil { tracks.audio == nil && tracks.subtitles == nil }
        #expect(tracks.selectedAudio == nil && tracks.selectedSubtitle == nil)
        tracks.select(audio.options[0], in: audio)
        #expect(tracks.selectedAudio == nil)
    }
}
