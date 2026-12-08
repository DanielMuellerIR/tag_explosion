import Foundation
import ZIPFoundation

enum InspectorZip {
    static let zipMagic: [UInt8] = [0x50, 0x4b, 0x03, 0x04]
    static let probeEntryLimit = 256
    static let openEntryLimit = 2_048

    static func open(_ source: InspectorSource) throws -> Archive {
        switch source {
        case .file(let url):
            try LocalFile.requireReadable(url)
            return try ZipContainer.open(url: url, accessMode: .read)
        case .embedded(_, let data):
            return try Archive(data: data, accessMode: .read)
        }
    }

    static func verifiedEntries(in archive: Archive, source: InspectorSource,
                                cancellation: ExternalToolRunner.Cancellation?) throws -> [Entry] {
        let expected: UInt64
        do {
            switch source {
            case .file(let url):
                expected = try ZipContainer.declaredEntryCount(at: url, limit: openEntryLimit, cancellation: cancellation)
            case .embedded(let name, let data):
                expected = try ZipContainer.declaredEntryCount(in: data, path: name, limit: openEntryLimit,
                                                                cancellation: cancellation)
            }
        } catch TagError.cannotOpen {
            throw InspectorError.unsupportedFormat
        }
        var entries: [Entry] = []
        for entry in archive {
            try Task.checkCancellation()
            try cancellation?.check()
            guard entries.count < expected else { throw InspectorError.unsupportedFormat }
            entries.append(entry)
        }
        guard entries.count == expected else { throw InspectorError.unsupportedFormat }
        return entries
    }

    static func safePath(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        return !path.isEmpty && path.utf8.count <= 1024 && !path.contains("\\")
            && !path.unicodeScalars.contains { $0.value < 32 || $0.value == 127 }
            && !parts.contains { $0.isEmpty || $0 == "." || $0 == ".." }
            && parts.first?.contains(":") != true
    }

    /// Liest nur einen Ausschnitt eines ZIP-Mitglieds. Eine positive Probe
    /// wird beim vollständigen Lesen zusätzlich über Länge und CRC geprüft.
    static func prefix(of entry: Entry, in archive: Archive,
                       byteLimit: Int, compressedLimit: Int) throws -> Data {
        guard entry.type == .file, entry.compressedSize <= compressedLimit,
              byteLimit > 0 else { throw InspectorError.limitExceeded }
        var data = Data()
        do {
            _ = try archive.extract(entry, bufferSize: min(byteLimit, 16 * 1024), skipCRC32: true) { chunk in
                data.append(chunk.prefix(byteLimit - data.count))
                if data.count == byteLimit { throw PrefixEnd.reached }
            }
        } catch PrefixEnd.reached {
        }
        return data
    }

    private enum PrefixEnd: Error {
        case reached
    }
}
