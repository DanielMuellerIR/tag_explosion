// Zentrale Format-/Endungslisten des Cores. App und CLI leiten ihre
// Dateierkennung hieraus ab, damit nichts auseinanderdriftet.
import Foundation

public enum MediaFormats {

    /// Tracker-Module (ProTracker `mod`, Scream Tracker 3 `s3m`, FastTracker II
    /// `xm`, Impulse Tracker `it`). TagLib liest sie, kennt aber nur Titel,
    /// Kommentar (= die Sample-/Instrumentnamen, eine Zeile je Name) und den
    /// Tracker-Namen — siehe `writableTagKeys(for:)`. Kein Cover-Speicherort.
    public static let tracker: Set<String> = ["mod", "s3m", "xm", "it"]

    /// Endungen, für die TagLib keinen Leser hat: Sun/NeXT-Audio `au` und
    /// Ogg-Video `ogv` (Theora/VP8 plus Vorbis in einem Ogg-Strom; TagLibs
    /// Ogg-Leser kennt nur reine Audio-Ströme). Sie öffnen nur zur Anzeige
    /// über mediainfo, ein Tag-Schreibweg fehlt.
    public static let displayOnly: Set<String> = ["au", "ogv"]

    /// Audio-Endungen (deckt die TagLib-Formate ab; `au` nur Anzeige).
    public static let audio: Set<String> = Set([
        "mp3", "mp2", "m4a", "m4b", "m4r", "mp4", "aac",
        "flac", "ogg", "oga", "opus", "spx",
        "wav", "aiff", "aif", "aifc", "wv", "ape", "mpc",
        "tta", "dsf", "dff", "wma", "asf", "mka", "au",
    ]).union(tracker)

    /// Bild-Endungen (Metadaten via exiftool). Enthält auch die Kamera-RAW-
    /// Endungen, die nur über eine XMP-Sidecar-Datei beschrieben werden, die
    /// Sidecar-Endung selbst (`xmp`, ein „Bild ohne Pixel") und Formate, die
    /// exiftool nur lesen kann (`bmp`, `svg`; siehe `imageEmbeddedReadOnly`).
    public static let image: Set<String> = Set([
        "jpg", "jpeg", "png", "heic", "heif", "tif", "tiff",
        "webp", "dng", "gif", "avif", "jxl", "bmp", "psd", "svg",
        xmpSidecarExtension,
    ]).union(rawImage)

    /// Kamera-RAW-Endungen. Diese Dateien werden NIE direkt beschrieben:
    /// Änderungen gehen in die XMP-Sidecar-Datei `<name>.xmp` daneben — so
    /// wie Lightroom und Bridge es tun. Ein RAW ist das unveränderliche
    /// „Negativ"; ein Schreibfehler darin wäre nicht wiedergutzumachen.
    public static let rawImage: Set<String> = [
        "cr2", "cr3", "nef", "arw", "raf", "orf", "rw2", "pef",
    ]

    /// Bild-Endungen, in die exiftool KEINE Metadaten schreiben kann (Stand
    /// exiftool 13.55, geprüft per `exiftool -listwf`; ein Test hält die
    /// Liste gegen die installierte Version). Änderungen an solchen Dateien
    /// landen ebenfalls in der Sidecar-Datei.
    public static let imageEmbeddedReadOnly: Set<String> = ["bmp", "svg"]

    /// Endung der XMP-Sidecar-Datei. Eine `.xmp` lässt sich auch alleine
    /// öffnen und bearbeiten (gleiche Felder wie ein Bild, nur ohne Pixel).
    public static let xmpSidecarExtension = "xmp"

    /// Ist die Datei ein Kamera-RAW (Schreiben nur über Sidecar)?
    public static func isRawImage(_ url: URL) -> Bool {
        rawImage.contains(url.pathExtension.lowercased())
    }

    /// Ist die Datei selbst eine XMP-Sidecar-Datei?
    public static func isXMPSidecar(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == xmpSidecarExtension
    }

    /// Pfad der XMP-Sidecar-Datei zu einem Bild: gleicher Ordner, gleicher
    /// Name, Endung `.xmp` (Lightroom-/Bridge-Konvention). Für eine `.xmp`
    /// selbst ist das die Datei selbst. Achtung: `foto.cr2` und `foto.jpg`
    /// im selben Ordner teilen sich dieselbe Sidecar — auch das entspricht
    /// den Adobe-Werkzeugen.
    public static func sidecarURL(for url: URL) -> URL {
        url.deletingPathExtension().appendingPathExtension(xmpSidecarExtension)
    }

