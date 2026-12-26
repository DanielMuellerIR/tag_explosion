// Nativer EPUB-Zugriff: EPUB ist ein ZIP-Container (ZIPFoundation) mit einer
// OPF-XML-Datei für die Metadaten. Wir lesen und schreiben die Kernfelder
// (Dublin Core + Calibre-/EPUB3-Serienangaben) und das Cover — ohne externe
// Programme, damit EPUB auch ohne exiftool/Calibre funktioniert.
//
// Unterstützt EPUB 2 und EPUB 3:
// - Serie: EPUB 3 `belongs-to-collection`/`group-position` UND die verbreiteten
//   Calibre-Metas (`calibre:series`, `calibre:series_index`) — gelesen wird
//   beides (EPUB 3 gewinnt), geschrieben werden beide Formen.
// - Cover: EPUB 3 Manifest-Property `cover-image`, EPUB 2 `<meta name="cover">`.
import Foundation
import ZIPFoundation
#if canImport(FoundationXML)
import FoundationXML
#endif

enum EpubFile {
    private static let dcURI = "http://purl.org/dc/elements/1.1/"
    private static let opfURI = "http://www.idpf.org/2007/opf"

    // MARK: - Lesen

    static func readCoreFields(url: URL) throws -> EbookCoreFields {
        let (document, _, _) = try loadOpf(url: url, accessMode: .read)
        return coreFields(in: document)
    }

    private static func coreFields(in document: XMLDocument) -> EbookCoreFields {
        guard let metadata = firstElement(named: "metadata", in: document.rootElement()) else {
            return EbookCoreFields()
        }

        var fields = EbookCoreFields()
        fields.title = textOfFirst("title", in: metadata)
        fields.authors = elements(named: "creator", in: metadata, namespaceURI: dcURI)
            .filter { isAuthor($0, in: metadata) }
            .map { $0.stringValue ?? "" }
            .filter { !$0.isEmpty }
        fields.description = textOfFirst("description", in: metadata)
        fields.publisher = textOfFirst("publisher", in: metadata)
        fields.language = textOfFirst("language", in: metadata)
        // dc:date kann mehrfach vorkommen (EPUB 2 mit opf:event) — erster Wert,
        // auf das reine Datum gekürzt, falls ein voller Zeitstempel drinsteht.
        fields.date = textOfFirst("date", in: metadata)
        fields.subjects = elements(named: "subject", in: metadata, namespaceURI: dcURI)
            .compactMap { $0.stringValue }
            .filter { !$0.isEmpty }
        fields.isbn = isbnFromIdentifiers(in: metadata)

        // Serie: EPUB 3 belongs-to-collection (mit group-position) vor Calibre-
        // Metas. Nur als Serie klassifizierte Sammlungen zählen — ein Buch kann
        // daneben weiteren Sammlungen (z.B. collection-type="set") angehören.
        let metas = elements(named: "meta", in: metadata)
        if let collection = metas.first(where: { isSeriesCollection($0, in: metadata) }) {
            fields.series = collection.stringValue ?? ""
            if let id = attribute(collection, "id"),
               let position = metas.first(where: {
                   attribute($0, "refines") == "#\(id)" && attribute($0, "property") == "group-position"
               }) {
                fields.seriesIndex = normalizedSeriesIndex(position.stringValue ?? "")
            }
        } else {
            for meta in metas {
                switch attribute(meta, "name") {
                case "calibre:series": fields.series = attribute(meta, "content") ?? ""
                case "calibre:series_index":
                    fields.seriesIndex = normalizedSeriesIndex(attribute(meta, "content") ?? "")
                default: break
                }
            }
        }
        return fields
    }

    /// Cover als Artwork (nil, wenn das EPUB keins deklariert).
    static func readCover(url: URL) throws -> Artwork? {
        let (document, opfPath, archive) = try loadOpf(url: url, accessMode: .read)
        return try cover(in: document, opfPath: opfPath, archive: archive)
    }

    static func readContents(url: URL, includeCover: Bool, validating: Bool = false,
                             betweenReads: () throws -> Void = {}) throws -> EbookContents {
        let (document, opfPath, archive) = try loadOpf(url: url, accessMode: .read)
        if validating { try validate(archive: archive, document: document, opfPath: opfPath) }
        let fields = coreFields(in: document)
        try betweenReads()
        let artwork = includeCover ? try cover(in: document, opfPath: opfPath, archive: archive) : nil
        return EbookContents(fields: fields, cover: artwork)
    }

    static func inspectorMetadata(source: InspectorSource) throws -> (EbookCoreFields, String?, InspectorMember?) {
        try InspectorZip.withArchive(source) { archive in
            let (document, opfPath) = try loadOpf(in: archive, path: source.displayName, forInspection: true)
            let version = document.rootElement().flatMap { attribute($0, "version") }
            let member = coverEntry(in: document, opfPath: opfPath, archive: archive)
                .flatMap { entry in
                    InspectorZip.safePath(entry.path) ? ZipContainer.inspectorImageMember(entry, source: source, id: "cover") : nil
                }
            return (coreFields(in: document), version, member)
        }
    }

