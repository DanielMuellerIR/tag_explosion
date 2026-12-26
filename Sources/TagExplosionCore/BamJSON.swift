import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

enum BamJSON {
    static let maximumBytes = 32 * 1024 * 1024
    private static let formatName = "BAM-Dokument"
    private static let formatBytes = Data(formatName.utf8)
    private static let unicodeEscape = Data([92, 117])

    struct Document: Sendable {
        let root: [String: Value]
        let version: String
    }

    struct StringToken: Sendable {
        let range: Range<Int>
        let decodedUTF8Bytes: Int
        fileprivate let hasEscapes: Bool
        fileprivate let base64Padding: Int

        var quotedRange: Range<Int> { (range.lowerBound - 1)..<(range.upperBound + 1) }

        var estimatedBase64Bytes: Int {
            max(0, decodedUTF8Bytes / 4 * 3 + decodedUTF8Bytes % 4 * 3 / 4 - base64Padding)
        }
    }

    enum Value: Sendable {
        case object([String: Value])
        case array([Value])
        case string(StringToken)
        case number(String)
        case bool(Bool)
        case null

        var object: [String: Value]? {
            if case .object(let value) = self { return value }
            return nil
        }

        var array: [Value]? {
            if case .array(let value) = self { return value }
            return nil
        }

        var string: StringToken? {
            if case .string(let value) = self { return value }
            return nil
        }

        subscript(_ key: String) -> Value? { object?[key] }
    }

    static func hasSignature(_ data: Data) -> Bool {
        // Das Formatwort kann auch vollständig aus JSON-Unicode-Escapes bestehen.
        guard data.count <= maximumBytes,
              data.range(of: formatBytes) != nil || data.range(of: unicodeEscape) != nil else {
            return false
        }
        return (try? parse(data, retain: false, cancellation: nil)) != nil
    }

    static func scan(_ data: Data, cancellation: ExternalToolRunner.Cancellation? = nil) throws -> Document {
        try parse(data, retain: true, cancellation: cancellation)
    }

    private static func parse(_ data: Data, retain: Bool,
                              cancellation: ExternalToolRunner.Cancellation?) throws -> Document {
        try Task.checkCancellation()
        try cancellation?.check()
        guard data.count <= maximumBytes else { throw InspectorError.limitExceeded }
        return try data.withUnsafeBytes { bytes in
            var scanner = Scanner(bytes: bytes.bindMemory(to: UInt8.self), cancellation: cancellation)
            return try scanner.document(retain: retain)
        }
    }

    static func text(_ token: StringToken, in data: Data, upTo maximumBytes: Int) throws -> String {
        guard token.decodedUTF8Bytes <= maximumBytes else { throw InspectorError.limitExceeded }
        return try decodeString(token, bytes: slice(data, range: token.range))
    }

    static func textPrefix(_ token: StringToken, in data: Data, upTo maximumBytes: Int) -> String {
        let count = min(maximumBytes, token.range.count)
        guard count > 0 else { return "" }
        let start = data.startIndex + token.range.lowerBound
        // An der Schnittkante kann ein UTF-8-Zeichen oder ein Paar
        // aus zwei JSON-Unicode-Escapes begonnen haben.
        for length in stride(from: count, through: max(0, count - 12), by: -1) {
            var quoted = Data([34])
            quoted.append(data[start..<(start + length)])
            quoted.append(34)
            if let prefix = try? decodedQuotedText(quoted) { return prefix }
        }
        return ""
    }

