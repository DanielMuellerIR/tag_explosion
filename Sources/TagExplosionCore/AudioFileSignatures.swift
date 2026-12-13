import Foundation

enum AudioFileSignatures {
    static func sniff(_ data: Data, url: URL, extension ext: String) throws -> MediaFileSignature? {
        let bytes = Array(data)
        if let tag = id3Tag(bytes) {
            // ID3v2 kann auch vor FLAC, TTA oder AAC stehen. Das Cover im Tag
            // kann größer als die Probe sein. Nur am berechneten Ende weiterprüfen.
            let payloadLimit = 16 * 1024
            let end = tag.headerAndBody
            let footerSize = tag.hasFooter ? 10 : 0
            let suffix = bytes.count - end >= payloadLimit + footerSize
                ? Array(bytes[end...])
                : Array(try LocalFile.prefix(of: url, limit: payloadLimit + footerSize, offset: UInt64(end)))
            if tag.hasFooter {
                guard suffix.count >= 10, matches(suffix, "3DI"),
                      suffix[3..<10].elementsEqual(bytes[3..<10]) else { return nil }
            }
            return elementary(Array(suffix.dropFirst(footerSize)))
        }
        if matches(bytes, "OggS") { return ogg(bytes) }
        if matches(bytes, [0x1a, 0x45, 0xdf, 0xa3]) { return ebml(bytes) }
        return try elementary(bytes)
            ?? riffOrIff(bytes)
            ?? isoMedia(bytes, url: url, extension: ext)
            ?? otherContainer(bytes)
            ?? tracker(bytes)
            ?? legacyModule(bytes, url: url)
    }

    private static func audio(_ format: String, _ aliases: Set<String> = []) -> MediaFileSignature {
        MediaFileSignature(.audio, format, aliases)
    }

    private static func matches(_ bytes: [UInt8], _ text: String, at offset: Int = 0) -> Bool {
        matches(bytes, text.utf8, at: offset)
    }

    private static func matches(_ bytes: [UInt8], _ prefix: some Collection<UInt8>, at offset: Int = 0) -> Bool {
        offset <= bytes.count && bytes[offset...].starts(with: prefix)
    }

    private static func integer(_ bytes: [UInt8], at offset: Int, count: Int) -> UInt64 {
        bytes[offset..<(offset + count)].reduce(0) { ($0 << 8) | UInt64($1) }
    }

    private static func id3Tag(_ bytes: [UInt8]) -> (headerAndBody: Int, hasFooter: Bool)? {
        guard bytes.count >= 10, matches(bytes, "ID3"), (2...4).contains(bytes[3]),
              bytes[4] != 0xff, bytes[6..<10].allSatisfy({ $0 < 0x80 }) else { return nil }
        let allowed: UInt8 = bytes[3] == 4 ? 0xf0 : bytes[3] == 3 ? 0xe0 : 0xc0
        guard bytes[5] & ~allowed == 0 else { return nil }
        let size = bytes[6..<10].reduce(0) { ($0 << 7) | Int($1) }
        return (10 + size, bytes[3] == 4 && bytes[5] & 0x10 != 0)
    }

    private static func elementary(_ bytes: [UInt8]) -> MediaFileSignature? {
        if bytes.count >= 42, matches(bytes, "fLaC"), bytes[4] & 0x7f == 0,
           integer(bytes, at: 5, count: 3) == 34 { return audio("flac") }
        if bytes.count >= 22, matches(bytes, "TTA1"), (1...2).contains(bytes[4]), bytes[5] == 0,
           bytes[6] != 0, bytes[7] == 0, bytes[8] != 0, bytes[9] == 0,
           integer(bytes, at: 10, count: 4) != 0 { return audio("tta") }

        if let first = adtsFrame(bytes, at: 0), let next = adtsFrame(bytes, at: first.length),
           first.parameters == next.parameters { return audio("aac") }
        if bytes.count >= 16, matches(bytes, "ADIF") { return audio("aac") }

        if let first = mpegFrame(bytes, at: 0), let next = mpegFrame(bytes, at: first.length),
           first.parameters == next.parameters {
            return audio(first.isLayerThree ? "mp3" : "mp2")
        }
        return nil
    }

