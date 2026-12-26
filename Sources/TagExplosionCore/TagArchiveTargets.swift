import Foundation

extension TagArchiveIO {
    /// Quelldateien bleiben den Archiveinträgen zugeordnet; die Zugriffsliste
    /// enthält zusätzlich Sidecars und dient Freigabe und Konfliktschutz.
    public struct TargetPlan: Sendable {
        public let sourcesByArchivePath: [String: URL]
        public let accessURLsByArchivePath: [String: [URL]]
        public let accessURLs: [URL]
    }

    /// Prüft ein Archiv vollständig und liefert seine Ziel-URLs in einer
    /// einheitlichen Form. Die App kann damit vor dem ersten Schreibzugriff
    /// feststellen, welche bereits geöffneten Editoren betroffen wären.
    /// Auch fehlende Ziele stehen in der Liste: Sie sind Teil des Archivs,
    /// können aber naturgemäß keinem geöffneten Eintrag entsprechen.
    public static func validatedTargets(_ archive: TagArchive,
                                        relativeTo baseDirectory: URL,
                                        allowExternalTargets: Bool = false) throws -> [URL] {
        try validatedTargetPlan(archive, relativeTo: baseDirectory,
                                allowExternalTargets: allowExternalTargets).accessURLs
    }

    public static func validatedTargetPlan(_ archive: TagArchive,
                                           relativeTo baseDirectory: URL,
                                           allowExternalTargets: Bool = false) throws -> TargetPlan {
        try validate(archive)
        let targets = try validateResolvedEntries(
            archive, relativeTo: baseDirectory,
            allowExternalTargets: allowExternalTargets
        )
        return TargetPlan(
            sourcesByArchivePath: Dictionary(uniqueKeysWithValues: zip(archive.files.map(\.path), targets.map(\.url))),
            accessURLsByArchivePath: Dictionary(uniqueKeysWithValues: zip(archive.files.map(\.path), targets.map(\.accessURLs))),
            accessURLs: targets.flatMap(\.accessURLs))
    }

    /// Aus einer bereits vollständig aufgelösten Zielliste die Ziele außerhalb
    /// des Archivordners bestimmen. CLI/App zeigen diese Liste vor der Freigabe.
    public static func externalTargets(_ targets: [URL],
                                       relativeTo baseDirectory: URL) -> [URL] {
        let canonicalBase = MediaFormats.canonicalFileURL(baseDirectory)
        return targets.filter { !isDescendant($0, of: canonicalBase) }
    }

