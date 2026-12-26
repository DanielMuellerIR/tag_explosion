// E-Book-/Dokument-Metadaten (Umfang wie Calibres Metadaten-Dialog).
// Hybrid-Backend, je nach Format:
// - EPUB: nativ im Core (ZIP + OPF-XML, siehe EpubFile) — keine externen Tools.
// - PDF: über exiftool (Info-Dict + XMP), lesen UND schreiben.
// - mobi/azw3/fb2: NUR falls Calibre installiert ist, über dessen CLI
//   `ebook-meta` (GPL — ausschließlich als externes Programm aufgerufen,
//   gleiche Lizenz-Trennung wie mediainfo/exiftool).
import Foundation

/// Editierbare Kernfelder eines E-Books/Dokuments.
public struct EbookCoreFields: Sendable, Codable, Equatable {
    public var title: String
    /// Autor(en), mehrwertig.
    public var authors: [String]
    public var series: String
    /// Serienindex als String ("1", "2.5" …); leer = keiner.
    public var seriesIndex: String
    /// Klappentext/Beschreibung (kann HTML enthalten).
    public var description: String
    public var isbn: String
    public var publisher: String
    /// Sprachcode, z.B. "de" oder "deu".
    public var language: String
    /// Veröffentlichungsdatum, ISO 8601 (Datum reicht).
    public var date: String
    /// Schlagwörter, mehrwertig.
    public var subjects: [String]

    public init(title: String = "", authors: [String] = [], series: String = "",
                seriesIndex: String = "", description: String = "", isbn: String = "",
                publisher: String = "", language: String = "", date: String = "",
                subjects: [String] = []) {
        self.title = title
        self.authors = authors
        self.series = series
        self.seriesIndex = seriesIndex
        self.description = description
        self.isbn = isbn
        self.publisher = publisher
        self.language = language
        self.date = date
        self.subjects = subjects
    }
}

/// Cover-Anteil eines kombinierten E-Book-Schreibvorgangs.
public enum EbookCoverUpdate: Sendable {
    case unchanged
    case set(Data)
    case remove
}

/// Zusammengehöriger Inhalt eines E-Book-Schnappschusses. Wenn `includeCover`
/// beim Lesen false war, bleibt `cover` ebenfalls nil; der Aufrufer kennt diese
/// bewusste Auslassung aus seiner Option.
public struct EbookContents: Sendable, Equatable {
    public let fields: EbookCoreFields
    public let cover: Artwork?

    public init(fields: EbookCoreFields, cover: Artwork?) {
        self.fields = fields
        self.cover = cover
    }
}

public enum EbookTool {

    /// Backend je Dateiendung.
    public enum Backend: Sendable {
        case epub      // nativ
        case pdf       // exiftool
        case calibre   // ebook-meta (mobi/azw3/fb2)
    }

    /// Endungen, die immer unterstützt werden.
    public static let builtinExtensions: Set<String> = ["epub", "pdf"]
    /// Endungen, die zusätzlich Calibres `ebook-meta` benötigen.
    public static let calibreExtensions: Set<String> = ["mobi", "azw3", "fb2"]

    public static func backend(for url: URL) -> Backend? {
        backend(forExtension: url.pathExtension.lowercased())
    }

    private static func backend(forExtension ext: String) -> Backend? {
        switch ext {
        case "epub": return .epub
        case "pdf": return .pdf
        case let ext where calibreExtensions.contains(ext): return .calibre
        default: return nil
        }
    }

    // MARK: - Calibre auffinden

    public static let calibreCandidates: [String] = {
        #if os(Windows)
        return ExternalToolRunner.windowsToolCandidates("ebook-meta", extra: [
            #"C:\Program Files\Calibre2\ebook-meta.exe"#,
            #"C:\Program Files (x86)\Calibre2\ebook-meta.exe"#,
        ])
        #else
        return [
            "ebook-meta",
            "/opt/homebrew/bin/ebook-meta",
            "/usr/local/bin/ebook-meta",
            "/usr/bin/ebook-meta",
            "/Applications/calibre.app/Contents/MacOS/ebook-meta",
        ]
        #endif
    }()

    /// Einmal pro Prozess gesucht — eine Calibre-Installation ändert sich zur
    /// Laufzeit nicht, und der Pfad-Scan liefe sonst bei jeder Datei-Operation.
    private static let calibreLocation: String? =
        try? ExternalToolRunner.locateTool(candidates: calibreCandidates, name: "ebook-meta")

    public static func locateCalibre() throws -> String {
        guard let calibreLocation else { throw TagError.toolNotFound(name: "ebook-meta (Calibre)") }
        return calibreLocation
    }

