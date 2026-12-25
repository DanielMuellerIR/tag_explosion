import Foundation
import TagExplosionCore

/// HLS mit separaten Ton- und Textspuren. Damit übernimmt AVFoundation
/// für lokale Streams und QuickTime-Dateien dieselbe Spurauswahl.
struct PreviewPlaylist: Sendable {
    let decoder: PreviewDecoder

    private struct Segments {
        let duration: Double
        var count: Int {
            // Einen sehr kurzen Rest (z. B. AAC-Nachlauf) zum letzten Abschnitt nehmen.
            max(1, Int(ceil((duration - 0.5) / 4)))
        }

        func interval(_ index: Int) -> (start: Double, length: Double) {
            let start = Double(index * 4)
            return (start, index == count - 1 ? duration - start : 4)
        }
    }

    private static func name(_ title: String) -> String {
        let forbidden = CharacterSet.controlCharacters.union(.newlines).union(CharacterSet(charactersIn: "\"\\"))
        return String(title.unicodeScalars.prefix(80).filter { !forbidden.contains($0) })
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var master: String {
        guard let video = decoder.video else {
            // inspect garantiert bei fehlender Videospur mindestens eine Tonspur.
            return "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=200000\n\(decoder.audio[0].index).m3u8\n"
        }
        var text = "#EXTM3U\n#EXT-X-VERSION:3\n"
        var variant = "#EXT-X-STREAM-INF:BANDWIDTH=6000000,CLOSED-CAPTIONS=NONE"
        for (group, tracks) in [("AUDIO", decoder.audio), ("SUBTITLES", decoder.subtitles)] where !tracks.isEmpty {
            let id = group.lowercased()
            variant += ",\(group)=\"\(id)\""
            for (i, track) in tracks.enumerated() {
                let language = track.tags?["language"]?.lowercased() ?? "und"
                // Tags nie als Steuerzeichen, Attribute oder URLs übernehmen.
                let code = (2...3).contains(language.utf8.count) && language.utf8.allSatisfy { (97...122).contains($0) } ? language : "und"
                let title = track.tags?["title"] ?? ""
                let clean = Self.name(title)
                let name = clean.isEmpty ? Self.name(Locale.current.localizedString(forLanguageCode: code) ?? code) : clean
                let selected = i == 0 && group == "AUDIO" ? "YES" : "NO"
                text += "#EXT-X-MEDIA:TYPE=\(group),GROUP-ID=\"\(id)\",NAME=\"\(i+1) · \(name)\",LANGUAGE=\"\(code)\","
                text += "DEFAULT=\(selected),AUTOSELECT=\(selected),URI=\"\(track.index).m3u8\"\n"
            }
        }
        return text + variant + "\n\(video.index).m3u8\n"
    }

    private func playlist(_ track: PreviewDecoder.Track) -> String {
        let subtitle = track.isSubtitle
        let target = subtitle ? Int(ceil(decoder.duration)) : 5
        var text = "#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:\(target)\n#EXT-X-PLAYLIST-TYPE:VOD\n"
        if subtitle {
            text += "#EXTINF:\(decoder.duration),\n\(track.index).vtt\n"
        } else {
            let segments = Segments(duration: decoder.duration(of: track))
            for i in 0..<segments.count {
                text += "#EXTINF:\(segments.interval(i).length),\n\(track.index)-\(i).ts\n"
            }
        }
        return text + "#EXT-X-ENDLIST\n"
    }

    struct Resource: Sendable {
        let type: String
        let data: Data
    }

    func resource(_ path: String) async throws -> Resource? {
        let m3u = "application/vnd.apple.mpegurl"
        if path == "index.m3u8" { return Resource(type: m3u, data: Data(master.utf8)) }
        let tracks = [decoder.video].compactMap { $0 } + decoder.audio + decoder.subtitles
        guard let track = tracks.first(where: { path.hasPrefix("\($0.index).") || path.hasPrefix("\($0.index)-") })
        else { return nil }
        if path == "\(track.index).m3u8" { return Resource(type: m3u, data: Data(playlist(track).utf8)) }
        if track.isSubtitle {
            guard path == "\(track.index).vtt" else { return nil }
            return try await Resource(type: "text/vtt", data: decoder.captions(track))
        }
        let segments = Segments(duration: decoder.duration(of: track))
        guard let number = path.split(separator: "-").last, let i = Int(number.dropLast(3)),
              (0..<segments.count).contains(i), path == "\(track.index)-\(i).ts" else { return nil }
        let part = segments.interval(i)
        return try await Resource(type: "video/mp2t", data: decoder.segment(track, start: part.start, length: part.length))
    }
}
