import CXZShim
import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

enum InspectorTar {
    static let xzMagic = Data([0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00])

    struct Limits {
        var maximumCompressedBytes = 512 * 1_024 * 1_024
        var maximumExpandedBytes = 2 * 1_024 * 1_024 * 1_024
        var maximumHeaders = 4_096
    }

    struct Member {
        let path: String
        let byteSize: Int
    }

    final class Reader {
        private let decoder: Decoder
        private let maximumHeaders: Int
        private var headers = 0
        private var remainingPayload = 0
        private var padding = 0
        private var memberPending = false
        private var ended = false

        init(source: InspectorSource, limits: Limits = .init(),
             cancellation: ExternalToolRunner.Cancellation? = nil) throws {
            guard limits.maximumCompressedBytes > 0, limits.maximumExpandedBytes > 0,
                  limits.maximumHeaders > 0 else { throw InspectorError.limitExceeded }
            try Task.checkCancellation()
            try cancellation?.check()
            decoder = try Decoder(source: source, limits: limits, cancellation: cancellation)
            maximumHeaders = limits.maximumHeaders
        }

        // Nur das Erreichen des Archivendes prüft auch den XZ-Index und die Prüfsumme des gesamten Datenstroms.
        func next() throws -> Member? {
            guard !ended else { return nil }
            try drain(upTo: remainingPayload) { _ in }
            try skipPadding()
            memberPending = false
            var extendedName: String?
            var extendedSize: Int?
            var pendingExtension = false
            while true {
                let block = try decoder.readExactly(512)
                if block.allSatisfy({ $0 == 0 }) {
                    guard !pendingExtension, try decoder.readExactly(512).allSatisfy({ $0 == 0 }) else {
                        throw InspectorError.unsupportedFormat
                    }
                    try decoder.finishTar()
                    ended = true
                    return nil
                }
                guard headers < maximumHeaders else { throw InspectorError.limitExceeded }
                headers += 1
                let header = try Header(block)
                if header.type == 120 || header.type == 76 {
                    // PAX- und GNU-Namenseinträge gehören ausschließlich zum folgenden logischen Mitglied.
                    pendingExtension = true
                    guard header.size <= 64 * 1024 else { throw InspectorError.limitExceeded }
                    let data = try decoder.readExactly(header.size)
                    padding = Self.padding(for: header.size)
                    try skipPadding()
                    if header.type == 120 {
                        let attributes = try Self.pax(data)
                        extendedName = attributes.path ?? extendedName
                        extendedSize = attributes.size ?? extendedSize
                    } else {
                        extendedName = try Self.terminatedUTF8(data)
                    }
                    continue
                }
                let size = extendedSize ?? header.size
                let directory = header.type == 53
                guard directory || header.type == 0 || header.type == 48 else {
                    throw InspectorError.unsupportedFormat
                }
                let path = try Self.normalizedPath(extendedName ?? header.path(), directory: directory)
                extendedName = nil
                extendedSize = nil
                pendingExtension = false
                if directory {
                    guard size == 0 else { throw InspectorError.unsupportedFormat }
                    continue
                }
                guard size <= decoder.remainingExpandedBytes else { throw InspectorError.limitExceeded }
                remainingPayload = size
                padding = Self.padding(for: size)
                memberPending = true
                return Member(path: path, byteSize: size)
            }
        }

        func readPayload(upTo maximumBytes: Int) throws -> Data {
            var result = Data()
            try consumePayload(upTo: min(maximumBytes, InspectorLimits.memberBytes)) { result.append($0) }
            return result
        }

        func consumePayload(upTo maximumBytes: Int, _ visit: (Data) throws -> Void) throws {
            guard memberPending else { throw InspectorError.invalidPage }
            try drain(upTo: maximumBytes, visit)
            memberPending = false
        }

        private func drain(upTo maximumBytes: Int, _ visit: (Data) throws -> Void) throws {
            guard remainingPayload <= maximumBytes else { throw InspectorError.limitExceeded }
            while remainingPayload > 0 {
                let fragment = try decoder.read(upTo: min(remainingPayload, Decoder.chunkSize))
                guard !fragment.isEmpty else { throw InspectorError.unsupportedFormat }
                remainingPayload -= fragment.count
                try visit(fragment)
            }
        }

        private func skipPadding() throws {
            guard try decoder.readExactly(padding).allSatisfy({ $0 == 0 }) else {
                throw InspectorError.unsupportedFormat
            }
            padding = 0
        }

        private static func padding(for size: Int) -> Int { (512 - size % 512) % 512 }