    /// Prüft zusätzlich den bereits vorhandenen Zielbestand. Erst hier ist
    /// erkennbar, ob ein E-Book-Eintrag auf ein PDF zeigt: PDFs besitzen keine
    /// Cover, daher wäre selbst ein leeres Cover-Array dort widersprüchlich.
    /// Diese Vorprüfung bleibt vor der Import-Schleife und damit vor jeder Mutation.
    static func validateResolvedEntries(
        _ archive: TagArchive,
        relativeTo baseDirectory: URL,
        allowExternalTargets: Bool,
        validateCapabilities: Bool = true
    ) throws -> [ValidatedTarget] {
        let canonicalBase = MediaFormats.canonicalFileURL(baseDirectory)
        var canonicalPaths: Set<String> = []
        var diskIdentities: Set<DiskIdentity> = []
        // Auch fehlende Ziele haben einen Pfad; bei vorhandenen Dateien
        // fängt die zweite Menge zusätzlich Hardlinks ab.
        func insertTargetIdentity(_ identity: FileIdentity) -> Bool {
            let uniquePath = canonicalPaths.insert(Self.canonicalPathKey(identity.canonicalPath)).inserted
            let uniqueFile = identity.diskIdentity.map { diskIdentities.insert($0).inserted } ?? true
            return uniquePath && uniqueFile
        }

        var targets: [ValidatedTarget] = []
        for entry in archive.files {
            let resolved = resolve(path: entry.path, in: baseDirectory)
            try LocalFile.requireAvailable(resolved)
            let url = MediaFormats.canonicalFileURL(resolved)
            guard allowExternalTargets || isDescendant(url, of: canonicalBase) else {
                throw TagArchiveError.externalTargetRequiresApproval(
                    path: entry.path, resolvedPath: url.path)
            }
            let exists = FileManager.default.fileExists(atPath: url.path)
            let stamp = exists ? FileStamp.current(of: url) : nil
            if exists && stamp == nil { throw TagError.cannotOpen(path: url.path) }
            let existingFormat: DetectedFormat?
            if exists {
                let unsupported = TagArchiveError.inconsistentEntry(
                    path: entry.path, detail: "target file does not support tag archive changes")
                if resolved.pathExtension.lowercased() != url.pathExtension.lowercased() {
                    do {
                        try MediaFormats.requireWritable(resolved, kind: entry.kind, expecting: stamp)
                    } catch TagError.readOnly {
                        throw unsupported
                    }
                }
                guard let format = try MediaFormats.detect(url), format.kind == entry.kind,
                      format.allowsArchiving else { throw unsupported }
                existingFormat = format
            } else {
                existingFormat = nil
            }

            // Pfad und Identität werden in derselben Validierungsrunde erfasst
            // und gemeinsam bis zum Schreibweg getragen. Ein später frisch
            // erhobener Stempel könnte bereits zu einer untergeschobenen Datei
            // gehören und wäre als Ausgangsbeweis wertlos.
            guard insertTargetIdentity(FileIdentity(url, validatedStamp: stamp)) else {
                throw TagArchiveError.inconsistentEntry(
                    path: entry.path, detail: "different paths resolve to the same target")
            }
            var destination: ImageWriteDestination?
            var destinationState: FileState = .unknown
            if entry.kind == .image, exists {
                let chosen = ExifTool.writeDestination(for: url, preferSidecar: false)
                let canonical = MediaFormats.canonicalFileURL(chosen.url)
                destinationState = FileState.current(of: chosen.url)
                guard allowExternalTargets || isDescendant(canonical, of: canonicalBase) else {
                    throw TagArchiveError.externalTargetRequiresApproval(path: entry.path, resolvedPath: canonical.path)
                }
                if canonical != url { try MediaFormats.requireUnprotectedDestination(chosen.url) }
                destination = ImageWriteDestination(url: canonical, reason: chosen.reason)
                if canonical != url, !insertTargetIdentity(FileIdentity(canonical)) {
                    throw TagArchiveError.inconsistentEntry(path: entry.path, detail: "different entries share a write target")
                }
            }
            targets.append(ValidatedTarget(url: url, stamp: stamp, destination: destination, destinationState: destinationState))

            guard validateCapabilities, let existingFormat else { continue }
            if entry.kind == .audio {
                let file = try TagFile(url: url)
                defer { file.close() }
                if entry.chapters != nil, !file.supportsChapters { throw TagError.chaptersUnsupported(path: url.path) }
                if entry.syncedLyrics != nil || entry.lyricsLanguage != nil || entry.syncedLyricsLanguage != nil,
                   !file.supportsSyncedLyrics { throw TagError.syncedLyricsUnsupported(path: url.path) }
            }
            if entry.kind == .ebook, let artworks = entry.artworks {
                guard EbookTool.supportsCover(url: url, format: existingFormat) else {
                    throw TagArchiveError.inconsistentEntry(
                        path: entry.path, detail: "the target ebook format does not support covers")
                }
                // Ein bereits coverfreies Buch erfüllt den leeren Sollzustand.
                // Nur eine tatsächlich erforderliche Löschung braucht Backend-Unterstützung.
                if artworks.isEmpty, !EbookTool.supportsCoverRemoval(url: url, format: existingFormat),
                   try EbookTool.readCover(url: url, format: existingFormat) != nil {
                    throw TagArchiveError.inconsistentEntry(
                        path: entry.path,
                        detail: "the target ebook backend cannot safely remove covers")
                }
            }
            // PDF und AZW3 haben keinen verlässlich schreibbaren Serien-Ort.
            // Ein Archiv mit Serienwunsch für diese Formate würde deshalb
            // "Erfolg" melden, ohne den Wert zu schreiben — besser vorab
            // ablehnen (dieselbe Regel wie `tagx ebook set`).
            if entry.kind == .ebook, let ebook = entry.ebook,
               !EbookTool.supportsSeries(url: url, format: existingFormat),
               !ebook.series.isEmpty || !ebook.seriesIndex.isEmpty {
                throw TagArchiveError.inconsistentEntry(
                    path: entry.path,
                    detail: "the target ebook format cannot store a series")
            }
        }
        return targets
    }

