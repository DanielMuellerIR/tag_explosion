// Wrapper um das externe Programm `exiftool` (Artistic License, nur aufgerufen).
// Liest und schreibt Bild-Metadaten: EXIF, IPTC, XMP.
//
// Für die editierbaren Kernfelder nutzen wir die MWG-Komposit-Tags
// (Metadata Working Group): die schreiben EXIF/IPTC/XMP synchron, so wie es
// professionelle Werkzeuge (u.a. Apple Fotos sinngemäß) tun.
import Foundation

/// Eine Metadaten-Gruppe (EXIF, IPTC, XMP, Composite …) mit ihren Feldern.
public struct MetadataGroup: Sendable, Codable, Equatable {
    public var name: String
    public var fields: [TagProperty]

    public init(name: String, fields: [TagProperty]) {
        self.name = name
        self.fields = fields
    }
}

/// Editierbare Kernfelder eines Bildes (MWG-harmonisiert).
public struct ImageCoreFields: Sendable, Codable, Equatable {
    public var title: String
    public var description: String
    /// Schlagwörter (mehrwertig)
    public var keywords: [String]
    public var creator: String
    public var copyright: String
    /// Aufnahmedatum als exiftool-String "YYYY:MM:DD HH:MM:SS" (ggf. mit Zone)
    public var dateTimeOriginal: String
    /// XMP-Bewertung 0–5; nil = die Datei trägt gar kein Rating-Tag.
    ///
    /// Als Optional, weil „kein Tag" und „Tag mit dem Wert −1" zwei
    /// verschiedene Zustände sind: −1 ist der von Adobe dokumentierte Wert für
    /// „abgelehnt" und wird von Bridge und Lightroom wirklich geschrieben. Mit
    /// −1 als Leerwert löschte ein Archiv-Restore genau dieses Tag, statt es
    /// zurückzuschreiben — und der Read-back konnte den Fehler nicht sehen,
    /// weil er dieselbe Mehrdeutigkeit las.
    public var rating: Int?
    /// GPS als Dezimalgrad-Strings; leer = nicht gesetzt
    public var gpsLatitude: String
    public var gpsLongitude: String

    public init(title: String = "", description: String = "", keywords: [String] = [],
                creator: String = "", copyright: String = "", dateTimeOriginal: String = "",
                rating: Int? = nil, gpsLatitude: String = "", gpsLongitude: String = "") {
        self.title = title
        self.description = description
        self.keywords = keywords
        self.creator = creator
        self.copyright = copyright
        self.dateTimeOriginal = dateTimeOriginal
        self.rating = rating
        self.gpsLatitude = gpsLatitude
        self.gpsLongitude = gpsLongitude
    }
}

/// Fachliche Wertebereichsfehler der editierbaren Bildfelder. Der gemeinsame
/// Typ hält Core, CLI, App und Archivimport auf derselben Regel.
public enum ImageMetadataValidationError: Error, LocalizedError, Sendable, Equatable {
    case ratingOutOfRange(Int)
    case incompleteGPS
    case invalidLatitude(String)
    case invalidLongitude(String)

    public var errorDescription: String? {
        switch self {
        case .ratingOutOfRange:
            return "image rating must be between -1 (rejected) and 5, or absent"
        case .incompleteGPS:
            return "image GPS requires both latitude and longitude, or neither"
        case .invalidLatitude:
            return "image GPS latitude must be a finite decimal number between -90 and 90"
        case .invalidLongitude:
            return "image GPS longitude must be a finite decimal number between -180 and 180"
        }
    }
}

/// Die Kernfelder als Schlüssel — für die Herkunftsangabe je Feld
/// (Original oder Sidecar). GPS zählt als EIN Feld: Breite und Länge
/// gehören zusammen und stammen immer aus derselben Datei.
public enum ImageCoreFieldKey: String, Sendable, Codable, CaseIterable, Hashable {
    case title, description, keywords, creator, copyright, dateTimeOriginal, rating, gps
}

/// Ergebnis eines Lesevorgangs: die zusammengeführten Kernfelder plus die
/// Angabe, welche davon aus der Sidecar stammen. Sidecar-Werte überlagern
/// die eingebetteten Werte feldweise — so lesen auch Lightroom und Bridge.
public struct ImageCoreReading: Sendable, Equatable {
    /// Zusammengeführte Felder (Sidecar gewinnt, wo sie einen Wert trägt).
    public var fields: ImageCoreFields
    /// Pfad der vorhandenen Sidecar; nil = keine da (oder Datei ist selbst eine).
    public var sidecarURL: URL?
    public var sidecar: SidecarState
    /// Felder, deren Wert aus der Sidecar stammt.
    public var sidecarFields: Set<ImageCoreFieldKey>

    public init(fields: ImageCoreFields, sidecarURL: URL? = nil,
                sidecar: SidecarState = .absent,
                sidecarFields: Set<ImageCoreFieldKey> = []) {
        self.fields = fields
        self.sidecarURL = sidecarURL
        self.sidecar = sidecar
        self.sidecarFields = sidecarFields
    }

    /// Auch eine beim Lesen fehlende Sidecar gehört zum Lesestand des Bildes.
    public func requireUnchangedSidecar(for imageURL: URL) throws {
        guard !MediaFormats.isXMPSidecar(imageURL) else { return }
        try sidecar.requireUnchanged(at: MediaFormats.sidecarURL(for: imageURL))
    }
}