    private enum CoverDeclaration {
        case none
        case href(String)
        case broken
    }

    private static func coverEntry(in document: XMLDocument, opfPath: String, archive: Archive) -> Entry? {
        guard case .href(let href) = coverDeclaration(in: document),
              let path = resolve(href, from: opfPath), let entry = archive[path], entry.type == .file else {
            return nil
        }
        return entry
    }

    private static func cover(in document: XMLDocument, opfPath: String,
                              archive: Archive) throws -> Artwork? {
        switch coverDeclaration(in: document) {
        case .none:
            return nil
        case .broken:
            // Deklariertes, aber kaputtes Cover niemals still als "kein Cover" melden:
            // Sonst erzeugt ein Tag-Archiv-Export einen Löschauftrag (`artworks: []`).
            throw TagError.cannotOpen(path: archive.url.path)
        case .href(let href):
            guard let path = resolve(href, from: opfPath),
                  let entry = archive[path], entry.type == .file else {
                throw TagError.cannotOpen(path: archive.url.path)
            }
            let data = try ZipContainer.data(of: entry, in: archive, maximumSize: ZipContainer.artworkSizeLimit)
            let mime = Artwork.sniffMimeType(from: data) ?? ""
            return Artwork(data: data, mimeType: mime, pictureType: "Front Cover")
        }
    }

    // MARK: - Schreiben

    /// Schreibt geänderte Kernfelder in die OPF (nur bei Differenz zu `original`).
    static func writeCoreFields(url: URL, fields: EbookCoreFields, original: EbookCoreFields) throws {
        guard fields != original else { return }
        try mapWriteError(url: url) {
            try AtomicFileRewrite.run(url: url) { temp in
                try mutateContents(url: temp, fields: fields, original: original, coverUpdate: .unchanged)
            } validate: { temp in
                try validateContainer(url: temp)
            }
        }
    }

    private static func updateCoreFields(
        in document: XMLDocument, url: URL, fields: EbookCoreFields, original: EbookCoreFields
    ) throws {
        guard let root = document.rootElement(),
              let metadata = firstElement(named: "metadata", in: root) else {
            throw TagError.cannotOpen(path: url.path)
        }

        // Dublin-Core-Namespace für neu angelegte Elemente; bestehende EPUBs
        // deklarieren "dc" auf <metadata> oder <package>.
        setSingle(metadata, "title", fields.title, fields.title != original.title)
        setSingle(metadata, "description", fields.description, fields.description != original.description)
        setSingle(metadata, "publisher", fields.publisher, fields.publisher != original.publisher)
        setSingle(metadata, "language", fields.language, fields.language != original.language)
        setSingle(metadata, "date", fields.date, fields.date != original.date)

        if fields.authors != original.authors {
            replaceAuthors(metadata, with: fields.authors)
        }
        if fields.subjects != original.subjects {
            setList(metadata, "subject", fields.subjects)
        }
        if fields.isbn != original.isbn {
            writeIsbn(fields.isbn, in: metadata, package: root)
        }
        if fields.series != original.series || fields.seriesIndex != original.seriesIndex {
            writeSeries(fields, in: metadata, isEPUB3: (attribute(root, "version") ?? "2").hasPrefix("3"))
        }
    }

    /// Ersetzt das Cover (bzw. legt eines an, wenn keins deklariert ist).
    static func writeCover(url: URL, data: Data) throws {
        try mapWriteError(url: url) {
            try AtomicFileRewrite.run(url: url) { temp in
                try mutateContents(url: temp, fields: EbookCoreFields(), original: EbookCoreFields(),
                                   coverUpdate: .set(data))
            } validate: { temp in
                try validateContainer(url: temp)
            }
        }
    }

