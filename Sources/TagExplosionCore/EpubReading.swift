import Foundation
import ZIPFoundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// Reiner Text aus dem EPUB. Weder Webansicht noch Dateiextraktion:
/// Links dürfen nur auf im Manifest deklarierte Buchseiten zeigen.
public struct EpubReading: Sendable {
    public struct Section: Sendable {
        public let title: String
        fileprivate let path: String
        fileprivate let anchor: String?
    }

    public let contents: [Section]
    private let spine: [String]
    private let url: URL
    private let stamp: FileStamp

    public static func open(_ url: URL, expecting stamp: FileStamp) throws -> Self {
        try LocalFile.requireReadable(url)
        try FileStamp.requireUnchanged(stamp, at: url)
        let archive = try ZipContainer.open(url: url, accessMode: .read)
        let (opf, path) = try EpubFile.loadOpf(in: archive, path: url.path, forInspection: true)
        guard let root = opf.rootElement(),
              let manifest = XMLTools.firstElement(named: "manifest", in: root),
              let order = XMLTools.firstElement(named: "spine", in: root) else {
            throw TagError.cannotOpen(path: url.path)
        }
        var files: [String: String] = [:]
        var nav: String?
        var ncx: String?
        for item in XMLTools.elements(named: "item", in: manifest).prefix(8192) {
            guard let id = XMLTools.attribute(item, "id"), let href = XMLTools.attribute(item, "href"),
                  let target = EpubFile.resolve(href, from: path) else { continue }
            let type = XMLTools.attribute(item, "media-type")
            if type == "application/x-dtbncx+xml" { ncx = target; continue }
            guard type == "application/xhtml+xml" || type == "text/html" else { continue }
            if XMLTools.attribute(item, "properties")?.split(separator: " ").contains("nav") == true {
                nav = target
            } else {
                files[id] = target
            }
        }
        let spine = XMLTools.elements(named: "itemref", in: order).compactMap { item -> String? in
            guard XMLTools.attribute(item, "linear") != "no", let id = XMLTools.attribute(item, "idref") else { return nil }
            return files[id]
        }
        let allowed = Set(files.values)
        var contents: [Section] = []
        for source in [nav, ncx].compactMap({ $0 }) {
            guard let root = try? document(source, in: archive).rootElement() else { continue }
            contents = links(root, from: source, allowed: allowed)
            if !contents.isEmpty { break }
        }
        if contents.isEmpty {
            contents = spine.prefix(512).map {
                Section(title: (($0 as NSString).lastPathComponent as NSString).deletingPathExtension, path: $0, anchor: nil)
            }
        }
        try FileStamp.requireUnchanged(stamp, at: url)
        return Self(contents: contents, spine: spine, url: url, stamp: stamp)
    }

    /// Die ersten vier Textseiten ab Buchanfang oder Inhaltsverzeichnisziel.
    /// Bei bildbasierten Deckblättern in der Lesereihenfolge weitergehen.
    public func pages(section index: Int? = nil) throws -> [String] {
        try LocalFile.requireReadable(url)
        try FileStamp.requireUnchanged(stamp, at: url)
        let archive = try ZipContainer.open(url: url, accessMode: .read)
        let section = index.flatMap { contents.indices.contains($0) ? contents[$0] : nil }
        let paths = section.map { [$0.path] } ?? Array(spine.prefix(8))
        var pages: [String] = []
        for path in paths {
            guard let root = try? Self.document(path, in: archive).rootElement(),
                  let body = XMLTools.firstElement(named: "body", in: root) else { continue }
            var excerpt = Self.text(body, startingAt: section?.anchor)
            if excerpt.isEmpty, section?.anchor != nil {
                excerpt = Self.text(body, startingAt: nil)
            }
            var text = excerpt[...]
            while !text.isEmpty && pages.count < 4 {
                let piece = text.prefix(1100)
                let end = piece.endIndex == text.endIndex ? piece.endIndex :
                    (piece.lastIndex(where: { $0.isWhitespace }) ?? piece.endIndex)
                let page = text[..<end].trimmingCharacters(in: .whitespacesAndNewlines)
                if !page.isEmpty { pages.append(page) }
                text = text[end...].drop(while: { $0.isWhitespace })
            }
            if pages.count == 4 { break }
        }
        try FileStamp.requireUnchanged(stamp, at: url)
        return pages
    }

