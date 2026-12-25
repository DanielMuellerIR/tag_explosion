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

        // ffprobe meldet bei Matroska oft nur das absolute Spurende als
        // DURATION-Tag (HH:MM:SS.s), bei anderen Formaten Start und Länge.
        func endTime(relativeTo origin: Double) -> Double? {
            if let length = PreviewDecoder.timestamp(duration), length > 0 {
                let start = PreviewDecoder.timestamp(start_time) ?? origin
                let end = start + length - origin
                if end.isFinite, end > 0 { return end }
            }
            guard let tag = tags?.first(where: { $0.key.lowercased() == "duration" })?.value else { return nil }
            let parts = tag.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 3, let h = Int(parts[0]), h >= 0,
                  let m = Int(parts[1]), (0..<60).contains(m),
                  let s = Double(parts[2]), s >= 0, s < 60 else { return nil }
            let end = Double(h) * 3600 + Double(m) * 60 + s - origin
            return end.isFinite && end > 0 ? end : nil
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

    public func duration(of track: Track) -> Double {
        min(duration, track.endTime(relativeTo: origin) ?? duration)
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
        return Self(executable: dir + "/ffmpeg", url: url, stamp: stamp, input: input,
                    origin: timestamp(probe.format.start_time) ?? 0, duration: time,
                    video: video, audio: audio, subtitles: subtitles)
    }

    private static func run(_ executable: String, _ arguments: [String], url: URL,
                            stamp: FileStamp, limit: Int) async throws -> Data {
        let control = ExternalToolRunner.Cancellation()
        return try await withTaskCancellationHandler {
            try await BlockingWork.run {
                try control.check()
                try LocalFile.requireReadable(url)
                try FileStamp.requireUnchanged(stamp, at: url)
                let output = try ExternalToolRunner.run(executable, ["-v", "error"] + arguments,
                    processTimeout: 25, outputLimit: limit, environment: ["LC_ALL": "C"], cancellation: control)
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