    /// Zerlegt einen Pfad in normalisierten Volume-/UNC-Root und relative
    /// Pfadkomponenten. Funktioniert plattformunabhängig auch für Unit-Tests;
    /// auf POSIX bleibt `\` als reguläres Dateinamenszeichen erhalten, solange
    /// kein Windows-Laufwerks-/UNC-Präfix vorliegt.
    static func splitVolumeAndComponents(_ path: String) -> (root: String, rawRoot: String, components: [String]) {
        #if os(Windows)
        let normalized = path.replacingOccurrences(of: "\\", with: "/")
        #else
        let normalized = windowsVolumeRoot(of: path) != nil
            ? path.replacingOccurrences(of: "\\", with: "/")
            : path
        #endif
        if let root = windowsVolumeRoot(of: normalized) {
            if root.hasPrefix("//") {
                let parts = normalized.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
                let rawRoot = parts.count >= 2 ? "//\(parts[0])/\(parts[1])" : root
                let rest = parts.count > 2 ? Array(parts.dropFirst(2)) : []
                return (root, rawRoot, rest)
            } else {
                // Laufwerkspfad ("/C:/..." oder "C:/...")
                var trimmed = normalized
                if trimmed.hasPrefix("/") { trimmed.removeFirst() }
                let drive = String(trimmed.prefix(2))
                let remainder = trimmed.dropFirst(2)
                let rest = remainder.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
                return (root, drive, rest)
            }
        }
        let rest = normalized.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        return ("", "", rest)
    }

    private static func parentDirectoryPath(rawRoot: String, components: [String], count: Int) -> String {
        let prefix = components.prefix(count).joined(separator: "/")
        if rawRoot.isEmpty {
            return prefix.isEmpty ? "/" : "/\(prefix)"
        }
        if rawRoot.hasPrefix("//") {
            return prefix.isEmpty ? rawRoot : "\(rawRoot)/\(prefix)"
        }
        return prefix.isEmpty ? "\(rawRoot)/" : "\(rawRoot)/\(prefix)"
    }

    /// Vergleicht zwei Pfadkomponenten im jeweiligen Elternverzeichnis unter
    /// Beachtung der tatsächlichen NTFS-Case-Sensitivität (fail-closed: bei
    /// `true` oder `nil` ist exakte Schreibweise erforderlich).
    static func componentsMatch(
        _ left: String,
        _ right: String,
        parentPath: String,
        caseSensitivity: (String) -> Bool?
    ) -> Bool {
        if left == right { return true }
        guard left.caseInsensitiveCompare(right) == .orderedSame else { return false }
        return caseSensitivity(parentPath) == false
    }

    static func canonicalPathKey(
        _ path: String,
        caseSensitivity: (String) -> Bool?
    ) -> String {
        let split = splitVolumeAndComponents(path)
        var resultComponents: [String] = []
        resultComponents.reserveCapacity(split.components.count)
        for index in split.components.indices {
            let component = split.components[index]
            let parent = parentDirectoryPath(rawRoot: split.rawRoot, components: split.components, count: index)
            if caseSensitivity(parent) == false {
                resultComponents.append(component.lowercased())
            } else {
                resultComponents.append(component)
            }
        }
        if split.root.isEmpty {
            return "/" + resultComponents.joined(separator: "/")
        }
        if split.root.hasPrefix("//") {
            return resultComponents.isEmpty ? split.root : "\(split.root)/\(resultComponents.joined(separator: "/"))"
        }
        return "/\(split.root)/\(resultComponents.joined(separator: "/"))"
    }