        private static func normalizedPath(_ raw: String, directory: Bool) throws -> String {
            var path = raw[...]
            while path.hasPrefix("./") { path = path.dropFirst(2) }
            if directory, path == "." || path.isEmpty { return "" }
            if directory, path.hasSuffix("/") { path = path.dropLast() }
            let components = path.split(separator: "/", omittingEmptySubsequences: false)
            guard !path.isEmpty, path.utf8.count <= 4_096, !path.contains("\\"), !path.contains(":"),
                  !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
                  components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
                throw InspectorError.unsupportedFormat
            }
            return components.joined(separator: "/")
        }

        fileprivate static func terminatedUTF8(_ data: some Collection<UInt8>) throws -> String {
            let text = data.prefix { $0 != 0 }
            guard data.dropFirst(text.count).allSatisfy({ $0 == 0 }),
                  let value = String(bytes: text, encoding: .utf8) else { throw InspectorError.unsupportedFormat }
            return value
        }

        private static func pax(_ data: Data) throws -> (path: String?, size: Int?) {
            var offset = data.startIndex
            var values: (String?, Int?) = (nil, nil)
            while offset < data.endIndex {
                let tail = data[offset...]
                guard let separator = tail.firstIndex(of: 32),
                      let length = decimal(tail[..<separator]), length <= tail.count,
                      length > separator - offset + 2 else { throw InspectorError.unsupportedFormat }
                let end = offset + length
                guard data[end - 1] == 10, let equals = data[(separator + 1)..<(end - 1)].firstIndex(of: 61),
                      let key = String(bytes: data[(separator + 1)..<equals], encoding: .utf8),
                      !key.isEmpty else { throw InspectorError.unsupportedFormat }
                let value = data[(equals + 1)..<(end - 1)]
                if key == "path" {
                    guard let path = String(bytes: value, encoding: .utf8), !path.isEmpty else {
                        throw InspectorError.unsupportedFormat
                    }
                    values.0 = path
                } else if key == "size" {
                    guard let size = decimal(value) else { throw InspectorError.unsupportedFormat }
                    values.1 = size
                } else if key == "linkpath" || key.hasPrefix("GNU.sparse") || key.hasPrefix("SCHILY.realsize")
                            || (key == "SCHILY.filetype" && value.elementsEqual("sparse".utf8)) {
                    throw InspectorError.unsupportedFormat
                }
                offset = end
            }
            return values
        }

