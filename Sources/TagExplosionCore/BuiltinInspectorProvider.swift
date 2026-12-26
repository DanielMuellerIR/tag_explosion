import EInvoiceCore
import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
import ZIPFoundation

struct BuiltinInspectorProvider: InspectorProvider {
    private static let metadataBytes = 2 * 1024 * 1024
    private static let previewBytes = 3 * 1024 * 1024
    private static let textFileBytes = 8 * 1024 * 1024
    private static let maxRows = 20_000

    func supports(_ format: DetectedFormat) -> Bool {
        [.audio, .image, .ebook, .document, .invoice, .playlist, .sidecar].contains(format.kind)
    }

    func open(_ source: InspectorSource, format: DetectedFormat,
              cancellation: ExternalToolRunner.Cancellation?) throws -> InspectorContents {
        var result = InspectorContents(formatDisplayName: Self.displayName(for: format))
        switch source {
        case .embedded(_, let data):
            if format.kind == .ebook, format.subformat == "epub" {
                try Self.readEpub(source, into: &result)
                return result
            }
            guard format.kind == .image else { throw InspectorError.unsupportedFormat }
            if let mime = Artwork.sniffMimeType(from: data) {
                result.formatDisplayName = mime
                Self.addImageHeader(data, byteSize: data.count, to: &result)
                result.image = { Self.previewArtwork(data) }
            } else if format.subformat == "svg+xml" {
                try Self.readSVG(data, into: &result)
            } else {
                throw InspectorError.unsupportedFormat
            }
        case .file(let url):
            do {
                try openFile(url, source: source, format: format, into: &result, cancellation: cancellation)
            } catch {
                try Task.checkCancellation()
                try cancellation?.check()
                if error is CancellationError { throw error }
                guard !result.sections.isEmpty || !result.tables.isEmpty || !result.members.isEmpty else {
                    throw error
                }
                if error is InspectorError || error is ExternalToolRunner.ProcessOutputLimitError {
                    result.isTruncated = true
                }
                result.warnings.append(InspectorWarning("metadata-unavailable", error.localizedDescription))
            }
        }
        return result
    }

    private func openFile(_ url: URL, source: InspectorSource, format: DetectedFormat,
                          into result: inout InspectorContents,
                          cancellation: ExternalToolRunner.Cancellation?) throws {
        if format.kind == .audio {
            try Self.readMedia(url, format: format, into: &result, cancellation: cancellation)
        } else if format.kind == .image {
            try Self.readImage(url, format: format, into: &result, cancellation: cancellation)
        } else if format.kind == .ebook {
            try Self.readEbook(url, format: format, into: &result, cancellation: cancellation)
        } else if format.kind == .document {
            try Self.readDocument(url, format: format, into: &result)
        } else if format.kind == .invoice {
            let data = try source.bytes(upTo: Self.textFileBytes)
            try Self.addInvoice(EInvoicePayload(xml: data).document(), to: &result)
        } else if format.kind == .playlist {
            try Self.readPlaylist(url, format: format, into: &result)
        } else if format.kind == .sidecar {
            try Self.readSidecar(url, source: source, format: format, into: &result)
        } else {
            throw InspectorError.unsupportedFormat
        }
    }

    private static func displayName(for format: DetectedFormat) -> String {
        switch format.subformat {
        case "epub": "EPUB"
        case "nfo": "Kodi NFO"
        case "xml" where format.kind == .invoice: "E-Rechnung"
        case "md", "markdown": "Markdown"
        case "vtt": "WebVTT"
        case "jpg", "jpeg": "JPEG"
        default: format.subformat.uppercased()
        }
    }

    private static func addFields(_ id: String, _ title: String, _ pairs: [(String, String)],
                                  to result: inout InspectorContents) {
        let fields = pairs.filter { !$0.1.isEmpty }.map { InspectorField($0.0, $0.1) }
        if !fields.isEmpty { result.sections.append(InspectorSection(id: id, title: title, fields: fields)) }
    }

    private static func addTable(_ id: String, _ title: String, _ columns: [String], _ rows: [[String]],
                                 to result: inout InspectorContents) {
        guard !rows.isEmpty else { return }
        if rows.count > maxRows { result.isTruncated = true }
        result.tables.append(InspectorTable(id: id, title: title, columns: columns,
                                            rows: Array(rows.prefix(maxRows))))
    }