    /// Ist Calibre da? (Entscheidet, ob mobi/azw3/fb2 angeboten werden.)
    public static var calibreAvailable: Bool {
        calibreLocation != nil
    }

    // MARK: - Lesen/Schreiben (Dispatcher)

    public static func readCoreFields(url: URL) throws -> EbookCoreFields {
        switch backend(for: url) {
        case .epub: return try EpubFile.readCoreFields(url: url)
        case .pdf: return try readPdf(url: url)
        case .calibre: return try readCalibreContents(url: url, includeCover: false).fields
        case nil: throw TagError.cannotOpen(path: url.path)
        }
    }

    /// Felder und optional Cover unter einem gemeinsamen Dateistempel lesen.
    /// Zwei Backend-Aufrufe dürfen nie Werte aus zwei verschiedenen Fassungen
    /// derselben Datei zu einem scheinbaren Zustand verbinden.
    public static func readSnapshot(
        url: URL,
        includeCover: Bool,
        expecting stamp: FileStamp? = nil,
        format: DetectedFormat? = nil
    ) throws -> FileSnapshot<EbookContents> {
        try readSnapshot(
            url: url, includeCover: includeCover, expecting: stamp, format: format, betweenReads: {})
    }

    /// Testbarer Kern: `betweenReads` liegt absichtlich zwischen Feldern und
    /// Cover, damit genau der frühere Mischzustand reproduzierbar ist.
    static func readSnapshot(
        url: URL,
        includeCover: Bool,
        expecting stamp: FileStamp? = nil,
        format: DetectedFormat? = nil,
        betweenReads: () throws -> Void
    ) throws -> FileSnapshot<EbookContents> {
        try LocalFile.requireReadable(url)
        let ext = format?.subformat ?? url.pathExtension.lowercased()
        return try FileSnapshot.capture(at: url, expecting: stamp) {
            switch backend(forExtension: ext) {
            case .epub:
                return try EpubFile.readContents(url: url, includeCover: includeCover, betweenReads: betweenReads)
            case .calibre:
                let detectedExtension = format?.detectionSource == .contentSniff ? ext : nil
                return try readCalibreContents(url: url, includeCover: includeCover, detectedExtension: detectedExtension,
                                              betweenReads: betweenReads)
            case .pdf:
                let fields = try readPdf(url: url)
                try betweenReads()
                return EbookContents(fields: fields, cover: nil)
            case nil: throw TagError.cannotOpen(path: url.path)
            }
        }
    }

    /// Schreibt nur die Unterschiede zu `original`; leerer Wert löscht.
    ///
    /// Bewusst nicht public: Der Calibre-Zweig verändert die übergebene Datei
    /// direkt, ohne Backup und atomaren Austausch. Von außen führt jeder
    /// Schreibweg über `write(url:fields:original:coverUpdate:)`, das diesen
    /// Mutator nur auf der Geschwisterkopie aufruft.
    static func writeCoreFields(
        url: URL, fields: EbookCoreFields, original: EbookCoreFields
    ) throws {
        try requireStorableSeries(fields, original: original, url: url)
        guard fields != original else { return }
        switch backend(for: url) {
        case .epub: try EpubFile.writeCoreFields(url: url, fields: fields, original: original)
        case .pdf: try writePdf(url: url, fields: fields, original: original)
        case .calibre: try writeCalibre(url: url, fields: fields, original: original)
        case nil: throw TagError.cannotOpen(path: url.path)
        }
    }