    static func isDescendantPath(
        _ targetPath: String,
        of basePath: String,
        caseSensitivity: (String) -> Bool?
    ) -> Bool {
        let target = splitVolumeAndComponents(targetPath)
        let base = splitVolumeAndComponents(basePath)
        guard target.root == base.root, target.components.count > base.components.count else {
            return false
        }
        for index in base.components.indices {
            let parent = parentDirectoryPath(rawRoot: base.rawRoot, components: base.components, count: index)
            guard componentsMatch(base.components[index], target.components[index], parentPath: parent, caseSensitivity: caseSensitivity) else {
                return false
            }
        }
        return true
    }

    private static func platformCaseSensitivity(_ path: String) -> Bool? {
        #if os(Windows)
        return WindowsPlatform.directoryCaseSensitivity(URL(fileURLWithPath: path, isDirectory: true))
        #else
        return true
        #endif
    }

    private static func canonicalPathKey(_ path: String) -> String {
        #if os(Windows)
        return canonicalPathKey(path, caseSensitivity: platformCaseSensitivity)
        #else
        return path
        #endif
    }

    private static func isDescendant(_ target: URL, of base: URL) -> Bool {
        #if os(Windows)
        return isDescendantPath(
            target.standardizedFileURL.path,
            of: base.standardizedFileURL.path,
            caseSensitivity: platformCaseSensitivity
        )
        #else
        let basePath = base.standardizedFileURL.path
        let prefix = basePath.hasSuffix("/") ? basePath : basePath + "/"
        return target.standardizedFileURL.path.hasPrefix(prefix)
        #endif
    }

    /// Stellt vor dem Lesen sicher, dass das atomar geschriebene JSON nicht
    /// dieselbe Datei wie ein Eingabemedium ersetzt. Kanonische Pfade decken
    /// relative Pfade und Symlinks ab; dev/inode erkennt vorhandene Hardlinks.
    public static func validateExportDestination(files: [URL], destination: URL) throws {
        let destinationIdentity = FileIdentity(destination)
        for file in files {
            if destinationIdentity.resolvesToSameTarget(as: FileIdentity(file)) {
                throw TagArchiveError.exportDestinationMatchesInput(
                    input: file.path, destination: destination.path)
            }
        }
    }

    struct ValidatedTarget {
        let url: URL
        /// nil bedeutet: Das Ziel fehlte während der vollständigen Vorprüfung.
        let stamp: FileStamp?
        let destination: ImageWriteDestination?
        let destinationState: FileState

        var accessURLs: [URL] {
            guard let destination, destination.url != url else { return [url] }
            return [url, destination.url]
        }

        func requireCurrentDestination() throws {
            guard let destination else { return }
            let current = ExifTool.writeDestination(for: url, preferSidecar: false)
            guard current.reason == destination.reason,
                  MediaFormats.canonicalFileURL(current.url) == destination.url else {
                throw TagArchiveError.targetChangedAfterValidation(path: url.path)
            }
            try destinationState.requireUnchanged(at: current.url)
        }
    }

    private struct DiskIdentity: Hashable {
        let device: UInt64
        let inode: UInt64
    }

    /// Ein fehlendes Ziel hat nur einen Pfad. Hardlinks lassen sich erst
    /// vergleichen, wenn beide Dateien existieren.
    private struct FileIdentity {
        let canonicalPath: String
        let stamp: FileStamp?

        var diskIdentity: DiskIdentity? {
            guard let device = stamp?.device, let inode = stamp?.inode else { return nil }
            return DiskIdentity(device: device, inode: inode)
        }

        init(_ url: URL) {
            canonicalPath = url.standardizedFileURL.resolvingSymlinksInPath().path
            stamp = FileStamp.current(of: url)
        }

        init(_ url: URL, validatedStamp: FileStamp?) {
            canonicalPath = url.standardizedFileURL.resolvingSymlinksInPath().path
            stamp = validatedStamp
        }

