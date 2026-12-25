import AVFoundation
import Testing
import TagExplosionCore
import TagExplosionTestSupport
@testable import TagExplosionPreviewSupport

@MainActor
@Suite("Audiovorschau", .serialized, .timeLimit(.minutes(1)))
struct PreviewPlaybackTests {
    @Test("Kapitel mit gleichem Start haben genau ein Sprungziel")
    func chapterOrder() {
        let navigation = ChapterNavigation([("A", 30), ("B", 0), ("C", 30), ("D", 60)].map {
            Chapter(title: $0.0, startMilliseconds: $0.1 * 1000, endMilliseconds: 0)
        })
        #expect(navigation.chapters.map(\.title) == ["B", "A", "C", "D"])
        #expect(navigation.current(at: 35) == 2)
        #expect(navigation.target(previous: true, at: 30) == 0)
        #expect(navigation.target(previous: false, at: 30) == 60)
        #expect(navigation.target(previous: true, at: 0) == nil)
        #expect(navigation.target(previous: false, at: 61) == nil)
    }

    @Test("Jeder Wellenformbalken erhält auch bei wenigen Messwerten einen Pegel")
    func wideWaveform() {
        #expect((0..<4).map { Waveform.amplitude([1, 0.5], bar: $0, of: 4) } == [1, 1, 0.5, 0.5])
        #expect(Waveform.amplitude([], bar: 0, of: 1) == 0)
        #expect(Waveform.amplitude([0, 1, 0], bar: 0, of: 1) == 1)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(condition())
    }

    @Test("Quick Look startet erst mit der Anzeige und stoppt bei Wechsel und Ausblenden")
    func visibility() async throws {
        let url = try MediaTestFixtures.directory().appendingPathComponent("chapters.m4b")
        let controller = MetadataPreviewController()
        let playback = controller.playback
        playback.player.isMuted = true
        defer { playback.stop() }
        try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Void, Error>) in
            controller.prepare(at: url) { error in
                if let error { reply.resume(throwing: error) } else { reply.resume() }
            }
        }
        #expect(playback.player.currentItem == nil)
        controller.viewDidAppear()
        try await waitUntil { playback.ready && playback.player.rate > 0 }
        playback.togglePlayback()
        #expect(playback.player.rate == 0)
        let chapter = try #require(controller.preview?.chapters.last)
        playback.seek(to: Double(chapter.startMilliseconds) / 1000)
        try await waitUntil { abs(playback.player.currentTime().seconds - 1) < 0.02 }
        #expect(playback.player.rate == 0)
        playback.togglePlayback()
        try await waitUntil { playback.player.rate > 0 }
        controller.viewWillDisappear()
        #expect(playback.player.currentItem == nil)
        controller.viewDidAppear()
        try await waitUntil { playback.ready }
        controller.prepare(at: url) { _ in }
        #expect(playback.player.currentItem == nil)
        controller.viewWillDisappear()
    }

    @Test("Schnelle Sprünge summieren sich auch bei pausiertem Audio-MP4")
    func repeatedSeek() async throws {
        let source = try MediaTestFixtures.workingCopy("sample.m4a")
        defer { try? FileManager.default.removeItem(at: source.deletingLastPathComponent()) }
        let url = source.deletingPathExtension().appendingPathExtension("mp4")
        try FileManager.default.moveItem(at: source, to: url)
        let playback = PreviewPlayback()
        playback.player.isMuted = true
        defer { playback.stop() }
        playback.startAudio(at: url, expecting: try #require(FileStamp.current(of: url)))
        try await waitUntil { playback.ready && playback.duration != nil }
        playback.togglePlayback()
        playback.seek(to: 0.25)
        for _ in 0..<5 { playback.seek(0.25) }
        #expect(playback.position == 1.5)
        try await waitUntil { abs(playback.player.currentTime().seconds - 1.5) < 0.02 }
        #expect(playback.player.rate == 0)
        playback.seek(-10)
        try await waitUntil { playback.player.currentTime().seconds == 0 }
    }

    @Test("Abspielbare Ogg-Dateien haben eine nutzbare Zeitachse", arguments: ["sample.ogg", "sample.opus"])
    func oggDuration(_ name: String) async throws {
        let url = try MediaTestFixtures.directory().appendingPathComponent(name)
        let playback = PreviewPlayback()
        playback.player.isMuted = true
        defer { playback.stop() }
        playback.startAudio(at: url, expecting: try #require(FileStamp.current(of: url)))
        try await waitUntil { playback.ready || playback.failure != nil }
        // Nicht alle unterstützten macOS-Versionen haben einen Ogg-Decoder.
        guard playback.ready else { return }
        let duration = try #require(playback.duration)
        #expect(abs(duration - 2) < 0.1)
        playback.togglePlayback()
        playback.seek(to: 1)
        try await waitUntil { abs(playback.player.currentTime().seconds - 1) < 0.02 }
    }

    @Test("Wiedergabe während des Sprungs ans Ende startet wieder am Anfang")
    func replayWhileSeeking() async throws {
        let url = try MediaTestFixtures.directory().appendingPathComponent("sample.m4a")
        let playback = PreviewPlayback()
        playback.player.isMuted = true
        defer { playback.stop() }
        playback.startAudio(at: url, expecting: try #require(FileStamp.current(of: url)))
        try await waitUntil { playback.ready && playback.duration != nil }
        playback.togglePlayback()
        playback.seek(10)
        playback.togglePlayback()
        try await waitUntil {
            let time = playback.player.currentTime().seconds
            return playback.player.rate > 0 && time > 0.02 && time < 1
        }
        playback.togglePlayback()
        #expect(playback.isPaused)
    }

    @Test("Tempo ändert sich ohne automatisches Fortsetzen und bleibt nach Pause erhalten")
    func speed() async throws {
        let url = try MediaTestFixtures.directory().appendingPathComponent("chapters.m4b")
        let playback = PreviewPlayback()
        playback.player.isMuted = true
        defer { playback.stop() }
        playback.startAudio(at: url, expecting: try #require(FileStamp.current(of: url)))
        try await waitUntil { playback.ready && playback.player.rate > 0 }
        playback.setSpeed(1.5)
        #expect(playback.player.rate == 1.5)
        playback.togglePlayback()
        playback.setSpeed(0.75)
        #expect(playback.player.rate == 0)
        playback.togglePlayback()
        try await waitUntil { playback.player.rate == 0.75 }
    }

    @Test("Die Wellenform enthält echte normierte Pegel und verwirft geänderte Dateien")
    func waveform() throws {
        let url = try MediaTestFixtures.directory().appendingPathComponent("chapters.m4b")
        let stamp = try #require(FileStamp.current(of: url))
        let peaks = try Waveform.sample(FinderSelectedMedia(url: url, stamp: stamp))
        #expect(peaks.count == 640)
        #expect(peaks.max() == 1)
        #expect(peaks.allSatisfy { (0...1).contains($0) })
        #expect(throws: TagError.self) {
            try Waveform.sample(FinderSelectedMedia(url: url, stamp: FileStamp(size: 1, modified: 0)))
        }
    }

    @Test("Eine andere Dateifassung wird nicht abgespielt")
    func replacedAudio() async throws {
        let url = try MediaTestFixtures.directory().appendingPathComponent("sample.mp3")
        let playback = PreviewPlayback()
        playback.player.isMuted = true
        defer { playback.stop() }
        playback.startAudio(at: url, expecting: FileStamp(size: 0, modified: 0))
        try await waitUntil { playback.failure != nil }
        #expect(playback.player.currentItem == nil)
        #expect(!playback.ready)
    }
}