    /// Schreibt Kernfelder und Cover als eine Transaktion pro Datei. Schlägt
    /// ein späterer Backend-Schritt fehl, bleibt das Original unverändert.
    ///
    /// `expecting` (optional): Stempel des gelesenen Standes; bei Abweichung
    /// unmittelbar vor dem Austausch bricht das Schreiben ab
    /// (`fileChangedOnDisk`), statt eine fremde Änderung zu überschreiben.
    public static func write(
        url: URL,
        fields: EbookCoreFields,
        original: EbookCoreFields,
        coverUpdate: EbookCoverUpdate,
        expecting stamp: FileStamp? = nil
    ) throws {
        try requireStorableSeries(fields, original: original, url: url)
        if case .set(let data) = coverUpdate { try requireSupportedCover(data, for: url) }
        let stamp = try MediaFormats.requireWritable(url, kind: .ebook, expecting: stamp)

        let hasCoverChange: Bool
        switch coverUpdate {
        case .unchanged: hasCoverChange = false
        case .set, .remove: hasCoverChange = true
        }
        guard fields != original || hasCoverChange else {
            try FileStamp.requireUnchanged(stamp, at: url)
            return
        }

        // Früh auf einen veralteten Schnappschuss reagieren; AtomicFileRewrite
        // prüft denselben Stempel zusätzlich direkt vor dem Austausch.
        try FileStamp.requireUnchanged(stamp, at: url)

        try AtomicFileRewrite.run(url: url, expecting: stamp) { temp in
            // Auf der Geschwisterkopie laufen nur reine Inhalts-Mutatoren.
            // Fehlerpfade zeigen dabei auf die versteckte Kopie; nach außen
            // muss die vom Menschen gewählte Datei stehen (siehe unten).
            try TagError.withOriginalPath(url) {
                switch backend(for: temp) {
                case .epub:
                    try EpubFile.mutateContents(url: temp, fields: fields,
                                                original: original,
                                                coverUpdate: coverUpdate)
                case .calibre:
                    try writeCalibre(url: temp, fields: fields, original: original, coverUpdate: coverUpdate)
                default:
                    try writeCoreFields(url: temp, fields: fields, original: original)
                    switch coverUpdate {
                    case .unchanged: break
                    case .set(let data): try writeCover(url: temp, data: data)
                    case .remove: try removeCover(url: temp)
                    }
                }
            }
        } validate: { temp in
            try TagError.withOriginalPath(url) {
                let contents: EbookContents
                if backend(for: temp) == .epub {
                    contents = try EpubFile.readContents(url: temp, includeCover: hasCoverChange, validating: true)
                } else {
                    contents = try readSnapshot(url: temp, includeCover: hasCoverChange).value
                }
                switch coverUpdate {
                case .unchanged: break
                case .set(let data):
                    // "Irgendein Cover lesbar" reicht als Beleg nicht: Nur die
                    // gewünschten Bytes beweisen, dass genau dieses Bild als
                    // Cover in der Datei steht. EPUB legt sie unverändert ab;
                    // die externen Backends codieren sie um, dort muss das
                    // Ergebnis wenigstens ein erkennbares Bild sein.
                    guard let written = contents.cover else {
                        throw TagError.saveFailed(path: temp.path)
                    }
                    if backend(for: temp) == .epub {
                        guard written.data == data else {
                            throw TagError.saveFailed(path: temp.path)
                        }
                    } else {
                        guard Artwork.sniffMimeType(from: written.data) != nil else {
                            throw TagError.saveFailed(path: temp.path)
                        }
                    }
                case .remove:
                    guard contents.cover == nil else {
                        throw TagError.saveFailed(path: temp.path)
                    }
                }
            }
        }
    }

    /// Coverformate, die das Backend des Ziels als Cover SETZEN kann. EPUB
    /// erlaubt die per Signatur erkennbaren Kern-Bildformate des Standards —
    /// nur so bleibt ein exportiertes GIF-Cover aus einem Archiv
    /// wiederherstellbar. ebook-meta übergibt Cover dagegen als JPEG-/PNG-Datei.
    ///
    /// WebP gehört seit EPUB 3.3 zu den Kern-Bildformaten. Das OPF nennt auch
    /// bei EPUB 3.3 weiterhin die Hauptversion `3.0`; für diese Entscheidung
    /// lässt sich daher nur EPUB 2 von der aktuellen EPUB-3-Fassung trennen.
    /// In einem EPUB-2-Paket bräuchte WebP ein Fallback-Item; ohne das
    /// ignorieren Reader das Cover und EPUB-Prüfer lehnen das Paket ab.
    /// Lässt sich die Version nicht lesen, gilt die
    /// engere EPUB-2-Regel.
    public static func supportedCoverMimeTypes(url: URL) -> Set<String> {
        guard backend(for: url) == .epub else { return ["image/jpeg", "image/png"] }
        var types: Set<String> = ["image/jpeg", "image/png", "image/gif"]
        if let version = EpubFile.packageVersion(url: url),
           let major = Int(version.components(separatedBy: ".").first ?? ""),
           major >= 3 {
            types.insert("image/webp")
        }
        return types
    }

    /// Coverdaten, die das Ziel-Backend nicht setzen kann, dürfen gar nicht
    /// erst in den Schreibweg. Geprüft wird die Dateisignatur, nicht die
    /// Endung: Ohne diese Prüfung landete beliebiger Inhalt (z.B. Text) als
    /// angeblich gültiges Bild im E-Book, und der Aufrufer bekäme dafür eine
    /// Erfolgsmeldung. Öffentlich, damit CLI und App schon VOR der
    /// Sicherungskopie ablehnen können.
    public static func requireSupportedCover(_ data: Data, for url: URL) throws {
        guard let mime = Artwork.sniffMimeType(from: data) else {
            throw TagError.unsupportedCoverData
        }
        if backend(for: url) == .epub, ["image/jpeg", "image/png", "image/gif"].contains(mime) {
            return
        }
        guard supportedCoverMimeTypes(url: url).contains(mime) else {
            throw TagError.unsupportedCoverData
        }
    }