/// Wohin ein Schreibvorgang geht: in die Bilddatei selbst oder in die
/// XMP-Sidecar daneben. Entsteht nur über `ExifTool.writeDestination`, damit
/// die Regel „RAW nie direkt beschreiben" an genau einer Stelle liegt.
public struct ImageWriteDestination: Sendable, Equatable {
    public enum Reason: String, Sendable, Codable {
        /// Direkt in die Bilddatei (oder: die Datei ist selbst eine .xmp).
        case original
        /// Kamera-RAW — wird grundsätzlich nie direkt beschrieben.
        case rawFormat
        /// exiftool kann in dieses Format nicht schreiben (bmp, svg).
        case formatNotWritable
        /// Es gibt schon eine Sidecar; ihre Werte überlagern beim Lesen die
        /// eingebetteten. Ein Schreiben ins Original bliebe unsichtbar.
        case existingSidecar
        /// Einstellung „Sidecar statt Original schreiben".
        case setting
    }

    /// Datei, die tatsächlich verändert oder neu angelegt wird.
    public let url: URL
    public let reason: Reason
    public var isSidecar: Bool { reason != .original }
}

public enum ExifTool {
    public static func readEmbeddedPreview(url: URL) throws -> Data? {
        try LocalFile.requireReadable(url)
        let executable = try locateExecutable()
        for tag in ["PreviewImage", "JpgFromRaw", "ThumbnailImage"] {
            let bytes = try ExifTool.run(executable, ["-b", "-" + tag, ExternalToolRunner.toolArgument(for: url)],
                                         processTimeout: 15, outputLimit: 8 * 1024 * 1024)
            if Artwork.sniffMimeType(from: bytes) != nil { return bytes }
        }
        return nil
    }

    public static let executableCandidates: [String] = {
        #if os(Windows)
        return ExternalToolRunner.windowsToolCandidates("exiftool", extra: [
            #"C:\Program Files\ExifTool\exiftool.exe"#,
            #"C:\ProgramData\chocolatey\bin\exiftool.exe"#,
        ])
        #else
        return [
            "exiftool",
            "/opt/homebrew/bin/exiftool",
            "/usr/local/bin/exiftool",
            "/usr/bin/exiftool",
            // Arch legt Perl-Werkzeuge außerhalb des normalen Desktop-Suchpfads ab.
            "/usr/bin/vendor_perl/exiftool",
        ]
        #endif
    }()

    public static func locateExecutable() throws -> String {
        try ExternalToolRunner.locateTool(candidates: executableCandidates, name: "exiftool")
    }