    private static func updateCover(in document: XMLDocument, opfPath: String,
                                    archive: Archive, url: URL, data: Data) throws -> (path: String, opfChanged: Bool) {
        func destination(_ href: String) throws -> String {
            guard let path = resolve(href, from: opfPath) else { throw TagError.cannotOpen(path: url.path) }
            return path
        }
        let mime = Artwork.sniffMimeType(from: data) ?? "image/jpeg"

        if let href = coverHref(in: document) {
            // Vorhandenes Cover: Bytes ersetzen, Manifest-media-type aktualisieren
            // (Pfad/Endung bleiben — Reader richten sich nach dem media-type).
            let coverPath = try destination(href)
            if let item = manifestItems(in: document).first(where: { attribute($0, "href") == href }),
               attribute(item, "media-type") != mime {
                setAttribute(item, "media-type", mime)
                return (coverPath, true)
            }
            return (coverPath, false)
        }

        // Kein Cover deklariert: Datei neben die OPF legen und in Manifest +
        // den zur Paketversion passenden Cover-Konventionen eintragen.
        guard let root = document.rootElement(),
              let metadata = firstElement(named: "metadata", in: root),
              let manifest = firstElement(named: "manifest", in: root) else {
            throw TagError.cannotOpen(path: url.path)
        }
        // Endung passend zum erkannten Format — Reader richten sich zwar nach
        // dem media-type, eine falsche Endung wäre aber unnötig irreführend.
        let ext: String
        switch mime {
        case "image/png": ext = "png"
        case "image/gif": ext = "gif"
        case "image/webp": ext = "webp"
        default: ext = "jpg"
        }
        let items = manifestItems(in: document)
        // XML-IDs gelten im gesamten OPF-Dokument. Auch dc:creator,
        // dc:identifier oder ein anderer Knoten außerhalb des Manifests kann
        // den bevorzugten Namen bereits belegen.
        let usedIDs = allIds(in: document)
        let usedHrefs = Set(items.compactMap { attribute($0, "href") })
        var suffix = 1
        var id = "cover-tagx"
        var href = "cover-tagx.\(ext)"
        var coverPath = try destination(href)
        while usedIDs.contains(id) || usedHrefs.contains(href) || archive[coverPath] != nil {
            suffix += 1
            id = "cover-tagx-\(suffix)"
            href = "cover-tagx-\(suffix).\(ext)"
            coverPath = try destination(href)
        }

        let item = opfElement("item", in: manifest)
        setAttribute(item, "id", id)
        setAttribute(item, "href", href)
        setAttribute(item, "media-type", mime)
        if (attribute(root, "version") ?? "2").hasPrefix("3") {
            setAttribute(item, "properties", "cover-image")
        }
        manifest.addChild(item)

        let meta = opfElement("meta", in: metadata)
        setAttribute(meta, "name", "cover")
        setAttribute(meta, "content", id)
        metadata.addChild(meta)

        return (coverPath, true)
    }

    /// Entfernt die EPUB-2- und EPUB-3-Deklarationen eines Covers. Die
    /// Bildressource bleibt bewusst im Container: Sie könnte auch im Inhalt
    /// verlinkt sein; ein blindes Löschen würde das Buch beschädigen.
    static func removeCover(url: URL) throws {
        try mapWriteError(url: url) {
            try AtomicFileRewrite.run(url: url) { temp in
                try mutateContents(url: temp, fields: EbookCoreFields(), original: EbookCoreFields(),
                                   coverUpdate: .remove)
            } validate: { temp in
                try validateContainer(url: temp)
            }
        }
    }

    private static func removeCover(in document: XMLDocument, url: URL) throws {
        guard let root = document.rootElement(),
              let metadata = firstElement(named: "metadata", in: root) else {
            throw TagError.cannotOpen(path: url.path)
        }

        // EPUB 2: <meta name="cover" content="manifest-id">.
        elements(named: "meta", in: metadata)
            .filter { attribute($0, "name") == "cover" }
            .forEach { $0.detach() }

        // EPUB 3: Das Token kann neben weiteren Eigenschaften stehen.
        for item in manifestItems(in: document) {
            let properties = (attribute(item, "properties") ?? "")
                .split(separator: " ").map(String.init)
            guard properties.contains("cover-image") else { continue }
            let remaining = properties.filter { $0 != "cover-image" }
            if remaining.isEmpty {
                XMLTools.removeAttribute(item, "properties")
            } else {
                setAttribute(item, "properties", remaining.joined(separator: " "))
            }
        }
    }

    /// Ändert Kernfelder und Cover DIREKT in der übergebenen Datei — ohne
    /// eigene Kopie und ohne eigenen atomaren Austausch.
    ///
    /// Gedacht für `EbookTool.write`, das bereits auf einer Geschwisterkopie
    /// arbeitet: Über `writeCoreFields`/`writeCover` entstünde dort eine ZWEITE
    /// Vollkopie (doppelter Platzbedarf auf Datenträgern ohne Klonen), und ein
    /// Platzmangel nennte den versteckten Temp-Pfad statt der gewählten Datei.
    /// Für Einzelaufrufe bleiben die atomaren Wege oben zuständig.
    private static func prepareReplacements(
        in document: XMLDocument,
        opfPath: String,
        archive: Archive,
        url: URL,
        fields: EbookCoreFields,
        original: EbookCoreFields,
        coverUpdate: EbookCoverUpdate
    ) throws -> [String: Data] {
        var replacements: [String: Data] = [:]
        var opfChanged = fields != original
        if fields != original {
            try updateCoreFields(in: document, url: url, fields: fields, original: original)
        }
        switch coverUpdate {
        case .unchanged:
            guard fields != original else { return [:] }
        case .set(let data):
            let (path, coverDeclarationChanged) = try updateCover(
                in: document, opfPath: opfPath, archive: archive, url: url, data: data)
            guard path != opfPath, path != "mimetype", path != "META-INF/container.xml" else {
                throw TagError.saveFailed(path: url.path)
            }
            replacements[path] = data
            opfChanged = opfChanged || coverDeclarationChanged
        case .remove:
            try removeCover(in: document, url: url)
            opfChanged = true
        }
        if opfChanged { replacements[opfPath] = document.xmlData(options: .nodePrettyPrint) }
        return replacements
    }