    /// Video-Endungen. Tags via TagLib (mp4/m4v/3gp/3g2/mkv/webm); Rest nur
    /// anzeigen. 3gp/3g2 sind MP4-Container mit eigenem `ftyp`-Brand, die
    /// TagLib am Inhalt erkennt.
    public static let video: Set<String> = [
        "m4v", "mkv", "webm", "mov", "avi", "3gp", "3g2", "ogv",
    ]

    /// Tag-Schlüssel, die Tracker-Module speichern können. Alle anderen Felder
    /// weist TagLib beim Schreiben zurück (`TagError.propertiesRejected`); die
    /// Datei bleibt dann unverändert.
    public static let trackerTagKeys: Set<String> = ["TITLE", "COMMENT", "TRACKERNAME"]

    /// Welche Tag-Schlüssel kann diese Datei aufnehmen? `nil` heißt: keine
    /// Einschränkung (Formate mit PropertyMap-Vollabdeckung). Die App sperrt
    /// damit im Editor die Felder, die das Format ohnehin ablehnen würde.
    public static func writableTagKeys(for url: URL) -> Set<String>? {
        tracker.contains(url.pathExtension.lowercased()) ? trackerTagKeys : nil
    }

    /// Kann die Datei ein Cover einbetten? Tracker-Module haben keinen
    /// Speicherort dafür; Matroska (mkv/mka/webm) schreibt TagLib zwar ohne
    /// Fehler, liest das Bild aber nicht wieder — der Schreibweg würde die
    /// Prüfung nach dem Schreiben scheitern lassen. Anzeige-Formate ebenso.
    public static func supportsEmbeddedArtwork(_ url: URL) -> Bool {
        supportsEmbeddedArtwork(subformat: url.pathExtension.lowercased())
    }

    static func supportsEmbeddedArtwork(subformat: String) -> Bool {
        !tracker.contains(subformat) && !displayOnly.contains(subformat)
            && !["mkv", "mka", "webm"].contains(subformat)
    }

    /// Formate, die TagLib nicht oder nicht für alle Varianten lesen kann und
    /// die deshalb schreibgeschützt ohne Tag-Leser geöffnet werden dürfen.
    private static let missingTagReaderSubformats: Set<String> = displayOnly.union(["avi", "mov", "aac"])

    /// Darf das Öffnen ohne TagLib-Leser trotzdem gelingen (schreibgeschützt,
    /// nur Technik-Anzeige)? Gilt nur für reine Anzeige-Formate, Roh-AAC sowie
    /// AVI/MOV — nicht für TagLib-schreibbare Videoformate wie MKV oder M4V.
    public static func toleratesMissingTagReader(_ url: URL, format: DetectedFormat? = nil) -> Bool {
        if let format {
            guard format.kind == .audio else { return false }
            return missingTagReaderSubformats.contains(format.subformat)
        }
        return missingTagReaderSubformats.contains(url.pathExtension.lowercased())
    }

    /// Ein fehlender Tag-Leser ist nur bei einem nativ als passender Container
    /// erkannten Inhalt mit plausibler Grundstruktur tolerierbar — ohne externes
    /// `mediainfo`-Werkzeug.
    package static func allowsReadOnlyFallback(for url: URL, format: DetectedFormat?, after error: Error) -> Bool {
        guard case TagError.cannotOpen = error, toleratesMissingTagReader(url, format: format) else {
            return false
        }
        let expected = format?.subformat ?? url.pathExtension.lowercased()
        guard let prefix = try? LocalFile.prefix(of: url, limit: 64 * 1024),
              let detected = try? AudioFileSignatures.sniff(prefix, url: url, extension: expected),
              missingTagReaderSubformats.contains(detected.subformat),
              detected.subformat == expected || detected.extensions.contains(expected) else {
            return false
        }
        return hasPlausibleContainerHeader(prefix, subformat: detected.subformat, url: url)
    }

