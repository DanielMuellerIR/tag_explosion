import Foundation
import XCTest
@testable import TagExplosionCore

final class BamJSONTests: XCTestCase {
    func testBOMArbitraryKeyOrderAndMajorVersions() throws {
        for (number, expected) in [("-2", "-2"), ("1.0", "1"), ("1.2e2", "120"), ("120e-1", "12"),
                                   ("9223372036854775808", "9223372036854775808"),
                                   ("-0e-10000000000000000000", "0")] {
            let data = Data([0xEF, 0xBB, 0xBF]) + Data(
                (" \n { \"extra\":null, \"version\":" + number + #", "format":"BAM-\u0044okument"}"#).utf8
            )
            let result = try BamJSON.scan(data)
            XCTAssertTrue(BamJSON.hasSignature(data))
            XCTAssertEqual(result.version, expected)
            XCTAssertNotNil(result.root["extra"])
        }
        XCTAssertFalse(BamJSON.hasSignature(Data(#"{"format":"unrelated","annotation":"BAM-Dokument","version":1}"#.utf8)))
        XCTAssertFalse(BamJSON.hasSignature(Data(#"{"other":{"format":"BAM-Dokument","version":1}}"#.utf8)))
    }

    func testStrictSyntaxAndDuplicateKeys() throws {
        let invalid = [
            #""v":1e"#, #""v":01"#, #""v":-"#, #""v":1."#,
            #""v":"\q""#, #""v":"\uD800""#, #""v":"\uDC00""#, #""v":"\uD800\u0000""#,
            #""v":{"a":1,"\u0061":2}"#, #""v":{"a":1,"a":2}"#, #""v":[0,]"#, #""v":{"a":1,}"#,
            #""format":"BAM-Dokument""#, #""version":1"#,
        ]
        for body in invalid {
            let data = document(body)
            XCTAssertFalse(BamJSON.hasSignature(data), body)
            XCTAssertThrowsError(try BamJSON.scan(data), body)
        }
        for raw in [[0x01], [0xC0, 0x80], [0xE0, 0x80, 0x80], [0xED, 0xA0, 0x80], [0xF5, 0x80, 0x80, 0x80]] {
            let data = Data(#"{"format":"BAM-Dokument","version":1,"v":""#.utf8) + Data(raw.map(UInt8.init))
                + Data(#""}"#.utf8)
            XCTAssertThrowsError(try BamJSON.scan(data))
        }
        for version in ["1.01", "12e-1", "1e-10000000000000000000"] {
            let data = Data("{\"format\":\"BAM-Dokument\",\"version\":\(version)}".utf8)
            XCTAssertThrowsError(try BamJSON.scan(data))
        }
        XCTAssertThrowsError(try BamJSON.scan(document(#""v":1"#) + Data("true".utf8)))
    }

    func testEscapedBase64SelectionAndBoundedText() throws {
        let input = document(#""document":{"originalArchive":"\/\u0077\u003d=","label":"Grüße\uD83C\uDF0D"}"#)
        let parsed = try BamJSON.scan(input)
        let token = try XCTUnwrap(parsed.root["document"]?["originalArchive"]?.string)
        XCTAssertEqual(token.estimatedBase64Bytes, 1)
        XCTAssertEqual(token.decodedUTF8Bytes, 4)
        XCTAssertEqual(String(decoding: input[token.quotedRange], as: UTF8.self), #""\/\u0077\u003d=""#)
        let label = try XCTUnwrap(parsed.root["document"]?["label"]?.string)
        XCTAssertEqual(try BamJSON.text(label, in: input, upTo: 12), "Grüße🌍")
        XCTAssertThrowsError(try BamJSON.text(label, in: input, upTo: 5)) {
            XCTAssertEqual($0 as? InspectorError, .limitExceeded)
        }
        XCTAssertEqual(try BamJSON.decodeBase64(token, from: .embedded(name: "synthetic", data: input), upTo: 1), Data([255]))
        XCTAssertThrowsError(try BamJSON.decodeBase64(token, from: .embedded(name: "synthetic", data: input), upTo: 0)) {
            XCTAssertEqual($0 as? InspectorError, .limitExceeded)
        }
        for invalid in ["!bad", "A===", "YWJjZA"] {
            let bad = document(#""binary":"\#(invalid)""#)
            let badToken = try XCTUnwrap(BamJSON.scan(bad).root["binary"]?.string)
            XCTAssertThrowsError(try BamJSON.decodeBase64(badToken, from: .embedded(name: "synthetic", data: bad), upTo: 12)) {
                XCTAssertEqual($0 as? InspectorError, .unsupportedFormat)
            }
        }
    }

    func testLocalFileSelectionAndStaleRange() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let data = document(#""file":"YWJjZA==""#)
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let token = try XCTUnwrap(BamJSON.scan(data).root["file"]?.string)
        XCTAssertEqual(try BamJSON.decodeBase64(token, from: .file(url), upTo: 4), Data("abcd".utf8))
        try Data(data.prefix(token.range.upperBound - 1)).write(to: url)
        XCTAssertThrowsError(try BamJSON.decodeBase64(token, from: .file(url), upTo: 4)) {
            XCTAssertEqual($0 as? InspectorError, .stale)
        }
    }

    func testLargeStringBeforeSignatureProducesSpanAndRespectsLimits() throws {
        let length = 28 * 1_024 * 1_024
        var data = Data(#"{"document":{"originalArchive":""#.utf8)
        data.append(Data(repeating: 65, count: length))
        data.append(Data(#""},"format":"BAM-Dokument","version":1}"#.utf8))
        XCTAssertTrue(BamJSON.hasSignature(data))
        let token = try XCTUnwrap(BamJSON.scan(data).root["document"]?["originalArchive"]?.string)
        XCTAssertEqual(token.range.count, length)
        XCTAssertEqual(token.estimatedBase64Bytes, 21 * 1_024 * 1_024)
        XCTAssertThrowsError(try BamJSON.text(token, in: data, upTo: 16)) {
            XCTAssertEqual($0 as? InspectorError, .limitExceeded)
        }
        let nested = document("\"v\":" + String(repeating: "[", count: 70) + "0" + String(repeating: "]", count: 70))
        XCTAssertThrowsError(try BamJSON.scan(nested)) { XCTAssertEqual($0 as? InspectorError, .limitExceeded) }
        let tooMany = document("\"v\":[" + String(repeating: "0,", count: 150_000) + "0]")
        XCTAssertThrowsError(try BamJSON.scan(tooMany)) { XCTAssertEqual($0 as? InspectorError, .limitExceeded) }
        let cancellation = ExternalToolRunner.Cancellation()
        cancellation.cancel()
        XCTAssertThrowsError(try BamJSON.scan(data, cancellation: cancellation)) { XCTAssertTrue($0 is CancellationError) }
    }

    private func document(_ fields: String) -> Data {
        Data(("{\"format\":\"BAM-Dokument\",\"version\":1," + fields + "}").utf8)
    }
}
