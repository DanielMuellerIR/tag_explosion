#if os(macOS)
import Foundation

/// Nur für den Finder-Helfer und den Dienst. Die sandboxierte Erweiterung
/// verwendet ausschließlich Systemdecoder. Kein Download und keine PATH-Suche.
public struct PreviewDecoder: Sendable {
    private static func timestamp(_ value: String?) -> Double? {
        guard let value, let seconds = Double(value), seconds.isFinite else { return nil }
        return seconds
    }

    public struct Track: Decodable, Sendable {
        public let index: Int
        let codec_type: String?
        public let width: Int?
        public let height: Int?
        public var isSubtitle: Bool { codec_type == "subtitle" }
        let codec_name: String?
        let disposition: [String: Int]?
        public let tags: [String: String]?
        let start_time: String?
        let duration: String?

        // Verlässliches Spurende aus den Container-/Stream-Feldern (`duration`).
        func streamEndTime(relativeTo origin: Double) -> Double? {
            guard let length = PreviewDecoder.timestamp(duration), length > 0 else { return nil }
            let start = PreviewDecoder.timestamp(start_time) ?? origin
            let end = start + length - origin
            return end.isFinite && end > 0 ? end : nil
        }

        // Frei änderbares Metadaten-Tag (`DURATION`, HH:MM:SS.s, oft in Matroska).
        // Allein ist dieser Wert nicht verbindlich und muss bei Verkürzung gegen
        // echte Paketzeitstempel bestätigt werden.
        func metadataTagEndTime(relativeTo origin: Double) -> Double? {
            guard let tag = tags?.first(where: { $0.key.lowercased() == "duration" })?.value else { return nil }
            let parts = tag.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 3, let h = Int(parts[0]), h >= 0,
                  let m = Int(parts[1]), (0..<60).contains(m),
                  let s = Double(parts[2]), s >= 0, s < 60 else { return nil }
            let end = Double(h) * 3600 + Double(m) * 60 + s - origin
            return end.isFinite && end > 0 ? end : nil
        }

        // ffprobe meldet bei Matroska oft nur das absolute Spurende als
        // DURATION-Tag (HH:MM:SS.s), bei anderen Formaten Start und Länge.
        func endTime(relativeTo origin: Double) -> Double? {
            streamEndTime(relativeTo: origin) ?? metadataTagEndTime(relativeTo: origin)
        }
    }

    private struct Probe: Decodable {
        struct Format: Decodable {
            let duration: String?
            let start_time: String?
        }
        let format: Format
        let streams: [Track]
    }

    private let executable: String
    private let url: URL
    private let stamp: FileStamp
    private let input: [String]
    private let origin: Double
    public let duration: Double
    private let confirmedTrackDurations: [Int: Double]

    public func duration(of track: Track) -> Double {
        if let confirmed = confirmedTrackDurations[track.index] {
            return confirmed
        }
        return Self.resolveTrackDuration(
            containerDuration: duration,
            streamEnd: track.streamEndTime(relativeTo: origin),
            tagEnd: track.metadataTagEndTime(relativeTo: origin),
            hasPacketAfterTagEnd: nil,
            scanCompletedToEnd: false
        )
    }

    /// Entscheidet konservativ über das verbindliche Spurende:
    /// - `streamEnd` aus Containerfeldern ist verbindlich.
    /// - Ein nur aus dem `DURATION`-Tag abgeleitetes kürzeres Ende gilt nur,
    ///   wenn ein vollständiger, begrenzter Paket-Check bis zum Containerende
    ///   keine späteren Pakete fand. Bei Zweifel bleibt `containerDuration` maßgeblich.
    static func resolveTrackDuration(
        containerDuration: Double,
        streamEnd: Double?,
        tagEnd: Double?,
        hasPacketAfterTagEnd: Bool?,
        scanCompletedToEnd: Bool
    ) -> Double {
        if let streamEnd, streamEnd.isFinite, streamEnd > 0 {
            return min(containerDuration, streamEnd)
        }
        guard let tagEnd, tagEnd.isFinite, tagEnd > 0, tagEnd < containerDuration else {
            return containerDuration
        }
        if hasPacketAfterTagEnd == false, scanCompletedToEnd {
            return tagEnd
        }
        return containerDuration
    }

    private static let maxPacketConfirmationSpan: Double = 30
    private static let packetConfirmationOutputLimit: Int = 256 << 10

