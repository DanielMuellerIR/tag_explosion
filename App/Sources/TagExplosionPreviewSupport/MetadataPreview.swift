import AudioToolbox
import Foundation
import TagExplosionCore

public struct MetadataPreview: Sendable {
    public let fileName: String
    public let rows: [(String, String)]
    public let cover: Artwork?
    public let stamp: FileStamp?
    let audio: AudioInfo?
    let chapters: [Chapter]
    let codec: String?
    let artworkCount: Int

    public init(fileName: String, rows: [(String, String)], cover: Artwork? = nil,
                stamp: FileStamp? = nil, audio: AudioInfo? = nil, chapters: [Chapter] = [],
                codec: String? = nil, artworkCount: Int? = nil) {
        self.fileName = fileName
        self.rows = rows
        self.cover = cover
        self.stamp = stamp
        self.audio = audio
        self.chapters = chapters
        self.codec = codec
        self.artworkCount = artworkCount ?? (cover == nil ? 0 : 1)
    }

    var fileType: String { (fileName as NSString).pathExtension.uppercased() }
    var isBook: Bool { fileType == "EPUB" }

    // Die Erweiterung verwendet ausschließlich lokale Leser. Finder-Dienst und
    // Leertastenvorschau ergänzen die Vorschau um einen externen MediaInfo-Bericht.
    public static func read(url: URL) throws -> MetadataPreview {
        try LocalFile.requireReadable(url)
        if url.pathExtension.lowercased() == "epub" {
            let snapshot = try EbookTool.readSnapshot(url: url, includeCover: true)
            let f = snapshot.value.fields
            return MetadataPreview(fileName: url.lastPathComponent, rows: [
                ("TITLE", f.title), ("AUTHOR", f.authors.joined(separator: "; ")),
                ("SERIES", f.series), ("SERIESINDEX", f.seriesIndex), ("DESCRIPTION", f.description),
                ("ISBN", f.isbn), ("PUBLISHER", f.publisher), ("LANGUAGE", f.language),
                ("DATE", f.date), ("SUBJECT", f.subjects.joined(separator: "; ")),
            ].filter { !$0.1.isEmpty }, cover: snapshot.value.cover, stamp: snapshot.stamp)
        }
        let snapshot = try FileSnapshot.capture(at: url) {
            (try TagFile.read(at: url), audioCodec(at: url))
        }
        let (data, codec) = snapshot.value
        return MetadataPreview(fileName: url.lastPathComponent,
            rows: data.properties.map { ($0.key, $0.value) },
            cover: data.artworks.first(where: { $0.pictureType == "Front Cover" }) ?? data.artworks.first,
            stamp: snapshot.stamp, audio: data.audio, chapters: data.chapters,
            codec: codec, artworkCount: data.artworks.count)
    }

    // Die Endung M4A unterscheidet beispielsweise AAC und ALAC nicht.
    private static func audioCodec(at url: URL) -> String? {
        var handle: AudioFileID?
        guard AudioFileOpenURL(url as CFURL, .readPermission, 0, &handle) == noErr,
              let handle else { return nil }
        defer { AudioFileClose(handle) }
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout.size(ofValue: format))
        guard AudioFileGetProperty(handle, kAudioFilePropertyDataFormat, &size, &format) == noErr else {
            return nil
        }
        switch format.mFormatID {
        case kAudioFormatMPEG4AAC: return format.mFormatFlags == 2 ? "AAC-LC" : "AAC"
        case kAudioFormatMPEG4AAC_HE: return "HE-AAC"
        case kAudioFormatMPEG4AAC_HE_V2: return "HE-AAC v2"
        case kAudioFormatAppleLossless: return "ALAC"
        case kAudioFormatMPEGLayer3: return "MP3"
        case kAudioFormatFLAC: return "FLAC"
        case kAudioFormatOpus: return "Opus"
        case kAudioFormatLinearPCM: return format.mBitsPerChannel > 0 ? "PCM · \(format.mBitsPerChannel) Bit" : "PCM"
        default: return nil
        }
    }

    func tag(_ keys: String...) -> String? {
        for key in keys {
            let values = rows.filter { $0.0.uppercased() == key }
                .map { $0.1.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            if !values.isEmpty { return values.joined(separator: ", ") }
        }
        return nil
    }

    var title: String { tag("TITLE", "ALBUM") ?? fileName }
    var creator: String? { tag("AUTHOR", "ARTIST", "ALBUMARTIST") }
    var subtitle: String {
        var items: [String] = []
        if let series = tag("SERIES", "SHOW") {
            items.append([series, tag("SERIESINDEX", "MOVEMENTNUMBER")].compactMap { $0 }.joined(separator: " "))
        } else if let album = tag("ALBUM"), album != title {
            items.append(album)
        }
        items += [tag("PUBLISHER", "LABEL"), tag("DATE", "YEAR"), tag("GENRE", "LANGUAGE")].compactMap { $0 }
        return items.joined(separator: " · ")
    }

    static func time(_ milliseconds: Int) -> String {
        let seconds = max(0, milliseconds) / 1000
        return String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }
}