    /// Ein Serienindex braucht grundsätzlich eine Serie, an der er hängt.
    /// EPUB ist die Ausnahme: `calibre:series_index` ohne Serie ist dort ein
    /// eigener, in fremden Dateien verbreiteter Speicherort — ein Archiv, das
    /// diesen Zustand gesichert hat, muss ihn wiederherstellen können.
    /// Für die übrigen Formate wird nur eine wirklich gewünschte Änderung
    /// geprüft: Steht die Kombination schon so in der Datei, darf sie das
    /// Bearbeiten anderer Felder nicht blockieren.
    public static func requireStorableSeries(
        _ fields: EbookCoreFields, original: EbookCoreFields, url: URL, format: DetectedFormat? = nil
    ) throws {
        guard fields.series != original.series || fields.seriesIndex != original.seriesIndex else { return }
        let subformat = resolvedSubformat(for: url, format: format) ?? ""
        guard subformat != "epub" else { return }
        // Kein Speicherort im Format: Das Backend ignoriert die Serienfelder
        // still, und ohne diese Ablehnung sicherte der Schreibweg die Datei in
        // den Papierkorb, ersetzte sie durch eine inhaltsgleiche Kopie und
        // meldete Erfolg — der eingegebene Wert war weg. Die Prüfung gehört
        // hierher und nicht nur zu den einzelnen Aufrufern: Die App erreicht
        // die Serienfelder über „Tags aus Dateiname" und über Batch-Regeln
        // auch dann, wenn der Editor sie ausblendet.
        if !supportsSeries(subformat: subformat) {
            throw TagError.seriesUnsupported(path: url.path)
        }
        guard fields.series.isEmpty, !fields.seriesIndex.isEmpty else { return }
        throw TagError.seriesIndexWithoutSeries
    }

    /// Kann dieses Format ein Cover tragen? (EPUB und Calibre-Formate ja, PDF nicht.)
    public static func supportsCover(url: URL, format: DetectedFormat? = nil) -> Bool {
        guard let subformat = resolvedSubformat(for: url, format: format) else { return false }
        switch backend(forExtension: subformat) {
        case .epub, .calibre: return true
        case .pdf, nil: return false
        }
    }

    /// Ein Cover kann nur dann als leerer Archiv-Sollwert angewendet werden,
    /// wenn das Backend es tatsächlich entfernen kann. ebook-meta bietet dafür
    /// keine öffentliche, verlässliche Operation; ein stilles Beibehalten wäre
    /// gefährlicher als das Archiv vor dem ersten Schreiben abzulehnen.
    public static func supportsCoverRemoval(url: URL, format: DetectedFormat? = nil) -> Bool {
        guard let subformat = resolvedSubformat(for: url, format: format) else { return false }
        return backend(forExtension: subformat) == .epub
    }

    /// PDF hat keinen Standard-Ort für Serien; Calibre schreibt sie in AZW3
    /// nicht verlässlich zurück. Diese Formate dürfen keine Serienänderung anbieten.
    public static func supportsSeries(url: URL, format: DetectedFormat? = nil) -> Bool {
        guard let subformat = resolvedSubformat(for: url, format: format) else { return false }
        return supportsSeries(subformat: subformat)
    }

    /// Einheitliche Subformat-Auflösung für alle E-Book-Fähigkeitsabfragen:
    /// Ein bereits erkanntes Format wird ohne erneuten Dateizugriff übernommen;
    /// ohne Format löst die Prüfung Symlinks auf und prüft den Inhalt.
    private static func resolvedSubformatInfo(for url: URL, format: DetectedFormat?) -> (subformat: String, needsExtensionOverride: Bool)? {
        if let format {
            guard format.kind == .ebook else { return nil }
            let override = format.detectionSource == .contentSniff
                || format.subformat != url.pathExtension.lowercased()
            return (format.subformat, override)
        }
        let target = MediaFormats.canonicalFileURL(url)
        if let detected = try? MediaFormats.detect(target) {
            guard detected.kind == .ebook else { return nil }
            let override = detected.detectionSource == .contentSniff
                || detected.subformat != url.pathExtension.lowercased()
            return (detected.subformat, override)
        }
        let ext = target.pathExtension.lowercased()
        return (ext, ext != url.pathExtension.lowercased())
    }

