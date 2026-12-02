import Foundation
import TagExplosionTestSupport
import Testing
@testable import TagExplosionCore

@Suite("Audio- und Videosignaturen")
struct AudioFileSignaturesTests {
    private static let fixtures = [
        "mp3": "mp3", "mp2": "mp2", "flac": "flac", "ogg": "ogg", "opus": "opus",
        "wav": "wav", "wv": "wv", "aiff": "aiff", "aifc": "aiff", "au": "au",
        "mp4": "mp4", "m4a": "m4a", "m4b": "m4a", "m4v": "m4v",
        "mkv": "mkv", "mka": "mkv", "3gp": "3gp", "3g2": "3g2", "ogv": "ogv",
        "mod": "mod", "xm": "xm", "s3m": "s3m", "it": "it",
    ]

    @Test("Generierte Medien erkennen", arguments: fixtures.keys.sorted())
    func generatedFixture(ext: String) throws {
        let url = try MediaTestFixtures.directory().appendingPathComponent("sample.\(ext)")
        let data = try LocalFile.prefix(of: url, limit: 64 * 1024)
        let signature = try #require(try AudioFileSignatures.sniff(data, url: url, extension: "jpg"))
        #expect(signature.kind == .audio)
        #expect(signature.subformat == Self.fixtures[ext])
        #expect(signature.extensions.contains(ext))
        #expect(!signature.extensions.contains("jpg"))
    }

    @Test("Großes ID3v2-Tag überspringen, Nutzdaten am exakten Offset prüfen")
    func id3Payload() throws {
        let fixtures = try MediaTestFixtures.directory()
        let audioURL = fixtures.appendingPathComponent("sample.flac")
        let flac = try LocalFile.prefix(of: audioURL, limit: 16 * 1024)
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-audio-signature-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("audio")
        let tagSize = 128 * 1024
        let header = Data([0x49, 0x44, 0x33, 4, 0, 0x10, 0, 8, 0, 0])
        let footer = Data([0x33, 0x44, 0x49]) + header.dropFirst(3)
        let tag = header + Data(repeating: 0, count: tagSize) + footer
        for (payload, expected) in [(flac, "flac"), (Data("beliebige Daten".utf8), nil), (Data(), nil)] {
            try (tag + payload).write(to: url)
            let prefix = try LocalFile.prefix(of: url, limit: 64 * 1024)
            let signature = try AudioFileSignatures.sniff(prefix, url: url, extension: "")
            #expect(signature?.subformat == expected)
        }
    }

    @Test("Ein einzelner oder widersprüchlicher MPEG-Frame reicht nicht")
    func mpegFrames() throws {
        let frame = Data([0xff, 0xfb, 0x50, 0xc0]) + Data(repeating: 0, count: 204)
        let otherRate = Data([0xff, 0xfb, 0x54, 0xc0]) + Data(repeating: 0, count: 188)
        #expect(try detect(frame) == nil)
        #expect(try detect(frame + otherRate) == nil)
        #expect(try detect(frame + frame) == "mp3")
    }

    @Test("Ogg-Video gewinnt bei mehreren logischen Strömen")
    func multiplexedOgg() throws {
        let vorbis = Data([1]) + Data("vorbis".utf8) + Data(repeating: 0, count: 23)
        let opus = Data("OpusHead".utf8) + Data(repeating: 0, count: 11)
        let speex = Data("Speex   ".utf8) + Data(repeating: 0, count: 72)
        let flac = Data([0x7f]) + Data("FLAC".utf8) + Data([1, 0, 0, 1])
            + Data("fLaC".utf8) + Data(repeating: 0, count: 38)
        let video = Data("OVP80".utf8) + Data(repeating: 0, count: 21)
        #expect(try detect(oggPage(vorbis)) == "ogg")
        #expect(try detect(oggPage(opus)) == "opus")
        #expect(try detect(oggPage(speex)) == "spx")
        #expect(try detect(oggPage(flac)) == "oggFlac")
        #expect(try detect(oggPage(vorbis) + oggPage(video, stream: 2)) == "ogv")
        #expect(try detect(oggPage(opus).dropLast()) == nil)
    }

    private func oggPage(_ firstPacket: Data, stream: UInt8 = 1) -> Data {
        var header = Data("OggS".utf8) + Data([0, 2]) + Data(repeating: 0, count: 20)
        header[14] = stream
        return header + Data([1, UInt8(firstPacket.count)]) + firstPacket
    }