    /// Bestätigt bei fehlender `stream.duration`, ob ein kürzeres `DURATION`-Tag
    /// tatsächlich das Spurende beschreibt oder durch spätere Medienpakete
    /// widerlegt wird. Bei Fehlern oder zu großem Restintervall bleibt die
    /// Containerdauer unverändert (kein vorzeitiges Abschneiden).
    private static func confirmMetadataTrackDuration(
        ffprobe: String,
        input: [String],
        url: URL,
        stamp: FileStamp,
        track: Track,
        origin: Double,
        containerDuration: Double,
        timeout: TimeInterval
    ) async -> Double {
        let streamEnd = track.streamEndTime(relativeTo: origin)
        let tagEnd = track.metadataTagEndTime(relativeTo: origin)
        guard streamEnd == nil, let tagEnd, tagEnd > 0, tagEnd < containerDuration - 0.25 else {
            return resolveTrackDuration(
                containerDuration: containerDuration,
                streamEnd: streamEnd,
                tagEnd: tagEnd,
                hasPacketAfterTagEnd: nil,
                scanCompletedToEnd: false
            )
        }
        let remaining = containerDuration - tagEnd
        guard remaining <= maxPacketConfirmationSpan else {
            // Großes Restintervall nicht blind abschneiden und nicht voll scannen.
            return containerDuration
        }
        let seekStart = max(0, origin + tagEnd - 0.5)
        // Relative Längen beginnen am tatsächlich erreichten Schlüsselbild. Bis EOF prüfen.
        let interval = String(format: "%.3f%%", locale: Locale(identifier: "en_US_POSIX"), seekStart)
        do {
            let output = try await run(
                ffprobe,
                [
                    "-select_streams", String(track.index),
                    "-read_intervals", interval,
                    "-show_entries", "packet=pts_time,dts_time",
                    "-of", "csv=p=0"
                ] + input,
                url: url,
                stamp: stamp,
                limit: packetConfirmationOutputLimit, timeout: timeout
            )
            let hasLaterPacket = parsePacketTimestamps(output, origin: origin)
                .contains { $0 >= tagEnd + 0.05 }
            return resolveTrackDuration(
                containerDuration: containerDuration,
                streamEnd: nil,
                tagEnd: tagEnd,
                hasPacketAfterTagEnd: hasLaterPacket,
                scanCompletedToEnd: true
            )
        } catch {
            return containerDuration
        }
    }

    static func parsePacketTimestamps(_ data: Data, origin: Double) -> [Double] {
        String(decoding: data, as: UTF8.self)
            .split(whereSeparator: \.isNewline)
            .compactMap { line -> Double? in
                for field in line.split(separator: ",") {
                    let trimmed = field.trimmingCharacters(in: .whitespaces)
                    if let seconds = timestamp(trimmed) {
                        return seconds - origin
                    }
                }
                return nil
            }
    }

    public let video: Track?
    public let audio: [Track]
    public let subtitles: [Track]

    private static let demuxers = [
        "mkv": "matroska", "webm": "matroska", "mka": "matroska", "wv": "wv",
        "ape": "ape", "tta": "tta", "dsf": "dsf", "wma": "asf", "asf": "asf",
        "oga": "ogg", "ogg": "ogg", "opus": "ogg", "spx": "ogg", "mp2": "mp3"
    ]

    public static func supports(_ url: URL) -> Bool {
        url.isFileURL && demuxers[url.pathExtension.lowercased()] != nil
    }

    static func toolDirectory(in directories: [String]) throws -> String {
        for dir in directories where dir.hasPrefix("/") {
            let tools = ["ffmpeg", "ffprobe"]
            if tools.allSatisfy({ tool in
                (try? ExternalToolRunner.locateTool(candidates: [dir + "/" + tool], name: tool)) != nil
            }) { return dir }
        }
        throw TagError.toolNotFound(name: "ffmpeg + ffprobe")
    }

    public static func inspect(_ url: URL, expecting stamp: FileStamp, audioOnly: Bool = false) async throws -> Self {
        guard url.isFileURL, let demuxer = demuxers[url.pathExtension.lowercased()] else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        let dir = try toolDirectory(in: ["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin"])
        // Ein fest vorgegebener Demuxer verhindert die automatische Erkennung
        // von Playlisten oder Skripten in umbenannten Dateien.
        let path = ExternalToolRunner.toolArgument(for: url)
        let url = URL(fileURLWithPath: path)
        let input = ["-protocol_whitelist", "file", "-f", demuxer, "-i", path]
        let fields = "format=duration,start_time:stream=index,codec_type,codec_name,width,height,start_time,duration:" +
            "stream_tags=language,title,DURATION:stream_disposition=attached_pic"
        let data = try await run(dir + "/ffprobe", ["-show_entries", fields, "-of", "json"] + input,
                                 url: url, stamp: stamp, limit: 1 << 20)
        let probe = try JSONDecoder().decode(Probe.self, from: data)
        let video = audioOnly ? nil : probe.streams.first { $0.codec_type == "video" && $0.disposition?["attached_pic"] != 1 }
        let audio = probe.streams.filter { $0.codec_type == "audio" }
        let subtitles = video == nil ? [] : probe.streams.filter {
            $0.codec_type == "subtitle" && ["subrip", "webvtt", "ass", "ssa", "mov_text", "text"].contains($0.codec_name ?? "")
        }
        guard let time = timestamp(probe.format.duration), time > 0, time <= 604800,
              video != nil || !audio.isEmpty, probe.streams.count <= 256 else { throw CocoaError(.fileReadCorruptFile) }
        let origin = timestamp(probe.format.start_time) ?? 0
        var confirmedDurations: [Int: Double] = [:]
        let playableTracks = (video.map { [$0] } ?? []) + audio
        let deadline = ProcessInfo.processInfo.systemUptime + 3
        for track in playableTracks where track.streamEndTime(relativeTo: origin) == nil
            && (track.metadataTagEndTime(relativeTo: origin) ?? time) < time - 0.25 {
            try Task.checkCancellation()
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { break }
            confirmedDurations[track.index] = await confirmMetadataTrackDuration(
                ffprobe: dir + "/ffprobe",
                input: input,
                url: url,
                stamp: stamp,
                track: track,
                origin: origin,
                containerDuration: time, timeout: remaining
            )
        }
        return Self(executable: dir + "/ffmpeg", url: url, stamp: stamp, input: input,
                    origin: origin, duration: time,
                    confirmedTrackDurations: confirmedDurations,
                    video: video, audio: audio, subtitles: subtitles)
    }