    private static func resolvedSubformat(for url: URL, format: DetectedFormat?) -> String? {
        resolvedSubformatInfo(for: url, format: format)?.subformat
    }

    private static func supportsSeries(subformat: String) -> Bool {
        switch backend(forExtension: subformat) {
        case .epub: return true
        case .calibre: return subformat != "azw3"
        case .pdf, nil: return false
        }
    }

    public static func readCover(url: URL, format: DetectedFormat? = nil) throws -> Artwork? {
        guard let resolved = resolvedSubformatInfo(for: url, format: format) else { return nil }
        switch backend(forExtension: resolved.subformat) {
        case .epub: return try EpubFile.readCover(url: url)
        case .pdf, nil: return nil
        case .calibre:
            let detectedExtension = resolved.needsExtensionOverride ? resolved.subformat : nil
            return try readCalibreContents(url: url, includeCover: true, detectedExtension: detectedExtension).cover
        }
    }

    /// Nicht public — direkter Backend-Mutator ohne Backup/Atomik, nur für
    /// `write(...)` auf der Geschwisterkopie (und Tests).
    static func writeCover(url: URL, data: Data) throws {
        switch backend(for: url) {
        case .epub: try EpubFile.writeCover(url: url, data: data)
        case .pdf, nil: throw TagError.saveFailed(path: url.path)
        case .calibre:
            try writeCalibre(url: url, fields: EbookCoreFields(), original: EbookCoreFields(), coverUpdate: .set(data))
        }
    }

    /// Entfernt ein explizit archiviertes leeres Cover. PDF besitzt keine
    /// Cover-Metadaten. Calibres öffentliche ebook-meta-Schnittstelle kennt
    /// nur das Setzen eines Cover-Pfads; dort melden wir den nicht sicher
    /// ausführbaren Löschwunsch statt ein vorhandenes Cover still zu behalten.
    /// Nicht public — siehe `writeCover`.
    static func removeCover(url: URL) throws {
        switch backend(for: url) {
        case .epub: try EpubFile.removeCover(url: url)
        case .pdf, .calibre, nil: throw TagError.saveFailed(path: url.path)
        }
    }

    // MARK: - PDF via exiftool

    /// Tag-Zuordnung: Info-Dict (PDF:) und XMP werden gemeinsam geschrieben,
    /// gelesen wird bevorzugt XMP (exiftool-Reihenfolge der Argumente unten).
    static func readPdf(url: URL, outputLimit: Int? = nil,
                        cancellation: ExternalToolRunner.Cancellation? = nil) throws -> EbookCoreFields {
        let exe = try ExifTool.locateExecutable()
        let args = ["-j", "-XMP-dc:Title", "-PDF:Title", "-XMP-dc:Creator", "-PDF:Author",
                    "-XMP-dc:Description", "-PDF:Subject", "-XMP-dc:Subject", "-PDF:Keywords",
                    "-XMP-dc:Publisher", "-XMP-dc:Language", "-XMP-dc:Date",
                    "-XMP-prism:ISBN", ExternalToolRunner.toolArgument(for: url)]
        let data = try ExifTool.run(exe, args, processTimeout: outputLimit == nil ? nil : 15,
                                    outputLimit: outputLimit, cancellation: cancellation)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let dict = root.first
        else { return EbookCoreFields() }

        // exiftool liefert bei doppelt angefragten Tags ("Title" aus XMP und
        // PDF) nur EINEN Schlüssel — den zuletzt gelesenen; beide Quellen
        // landen also im selben Eintrag.
        var fields = EbookCoreFields()
        fields.title = ExifTool.stringify(dict["Title"])
        fields.authors = listify(dict["Creator"] ?? dict["Author"])
        fields.description = ExifTool.stringify(dict["Description"] ?? dict["Subject"])
        // XMP-dc:Subject (Liste) vor PDF:Keywords (ein String, kommagetrennt)
        if let subjectList = dict["Subject"] as? [Any] {
            fields.subjects = subjectList.map { ExifTool.stringify($0) }
        } else {
            fields.subjects = listify(dict["Keywords"])
        }
        fields.publisher = ExifTool.stringify(dict["Publisher"])
        fields.language = ExifTool.stringify(dict["Language"])
        // exiftool gibt Datumsangaben mit Doppelpunkten aus ("2023:11:05") —
        // auf ISO 8601 zurückführen (Projekt-Konvention).
        var date = ExifTool.stringify(dict["Date"])
        if date.count >= 10, date.dropFirst(4).first == ":", date.dropFirst(7).first == ":" {
            let day = date.prefix(10).replacingOccurrences(of: ":", with: "-")
            date = day + date.dropFirst(10)
        }
        fields.date = date
        fields.isbn = ExifTool.stringify(dict["ISBN"])
        return fields
    }

