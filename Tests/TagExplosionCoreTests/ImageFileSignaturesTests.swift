import Foundation
import Testing
@testable import TagExplosionCore

@Suite("Bildsignaturen")
struct ImageFileSignaturesTests {
    @Test("Starke Bildsignaturen ohne Endung", arguments: [
        ([UInt8](arrayLiteral: 0xff, 0xd8, 0xff), "jpeg"),
        ([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a], "png"),
        (Array("GIF89a".utf8), "gif"),
        (Array("RIFF\0\0\0\0WEBP".utf8), "webp"),
        ([0xff, 0x0a, 0, 0], "jxl"),
        ([0, 0, 0, 12, 0x4a, 0x58, 0x4c, 0x20, 0x0d, 0x0a, 0x87, 0x0a], "jxl"),
        (Array("FUJIFILMCCD-RAW ".utf8), "raf"),
        (bmp(), "bmp"),
        (psd(), "psd")
    ])
    func signatures(input: ([UInt8], String)) throws {
        let detected = try sniff(input.0)
        #expect(detected?.kind == .image)
        #expect(detected?.subformat == input.1)
    }

    @Test("BMFF prüft Haupt- und kompatible Marken innerhalb der Typbox")
    func bmffBrands() throws {
        #expect(try sniff(ftyp("mif1", ["avif", "miaf"]))?.subformat == "avif")
        #expect(try sniff(ftyp("msf1", ["avis"]))?.subformat == "avif")
        #expect(try sniff(ftyp("isom", ["heic"]))?.subformat == "heic")
        #expect(try sniff(ftyp("mif1", ["miaf"]))?.subformat == "heif")
        #expect(try sniff(ftyp("crx ", ["isom"]))?.subformat == "cr3")
        #expect(try sniff(ftyp("mif1", ["mp42"])) == nil)
        #expect(try sniff(ftyp("isom", ["mif1"])) == nil)
        #expect(try sniff(ftyp("M4A ", ["heic"])) == nil)
        #expect(try sniff(ftyp("isom", []) + Array("heic".utf8)) == nil)
        #expect(try sniff(Array(ftyp("heic", ["mif1"]).dropLast())) == nil)
    }

    @Test("TIFF benötigt ein plausibles IFD, auch außerhalb der Startprobe")
    func tiffDirectory() throws {
        #expect(try sniff(tiff())?.subformat == "tiff")
        #expect(try sniff(tiff(), suffix: "nef")?.subformat == "nef")
        #expect(try sniff(tiff(), suffix: "dng")?.subformat == "tiff")
        #expect(try sniff(tiff(), suffix: "rw2")?.subformat == "tiff")
        #expect(try sniff(Array(tiff().dropLast())) == nil)
        #expect(try sniff(tiff(offset: 80_000))?.subformat == "tiff")

        let bigTIFF: [UInt8] = [0x4d, 0x4d, 0, 43, 0, 8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 16]
        let image = try #require(try sniff(bigTIFF + Array(repeating: 0, count: 16)))
        #expect(image.subformat == "tiff" && image.extensions.contains("tif"))
        #expect(try sniff(bigTIFF + Array(repeating: 0, count: 8)) == nil)
    }

    @Test("RAW-Kennungen schlagen falsche Endungen")
    func rawIdentifiers() throws {
        let cr2 = tiff(offset: 16, extraHeader: [0x43, 0x52, 0x02, 0, 0, 0, 0, 0])
        let rw2 = tiff(magic: 0x55, offset: 24,
                       extraHeader: [0x88, 0xe7, 0x74, 0xd8, 0xf8, 0x25, 0x1d, 0x4d,
                                     0x94, 0x7a, 0x6e, 0x77, 0x82, 0x2b, 0x5d, 0x6a])
        let orf = tiff(magic: 0x4f52)
        let dng = tiff(entries: [tiffEntry(tag: 50706, type: 1, count: 4, value: [1, 4, 0, 0])])
        for (bytes, expected) in [(cr2, "cr2"), (rw2, "rw2"), (orf, "orf"), (dng, "dng")] {
            let detected = try #require(try sniff(bytes, suffix: "tif"))
            #expect(detected.subformat == expected)
            #expect(!detected.extensions.contains("tif"))
        }
        #expect(try sniff(tiff(magic: 0x55), suffix: "rw2") == nil)
    }