    private static func adtsFrame(_ bytes: [UInt8], at offset: Int)
        -> (length: Int, parameters: UInt16)? {
        guard bytes.count - offset >= 7, bytes[offset] == 0xff, bytes[offset + 1] & 0xf6 == 0xf0,
              (bytes[offset + 2] >> 2) & 0x0f <= 12 else { return nil }
        let length = (Int(bytes[offset + 3] & 3) << 11)
            | (Int(bytes[offset + 4]) << 3) | Int(bytes[offset + 5] >> 5)
        let headerSize = bytes[offset + 1] & 1 == 0 ? 9 : 7
        guard length > headerSize, length <= bytes.count - offset else { return nil }
        let parameters = (UInt16(bytes[offset + 1] & 8) << 8) | UInt16(bytes[offset + 2] & 0xfd)
        return (length, parameters)
    }

    private static let mpeg1Layer2 = [0, 32, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384]
    private static let mpeg1Layer3 = [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320]
    private static let mpeg2 = [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160]

    private static func mpegFrame(_ bytes: [UInt8], at offset: Int)
        -> (length: Int, parameters: UInt16, isLayerThree: Bool)? {
        guard bytes.count - offset >= 4, bytes[offset] == 0xff, bytes[offset + 1] & 0xe0 == 0xe0 else {
            return nil
        }
        let version = (bytes[offset + 1] >> 3) & 3
        let layer = (bytes[offset + 1] >> 1) & 3
        let bitrateIndex = Int(bytes[offset + 2] >> 4)
        let rateIndex = Int((bytes[offset + 2] >> 2) & 3)
        guard version != 1, layer == 1 || layer == 2, (1...14).contains(bitrateIndex),
              rateIndex < 3, bytes[offset + 3] & 3 != 2 else { return nil }

        let version1 = version == 3
        let layerThree = layer == 1
        let bitrates = version1 ? (layerThree ? mpeg1Layer3 : mpeg1Layer2) : mpeg2
        let divisor = version1 ? 1 : version == 2 ? 2 : 4
        let sampleRate = [44_100, 48_000, 32_000][rateIndex] / divisor
        let samples = !version1 && layerThree ? 72_000 : 144_000
        let length = samples * bitrates[bitrateIndex] / sampleRate + Int((bytes[offset + 2] >> 1) & 1)
        guard length >= 4, length <= bytes.count - offset else { return nil }
        let parameters = (UInt16(bytes[offset + 1] & 0x1e) << 8) | UInt16(rateIndex)
        return (length, parameters, layerThree)
    }

    private static func ogg(_ bytes: [UInt8]) -> MediaFileSignature? {
        var offset = 0
        var detectedAudio: MediaFileSignature?
        // Bei mehreren logischen Strömen beginnen alle BOS-Seiten vor den
        // Datenseiten. Vorbis allein beweist sonst nicht, dass kein Video folgt.
        while bytes.count - offset >= 27, matches(bytes, "OggS", at: offset),
              bytes[offset + 4] == 0, bytes[offset + 5] & 3 == 2 {
            let count = Int(bytes[offset + 26])
            let start = offset + 27 + count
            guard count > 0, start <= bytes.count else { break }
            let segments = bytes[(offset + 27)..<start]
            let size = segments.reduce(0) { $0 + Int($1) }
            guard size <= bytes.count - start else { break }
            if let last = segments.firstIndex(where: { $0 < 255 }) {
                let packetSize = segments[...last].reduce(0) { $0 + Int($1) }
                let packet = bytes[start..<(start + packetSize)]
                if packet.starts(with: [0x80] + Array("theora".utf8)) || packet.starts(with: "OVP80".utf8) {
                    return audio("ogv")
                }
                if detectedAudio == nil { detectedAudio = oggAudio(packet) }
            }
            offset = start + size
        }
        return detectedAudio
    }