    private static func writePdf(url: URL, fields: EbookCoreFields, original: EbookCoreFields) throws {
        var args: [String] = []

        func assign(_ tags: [String], _ new: String, _ old: String) {
            guard new != old else { return }
            for tag in tags { args.append("-\(tag)=\(new)") } // leer löscht
        }
        assign(["XMP-dc:Title", "PDF:Title"], fields.title, original.title)
        assign(["XMP-dc:Description", "PDF:Subject"], fields.description, original.description)
        assign(["XMP-dc:Publisher"], fields.publisher, original.publisher)
        assign(["XMP-dc:Language"], fields.language, original.language)
        assign(["XMP-dc:Date"], fields.date, original.date)
        assign(["XMP-prism:ISBN"], fields.isbn, original.isbn)

        if fields.authors != original.authors {
            args.append("-XMP-dc:Creator=")
            for author in fields.authors where !author.isEmpty {
                args.append("-XMP-dc:Creator+=\(author)")
            }
            args.append("-PDF:Author=\(fields.authors.joined(separator: " & "))")
        }
        if fields.subjects != original.subjects {
            args.append("-XMP-dc:Subject=")
            for subject in fields.subjects where !subject.isEmpty {
                args.append("-XMP-dc:Subject+=\(subject)")
            }
            args.append("-PDF:Keywords=\(fields.subjects.joined(separator: ", "))")
        }
        // Serie: für PDF bewusst nicht unterstützt (kein Standard-Ort).

        guard !args.isEmpty else { return }
        let exe = try ExifTool.locateExecutable()
        _ = try ExifTool.run(exe, ["-overwrite_original", "-m"] + args + [ExternalToolRunner.toolArgument(for: url)])
    }

    // MARK: - mobi/azw3/fb2 via Calibre ebook-meta