    private static func hasPlausibleContainerHeader(_ data: Data, subformat: String, url: URL) -> Bool {
        let bytes = Array(data)
        switch subformat {
        case "avi":
            // RIFF-Größe + `LIST <size> hdrl` direkt nach `RIFF <size> AVI `.
            guard bytes.count >= 24,
                  bytes[12..<16].elementsEqual("LIST".utf8),
                  bytes[20..<24].elementsEqual("hdrl".utf8) else { return false }
            let riffSize = UInt32(bytes[4]) | (UInt32(bytes[5]) << 8)
                | (UInt32(bytes[6]) << 16) | (UInt32(bytes[7]) << 24)
            let hdrlSize = UInt32(bytes[16]) | (UInt32(bytes[17]) << 8)
                | (UInt32(bytes[18]) << 16) | (UInt32(bytes[19]) << 24)
            return riffSize >= 16 && hdrlSize >= 4
        case "au":
            guard bytes.count >= 24, let size = FileStamp.current(of: url)?.size else { return false }
            let dataOffset = (UInt64(bytes[4]) << 24) | (UInt64(bytes[5]) << 16)
                | (UInt64(bytes[6]) << 8) | UInt64(bytes[7])
            return dataOffset >= 24 && size >= Int64(dataOffset)
        case "ogv":
            // Vollständige BOS-Seite mit vollständigem Theora- (42 B) oder VP8-Kopf (26 B).
            guard bytes.count >= 27, bytes[0..<4].elementsEqual("OggS".utf8),
                  bytes[4] == 0, bytes[5] & 3 == 2 else { return false }
            let count = Int(bytes[26])
            let start = 27 + count
            guard count > 0, start <= bytes.count else { return false }
            let segments = bytes[27..<start]
            let bodySize = segments.reduce(0) { $0 + Int($1) }
            guard start + bodySize <= bytes.count else { return false }
            let packet = bytes[start..<(start + bodySize)]
            if packet.starts(with: [0x80] + Array("theora".utf8)) {
                return packet.count >= 42 && packet[packet.startIndex + 7] == 3
            }
            if packet.starts(with: "OVP80".utf8) {
                return packet.count >= 26
            }
            return false
        case "mov", "aac":
            // `AudioFileSignatures.sniff` prüft für MOV (`ftyp qt  ` bzw.
            // vollständige Atomkette mit `mvhd`) und AAC (ADIF oder zwei
            // passende ADTS-Frames) bereits die Container-Grundstruktur.
            return true
        default:
            return false
        }
    }

    /// E-Book-Endungen: epub/pdf immer; mobi/azw3/fb2 nur mit Calibre
    /// (einmalige Prüfung pro Prozess).
    public static let ebook: Set<String> = {
        var extensions = EbookTool.builtinExtensions
        if EbookTool.calibreAvailable {
            extensions.formUnion(EbookTool.calibreExtensions)
        }
        return extensions
    }()

    /// E-Rechnungs-Endungen (nur Anzeige). PDFs mit eingebetteter Rechnung
    /// laufen weiter als E-Book — dort ergänzt die Anzeige den Rechnungsteil.
    public static let invoice: Set<String> = ["xml"]

    /// Dokument-Endungen: Office (docx/xlsx/pptx), OpenDocument (odt/ods/odp),
    /// Comic-Archive (cbz) und Markdown mit Frontmatter — alle nativ, ohne
    /// externe Programme (siehe DocumentTool).
    public static let document: Set<String> = DocumentTool.extensions

    /// Video-Sidecars: Kodi-/Jellyfin-NFO (`nfo`) und Untertitel (`srt`,
    /// `vtt`). Eine `.nfo` zählt nur, wenn ihr Inhalt eine NFO ist (XML mit
    /// bekannter Wurzel oder Nur-URL) — Szene-Textdateien heißen auch so.
    public static let sidecar: Set<String> = SidecarTool.extensions

    /// Video-Endungen, neben denen `<name>.nfo` als Sidecar gilt. `mp4`
    /// steht in `audio` (TagLib-Weg), gehört hier aber dazu.
    public static let nfoVideo: Set<String> = video.union(["mp4"])
    /// Playlist-Endungen: Cue-Sheets und Playlists (m3u, m3u8, pls, xspf) —
    /// nativ gelesen und beschriftet (PlaylistTool).
    public static let playlist: Set<String> = PlaylistTool.extensions

    /// Grobe Medienart — bestimmt Lese-/Schreibweg. Video läuft über den
    /// TagLib-Weg wie Audio (PropertyMap).
    public enum Kind: String, Sendable, Codable {
        case audio
        case image
        case ebook
        /// E-Rechnung (XML) — reine Anzeige, kein Schreibweg.
        case invoice
        /// Office, OpenDocument, Comic-Archiv, Markdown (DocumentTool).
        case document
        /// Video-Sidecars: NFO (editierbar) und Untertitel (SidecarTool).
        case sidecar
        /// Cue-Sheet oder Playlist (PlaylistTool): Beschriftung editierbar,
        /// Einträge selbst nicht.
        case playlist
        /// Dokument oder Container mit schreibgeschützter Inspektion.
        case inspector
    }