    private static func document(_ path: String, in archive: Archive) throws -> XMLDocument {
        guard let entry = archive[path], entry.type == .file, entry.compressedSize <= 4_194_304 else {
            throw TagError.cannotOpen(path: path)
        }
        let bytes = try ZipContainer.data(of: entry, in: archive, maximumSize: 2_097_152)
        // EPUB 2 verweist oft auf eine externe XHTML-/NCX-DTD. Für reinen
        // Text ist sie entbehrlich. Keine eigenen Entitäten expandieren.
        guard let source = String(data: bytes, encoding: .utf8) else { throw TagError.cannotOpen(path: path) }
        // Verarbeitungsanweisungen (`<?...?>`), Kommentar- und CDATA-Inhalte
        // bleiben wörtlich. Nur Deklarationen ohne interne Regeln entfernen,
        // nie eigene Entitäten expandieren.
        var remaining = source[...]
        var result = ""
        while true {
            let piRange = remaining.range(of: "<?")
            let declRange = remaining.range(of: "<!")
            let nextIndex: String.Index
            let isPI: Bool
            switch (piRange, declRange) {
            case (nil, nil):
                result += replacingEntities(remaining)
                return try XMLTools.document(from: Data(result.utf8), path: path)
            case (let pi?, nil):
                nextIndex = pi.lowerBound
                isPI = true
            case (nil, let decl?):
                nextIndex = decl.lowerBound
                isPI = false
            case (let pi?, let decl?):
                if pi.lowerBound < decl.lowerBound {
                    nextIndex = pi.lowerBound
                    isPI = true
                } else {
                    nextIndex = decl.lowerBound
                    isPI = false
                }
            }
            result += replacingEntities(remaining[..<nextIndex])
            remaining = remaining[nextIndex...]
            if isPI {
                guard let end = remaining.range(of: "?>") else { throw TagError.cannotOpen(path: path) }
                result += remaining[..<end.upperBound]
                remaining = remaining[end.upperBound...]
            } else if remaining.hasPrefix("<!--") || remaining.hasPrefix("<![CDATA[") {
                let delimiter = remaining.hasPrefix("<!--") ? "-->" : "]]>"
                guard let end = remaining.range(of: delimiter) else { throw TagError.cannotOpen(path: path) }
                result += remaining[..<end.upperBound]
                remaining = remaining[end.upperBound...]
            } else if let declaration = remaining.prefixMatch(of: /<!DOCTYPE\s+[^<>\[]+(\[\s*\]\s*)?>/) {
                remaining = remaining[declaration.range.upperBound...]
            } else {
                throw TagError.cannotOpen(path: path)
            }
        }
    }

    private static func replacingEntities(_ source: Substring) -> String {
        // Unbekannte Namen als Text anzeigen, niemals eine DTD nachladen.
        String(source).replacing(/&([A-Za-z][A-Za-z0-9]{1,14});/) { match in
            let name = String(match.1)
            if ["amp", "lt", "gt", "quot", "apos"].contains(name) { return String(match.0) }
            if let value = entities[name] { return "&#\(value);" }
            return "&amp;" + name + ";"
        }
    }

    private static let entities = [
        "nbsp": 160, "copy": 169, "reg": 174, "shy": 173, "laquo": 171, "raquo": 187,
        "Auml": 196, "Ouml": 214, "Uuml": 220, "auml": 228, "ouml": 246, "uuml": 252, "szlig": 223,
        "eacute": 233, "egrave": 232, "agrave": 224, "ccedil": 231, "euro": 8364, "trade": 8482,
        "ensp": 8194, "emsp": 8195, "thinsp": 8201, "ndash": 8211, "mdash": 8212,
        "lsquo": 8216, "rsquo": 8217, "sbquo": 8218, "ldquo": 8220, "rdquo": 8221, "bdquo": 8222,
        "bull": 8226, "hellip": 8230, "lsaquo": 8249, "rsaquo": 8250
    ]

    private static func links(_ root: XMLElement, from path: String, allowed: Set<String>) -> [Section] {
        var result: [Section] = []
        func visit(_ node: XMLElement, inTOC: Bool) {
            guard result.count < 512 else { return }
            let name = XMLTools.localName(node)
            let type = XMLTools.attribute(node, "type", namespaceURI: "http://www.idpf.org/2007/ops")
            let inside = inTOC || name == "navMap" || (name == "nav" &&
                (type?.split(separator: " ").contains("toc") == true || XMLTools.attribute(node, "role") == "doc-toc"))
            if inside, name == "a" || name == "navPoint" {
                let label = name == "a" ? node : XMLTools.firstElement(named: "navLabel", in: node)
                let target = name == "a" ? node : XMLTools.firstElement(named: "content", in: node)
                if let target, let href = XMLTools.attribute(target, name == "a" ? "href" : "src"),
                   let file = EpubFile.resolve(href, from: path), allowed.contains(file),
                   let title = label?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
                    let anchor = href.split(separator: "#", maxSplits: 1).dropFirst().first
                    result.append(Section(title: String(title.prefix(200)), path: file,
                                          anchor: anchor.flatMap { String($0).removingPercentEncoding }))
                }
            }
            for child in node.children ?? [] {
                if let element = child as? XMLElement { visit(element, inTOC: inside) }
            }
        }
        visit(root, inTOC: false)
        return result
    }

    private static func text(_ body: XMLElement, startingAt anchor: String?) -> String {
        var active = anchor == nil
        var output = ""
        func visit(_ node: XMLNode) {
            guard output.utf8.count < 32_768 else { return }
            if node.kind == .text, active {
                output += String((node.stringValue ?? "").prefix(8192))
                return
            }
            guard let element = node as? XMLElement else { return }
            let name = XMLTools.localName(element)
            guard !["style", "script", "nav", "svg", "audio", "video", "noscript"].contains(name),
                  XMLTools.attribute(element, "hidden") == nil else { return }
            if !active, let anchor {
                active = XMLTools.attribute(element, "id") == anchor ||
                    XMLTools.attribute(element, "id", namespaceURI: "http://www.w3.org/XML/1998/namespace") == anchor ||
                    (name == "a" && XMLTools.attribute(element, "name") == anchor)
            }
            for child in element.children ?? [] { visit(child) }
            if active, ["p", "br", "div", "li", "h1", "h2", "h3", "h4", "section"].contains(name) {
                output += "\n"
            }
        }
        visit(body)
        return output.split(separator: "\n").map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
}
