import EInvoiceCore
import Foundation

public struct DetectedFormat: Codable, Equatable, Sendable {
    public enum DetectionSource: String, Codable, Sendable {
        case extensionMatch
        case contentSniff
    }

    public let kind: MediaFormats.Kind
    public let subformat: String
    public let detectionSource: DetectionSource
    public let hasExtensionMismatch: Bool
    let writeProTransport: WriteProTransport?

    enum WriteProTransport: String, Codable, Sendable {
        case xhtml
    }

    public init(kind: MediaFormats.Kind, subformat: String, detectionSource: DetectionSource,
                hasExtensionMismatch: Bool) {
        self.init(kind: kind, subformat: subformat, detectionSource: detectionSource,
                  hasExtensionMismatch: hasExtensionMismatch, writeProTransport: nil)
    }

    init(kind: MediaFormats.Kind, subformat: String, detectionSource: DetectionSource,
         hasExtensionMismatch: Bool, writeProTransport: WriteProTransport?) {
        self.kind = kind
        self.subformat = subformat
        self.detectionSource = detectionSource
        self.hasExtensionMismatch = hasExtensionMismatch
        self.writeProTransport = writeProTransport
    }

    /// Freigabe auf Formatebene. Der tatsächliche Schreibweg prüft zusätzlich
    /// den unveränderten Dateistand und die Möglichkeiten seines Backends.
    public var allowsWriting: Bool {
        guard !hasExtensionMismatch, detectionSource == .extensionMatch else { return false }
        switch kind {
        case .audio, .image, .ebook, .document, .sidecar, .playlist: return true
        case .invoice, .inspector: return false
        }
    }

    public var allowsArchiving: Bool {
        guard allowsWriting else { return false }
        switch kind {
        case .audio, .image, .ebook, .document: return true
        case .sidecar: return subformat == SidecarTool.nfoExtension
        case .invoice, .playlist, .inspector: return false
        }
    }
}

public struct DetectedFile: Sendable {
    public let url: URL
    public let format: DetectedFormat
    public let stamp: FileStamp?
}

extension MediaFormats {
    /// Explizites Öffnen prüft den Anfang auch bei bekannter Endung. Ein
    /// eindeutiger Widerspruch gewinnt vor der Endung. Weitere Inhaltsformate
    /// ergänzen dieselbe Probe, ohne die schnellen Ordner-Scans zu ändern.
    public static func detect(_ url: URL) throws -> DetectedFormat? {
        let ext = url.pathExtension.lowercased()
        let data = try LocalFile.prefix(of: url, limit: 64 * 1024)
        if WwwWoerterInspector.sniff(.file(url), prefix: data) {
            let matches = ext == "wwwoerter"
            return DetectedFormat(kind: .inspector, subformat: "wwwoerter",
                                  detectionSource: matches ? .extensionMatch : .contentSniff,
                                  hasExtensionMismatch: !matches)
        }
        if data.starts(with: InspectorZip.zipMagic),
           FourDWriteProInspector.recognizes(.file(url), matchingExtension: ext == "4wp") {
            let matches = ext == "4wp"
            return DetectedFormat(kind: .inspector, subformat: FourDWriteProInspector.formatID,
                                  detectionSource: matches ? .extensionMatch : .contentSniff,
                                  hasExtensionMismatch: !matches)
        }
        if startsWithJSONObject(data),
           try recognizesBamDocument(url, prefix: data) {
            let matches = ext == "bamdoc"
            return DetectedFormat(kind: .inspector, subformat: BamDocumentInspector.formatID,
                                  detectionSource: matches ? .extensionMatch : .contentSniff,
                                  hasExtensionMismatch: !matches)
        }
        if let content = try ImageFileSignatures.sniff(data, url: url, extension: ext)
            ?? AudioFileSignatures.sniff(data, url: url, extension: ext)
            ?? DocumentFileSignatures.sniff(data, url: url, extension: ext)
            ?? sniffXML(data, extension: ext) {
            let matches = content.extensions.contains(ext)
            return DetectedFormat(kind: content.kind, subformat: content.subformat,
                                  detectionSource: matches ? .extensionMatch : .contentSniff,
                                  hasExtensionMismatch: !matches)
        }
        switch try sniffLooseWritePro(url, prefix: data) {
        case .writePro:
            let matches = ext == "html" || ext == "xhtml"
            return DetectedFormat(kind: .inspector, subformat: FourDWriteProInspector.formatID,
                                  detectionSource: matches ? .extensionMatch : .contentSniff,
                                  hasExtensionMismatch: !matches, writeProTransport: .xhtml)
        case .incomplete:
            // Ein nicht abgeschlossener XML-Kopf kann die tatsächliche
            // Wurzel verdecken. Eine Endung darf hier keine Schreibfreigabe erteilen.
            throw TagError.readOnly(path: url.path)
        case .other:
            break
        }
        return ["4wp", "wwwoerter", "bamdoc"].contains(ext) ? nil : extensionFormat(of: url, prefix: data)
    }

    private static func startsWithJSONObject(_ data: Data) -> Bool {
        let json = data.starts(with: [0xef, 0xbb, 0xbf]) ? data.dropFirst(3) : data[...]
        return json.drop(while: { [9, 10, 13, 32].contains($0) }).first == 0x7b
    }