    private static func oggAudio(_ packet: ArraySlice<UInt8>) -> MediaFileSignature? {
        if packet.count >= 19, packet.starts(with: "OpusHead".utf8) {
            return audio("opus", ["ogg", "oga"])
        }
        if packet.count >= 30, packet.starts(with: [1] + Array("vorbis".utf8)) {
            return audio("ogg", ["oga"])
        }
        if packet.count >= 80, packet.starts(with: "Speex   ".utf8) {
            return audio("spx", ["ogg", "oga"])
        }
        if packet.count >= 51, packet.starts(with: [0x7f] + Array("FLAC".utf8)),
           packet.dropFirst(9).starts(with: "fLaC".utf8) {
            return audio("oggFlac", ["ogg", "oga"])
        }
        return nil
    }

    private static func riffOrIff(_ bytes: [UInt8]) -> MediaFileSignature? {
        guard bytes.count >= 12 else { return nil }
        let riff = matches(bytes, "RIFF")
        if (riff || matches(bytes, "RF64") || matches(bytes, "BW64")), matches(bytes, "WAVE", at: 8) {
            return audio("wav")
        }
        if riff, matches(bytes, "AVI ", at: 8) { return audio("avi") }
        if matches(bytes, "FORM"), matches(bytes, "AIFF", at: 8) || matches(bytes, "AIFC", at: 8) {
            return audio("aiff", ["aif", "aifc"])
        }
        return nil
    }

    private static let mp4Aliases: Set<String> = ["mp4", "m4a", "m4b", "m4r", "m4v"]
    private static let mp4Brands: Set<String> = [
        "isom", "iso2", "iso3", "iso4", "iso5", "iso6", "iso7", "iso8", "iso9",
        "mp41", "mp42", "avc1", "dash", "MSNV", "F4V ", "F4A ", "F4B ",
    ]

    private static func isoMedia(_ bytes: [UInt8], url: URL, extension ext: String) throws -> MediaFileSignature? {
        var offset = 0
        while bytes.count - offset >= 8 {
            let type = String(decoding: bytes[(offset + 4)..<(offset + 8)], as: UTF8.self)
            if type == "mdat" || type == "moov" { return try legacyMovie(bytes, url: url, extension: ext) }
            let size = integer(bytes, at: offset, count: 4)
            let headerSize = size == 1 ? 16 : 8
            guard bytes.count - offset >= headerSize else { return nil }
            let length = size == 1 ? integer(bytes, at: offset + 8, count: 8) : size
            guard length >= UInt64(headerSize), length <= bytes.count - offset else { return nil }
            let start = offset + headerSize
            let end = offset + Int(length)
            switch type {
            case "free", "skip", "wide": offset = end
            case "ftyp": return fileType(bytes[start..<end], extension: ext)
            default: return nil
            }
        }
        return nil
    }

    private static func fileType(_ body: ArraySlice<UInt8>, extension ext: String) -> MediaFileSignature? {
        guard body.count >= 8, body.count.isMultiple(of: 4) else { return nil }
        let start = body.startIndex
        let major = String(decoding: body[start..<(start + 4)], as: UTF8.self)
        let compatible = stride(from: start + 8, to: body.endIndex, by: 4).map {
            String(decoding: body[$0..<($0 + 4)], as: UTF8.self)
        }
        // Ein spezifischer Hauptbrand zählt zuerst. Generische MP4-Brands
        // unterscheiden M4A, M4B, M4R und M4V nicht sicher.
        if let format = specificBrand(major) { return format }
        if let format = compatible.lazy.compactMap(specificBrand).first { return format }
        if mp4Brands.contains(major) || compatible.contains(where: mp4Brands.contains) {
            return audio(mp4Aliases.contains(ext) ? ext : "mp4", mp4Aliases)
        }
        return nil
    }

    private struct MovieAtom {
        let type: String
        let body: UInt64
        let end: UInt64
    }

    private struct MovieProbe {
        let prefix: [UInt8]
        let url: URL
        var remainingReads = 24

