import Foundation
import TagExplosionCore

/// MediaInfo beschreibt den tatsächlichen Stream. Der Bitratenmodus
/// belegt keine bestimmte Einstellung des ursprünglichen Encoders.
struct PreviewTechnicalInfo {
    let video: String?
    let resolution: String?
    let container: String?
    let codec: String?
    let bitrate: String?
    let mode: String?
    let sampleRate: String?
    let channels: String?
    let encoder: String?
    let duration: Int?
    let size: String?

    init(preview: MetadataPreview?, report: MediaInfoReport?, presentationSize: CGSize = .zero,
         seconds: Double? = nil) {
        func field(_ type: String, _ key: String) -> String? {
            report?.tracks.first { $0.type == type }?.fields.first { $0.key == key && !$0.value.isEmpty }?.value
        }
        video = field("Video", "Format")
        if presentationSize.width > 0, presentationSize.height > 0,
           presentationSize.width.isFinite, presentationSize.height.isFinite {
            resolution = String(format: "%.0f × %.0f", presentationSize.width, presentationSize.height)
        } else if let width = field("Video", "Width"), let height = field("Video", "Height") {
            resolution = "\(width) × \(height)"
        } else {
            resolution = nil
        }
        container = field("General", "Format")
        let format = field("Audio", "Format") ?? preview?.codec
        if format == "AAC", let profile = field("Audio", "Format_AdditionalFeatures") {
            codec = "AAC-" + profile
        } else if format == "MPEG Audio" || format == "PCM" || format == "AAC" {
            codec = preview?.codec ?? format
        } else {
            codec = format
        }
        let audio = preview?.audio
        let rate = field("Audio", "BitRate").flatMap(Int.init).map { $0 / 1000 + ($0 % 1000 >= 500 ? 1 : 0) }
            ?? audio?.bitrateKbps
        bitrate = rate.flatMap { $0 > 0 ? "\($0) kbit/s" : nil }
        mode = field("Audio", "BitRate_Mode")
        let hz = field("Audio", "SamplingRate").flatMap(Int.init) ?? audio?.sampleRateHz
        sampleRate = hz.flatMap { $0 > 0 ? (Double($0) / 1000).formatted() + " kHz" : nil }
        switch field("Audio", "Channels").flatMap(Int.init) ?? audio?.channels ?? 0 {
        case 1: channels = "Mono"
        case 2: channels = "Stereo"
        case let count where count > 2: channels = String(localized: "\(count) Kanäle")
        default: channels = nil
        }
        encoder = field("General", "Encoded_Application") ?? field("Audio", "Encoded_Library")
            ?? preview?.tag("ENCODING", "ENCODEDBY", "ENCODER")
        // Bei Filmen kann die Tonspur kürzer als der Film sein.
        let reportedSeconds = field("General", "Duration").flatMap(Double.init)
        let movieSeconds = [seconds, reportedSeconds].compactMap { $0 }.first {
            $0 > 0 && $0 < Double(Int.max / 1000)
        }
        duration = movieSeconds.map { Int($0 * 1000) }
            ?? (audio?.lengthMilliseconds).flatMap { $0 > 0 ? $0 : nil }
        size = preview?.stamp?.size.formatted(.byteCount(style: .file))
    }

    var videoSummary: String { joined(video, resolution) }
    var audioSummary: String { joined(codec, bitrate) }
    var audioRate: String? { bitrate.map { joined($0, mode) } }

    private func joined(_ a: String?, _ b: String?) -> String {
        [a, b].compactMap { $0 }.joined(separator: " · ")
    }

    var details: [(String, String)] {
        let rows: [(String, String?)] = [
            ("Video", videoSummary),
            (String(localized: "Format"), joined(container, codec == container ? nil : codec)),
            (String(localized: "Bitrate"), audioRate),
            ("Audio", joined(sampleRate, channels)),
            ("Encoder", encoder)
        ]
        return rows.compactMap { key, value in
            guard let value, !value.isEmpty else { return nil }
            return (key, value)
        }
    }
}