    @Test("Kameraspezifische Kompression statt Herstellername unterscheidet TIFF-RAW",
          .enabled(if: (try? ExifTool.locateExecutable()) != nil),
          arguments: [("SONY", 32767, "arw"), ("NIKON", 34713, "nef"), ("PENTAX", 65535, "pef")])
    func rawByExifTool(sample: (String, Int, String)) throws {
        let (make, compression, format) = sample
        let makeBytes = Array(make.utf8) + [0]
        let makeEntry = tiffEntry(tag: 271, type: 2, count: makeBytes.count, value: little32(38))
        let normal = tiff(entries: [tiffEntry(tag: 259, type: 3, count: 1, value: little32(1)), makeEntry]) + makeBytes
        let raw = tiff(entries: [tiffEntry(tag: 259, type: 3, count: 1, value: little32(compression)), makeEntry]) + makeBytes
        #expect(try sniff(normal)?.subformat == "tiff")
        #expect(try sniff(raw)?.subformat == format)
        #expect(try sniff(raw, suffix: "tif")?.subformat == format)
    }

    @Test("DNG hinter der Startprobe benötigt einen auslesbaren Versions-Tag",
          .enabled(if: (try? ExifTool.locateExecutable()) != nil))
    func dngByExifTool() throws {
        let version = tiffEntry(tag: 50706, type: 1, count: 4, value: [1, 4, 0, 0])
        #expect(try sniff(tiff(offset: 80_000, entries: [version]), suffix: "dng")?.subformat == "dng")
        #expect(try sniff(tiff(offset: 80_000), suffix: "dng")?.subformat == "tiff")
    }

    @Test("Mehrdeutige Vorsilben bleiben ohne Bildsignatur")
    func weakPrefixes() throws {
        #expect(try sniff(Array("BM ordinary text".utf8)) == nil)
        #expect(try sniff(Array("8BPS ordinary text".utf8)) == nil)
        #expect(try sniff(Array("OggS".utf8) + Array(repeating: 0, count: 64)) == nil)
    }

    private func sniff(_ bytes: [UInt8], suffix: String = "") throws -> MediaFileSignature? {
        let baseURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = suffix.isEmpty ? baseURL : baseURL.appendingPathExtension(suffix)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(bytes).write(to: url)
        var prefix = Data([0])
        prefix.append(try LocalFile.prefix(of: url, limit: 64 * 1024))
        return try ImageFileSignatures.sniff(prefix.dropFirst(), url: url, extension: suffix)
    }

    private func ftyp(_ major: String, _ compatible: [String]) -> [UInt8] {
        let size = UInt8(16 + compatible.count * 4)
        return [0, 0, 0, size] + Array("ftyp".utf8) + Array(major.utf8) + [0, 0, 0, 0]
            + compatible.flatMap { $0.utf8 }
    }

    private static func bmp() -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 58)
        bytes[0...1] = [0x42, 0x4d]
        bytes[2] = 58
        bytes[10] = 54
        bytes[14] = 40
        bytes[18] = 1
        bytes[22] = 1
        bytes[26] = 1
        bytes[28] = 24
        return bytes
    }

    private static func psd() -> [UInt8] {
        [0x38, 0x42, 0x50, 0x53, 0, 1, 0, 0, 0, 0, 0, 0, 0, 3,
         0, 0, 0, 1, 0, 0, 0, 1, 0, 8, 0, 3]
    }

    private func little32(_ value: Int) -> [UInt8] {
        (0..<4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
    }

    private func tiff(magic: Int = 42, offset: Int = 8, extraHeader: [UInt8] = [],
                      entries: [[UInt8]] = []) -> [UInt8] {
        let header: [UInt8] = [0x49, 0x49, UInt8(truncatingIfNeeded: magic), UInt8(magic >> 8)]
        let gap = [UInt8](repeating: 0, count: offset - header.count - 4 - extraHeader.count)
        var result = header
        result.append(contentsOf: little32(offset))
        result.append(contentsOf: extraHeader)
        result.append(contentsOf: gap)
        result.append(contentsOf: [UInt8(entries.count), 0])
        for entry in entries { result.append(contentsOf: entry) }
        result.append(contentsOf: [0, 0, 0, 0])
        return result
    }

    private func tiffEntry(tag: Int, type: UInt8, count: Int, value: [UInt8]) -> [UInt8] {
        [UInt8(truncatingIfNeeded: tag), UInt8(tag >> 8), type, 0] + little32(count) + value
    }
}