    /// Kann diese Medienart in ein Tag-Archiv (Export/Import)? E-Rechnungen
    /// sind reine Anzeige — es gibt keine editierbaren Tags zu sichern.
    /// Playlists beschreiben fremde Dateien statt eigener Tags; ein Archiv
    /// könnte ihre Einträge nicht sinnvoll wiederherstellen.
    /// Die Regel liegt zentral, damit App und CLI gleich filtern und ihre
    /// Erfolgsmeldungen dieselben Dateien zählen wie das Archiv selbst.
    /// Sidecars: nur NFO-Felder; Untertitel und Nur-URL-NFOs bleiben
    /// draußen — dafür gibt es `isArchivable(url:)`.
    public static func isArchivable(_ kind: Kind) -> Bool {
        switch kind {
        case .audio, .image, .ebook, .document, .sidecar: return true
        case .invoice, .playlist, .inspector: return false
        }
    }

    /// Untertitel und Nur-URL-NFOs tragen keine archivierbaren Felder.
    public static func isArchivable(url: URL) -> Bool {
        guard let format = try? detect(url), format.allowsArchiving else { return false }
        if format.kind != .sidecar { return true }
        return (try? KodiNFOFile.read(url: url).isURLOnly) == false
    }

    /// Endungsorientierte Zuordnung für Dateifilter und Formatabfragen.
    /// Beim Öffnen oder Schreiben zählt das Ergebnis von `detect`.
    public static func kind(of url: URL) -> Kind? {
        guard (try? LocalFile.requireAvailable(url)) != nil else { return nil }
        return extensionFormat(of: url)?.kind
    }

    /// Pfad der NFO-Sidecar zu einer Videodatei (`film.mkv` → `film.nfo`);
    /// nil, wenn die Datei kein Video ist oder keine NFO daneben liegt.
    public static func nfoURL(forVideo url: URL) -> URL? {
        guard nfoVideo.contains(url.pathExtension.lowercased()) else { return nil }
        let candidate = url.deletingPathExtension().appendingPathExtension(SidecarTool.nfoExtension)
        return FileManager.default.fileExists(atPath: candidate.path) ? candidate : nil
    }

    /// Das Video zu einer NFO (`film.nfo` → `film.mkv`, erste gefundene
    /// Video-Endung); nil, wenn keines daneben liegt. `tvshow.nfo` hat
    /// bauartbedingt keines.
    public static func videoURL(forNFO url: URL) -> URL? {
        guard SidecarTool.isNFO(url) else { return nil }
        let stem = url.deletingPathExtension()
        for ext in nfoVideo.sorted() {
            let candidate = stem.appendingPathExtension(ext)
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        return nil
    }

    /// Liefert die Identität, unter der die App dieselbe Datei wiedererkennt.
    /// `standardizedFileURL` räumt `.` und `..` auf, `resolvingSymlinksInPath`
    /// führt anschließend einen Unix-Symlink auf sein Ziel zurück. So erzeugen
    /// zwei Wege zu derselben Datei keinen zweiten Editor.
    public static func canonicalFileURL(_ url: URL) -> URL {
        url.standardizedFileURL.resolvingSymlinksInPath()
    }

    /// Verzeichnisse rekursiv auflösen, nur Medien-Dateien behalten, sortiert
    /// (Finder-artig, stabil).
    public static func expandMediaFiles(_ urls: [URL]) -> [URL] {
        expandDetectedFiles(urls).files.map(\.url)
    }

    public static func expandDetectedFiles(_ urls: [URL])
        -> (files: [DetectedFile], unavailable: [URL]) {
        var formats: [URL: DetectedFormat] = [:]
        var stamps: [URL: FileStamp] = [:]
        var unavailable: [URL] = []
        let fm = FileManager.default
        for url in urls {
            do {
                try LocalFile.requireAvailable(url)
                let canonical = canonicalFileURL(url)
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: canonical.path, isDirectory: &isDir) else { continue }
                if isDir.boolValue {
                    scanDirectory(canonical, into: &formats)
                } else if let stamp = FileStamp.current(of: canonical),
                          let format = try detectSelection(url, target: canonical) {
                    try FileStamp.requireUnchanged(stamp, at: canonical)
                    if url != canonical { try FileStamp.requireUnchanged(stamp, at: url) }
                    // Die explizite Probe gewinnt vor der Ordnerzuordnung.
                    // Bei derselben Datei bleibt ein widersprüchlicher Name
                    // auch dann geschützt, wenn beide Pfade ausgewählt wurden.
                    if stamps[canonical] != stamp || formats[canonical]?.hasExtensionMismatch != true {
                        formats[canonical] = format
                    }
                    stamps[canonical] = stamp
                }
            } catch TagError.notLocallyAvailable {
                unavailable.append(url)
            } catch {
                continue
            }
        }
        let sorted = hidingSidecars(of: Array(formats.keys), formats: formats).sorted {
            $0.path.localizedStandardCompare($1.path) == .orderedAscending
        }
        return (sorted.compactMap { url in
            formats[url].map { DetectedFile(url: url, format: $0, stamp: stamps[url]) }
        },
                unavailable)
    }