    /// Formatiert ExifTool-Argumente für eine UTF-8-Argumentdatei (`-@`) unter
    /// Windows: aktiviert `-charset filename=UTF8`, belässt `-config <pfad>`
    /// unmittelbar vor `-@` auf der Kommandozeile (ExifTool wertet `-config`
    /// nur beim Start aus und ignoriert leere Argfile-Zeilen) und lagert
    /// mehrzeilige Tag-Werte über `-TAG<=DATEI` bzw. `-TAG+<=DATEI` aus.
    static func prepareWindowsInvocation(
        _ arguments: [String],
        writeValueFile: (String) throws -> String
    ) throws -> (cliPrefix: [String], argfileLines: [String]) {
        var cliPrefix: [String] = []
        var lines: [String] = ["-charset", "filename=UTF8"]
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            if argument == "-config", index + 1 < arguments.count {
                cliPrefix.append(argument)
                cliPrefix.append(arguments[index + 1])
                index += 2
                continue
            }
            // In Swift ist "\r\n" ein einzelnes Grapheme Cluster und ein
            // führendes kombinierendes Zeichen nach "=" verschmilzt mit "=".
            // Deshalb laufen Trennzeichen- und Umbruchprüfung strikt auf
            // unicodeScalars-Ebene.
            let scalars = argument.unicodeScalars
            if scalars.contains(where: { $0 == "\n" || $0 == "\r" }) {
                guard scalars.first == "-",
                      let eqScalar = scalars.firstIndex(of: "=") else {
                    throw TagError.toolFailed(
                        name: "exiftool",
                        exitCode: 0,
                        stderr: "multiline argument without tag assignment cannot be passed safely via exiftool argfile"
                    )
                }
                let prefix = String(scalars[..<eqScalar])
                let value = String(scalars[scalars.index(after: eqScalar)...])
                let valuePath = try writeValueFile(value)
                lines.append("\(prefix)<=\(valuePath)")
            } else {
                lines.append(argument)
            }
            index += 1
        }
        for line in lines {
            if line.unicodeScalars.contains(where: { $0 == "\n" || $0 == "\r" }) {
                throw TagError.toolFailed(
                    name: "exiftool",
                    exitCode: 0,
                    stderr: "exiftool argfile line contains unexpected newline"
                )
            }
        }
        return (cliPrefix, lines)
    }

    static func prepareWindowsArgfileLines(
        _ arguments: [String],
        writeValueFile: (String) throws -> String
    ) throws -> [String] {
        try prepareWindowsInvocation(arguments, writeValueFile: writeValueFile).argfileLines
    }

    /// Ruft `exiftool` plattformsicher auf. Unter Windows übergibt ein
    /// exklusives UTF-8-Argfile (`-@`) mit `-charset filename=UTF8` sowohl
    /// Nicht-ASCII-Dateipfade als auch Unicode-Tagwerte verlustfrei an Perl.
    static func run(
        _ executable: String,
        _ arguments: [String],
        processTimeout: TimeInterval? = nil,
        outputLimit: Int? = nil,
        cancellation: ExternalToolRunner.Cancellation? = nil
    ) throws -> Data {
        #if os(Windows)
        let workspace = try WindowsPlatform.createASCIISafeTempDirectory(prefix: "tagx-exiftool")
        defer { try? FileManager.default.removeItem(at: workspace) }
        var valueIndex = 0
        let invocation = try prepareWindowsInvocation(arguments) { value in
            valueIndex += 1
            let valueURL = workspace.appendingPathComponent("val-\(valueIndex).txt")
            try Data(value.utf8).write(to: valueURL, options: .withoutOverwriting)
            return WindowsPlatform.asciiSafeToolPath(for: valueURL)
        }
        let argfileURL = workspace.appendingPathComponent("args.txt")
        let content = invocation.argfileLines.joined(separator: "\n") + "\n"
        try Data(content.utf8).write(to: argfileURL, options: .withoutOverwriting)
        let argfileArg = WindowsPlatform.asciiSafeToolPath(for: argfileURL)
        return try ExternalToolRunner.run(
            executable,
            invocation.cliPrefix + ["-@", argfileArg],
            processTimeout: processTimeout,
            outputLimit: outputLimit,
            cancellation: cancellation
        )
        #else
        return try ExternalToolRunner.run(
            executable,
            arguments,
            processTimeout: processTimeout,
            outputLimit: outputLimit,
            cancellation: cancellation
        )
        #endif
    }

    // MARK: - Lesen

    /// Alle Metadaten gruppiert (EXIF/IPTC/XMP/…), menschenlesbare Werte,
    /// Reihenfolge wie von exiftool geliefert.
    public static func readAllGroups(url: URL, sidecarURL: URL?) throws -> [MetadataGroup] {
        var groups = try readAllGroups(url: url)
        if let sidecarURL {
            groups += try readAllGroups(url: sidecarURL).map {
                MetadataGroup(name: "Sidecar · \($0.name)", fields: $0.fields)
            }
        }
        return groups
    }

    public static func readAllGroups(url: URL) throws -> [MetadataGroup] {
        try LocalFile.requireReadable(url)
        let exe = try locateExecutable()
        // -G1 = Untergruppen (IFD0, ExifIFD, XMP-dc …), -s = Tag-Namen statt Beschreibungen
        let data = try ExifTool.run(exe, ["-use", "MWG", "-j", "-G1", "-s", ExternalToolRunner.toolArgument(for: url)])
        return try parseGroups(data)
    }

    static func parseGroups(_ data: Data) throws -> [MetadataGroup] {
        let json = Data(ExternalToolText.decodeLossyJSON(data).utf8)
        guard let root = try JSONSerialization.jsonObject(with: json) as? [[String: Any]],
              let dict = root.first
        else { return [] }

        var groups: [String: [TagProperty]] = [:]
        var groupOrder: [String] = []
        var seen: Set<String> = []
        for key in orderedKeys(in: json) where seen.insert(key).inserted {
            let parts = key.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty, let raw = dict[key] else { continue }
            let group = String(parts[0])
            let tag = String(parts[1])
            if groups[group] == nil {
                groups[group] = []
                groupOrder.append(group)
            }
            groups[group]?.append(TagProperty(key: tag, value: stringify(raw)))
        }
        return groupOrder.map { MetadataGroup(name: $0, fields: groups[$0] ?? []) }
    }

    /// Foundation liest die Werte. Aus dem geprüften JSON brauchen wir nur die
    /// Reihenfolge der Schlüssel im ersten Objekt des äußeren Arrays.
    private static func orderedKeys(in json: Data) -> [String] {
        let decoder = JSONDecoder()
        var keys: [String] = []
        var depth = 0
        var index = json.startIndex
        while index < json.endIndex {
            switch json[index] {
            case 0x5B, 0x7B: // [ {
                depth += 1
                index += 1
            case 0x5D, 0x7D: // ] }
                if depth == 2 { return keys }
                depth -= 1
                index += 1
            case 0x22: // "
                let start = index
                var escaped = false
                index += 1
                while index < json.endIndex, json[index] != 0x22 {
                    if json[index] == 0x5C {
                        escaped = true
                        index += 2
                    } else {
                        index += 1
                    }
                }
                guard index < json.endIndex else { return keys }
                let end = index
                index += 1
                guard depth == 2 else { continue }
                while index < json.endIndex, [0x20, 0x09, 0x0A, 0x0D].contains(json[index]) {
                    index += 1
                }
                guard index < json.endIndex, json[index] == 0x3A else { continue }
                if escaped {
                    if let key = try? decoder.decode(String.self, from: json[start...end]) { keys.append(key) }
                } else {
                    keys.append(String(decoding: json[(start + 1)..<end], as: UTF8.self))
                }
            default:
                index += 1
            }
        }
        return keys
    }

    /// Roh-Metadaten mehrerer Bilder in EINEM exiftool-Aufruf, gedacht als
    /// Kopier-Quellen fürs Batch-Umkopieren: je Datei (Schlüssel = Pfad) ein
    /// Wörterbuch "Gruppe:Tag" → Textwert. Binärwerte werden ausgelassen —
    /// als Quelle für Textfelder taugen nur String-Werte (Typkompatibilität).
    ///
    /// Die Schlüssel des Ergebnisses sind die Pfade der ÜBERGEBENEN URLs.
    /// exiftool bekommt den aufgelösten Pfad (Symlinks folgen) und meldet ihn
    /// als `SourceFile` zurück; ohne die Rückabbildung fände ein Aufrufer, der
    /// die Datei über eine Verknüpfung angegeben hat, seinen eigenen Eintrag
    /// nicht wieder.
    public static func readRawStringTags(urls: [URL]) throws -> [String: [String: String]] {
        guard !urls.isEmpty else { return [:] }
        // Mehrere Eingaben können auf dieselbe Datei zeigen (Verknüpfung +
        // Original). Alle bekommen dasselbe Tag-Wörterbuch.
        var inputsByToolPath: [String: [String]] = [:]
        #if os(Windows)
        var inputsByNormalizedPath: [String: [String]] = [:]
        #endif
        for url in urls {
            try LocalFile.requireReadable(url)
            let toolPath = ExternalToolRunner.toolArgument(for: url)
            inputsByToolPath[toolPath, default: []].append(url.path)
            #if os(Windows)
            let normalized = WindowsPlatform.nativePath(from: toolPath)
                .replacingOccurrences(of: "\\", with: "/")
                .lowercased()
            inputsByNormalizedPath[normalized, default: []].append(url.path)
            #endif
        }
        let exe = try locateExecutable()
        let data = try ExifTool.run(
            exe, ["-use", "MWG", "-j", "-G1", "-s"] + urls.map { ExternalToolRunner.toolArgument(for: $0) })
        guard let root = try JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else { return [:] }

        var result: [String: [String: String]] = [:]
        for dict in root {
            guard let source = dict["SourceFile"] as? String else { continue }
            var tags: [String: String] = [:]
            for (key, raw) in dict where key.contains(":") {
                let value = stringify(raw)
                if value.isEmpty || value.hasPrefix("(Binary data") { continue }
                tags[key] = value
            }
            // Meldet exiftool wider Erwarten einen unbekannten Pfad, bleibt er
            // als Schlüssel erhalten, statt das Ergebnis stillschweigend zu
            // verlieren.
            #if os(Windows)
            let normalizedSource = WindowsPlatform.nativePath(from: source)
                .replacingOccurrences(of: "\\", with: "/")
                .lowercased()
            let mapped = inputsByToolPath[source] ?? inputsByNormalizedPath[normalizedSource] ?? [source]
            #else
            let mapped = inputsByToolPath[source] ?? [source]
            #endif
            for path in mapped {
                result[path] = tags
            }
        }
        return result
    }

    /// Editierbare Kernfelder lesen (MWG-harmonisiert, GPS numerisch).
    /// Liegt neben dem Bild eine XMP-Sidecar, überlagern deren Werte die
    /// eingebetteten (siehe `readCoreReading`).
    public static func readCoreFields(url: URL) throws -> ImageCoreFields {
        try readCoreReading(url: url).fields
    }

    /// Kernfelder samt Sidecar-Zustand lesen. Eine `.xmp` hat keine eigene
    /// Sidecar — sie IST eine und wird direkt gelesen.
    public static func readCoreReading(url: URL, includeSidecar: Bool = true) throws -> ImageCoreReading {
        let sidecarURL = includeSidecar && !MediaFormats.isXMPSidecar(url)
            ? MediaFormats.sidecarURL(for: url) : nil
        return try readCoreReading(url: url, sidecarURL: sidecarURL)
    }

    /// Kern des Zusammenführens; `sidecarURL` ist auch für den Read-back auf
    /// einer noch nicht eingesetzten Sidecar-Kopie frei wählbar.
    static func readCoreReading(url: URL, sidecarURL: URL?) throws -> ImageCoreReading {
        try LocalFile.requireReadable(url)
        let embedded = try readCoreFieldsWithPresence(url: url)
        guard let sidecarURL, let sidecarStamp = FileStamp.current(of: sidecarURL) else {
            return ImageCoreReading(fields: embedded.fields)
        }
        try LocalFile.requireReadable(sidecarURL)
        let sidecar = try readCoreFieldsWithPresence(url: sidecarURL)
        try FileStamp.requireUnchanged(sidecarStamp, at: sidecarURL)
        var merged = embedded.fields
        for key in sidecar.present {
            merged.assign(key, from: sidecar.fields)
        }
        return ImageCoreReading(
            fields: merged, sidecarURL: sidecarURL,
            sidecar: .present(sidecarStamp), sidecarFields: sidecar.present)
    }

    /// Kernfelder EINER Datei plus die Menge der wirklich vorhandenen Tags.
    /// Der Unterschied „Tag fehlt" gegen „Tag leer" entscheidet beim
    /// Zusammenführen, ob die Sidecar ein Feld überlagert.
    private static func readCoreFieldsWithPresence(
        url: URL
    ) throws -> (fields: ImageCoreFields, present: Set<ImageCoreFieldKey>) {
        let exe = try locateExecutable()
        let args = ["-use", "MWG", "-j", "-n", "-XMP-dc:Title", "-MWG:Description", "-MWG:Keywords",
                    "-MWG:Creator", "-MWG:Copyright", "-MWG:DateTimeOriginal",
                    "-MWG:Rating", "-GPSLatitude", "-GPSLongitude",
                    ExternalToolRunner.toolArgument(for: url)]
        let data = try ExifTool.run(exe, args)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let dict = root.first
        else { return (ImageCoreFields(), []) }

        var present: Set<ImageCoreFieldKey> = []
        for (key, jsonKeys) in [
            (ImageCoreFieldKey.title, ["Title"]), (.description, ["Description"]),
            (.keywords, ["Keywords"]), (.creator, ["Creator"]), (.copyright, ["Copyright"]),
            (.dateTimeOriginal, ["DateTimeOriginal"]), (.rating, ["Rating"]),
            (.gps, ["GPSLatitude", "GPSLongitude"]),
        ] where jsonKeys.contains(where: { dict[$0] != nil }) {
            present.insert(key)
        }

        var fields = ImageCoreFields()
        fields.title = stringify(dict["Title"])
        fields.description = stringify(dict["Description"])
        if let list = dict["Keywords"] as? [Any] {
            fields.keywords = list.map { stringify($0) }
        } else if let single = dict["Keywords"] {
            fields.keywords = [stringify(single)]
        }
        fields.creator = stringify(dict["Creator"])
        fields.copyright = stringify(dict["Copyright"])
        fields.dateTimeOriginal = stringify(dict["DateTimeOriginal"])
        // Fehlt der Schlüssel, bleibt das Feld nil — „kein Tag". Ein
        // vorhandenes Tag behält seinen Wert, auch das negative −1.
        fields.rating = (dict["Rating"] as? NSNumber)?.intValue
        if let lat = dict["GPSLatitude"] as? NSNumber { fields.gpsLatitude = lat.stringValue }
        if let lon = dict["GPSLongitude"] as? NSNumber { fields.gpsLongitude = lon.stringValue }
        return (fields, present)
    }

    /// Kernfelder (samt Sidecar-Zustand) und Dateistempel des Bildes als einen
    /// konsistenten Schnappschuss lesen. Eine Ersetzung während des
    /// exiftool-Aufrufs wird erkannt, auch wenn der Pfad gleich bleibt.
    ///
    /// `reading` übergibt einen bereits vorliegenden Lesestand — etwa den, aus
    /// dem die Batch-Regeln geplant haben. Er wird dann nicht neu gelesen, aber
    /// denselben Stempel- und Sidecar-Prüfungen unterworfen; ein erneutes Lesen
    /// würde die Planungsgrundlage stillschweigend austauschen.
    public static func readCoreFieldsSnapshot(
        url: URL,
        expecting stamp: FileStamp? = nil,
        reading: ImageCoreReading? = nil
    ) throws -> FileSnapshot<ImageCoreReading> {
        try readCoreFieldsSnapshot(url: url, expecting: stamp, reading: reading, afterRead: {})
    }

    /// Testbarer Kern des Schnappschusses. `afterRead` erlaubt eine gezielte
    /// Dateiänderung genau zwischen Backend-Read und Abschlussprüfung.
    static func readCoreFieldsSnapshot(
        url: URL,
        expecting stamp: FileStamp? = nil,
        reading known: ImageCoreReading? = nil,
        afterRead: () throws -> Void
    ) throws -> FileSnapshot<ImageCoreReading> {
        try FileSnapshot.capture(at: url, expecting: stamp) {
            let reading = try known ?? readCoreReading(url: url)
            try afterRead()
            try reading.requireUnchangedSidecar(for: url)
            return reading
        }
    }

    // MARK: - Schreibziel

    /// Entscheidet, ob eine Änderung in die Bilddatei oder in die Sidecar
    /// `<name>.xmp` geht. Reihenfolge der Gründe: eine `.xmp` ist selbst das
    /// Ziel; Kamera-RAW nie direkt; Formate ohne exiftool-Schreibweg (bmp,
    /// svg) nie direkt; eine vorhandene Sidecar bleibt das Ziel, weil ihre
    /// Werte beim Lesen gewinnen; zuletzt die Einstellung `preferSidecar`.
    public static func writeDestination(for url: URL, preferSidecar: Bool) -> ImageWriteDestination {
        if MediaFormats.isXMPSidecar(url) {
            return ImageWriteDestination(url: url, reason: .original)
        }
        let sidecar = MediaFormats.sidecarURL(for: url)
        if MediaFormats.isRawImage(url) {
            return ImageWriteDestination(url: sidecar, reason: .rawFormat)
        }
        if MediaFormats.imageEmbeddedReadOnly.contains(url.pathExtension.lowercased()) {
            return ImageWriteDestination(url: sidecar, reason: .formatNotWritable)
        }
        if FileManager.default.fileExists(atPath: sidecar.path) {
            return ImageWriteDestination(url: sidecar, reason: .existingSidecar)
        }
        if preferSidecar {
            return ImageWriteDestination(url: sidecar, reason: .setting)
        }
        return ImageWriteDestination(url: url, reason: .original)
    }

    /// Endungen, in die die installierte exiftool-Version schreiben kann
    /// (`exiftool -listwf`, kleingeschrieben). Für die Testsuite: Die
    /// statischen Listen in `MediaFormats` werden dagegen geprüft, nicht
    /// geraten.
    public static func writableExtensions() throws -> Set<String> {
        let exe = try locateExecutable()
        let data = try ExifTool.run(exe, ["-listwf"])
        let text = ExternalToolText.decodeLossyPlainText(data)
        var result: Set<String> = []
        for line in text.split(whereSeparator: \.isNewline) {
            // Die erste Zeile ist eine Überschrift ("Writable file extensions:").
            if line.contains(":") { continue }
            for word in line.split(separator: " ") where !word.isEmpty {
                result.insert(word.lowercased())
            }
        }
        return result
    }

    // MARK: - Schreiben

    /// Prüft die Fachwerte, bevor App/CLI eine Sicherung oder ein Batch eine
    /// erste Mutation anlegt. Mit `original` werden bereits vorhandene
    /// Fremdwerte toleriert, solange dieser Schreibvorgang sie nicht ändert.
    public static func requireValidCoreFields(
        _ fields: ImageCoreFields,
        original: ImageCoreFields? = nil
    ) throws {
        try requireWritableCoreFields(fields, original: original)

        // Ab hier die reinen WERTEBEREICHE der Oberfläche. Sie gelten für
        // eine vom Nutzer gewünschte Änderung, NICHT für das
        // Wiederherstellen eines archivierten Bestandswerts: Ein Rating 6 oder
        // eine GPS-Koordinate 91/181 lag vor dem Backup wirklich in der Datei
        // und muss dorthin zurückkönnen (siehe
        // knowledge/archiv-restore-vertrag.md).
        let ratingChanged = original.map { $0.rating != fields.rating } ?? true
        if ratingChanged, let rating = fields.rating {
            guard (-1...5).contains(rating) else {
                throw ImageMetadataValidationError.ratingOutOfRange(rating)
            }
        }

        let gpsChanged = original.map {
            $0.gpsLatitude != fields.gpsLatitude || $0.gpsLongitude != fields.gpsLongitude
        } ?? true
        guard gpsChanged, !fields.gpsLatitude.isEmpty, !fields.gpsLongitude.isEmpty else {
            return
        }
        guard let latitude = Double(fields.gpsLatitude), (-90...90).contains(latitude) else {
            throw ImageMetadataValidationError.invalidLatitude(fields.gpsLatitude)
        }
        guard let longitude = Double(fields.gpsLongitude), (-180...180).contains(longitude) else {
            throw ImageMetadataValidationError.invalidLongitude(fields.gpsLongitude)
        }
    }

    /// Nur die TECHNISCHE Schreibbarkeit — ohne die Wertebereiche der
    /// Oberfläche.
    ///
    /// Getrennt von `requireValidCoreFields`, weil beides verschiedene Fragen
    /// beantwortet: „Darf der Nutzer das eingeben?" gegen „Kann exiftool das
    /// überhaupt schreiben?". Der Archiv-Import stellt einen Zustand wieder
    /// her, den die Datei nachweislich schon einmal hatte — dort zaehlt nur die
    /// zweite Frage. Vorher lehnte der Import genau die Bestandswerte ab, die
    /// der Export ausdruecklich sichern soll, sobald sich das Ziel inzwischen
    /// geändert hatte.
    ///
    /// Geprüft wird: GPS nur vollständig oder gar nicht, und beide Werte
    /// muessen endliche Zahlen sein.
    public static func requireWritableCoreFields(
        _ fields: ImageCoreFields,
        original: ImageCoreFields? = nil
    ) throws {
        let gpsChanged = original.map {
            $0.gpsLatitude != fields.gpsLatitude || $0.gpsLongitude != fields.gpsLongitude
        } ?? true
        guard gpsChanged else { return }
        let latitudeEmpty = fields.gpsLatitude.isEmpty
        let longitudeEmpty = fields.gpsLongitude.isEmpty
        if latitudeEmpty && longitudeEmpty { return }
        guard !latitudeEmpty && !longitudeEmpty else {
            throw ImageMetadataValidationError.incompleteGPS
        }
        guard let latitude = Double(fields.gpsLatitude), latitude.isFinite else {
            throw ImageMetadataValidationError.invalidLatitude(fields.gpsLatitude)
        }
        guard let longitude = Double(fields.gpsLongitude), longitude.isFinite else {
            throw ImageMetadataValidationError.invalidLongitude(fields.gpsLongitude)
        }
    }

    /// Schreibt die Kernfelder (nur die Unterschiede zu `original`).
    /// Leerer String löscht das jeweilige Feld.
    ///
    /// `expecting` (optional): Stempel des gelesenen Standes. exiftool läuft
    /// bewusst NICHT auf dem Original, sondern auf der Geschwisterkopie des
    /// atomaren Rahmens: Sonst könnte eine fremde Änderung, die genau während
    /// des Werkzeuglaufs passiert, still verworfen werden. Erst unmittelbar
    /// vor dem eigenen Austausch wird der Stempel ein letztes Mal geprüft.
    /// `allowingArchivedValues`: Nur der Archiv-Restore setzt das. Dann gelten
    /// ausschließlich die technischen Schranken — ein gesicherter
    /// Bestandswert (Rating 6, GPS 91/181) muss in die Datei zurückkönnen,
    /// aus der er stammt. Für jeden anderen Aufrufer
    /// bleibt die Wertebereichsprüfung als Sicherheitsnetz bestehen. Der
    /// Archivweg verlangt außerdem einen exakten Read-back auf der Temp-Datei;
    /// eine Normalisierung oder Ablehnung ersetzt dadurch nie das Original.
    /// `to`: Schreibziel aus `writeDestination`; nil = Regelentscheidung ohne
    /// Sidecar-Vorliebe (RAW und nicht schreibbare Formate landen trotzdem
    /// in der Sidecar). `sidecar`: Sidecar-Zustand aus dem Lesevorgang — nur
    /// damit erkennt der Schreibweg eine inzwischen fremd angelegte oder
    /// geänderte Sidecar. `url` ist immer das BILD; bei einem Sidecar-Ziel
    /// gilt `expecting` weiterhin dem Bild (dessen Werte wurden gelesen).
    public static func writeCoreFields(
        url: URL, fields: ImageCoreFields, original: ImageCoreFields,
        expecting stamp: FileStamp? = nil,
        to destination: ImageWriteDestination? = nil,
        sidecar: SidecarState = .unknown,
        allowingArchivedValues: Bool = false
    ) throws {
        try writeCoreFields(
            url: url, fields: fields, original: original, expecting: stamp,
            destination: destination ?? writeDestination(for: url, preferSidecar: false),
            sidecar: sidecar,
            allowingArchivedValues: allowingArchivedValues,
            replacingOriginal: true, beforeReplace: {})
    }

    /// Archivwerte werden auf einer Geschwisterkopie wirklich geschrieben
    /// und exakt zurückgelesen, bevor Dry-run oder Sicherung Erfolg melden.
    /// Der echte Import setzt anschließend genau diese geprüfte Kopie ein.
    static func writeArchivedCoreFields(
        url: URL, fields: ImageCoreFields, original: ImageCoreFields,
        expecting stamp: FileStamp, to destination: ImageWriteDestination,
        sidecar: SidecarState, dryRun: Bool,
        beforeReplace: () throws -> Void
    ) throws {
        try writeCoreFields(
            url: url, fields: fields, original: original, expecting: stamp,
            destination: destination, sidecar: sidecar,
            allowingArchivedValues: true, replacingOriginal: !dryRun,
            beforeReplace: beforeReplace)
    }

    private static func writeCoreFields(
        url: URL, fields: ImageCoreFields, original: ImageCoreFields,
        expecting stamp: FileStamp?, destination: ImageWriteDestination,
        sidecar: SidecarState, allowingArchivedValues: Bool,
        replacingOriginal: Bool, beforeReplace: () throws -> Void
    ) throws {
        let stamp = try MediaFormats.requireWritable(url, kind: .image, expecting: stamp)
        if destination.url != url { try MediaFormats.requireUnprotectedDestination(destination.url) }
        if allowingArchivedValues {
            try requireWritableCoreFields(fields, original: original)
        } else {
            try requireValidCoreFields(fields, original: original)
        }
        var args: [String] = []

        func assign(_ tag: String, _ new: String, _ old: String) {
            guard new != old else { return }
            args.append("-\(tag)=\(new)") // leerer Wert löscht den Tag
        }
        // MWG kennt kein Title-Tag; XMP-dc ist der Standard-Ort (so auch Apple Fotos)
        assign("XMP-dc:Title", fields.title, original.title)
        assign("MWG:Description", fields.description, original.description)
        assign("MWG:Creator", fields.creator, original.creator)
        assign("MWG:Copyright", fields.copyright, original.copyright)
        assign("MWG:DateTimeOriginal", fields.dateTimeOriginal, original.dateTimeOriginal)

        if fields.keywords != original.keywords {
            // Liste komplett ersetzen: erst löschen, dann alle Werte anhängen
            args.append("-MWG:Keywords=")
            for keyword in fields.keywords where !keyword.isEmpty {
                args.append("-MWG:Keywords+=\(keyword)")
            }
        }
        if fields.rating != original.rating {
            // nil heißt „kein Rating-Tag" und wird zum Löschbefehl; JEDER Wert,
            // auch ein negativer, ist ein echter Bestandswert aus der Datei und
            // wird wörtlich geschrieben. Vorher löschte hier jeder negative Wert
            // das Tag, und danach blieb −1 als
            // Löschwert übrig — genau der Wert, den Adobe für „abgelehnt"
            // vergibt.
            args.append(fields.rating.map { "-MWG:Rating=\($0)" } ?? "-MWG:Rating=")
        }
        if fields.gpsLatitude != original.gpsLatitude || fields.gpsLongitude != original.gpsLongitude {
            if fields.gpsLatitude.isEmpty || fields.gpsLongitude.isEmpty {
                args.append("-GPSLatitude=")
                args.append("-GPSLongitude=")
                args.append("-GPSLatitudeRef=")
                args.append("-GPSLongitudeRef=")
            } else {
                // Vorzeichenbehaftete Dezimalgrade; Ref-Tags leiten sich daraus ab
                args.append("-GPSLatitude*=\(fields.gpsLatitude)")
                args.append("-GPSLongitude*=\(fields.gpsLongitude)")
            }
        }

        // Bild und Sidecar bilden gemeinsam den Lesestand, auch wenn nur
        // eine der beiden Dateien geschrieben wird oder gar nichts zu tun ist.
        let requireCurrentReading = {
            try FileStamp.requireUnchanged(stamp, at: url)
            if !MediaFormats.isXMPSidecar(url) {
                try sidecar.requireUnchanged(at: MediaFormats.sidecarURL(for: url))
            }
        }
        try requireCurrentReading()
        guard !args.isEmpty else { return }

        let exe = try locateExecutable()
        let beforeCommit = {
            try beforeReplace()
            try requireCurrentReading()
        }

        // exiftool auf der Temp-Kopie; die Temp-Datei einer neuen Sidecar
        // legt exiftool selbst an (eine fehlende .xmp entsteht beim Schreiben).
        // -overwrite_original: kein "_original"-Duplikat; -m: kleinere Warnungen tolerieren
        let mutate: (URL) throws -> Void = { temp in
            _ = try ExifTool.run(
                exe,
                ["-use", "MWG", "-overwrite_original", "-m"] + args
                    + [ExternalToolRunner.toolArgument(for: temp)])
        }
        // exiftool bricht bei einem Bild, das es nicht versteht, selbst ab
        // (Exit-Code ungleich 0, oben als `toolFailed` sichtbar) und lässt
        // die Datei dann unverändert. Für normale UI-/CLI-Werte genügt
        // deshalb die Strukturprüfung; die Oberfläche liest nach dem
        // Speichern ohnehin neu. Der Archivvertrag ist strenger: Er
        // verspricht den EXAKTEN früheren Zustand. Dessen Read-back muss
        // noch auf der Temp-Datei passen, bevor Dry-run, Sicherung oder
        // Austausch Erfolg melden. Bei einem Sidecar-Ziel liest der Read-back
        // Bild plus Temp-Sidecar zusammengeführt — so, wie die Oberfläche es
        // nach dem Austausch sehen wird.
        let validate: (URL) throws -> Void = { temp in
            guard let size = VolumeSpace.fileSize(of: temp), size > 0 else {
                throw TagError.saveFailed(path: url.path)
            }
            if allowingArchivedValues {
                let readBack = destination.isSidecar
                    ? try readCoreReading(url: url, sidecarURL: temp).fields
                    : try readCoreFields(url: temp)
                guard readBack == fields else {
                    throw TagError.saveFailed(path: url.path)
                }
            }
            // Auch ein Archiv-Probelauf endet erst nach Prüfung beider Quelldateien.
            try requireCurrentReading()
        }

        guard destination.isSidecar else {
            try AtomicFileRewrite.run(
                url: url, expecting: stamp, replacingOriginal: replacingOriginal,
                beforeReplace: beforeCommit, mutate: mutate, validate: validate)
            return
        }

        // Sidecar-Ziel: Die zu schützende Datei ist die Sidecar. Existiert
        // sie, läuft derselbe atomare Rahmen wie für ein Bild; sonst entsteht
        // sie exklusiv neu. Der Lesestand entscheidet, was erwartet wird —
        // eine inzwischen fremd angelegte oder gelöschte Sidecar ist ein
        // Konflikt, kein stilles Überschreiben.
        let sidecarURL = destination.url
        let sidecarStamp: FileStamp?
        switch sidecar {
        case .present(let known): sidecarStamp = known
        case .absent: sidecarStamp = nil
        case .unknown: sidecarStamp = FileStamp.current(of: sidecarURL)
        }
        if let sidecarStamp {
            try AtomicFileRewrite.run(
                url: sidecarURL, expecting: sidecarStamp, replacingOriginal: replacingOriginal,
                beforeReplace: beforeCommit, mutate: mutate, validate: validate)
        } else {
            try AtomicFileRewrite.create(
                url: sidecarURL, replacingOriginal: replacingOriginal,
                beforeReplace: beforeCommit, mutate: mutate, validate: validate)
        }
    }

    // MARK: - Intern

    static func stringify(_ value: Any?) -> String {
        switch value {
        case nil: return ""
        case let s as String: return s
        case let n as NSNumber: return n.stringValue
        case let a as [Any]: return a.map { stringify($0) }.joined(separator: ", ")
        default: return "\(value!)"
        }
    }

}

extension ImageCoreFields {
    /// Übernimmt EIN Kernfeld aus `other` (für das feldweise Überlagern
    /// durch die Sidecar). GPS wird als Paar übernommen.
    mutating func assign(_ key: ImageCoreFieldKey, from other: ImageCoreFields) {
        switch key {
        case .title: title = other.title
        case .description: description = other.description
        case .keywords: keywords = other.keywords
        case .creator: creator = other.creator
        case .copyright: copyright = other.copyright
        case .dateTimeOriginal: dateTimeOriginal = other.dateTimeOriginal
        case .rating: rating = other.rating
        case .gps:
            gpsLatitude = other.gpsLatitude
            gpsLongitude = other.gpsLongitude
        }
    }
}