    private static func addText(_ id: String, _ title: String, _ text: String,
                                to result: inout InspectorContents) {
        guard !text.isEmpty else { return }
        let initialText = String(text.prefix(InspectorLimits.maximumTextCharacters))
        result.textPreviews.append(InspectorTextPreview(id: id, title: title, text: initialText,
                                                        totalCharacters: text.count, isCollapsible: true))
    }

    private static func addInfo(_ info: [DocumentInfoItem], to result: inout InspectorContents) {
        addTable("details", "Details", ["Feld", "Wert"], info.map { [$0.label, $0.value] }, to: &result)
    }

    private static func addWarning(_ code: String, _ error: Error, to result: inout InspectorContents,
                                   cancellation: ExternalToolRunner.Cancellation?) throws {
        try Task.checkCancellation()
        try cancellation?.check()
        if error is CancellationError { throw error }
        if error is ExternalToolRunner.ProcessOutputLimitError { result.isTruncated = true }
        result.warnings.append(InspectorWarning(code, error.localizedDescription))
    }

    private static func readMedia(_ url: URL, format: DetectedFormat, into result: inout InspectorContents,
                                  cancellation: ExternalToolRunner.Cancellation?) throws {
        do {
            let tags = try TagFile(url: url, format: format)
            defer { tags.close() }
            let inspection = try tags.inspectionProperties()
            result.isTruncated = result.isTruncated || inspection.isTruncated
            let properties = inspection.properties.sorted {
                ($0.key, $0.value) < ($1.key, $1.value)
            }
            addTable("tags", "Tags", ["Tag", "Wert"], properties.map { [$0.key, $0.value] }, to: &result)
            if let audio = tags.audioInfo() {
                addFields("audio", "Audio", [
                    ("Dauer (ms)", String(audio.lengthMilliseconds)), ("Bitrate (kbit/s)", String(audio.bitrateKbps)),
                    ("Abtastrate (Hz)", String(audio.sampleRateHz)), ("Kanäle", String(audio.channels))
                ], to: &result)
            }
            addTable("chapters", "Kapitel", ["Titel", "Beginn (ms)", "Ende (ms)"], try tags.chapters().map {
                [$0.title, String($0.startMilliseconds), String($0.endMilliseconds)]
            }, to: &result)
            addTable("tag-layers", "Tag-Schichten", ["Typ", "Felder"], try tags.layers().filter(\.present).map {
                [$0.displayName, $0.fields.joined(separator: ", ")]
            }, to: &result)
            let pictures = try tags.artworkDescriptors(limit: InspectorLimits.maximumMembers + 1)
            for (index, picture) in pictures.prefix(InspectorLimits.maximumMembers).enumerated() {
                let mime = picture.mimeType.isEmpty ? nil : picture.mimeType
                let type = picture.pictureType.isEmpty ? "Cover \(index + 1)" : picture.pictureType
                let item = InspectorEmbeddedItem(memberID: "cover-\(index + 1)", displayName: type,
                                                 formatID: nil, byteSize: picture.size, mimeType: mime)
                result.members.append(InspectorMember(item: item, format: embeddedImageFormat(mime: mime)) { limit, allow in
                    try allow?.check()
                    let tags = try TagFile(url: url, format: format)
                    defer { tags.close() }
                    return try tags.artworkBytes(index: index, limit: limit)
                })
            }
            if pictures.count > InspectorLimits.maximumMembers { result.isTruncated = true }
        } catch {
            if result.sections.isEmpty, result.tables.isEmpty,
               !MediaFormats.toleratesMissingTagReader(url, format: format) {
                try addWarning("taglib-unavailable", error, to: &result, cancellation: cancellation)
            }
        }
        do {
            let executable = try MediaInfoReader.locateExecutable()
            let data = try ExternalToolRunner.run(executable, ["--Output=JSON", MediaInfoReader.toolArgument(for: url)],
                                                  processTimeout: 15, outputLimit: metadataBytes,
                                                  cancellation: cancellation)
            let tracks = try MediaInfoReader.parseTracks(jsonData: data)
            if let general = tracks.first(where: { $0.type == "General" }) {
                let properties = general.fields.filter { ["Format", "Format_Profile", "Duration", "OverallBitRate"].contains($0.key) }
                addFields("container", "Container", properties.map { ($0.key, $0.value) }, to: &result)
                result.formatVersion = general.fields.first(where: { $0.key == "Format_Version" })?.value
            }
            var rows: [[String]] = []
            for (index, track) in tracks.enumerated() {
                try cancellation?.check()
                for field in track.fields where field.key != "CompleteName" {
                    rows.append([String(index + 1), track.type, field.key, field.value])
                    if rows.count > maxRows { break }
                }
                if rows.count > maxRows { break }
            }
            addTable("streams", "MediaInfo-Spuren", ["Spur", "Typ", "Feld", "Wert"], rows, to: &result)
        } catch {
            try addWarning("mediainfo-unavailable", error, to: &result, cancellation: cancellation)
        }
        guard !result.sections.isEmpty || !result.tables.isEmpty else {
            throw TagError.cannotOpen(path: url.path)
        }
    }