    private static func detectSelection(_ url: URL, target: URL) throws -> DetectedFormat? {
        let selected = try detect(url)
        guard url.pathExtension.lowercased() != target.pathExtension.lowercased(),
              selected?.hasExtensionMismatch != true else { return selected }
        let resolved = try detect(target)
        guard let format = selected ?? resolved else { return nil }
        if let selected, let resolved, !resolved.hasExtensionMismatch,
           selected.kind == resolved.kind, selected.subformat == resolved.subformat {
            return selected
        }
        return DetectedFormat(kind: format.kind, subformat: format.subformat,
                              detectionSource: .contentSniff, hasExtensionMismatch: true,
                              writeProTransport: format.writeProTransport)
    }

    private static func scanDirectory(_ directory: URL, into formats: inout [URL: DetectedFormat]) {
        guard let iterator = FileManager.default.enumerator(
            at: directory, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]
        ) else { return }
        for case let child as URL in iterator {
            let resource = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if resource?.isDirectory == true {
                if (try? LocalFile.requireAvailable(child)) == nil { iterator.skipDescendants() }
                continue
            }
            // Symlink-Endungen sagen nichts über das Ziel. Reguläre Dateien
            // ohne bekannte Endung bleiben schon vor jeder Inhaltsprobe draußen.
            let isLink = resource?.isSymbolicLink == true
            guard isLink || extensionKind(child.pathExtension.lowercased()) != nil else { continue }
            let target = isLink ? canonicalFileURL(child) : child.standardizedFileURL
            guard formats[target] == nil, (try? LocalFile.requireReadable(child)) != nil,
                  let format = extensionFormat(of: target) else { continue }
            formats[target] = format
        }
    }

    /// Entfernt `.xmp`-Dateien, deren Bild ebenfalls in der Liste steht: Die
    /// Sidecar wird über ihr Bild angezeigt und bearbeitet; als zweiter
    /// Eintrag könnte sie mit dem Bild-Editor um dieselbe Datei konkurrieren.
    /// Eine `.xmp` ohne Bild daneben bleibt als eigener Eintrag erhalten.
    /// Gleiche Regel für `.nfo` neben einem gelisteten Video: Der
    /// Video-Editor zeigt den NFO-Abschnitt. Untertitel bleiben eigene
    /// Einträge (sie teilen sich meist nicht einmal den Namen: `film.de.srt`).
    static func hidingSidecars(of files: [URL], formats: [URL: DetectedFormat] = [:]) -> [URL] {
        // Die Schreibweise einer Endung kann auf dem Volume unerheblich
        // sein (.XMP neben .nef). Der Index grenzt Kandidaten ein; bei einer
        // abweichenden Schreibweise entscheidet die echte Dateiidentität.
        var owners: [String: Set<URL>] = [:]
        for file in files {
            guard formats[file]?.hasExtensionMismatch != true else { continue }
            let ext = file.pathExtension.lowercased()
            let candidate: URL?
            if !isXMPSidecar(file), image.contains(ext) {
                candidate = sidecarURL(for: file)
            } else if nfoVideo.contains(ext) {
                candidate = file.deletingPathExtension().appendingPathExtension(SidecarTool.nfoExtension)
            } else {
                candidate = nil
            }
            if let candidate { owners[candidate.path.lowercased(), default: []].insert(candidate) }
        }
        return files.filter { file in
            guard formats[file]?.hasExtensionMismatch != true,
                  isXMPSidecar(file) || SidecarTool.isNFO(file),
                  let candidates = owners[file.path.lowercased()] else { return true }
            if candidates.contains(file) { return false }
            guard let stamp = FileStamp.current(of: file) else { return true }
            return !candidates.contains { candidate in
                FileStamp.current(of: candidate)?.hasSameFileIdentity(as: stamp) == true
            }
        }
    }
}
