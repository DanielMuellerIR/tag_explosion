import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
import ZIPFoundation

enum DocumentFileSignatures {
    private static let textLimit = 64 * 1024
    private static let packageTypes = "http://schemas.openxmlformats.org/package/2006/content-types"
    private static let epubContainer = "urn:oasis:names:tc:opendocument:xmlns:container"

    static func sniff(_ data: Data, url: URL, extension ext: String) throws -> MediaFileSignature? {
        let prefix = Data(data.prefix(textLimit))
        if validPDFHeader(prefix) { return MediaFileSignature(.ebook, "pdf") }
        if prefix.starts(with: InspectorZip.zipMagic) { return sniffZip(url) }
        if prefix.count >= 68, prefix[60..<68].elementsEqual("BOOKMOBI".utf8),
           EbookTool.calibreAvailable {
            return try sniffMobi(prefix, url: url)
        }

        if let xml = rootElement(prefix, complete: false), let root = xml.root {
            switch (root.name, root.namespace) {
            case ("svg", "http://www.w3.org/2000/svg"):
                return MediaFileSignature(.image, "svg")
            case ("xmpmeta", "adobe:ns:meta/"):
                return MediaFileSignature(.image, "xmp")
            case ("RDF", "http://www.w3.org/1999/02/22-rdf-syntax-ns#") where xml.hasXMPPacket:
                return MediaFileSignature(.image, "xmp")
            case ("playlist", "http://xspf.org/ns/0/"):
                return MediaFileSignature(.playlist, "xspf")
            case ("FictionBook", "http://www.gribuser.ru/xml/fictionbook/2.0") where EbookTool.calibreAvailable:
                return MediaFileSignature(.ebook, "fb2")
            default:
                return nil
            }
        }
        return sniffText(prefix, extension: ext)
    }

    private static func validPDFHeader(_ data: Data) -> Bool {
        guard data.starts(with: "%PDF-".utf8) else { return false }
        let version = data.dropFirst(5).prefix(4)
        guard version.count == 4 else { return false }
        let bytes = Array(version)
        return (bytes[0] == 49 || bytes[0] == 50) && bytes[1] == 46
            && (48...57).contains(bytes[2]) && [10, 13, 32, 9].contains(bytes[3])
    }