        mutating func read(at offset: UInt64, count: Int) throws -> [UInt8] {
            if offset <= prefix.count, count <= prefix.count - Int(offset) {
                let start = Int(offset)
                return Array(prefix[start..<(start + count)])
            }
            guard remainingReads > 0 else { return [] }
            remainingReads -= 1
            return Array(try LocalFile.prefix(of: url, limit: count, offset: offset))
        }

        mutating func atom(at offset: UInt64, through limit: UInt64) throws -> MovieAtom? {
            guard limit - offset >= 8 else { return nil }
            let header = try read(at: offset, count: Int(min(16, limit - offset)))
            guard header.count >= 8,
                  header[4..<8].enumerated().allSatisfy({
                      (32...126).contains($0.element) || ($0.offset == 0 && $0.element == 0xa9)
                  }) else { return nil }
            let type = String(decoding: header[4..<8], as: UTF8.self)
            let size = AudioFileSignatures.integer(header, at: 0, count: 4)
            let headerSize: UInt64 = size == 1 ? 16 : 8
            guard header.count >= headerSize else { return nil }
            let length = size == 0
                ? (limit - offset)
                : (size == 1 ? AudioFileSignatures.integer(header, at: 8, count: 8) : size)
            guard length >= headerSize, length <= limit - offset else { return nil }
            return MovieAtom(type: type, body: offset + headerSize, end: offset + length)
        }

        mutating func hasMovieHeader(in movie: MovieAtom) throws -> Bool? {
            var offset = movie.body
            var hasHeader = false
            for _ in 0..<32 where offset < movie.end {
                guard let child = try atom(at: offset, through: movie.end) else { return nil }
                offset = child.end
                guard child.type == "mvhd" else { continue }
                guard !hasHeader, child.end - child.body >= 100 else { return nil }
                let header = try read(at: child.body, count: 24)
                guard header.count == 24, header[1..<4].allSatisfy({ $0 == 0 }) else { return nil }
                switch header[0] {
                case 0: hasHeader = AudioFileSignatures.integer(header, at: 12, count: 4) != 0
                case 1:
                    hasHeader = child.end - child.body >= 112
                        && AudioFileSignatures.integer(header, at: 20, count: 4) != 0
                default: return nil
                }
                guard hasHeader else { return nil }
            }
            return offset == movie.end ? hasHeader : nil
        }
    }

    private static func legacyMovie(_ bytes: [UInt8], url: URL, extension ext: String) throws -> MediaFileSignature? {
        guard let size = FileStamp.current(of: url)?.size, size >= bytes.count else { return nil }
        let fileEnd = UInt64(size)
        var probe = MovieProbe(prefix: bytes, url: url)
        var offset: UInt64 = 0
        var format: MediaFileSignature?
        var hasMovieHeader = false
        var hasMedia = false
        // Ein großes mdat nur anhand seiner expliziten Länge überspringen.
        // Jeder Atomkopf bis zum Dateiende muss vollständig in seinen Rahmen passen.
        for _ in 0..<24 where offset < fileEnd {
            guard let atom = try probe.atom(at: offset, through: fileEnd) else { return nil }
            offset = atom.end
            switch atom.type {
            case "mdat": hasMedia = hasMedia || atom.end > atom.body
            case "moov":
                guard let valid = try probe.hasMovieHeader(in: atom) else { return nil }
                hasMovieHeader = hasMovieHeader || valid
            case "ftyp":
                let length = atom.end - atom.body
                guard format == nil, length >= 8, length <= 1024 else { return nil }
                let body = try probe.read(at: atom.body, count: Int(length))
                guard body.count == length, let detected = fileType(body[...], extension: ext) else { return nil }
                format = detected
            default: break
            }
        }
        guard offset == fileEnd else { return nil }
        if hasMovieHeader { return format ?? audio("mov") }
        return hasMedia ? format : nil
    }

