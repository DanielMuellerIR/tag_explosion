import Foundation

enum ImageFileSignatures {
    private static let ambiguousRawSuffixes: Set<String> = ["arw", "nef", "pef"]
    private static let hevcImageBrands: Set<String> = ["heic", "heix", "hevc", "hevx", "heim", "heis", "hevm", "hevs"]
    private static let heifBrands: Set<String> = ["mif1", "msf1", "heif"]
    private static let avifBrands: Set<String> = ["avif", "avis"]
    private static let mediaBrands: Set<String> = ["isom", "mp41", "mp42", "mp71", "M4A ", "M4B ", "M4V ", "qt  ", "dash", "cmfc", "cmfs"]

    static func sniff(_ data: Data, url: URL, extension ext: String) throws -> MediaFileSignature? {
        if data.starts(with: [0xff, 0xd8, 0xff]) { return image("jpeg", ["jpg"]) }
        if data.starts(with: [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]) { return image("png") }
        if data.starts(with: "GIF87a".utf8) || data.starts(with: "GIF89a".utf8) { return image("gif") }
        if data.starts(with: "RIFF".utf8), data.dropFirst(8).starts(with: "WEBP".utf8) { return image("webp") }
        if data.starts(with: [0xff, 0x0a]) ||
            data.starts(with: [0, 0, 0, 12, 0x4a, 0x58, 0x4c, 0x20, 0x0d, 0x0a, 0x87, 0x0a]) {
            return image("jxl")
        }
        if data.starts(with: "FUJIFILMCCD-RAW ".utf8) { return image("raf") }
        if let signature = imageBrand(in: data) { return signature }
        if isBMP(data) { return image("bmp") }
        if isPSD(data) { return image("psd") }
        return try sniffTIFF(data, url: url, extension: ext)
    }

    private static func image(_ format: String, _ aliases: Set<String> = []) -> MediaFileSignature {
        MediaFileSignature(.image, format, aliases)
    }

    private static func integer(_ data: Data, at offset: Int, bytes: Int, littleEndian: Bool = false) -> UInt64? {
        guard offset >= 0, offset <= data.count, bytes <= data.count - offset else { return nil }
        var result: UInt64 = 0
        for index in 0..<bytes {
            let position = offset + (littleEndian ? bytes - 1 - index : index)
            result = (result << 8) | UInt64(data[data.startIndex + position])
        }
        return result
    }

    private static func imageBrand(in data: Data) -> MediaFileSignature? {
        guard data.dropFirst(4).starts(with: "ftyp".utf8),
              let shortSize = integer(data, at: 0, bytes: 4) else { return nil }
        let headerSize = shortSize == 1 ? 16 : 8
        let boxSize = shortSize == 1 ? integer(data, at: 8, bytes: 8) : shortSize
        guard let boxSize, boxSize >= headerSize + 8, boxSize <= min(data.count, 4_096),
              (boxSize - UInt64(headerSize)) % 4 == 0 else { return nil }
        let major = String(decoding: data.dropFirst(headerSize).prefix(4), as: UTF8.self)
        let compatibleStart = data.startIndex + headerSize + 8
        let boxEnd = data.startIndex + Int(boxSize)
        let compatible = Set(stride(from: compatibleStart, to: boxEnd, by: 4).map { offset in
            String(decoding: data[offset..<(offset + 4)], as: UTF8.self)
        })
        if major == "crx " { return image("cr3") }
        if avifBrands.contains(major) { return image("avif") }
        if hevcImageBrands.contains(major) { return image("heic", ["heif"]) }
        if isMediaBrand(major), major != "isom", !major.hasPrefix("iso") { return nil }

        if compatible.contains("crx ") { return image("cr3") }
        if !compatible.isDisjoint(with: avifBrands) { return image("avif") }
        if !compatible.isDisjoint(with: hevcImageBrands) { return image("heic", ["heif"]) }
        if heifBrands.contains(major), !compatible.contains(where: isMediaBrand) {
            return image("heif", ["heic"])
        }
        return nil
    }

    private static func isMediaBrand(_ brand: String) -> Bool {
        mediaBrands.contains(brand) || brand.hasPrefix("iso") || brand.hasPrefix("3gp") || brand.hasPrefix("3g2")
    }

    private static func isBMP(_ data: Data) -> Bool {
        guard data.starts(with: "BM".utf8), let size = integer(data, at: 2, bytes: 4, littleEndian: true),
              let imageOffset = integer(data, at: 10, bytes: 4, littleEndian: true),
              let headerSize = integer(data, at: 14, bytes: 4, littleEndian: true),
              [12, 16, 40, 52, 56, 64, 108, 124].contains(headerSize),
              imageOffset >= 14 + headerSize, size > imageOffset,
              let planes = integer(data, at: headerSize == 12 ? 22 : 26, bytes: 2, littleEndian: true),
              planes == 1 else { return false }
        return data.count >= Int(headerSize) + 14
    }