    private static func run(_ executable: String, _ arguments: [String], url: URL,
                            stamp: FileStamp, limit: Int, timeout: TimeInterval = 25) async throws -> Data {
        let control = ExternalToolRunner.Cancellation()
        return try await withTaskCancellationHandler {
            try await BlockingWork.run {
                try control.check()
                try LocalFile.requireReadable(url)
                try FileStamp.requireUnchanged(stamp, at: url)
                let output = try ExternalToolRunner.run(executable, ["-v", "error"] + arguments,
                    processTimeout: timeout, outputLimit: limit, environment: ["LC_ALL": "C"], cancellation: control)
                try FileStamp.requireUnchanged(stamp, at: url)
                return output
            }
        } onCancel: { control.cancel() }
    }

    private func render(_ track: Track, start: Double = 0, options: [String], limit: Int) async throws -> Data {
        let selection = ["-nostdin", "-ss", String(start)] + input +
            ["-map", "0:\(track.index)", "-map_metadata", "-1", "-map_chapters", "-1"]
        return try await Self.run(executable, selection + options + ["pipe:1"], url: url, stamp: stamp, limit: limit)
    }

    public func segment(_ track: Track, start: Double, length: Double) async throws -> Data {
        guard start >= 0, start < duration, length > 0, length <= 5,
              track.index == video?.index || audio.contains(where: { $0.index == track.index }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let codec = track.index == video?.index
            ? ["-vf", "scale=w='min(iw,1920)':h='min(ih,1080)':force_original_aspect_ratio=decrease:force_divisible_by=2",
               "-pix_fmt", "yuv420p", "-c:v", "h264_videotoolbox", "-allow_sw", "1",
               "-b:v", "5000k", "-bf", "0", "-g", "60"]
            : ["-c:a", "aac", "-ac", "2", "-ar", "48000", "-b:a", "160k"]
        let mux = ["-output_ts_offset", String(start), "-muxdelay", "0", "-muxpreload", "0", "-f", "mpegts"]
        let bytes = try await render(track, start: start, options: ["-t", String(length)] + codec + mux, limit: 12 << 20)
        guard !bytes.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        return bytes
    }

    public func captions(_ track: Track) async throws -> Data {
        guard subtitles.contains(where: { $0.index == track.index }) else { throw CocoaError(.fileReadCorruptFile) }
        return try await render(track, options: ["-f", "webvtt"], limit: 4 << 20)
    }

    /// Der Filter liefert nur Spitzenwerte. Auch bei langen Dateien wandern
    /// keine vollständigen PCM-Daten in den Speicher der Vorschau.
    public func waveform() async throws -> [Float] {
        guard let track = audio.first else { return [] }
        let frames = max(1, Int(ceil(duration * 8000 / 640)))
        let filter = "aresample=8000,asetnsamples=n=\(frames),astats=metadata=1:reset=1:measure_perchannel=none:measure_overall=Peak_level," +
            "ametadata=mode=print:key=lavfi.astats.Overall.Peak_level:file=-"
        let output = try await render(track, options: ["-af", filter, "-f", "null"], limit: 256 << 10)
        let levels: [Float] = String(decoding: output, as: UTF8.self).split(separator: "\n").compactMap {
            guard $0.hasPrefix("lavfi.astats.Overall.Peak_level="), let value = $0.split(separator: "=").last,
                  let db = Float(value) else { return nil }
            return db.isFinite ? pow(10, min(0, db) / 40) : 0
        }
        let scale = max(levels.max() ?? 0, 0.001)
        return levels.map { $0 / scale }
    }
}
#endif