    @Test("EBML-DocType muss ein vollständiges Element im Header sein")
    func ebmlDocType() throws {
        let magic = Data([0x1a, 0x45, 0xdf, 0xa3])
        let webm = Data([0x42, 0x82, 0x84]) + Data("webm".utf8)
        #expect(try detect(magic + Data([0x87]) + webm) == "webm")
        #expect(try detect(magic + Data([0x86]) + webm) == nil)
        #expect(try detect(magic + Data([0xff]) + webm) == nil)
        #expect(try detect(magic + Data([0x89, 0xec, 0x87]) + webm) == nil)
    }

    @Test("Kompatibilitätsbrands zählen, abgeschnittene ftyp-Boxen nicht")
    func isoMediaBrands() throws {
        let prefix = Data([0, 0, 0, 20]) + Data("ftyptest".utf8) + Data(repeating: 0, count: 4)
        #expect(try detect(prefix + Data("3g2a".utf8)) == "3g2")
        #expect(try detect(prefix + Data("isom".utf8)) == "mp4")
        #expect(try detect(prefix + Data("qt  ".utf8)) == "mov")
        #expect(try detect(prefix) == nil)
        #expect(try detect(prefix + Data("test".utf8)) == nil)
    }

    @Test("15-Sample-MOD braucht passende Dateigröße und eine erreichbare Sample-Note")
    func legacyModule() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        var module = Data(repeating: 0, count: 600 + 1024 + 8)
        module[43] = 4
        module[45] = 64
        module[470] = 1
        module[471] = 120
        module[600] = 1
        module[601] = 0xac
        module[602] = 0x10

        try module.write(to: url)
        #expect(try detectFile(url) == "mod")
        try (module + Data([0])).write(to: url)
        #expect(try detectFile(url) == nil)
        for (offset, value) in [(45, UInt8(65)), (472, 64), (600, 4), (602, 0x20)] {
            var damaged = module
            damaged[offset] = value
            try damaged.write(to: url)
            #expect(try detectFile(url) == nil)
        }

        var lastPattern = Data(module.prefix(600))
        lastPattern[472] = 63
        lastPattern += Data(repeating: 0, count: 63 * 1024) + module.dropFirst(600)
        try lastPattern.write(to: url)
        #expect(try detectFile(url) == "mod")

        let lastPatternStart = 600 + 63 * 1024
        lastPattern[600..<604] = lastPattern[lastPatternStart..<(lastPatternStart + 4)]
        lastPattern[lastPatternStart..<(lastPatternStart + 4)] = Data(repeating: 0, count: 4)
        try lastPattern.write(to: url)
        #expect(try detectFile(url) == nil)
    }

    @Test("QuickTime-Atome nach großem mdat gezielt lesen und den Dateischluss prüfen")
    func legacyMovie() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        // Sparse mdat: Die Nutzdaten werden weder geschrieben noch gelesen.
        let end: UInt64 = 512 * 1024
        let header = Data([0, 0, 0, 1]) + Data("mdat".utf8)
            + Data([0, 0, 0, 0, 0, 8, 0, 0])
        try header.write(to: url)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        var movieHeader = Data(repeating: 0, count: 100)
        movieHeader[14] = 3
        movieHeader[15] = 232
        let movie = atom("moov", atom("mvhd", movieHeader))
        try handle.seek(toOffset: end)
        try handle.write(contentsOf: movie)
        #expect(try detectFile(url) == "mov")
        try handle.write(contentsOf: Data([0, 0, 0]))
        #expect(try detectFile(url) == nil)

        try handle.truncate(atOffset: end)
        try handle.seek(toOffset: end)
        try handle.write(contentsOf: atom("ftyp", Data("test\0\0\0\0qt  ".utf8)))
        #expect(try detectFile(url) == "mov")

        try handle.truncate(atOffset: end)
        try handle.seek(toOffset: end)
        try handle.write(contentsOf: atom("moov", atom("mvhd", Data(repeating: 0, count: 100))))
        #expect(try detectFile(url) == nil)
    }

    private func atom(_ type: String, _ body: Data) -> Data {
        var length = UInt32(body.count + 8).bigEndian
        return withUnsafeBytes(of: &length) { Data($0) } + Data(type.utf8) + body
    }

    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("tagx-audio-legacy-\(UUID().uuidString)")
    }

    private func detectFile(_ url: URL) throws -> String? {
        let bytes = try LocalFile.prefix(of: url, limit: 64 * 1024)
        return try AudioFileSignatures.sniff(bytes, url: url, extension: "")?.subformat
    }

    private func detect(_ data: Data) throws -> String? {
        try AudioFileSignatures.sniff(data, url: URL(fileURLWithPath: "/nicht-geöffnet"), extension: "")?.subformat
    }
}