    /// `ebook-meta <datei>` gibt "Label : Wert"-Zeilen aus; mit LC_ALL=C sind
    /// die Labels stabil englisch. Mehrzeilige Werte (Comments) werden über
    /// Fortsetzungszeilen angehängt.
    static func readCalibreContents(url: URL, includeCover: Bool, executable: String? = nil,
                                    outputLimit: Int? = nil, coverLimit: Int? = nil,
                                    cancellation: ExternalToolRunner.Cancellation? = nil,
                                    detectedExtension: String? = nil,
                                    betweenReads: () throws -> Void = {}) throws -> EbookContents {
        let exe = try executable ?? locateCalibre()
        var workspace: URL?
        defer { if let workspace { try? FileManager.default.removeItem(at: workspace) } }
        let input: URL
        if let detectedExtension, detectedExtension != url.pathExtension.lowercased() {
            guard calibreExtensions.contains(detectedExtension) else { throw TagError.cannotOpen(path: url.path) }
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("tagx-book-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            workspace = directory
            input = directory.appendingPathComponent("input").appendingPathExtension(detectedExtension)
            try copyCalibreInput(url, to: input, cancellation: cancellation)
        } else {
            input = url
        }
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-cover-\(UUID().uuidString).jpg")
        defer { try? FileManager.default.removeItem(at: temp) }
        var args = [ExternalToolRunner.toolArgument(for: input)]
        if includeCover { args += ["--get-cover", temp.path] }
        let output = try runCalibre(exe, args, outputLimit: outputLimit, cancellation: cancellation)
        let fields = calibreFields(from: ExternalToolText.decodeLossyPlainText(output),
                                   coverPath: includeCover ? temp.path : nil)
        try betweenReads()
        var cover: Artwork?
        if includeCover {
            let data: Data?
            if let coverLimit {
                data = try FileStamp.current(of: temp).map { stamp in
                    guard stamp.size <= coverLimit else { throw InspectorError.limitExceeded }
                    let data = try LocalFile.prefix(of: temp, limit: coverLimit + 1)
                    guard data.count <= coverLimit else { throw InspectorError.limitExceeded }
                    return data
                }
            } else {
                data = try? Data(contentsOf: temp)
            }
            if let data, !data.isEmpty {
                cover = Artwork(data: data, mimeType: Artwork.sniffMimeType(from: data) ?? "", pictureType: "Front Cover")
            }
        }
        return EbookContents(fields: fields, cover: cover)
    }

    private static func copyCalibreInput(_ url: URL, to input: URL,
                                         cancellation: ExternalToolRunner.Cancellation?) throws {
        // ebook-meta wählt den Leser anhand der Endung und braucht wahlfreien Zugriff.
        let limit = 256 * 1024 * 1024
        guard let stamp = FileStamp.current(of: url), stamp.size <= limit else { throw InspectorError.limitExceeded }
        guard FileManager.default.createFile(atPath: input.path, contents: nil,
                                             attributes: [.posixPermissions: 0o600]) else {
            throw TagError.cannotOpen(path: url.path)
        }
        let output = try FileHandle(forWritingTo: input)
        defer { try? output.close() }
        try LocalFile.withReadableHandle(at: url) { handle in
            var remaining = limit
            while let block = try handle.read(upToCount: 128 * 1024), !block.isEmpty {
                try Task.checkCancellation()
                try cancellation?.check()
                guard block.count <= remaining else { throw InspectorError.limitExceeded }
                remaining -= block.count
                try output.write(contentsOf: block)
            }
        }
        try output.close()
        try FileStamp.requireUnchanged(stamp, at: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: input.path)
    }

    static func calibreFields(from output: String, coverPath: String?) -> EbookCoreFields {
        var values: [String: String] = [:]
        var currentKey: String?
        // Swift behandelt CRLF als ein Zeichen. Ein Split nur an LF würde
        // unter Windows alle folgenden Felder an den ersten Wert anhängen.
        var lines = output.split(omittingEmptySubsequences: false) {
            $0 == "\n" || $0 == "\r\n"
        }.map(String.init)
        // Calibre hängt nach den Metadaten eine lokalisierte Cover-Meldung an.
        // Nur die Schlusszeile mit unserem einmaligen Zielpfad abtrennen;
        // ähnlich formulierter Buchtext muss unverändert bleiben.
        if let coverPath, let last = lines.lastIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }),
           lines[last].trimmingCharacters(in: .whitespaces).hasSuffix(" " + coverPath) {
            lines.remove(at: last)
        }
        // Nur der abschließende Datensatztrenner ist kein Metadateninhalt.
        if lines.last == "" { lines.removeLast() }
        for line in lines {
            // Label-Zeilen: "Title               : Wert"
            if let colon = line.firstIndex(of: ":"),
               // Calibre richtet echte Feldlabels auf Spalte 20 aus. Ein
               // unformatierter „Note:“ im Klappentext bleibt eine Fortsetzung.
               line.distance(from: line.startIndex, to: colon) == 20,
               !line.hasPrefix(" ") {
                let key = line[..<colon].trimmingCharacters(in: .whitespaces)
                let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                values[key] = value
                currentKey = key
            } else if let key = currentKey {
                values[key] = (values[key] ?? "") + "\n" + line.trimmingCharacters(in: .whitespaces)
            }
        }