    private static func readImage(_ url: URL, format: DetectedFormat, into result: inout InspectorContents,
                                  cancellation: ExternalToolRunner.Cancellation?) throws {
        let prefix = try LocalFile.prefix(of: url, limit: 64 * 1024)
        let size = FileStamp.current(of: url).flatMap { Int(exactly: $0.size) }
        addImageHeader(prefix, byteSize: size, to: &result)
        if Artwork.sniffMimeType(from: prefix) != nil, let size, size <= previewBytes {
            result.image = { previewArtwork(try InspectorSource.file(url).bytes(upTo: previewBytes)) }
        } else if MediaFormats.rawImage.contains(format.subformat), (try? ExifTool.locateExecutable()) != nil {
            result.image = {
                guard let data = try ExifTool.readEmbeddedPreview(url: url) else { return nil }
                return previewArtwork(data)
            }
        }
        let executable = try ExifTool.locateExecutable()
        let data = try ExifTool.run(executable,
            ["-use", "MWG", "-j", "-G1", "-s", ExternalToolRunner.toolArgument(for: url)],
            processTimeout: 15, outputLimit: metadataBytes, cancellation: cancellation)
        let groups = try ExifTool.parseGroups(data)
        addTable("exiftool", "Bildmetadaten", ["Gruppe", "Feld", "Wert"], groups.flatMap { group in
            group.fields.map { [group.name, $0.key, $0.value] }
        }, to: &result)
    }

    private static func addImageHeader(_ data: Data, byteSize: Int?, to result: inout InspectorContents) {
        let size = ImagePixelSize.read(from: data)
        addFields("image", "Bild", [
            ("MIME-Typ", Artwork.sniffMimeType(from: data) ?? ""),
            ("Größe (Byte)", byteSize.map(String.init) ?? ""),
            ("Breite (px)", size.map { String($0.width) } ?? ""),
            ("Höhe (px)", size.map { String($0.height) } ?? "")
        ], to: &result)
    }

    private static func previewArtwork(_ data: Data) -> Artwork? {
        guard data.count <= previewBytes, let mime = Artwork.sniffMimeType(from: data),
              let dimensions = ImagePixelSize.read(from: data),
              dimensions.width <= 8_192, dimensions.height <= 8_192,
              dimensions.width * dimensions.height <= 32_000_000 else { return nil }
        return Artwork(data: data, mimeType: mime, pictureType: "")
    }

    private static func readSVG(_ data: Data, into result: inout InspectorContents) throws {
        guard data.count <= 1024 * 1024 else { throw InspectorError.limitExceeded }
        guard let text = String(data: data, encoding: .utf8),
              !text.utf8.contains(0),
              text.range(of: "<!DOCTYPE", options: .caseInsensitive) == nil,
              text.range(of: "<!ENTITY", options: .caseInsensitive) == nil else {
            throw InspectorError.unsupportedFormat
        }
        let root = SVGRoot()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.shouldProcessNamespaces = true
        parser.delegate = root
        _ = parser.parse()
        guard let attributes = root.attributes else { throw InspectorError.unsupportedFormat }
        result.formatDisplayName = "SVG"
        addFields("image", "Bild", [
            ("MIME-Typ", "image/svg+xml"), ("Größe (Byte)", String(data.count)),
            ("Breite", attributes["width"] ?? ""), ("Höhe", attributes["height"] ?? ""),
            ("viewBox", attributes["viewBox"] ?? "")
        ], to: &result)
    }