    static func mutateContents(url: URL, fields: EbookCoreFields,
                               original: EbookCoreFields,
                               coverUpdate: EbookCoverUpdate) throws {
        #if os(Windows)
        // ZIPFoundation.Archive.remove ersetzt das Archiv bei offenem FILE*-Handle,
        // was unter Windows an Dateisperren scheitert. Stattdessen erst lesen,
        // Handle schließen und sauber über ZipContainer.rewrite neu aufbauen.
        let replacements: [String: Data] = try {
            let (document, opfPath, archive) = try loadOpf(url: url, accessMode: .read)
            return try prepareReplacements(
                in: document, opfPath: opfPath, archive: archive, url: url,
                fields: fields, original: original, coverUpdate: coverUpdate)
        }()
        guard !replacements.isEmpty else { return }
        try ZipContainer.rewrite(url: url, replacing: replacements)
        #else
        let (document, opfPath, archive) = try loadOpf(url: url, accessMode: .update)
        let replacements = try prepareReplacements(
            in: document, opfPath: opfPath, archive: archive, url: url,
            fields: fields, original: original, coverUpdate: coverUpdate)
        guard !replacements.isEmpty else { return }
        // ZIPFoundation kopiert bei remove die unveränderten komprimierten
        // Einträge. Ein kompletter Neuaufbau würde alle Buchinhalte erneut
        // komprimieren und war im Vergleich deutlich langsamer. Alle Feld-
        // und Coverdeklarationen landen deshalb in genau einem OPF-Ersatz.
        for path in replacements.keys.sorted() {
            try replaceEntry(path: path, data: replacements[path]!, in: archive)
        }
        #endif
    }

    // MARK: - Container/OPF