    static func decodeBase64(_ token: StringToken, from source: InspectorSource, upTo maximumBytes: Int,
                             cancellation: ExternalToolRunner.Cancellation? = nil) throws -> Data {
        try Task.checkCancellation()
        try cancellation?.check()
        let limit = min(maximumBytes, InspectorLimits.memberBytes)
        guard token.estimatedBase64Bytes <= limit else { throw InspectorError.limitExceeded }
        let quoted = try selectedBytes(source, range: token.quotedRange, cancellation: cancellation)
        guard quoted.first == 34, quoted.last == 34 else { throw InspectorError.stale }
        let encoded = token.hasEscapes
            ? Data(try decodedQuotedText(quoted).utf8)
            : quoted.dropFirst().dropLast()
        guard encoded.count == token.decodedUTF8Bytes else { throw InspectorError.stale }
        guard encoded.count.isMultiple(of: 4), let decoded = Data(base64Encoded: encoded),
              decoded.count == token.estimatedBase64Bytes else { throw InspectorError.unsupportedFormat }
        try cancellation?.check()
        try Task.checkCancellation()
        return decoded
    }

    private static func decodeString(_ token: StringToken, bytes: Data) throws -> String {
        if token.hasEscapes {
            var quoted = Data([34])
            quoted.append(bytes)
            quoted.append(34)
            return try decodedQuotedText(quoted)
        }
        guard let text = String(bytes: bytes, encoding: .utf8) else { throw InspectorError.unsupportedFormat }
        return text
    }

    private static func decodedQuotedText(_ quoted: Data) throws -> String {
        do { return try JSONDecoder().decode(String.self, from: quoted) }
        catch { throw InspectorError.unsupportedFormat }
    }

    private static func slice(_ data: Data, range: Range<Int>) throws -> Data {
        guard range.lowerBound >= 0, range.upperBound <= data.count else { throw InspectorError.stale }
        let offset = data.startIndex
        return data[(offset + range.lowerBound)..<(offset + range.upperBound)]
    }