        var fields = EbookCoreFields()
        fields.title = values["Title"] ?? ""
        // "Author(s) : A & B [Sortiername]" — Sortier-Zusatz abtrennen
        var authors = values["Author(s)"] ?? ""
        if let bracket = authors.firstIndex(of: "[") {
            authors = String(authors[..<bracket])
        }
        fields.authors = authors.components(separatedBy: " & ")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0 != "Unknown" }
        fields.publisher = values["Publisher"] ?? ""
        fields.description = (values["Comments"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        fields.language = values["Languages"] ?? ""
        fields.subjects = (values["Tags"] ?? "").split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        // "Series : Name #2.0"
        if let series = values["Series"], let hash = series.range(of: " #", options: .backwards) {
            fields.series = String(series[..<hash.lowerBound]).trimmingCharacters(in: .whitespaces)
            fields.seriesIndex = normalizedSeriesIndex(String(series[hash.upperBound...]))
        } else {
            fields.series = values["Series"] ?? ""
        }
        // "Published : 2020-01-01T00:00:00+00:00" — nur das Datum behalten.
        // Calibre codiert einen leeren Wert als Undefined-Date-Sentinel; die
        // öffentliche Tag-API zeigt ihn wieder als leeren Wert an.
        if let published = values["Published"] {
            let day = String(published.prefix(10))
            fields.date = day == "0101-01-01" ? "" : day
        }
        // "Identifiers : isbn:9781234567890, mobi-asin:…"
        if let identifiers = values["Identifiers"] {
            for identifier in identifiers.split(separator: ",") {
                let trimmed = identifier.trimmingCharacters(in: .whitespaces)
                if trimmed.lowercased().hasPrefix("isbn:") {
                    fields.isbn = String(trimmed.dropFirst("isbn:".count))
                    break
                }
            }
        }
        return fields
    }

    static func writeCalibre(url: URL, fields: EbookCoreFields, original: EbookCoreFields,
                             coverUpdate: EbookCoverUpdate = .unchanged, executable: String? = nil) throws {
        var args: [String] = [ExternalToolRunner.toolArgument(for: url)]
        if fields.title != original.title { args += ["--title", fields.title] }
        if fields.authors != original.authors {
            args += ["--authors", fields.authors.joined(separator: " & ")]
        }
        if fields.series != original.series { args += ["--series", fields.series] }
        if fields.seriesIndex != original.seriesIndex {
            if !fields.seriesIndex.isEmpty {
                args += ["--index", fields.seriesIndex]
            } else if !fields.series.isEmpty {
                // Calibres Modell kennt bei einer vorhandenen Serie keinen
                // indexlosen Zustand. Der stabile Default #1 ersetzt daher
                // den alten Wert, statt ihn unbemerkt stehen zu lassen.
                args += ["--index", "1"]
            }
        }
        if fields.description != original.description { args += ["--comments", fields.description] }
        if fields.isbn != original.isbn { args += ["--isbn", fields.isbn] }
        if fields.publisher != original.publisher { args += ["--publisher", fields.publisher] }
        if fields.language != original.language { args += ["--language", fields.language] }
        if fields.date != original.date {
            // Reines Datum als UTC-Mitternacht übergeben — sonst interpretiert
            // Calibre lokal und die Ausgabe (UTC) rutscht einen Tag zurück.
            // Bei einem leeren Argument behält Calibre 9.21 den alten Wert
            // trotz Erfolgsmeldung. Das explizite Undefined-Datum löscht ihn.
            let date = fields.date.isEmpty ? "0101-01-01T00:00:00+00:00"
                : (fields.date.count == 10 ? fields.date + "T00:00:00+00:00" : fields.date)
            args += ["--date", date]
        }
        if fields.subjects != original.subjects {
            args += ["--tags", fields.subjects.joined(separator: ",")]
        }
        let ext: String
        if case .set(let data) = coverUpdate, Artwork.sniffMimeType(from: data) == "image/png" {
            ext = "png"
        } else {
            ext = "jpg"
        }
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-cover-\(UUID().uuidString).\(ext)")
        defer { try? FileManager.default.removeItem(at: temp) }
        switch coverUpdate {
        case .unchanged: break
        case .set(let data):
            try data.write(to: temp, options: .withoutOverwriting)
            args += ["--cover", temp.path]
        case .remove: throw TagError.saveFailed(path: url.path)
        }
        guard args.count > 1 else { return }
        let exe = try executable ?? locateCalibre()
        _ = try runCalibre(exe, args)
    }

    /// ebook-meta mit stabiler englischer Ausgabe (Labels sind lokalisiert).
    private static func runCalibre(_ executable: String, _ arguments: [String], outputLimit: Int? = nil,
                                   cancellation: ExternalToolRunner.Cancellation? = nil) throws -> Data {
        #if os(Windows)
        var environment = ExternalToolRunner.utf8Environment()
        environment["LC_ALL"] = "C"
        environment["CALIBRE_OVERRIDE_LANG"] = "en"
        environment["PYTHONIOENCODING"] = "utf-8"
        environment["PYTHONUTF8"] = "1"
        return try ExternalToolRunner.run(executable, arguments,
                                          processTimeout: outputLimit == nil ? nil : 15,
                                          outputLimit: outputLimit,
                                          environment: environment,
                                          cancellation: cancellation)
        #else
        return try ExternalToolRunner.run("/usr/bin/env", ["LC_ALL=C", executable] + arguments,
                                          processTimeout: outputLimit == nil ? nil : 15,
                                          outputLimit: outputLimit, cancellation: cancellation)
        #endif
    }

    // MARK: - Intern

    /// "1.0" → "1" (Calibre schreibt Serienindizes als Bruchzahl).
    static func normalizedSeriesIndex(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        if trimmed.hasSuffix(".0") { return String(trimmed.dropLast(2)) }
        return trimmed
    }

    private static func listify(_ value: Any?) -> [String] {
        if let list = value as? [Any] {
            return list.map { ExifTool.stringify($0) }.filter { !$0.isEmpty }
        }
        let single = ExifTool.stringify(value)
        guard !single.isEmpty else { return [] }
        // Kommagetrennte Einzelwerte (PDF:Keywords, PDF:Author "A & B")
        if single.contains(",") {
            return single.splitCommaList()
        }
        if single.contains(" & ") {
            return single.components(separatedBy: " & ")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        }
        return [single]
    }
}