    private static func isPSD(_ data: Data) -> Bool {
        guard data.starts(with: "8BPS".utf8), integer(data, at: 4, bytes: 2) == 1,
              data.dropFirst(6).prefix(6).allSatisfy({ $0 == 0 }),
              let channels = integer(data, at: 12, bytes: 2), (1...56).contains(channels),
              let height = integer(data, at: 14, bytes: 4), (1...30_000).contains(height),
              let width = integer(data, at: 18, bytes: 4), (1...30_000).contains(width),
              let depth = integer(data, at: 22, bytes: 2), [1, 8, 16, 32].contains(depth),
              let mode = integer(data, at: 24, bytes: 2), [0, 1, 2, 3, 4, 7, 8, 9].contains(mode) else { return false }
        return true
    }

    private static func sniffTIFF(_ data: Data, url: URL, extension ext: String) throws -> MediaFileSignature? {
        let littleEndian = data.starts(with: "II".utf8)
        guard littleEndian || data.starts(with: "MM".utf8),
              let magic = integer(data, at: 2, bytes: 2, littleEndian: littleEndian),
              [42, 43, 0x4f52, 0x5352, 0x55].contains(magic),
              let stamp = FileStamp.current(of: url), stamp.size >= 8 else { return nil }
        let fileSize = UInt64(stamp.size)
        let big = magic == 43
        if big, integer(data, at: 4, bytes: 2, littleEndian: littleEndian) != 8
            || integer(data, at: 6, bytes: 2, littleEndian: littleEndian) != 0 { return nil }
        let headerSize = big ? 16 : 8
        let offsetSize = big ? 8 : 4
        guard let offset = integer(data, at: big ? 8 : 4, bytes: offsetSize, littleEndian: littleEndian),
              offset >= headerSize else { return nil }
        let countSize = big ? 8 : 2
        let entrySize = big ? 20 : 12
        guard offset <= fileSize, fileSize - offset >= countSize + offsetSize else { return nil }
        let count: UInt64?
        if offset <= data.count, UInt64(data.count) - offset >= countSize {
            count = integer(data, at: Int(offset), bytes: countSize, littleEndian: littleEndian)
        } else {
            let bytes = try LocalFile.prefix(of: url, limit: countSize, offset: offset)
            count = integer(bytes, at: 0, bytes: countSize, littleEndian: littleEndian)
        }
        guard let count, count <= (fileSize - offset - UInt64(countSize + offsetSize)) / UInt64(entrySize) else {
            return nil
        }
        if big { return image("tiff", ["tif"]) }
        if magic == 0x4f52 || magic == 0x5352 { return image("orf") }
        if magic == 0x55 {
            let rw2Magic: [UInt8] = [0x88, 0xe7, 0x74, 0xd8, 0xf8, 0x25, 0x1d, 0x4d,
                                    0x94, 0x7a, 0x6e, 0x77, 0x82, 0x2b, 0x5d, 0x6a]
            return littleEndian && offset >= 24 && data.dropFirst(8).starts(with: rw2Magic) ? image("rw2") : nil
        }
        if offset >= 16, data.dropFirst(8).starts(with: [0x43, 0x52, 0x02, 0x00]) { return image("cr2") }
        if let format = dngVersionTag(data, offset: offset, count: count, littleEndian: littleEndian) {
            return format
        }
        if let raw = try exifRawType(url) { return image(raw) }
        // ExifTool kann TIFF-Untertypen allein aus der Endung ableiten.
        // Für TIFF-artige RAW-Dateien mit passender Endung bleibt der
        // vorhandene Bearbeitungsweg erhalten, ohne den Hersteller zu raten.
        if ambiguousRawSuffixes.contains(ext) { return image(ext) }
        return image("tiff", ["tif"])
    }

    private static func dngVersionTag(_ data: Data, offset: UInt64, count: UInt64,
                                      littleEndian: Bool) -> MediaFileSignature? {
        guard offset < data.count else { return nil }
        let start = Int(offset) + 2
        let availableEntries = max(0, (data.count - start) / 12)
        for index in 0..<min(Int(count), availableEntries) {
            let entry = start + index * 12
            guard integer(data, at: entry, bytes: 2, littleEndian: littleEndian) == 50706,
                  integer(data, at: entry + 2, bytes: 2, littleEndian: littleEndian) == 1,
                  integer(data, at: entry + 4, bytes: 4, littleEndian: littleEndian) == 4,
                  data[data.startIndex + entry + 8] > 0 else { continue }
            return image("dng")
        }
        return nil
    }

    private static func exifRawType(_ url: URL) throws -> String? {
        guard let executable = try? ExifTool.locateExecutable() else { return nil }
        try LocalFile.requireReadable(url)
        let arguments = ["-config", "", "-fast2", "-s3", "-FileType", "-DNGVersion", ExternalToolRunner.toolArgument(for: url)]
        guard let output = try? ExternalToolRunner.run(executable, arguments, processTimeout: 2, outputLimit: 256),
              let text = String(data: output, encoding: .utf8) else { return nil }
        let lines = text.split(whereSeparator: \.isNewline)
        guard let type = lines.first?.lowercased() else { return nil }
        if type == "dng", lines.count == 2 {
            let version = lines[1].split(separator: ".", omittingEmptySubsequences: false)
            return version.count == 4 && version.allSatisfy { UInt8($0) != nil } && version[0] != "0" ? type : nil
        }
        let suffix = MediaFormats.canonicalFileURL(url).pathExtension.lowercased()
        return ambiguousRawSuffixes.contains(type) && type != suffix ? type : nil
    }
}