    private static func selectedBytes(_ source: InspectorSource, range: Range<Int>,
                                      cancellation: ExternalToolRunner.Cancellation?) throws -> Data {
        switch source {
        case .embedded(_, let data):
            return try slice(data, range: range)
        case .file(let url):
            try LocalFile.requireReadable(url)
            let target = MediaFormats.canonicalFileURL(url)
            #if os(Windows)
            guard let before = FileStamp.current(of: target) else { throw TagError.cannotOpen(path: url.path) }
            guard range.lowerBound >= 0, range.upperBound <= before.size else { throw InspectorError.stale }
            let handle: FileHandle
            do {
                handle = try FileHandle(forReadingFrom: target)
            } catch {
                throw TagError.cannotOpen(path: url.path)
            }
            defer { try? handle.close() }
            try handle.seek(toOffset: UInt64(range.lowerBound))
            var bytes = Data()
            while bytes.count < range.count {
                try Task.checkCancellation()
                try cancellation?.check()
                let count = min(256 * 1024, range.count - bytes.count)
                guard let fragment = try handle.read(upToCount: count), !fragment.isEmpty else {
                    throw InspectorError.stale
                }
                bytes.append(fragment)
            }
            guard FileStamp.current(of: target) == before else { throw InspectorError.stale }
            return bytes
            #else
            let descriptor = open(target.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
            guard descriptor >= 0 else { throw TagError.cannotOpen(path: url.path) }
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            defer { try? handle.close() }
            var metadata = stat()
            guard fstat(descriptor, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFREG else {
                throw TagError.cannotOpen(path: url.path)
            }
            #if canImport(Darwin)
            if metadata.st_flags & UInt32(SF_DATALESS) != 0 {
                throw TagError.notLocallyAvailable(path: url.path)
            }
            #endif
            guard range.lowerBound >= 0, range.upperBound <= metadata.st_size else { throw InspectorError.stale }
            try handle.seek(toOffset: UInt64(range.lowerBound))
            var bytes = Data()
            while bytes.count < range.count {
                try Task.checkCancellation()
                try cancellation?.check()
                let count = min(256 * 1024, range.count - bytes.count)
                guard let fragment = try handle.read(upToCount: count), !fragment.isEmpty else {
                    throw InspectorError.stale
                }
                bytes.append(fragment)
            }
            var after = stat()
            guard fstat(descriptor, &after) == 0,
                  after.st_size == metadata.st_size, after.st_dev == metadata.st_dev, after.st_ino == metadata.st_ino,
                  modifiedTime(after) == modifiedTime(metadata) else { throw InspectorError.stale }
            return bytes
            #endif
        }
    }

    #if !os(Windows)
    private static func modifiedTime(_ metadata: stat) -> (Int, Int) {
        #if canImport(Darwin)
        let time = metadata.st_mtimespec
        #else
        let time = metadata.st_mtim
        #endif
        return (time.tv_sec, time.tv_nsec)
    }
    #endif

    private struct Scanner {
        let bytes: UnsafeBufferPointer<UInt8>
        let cancellation: ExternalToolRunner.Cancellation?
        var index = 0
        private var nextCheck = 0
        private var nodes = 0
        private var foundFormat = false
        private var version: String?

        init(bytes: UnsafeBufferPointer<UInt8>, cancellation: ExternalToolRunner.Cancellation?) {
            self.bytes = bytes
            self.cancellation = cancellation
        }

        mutating func document(retain: Bool) throws -> Document {
            if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { index = 3 }
            try whitespace()
            guard take(123) else { throw InspectorError.unsupportedFormat }
            let root = try object(depth: 0, retain: retain)
            try whitespace()
            guard index == bytes.count, foundFormat, let version else { throw InspectorError.unsupportedFormat }
            return Document(root: root, version: version)
        }

        private mutating func value(depth: Int, retain: Bool) throws -> Value? {
            nodes += 1
            guard depth <= 64, nodes <= 150_000 else { throw InspectorError.limitExceeded }
            try whitespace()
            guard let byte = current else { throw InspectorError.unsupportedFormat }
            switch byte {
            case 123:
                index += 1
                let object = try object(depth: depth, retain: retain)
                return retain ? .object(object) : nil
            case 91:
                index += 1
                let array = try array(depth: depth, retain: retain)
                return retain ? .array(array) : nil
            case 34:
                let token = try string()
                return retain ? .string(token) : nil
            case 45, 48...57:
                let range = try number()
                return retain ? .number(rawText(range)) : nil
            case 116:
                try literal("true")
                return retain ? .bool(true) : nil
            case 102:
                try literal("false")
                return retain ? .bool(false) : nil
            case 110:
                try literal("null")
                return retain ? .null : nil
            default: throw InspectorError.unsupportedFormat
            }
        }

        private mutating func object(depth: Int, retain: Bool) throws -> [String: Value] {
            var result: [String: Value] = [:]
            var keys = Set<String>()
            try whitespace()
            if take(125) { return result }
            while true {
                guard current == 34 else { throw InspectorError.unsupportedFormat }
                let key = try smallString(string(), maximumBytes: 1_024)
                if retain ? result[key] != nil : !keys.insert(key).inserted {
                    throw InspectorError.unsupportedFormat
                }
                try whitespace()
                guard take(58) else { throw InspectorError.unsupportedFormat }
                let formatKey = depth == 0 && key == "format"
                let versionKey = depth == 0 && key == "version"
                if formatKey || versionKey {
                    try whitespace()
                    if formatKey, current != 34 { throw InspectorError.unsupportedFormat }
                    if versionKey, current != 45, !(48...57).contains(current ?? 0) {
                        throw InspectorError.unsupportedFormat
                    }
                }
                let field = try value(depth: depth + 1, retain: retain || formatKey || versionKey)
                if formatKey {
                    guard let token = field?.string, token.decodedUTF8Bytes <= 64,
                          try smallString(token, maximumBytes: 64) == BamJSON.formatName else {
                        throw InspectorError.unsupportedFormat
                    }
                    foundFormat = true
                }
                if versionKey {
                    guard case .number(let raw) = field, let integral = Self.integralVersion(raw) else {
                        throw InspectorError.unsupportedFormat
                    }
                    version = integral
                }
                if retain, let field { result[key] = field }
                try whitespace()
                if take(125) { return result }
                guard take(44) else { throw InspectorError.unsupportedFormat }
                try whitespace()
            }
        }

        private mutating func array(depth: Int, retain: Bool) throws -> [Value] {
            var result: [Value] = []
            try whitespace()
            if take(93) { return result }
            while true {
                if let field = try value(depth: depth + 1, retain: retain) { result.append(field) }
                try whitespace()
                if take(93) { return result }
                guard take(44) else { throw InspectorError.unsupportedFormat }
            }
        }

        private mutating func whitespace() throws {
            while let byte = current, byte == 32 || byte == 9 || byte == 10 || byte == 13 {
                index += 1
                if index >= nextCheck { try checkCancellation() }
            }
            if index >= nextCheck { try checkCancellation() }
        }

        private mutating func checkCancellation() throws {
            try Task.checkCancellation()
            try cancellation?.check()
            nextCheck = index + 65_536
        }

        private var current: UInt8? { index < bytes.count ? bytes[index] : nil }

        private mutating func take(_ byte: UInt8) -> Bool {
            guard current == byte else { return false }
            index += 1
            return true
        }

        private mutating func literal(_ literal: StaticString) throws {
            let count = literal.utf8CodeUnitCount
            guard bytes.count - index >= count,
                  bytes[index..<(index + count)].elementsEqual(literal.withUTF8Buffer { Array($0) }) else {
                throw InspectorError.unsupportedFormat
            }
            index += count
        }

        private func rawText(_ range: Range<Int>) -> String {
            String(decoding: bytes[range], as: UTF8.self)
        }

        private func smallString(_ token: StringToken, maximumBytes: Int) throws -> String {
            guard token.decodedUTF8Bytes <= maximumBytes else { throw InspectorError.limitExceeded }
            if !token.hasEscapes { return rawText(token.range) }
            return try BamJSON.decodeString(token, bytes: Data(bytes[token.range]))
        }

        private mutating func number() throws -> Range<Int> {
            let start = index
            _ = take(45)
            if !take(48) { try digits(start: start) }
            if take(46) { try digits(start: start) }
            if take(101) || take(69) {
                if !take(43) { _ = take(45) }
                try digits(start: start)
            }
            return start..<index
        }

        private mutating func digits(start: Int) throws {
            let first = index
            while let byte = current, (48...57).contains(byte) {
                index += 1
                guard index - start <= 1_024 else { throw InspectorError.limitExceeded }
            }
            guard index > first else { throw InspectorError.unsupportedFormat }
        }

        private static func integralVersion(_ raw: String) -> String? {
            let scientific = raw.split(omittingEmptySubsequences: false) { $0 == "e" || $0 == "E" }
            let mantissa = scientific[0]
            let negative = mantissa.first == "-"
            let unsigned = negative ? mantissa.dropFirst() : mantissa
            let parts = unsigned.split(separator: ".")
            let fraction = parts.count == 2 ? parts[1] : ""
            let digits = (String(parts[0]) + fraction).drop(while: { $0 == "0" })
            if digits.isEmpty { return "0" }
            var exponent = 0
            if scientific.count == 2 {
                guard let value = Int(scientific[1]) else {
                    return scientific[1].first == "-" ? nil : raw
                }
                exponent = value
            }
            guard exponent >= fraction.count - digits.count else { return nil }
            let shift = exponent - fraction.count
            let sign = negative ? "-" : ""
            if shift < 0 {
                guard digits.suffix(-shift).allSatisfy({ $0 == "0" }) else { return nil }
                return sign + digits.dropLast(-shift)
            }
            return shift <= 1_024 ? sign + digits + String(repeating: "0", count: shift) : raw
        }

        private mutating func string() throws -> StringToken {
            guard take(34) else { throw InspectorError.unsupportedFormat }
            let start = index
            var savings = 0
            var lastEscapeEnd = start
            var escapedPadding = 0
            while index < bytes.count {
                if index >= nextCheck { try checkCancellation() }
                let byte = bytes[index]
                if byte >= 32, byte < 128, byte != 34, byte != 92 {
                    index += 1
                    continue
                }
                if byte == 34 {
                    let end = index
                    index += 1
                    return StringToken(range: start..<end, decodedUTF8Bytes: end - start - savings,
                        hasEscapes: lastEscapeEnd != start,
                        base64Padding: trailingEquals(end: end, after: lastEscapeEnd, initial: escapedPadding))
                }
                if byte == 92 {
                    let escapeStart = index
                    index += 1
                    let scalar = try escape()
                    let encodedBytes = scalar < 0x80 ? 1 : scalar < 0x800 ? 2 : scalar < 0x10000 ? 3 : 4
                    savings += index - escapeStart - encodedBytes
                    escapedPadding = scalar == 61
                        ? min(2, 1 + trailingEquals(end: escapeStart, after: lastEscapeEnd, initial: escapedPadding))
                        : 0
                    lastEscapeEnd = index
                } else {
                    try rawUTF8(byte)
                }
            }
            throw InspectorError.unsupportedFormat
        }

        private func trailingEquals(end: Int, after start: Int, initial: Int) -> Int {
            var boundary = end
            while boundary > start, end - boundary < 2, bytes[boundary - 1] == 61 { boundary -= 1 }
            return min(2, end - boundary + (boundary == start ? initial : 0))
        }

        private mutating func escape() throws -> Int {
            guard let byte = current else { throw InspectorError.unsupportedFormat }
            index += 1
            switch byte {
            case 34, 47, 92: return Int(byte)
            case 98: return 8
            case 102: return 12
            case 110: return 10
            case 114: return 13
            case 116: return 9
            case 117:
                let first = try hexQuad()
                if (0xD800...0xDBFF).contains(first) {
                    guard take(92), take(117) else { throw InspectorError.unsupportedFormat }
                    let second = try hexQuad()
                    guard (0xDC00...0xDFFF).contains(second) else { throw InspectorError.unsupportedFormat }
                    return 0x10000 + (first - 0xD800) * 1024 + (second - 0xDC00)
                }
                guard !(0xDC00...0xDFFF).contains(first) else { throw InspectorError.unsupportedFormat }
                return first
            default: throw InspectorError.unsupportedFormat
            }
        }

        private mutating func hexQuad() throws -> Int {
            guard bytes.count - index >= 4 else { throw InspectorError.unsupportedFormat }
            var value = 0
            for byte in bytes[index..<(index + 4)] {
                let digit: UInt8
                switch byte {
                case 48...57: digit = byte - 48
                case 65...70: digit = byte - 55
                case 97...102: digit = byte - 87
                default: throw InspectorError.unsupportedFormat
                }
                value = value * 16 + Int(digit)
            }
            index += 4
            return value
        }

        private mutating func rawUTF8(_ first: UInt8) throws {
            let length: Int
            let secondRange: ClosedRange<UInt8>
            switch first {
            case 0xC2...0xDF: length = 2; secondRange = 0x80...0xBF
            case 0xE0: length = 3; secondRange = 0xA0...0xBF
            case 0xE1...0xEC, 0xEE...0xEF: length = 3; secondRange = 0x80...0xBF
            case 0xED: length = 3; secondRange = 0x80...0x9F
            case 0xF0: length = 4; secondRange = 0x90...0xBF
            case 0xF1...0xF3: length = 4; secondRange = 0x80...0xBF
            case 0xF4: length = 4; secondRange = 0x80...0x8F
            default: throw InspectorError.unsupportedFormat
            }
            guard bytes.count - index >= length, secondRange.contains(bytes[index + 1]),
                  bytes[(index + 2)..<(index + length)].allSatisfy({ (0x80...0xBF).contains($0) }) else {
                throw InspectorError.unsupportedFormat
            }
            index += length
        }
    }
}