    private static func sniffZip(_ url: URL) -> MediaFileSignature? {
        guard (try? LocalFile.requireReadable(url)) != nil,
              let archive = try? ZipContainer.open(url: url, accessMode: .read) else { return nil }
        var entries: [String: Entry] = [:]
        var first: Entry?
        for (index, entry) in archive.prefix(InspectorZip.openEntryLimit + 1).enumerated() {
            if index == InspectorZip.openEntryLimit { return nil }
            if index == 0 { first = entry }
            let path = entry.type == .directory && entry.path.hasSuffix("/")
                ? String(entry.path.dropLast()) : entry.path
            guard InspectorZip.safePath(path), entry.type != .symlink, entries[path] == nil else { return nil }
            entries[path] = entry
        }

        func file(_ path: String) -> Entry? {
            guard let entry = entries[path], entry.type == .file else { return nil }
            return entry
        }

        func marker(_ path: String, limit: Int = textLimit) -> Data? {
            guard let entry = file(path), entry.uncompressedSize <= limit, entry.compressedSize <= limit else {
                return nil
            }
            return try? ZipContainer.data(of: entry, in: archive, maximumSize: limit)
        }

        if let first, first.path == "mimetype", !first.isCompressed, let mime = marker("mimetype", limit: 128) {
            switch String(decoding: mime, as: UTF8.self) {
            case "application/epub+zip":
                guard let container = marker("META-INF/container.xml").flatMap({ rootElement($0, complete: true) }),
                      container.root == XMLName("container", epubContainer),
                      container.markers.contains(where: {
                          $0.name == "rootfile" && $0.attributes["media-type"] == "application/oebps-package+xml"
                              && $0.attributes["full-path"].flatMap(file) != nil
                      }) else { return nil }
                return MediaFileSignature(.ebook, "epub")
            case "application/vnd.oasis.opendocument.text":
                return file("content.xml") != nil ? MediaFileSignature(.document, "odt") : nil
            case "application/vnd.oasis.opendocument.spreadsheet":
                return file("content.xml") != nil ? MediaFileSignature(.document, "ods") : nil
            case "application/vnd.oasis.opendocument.presentation":
                return file("content.xml") != nil ? MediaFileSignature(.document, "odp") : nil
            default:
                break
            }
        }

        if entries["[Content_Types].xml"] != nil {
            guard let types = marker("[Content_Types].xml").flatMap({ rootElement($0, complete: true) }),
                  types.root == XMLName("Types", packageTypes) else { return nil }
            let families = [
                ("docx", "word/document.xml", "wordprocessingml.document.main+xml"),
                ("xlsx", "xl/workbook.xml", "spreadsheetml.sheet.main+xml"),
                ("pptx", "ppt/presentation.xml", "presentationml.presentation.main+xml"),
            ].filter { _, path, mime in
                file(path) != nil && types.markers.contains {
                    $0.name == "Override" && $0.attributes["PartName"] == "/" + path
                        && $0.attributes["ContentType"] == "application/vnd.openxmlformats-officedocument." + mime
                }
            }
            guard families.count == 1, let family = families.first else { return nil }
            return MediaFileSignature(.document, family.0)
        }

        // ComicInfo allein kann auch als Beilage anderer ZIP-Formate vorkommen.
        guard entries["META-INF/container.xml"] == nil, entries["META-INF/manifest.xml"] == nil,
              entries["mimetype"] == nil else { return nil }
        let comics = entries.keys.filter { ($0 as NSString).lastPathComponent.lowercased() == "comicinfo.xml" }
        guard comics.count == 1, let path = comics.first, let info = marker(path),
              rootElement(info, complete: true)?.root == XMLName("ComicInfo", "") else { return nil }
        let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "gif", "webp", "bmp"]
        let imageCandidates = entries.keys.sorted().lazy.filter {
            imageExtensions.contains(($0 as NSString).pathExtension.lowercased())
        }
        guard imageCandidates.prefix(4).contains(where: { path in
            guard let page = file(path),
                  let prefix = try? InspectorZip.prefix(of: page, in: archive, byteLimit: 16 * 1024,
                                                        compressedLimit: 16 * 1024 * 1024) else { return false }
            return ImagePixelSize.read(from: prefix) != nil
        }) else { return nil }
        return MediaFileSignature(.document, "cbz")
    }

    private static func sniffMobi(_ data: Data, url: URL) throws -> MediaFileSignature? {
        guard data.count >= 86, let stamp = FileStamp.current(of: url) else { return nil }
        let recordCount = beInteger(data, at: 76, bytes: 2)
        let first = beInteger(data, at: 78, bytes: 4)
        guard recordCount > 0, first >= 78 + 8 * recordCount, first + 40 <= stamp.size else { return nil }
        let end: Int64
        if recordCount > 1 {
            guard data.count >= 90 else { return nil }
            end = beInteger(data, at: 86, bytes: 4)
        } else {
            end = stamp.size
        }
        guard end <= stamp.size, end >= first + 40 else { return nil }
        let record = try LocalFile.prefix(of: url, limit: 40, offset: UInt64(first))
        guard record.count == 40, [1, 2, 17_480].contains(beInteger(record, at: 0, bytes: 2)),
              record[16..<20].elementsEqual("MOBI".utf8) else { return nil }
        let headerSize = beInteger(record, at: 20, bytes: 4)
        let version = beInteger(record, at: 36, bytes: 4)
        guard headerSize >= 24, first + 16 + headerSize <= end, (2...8).contains(version) else { return nil }
        return version == 8 ? MediaFileSignature(.ebook, "azw3", ["mobi"]) : MediaFileSignature(.ebook, "mobi")
    }

    private static func beInteger(_ data: Data, at offset: Int, bytes count: Int) -> Int64 {
        data[offset..<(offset + count)].reduce(0) { ($0 << 8) | Int64($1) }
    }

    private static func sniffText(_ data: Data, extension ext: String) -> MediaFileSignature? {
        guard !data.contains(where: { $0 < 32 && ![9, 10, 13].contains($0) }) else { return nil }
        let text = String(decoding: data, as: UTF8.self)
        let contents = text.first == "\u{feff}" ? String(text.dropFirst()) : text
        let lines = contents.replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", maxSplits: 256, omittingEmptySubsequences: false)
        guard let first = lines.first else { return nil }
        if first == "#EXTM3U" {
            return MediaFileSignature(.playlist, ext == "m3u8" ? "m3u8" : "m3u", ["m3u", "m3u8"])
        }
        if first == "WEBVTT" || first.hasPrefix("WEBVTT ") || first.hasPrefix("WEBVTT\t") {
            return MediaFileSignature(.sidecar, "vtt")
        }
        if first.lowercased() == "[playlist]", lines.dropFirst().contains(where: {
            matches($0, #"^\s*[Ff][Ii][Ll][Ee][1-9][0-9]*\s*=\s*\S"#)
        }) {
            return MediaFileSignature(.playlist, "pls")
        }

        let nonempty = lines.drop(while: { $0.trimmingCharacters(in: .whitespaces).isEmpty })
        if nonempty.count >= 3, matches(nonempty[nonempty.startIndex], #"^\s*[0-9]+\s*$"#),
           matches(nonempty[nonempty.startIndex + 1],
                   #"^\s*[0-9]{2}:[0-5][0-9]:[0-5][0-9],[0-9]{3}\s+-->\s+[0-9]{2}:[0-5][0-9]:[0-5][0-9],[0-9]{3}(?:\s|$)"#),
           !nonempty[nonempty.startIndex + 2].trimmingCharacters(in: .whitespaces).isEmpty {
            return MediaFileSignature(.sidecar, "srt")
        }
        if sniffCue(lines) { return MediaFileSignature(.playlist, "cue") }
        if first == "---", let closing = lines.dropFirst().firstIndex(where: { $0 == "---" || $0 == "..." }),
           lines[1..<closing].contains(where: {
               matches($0, #"^(?:title|author|authors|subject|description|keywords|tags|date|created|modified):[ \t]*(?:\S|$)"#)
           }), lines.dropFirst(closing + 1).contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            return MediaFileSignature(.document, ext == "markdown" ? "markdown" : "md", ["md", "markdown"])
        }
        return nil
    }

    private static func sniffCue(_ lines: [Substring]) -> Bool {
        let fileLine = #"(?i)^\s*FILE\s+(?:"[^"]+"|\S+)\s+(?:BINARY|MOTOROLA|AIFF|WAVE|MP3|FLAC)\s*$"#
        let trackLine = #"(?i)^\s*TRACK\s+[0-9]{2}\s+(?:AUDIO|MODE[12]/[0-9]+|CDI/[0-9]+)\s*$"#
        let indexLine = #"(?i)^\s*INDEX\s+01\s+[0-9]{2,}:[0-5][0-9]:(?:[0-6][0-9]|7[0-4])\s*$"#
        guard let file = lines.firstIndex(where: { matches($0, fileLine) }),
              let track = lines.dropFirst(file + 1).firstIndex(where: { matches($0, trackLine) }) else { return false }
        return lines.dropFirst(track + 1).contains(where: { matches($0, indexLine) })
    }

    private static func matches(_ text: Substring, _ expression: String) -> Bool {
        text.range(of: expression, options: .regularExpression) != nil
    }

    private static func rootElement(_ data: Data, complete: Bool) -> XMLSignatureParser? {
        // Die Vorprüfung sperrt auch interne DTDs, bevor der SAX-Parser sie auswerten könnte.
        let utf16 = data.starts(with: [0xFE, 0xFF]) || data.starts(with: [0xFF, 0xFE])
        guard utf16 || data.drop(while: { [9, 10, 13, 32, 0xEF, 0xBB, 0xBF].contains($0) }).first == 60 else {
            return nil
        }
        let decoded = utf16 ? String(data: data, encoding: .utf16) : String(decoding: data, as: UTF8.self)
        guard let decoded, !decoded.contains("\u{00}"), !decoded.contains("<!DOCTYPE") else { return nil }
        let parser = XMLParser(data: data)
        let result = XMLSignatureParser(complete: complete)
        parser.delegate = result
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        let finished = parser.parse()
        guard result.root != nil, !complete || (finished && parser.parserError == nil) else { return nil }
        return result
    }

    private struct XMLName: Equatable {
        var name: String
        var namespace: String

        init(_ name: String, _ namespace: String) {
            self.name = name
            self.namespace = namespace
        }
    }

    private final class XMLSignatureParser: NSObject, XMLParserDelegate {
        let complete: Bool
        var root: XMLName?
        var hasXMPPacket = false
        var elements: [XMLName] = []
        var markers: [(name: String, attributes: [String: String])] = []

        init(complete: Bool) { self.complete = complete }

        func parser(_ parser: XMLParser, foundProcessingInstructionWithTarget target: String, data: String?) {
            if target == "xpacket", root == nil { hasXMPPacket = true }
        }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String]) {
            let namespace = namespaceURI ?? ""
            let element = XMLName(name, namespace)
            let parent = elements.last
            elements.append(element)
            if elements.count == 1 {
                root = element
                if !complete { parser.abortParsing() }
            } else if (elements.count == 2 && element == XMLName("Override", packageTypes))
                        || (elements.count == 3 && element == XMLName("rootfile", epubContainer)
                            && parent == XMLName("rootfiles", epubContainer)) {
                markers.append((name, attributes))
            }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?,
                    qualifiedName: String?) {
            _ = elements.popLast()
        }
    }
}