    /// Die im OPF deklarierte EPUB-Version ("2.0", "3.0", …). `nil`, wenn die
    /// Datei nicht lesbar ist oder keine Version nennt.
    ///
    /// Wird gebraucht, um versionsabhängige Coverformate zu entscheiden: WebP
    /// gehört seit EPUB 3.3 zu den Kern-Bildformaten. Das Versionsattribut
    /// bleibt für alle EPUB-3-Revisionen `3.0`; es trennt hier EPUB 2 von der
    /// aktuellen EPUB-3-Fassung.
    public static func packageVersion(url: URL) -> String? {
        guard let (document, _, _) = try? loadOpf(url: url, accessMode: .read),
              let root = document.rootElement() else { return nil }
        return attribute(root, "version")?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Öffnet das Archiv, findet die OPF über META-INF/container.xml und
    /// liefert das geparste XML samt Pfad und Archiv zurück.
    private static func loadOpf(url: URL, accessMode: Archive.AccessMode) throws -> (XMLDocument, String, Archive) {
        let archive: Archive
        do {
            archive = try Archive(url: url, accessMode: accessMode)
        } catch {
            // Ein Read-Open scheitert beim Lesen, ein Update-Open dagegen beim
            // Schreiben (z.B. 0444 oder ein schreibgeschütztes Volume).
            switch accessMode {
            case .read: throw TagError.cannotOpen(path: url.path)
            case .update, .create: throw TagError.saveFailed(path: url.path)
            }
        }
        let (document, opfPath) = try loadOpf(in: archive, path: url.path)
        return (document, opfPath, archive)
    }

    static func loadOpf(in archive: Archive, path: String, forInspection: Bool = false) throws -> (XMLDocument, String) {
        guard let containerEntry = archive["META-INF/container.xml"],
              !forInspection || containerEntry.type == .file else {
            throw TagError.cannotOpen(path: path)
        }
        let containerData = try ZipContainer.data(of: containerEntry, in: archive)
        let container = try XMLTools.document(from: containerData, path: path)
        guard let rootfile = descendants(named: "rootfile", in: container.rootElement()).first,
              let opfPath = attribute(rootfile, "full-path"),
              let opfEntry = archive[opfPath],
              !forInspection || (InspectorZip.safePath(opfPath) && opfEntry.type == .file) else {
            throw TagError.cannotOpen(path: path)
        }
        let opfData = try ZipContainer.data(of: opfEntry, in: archive)
        return (try XMLTools.document(from: opfData, path: path), opfPath)
    }

    /// Prüft die EPUB-Invarianten der vollständig geschriebenen Temp-Datei,
    /// bevor sie das Original atomar ersetzt. Auch `EbookTool.write` prüft
    /// damit seine Geschwisterkopie, seit dort kein verschachtelter
    /// EPUB-Austausch mehr läuft.
    static func validateContainer(url: URL) throws {
        let (document, opfPath, archive) = try loadOpf(url: url, accessMode: .read)
        try validate(archive: archive, document: document, opfPath: opfPath)
    }

    private static func validate(archive: Archive, document: XMLDocument, opfPath: String) throws {
        guard let first = archive.first(where: { _ in true }),
              first.path == "mimetype", !first.isCompressed else {
            throw TagError.cannotOpen(path: archive.url.path)
        }
        let mimetype = try ZipContainer.data(of: first, in: archive)
        guard String(decoding: mimetype, as: UTF8.self) == "application/epub+zip" else {
            throw TagError.cannotOpen(path: archive.url.path)
        }
        switch coverDeclaration(in: document) {
        case .none:
            break
        case .broken:
            throw TagError.cannotOpen(path: archive.url.path)
        case .href(let href):
            guard let path = resolve(href, from: opfPath), archive[path] != nil else {
                throw TagError.cannotOpen(path: archive.url.path)
            }
        }
    }

    /// ZIPFoundation kann beim Umschreiben unterschiedliche Detailfehler
    /// liefern. Nach außen ist jeder davon ein einheitlicher Speicherversuch.
    /// Ausnahme: Platzmangel bleibt als `notEnoughSpace` sichtbar — CLI und
    /// App melden ihn gezielt; er trägt außerdem bereits den Originalpfad.
    /// Andere typisierte Fehler (z.B. `cannotOpen` aus der Temp-Prüfung)
    /// werden weiter vereinheitlicht, weil sie den Pfad der versteckten
    /// Geschwisterkopie nennen würden.
    private static func mapWriteError(url: URL, _ body: () throws -> Void) throws {
        do {
            try body()
        } catch let error as TagError {
            if case .notEnoughSpace = error { throw error }
            throw TagError.saveFailed(path: url.path)
        } catch {
            throw TagError.saveFailed(path: url.path)
        }
    }

    /// Cover-Deklaration aus dem Manifest: EPUB 3 `properties="cover-image"`,
    /// sonst EPUB 2 `<meta name="cover" content="<item-id>">`. Unterscheidet
    /// fehlende Deklaration (`.none`) von einer fehlerhaften Deklaration (`.broken`).
    private static func coverDeclaration(in document: XMLDocument) -> CoverDeclaration {
        let items = manifestItems(in: document)
        if let item = items.first(where: {
            (attribute($0, "properties") ?? "").split(separator: " ").contains("cover-image")
        }) {
            guard let href = attribute(item, "href"), !href.isEmpty else { return .broken }
            return .href(href)
        }
        guard let root = document.rootElement(),
              let metadata = firstElement(named: "metadata", in: root),
              let meta = elements(named: "meta", in: metadata)
                  .first(where: { attribute($0, "name") == "cover" }) else { return .none }
        guard let coverId = attribute(meta, "content"), !coverId.isEmpty,
              let item = items.first(where: { attribute($0, "id") == coverId }),
              let href = attribute(item, "href"), !href.isEmpty else {
            return .broken
        }
        return .href(href)
    }

    /// Cover-href aus dem Manifest (nur auflösbare Href-Werte).
    private static func coverHref(in document: XMLDocument) -> String? {
        if case .href(let href) = coverDeclaration(in: document) { return href }
        return nil
    }

    private static func manifestItems(in document: XMLDocument) -> [XMLElement] {
        guard let root = document.rootElement(),
              let manifest = firstElement(named: "manifest", in: root) else { return [] }
        return elements(named: "item", in: manifest)
    }

    /// Relative EPUB-Verweise dürfen das Archiv auch nach der URL-Dekodierung nicht verlassen.
    /// URL-Schemata (`http:`, `file:`, …) und Laufwerkspräfixe (`C:`) werden abgewiesen,
    /// während Prozent-kodierte Doppelpunkte in späteren Pfadsegmenten (z. B. `Images/cover%3Afront.jpg`)
    /// gültig bleiben. `InspectorZip.safePath` sperrt zusätzlich Doppelpunkte im ersten Archivsegment.
    static func resolve(_ href: String, from base: String) -> String? {
        let rawPath = href.prefix { $0 != "#" && $0 != "?" }
        guard !rawPath.isEmpty else { return nil }
        // Schema vor dem ersten "/" im un-dekodierten href ablehnen (z. B. "http:...", "data:...").
        let rawFirstSegment = rawPath.prefix { $0 != "/" }
        guard !rawFirstSegment.contains(":") else { return nil }
        guard let decoded = String(rawPath).removingPercentEncoding,
              !decoded.hasPrefix("/"), !decoded.contains("\\"),
              decoded.utf8.count <= 1024 else { return nil }
        // Schema- oder Laufwerkspräfix im ersten Pfadsegment nach Dekodierung
        // (z. B. "file%3Abild", "C%3A/...") ablehnen; kodierte Doppelpunkte in
        // späteren Pfadsegmenten (z. B. "Images/cover%3Afront.jpg") bleiben erlaubt.
        let decodedFirstSegment = decoded.prefix { $0 != "/" }
        guard !decodedFirstSegment.contains(":") else { return nil }
        var parts = Array(base.split(separator: "/").dropLast())
        for part in decoded.split(separator: "/") where part != "." {
            if part == ".." {
                guard parts.popLast() != nil else { return nil }
            } else { parts.append(part) }
        }
        let result = parts.joined(separator: "/")
        return InspectorZip.safePath(result) ? result : nil
    }

    private static func replaceEntry(path: String, data: Data, in archive: Archive) throws {
        if let existing = archive[path] { try archive.remove(existing) }
        try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count),
                             compressionMethod: .deflate) { position, size in
            data.subdata(in: Int(position)..<(Int(position) + size))
        }
    }

    // MARK: - Metadaten-Helfer

    private static func isbnFromIdentifiers(in metadata: XMLElement) -> String {
        for identifier in elements(named: "identifier", in: metadata, namespaceURI: dcURI) {
            let value = (identifier.stringValue ?? "").trimmingCharacters(in: .whitespaces)
            if attribute(identifier, "scheme")?.uppercased() == "ISBN" {
                return value
            }
            if value.lowercased().hasPrefix("urn:isbn:") {
                return String(value.dropFirst("urn:isbn:".count))
            }
            if value.lowercased().hasPrefix("isbn:") {
                return String(value.dropFirst("isbn:".count))
            }
        }
        return ""
    }

    /// `package` ist das Wurzelelement der OPF. Sein Attribut
    /// `unique-identifier` nennt die id des Identifiers, der das Buch
    /// eindeutig macht — sehr oft ist das genau der ISBN-Knoten. Ein OPF, in
    /// dem dieser Verweis ins Leere zeigt, ist kein gültiges EPUB mehr.
    private static func writeIsbn(_ isbn: String, in metadata: XMLElement, package: XMLElement) {
        let packageId = attribute(package, "unique-identifier")
        // Bestehende ISBN-Identifier entfernen (andere Identifier wie die
        // Paket-UUID bleiben unangetastet), dann ggf. neu anlegen.
        var removedIds: [String] = []
        var packageIdentifierWasIsbn = false
        for identifier in elements(named: "identifier", in: metadata, namespaceURI: dcURI) {
            let value = (identifier.stringValue ?? "").lowercased()
            guard attribute(identifier, "scheme")?.uppercased() == "ISBN"
                || value.hasPrefix("urn:isbn:") || value.hasPrefix("isbn:") else { continue }
            if let id = attribute(identifier, "id") {
                if id == packageId { packageIdentifierWasIsbn = true } else { removedIds.append(id) }
            }
            identifier.detach()
        }
        // Verfeinerungen (z.B. identifier-type) eines entfernten Identifiers
        // zeigten sonst auf einen nicht mehr vorhandenen Knoten.
        detachRefinements(of: removedIds, in: metadata)

        if !isbn.isEmpty {
            let element = dcElement("identifier", value: "urn:isbn:\(isbn)", in: metadata)
            // War die alte ISBN der Paket-Identifier, übernimmt die neue seine
            // id: Der Paketverweis und vorhandene refines ("identifier-type:
            // ISBN") bleiben damit richtig.
            if packageIdentifierWasIsbn, let packageId {
                setAttribute(element, "id", packageId)
            }
            metadata.addChild(element)
            return
        }

        guard packageIdentifierWasIsbn, let packageId else { return }
        // ISBN gelöscht, obwohl sie das Buch identifizierte: Der Verweis
        // braucht ein Ziel. Eine neutrale UUID unter derselben id erhält die
        // Gültigkeit; die alte identifier-type-Verfeinerung beschrieb die ISBN
        // und passt nicht mehr.
        detachRefinements(of: [packageId], in: metadata)
        let replacement = dcElement(
            "identifier", value: "urn:uuid:\(UUID().uuidString.lowercased())", in: metadata)
        setAttribute(replacement, "id", packageId)
        metadata.addChild(replacement)
    }

    private static func writeSeries(_ fields: EbookCoreFields, in metadata: XMLElement, isEPUB3: Bool) {
        // Nur die bisherigen SERIEN-Angaben entfernen (beide Konventionen).
        // Andere Sammlungen des Buchs (z.B. collection-type="set") sind
        // eigenständige Metadaten und bleiben samt Verfeinerungen erhalten.
        var refinedIds: [String] = []
        for meta in elements(named: "meta", in: metadata) {
            let name = attribute(meta, "name")
            if name == "calibre:series" || name == "calibre:series_index" {
                meta.detach()
            } else if isSeriesCollection(meta, in: metadata) {
                if let id = attribute(meta, "id") { refinedIds.append(id) }
                meta.detach()
            }
        }
        detachRefinements(of: refinedIds, in: metadata)
        if fields.series.isEmpty {
            // Ein Index ohne Serie hat nur in Calibres Meta-Konvention einen
            // Speicherort (`calibre:series_index` ohne `calibre:series`) —
            // genau der Zustand, den fremde EPUBs tragen können und den ein
            // Archiv-Restore deshalb wieder herstellen können muss. Die
            // EPUB-3-Form (group-position) braucht dagegen eine Sammlung als
            // Anker und entfällt hier.
            if !fields.seriesIndex.isEmpty {
                let calibreIndex = opfElement("meta", in: metadata)
                setAttribute(calibreIndex, "name", "calibre:series_index")
                setAttribute(calibreIndex, "content", fields.seriesIndex)
                metadata.addChild(calibreIndex)
            }
            return
        }

        // EPUB 2 erlaubt hier nur name/content; property/refines sind EPUB 3.
        // Die id muss im GESAMTEN OPF-Dokument eindeutig sein, nicht nur unter
        // den <meta>-Elementen: Auch dc:creator, dc:identifier oder ein
        // Manifest-Eintrag kann "series-tagx" schon tragen. Eine doppelte
        // XML-ID machte die neuen refines-Verweise mehrdeutig.
        if isEPUB3 {
            let scope: XMLNode = metadata.rootDocument ?? metadata
            let usedIds = allIds(in: scope)
            var seriesId = "series-tagx"
            var suffix = 2
            while usedIds.contains(seriesId) {
                seriesId = "series-tagx-\(suffix)"
                suffix += 1
            }
            let collection = opfElement("meta", in: metadata)
            setAttribute(collection, "property", "belongs-to-collection")
            setAttribute(collection, "id", seriesId)
            collection.stringValue = fields.series
            metadata.addChild(collection)
            // Der explizite Sammlungstyp macht die eigene Serie beim Wiederlesen
            // (auch durch andere Programme) eindeutig als Serie erkennbar.
            let collectionType = opfElement("meta", in: metadata)
            setAttribute(collectionType, "refines", "#\(seriesId)")
            setAttribute(collectionType, "property", "collection-type")
            collectionType.stringValue = "series"
            metadata.addChild(collectionType)
            if !fields.seriesIndex.isEmpty {
                let position = opfElement("meta", in: metadata)
                setAttribute(position, "refines", "#\(seriesId)")
                setAttribute(position, "property", "group-position")
                position.stringValue = fields.seriesIndex
                metadata.addChild(position)
            }
        }
        let calibreSeries = opfElement("meta", in: metadata)
        setAttribute(calibreSeries, "name", "calibre:series")
        setAttribute(calibreSeries, "content", fields.series)
        metadata.addChild(calibreSeries)
        if !fields.seriesIndex.isEmpty {
            let calibreIndex = opfElement("meta", in: metadata)
            setAttribute(calibreIndex, "name", "calibre:series_index")
            setAttribute(calibreIndex, "content", fields.seriesIndex)
            metadata.addChild(calibreIndex)
        }
    }

    /// Ist dieses `meta` eine als Serie zu behandelnde Sammlung? Eine
    /// `belongs-to-collection` zählt als Serie, wenn ihre `collection-type`-
    /// Verfeinerung "series" lautet ODER ganz fehlt (verbreitete Praxis, auch
    /// unser eigenes Format vor dieser Ergänzung). Andere Typen ("set" …)
    /// sind eigenständige Sammlungen.
    private static func isSeriesCollection(_ meta: XMLElement, in metadata: XMLElement) -> Bool {
        guard attribute(meta, "property") == "belongs-to-collection" else { return false }
        guard let id = attribute(meta, "id"),
              let type = elements(named: "meta", in: metadata).first(where: {
                  attribute($0, "refines") == "#\(id)"
                      && attribute($0, "property") == "collection-type"
              })?.stringValue
        else { return true }
        return type == "series"
    }

    /// Rolle eines Creators: EPUB 2 als Inline-Attribut (`opf:role`), EPUB 3
    /// als Verfeinerung (`<meta refines="#id" property="role">`).
    private static func creatorRole(_ creator: XMLElement, in metadata: XMLElement) -> String? {
        if let role = attribute(creator, "role") { return role }
        guard let id = attribute(creator, "id") else { return nil }
        return elements(named: "meta", in: metadata).first(where: {
            attribute($0, "refines") == "#\(id)" && attribute($0, "property") == "role"
        })?.stringValue
    }

    /// Ohne Rolle gilt ein Creator als Autor; sonst zählt nur "aut".
    /// Editoren, Übersetzer usw. sind eigenständige Metadaten.
    private static func isAuthor(_ creator: XMLElement, in metadata: XMLElement) -> Bool {
        let role = creatorRole(creator, in: metadata)
        return role == nil || role == "aut"
    }

    /// Ersetzt ausschließlich die als Autoren klassifizierten Creator.
    /// Creator mit anderer Rolle bleiben samt ihrer Verfeinerungen erhalten —
    /// eine reine Autorenänderung darf keine fremden Mitwirkenden löschen.
    private static func replaceAuthors(_ metadata: XMLElement, with authors: [String]) {
        var removedIds: [String] = []
        for creator in elements(named: "creator", in: metadata, namespaceURI: dcURI)
        where isAuthor(creator, in: metadata) {
            if let id = attribute(creator, "id") { removedIds.append(id) }
            creator.detach()
        }
        detachRefinements(of: removedIds, in: metadata)
        for value in authors where !value.isEmpty {
            metadata.addChild(dcElement("creator", value: value, in: metadata))
        }
    }

    /// Entfernt alle Verfeinerungen (`refines="#id"`), deren Bezugselement
    /// gerade entfernt wurde — sonst blieben verwaiste Metas zurück.
    private static func detachRefinements(of ids: [String], in metadata: XMLElement) {
        guard !ids.isEmpty else { return }
        for meta in elements(named: "meta", in: metadata) {
            if let refines = attribute(meta, "refines"),
               ids.contains(String(refines.dropFirst())) {
                meta.detach()
            }
        }
    }

    /// Setzt ein einwertiges dc-Element (leerer Wert entfernt es).
    private static func setSingle(_ metadata: XMLElement, _ name: String, _ value: String, _ changed: Bool) {
        guard changed else { return }
        let existing = elements(named: name, in: metadata, namespaceURI: dcURI)
        if value.isEmpty {
            detachRefinements(of: existing.compactMap { attribute($0, "id") }, in: metadata)
            existing.forEach { $0.detach() }
            return
        }
        if let first = existing.first {
            first.stringValue = value
        } else {
            metadata.addChild(dcElement(name, value: value, in: metadata))
        }
    }

    /// Ersetzt alle Werte eines mehrwertigen dc-Elements (creator/subject).
    private static func setList(_ metadata: XMLElement, _ name: String, _ values: [String]) {
        let existing = elements(named: name, in: metadata, namespaceURI: dcURI)
        // Verfeinerungen der ersetzten Werte dürfen nicht als Verweise auf
        // nicht mehr vorhandene XML-IDs stehen bleiben.
        detachRefinements(of: existing.compactMap { attribute($0, "id") }, in: metadata)
        existing.forEach { $0.detach() }
        for value in values where !value.isEmpty {
            metadata.addChild(dcElement(name, value: value, in: metadata))
        }
    }

    private static func opfElement(_ name: String, in parent: XMLElement) -> XMLElement {
        if parent.resolveNamespace(forName: name)?.stringValue == opfURI {
            return XMLElement(name: name)
        }
        let prefix = XMLTools.prefix(for: opfURI, preferred: "opf", in: parent)
        return XMLElement(name: "\(prefix):\(name)")
    }

    /// Neues Dublin-Core-Element mit dem im Dokument üblichen Präfix ("dc").
    private static func dcElement(_ name: String, value: String, in metadata: XMLElement) -> XMLElement {
        let prefix = XMLTools.prefix(for: dcURI, preferred: "dc", in: metadata)
        let element = XMLElement(name: "\(prefix):\(name)")
        element.stringValue = value
        return element
    }

    /// Gemeinsame Calibre-Konvention, siehe EbookTool.
    private static func normalizedSeriesIndex(_ raw: String) -> String {
        EbookTool.normalizedSeriesIndex(raw)
    }

    // MARK: - XML-Helfer (URI statt Dokumentpräfix)

    /// Lokaler Name ohne Präfix ("dc:title" → "title").
    private static func localName(_ node: XMLNode) -> String {
        guard let name = node.name else { return "" }
        return name.split(separator: ":").last.map(String.init) ?? name
    }

    private static func elements(named name: String, in parent: XMLElement, namespaceURI: String = opfURI) -> [XMLElement] {
        XMLTools.elements(named: name, in: parent, namespaceURI: namespaceURI)
    }

    private static func firstElement(named name: String, in parent: XMLElement?) -> XMLElement? {
        guard let parent else { return nil }
        return elements(named: name, in: parent).first
    }

    /// Text des ersten Elements mit diesem lokalen Namen ("" wenn keins).
    private static func textOfFirst(_ name: String, in parent: XMLElement) -> String {
        elements(named: name, in: parent, namespaceURI: dcURI).first?.stringValue?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    /// Rekursive Suche (für container.xml, wo die Tiefe egal ist).
    private static func descendants(named name: String, in parent: XMLElement?) -> [XMLElement] {
        guard let parent else { return [] }
        var result: [XMLElement] = []
        for child in (parent.children ?? []).compactMap({ $0 as? XMLElement }) {
            if localName(child) == name && XMLTools.namespace(of: child) == "urn:oasis:names:tc:opendocument:xmlns:container" { result.append(child) }
            result.append(contentsOf: descendants(named: name, in: child))
        }
        return result
    }

    /// Alle `id`-Attribute unterhalb (und einschließlich) `node`. Eine neu
    /// vergebene XML-ID muss gegen ALLE bestehenden eindeutig sein, nicht nur
    /// gegen die der direkten Geschwister.
    private static func allIds(in node: XMLNode) -> Set<String> {
        var result: Set<String> = []
        if let element = node as? XMLElement, let id = attribute(element, "id") {
            result.insert(id)
        }
        for child in (node.children ?? []) {
            result.formUnion(allIds(in: child))
        }
        return result
    }

    /// EPUB 2 qualifiziert role/scheme mit OPF; die übrigen Attribute sind namespacefrei.
    private static func attribute(_ element: XMLElement, _ name: String) -> String? {
        let uri = ["role", "scheme"].contains(name) ? opfURI : ""
        return XMLTools.attribute(element, name, namespaceURI: uri)
    }

    private static func setAttribute(_ element: XMLElement, _ name: String, _ value: String) {
        XMLTools.setAttribute(element, name, value)
    }
}