    private final class SVGRoot: NSObject, XMLParserDelegate {
        var attributes: [String: String]?

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributeDict: [String: String]) {
            if elementName == "svg", namespaceURI == "http://www.w3.org/2000/svg" {
                attributes = attributeDict
            }
            parser.abortParsing()
        }
    }

    private static func readEbook(_ url: URL, format: DetectedFormat, into result: inout InspectorContents,
                                  cancellation: ExternalToolRunner.Cancellation?) throws {
        let fields: EbookCoreFields
        switch format.subformat {
        case "epub":
            try readEpub(.file(url), into: &result)
            return
        case "pdf":
            do {
                let pdf = try InspectorSource.file(url).bytes(upTo: InspectorLimits.totalMemberBytes)
                if let header = String(data: Data(pdf.prefix(8)), encoding: .ascii), header.hasPrefix("%PDF-") {
                    result.formatVersion = String(header.dropFirst(5))
                }
                let invoice = try EInvoiceReader.payload(fromPDF: pdf).document()
                addInvoice(invoice, to: &result)
            } catch EInvoiceError.notAnInvoice {
            } catch {
                if error is InspectorError { result.isTruncated = true }
                try addWarning("pdf-invoice-unavailable", error, to: &result, cancellation: cancellation)
            }
            fields = try EbookTool.readPdf(url: url, outputLimit: metadataBytes, cancellation: cancellation)
        default:
            let detectedExtension = format.detectionSource == .contentSniff ? format.subformat : nil
            fields = try EbookTool.readCalibreContents(url: url, includeCover: false,
                                                       outputLimit: metadataBytes, cancellation: cancellation,
                                                       detectedExtension: detectedExtension).fields
            // ebook-meta kann das Vorhandensein eines Covers erst beim Auslesen prüfen.
            let item = InspectorEmbeddedItem(memberID: "cover", displayName: "Cover", formatID: nil, byteSize: nil)
            result.members.append(InspectorMember(item: item, format: embeddedImageFormat(mime: nil)) { limit, cancellation in
                guard let cover = try EbookTool.readCalibreContents(
                    url: url, includeCover: true, outputLimit: metadataBytes, coverLimit: limit,
                    cancellation: cancellation, detectedExtension: detectedExtension
                ).cover else { throw InspectorError.unavailableMember(item.memberID) }
                return cover.data
            })
        }
        addEbookFields(fields, to: &result)
    }

    private static func readEpub(_ source: InspectorSource, into result: inout InspectorContents) throws {
        let (fields, version, cover) = try EpubFile.inspectorMetadata(source: source)
        result.formatVersion = version
        if let cover { result.members.append(cover) }
        addEbookFields(fields, to: &result)
    }

    private static func addEbookFields(_ fields: EbookCoreFields, to result: inout InspectorContents) {
        addFields("ebook", "Buch", [
            ("Titel", fields.title), ("Autoren", fields.authors.joined(separator: ", ")),
            ("Serie", fields.series), ("Serienindex", fields.seriesIndex), ("ISBN", fields.isbn),
            ("Verlag", fields.publisher), ("Language", fields.language), ("Datum", fields.date),
            ("Themen", fields.subjects.joined(separator: ", "))
        ], to: &result)
        addText("description", "Beschreibung", fields.description, to: &result)
    }

    private static func readDocument(_ url: URL, format: DetectedFormat, into result: inout InspectorContents) throws {
        let fields: DocumentCoreFields
        let info: [DocumentInfoItem]
        if format.subformat == "cbz" {
            let (metadata, details, cover) = try ComicArchiveFile.readMetadata(url: url, includeCoverMember: true)
            fields = metadata
            info = details
            if let cover { result.members.append(cover) }
        } else {
            if ["md", "markdown"].contains(format.subformat) { try requireSize(url, atMost: textFileBytes) }
            let document = try DocumentTool.readSnapshot(url: url, includeCover: false, format: format).value
            fields = document.fields
            info = document.info
        }
        addFields("document", "Dokument", [
            ("Titel", fields.title), ("Autoren", fields.authors.joined(separator: ", ")),
            ("Betreff", fields.subject), ("Schlagwörter", fields.keywords.joined(separator: ", ")),
            ("Verlag", fields.publisher), ("Language", fields.language), ("Kategorie", fields.category),
            ("Erstellt", fields.created), ("Geändert", fields.modified)
        ], to: &result)
        addText("description", "Beschreibung", fields.description, to: &result)
        addTable("custom", "Eigene Metadaten", ["Feld", "Wert"],
                 fields.custom.map { [$0.key, $0.value] }, to: &result)
        addInfo(info, to: &result)
    }

    private static func addInvoice(_ invoice: EInvoiceDocument, to result: inout InspectorContents) {
        let summary = invoice.summary
        addFields("invoice", "E-Rechnung", [
            ("Typ", invoice.documentKind.germanName), ("Syntax", invoice.syntax.rawValue),
            ("Standard", invoice.profile.standard), ("Profil", invoice.profile.profile),
            ("Spezifikationskennung", invoice.profile.guidelineID),
            ("Geschäftsprozess", invoice.profile.businessProcessID ?? ""),
            ("Rechnungsnummer", summary.invoiceNumber ?? ""), ("Rechnungsdatum", summary.issueDate ?? ""),
            ("Verkäufer", summary.sellerName ?? ""), ("Käufer", summary.buyerName ?? ""),
            ("Währung", summary.currency ?? ""), ("Zahlbetrag", summary.payableAmount ?? "")
        ], to: &result)
        addTable("invoice-fields", "Rechnungsfelder", ["Pfad", "Feldkennung", "Name", "Wert", "Attribute", "Hinweis"],
                 invoice.fields.map { field in
                     let attributes = field.attributes.map { "\($0.name)=\($0.value)" }.joined(separator: ", ")
                     return [field.path, field.term ?? "", field.termName ?? "", field.value, attributes,
                             field.valueNote ?? ""]
                 }, to: &result)
        result.warnings.append(contentsOf: invoice.warnings.map { InspectorWarning($0.code, $0.message) })
    }

    private static func readPlaylist(_ url: URL, format: DetectedFormat, into result: inout InspectorContents) throws {
        // CUE-Laufzeiten nur aus dem Sheet bestimmen. Referenzierte
        // Dateien können auf fremden oder nicht lokal verfügbaren Volumes liegen.
        let data = try InspectorSource.file(url).bytes(upTo: textFileBytes)
        let playlist = try PlaylistTool.readWithFormat(url: url, base: nil, data: data, format: format)
        addFields("playlist", "Playlist", [
            ("Titel", playlist.fields.title), ("Interpret", playlist.fields.performer),
            ("Datum", playlist.fields.date), ("Genre", playlist.fields.genre),
            ("Einträge", String(playlist.entries.count)),
            ("Bekannte Dauer (ms)", String(playlist.totalDurationMilliseconds))
        ], to: &result)
        if playlist.usedEncodingFallback {
            result.warnings.append(InspectorWarning("encoding-fallback", "Die Playlist verwendet einen älteren Zeichensatz."))
        }
        addInfo(playlist.info, to: &result)
        addTable("entries", "Einträge", ["Nummer", "Adresse", "Titel", "Interpret", "Album",
                                        "Dauer (ms)", "Beginn (ms)", "ISRC"],
                 playlist.entries.map { entry in
                     [String(entry.number), entry.location, entry.title, entry.performer, entry.album,
                      entry.durationMilliseconds.map(String.init) ?? "", entry.startMilliseconds.map(String.init) ?? "",
                      entry.isrc]
                 }, to: &result)
    }

    private static func readSidecar(_ url: URL, source: InspectorSource, format: DetectedFormat,
                                    into result: inout InspectorContents) throws {
        let data = try source.bytes(upTo: textFileBytes)
        if format.subformat == SidecarTool.nfoExtension {
            let text = try KodiNFOFile.decode(data, path: url.path)
            let nfo = try KodiNFOFile.parse(text, path: url.path)
            let fields = nfo.fields
            addFields("nfo", "Kodi-Metadaten", [
                ("Typ", nfo.rootName ?? "URL"), ("Titel", fields.title), ("Originaltitel", fields.originalTitle),
                ("Sortiertitel", fields.sortTitle), ("Serientitel", fields.showTitle), ("Staffel", fields.season),
                ("Episode", fields.episode), ("Jahr", fields.year), ("Premiere", fields.premiered),
                ("Laufzeit (min)", fields.runtime), ("Studio", fields.studio),
                ("Regie", fields.directors.joined(separator: ", ")), ("Drehbuch", fields.credits),
                ("Genres", fields.genres.joined(separator: ", ")), ("Tags", fields.tags.joined(separator: ", ")),
                ("Bewertung", fields.rating), ("Eigene Bewertung", fields.userRating), ("Altersfreigabe", fields.mpaa),
                ("Tagline", fields.tagline)
            ], to: &result)
            addInfo(nfo.info, to: &result)
            addText("plot", "Handlung", fields.plot, to: &result)
            addText("outline", "Kurzbeschreibung", fields.outline, to: &result)
        } else {
            guard let subtitleFormat = SubtitleFormat(rawValue: format.subformat) else {
                throw InspectorError.unsupportedFormat
            }
            let contents = SubtitleFile.parse(data, format: subtitleFormat, url: url)
            let info = contents.info
            addFields("subtitles", "Untertitel", [
                ("Titel", contents.fields.title), ("Language", contents.fields.language),
                ("Sprache laut Dateiname", info.languageFromName ?? ""), ("Kennzeichen", info.flagsFromName.joined(separator: ", ")),
                ("Cues", String(info.cueCount)), ("Zeichensatz", info.encoding), ("Zeilenenden", info.lineEndings),
                ("Erster Beginn (ms)", info.firstStartMilliseconds.map(String.init) ?? ""),
                ("Letztes Ende (ms)", info.lastEndMilliseconds.map(String.init) ?? "")
            ], to: &result)
            addText("subtitle-text", "Untertiteltext", SubtitleFile.decode(data).text, to: &result)
        }
    }

    private static func requireSize(_ url: URL, atMost limit: Int) throws {
        guard let stamp = FileStamp.current(of: url), stamp.size <= limit else { throw InspectorError.limitExceeded }
    }

    fileprivate static func embeddedImageFormat(mime: String?) -> DetectedFormat {
        DetectedFormat(kind: .image, subformat: mime.map { String($0.dropFirst("image/".count)) } ?? "image",
                       detectionSource: .contentSniff, hasExtensionMismatch: false)
    }
}