    private static func specificBrand(_ brand: String) -> MediaFileSignature? {
        switch brand {
        case "qt  ": return audio("mov")
        case "M4A ": return audio("m4a", ["m4b", "m4r", "mp4"])
        case "M4B ": return audio("m4b", ["m4a", "m4r", "mp4"])
        case "M4P ": return audio("m4a", ["m4b", "m4r", "mp4"])
        case "M4V ", "M4VH", "M4VP": return audio("m4v", ["mp4"])
        default:
            if brand.hasPrefix("3gp") || brand.hasPrefix("3gr") || brand.hasPrefix("3gs")
                || brand.hasPrefix("3ge") || brand.hasPrefix("3gg") || brand.hasPrefix("3gt") { return audio("3gp") }
            if brand.hasPrefix("3g2") { return audio("3g2") }
            return nil
        }
    }

    private static func ebml(_ bytes: [UInt8]) -> MediaFileSignature? {
        guard let header = ebmlInteger(bytes, at: 4, maxLength: 8, size: true),
              header.value <= bytes.count - header.end else { return nil }
        let end = header.end + Int(header.value)
        var offset = header.end
        var docType: MediaFileSignature?
        while offset < end {
            guard let id = ebmlInteger(bytes, at: offset, maxLength: 4, size: false),
                  let length = ebmlInteger(bytes, at: id.end, maxLength: 8, size: true),
                  length.end <= end, length.value <= end - length.end else { return nil }
            offset = length.end + Int(length.value)
            if id.value == 0x4282 {
                guard docType == nil else { return nil }
                switch bytes[length.end..<offset] {
                case let text where text.elementsEqual("matroska".utf8): docType = audio("mkv", ["mka"])
                case let text where text.elementsEqual("webm".utf8): docType = audio("webm")
                default: return nil
                }
            }
        }
        return docType
    }

    private static func ebmlInteger(_ bytes: [UInt8], at offset: Int, maxLength: Int, size: Bool)
        -> (value: UInt64, end: Int)? {
        guard offset < bytes.count, bytes[offset] != 0 else { return nil }
        let length = bytes[offset].leadingZeroBitCount + 1
        guard length <= maxLength, length <= bytes.count - offset else { return nil }
        let raw = integer(bytes, at: offset, count: length)
        guard size else { return (raw, offset + length) }
        let marker = UInt64(1) << (7 * length)
        let value = raw ^ marker
        guard value != marker - 1 else { return nil }
        return (value, offset + length)
    }

    private static func otherContainer(_ bytes: [UInt8]) -> MediaFileSignature? {
        if bytes.count >= 32, matches(bytes, "wvpk"), (2...0x10).contains(bytes[8]), bytes[9] == 4 {
            return audio("wv")
        }
        if bytes.count >= 16, matches(bytes, "MAC ") { return audio("ape") }
        if bytes.count >= 24, matches(bytes, "MPCK") { return audio("mpc") }
        if bytes.count >= 24, matches(bytes, "MP+"), bytes[3] & 0x0f == 7 { return audio("mpc") }
        if bytes.count >= 32, matches(bytes, "DSD "), matches(bytes, "fmt ", at: 28),
           matches(bytes, [0x1c, 0, 0, 0, 0, 0, 0, 0], at: 4) { return audio("dsf") }
        if bytes.count >= 16, matches(bytes, "FRM8"), matches(bytes, "DSD ", at: 12) { return audio("dff") }
        if bytes.count >= 30, matches(bytes, [0x30, 0x26, 0xb2, 0x75, 0x8e, 0x66, 0xcf, 0x11,
                                             0xa6, 0xd9, 0x00, 0xaa, 0x00, 0x62, 0xce, 0x6c]) {
            return audio("asf", ["wma"])
        }
        if bytes.count >= 24, matches(bytes, ".snd"), integer(bytes, at: 4, count: 4) >= 24,
           integer(bytes, at: 16, count: 4) != 0, integer(bytes, at: 20, count: 4) != 0 {
            return audio("au")
        }
        return nil
    }