    private static func recognizesBamDocument(_ url: URL, prefix: Data) throws -> Bool {
        guard let stamp = FileStamp.current(of: url), stamp.size <= BamJSON.maximumBytes else { return false }
        let bytes = stamp.size <= prefix.count ? prefix : try InspectorSource.file(url).bytes(upTo: BamJSON.maximumBytes)
        return BamDocumentInspector.recognizes(bytes)
    }

    private static func sniffLooseWritePro(_ url: URL, prefix: Data) throws -> FourDWriteProXHTML.Signature {
        let xml = prefix.starts(with: [0xef, 0xbb, 0xbf]) ? prefix.dropFirst(3) : prefix[...]
        let first = xml.drop(while: { [9, 10, 13, 32].contains($0) }).first
        guard first == 60 || first == nil else { return .other }
        let signature = FourDWriteProXHTML.looseSignature(prefix)
        guard signature == .incomplete else { return signature }
        guard let stamp = FileStamp.current(of: url), stamp.size > prefix.count else { return .other }
        for limit in [256 * 1_024, 1_024 * 1_024, FourDWriteProXHTML.byteLimit] {
            let expanded = try LocalFile.prefix(of: url, limit: limit)
            let expandedSignature = FourDWriteProXHTML.looseSignature(expanded)
            if expandedSignature != .incomplete { return expandedSignature }
            if stamp.size <= expanded.count { return .other }
        }
        return .incomplete
    }

    @discardableResult
    public static func requireWritable(_ url: URL, kind: Kind? = nil,
                                       expecting expected: FileStamp? = nil) throws -> FileStamp {
        try LocalFile.requireAvailable(url)
        let target = canonicalFileURL(url)
        guard let stamp = expected ?? FileStamp.current(of: target) else {
            throw TagError.cannotOpen(path: url.path)
        }
        try FileStamp.requireUnchanged(stamp, at: target)
        guard let format = try detect(target), format.allowsWriting,
              kind == nil || kind == format.kind else {
            throw TagError.readOnly(path: url.path)
        }
        if target.pathExtension.lowercased() != url.pathExtension.lowercased() {
            // Endungsalias nur annehmen, wenn beide Namen zum Inhalt passen.
            guard let aliasFormat = try detect(url), aliasFormat.allowsWriting,
                  aliasFormat.kind == format.kind, aliasFormat.subformat == format.subformat else {
                throw TagError.readOnly(path: url.path)
            }
        }
        try FileStamp.requireUnchanged(stamp, at: url)
        return stamp
    }

    /// Auch formatfremde Exportziele können bereits auf dem Datenträger
    /// liegen. Bei diesen gelten Platzhalter- und Inhaltsschutz ebenfalls.
    public static func requireUnprotectedDestination(_ url: URL) throws {
        try LocalFile.requireAvailable(url)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        if let format = try detect(url), !format.allowsWriting {
            throw TagError.readOnly(path: url.path)
        }
        let target = canonicalFileURL(url)
        if target.pathExtension.lowercased() != url.pathExtension.lowercased(),
           let format = try detect(target), !format.allowsWriting {
            throw TagError.readOnly(path: url.path)
        }
    }

    static func extensionFormat(of url: URL, prefix: Data? = nil) -> DetectedFormat? {
        let ext = url.pathExtension.lowercased()
        if ext == SidecarTool.nfoExtension {
            guard prefix.map({ KodiNFOFile.sniff($0, allowURLOnly: true) })
                ?? KodiNFOFile.sniff(url: url) else { return nil }
        } else if invoice.contains(ext) {
            guard prefix.map(EInvoiceReader.sniffXML)
                ?? ((try? LocalFile.requireReadable(url)) != nil && EInvoiceReader.sniffXML(url: url))
            else { return nil }
        }
        guard let kind = extensionKind(ext) else { return nil }
        let subformat = ext == "4wp" ? FourDWriteProInspector.formatID : ext
        return DetectedFormat(kind: kind, subformat: subformat, detectionSource: .extensionMatch,
                              hasExtensionMismatch: false)
    }

    static func extensionKind(_ ext: String) -> Kind? {
        if audio.contains(ext) || video.contains(ext) { return .audio }
        if image.contains(ext) { return .image }
        if ebook.contains(ext) { return .ebook }
        if document.contains(ext) { return .document }
        if sidecar.contains(ext) { return .sidecar }
        if playlist.contains(ext) { return .playlist }
        if invoice.contains(ext) { return .invoice }
        if ["4wp", "wwwoerter", "bamdoc"].contains(ext) { return .inspector }
        return nil
    }

    private static func sniffXML(_ data: Data, extension ext: String) -> MediaFileSignature? {
        let xml = data.starts(with: [0xef, 0xbb, 0xbf]) ? data.dropFirst(3) : data[...]
        let startsWithMarkup = xml.drop(while: { [9, 10, 13, 32].contains($0) }).first == 60
        if startsWithMarkup || data.starts(with: [0xfe, 0xff]) || data.starts(with: [0xff, 0xfe]) {
            if EInvoiceReader.sniffXML(data) { return MediaFileSignature(.invoice, "xml") }
            if KodiNFOFile.sniff(data, allowURLOnly: ext == SidecarTool.nfoExtension) {
                return MediaFileSignature(.sidecar, SidecarTool.nfoExtension)
            }
        }
        return nil
    }
}
