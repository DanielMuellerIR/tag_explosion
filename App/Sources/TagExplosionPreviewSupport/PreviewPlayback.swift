import AVFoundation
import Foundation
import Observation
import TagExplosionCore

/// Eine Sitzung pro Vorschau. Der Host beendet sie auch dann, wenn noch
/// die Datei geprüft wird oder der Decoder den ersten Sprung bearbeitet.
@MainActor @Observable
package final class PreviewPlayback {
    package let player = AVPlayer()
    private var pendingTime: Double?
    private var seeking = false
    private var resumeAfterSeek = false
    private var revision = 0
    private var preparation: Task<Void, Never>?
    private var observation: NSKeyValueObservation?
    private var durationObservation: NSKeyValueObservation?
    private var audioDuration: Double?
    private var stream: LocalPreviewStream?
    private(set) var decoder: PreviewDecoder?
    private enum AudioProbe {
        case native(AVURLAsset)
        case external(PreviewDecoder)
    }
    private var audioProbe: (media: FinderSelectedMedia, result: AudioProbe)?
    private var allowExternal = false
    private(set) var source: FinderSelectedMedia?
    private(set) var speed: Float = 1

    func setSpeed(_ value: Float) {
        guard (0.5...2).contains(value) else { return }
        let playing = !isPaused
        speed = value
        player.defaultRate = value
        if playing && !resumeAfterSeek { player.rate = value }
    }

    var isPaused: Bool { !resumeAfterSeek && player.timeControlStatus == .paused }

    enum AudioState: Equatable {
        case inactive, ready, failed(String)
    }

    private(set) var audioState = AudioState.inactive
    var ready: Bool { audioState == .ready }
    var failure: String? {
        if case .failed(let reason) = audioState { return reason }
        return nil
    }

    package init() {}

    package var duration: Double? {
        guard let value = audioDuration ?? player.currentItem?.duration.seconds,
              value.isFinite, value > 0 else { return decoder?.duration }
        return value
    }

    /// Für den Infostreifen zählt bei einer skalierten Vorschau die Auflösung
    /// der Quelldatei. Die Fenstergeometrie folgt weiterhin dem Playerbild.
    package var sourceVideoSize: CGSize? {
        guard let track = decoder?.video, let width = track.width, width > 0,
              let height = track.height, height > 0 else { return nil }
        return CGSize(width: width, height: height)
    }

    package var position: Double {
        if let pendingTime { return pendingTime }
        let seconds = player.currentTime().seconds
        return seconds.isFinite ? max(0, seconds) : 0
    }

    private func streamItem(_ decoder: PreviewDecoder) async throws -> AVPlayerItem {
        try Task.checkCancellation()
        let server = try LocalPreviewStream(decoder)
        stream?.stop()
        stream = server
        do {
            let url = try await server.start()
            try Task.checkCancellation()
            guard stream === server else { throw CancellationError() }
            self.decoder = decoder
            let item = AVPlayerItem(url: url)
            item.preferredForwardBufferDuration = 8
            player.allowsExternalPlayback = false
            return item
        } catch {
            server.stop()
            if stream === server { stream = nil }
            throw error
        }
    }

    /// nil bedeutet, dass der Container nur Audio enthält.
    package func movieItem(_ media: FinderSelectedMedia) async throws -> AVPlayerItem? {
        stop()
        let request = revision
        let url = media.url
        if FinderMedia.requiresDecoder(url) {
            let info = try await PreviewDecoder.inspect(url, expecting: media.stamp)
            try Task.checkCancellation()
            guard request == revision else { throw CancellationError() }
            guard info.video != nil else {
                audioProbe = (media, .external(info))
                return nil
            }
            return try await streamItem(info)
        }
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        try Task.checkCancellation()
        guard request == revision else { throw CancellationError() }
        if tracks.isEmpty {
            audioProbe = (media, .native(asset))
            return nil
        }
        return AVPlayerItem(asset: asset)
    }

    /// Die Dateiendung allein unterscheidet bei MP4 keinen Film vom Hörbuch.
    /// Bei einem Film bleibt in Dienst und Erweiterung die reine Tag-Ansicht.
    func startAudio(at url: URL, expecting stamp: FileStamp, allowExternal: Bool = false) {
        let media = FinderSelectedMedia(url: url, stamp: stamp)
        let probe = audioProbe?.media == media ? audioProbe?.result : nil
        stop()
        guard let kind = FinderMedia.kind(for: url) else { return }
        self.allowExternal = allowExternal && PreviewDecoder.supports(url)
        if FinderMedia.requiresDecoder(url) && !allowExternal { return }
        source = media
        preparation = Task { [weak self] in
            do {
                try await BlockingWork.run {
                    try LocalFile.requireReadable(url)
                    try FileStamp.requireUnchanged(stamp, at: url)
                }
                try Task.checkCancellation()
                // Der Finder hat bei vermeintlichen Filmen die Spuren bereits
                // geprüft. Nur den Befund genau dieser Dateifassung übernehmen.
                if let probe {
                    switch probe {
                    case .native(let asset):
                        self?.prepareAudio(AVPlayerItem(asset: asset), url: url, stamp: stamp)
                    case .external(let info):
                        guard let self, allowExternal else { return }
                        self.allowExternal = false
                        let item = try await self.streamItem(info)
                        self.prepareAudio(item, url: url, stamp: stamp)
                    }
                    return
                }
                if FinderMedia.requiresDecoder(url) {
                    self?.startDecoder(url, stamp: stamp)
                    return
                }
                // Bei Ogg liefert die Schätzung teils 0 s oder eine viel zu
                // lange Dauer. Erst die präzise Zeitbasis erlaubt dann Sprünge.
                let ogg = ["ogg", "oga", "opus", "spx"].contains(url.pathExtension.lowercased())
                let asset = AVURLAsset(url: url, options: ogg ? [AVURLAssetPreferPreciseDurationAndTimingKey: true] : nil)
                if kind == .video {
                    guard try await asset.loadTracks(withMediaType: .video).isEmpty else { return }
                }
                try Task.checkCancellation()
                self?.prepareAudio(AVPlayerItem(asset: asset), url: url, stamp: stamp)
            } catch {
                guard !Task.isCancelled else { return }
                self?.fail(error)
            }
        }
    }

    private func startDecoder(_ url: URL, stamp: FileStamp) {
        allowExternal = false
        observation = nil
        durationObservation = nil
        player.replaceCurrentItem(with: nil)
        preparation = Task { [weak self] in
            do {
                let info = try await PreviewDecoder.inspect(url, expecting: stamp,
                                                            audioOnly: FinderMedia.kind(for: url) == .audio)
                try Task.checkCancellation()
                guard let self, info.video == nil else { return }
                let item = try await streamItem(info)
                prepareAudio(item, url: url, stamp: stamp)
            } catch {
                if !Task.isCancelled { self?.fail(error) }
            }
        }
    }

    private func prepareAudio(_ item: AVPlayerItem, url: URL, stamp: FileStamp) {
        item.audioTimePitchAlgorithm = .timeDomain
        player.replaceCurrentItem(with: item)
        // Die Kapitelzeilen brauchen auch dann ein Update, wenn AVFoundation
        // die Dauer erst nach der Wiedergabefreigabe ermittelt.
        durationObservation = item.observe(\.duration, options: [.initial, .new]) { [weak self, weak item] _, _ in
            Task { @MainActor in
                guard let self, let item, self.player.currentItem === item else { return }
                self.audioDuration = item.duration.seconds
            }
        }
        observation = item.observe(\.status, options: [.initial, .new]) { [weak self, weak item] _, _ in
            Task { @MainActor in
                if let item { await self?.audioStatusChanged(item, url: url, stamp: stamp) }
            }
        }
    }

    private func audioStatusChanged(_ item: AVPlayerItem, url: URL, stamp: FileStamp) async {
        guard player.currentItem === item else { return }
        if item.status == .failed {
            if allowExternal && !ready { startDecoder(url, stamp: stamp) }
            else { fail(item.error) }
        } else if item.status == .readyToPlay && !ready {
            do {
                // AVFoundation öffnet den Pfad asynchron. Erst nach
                // dem zweiten Abgleich darf der Ton starten.
                try await BlockingWork.run { try FileStamp.requireUnchanged(stamp, at: url) }
                guard player.currentItem === item, item.status == .readyToPlay, !ready else { return }
                audioState = .ready
                player.play()
            } catch {
                guard player.currentItem === item else { return }
                fail(error)
            }
        }
    }

    static let missingDecoder = String(localized: "Für diese Vorschau werden ffmpeg und ffprobe benötigt.")

    package static func decoderMessage(_ error: Error) -> String {
        if case TagError.toolNotFound = error {
            return missingDecoder
        }
        return error.localizedDescription
    }

    private func fail(_ error: Error?) {
        stop()
        audioState = .failed(error.map(Self.decoderMessage) ?? String(localized: "Audio nicht abspielbar"))
    }

    package func seek(_ offset: Double) {
        guard let duration, let target = FinderMedia.target(from: position, offset: offset, duration: duration) else { return }
        seek(to: target)
    }

    package func seek(to seconds: Double) {
        guard player.currentItem?.status == .readyToPlay, source == nil || ready,
              let duration, seconds.isFinite else { return }
        let target = min(duration, max(0, seconds))
        pendingTime = target
        if !seeking { performSeek(to: target) }
    }

    /// Höchstens einen Sprung dekodieren lassen. Zwischenziele beim Halten
    /// der Pfeiltaste überspringen, das letzte Ziel immer exakt anfahren.
    private func performSeek(to target: Double) {
        seeking = true
        let request = revision
        player.seek(to: CMTime(seconds: target, preferredTimescale: 60_000),
                    toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.revision == request else { return }
                if let pendingTime = self.pendingTime, pendingTime != target {
                    self.performSeek(to: pendingTime)
                } else {
                    self.pendingTime = nil
                    self.seeking = false
                    if self.resumeAfterSeek {
                        self.resumeAfterSeek = false
                        self.player.play()
                    }
                }
            }
        }
    }

    package func togglePlayback() {
        guard player.currentItem?.status == .readyToPlay else { return }
        if !isPaused {
            resumeAfterSeek = false
            player.pause()
            return
        }
        // Das letzte Sample kann knapp vor der Containerdauer enden.
        // Bei noch laufenden Sprüngen erst am endgültigen Ziel starten.
        if let duration, position >= duration - 0.05 { seek(to: 0) }
        if seeking { resumeAfterSeek = true }
        else { player.play() }
    }

    package func stop() {
        revision &+= 1
        preparation?.cancel()
        preparation = nil
        observation = nil
        durationObservation = nil
        audioDuration = nil
        source = nil
        audioProbe = nil
        resumeAfterSeek = false
        pendingTime = nil
        seeking = false
        audioState = .inactive
        player.pause()
        player.replaceCurrentItem(with: nil)
        stream?.stop()
        stream = nil
        decoder = nil
        allowExternal = false
        player.allowsExternalPlayback = true
    }
}