    private static func tracker(_ bytes: [UInt8]) -> MediaFileSignature? {
        if bytes.count >= 60, matches(bytes, "Extended Module: "), bytes[37] == 0x1a { return audio("xm") }
        if bytes.count >= 96, bytes[28] == 0x1a, bytes[29] == 0x10, matches(bytes, "SCRM", at: 44) {
            return audio("s3m")
        }
        if bytes.count >= 192, matches(bytes, "IMPM") { return audio("it") }
        guard bytes.count >= 1084, (1...128).contains(bytes[950]) else { return nil }
        let marker = String(decoding: bytes[1080..<1084], as: UTF8.self)
        let knownMarkers = ["M.K.", "M!K!", "M&K!", "N.T.", "FLT4", "FLT8", "OCTA", "OKTA", "CD81", "TDZ1", "TDZ2", "TDZ3"]
        let digit = UInt8(ascii: "0")...UInt8(ascii: "9")
        let channelMarker = (digit.contains(bytes[1080]) && matches(bytes, "CHN", at: 1081))
            || (digit.contains(bytes[1080]) && digit.contains(bytes[1081])
                && (matches(bytes, "CH", at: 1082) || matches(bytes, "CN", at: 1082)))
        return knownMarkers.contains(marker) || channelMarker ? audio("mod") : nil
    }

    private static func legacyModule(_ bytes: [UInt8], url: URL) throws -> MediaFileSignature? {
        // Soundtracker speichert 15 Sample-Köpfe, aber keine Formatkennung.
        // Ein plausibler Titel reicht hier nie: Layout, Dateigröße und mindestens
        // eine Note mit tatsächlich hinterlegtem Sample müssen zusammenpassen.
        guard bytes.count >= 600, (1...128).contains(bytes[470]), bytes[471] < 128 else { return nil }
        let orderEnd = 472 + Int(bytes[470])
        let usedPatterns = Set(bytes[472..<orderEnd])
        guard let highestPattern = usedPatterns.max(), highestPattern < 64 else { return nil }
        let patternEnd = 600 + (Int(highestPattern) + 1) * 1024

        var sampleLengths: [Int] = [0]
        for offset in stride(from: 20, to: 470, by: 30) {
            let length = Int(integer(bytes, at: offset + 22, count: 2))
            let loopStart = Int(integer(bytes, at: offset + 26, count: 2))
            let loopLength = Int(integer(bytes, at: offset + 28, count: 2))
            // Alte Soundtracker-Versionen legen den Schleifenstart in Bytes ab.
            // Bei späteren Wortwerten passt die Schleife unter beiden Lesarten.
            guard bytes[offset + 24] <= 15, bytes[offset + 25] <= 64, loopStart <= 2 * length,
                  loopLength <= 1 || loopLength <= length - loopStart / 2 else { return nil }
            sampleLengths.append(length)
        }
        let sampleBytes = sampleLengths.reduce(0, +) * 2
        guard sampleBytes > 0, FileStamp.current(of: url)?.size == Int64(patternEnd + sampleBytes) else {
            return nil
        }

        let bufferedEnd = min(patternEnd, bytes.count)
        var patterns = Array(bytes[600..<bufferedEnd])
        if bufferedEnd < patternEnd {
            patterns += try LocalFile.prefix(of: url, limit: patternEnd - bufferedEnd, offset: UInt64(bufferedEnd))
            guard patterns.count == patternEnd - 600 else { return nil }
        }
        var usedSample = false
        for offset in stride(from: 0, to: patterns.count, by: 4) {
            let instrument = Int(patterns[offset] & 0xf0) | Int(patterns[offset + 2] >> 4)
            let period = (Int(patterns[offset] & 0x0f) << 8) | Int(patterns[offset + 1])
            guard instrument <= 15, period == 0 || (108...907).contains(period) else { return nil }
            if period != 0, sampleLengths[instrument] > 0, usedPatterns.contains(UInt8(offset / 1024)) {
                usedSample = true
            }
        }
        return usedSample ? audio("mod") : nil
    }
}
