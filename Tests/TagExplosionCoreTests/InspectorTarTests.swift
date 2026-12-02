import Foundation
import XCTest
@testable import TagExplosionCore

final class InspectorTarTests: XCTestCase {
    func testReadsAndSkipsMembersAndStreamsPayload() throws {
        let reader = try open("valid")
        XCTAssertEqual(try reader.next()?.path, "manifest.json")
        XCTAssertEqual(try reader.readPayload(upTo: 32), Data(#"{"schema_version":1}"#.utf8))
        let member = try XCTUnwrap(reader.next())
        XCTAssertEqual(member.path, "large.jsonl")
        XCTAssertEqual(member.byteSize, 140_000)
        var bytes = 0
        var fragments = 0
        try reader.consumePayload(upTo: 140_000) {
            bytes += $0.count
            fragments += 1
        }
        XCTAssertEqual(bytes, 140_000)
        XCTAssertGreaterThan(fragments, 1)
        XCTAssertEqual(try reader.next()?.path, "tail.epub")
        XCTAssertNil(try reader.next())
        XCTAssertNil(try reader.next())
    }

    func testPAXGNULongPathsUSTARPrefixAndBase256() throws {
        let reader = try open("extended")
        XCTAssertEqual(try reader.next()?.path, "data/" + String(repeating: "a", count: 120) + ".jsonl")
        XCTAssertEqual(try reader.readPayload(upTo: 3), Data("pax".utf8))
        XCTAssertEqual(try reader.next()?.path, "data/" + String(repeating: "b", count: 120) + ".jsonl")
        XCTAssertEqual(try reader.readPayload(upTo: 3), Data("gnu".utf8))
        XCTAssertEqual(try reader.next()?.path, String(repeating: "p", count: 130) + "/end")
        XCTAssertNil(try reader.next())

        let numeric = try open("base256")
        XCTAssertEqual(try numeric.next()?.byteSize, 1)
        XCTAssertEqual(try numeric.readPayload(upTo: 1), Data("1".utf8))
        XCTAssertNil(try numeric.next())
    }

    func testGNULongNameSplitInLegacyUTF8Field() throws {
        let reader = try open("unicodeGNULongName")
        XCTAssertEqual(try reader.next()?.path, String(repeating: "a", count: 99) + "é.txt")
        XCTAssertEqual(try reader.readPayload(upTo: 3), Data("gnu".utf8))
        XCTAssertNil(try reader.next())
    }

    func testRejectsUnsafeMembersAndInvalidTARTail() throws {
        for name in ["traversal", "absolute", "windows", "symlink", "hardlink", "device", "paxTraversal",
                     "badChecksum", "badPadding", "nonzeroTrailer", "singleZeroBlock"] {
            let reader = try open(name)
            XCTAssertThrowsError(try finish(reader), name) {
                XCTAssertEqual($0 as? InspectorError, .unsupportedFormat)
            }
        }
    }

    func testEarlyStopDoesNotDecodeTailButCompleteScanChecksXZ() throws {
        let valid = try fixture("valid")
        var corrupt = valid
        corrupt[corrupt.count - 5] ^= 0x01
        for data in [corrupt, Data(valid.dropLast()), valid + Data([0, 0, 0, 1])] {
            let reader = try InspectorTar.Reader(source: .embedded(name: "synthetic", data: data))
            XCTAssertEqual(try reader.next()?.path, "manifest.json")
            _ = try reader.readPayload(upTo: 32)
            XCTAssertThrowsError(try finish(reader)) { XCTAssertEqual($0 as? InspectorError, .unsupportedFormat) }
        }
    }

    func testCompressedExpandedHeaderAndPayloadLimitsAndCancellation() throws {
        let valid = try fixture("valid")
        let source = InspectorSource.embedded(name: "synthetic", data: valid)
        let compressed = try InspectorTar.Reader(source: source, limits: .init(maximumCompressedBytes: valid.count - 1))
        let expanded = try InspectorTar.Reader(source: source, limits: .init(maximumExpandedBytes: 2_000))
        let headers = try InspectorTar.Reader(source: source, limits: .init(maximumHeaders: 2))
        for reader in [compressed, expanded, headers] {
            XCTAssertThrowsError(try finish(reader)) { XCTAssertEqual($0 as? InspectorError, .limitExceeded) }
        }
        let cancel = ExternalToolRunner.Cancellation()
        let reader = try InspectorTar.Reader(source: source, cancellation: cancel)
        XCTAssertEqual(try reader.next()?.path, "manifest.json")
        XCTAssertThrowsError(try reader.readPayload(upTo: 1)) { XCTAssertEqual($0 as? InspectorError, .limitExceeded) }
        cancel.cancel()
        XCTAssertThrowsError(try reader.next()) { XCTAssertTrue($0 is CancellationError) }
    }

    func testReadsLocalFileAndRejectsPlaceholderPath() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let archive = directory.appendingPathComponent("synthetic.wwwoerter")
        let fixture = try fixture("valid")
        try fixture.write(to: archive)
        let reader = try InspectorTar.Reader(source: .file(archive))
        XCTAssertEqual(try reader.next()?.path, "manifest.json")
        try finish(reader)

        let placeholder = directory.appendingPathComponent("synthetic.wwwoerter.nextcloud")
        try fixture.write(to: placeholder)
        XCTAssertThrowsError(try InspectorTar.Reader(source: .file(placeholder))) {
            guard case TagError.notLocallyAvailable = $0 else { return XCTFail("Unexpected error: \($0)") }
        }
    }

    private func open(_ name: String) throws -> InspectorTar.Reader {
        try InspectorTar.Reader(source: .embedded(name: "synthetic", data: fixture(name)))
    }

    private func fixture(_ name: String) throws -> Data {
        try XCTUnwrap(fixtures[name].flatMap { Data(base64Encoded: $0) })
    }

    private func finish(_ reader: InspectorTar.Reader) throws {
        while try reader.next() != nil {}
    }

    // Synthetische USTAR-, GNU- und PAX-Archive aus Python tarfile, komprimiert mit Python lzma.
    // „valid“ enthält ein Verzeichnis, ein kurzes Manifest, 20 000 Zeilen und eine kurze Beilage.
    private let fixtures = [
        "unicodeGNULongName": "/Td6WFoAAATm1rRGAgAhARYAAAB0L+Wj4Cf/AIFdABcL3ASATDlakwkrY1LONP4eMzYBj0znBRb/sWgY+CXKIXlnuGF3Xs1Gn8hU" +
            "EECAQM4igKEHz6tQpCf5POwTI0TKfOV01TK+uNjmxxdTcZyfMCr5ExnkgjWILwW+CbmrZ/ErQlIw9QL3AupxDdjyA8HH0iWf+pUCVUdLMjo5DTpy" +
            "AAAAAACRsd3bUAxnXAABnQGAUAAAe2Ao3rHEZ/sCAAAAAARZWg==",
        "valid": "/Td6WFoAAATm1rRGAgAhARYAAAB0L+Wj4jP/APxdABcLvBx9AZW//VLrSRW/ePpNk6DcTjcS/yNGKMHpCp/VDuMzJinYzSJLOTkq" +
            "jRDtTgQG8Jx7KKarKvSS67ZYP+UfzWlXazxoC7k2LkpfEzZaLTipbau4nBjEA1MYkx5qZZC4keesTQcEGQqVXio281NAK9BrhJAB" +
            "7yAhp1HZtPEwO7Zi7Cgxjz9VzyaoDc2KMcoCek0fJKpksfjRcr/7yNgU4MLXJTpWBfeYB3Kfsrbnvsc1rhpeYmxSBZKsq1eYvsBX" +
            "LEdBeVqSeYqPrWycfc1LiLls1SAz83SsHZzsKUYKLMpy02S55AJ3oog48ilVW0CSuxM0/z4sJ4cAAAARuXpERVPIxAABmAKA6AgA" +
            "uK7RyrHEZ/sCAAAAAARZWg==",
        "extended": "/Td6WFoAAATm1rRGAgAhARYAAAB0L+Wj4Bf/ANVdABcL3ASAUDIm7h19G/PyyzPs7Pg38OrVtf/3kwOFn1zdWNTFJEjoDTtLEYmW" +
            "4HKYJUx1G3eENSk3w5BzH5NcF19vUBePmXJwMZB6osNi6xs3M+3plQFJl59DHRAuEfv9QD4IHqnSRxJ4H6M+PcWT8Ya+aGN1Kt5l" +
            "Rblkju6R02V8ztJzkK49R3ed3J5Vm7fanonZOyioq4kDwGZtoX9/fIvf+f02XIt4I2iV1mTPv0l8PhmX0PifZZAEyJStMm9IkYYR" +
            "9LqvIcdlHcYqiEAYSuKMxiUObQAAAADFSQKc6Z3ctQAB8QGAMAAAemTJ6bHEZ/sCAAAAAARZWg==",
        "base256": "/Td6WFoAAATm1rRGAgAhARYAAAB0L+Wj4Af/AEFdADEYSszszu556gfcb1jPyTryn7E6PkeUEULYrFzI39FscRbHVkAMwb22H1UT" +
            "dIyhbJ2i8xXd5V6R3u90negJZoMAAAAAAD0WYy3WoKZ2AAFdgBAAAAD5KLqSscRn+wIAAAAABFla",
        "badChecksum": "/Td6WFoAAATm1rRGAgAhARYAAAB0L+Wj4jP/APxdABcLvBx9AZW//VLrSRW/ePpNk6DcTjcS/yNGKMHpCp/VDuMzJil+fbMHYYbW" +
            "/FfRe4MmzlKpC9TGlmUbnVQuB8nLaHZ6uHR1hCD8pVHzYJgPpqdqKWvLWf0fL3/t8O2WVX1CiNunbOWAq5+ltj5N+F8bZK1nwRDb" +
            "OXC4cKq8Sw6KVgNBlB7jOi77eeGN5a0Zbz0qxpEu/quxRh82vriISaV2QsIePlnE6fVO1sJJLNJSFZfzmWHsUtZ5wK5DdTseWI0z" +
            "VhyaayDvuAy5FwzeGJx+0Z/EUKjBygzV5+5yAwPssHgrgyQBOV1E7uUGjqomMImgZ9RqLV184ccAAACFjb7cLb+SzgABmAKA6AgA" +
            "uK7RyrHEZ/sCAAAAAARZWg==",
        "nonzeroTrailer": "/Td6WFoAAATm1rRGAgAhARYAAAB0L+Wj4jX/AP9dABcLvBx9AZW//VLrSRW/ePpNk6DcTjcS/yNGKMHpCp/VDuMzJinYzSJLOTkq" +
            "jRDtTgQG8Jx7KKarKvSS67ZYP+UfzWlXazxoC7k2LkpfEzZaLTipbau4nBjEA1MYkx5qZZC4keesTQcEGQqVXio281NAK9BrhJAB" +
            "7yAhp1HZtPEwO7Zi7Cgxjz9VzyaoDc2KMcoCek0fJKpksfjRcr/7yNgU4MLXJTpWBfeYB3Kfsrbnvsc1rhpeYmxSBZKsq1eYvsBX" +
            "LEdBeVqSeYqPrWycfc1LiLls1SAz83SsHZzsKUYKLMpy02S55AJ3oog48ilVW0CSuxM0/z4sLpj5YwfaAAAAwm2zHkmvMEMAAZsC" +
            "gOwIAMp0TEuxxGf7AgAAAAAEWVo=",
        "traversal": "/Td6WFoAAATm1rRGAgAhARYAAAB0L+Wj4AX/AD5dABdguNphNsFckkHVOHCCsU+ffdBLGsfpNkMxrQ2KNa/8zpiWJv/cEySUYa2q" +
            "oZ/PRgEPNlePmmchjL6VNsIAAAAAH1wTqcUiiR8AAVqADAAAAGbwcJWxxGf7AgAAAAAEWVo=",
        "absolute": "/Td6WFoAAATm1rRGAgAhARYAAAB0L+Wj4AX/AD1dABebSCcQzXr0Dws5F2vn0mq0hPvzhlvX123xVPBSKO7K5D94729cX/dKXpxs" +
            "EBJ3DP4FlM2GAgX96qyuwwAAAAAAJLfFo15RRvUAAVmADAAAAMiC5BOxxGf7AgAAAAAEWVo=",
        "windows": "/Td6WFoAAATm1rRGAgAhARYAAAB0L+Wj4AX/AEBdACGOh4cTbVZyMWg+ZJloLNt8YJJF7PAswyKOVCrfYmYYlirtk/EkbhRB+Pww" +
            "FdswdGqPtI3J9Ry0ZYSMQZKGlAAArn5zUnPq66UAAVyADAAAAHsTKUOxxGf7AgAAAAAEWVo=",
        "symlink": "/Td6WFoAAATm1rRGAgAhARYAAAB0L+Wj4AX/AEBdADaYSiFjThA62jXVN7UpN01bTcwwpR+htOJu/2dh/Z7h9cv2l47Nrx40Lh8p" +
            "yFtnl4JvzpaOYGKKh97FhtBwrQAAeOfwcoons40AAVyADAAAAHsTKUOxxGf7AgAAAAAEWVo=",
        "hardlink": "/Td6WFoAAATm1rRGAgAhARYAAAB0L+Wj4AX/AD5dADaYSiFjThA62jXVN7UpN01bTcwwpR+htOJu/2dh/aXVFM5CiTzuaWF9UcNk" +
            "0Akz0bkDten3MMggt4tO/mUAAAAAIZRUDlRA9mUAAVqADAAAAGbwcJWxxGf7AgAAAAAEWVo=",
        "device": "/Td6WFoAAATm1rRGAgAhARYAAAB0L+Wj4AX/AEJdADaYSiFjThA62jXVN7UpN01bTcwwpR+htOJu/2dh/UpQzFS5HeeyRD3K0Kki" +
            "+KAixoYMoFnJ79C6ksBDj2yQ3Y05AAAAAOODMNByVVwxAAFegAwAAABwsuEOscRn+wIAAAAABFla",
        "paxTraversal": "/Td6WFoAAATm1rRGAgAhARYAAAB0L+Wj4An/AHRdABcL3ASAUDIm7h19G/PyyzPs7Pg38OrWe3gPWFZ6CP2VNw3xKgawSZws/GpI" +
            "L825nFhriL4SZ0TbIXabjR1mjynOu9bwnbGGNJIv4tsx/u51kRYUS7HTBQHiggsYhSysT0ythEfMxcNm/tN3wtalAW+VfRgAAPcp" +
            "LMG0c2F1AAGQAYAUAAC5ViUVscRn+wIAAAAABFla",
        "badPadding": "/Td6WFoAAATm1rRGAgAhARYAAAB0L+Wj4jP/AP1dABcLvBx9AZW//VLrSRW/ePpNk6DcTjcS/yNGKMHpCp/VDuMzJinYzSJLOTkq" +
            "jRDtTgQG8Jx7KKarKvSS67ZYP+UfzWlXazxoC7k2LkpfEzZaLTipbau4nBij/Hubk/tTFUgPZ56XMhSijO3AhEUGEI8JdW9s+2gW" +
            "er0jZZou/RoVgy3XFDQxSIqm0raQQEh+WVHQtD6hNc1/PRJsr6dBgtX5l8Ux2faWDR3QP0Od8uYkXhg31IllokptmhPQI/jBrugb" +
            "IJg0Tc//VugJmO+xtHZKVs3WMSy6aKNmd2gCbYsCzw2HNdxob4/SApcecI8w3Vih4su3FKYppKOHAAAAAAAAIdNgxN7GkbwAAZkC" +
            "gOgIAB19jQGxxGf7AgAAAAAEWVo=",
        "singleZeroBlock": "/Td6WFoAAATm1rRGAgAhARYAAAB0L+Wj4jH/APtdABcLvBx9AZW//VLrSRW/ePpNk6DcTjcS/yNGKMHpCp/VDuMzJinYzSJLOTkq" +
            "jRDtTgQG8Jx7KKarKvSS67ZYP+UfzWlXazxoC7k2LkpfEzZaLTipbau4nBjEA1MYkx5qZZC4keesTQcEGQqVXio281NAK9BrhJAB" +
            "7yAhp1HZtPEwO7Zi7Cgxjz9VzyaoDc2KMcoCek0fJKpksfjRcr/7yNgU4MLXJTpWBfeYB3Kfsrbnvsc1rhpeYmxSBZKsq1eYvsBX" +
            "LEdBeVqSeYqPrWycfc1LiLls1SAz83SsHZzsKUYKLMpy02S55AJ3oog48ilVW0CSuxM0/zPcEVAAAABXmzm+PsT9HQABlwKA5AgA" +
            "CeWdMrHEZ/sCAAAAAARZWg==",
    ]
}