        /// Zwei Pfade bezeichnen dasselbe Ziel, wenn ihr kanonischer Pfad
        /// gleich ist ODER beide vorhandenen Dateien dieselbe Inode besitzen.
        /// Diese Ziel-Deduplizierung ist bewusst etwas anderes als die Frage,
        /// ob eine Datei seit der Prüfung unverändert blieb: Dort darf derselbe
        /// Pfad niemals eine neue Inode legitimieren.
        func resolvesToSameTarget(as other: FileIdentity) -> Bool {
            #if os(Windows)
            if canonicalPath.caseInsensitiveCompare(other.canonicalPath) == .orderedSame { return true }
            #else
            if canonicalPath == other.canonicalPath { return true }
            #endif
            guard let stamp, let otherStamp = other.stamp else { return false }
            return stamp.hasSameFileIdentity(as: otherStamp)
        }
    }

    /// Relativen Archiv-Pfad gegen das JSON-Verzeichnis auflösen.
    /// (Bewusst NICHT `URL(fileURLWithPath:relativeTo:)` — ohne Verzeichnis-
    /// Slash am Basis-URL landet der Pfad sonst NEBEN dem Ordner.)
    public static func resolve(path: String, in baseDirectory: URL) -> URL {
        baseDirectory.appendingPathComponent(path).standardizedFileURL
    }

    /// Erkennt den Windows-Laufwerks- oder UNC-Root eines Pfads (`c:` bzw.
    /// `//server/share`), damit laufwerksübergreifende Pfade (z. B. `C:` → `E:`
    /// auf einem exFAT-Medium) nie zu ungültigen relativen `../../`-Pfaden
    /// zusammengebaut werden.
    static func windowsVolumeRoot(of path: String) -> String? {
        let normalized = path.replacingOccurrences(of: "\\", with: "/")
        let stripped = normalized.hasPrefix("/") && normalized.count >= 3
            && normalized[normalized.index(after: normalized.startIndex)].isLetter
            && normalized[normalized.index(normalized.startIndex, offsetBy: 2)] == ":"
            ? String(normalized.dropFirst())
            : normalized
        if stripped.count >= 2 {
            let first = stripped[stripped.startIndex]
            let second = stripped[stripped.index(after: stripped.startIndex)]
            if first.isLetter && second == ":" {
                return "\(first.lowercased()):"
            }
        }
        if normalized.hasPrefix("//") {
            let parts = normalized.dropFirst(2).split(separator: "/", omittingEmptySubsequences: true)
            if parts.count >= 2 {
                return "//\(parts[0].lowercased())/\(parts[1].lowercased())"
            }
        }
        return nil
    }

    /// Relativer POSIX-Pfad von `base` zu `file` (mit ".." falls nötig), oder
    /// `nil`, wenn beide Pfade auf verschiedenen Windows-Laufwerken bzw.
    /// unterschiedlichen UNC-Freigaben liegen.
    static func tryRelativePath(
        of filePath: String,
        to basePath: String,
        caseSensitivity: (String) -> Bool?
    ) -> String? {
        let file = splitVolumeAndComponents(filePath)
        let base = splitVolumeAndComponents(basePath)
        guard file.root == base.root else { return nil }
        var common = 0
        while common < min(file.components.count, base.components.count) {
            let parent = parentDirectoryPath(rawRoot: base.rawRoot, components: base.components, count: common)
            guard componentsMatch(base.components[common], file.components[common], parentPath: parent, caseSensitivity: caseSensitivity) else {
                break
            }
            common += 1
        }
        let ups = Array(repeating: "..", count: base.components.count - common)
        return (ups + file.components[common...]).joined(separator: "/")
    }

    static func tryRelativePath(of file: URL, to base: URL) -> String? {
        tryRelativePath(
            of: file.standardizedFileURL.path,
            to: base.standardizedFileURL.path,
            caseSensitivity: platformCaseSensitivity
        )
    }

    /// Relativer POSIX-Pfad von `base` zu `file` (mit ".." falls nötig).
    static func relativePath(of file: URL, to base: URL) -> String {
        tryRelativePath(of: file, to: base) ?? file.standardizedFileURL.path
    }
}