        private static func decimal(_ bytes: Data.SubSequence) -> Int? {
            guard !bytes.isEmpty, bytes.allSatisfy({ (48...57).contains($0) }) else { return nil }
            return Int(String(decoding: bytes, as: UTF8.self))
        }
    }

    private struct Header {
        private let nameBytes: Data
        private let prefixBytes: Data
        let size: Int
        let type: UInt8

        init(_ bytes: Data) throws {
            let checksum = try Self.octal(bytes[148..<156])
            let sum = bytes[..<148].reduce(8 * 32) { $0 + Int($1) } + bytes[156...].reduce(0) { $0 + Int($1) }
            let format = Array(bytes[257..<265])
            let posix = format == [117, 115, 116, 97, 114, 0, 48, 48]
            let gnu = format == [117, 115, 116, 97, 114, 32, 32, 0]
            guard checksum == sum, posix || gnu else { throw InspectorError.unsupportedFormat }
            size = try Self.size(bytes[124..<136])
            type = bytes[156]
            nameBytes = bytes[..<100]
            prefixBytes = posix ? bytes[345..<500] : Data()
        }

        func path() throws -> String {
            // Ein Langname kann im alten Feld mitten in UTF-8 abgeschnitten sein.
            let name = try Reader.terminatedUTF8(nameBytes)
            let prefix = try Reader.terminatedUTF8(prefixBytes)
            return prefix.isEmpty ? name : prefix + "/" + name
        }

        private static func size(_ bytes: Data.SubSequence) throws -> Int {
            guard let first = bytes.first, first & 0x80 != 0 else { return try octal(bytes) }
            guard first & 0x40 == 0 else { throw InspectorError.unsupportedFormat }
            var value = Int(first & 0x7F)
            for byte in bytes.dropFirst() {
                guard value <= (Int.max - Int(byte)) / 256 else { throw InspectorError.limitExceeded }
                value = value * 256 + Int(byte)
            }
            return value
        }

        private static func octal(_ bytes: Data.SubSequence) throws -> Int {
            let field = bytes.drop(while: { $0 == 32 })
            let digits = field.prefix { (48...55).contains($0) }
            guard !digits.isEmpty, field.dropFirst(digits.count).allSatisfy({ $0 == 0 || $0 == 32 }),
                  let value = Int(String(decoding: digits, as: UTF8.self), radix: 8) else {
                throw InspectorError.unsupportedFormat
            }
            return value
        }
    }

    private final class Decoder {
        static let chunkSize = 32 * 1_024
        private let state: OpaquePointer
        private let readInput: (Int) throws -> Data
        private let cancellation: ExternalToolRunner.Cancellation?
        private var remainingCompressedBytes: Int
        private(set) var remainingExpandedBytes: Int
        private var input = Data()
        private var inputOffset = 0
        private var reachedInputEnd = false
        private var reachedStreamEnd = false

        init(source: InspectorSource, limits: Limits, cancellation: ExternalToolRunner.Cancellation?) throws {
            readInput = try Self.inputReader(source)
            guard let state = tagx_xz_create(64 * 1_024 * 1_024) else { throw InspectorError.limitExceeded }
            self.state = state
            self.cancellation = cancellation
            remainingCompressedBytes = limits.maximumCompressedBytes
            remainingExpandedBytes = limits.maximumExpandedBytes
        }

        deinit { tagx_xz_destroy(state) }

        func readExactly(_ count: Int) throws -> Data {
            var result = Data()
            while result.count < count {
                let fragment = try read(upTo: min(Self.chunkSize, count - result.count))
                guard !fragment.isEmpty else { throw InspectorError.unsupportedFormat }
                result.append(fragment)
            }
            return result
        }

        func read(upTo count: Int) throws -> Data {
            while !reachedStreamEnd {
                try Task.checkCancellation()
                try cancellation?.check()
                if inputOffset == input.count, !reachedInputEnd {
                    let allowed = min(Self.chunkSize, remainingCompressedBytes)
                    input = try readInput(max(1, allowed))
                    guard input.count <= allowed else { throw InspectorError.limitExceeded }
                    inputOffset = 0
                    remainingCompressedBytes -= input.count
                    reachedInputEnd = input.isEmpty
                }
                var consumed = input.count - inputOffset
                var produced = min(count, max(1, remainingExpandedBytes))
                var output = Data(count: produced)
                let result = input.withUnsafeBytes { inputBytes in
                    output.withUnsafeMutableBytes { outputBytes in
                        tagx_xz_decode(state, inputBytes.baseAddress?.advanced(by: inputOffset)
                            .assumingMemoryBound(to: UInt8.self), &consumed,
                            outputBytes.baseAddress?.assumingMemoryBound(to: UInt8.self), &produced, reachedInputEnd)
                    }
                }
                if result == TAGX_XZ_LIMIT || produced > remainingExpandedBytes {
                    throw InspectorError.limitExceeded
                }
                guard result == TAGX_XZ_CONTINUE || result == TAGX_XZ_END else {
                    throw InspectorError.unsupportedFormat
                }
                reachedStreamEnd = result == TAGX_XZ_END
                guard reachedStreamEnd || consumed > 0 || produced > 0 else {
                    throw InspectorError.unsupportedFormat
                }
                inputOffset += consumed
                remainingExpandedBytes -= produced
                if produced > 0 {
                    output.count = produced
                    return output
                }
            }
            return Data()
        }

        func finishTar() throws {
            var partialBlock = 0
            while true {
                let fragment = try read(upTo: Self.chunkSize)
                if fragment.isEmpty { break }
                guard fragment.allSatisfy({ $0 == 0 }) else { throw InspectorError.unsupportedFormat }
                partialBlock = (partialBlock + fragment.count) % 512
            }
            guard partialBlock == 0 else { throw InspectorError.unsupportedFormat }
        }

        private static func inputReader(_ source: InspectorSource) throws -> (Int) throws -> Data {
            switch source {
            case .embedded(_, let data):
                var offset = data.startIndex
                return { maximum in
                    let end = offset + min(maximum, data.endIndex - offset)
                    defer { offset = end }
                    return Data(data[offset..<end])
                }
            case .file(let url):
                try LocalFile.requireReadable(url)
                let target = MediaFormats.canonicalFileURL(url)
                #if os(Windows)
                let handle: FileHandle
                do {
                    handle = try FileHandle(forReadingFrom: target)
                } catch {
                    throw TagError.cannotOpen(path: url.path)
                }
                return { try handle.read(upToCount: $0) ?? Data() }
                #else
                // Wie bei der Signaturprobe einen zwischenzeitlichen Wechsel auf ein FIFO oder einen Platzhalter abfangen.
                let descriptor = open(target.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
                guard descriptor >= 0 else { throw TagError.cannotOpen(path: url.path) }
                let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
                var metadata = stat()
                guard fstat(descriptor, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFREG else {
                    throw TagError.cannotOpen(path: url.path)
                }
                #if canImport(Darwin)
                if metadata.st_flags & UInt32(SF_DATALESS) != 0 {
                    throw TagError.notLocallyAvailable(path: url.path)
                }
                #endif
                return { try handle.read(upToCount: $0) ?? Data() }
                #endif
            }
        }
    }
}