extension ZipContainer {
    static func inspectorImageMember(_ entry: Entry, url: URL, id: String) -> InspectorMember {
        inspectorImageMember(entry, source: .file(url), id: id)
    }

    static func inspectorImageMember(_ entry: Entry, source: InspectorSource, id: String) -> InspectorMember {
        let path = entry.path
        let name = (path as NSString).lastPathComponent
        let size = Int(exactly: entry.uncompressedSize) ?? Int.max
        let mime: String?
        switch (name as NSString).pathExtension.lowercased() {
        case "jpg", "jpeg": mime = "image/jpeg"
        case "png": mime = "image/png"
        case "webp": mime = "image/webp"
        case "gif": mime = "image/gif"
        case "bmp": mime = "image/bmp"
        case "svg": mime = "image/svg+xml"
        default: mime = nil
        }
        let format = BuiltinInspectorProvider.embeddedImageFormat(mime: mime)
        let item = InspectorEmbeddedItem(memberID: id, displayName: name, formatID: format.subformat,
                                         byteSize: size, mimeType: mime)
        return InspectorMember(item: item, format: format) { limit, cancellation in
            try InspectorZip.withArchive(source) { archive in
                guard let entry = archive[path], entry.type == .file else { throw InspectorError.unavailableMember(id) }
                guard entry.uncompressedSize <= limit else { throw InspectorError.limitExceeded }
                return try data(of: entry, in: archive, maximumSize: limit, cancellation: cancellation)
            }
        }
    }
}
