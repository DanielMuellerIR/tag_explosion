import AVFoundation
import SwiftUI
import os
import TagExplosionCore
import TagExplosionPreviewSupport

@MainActor
final class FinderPanel: NSPanel, NSWindowDelegate {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    private var selected: FinderSelectedMedia?
    var current: URL? { selected?.url }
    private var currentKind: FinderMedia?
    private var movie: MoviePreview?
    private var audio: PreviewPlayback?
    private var playback: PreviewPlayback? { audio ?? movie?.playback }
    private var loading: Task<Void, Never>?
    private var following: Task<Void, Never>?
    private var geometry = MovieWindowGeometry.load(from: .standard)
    private var followPolicy = FinderFollowPolicy()
    private var applyingFrameCount = 0
    private var isUserLiveResizing = false
    private var lastProgrammaticFrame = CGRect.zero
    private var lastKnownScreens: [CGRect] = []
    private var quickFollowRequested = false
    private var minFollowGeneration: UInt64 = 0
    private var diskCheckTask: Task<Void, Never>?
    private let keys: FinderKeys

    init(keys: FinderKeys) {
        self.keys = keys
        super.init(contentRect: NSRect(x: 0, y: 0, width: 680, height: 600),
                   styleMask: [.titled, .closable, .resizable, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isRestorable = false
        level = .floating
        becomesKeyOnlyIfNeeded = true
        hidesOnDeactivate = false
        isFloatingPanel = true
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        delegate = self
        lastKnownScreens = NSScreen.screens.map(\.visibleFrame)
        performProgrammaticFrameChange { center() }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleScreenParametersChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    func handle(_ action: FinderKeys.Action) {
        switch action {
        case .toggle(let media, let context):
            if current != nil { close() } else { show(media, context: context) }
        case .close:
            close()
        case .playback(let media):
            if selected == media { playback?.togglePlayback() }
        case .seek(let media, let offset):
            if selected == media, keys.state.withLock({ $0.playable }) { playback?.seek(offset) }
        case .resetSize(let media):
            if selected == media { resetVideoSize() }
        case .navigationHint(let generation):
            // Ältere noch laufende AX-Abfragen verwerfen, damit A → B → A
            // keinen veralteten Zwischenstand nachzieht.
            if generation > minFollowGeneration {
                minFollowGeneration = generation
            }
            followPolicy.reset()
            quickFollowRequested = true
        }
    }

    private func show(_ media: FinderSelectedMedia, context: FinderSelection.MediaContext?) {
        guard selected != media else { return }
        let url = media.url
        let kind = FinderMedia.kind(for: url)
        let video = kind == .video
        let wasAudio = currentKind == .audio
        followPolicy.reset()
        resetContent()
        selected = media
        if let context { keys.selection.setVisibleContext(context) }
        currentKind = kind
        keys.state.withLock {
            $0.visible = media
            $0.mediaKind = kind
            $0.playable = false
        }
        title = video ? url.lastPathComponent : "Tag Explosion · " + url.lastPathComponent

        if video {
            applyVideoFrame(videoSize: .zero, expanded: false)
            let progressHost = NSHostingView(rootView: ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity))
            progressHost.sizingOptions = []
            contentView = progressHost
            loading = Task { [weak self] in
                guard !Task.isCancelled, let self, selected == media else { return }
                let session = MoviePreview()
                session.hasCustomSize = geometry.customContentSize != nil
                movie = session
                let host = NSHostingView(rootView: MoviePage(
                    movie: session, url: url, stamp: media.stamp,
                    toggle: { [weak self] in self?.toggleDetails() },
                    resetSize: { [weak self] in self?.resetVideoSize() },
                    playbackFailed: { [weak self, weak session] in
                        guard let self, let session, movie === session else { return }
                        session.playback.stop()
                        keys.state.withLock {
                            $0.mediaKind = nil
                            $0.playable = false
                        }
                    }
                ))
                host.sizingOptions = []
                let item: AVPlayerItem
                do {
                    let result = try await session.playback.movieItem(media)
                    guard !Task.isCancelled, selected == media else { return }
                    guard let result else {
                        movie = nil
                        showAudio(media, resize: true, session: session.playback)
                        return
                    }
                    item = result
                    session.player.replaceCurrentItem(with: item)
                    let deadline = ContinuousClock.now + .seconds(30)
                    while item.status == .unknown {
                        if ContinuousClock.now > deadline { throw URLError(.timedOut) }
                        try await Task.sleep(for: .milliseconds(60))
                    }
                } catch {
                    guard !Task.isCancelled, selected == media else { return }
                    session.playback.stop()
                    session.failure = PreviewPlayback.decoderMessage(error)
                    keys.state.withLock { $0.mediaKind = nil }
                    contentView = host
                    return
                }
                guard !Task.isCancelled, selected == media else { return }
                guard item.status == .readyToPlay else {
                    session.playback.stop()
                    session.failure = item.error?.localizedDescription ?? String(localized: "Video nicht abspielbar")
                    keys.state.withLock {
                        $0.mediaKind = nil
                        $0.playable = false
                    }
                    contentView = host
                    return
                }
                // AVFoundation öffnet den Pfad asynchron. Erst nach diesem
                // Abgleich darf der Player seine Fassung abspielen.
                let stamp = try? await BlockingWork.run { FileStamp.current(of: url) }
                guard !Task.isCancelled, selected == media else { return }
                guard let stamp else { close(); return }
                guard stamp == media.stamp else {
                    // Die Nachführung prüft, ob die neue Fassung lokal und
                    // regulär ist, bevor sie sie zum Abspielen öffnet.
                    resetContent()
                    let reloadHost = NSHostingView(rootView: ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity))
                    reloadHost.sizingOptions = []
                    contentView = reloadHost
                    return
                }
                contentView = host
                guard item.status == .readyToPlay else {
                    session.playback.stop()
                    session.failure = item.error?.localizedDescription ?? String(localized: "Video nicht abspielbar")
                    keys.state.withLock {
                        $0.mediaKind = nil
                        $0.playable = false
                    }
                    return
                }
                session.player.play()
                keys.state.withLock {
                    $0.mediaKind = .video
                    $0.playable = true
                }
                session.duration = session.playback.duration
                // Die Darstellungsgröße berücksichtigt auch gedrehte QuickTime-Spuren.
                for _ in 0..<20 {
                    if item.presentationSize != .zero { break }
                    try? await Task.sleep(for: .milliseconds(50))
                    guard !Task.isCancelled, selected == media else { return }
                }
                session.size = item.presentationSize
                // Bei manueller Wunschgröße nicht mehr an das Seitenverhältnis anpassen;
                // bloßes Verschieben während des Ladens erhält den Default-Modus an neuer Position.
                guard !isUserLiveResizing, !inLiveResize, geometry.customContentSize == nil else { return }
                applyVideoFrame(videoSize: session.size, expanded: session.expanded)
            }
        } else {
            showAudio(media, resize: !wasAudio)
        }
        orderFrontRegardless()
        if following == nil { followSelection() }
    }

    private func showAudio(_ media: FinderSelectedMedia, resize: Bool, session: PreviewPlayback = PreviewPlayback()) {
        title = "Tag Explosion · " + media.url.lastPathComponent
        currentKind = .audio
        keys.state.withLock { $0.mediaKind = .audio }
        if resize { applyAudioFrame() }
        audio = session
        let host = NSHostingView(rootView: PreviewPage(url: media.url, stamp: media.stamp, playback: session) {
            [weak self, weak session] ready in
            guard let self, let session, audio === session else { return }
            keys.state.withLock {
                $0.playable = ready
                $0.mediaKind = ready ? .audio : nil
            }
        })
        host.sizingOptions = []
        contentView = host
    }

    private var frameDelta: CGSize {
        let content = CGRect(x: 0, y: 0, width: 400, height: 300)
        let full = frameRect(forContentRect: content)
        return CGSize(width: full.width - content.width, height: full.height - content.height)
    }

    private func visibleScreenRects() -> (screens: [CGRect], fallback: CGRect) {
        let screens = NSScreen.screens.map(\.visibleFrame)
        let pointer = NSEvent.mouseLocation
        let fallback = NSScreen.screens.first(where: { $0.frame.contains(pointer) })?.visibleFrame
            ?? screen?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? screens.first
            ?? CGRect(x: 0, y: 0, width: 1130, height: 750)
        return (screens, fallback)
    }

    private func performProgrammaticFrameChange(_ work: () -> Void) {
        applyingFrameCount += 1
        defer {
            applyingFrameCount -= 1
            lastProgrammaticFrame = frame
            lastKnownScreens = NSScreen.screens.map(\.visibleFrame)
        }
        work()
    }

    private func applyVideoFrame(videoSize: CGSize, expanded: Bool) {
        let (screens, fallback) = visibleScreenRects()
        let resolved = MovieLayout.resolvedFrame(
            geometry: geometry,
            videoSize: videoSize,
            frameDelta: frameDelta,
            screens: screens,
            fallback: fallback,
            expanded: expanded
        )
        movie?.extraWidth = resolved.extraWidth
        movie?.shift = resolved.shift
        movie?.hasCustomSize = geometry.customContentSize != nil
        performProgrammaticFrameChange {
            contentMinSize = NSSize(
                width: MovieLayout.minimumWidth + (expanded ? MovieLayout.sidebar : 0),
                height: MovieLayout.minimumHeight
            )
            if frame != resolved.frame {
                setFrame(resolved.frame, display: true)
            }
        }
    }

    private func applyAudioFrame() {
        let (screens, fallback) = visibleScreenRects()
        let area = MovieLayout.availableContentSize(in: fallback)
        let delta = frameDelta
        let desiredContent = CGSize(width: min(680, area.width), height: min(600, area.height))
        let desiredSize = CGSize(width: desiredContent.width + delta.width, height: desiredContent.height + delta.height)
        let centered = CGRect(
            x: fallback.minX + ((fallback.width - desiredSize.width) / 2).rounded(),
            y: fallback.minY + ((fallback.height - desiredSize.height) / 2).rounded(),
            width: desiredSize.width,
            height: desiredSize.height
        )
        let clamped = MovieLayout.clampedFrame(
            centered,
            screens: screens,
            fallback: fallback,
            minimumSize: CGSize(width: 440 + delta.width, height: 340 + delta.height)
        )
        performProgrammaticFrameChange {
            contentMinSize = NSSize(width: 440, height: 340)
            setFrame(clamped, display: true)
        }
    }

    private func resetVideoSize() {
        guard currentKind == .video else { return }
        geometry.customContentSize = nil
        geometry.save(to: .standard)
        applyVideoFrame(videoSize: movie?.size ?? .zero, expanded: movie?.expanded ?? false)
    }

    private func toggleDetails() {
        guard let movie else { return }
        movie.expanded.toggle()
        applyVideoFrame(videoSize: movie.size, expanded: movie.expanded)
    }

    @objc private func handleScreenParametersChanged() {
        let currentScreens = NSScreen.screens.map(\.visibleFrame)
        lastKnownScreens = currentScreens
        guard isVisible, current != nil else { return }
        if currentKind == .video {
            // Gespeicherte Wunschgröße bleibt unverändert; nur der aktuelle
            // Fensterrahmen wird auf die verfügbaren Bildschirme geklemmt.
            applyVideoFrame(videoSize: movie?.size ?? .zero, expanded: movie?.expanded ?? false)
        } else if currentKind == .audio {
            let (screens, fallback) = visibleScreenRects()
            let delta = frameDelta
            let clamped = MovieLayout.clampedFrame(
                frame,
                screens: screens,
                fallback: fallback,
                minimumSize: CGSize(width: 440 + delta.width, height: 340 + delta.height)
            )
            if clamped != frame {
                performProgrammaticFrameChange {
                    setFrame(clamped, display: true)
                }
            }
        }
    }

    private func recordUserGeometry(recordCustomSize: Bool) {
        let extra = movie?.expanded == true ? (movie?.extraWidth ?? 0) : 0
        let shift = movie?.expanded == true ? (movie?.shift ?? 0) : 0
        let nextGeometry = MovieLayout.baseGeometry(
            from: frame,
            frameDelta: frameDelta,
            extraWidth: extra,
            shift: shift,
            recordCustomSize: recordCustomSize,
            existing: geometry
        )
        if nextGeometry != geometry {
            geometry = nextGeometry
            geometry.save(to: .standard)
        }
        movie?.hasCustomSize = geometry.customContentSize != nil
        lastProgrammaticFrame = frame
    }

    private func clampCurrentFrameIfNeeded() {
        let (screens, fallback) = visibleScreenRects()
        let delta = frameDelta
        let minWidth = MovieLayout.minimumWidth + (movie?.expanded == true ? MovieLayout.sidebar : 0) + delta.width
        let clamped = MovieLayout.clampedFrame(
            frame,
            screens: screens,
            fallback: fallback,
            minimumSize: CGSize(width: minWidth, height: MovieLayout.minimumHeight + delta.height)
        )
        if clamped != frame {
            performProgrammaticFrameChange {
                setFrame(clamped, display: true)
            }
        }
    }

    func windowWillStartLiveResize(_ notification: Notification) {
        isUserLiveResizing = true
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        isUserLiveResizing = false
        guard applyingFrameCount == 0, isVisible, currentKind == .video else { return }
        let resized = abs(frame.width - lastProgrammaticFrame.width) > 1.0
            || abs(frame.height - lastProgrammaticFrame.height) > 1.0
        clampCurrentFrameIfNeeded()
        // Ohne tatsächliche Größenänderung bleibt eine größere, temporär
        // display-geklemmte Wunschgröße unangetastet.
        recordUserGeometry(recordCustomSize: resized)
    }

    func windowDidResize(_ notification: Notification) {
        guard applyingFrameCount == 0, !isUserLiveResizing, !inLiveResize,
              isVisible, currentKind == .video else { return }
        // Automatische AppKit-Anpassungen bei Bildschirmwechseln nicht als manuelle Größe werten.
        guard NSScreen.screens.map(\.visibleFrame) == lastKnownScreens else { return }
        let widthChanged = abs(frame.width - lastProgrammaticFrame.width) > 1.0
        let heightChanged = abs(frame.height - lastProgrammaticFrame.height) > 1.0
        guard widthChanged || heightChanged else { return }
        clampCurrentFrameIfNeeded()
        recordUserGeometry(recordCustomSize: true)
    }

    func windowDidMove(_ notification: Notification) {
        guard applyingFrameCount == 0, !isUserLiveResizing, !inLiveResize,
              isVisible, currentKind == .video else { return }
        guard NSScreen.screens.map(\.visibleFrame) == lastKnownScreens else { return }
        if movie?.expanded == true {
            // Nach manuellem Verschieben mit offener Seitenleiste schließt sie
            // rechts sauber ohne horizontalen Rücksprung.
            movie?.shift = 0
        }
        recordUserGeometry(recordCustomSize: false)
    }

    private func followSelection() {
        following = Task { [weak self] in
            let reply = OSAllocatedUnfairLock<FinderSelection.Reply?>(initialState: nil)
            // Erste Nachführung vor dem ersten Takt starten, damit kein künstlicher
            // Start-Fehlversuch durch ein leeres reply entsteht.
            let receive: @Sendable (FinderSelection.Reply) -> Void = { result in
                reply.withLock { current in
                    if current == nil || result.generation >= current!.generation {
                        current = result
                    }
                }
            }
            var waiting = self?.keys.selection.follow(receive) ?? false
            var lastGeneration: UInt64 = 0
            var nextDelay = Duration.milliseconds(90)
            var lastDiskCheck = ContinuousClock.now

            while !Task.isCancelled {
                let delay = (self?.quickFollowRequested == true) ? Duration.milliseconds(35) : nextDelay
                self?.quickFollowRequested = false
                try? await Task.sleep(for: delay)
                guard let self, !Task.isCancelled else { return }
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == keys.selection.pid else {
                    close()
                    return
                }
                let next = reply.withLock { value in
                    let result = value
                    value = nil
                    return result
                }
                if let next {
                    waiting = false
                    if next.generation > lastGeneration,
                       next.generation > minFollowGeneration,
                       let active = selected,
                       let mode = currentKind {
                        lastGeneration = next.generation
                        let decision = followPolicy.step(observation: next.observation, mode: mode, current: active)
                        switch decision {
                        case .keep:
                            if case .media(let media) = next.observation, media == active, let context = next.context {
                                keys.selection.confirmVisibleContext(context)
                            }
                            nextDelay = .milliseconds(90)
                        case .confirmSoon:
                            nextDelay = .milliseconds(35)
                        case .switchTo(let media):
                            nextDelay = .milliseconds(90)
                            show(media, context: next.context)
                        case .close:
                            close()
                            return
                        }
                        if case .keep = decision,
                           needsDiskCheck(for: next.observation),
                           diskCheckTask == nil,
                           lastDiskCheck.duration(to: .now) >= .seconds(1) {
                            lastDiskCheck = .now
                            scheduleDiskCheck(for: active)
                        }
                    }
                }
                // Ein noch laufender AX-Aufruf (next == nil) wird nie als Fehler gezählt.
                if !waiting {
                    waiting = keys.selection.follow(receive)
                }
            }
        }
    }

    private func needsDiskCheck(for observation: FinderSelectionObservation) -> Bool {
        switch observation {
        case .busy, .selectedRowUnavailable, .emptySelection:
            return true
        case .media, .nonMedia, .noStandardWindow:
            return false
        }
    }

    /// Entkoppelt den periodischen Dateistempel-Abgleich von der AX-Schleife,
    /// damit ein langsames Laufwerk die Auswahl-Nachführung nicht blockiert,
    /// und nutzt dieselbe `lstat`/Symlink/`SF_DATALESS`-Prüfung wie die Auswahl.
    private func scheduleDiskCheck(for active: FinderSelectedMedia) {
        diskCheckTask = Task { [weak self] in
            let inspection = try? await BlockingWork.run {
                FinderSelection.inspectLocalMedia(at: active.url)
            }
            guard !Task.isCancelled, let self else { return }
            self.diskCheckTask = nil
            guard self.selected == active else { return }
            switch inspection {
            case .media(let fresh):
                if fresh != active {
                    self.show(fresh, context: nil) // Nur der Dateistempel hat sich geändert.
                }
            case .nonMedia:
                self.close()
            case .busy, .none, .selectedRowUnavailable, .emptySelection, .noStandardWindow:
                break
            }
        }
    }

    private func resetContent() {
        loading?.cancel()
        loading = nil
        diskCheckTask?.cancel()
        diskCheckTask = nil
        playback?.stop()
        audio = nil
        movie = nil
        contentView = nil
    }

    override func close() {
        keys.state.withLock {
            $0.visible = nil
            $0.mediaKind = nil
            $0.playable = false
        }
        following?.cancel()
        following = nil
        selected = nil
        keys.selection.setVisibleContext(nil)
        currentKind = nil
        followPolicy.reset()
        isUserLiveResizing = false
        quickFollowRequested = false
        minFollowGeneration = 0
        resetContent()
        super.close()
    }
}
