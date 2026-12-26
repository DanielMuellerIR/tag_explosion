import Foundation
import Testing
import TagExplosionCore
@testable import TagExplosionPreviewSupport

struct FinderPreviewTests {
    @Test func routing() {
        #expect(FinderMedia.kind(for: URL(fileURLWithPath: "/Test.M4B")) == .audio)
        #expect(FinderMedia.kind(for: URL(fileURLWithPath: "/Test.mp4")) == .video)
        #expect(FinderMedia.kind(for: URL(fileURLWithPath: "/Test.mov")) == .video)
        #expect(FinderMedia.kind(for: URL(fileURLWithPath: "/Film.mkv")) == .video)
        #expect(FinderMedia.kind(for: URL(fileURLWithPath: "/Film.WEBM")) == .video)
        for name in ["Buch.wwwoerter", "Buch.m4b.nextcloud", "Text.txt", "Buch.epub"] {
            #expect(FinderMedia.kind(for: URL(fileURLWithPath: "/" + name)) == nil)
        }
        #expect(FinderMedia.kind(for: URL(string: "https://example.org/song.mp3")!) == nil)
    }

    @Test func finderNavigationAndPlayback() {
        for key in [123, 124, 125, 126] {
            #expect(FinderMedia.jump(key: key, command: false, showing: nil) == nil)
            for command in [false, true] {
                #expect(FinderMedia.jump(key: key, command: command, showing: .audio) ==
                        FinderMedia.jump(key: key, command: command, showing: .video))
            }
        }
        // ←/→ springen ±10 s ohne Command; einfache ↑/↓ bleiben beim Finder für Dateinavigation.
        #expect(FinderMedia.jump(key: 123, command: false, showing: .video) == -10)
        #expect(FinderMedia.jump(key: 124, command: false, showing: .video) == 10)
        #expect(FinderMedia.jump(key: 125, command: false, showing: .video) == nil)
        #expect(FinderMedia.jump(key: 126, command: false, showing: .video) == nil)
        // ⌘↓/⌘↑ springen ±60 s; ⌘←/⌘→ werden nicht abgefangen.
        #expect(FinderMedia.jump(key: 125, command: true, showing: .video) == -60)
        #expect(FinderMedia.jump(key: 126, command: true, showing: .video) == 60)
        #expect(FinderMedia.jump(key: 123, command: true, showing: .video) == nil)
        #expect(FinderMedia.jump(key: 124, command: true, showing: .video) == nil)
        // ⌘0 (Haupttastatur 29 und Ziffernblock 82) nur im Videomodus.
        #expect(FinderMedia.isResetSizeKey(key: 29, command: true, showing: .video))
        #expect(FinderMedia.isResetSizeKey(key: 82, command: true, showing: .video))
        #expect(!FinderMedia.isResetSizeKey(key: 29, command: false, showing: .video))
        #expect(!FinderMedia.isResetSizeKey(key: 29, command: true, showing: .audio))
        #expect(!FinderMedia.isResetSizeKey(key: 29, command: true, showing: nil))
    }

    @Test func seeksStayInMovie() {
        #expect(FinderMedia.target(from: 4, offset: -10, duration: 85) == 0)
        #expect(FinderMedia.target(from: 65, offset: 60, duration: 85) == 85)
        #expect(FinderMedia.target(from: 14.5, offset: 60, duration: 85) == 74.5)
        #expect(FinderMedia.target(from: .nan, offset: 60, duration: 85) == nil)
        #expect(FinderMedia.target(from: 2, offset: 10, duration: .infinity) == nil)
    }

    @MainActor
    @Test("Filmmetadaten werden bei ausgetauschter Dateifassung zurückgewiesen")
    func movieMetadataRejectsReplacement() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("film.mp4")
        try Data("alte Fassung".utf8).write(to: url)
        let stamp = try #require(FileStamp.current(of: url))
        try Data("neue Fassung".utf8).write(to: url, options: .atomic)

        let data = PreviewData()
        await data.load(url, expecting: stamp)

        #expect(data.preview == nil)
        #expect(data.report == nil)
        #expect(data.status == TagError.fileChangedOnDisk(path: url.path).localizedDescription)
    }

    @Test("Gedrehte Spur, abweichende Tonlänge und getrennte Bitraten")
    func movieSummary() {
        let report = MediaInfoReport(tracks: [
            MediaInfoTrack(type: "General", fields: [.init(key: "Duration", value: "122.500"),
                                                      .init(key: "OverallBitRate", value: "2500000")]),
            MediaInfoTrack(type: "Video", fields: [.init(key: "Width", value: "1280"),
                                                    .init(key: "Height", value: "720"),
                                                    .init(key: "Format", value: "AVC")]),
            MediaInfoTrack(type: "Audio", fields: [.init(key: "Format", value: "AAC"),
                                                    .init(key: "Format_AdditionalFeatures", value: "LC"),
                                                    .init(key: "BitRate", value: "166990"),
                                                    .init(key: "BitRate_Mode", value: "VBR")])
        ], text: "")
        let tags = MetadataPreview(fileName: "Film.mp4", rows: [],
                                   audio: AudioInfo(lengthMilliseconds: 60000, bitrateKbps: 96,
                                                    sampleRateHz: 48000, channels: 2))
        let info = PreviewTechnicalInfo(preview: tags, report: report,
                                        presentationSize: CGSize(width: 720, height: 1280), seconds: 123.25)
        #expect(info.videoSummary == "AVC · 720 × 1280")
        #expect(info.duration == 123250)
        #expect(info.audioSummary == "AAC-LC · 167 kbit/s")
        #expect(info.audioRate == "167 kbit/s · VBR")
        let fallback = PreviewTechnicalInfo(preview: tags, report: report, seconds: .nan)
        #expect(fallback.duration == 122500)
        #expect(fallback.videoSummary == "AVC · 1280 × 720")
        #expect(PreviewTechnicalInfo(preview: nil, report: nil, seconds: .infinity).duration == nil)
    }

    @Test("Die Seitenleiste passt rechts am Rand auch auf einen zweiten Bildschirm")
    func portrait() {
        let screen = CGRect(x: -1280, y: 30, width: 1280, height: 700)
        let size = MovieLayout.contentSize(for: CGSize(width: 1080, height: 1920), available: screen.size)
        let frame = CGRect(x: -size.width, y: screen.minY, width: size.width, height: size.height)
        let expanded = MovieLayout.expandedFrame(frame, within: screen)
        #expect(screen.contains(expanded))
        #expect(expanded.height == frame.height)
        #expect(expanded.width - MovieLayout.sidebar == frame.width)
        #expect(abs(frame.width / (frame.height - MovieLayout.strip) - 9.0 / 16) < 0.002)
        #expect(MovieLayout.expandedFrame(screen, within: screen) == screen)
    }

    @Test("Breitbild passt mitsamt Kurzinfo auf kleine Bildschirme")
    func landscape() {
        let available = CGSize(width: 960, height: 500)
        let size = MovieLayout.contentSize(for: CGSize(width: 1920, height: 1080), available: available)
        #expect(size.width <= available.width)
        #expect(size.height <= available.height)
        #expect(abs(size.width / (size.height - MovieLayout.strip) - 16.0 / 9) < 0.002)
    }

    @Test("Finder-Helfer bevorzugt Umgebungsvariable vor App-Einstellung und Auto-Suche")
    func mediaInfoExecutablePathPrecedence() {
        let suiteName = "org.example.tagexplosion.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(
            PreviewData.resolveMediaInfoExecutablePath(
                bundleID: FinderMedia.helperID,
                environmentPath: nil,
                appDefaults: defaults,
                defaultConfiguredPath: { "/unused/default" }
            ) == ""
        )

        defaults.set("/opt/custom/mediainfo", forKey: MediaInfoReader.executablePathDefaultsKey)
        #expect(
            PreviewData.resolveMediaInfoExecutablePath(
                bundleID: FinderMedia.helperID,
                environmentPath: nil,
                appDefaults: defaults,
                defaultConfiguredPath: { "/unused/default" }
            ) == "/opt/custom/mediainfo"
        )

        #expect(
            PreviewData.resolveMediaInfoExecutablePath(
                bundleID: FinderMedia.helperID,
                environmentPath: "/env/mediainfo",
                appDefaults: defaults,
                defaultConfiguredPath: { "/unused/default" }
            ) == "/env/mediainfo"
        )

        #expect(
            PreviewData.resolveMediaInfoExecutablePath(
                bundleID: FinderMedia.appID,
                environmentPath: "/env/mediainfo",
                appDefaults: defaults,
                defaultConfiguredPath: { "/app/configured/mediainfo" }
            ) == "/app/configured/mediainfo"
        )
    }

    @Test("Gespeicherte Videofenster-Position und Wunschgröße überstehen Neustart und lehnen ungültige Werte ab")
    func movieWindowGeometryPersistence() {
        let suiteName = "org.example.tagexplosion.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(MovieWindowGeometry.load(from: defaults) == MovieWindowGeometry())

        let saved = MovieWindowGeometry(
            topLeft: CGPoint(x: 120, y: 900),
            customContentSize: CGSize(width: 740, height: 480)
        )
        saved.save(to: defaults)
        #expect(MovieWindowGeometry.load(from: defaults) == saved)

        // Ungültige Werte werden bereinigt, zu kleine Wunschgrößen auf Minimum gehoben.
        let tiny = MovieWindowGeometry(
            topLeft: CGPoint(x: CGFloat.nan, y: 200),
            customContentSize: CGSize(width: 100, height: 80)
        ).validated
        #expect(tiny.topLeft == nil)
        #expect(tiny.customContentSize == CGSize(width: MovieLayout.minimumWidth, height: MovieLayout.minimumHeight))

        MovieWindowGeometry().save(to: defaults)
        #expect(MovieWindowGeometry.load(from: defaults) == MovieWindowGeometry())
    }

    @Test("Manuelle Wunschgröße bleibt unabhängig vom Videoseitenverhältnis erhalten und lässt sich zurücksetzen")
    func customSizeOverridesAspectAndResets() {
        let screen = CGRect(x: 0, y: 0, width: 1600, height: 1000)
        let delta = CGSize(width: 0, height: 28)
        let custom = MovieWindowGeometry(
            topLeft: CGPoint(x: 140, y: 920),
            customContentSize: CGSize(width: 640, height: 500)
        )

        let landscape = MovieLayout.resolvedFrame(
            geometry: custom,
            videoSize: CGSize(width: 1920, height: 1080),
            frameDelta: delta,
            screens: [screen],
            fallback: screen,
            expanded: false
        )
        let portrait = MovieLayout.resolvedFrame(
            geometry: custom,
            videoSize: CGSize(width: 1080, height: 1920),
            frameDelta: delta,
            screens: [screen],
            fallback: screen,
            expanded: false
        )
        #expect(landscape.frame == portrait.frame)
        #expect(landscape.frame.width == 640)
        #expect(landscape.frame.height == 528)
        #expect(landscape.frame.minX == 140)
        #expect(landscape.frame.maxY == 920)

        // Nach Reset (customContentSize == nil) gilt wieder die videotypische Größe an der gemerkten Position.
        let resetGeometry = MovieWindowGeometry(topLeft: custom.topLeft, customContentSize: nil)
        let resetPortrait = MovieLayout.resolvedFrame(
            geometry: resetGeometry,
            videoSize: CGSize(width: 1080, height: 1920),
            frameDelta: delta,
            screens: [screen],
            fallback: screen,
            expanded: false
        )
        #expect(resetPortrait.frame.minX == 140)
        #expect(resetPortrait.frame.maxY == 920)
        #expect(resetPortrait.frame.width < 500)
        #expect(screen.contains(resetPortrait.frame))
    }

    @Test("Display-Wechsel klemmt halb oder ganz außerhalb liegende Videofenster vollständig ins sichtbare Bild")
    func displayChangesKeepWindowFullyVisibleAndMovable() {
        let laptop = CGRect(x: 0, y: 40, width: 1440, height: 860)
        let external = CGRect(x: 1440, y: 0, width: 2560, height: 1400)
        let delta = CGSize(width: 0, height: 28)

        // 1. Auf dem zweiten Monitor positioniert — bleibt dort, solange der Monitor da ist.
        let onExternal = MovieWindowGeometry(
            topLeft: CGPoint(x: 2000, y: 1200),
            customContentSize: CGSize(width: 1800, height: 1000)
        )
        let withExternal = MovieLayout.resolvedFrame(
            geometry: onExternal,
            videoSize: CGSize(width: 1920, height: 1080),
            frameDelta: delta,
            screens: [laptop, external],
            fallback: laptop,
            expanded: false
        )
        #expect(external.contains(withExternal.frame))
        #expect(withExternal.frame.minX == 2000)

        // 2. Externer Monitor abgesteckt — Fenster landet vollständig und zentriert auf dem Laptop-Screen,
        // und die Wunschgröße wird auf dessen sichtbare Fläche geklemmt.
        let withoutExternal = MovieLayout.resolvedFrame(
            geometry: onExternal,
            videoSize: CGSize(width: 1920, height: 1080),
            frameDelta: delta,
            screens: [laptop],
            fallback: laptop,
            expanded: false
        )
        #expect(laptop.contains(withoutExternal.frame))
        #expect(withoutExternal.frame.width == laptop.width)
        #expect(withoutExternal.frame.height == laptop.height)

        // 3. Teilweise aus dem rechten/oberen Rand gerutscht (z. B. nach Auflösungswechsel) — komplett eingeklemmt.
        let clipped = MovieWindowGeometry(
            topLeft: CGPoint(x: 1250, y: 1050),
            customContentSize: CGSize(width: 500, height: 400)
        )
        let clamped = MovieLayout.resolvedFrame(
            geometry: clipped,
            videoSize: CGSize(width: 1920, height: 1080),
            frameDelta: delta,
            screens: [laptop],
            fallback: laptop,
            expanded: false
        )
        #expect(laptop.contains(clamped.frame))
        #expect(clamped.frame.maxX <= laptop.maxX)
        #expect(clamped.frame.maxY <= laptop.maxY)
        #expect(clamped.frame.minY >= laptop.minY)

        // 4. Breiteres Folgevideo am rechten Rand des linken Monitors springt NICHT auf den Nachbarmonitor.
        let nearRightEdgeOfLaptop = MovieWindowGeometry(
            topLeft: CGPoint(x: 1150, y: 800),
            customContentSize: nil
        )
        let widerOnLaptop = MovieLayout.resolvedFrame(
            geometry: nearRightEdgeOfLaptop,
            videoSize: CGSize(width: 1920, height: 1080),
            frameDelta: delta,
            screens: [laptop, external],
            fallback: laptop,
            expanded: false
        )
        #expect(laptop.contains(widerOnLaptop.frame))
    }

    @Test("Seitenleiste und manuelle Größenänderung bleiben konsistent")
    func sidebarAndCustomSizeRoundtrip() {
        let screen = CGRect(x: 0, y: 0, width: 1280, height: 800)
        let delta = CGSize(width: 0, height: 28)
        let start = MovieWindowGeometry(topLeft: CGPoint(x: 920, y: 760), customContentSize: nil)

        // Hochkantvideo am rechten Rand mit geöffneter Seitenleiste verschiebt nach links und bleibt im Bild.
        let expanded = MovieLayout.resolvedFrame(
            geometry: start,
            videoSize: CGSize(width: 1080, height: 1920),
            frameDelta: delta,
            screens: [screen],
            fallback: screen,
            expanded: true
        )
        #expect(screen.contains(expanded.frame))
        #expect(expanded.extraWidth == MovieLayout.sidebar)
        #expect(expanded.shift > 0)

        // Nutzer zieht das geöffnete Fenster um 80 pt breiter: Basisgröße wächst um genau 80 pt.
        var dragged = expanded.frame
        dragged.size.width += 80
        let updated = MovieLayout.baseGeometry(
            from: dragged,
            frameDelta: delta,
            extraWidth: expanded.extraWidth,
            shift: expanded.shift,
            recordCustomSize: true,
            existing: start
        )
        #expect(updated.customContentSize?.width == expanded.baseFrame.width + 80)
        #expect(updated.topLeft?.x == expanded.baseFrame.minX)
    }

    @Test("Nachführung schließt laufendes Video nicht bei Ordnerbewegung oder ausgelagerter Zeile")
    func followPolicyProtectsRunningVideo() {
        let stamp1 = FileStamp(size: 1000, modified: 100, inode: 1)
        let stamp2 = FileStamp(size: 2000, modified: 200, inode: 2)
        let first = FinderSelectedMedia(url: URL(fileURLWithPath: "/tmp/a.mp4"), stamp: stamp1)
        let second = FinderSelectedMedia(url: URL(fileURLWithPath: "/tmp/b.mp4"), stamp: stamp2)
        for command in [false, true] {
            #expect(!FinderSelectionObservation.nonMedia(textFocus: false).allowsPlaybackControl(visible: first, command: command))
            #expect(FinderSelectionObservation.emptySelection.allowsPlaybackControl(visible: first, command: command))
            #expect(FinderSelectionObservation.media(second).allowsPlaybackControl(visible: first, command: command) == command)
        }

        var policy = FinderFollowPolicy()

        // Lange Folge von .busy, .selectedRowUnavailable und .emptySelection lässt Video laufen.
        for _ in 0..<20 {
            #expect(policy.step(observation: .busy(fileViewFocused: true), mode: .video, current: first) == .keep)
            #expect(policy.step(observation: .busy(fileViewFocused: false), mode: .video, current: first) == .keep)
            #expect(policy.step(observation: .selectedRowUnavailable, mode: .video, current: first) == .keep)
            #expect(policy.step(observation: .emptySelection, mode: .video, current: first) == .keep)
        }

        policy.reset()
        for _ in 0..<23 {
            #expect(policy.step(observation: .emptySelection, mode: .video, current: first) == .keep)
        }
        #expect(policy.step(observation: .emptySelection, mode: .video, current: first) == .close)
        policy.reset()

        // Einzelner Ausreißer auf andere Mediendatei wechselt noch nicht; erst zweite Bestätigung schaltet um.
        #expect(policy.step(observation: .media(second), mode: .video, current: first) == .confirmSoon)
        #expect(policy.step(observation: .media(first), mode: .video, current: first) == .keep)
        #expect(policy.step(observation: .media(second), mode: .video, current: first) == .confirmSoon)
        #expect(policy.step(observation: .media(second), mode: .video, current: first) == .switchTo(second))

        // Nicht-Mediendatei im Videomodus schließt nach zweiter Bestätigung; Textfokus sofort.
        #expect(policy.step(observation: .nonMedia(textFocus: false), mode: .video, current: first) == .confirmSoon)
        #expect(policy.step(observation: .nonMedia(textFocus: false), mode: .video, current: first) == .close)
        #expect(policy.step(observation: .nonMedia(textFocus: true), mode: .video, current: first) == .close)

        // Fehlendes Standardfenster schließt nach drei Bestätigungen.
        policy.reset()
        #expect(policy.step(observation: .noStandardWindow, mode: .video, current: first) == .confirmSoon)
        #expect(policy.step(observation: .noStandardWindow, mode: .video, current: first) == .confirmSoon)
        #expect(policy.step(observation: .noStandardWindow, mode: .video, current: first) == .close)

        // Audio-Modus schaltet sofort um und schließt bei 6 leeren Auswahlen.
        policy.reset()
        #expect(policy.step(observation: .media(second), mode: .audio, current: first) == .switchTo(second))
        #expect(policy.step(observation: .nonMedia(textFocus: false), mode: .audio, current: first) == .close)
        policy.reset()
        for _ in 0..<5 {
            #expect(policy.step(observation: .emptySelection, mode: .audio, current: first) == .keep)
        }
        #expect(policy.step(observation: .emptySelection, mode: .audio, current: first) == .close)
    }
}
