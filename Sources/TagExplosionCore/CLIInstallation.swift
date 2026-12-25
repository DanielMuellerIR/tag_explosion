#if os(macOS)
// Sichere Verwaltung des Kommandozeilen-Links (`tagx`) für die macOS-App.
// Läuft ohne Rechteerhöhung und ohne Änderungen an Shell-Konfigurationsdateien.
// Jeder Verzeichnispfad wird komponentenweise mit O_NOFOLLOW geprüft; vorhandene
// abweichende Einträge werden niemals überschrieben, verdeckt oder gelöscht.
import Darwin
import Foundation

public enum CLIInstallation {
    public static let autoInstallDisabledDefaultsKey = "cliAutoInstallDisabled"
    public static let expectedBundleIdentifier = "io.github.danielmuellerir.tagexplosion"

    public enum Status: Equatable, Sendable {
        case installed(linkPath: String, cliPath: String)
        case notInstalled(cliPath: String, preferredDirectory: String)
        case conflict(existingPath: String, cliPath: String)
        case ineligible(reason: String, cliPath: String?)
        case failed(message: String, cliPath: String?)
    }

    public struct Configuration: Sendable {
        public var bundleURL: URL
        public var bundleIdentifier: String?
        public var homeDirectory: URL
        public var systemApplicationsDirectory: URL
        public var systemCandidateDirectories: [String]
        public var userCandidateDirectory: String

        public init(
            bundleURL: URL = Bundle.main.bundleURL,
            bundleIdentifier: String? = Bundle.main.bundleIdentifier,
            homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
            systemApplicationsDirectory: URL = URL(fileURLWithPath: "/Applications"),
            systemCandidateDirectories: [String] = ["/usr/local/bin", "/opt/homebrew/bin"],
            userCandidateDirectory: String? = nil
        ) {
            self.bundleURL = bundleURL
            self.bundleIdentifier = bundleIdentifier
            self.homeDirectory = homeDirectory
            self.systemApplicationsDirectory = systemApplicationsDirectory
            self.systemCandidateDirectories = systemCandidateDirectories
            self.userCandidateDirectory = userCandidateDirectory
                ?? homeDirectory.appendingPathComponent(".local/bin").path
        }
    }

    /// Prüft den aktuellen Link-Zustand ohne Dateisystemänderungen.
    public static func inspect(configuration: Configuration = .init()) -> Status {
        switch evaluateEligibility(configuration: configuration) {
        case .ineligible(let reason, let cliPath):
            return .ineligible(reason: reason, cliPath: cliPath)
        case .eligible(let cliPath, let candidates):
            switch scanCandidates(candidates, expectedTarget: cliPath, home: configuration.homeDirectory) {
            case .alreadyInstalled(let linkPath):
                return .installed(linkPath: linkPath, cliPath: cliPath)
            case .conflict(let existingPath):
                return .conflict(existingPath: existingPath, cliPath: cliPath)
            case .absent:
                let preferred = firstWritableDirectory(in: candidates, allowCreateUserDir: true,
                                                       userDirectory: configuration.userCandidateDirectory,
                                                       home: configuration.homeDirectory)
                    ?? configuration.userCandidateDirectory
                return .notInstalled(cliPath: cliPath, preferredDirectory: preferred)
            }
        }
    }

    /// Richtet den Link `tagx` exklusiv ein. Bereits exakt passende Links gelten
    /// als Erfolg; jeder abweichende Eintrag löst ohne Änderung einen Konflikt aus.
    @discardableResult
    public static func ensureInstalled(configuration: Configuration = .init()) -> Status {
        switch evaluateEligibility(configuration: configuration) {
        case .ineligible(let reason, let cliPath):
            return .ineligible(reason: reason, cliPath: cliPath)
        case .eligible(let cliPath, let candidates):
            switch scanCandidates(candidates, expectedTarget: cliPath, home: configuration.homeDirectory) {
            case .alreadyInstalled(let linkPath):
                return .installed(linkPath: linkPath, cliPath: cliPath)
            case .conflict(let existingPath):
                return .conflict(existingPath: existingPath, cliPath: cliPath)
            case .absent:
                for directory in candidates {
                    let isUserDir = (directory == configuration.userCandidateDirectory)
                    if isUserDir {
                        guard ensureSafeUserDirectory(directory, home: configuration.homeDirectory) else { continue }
                    }
                    guard let dirfd = openTrustedWritableDirectory(directory, home: configuration.homeDirectory) else { continue }
                    defer { close(dirfd) }
                    if symlinkat(cliPath, dirfd, "tagx") == 0 {
                        return .installed(linkPath: "\(directory)/tagx", cliPath: cliPath)
                    }
                    if errno == EEXIST {
                        if let existingTarget = readLinkInDirectory(dirfd, name: "tagx"),
                           existingTarget == cliPath {
                            return .installed(linkPath: "\(directory)/tagx", cliPath: cliPath)
                        }
                        return .conflict(existingPath: "\(directory)/tagx", cliPath: cliPath)
                    }
                }
                return .failed(
                    message: "No writable PATH directory available (/usr/local/bin, /opt/homebrew/bin, ~/.local/bin).",
                    cliPath: cliPath
                )
            }
        }
    }

    /// Entfernt ausschließlich einen exakt auf die aktuelle Installation zeigenden
    /// `tagx`-Symlink innerhalb der für genau diese Installation freigegebenen Ordner.
    @discardableResult
    public static func uninstall(configuration: Configuration = .init()) -> Status {
        guard case .eligible(let cliPath, let candidates) = evaluateEligibility(configuration: configuration) else {
            return inspect(configuration: configuration)
        }
        for directory in candidates {
            guard let dirfd = openTrustedWritableDirectory(directory, home: configuration.homeDirectory) else { continue }
            defer { close(dirfd) }
            guard let target = readLinkInDirectory(dirfd, name: "tagx"),
                  target == cliPath else { continue }
            _ = unlinkat(dirfd, "tagx", 0)
        }
        return inspect(configuration: configuration)
    }

    // MARK: - Interne Prüfungen

    private enum Eligibility {
        case eligible(cliPath: String, candidates: [String])
        case ineligible(reason: String, cliPath: String?)
    }

    private enum CandidateScan {
        case alreadyInstalled(String)
        case conflict(String)
        case absent
    }

    private static func evaluateEligibility(configuration: Configuration) -> Eligibility {
        let rawBundlePath = configuration.bundleURL.standardizedFileURL.path
        // Das App-Bundle selbst darf kein Symlink sein (verhindert Umleitung von /Applications → ~/Applications).
        var bundleStat = stat()
        guard lstat(rawBundlePath, &bundleStat) == 0,
              (bundleStat.st_mode & S_IFMT) == S_IFDIR else {
            return .ineligible(reason: "App bundle is missing or a symbolic link.", cliPath: nil)
        }

        let canonicalBundle = canonicalPath(rawBundlePath)
        let cliPath = URL(fileURLWithPath: canonicalBundle)
            .appendingPathComponent("Contents/MacOS/tagx").path

        if let id = configuration.bundleIdentifier, id != expectedBundleIdentifier {
            return .ineligible(reason: "Unexpected bundle identifier.", cliPath: nil)
        }
        if canonicalBundle.hasPrefix("/Volumes/")
            || canonicalBundle.contains("/AppTranslocation/") {
            return .ineligible(reason: "App is running from a temporary or mounted location.", cliPath: nil)
        }

        // Zuordnung System vs. Benutzer anhand des unaufgelösten Standardpfads UND
        // anschließender Übereinstimmung mit dem kanonischen Pfad: Ein Symlink unter
        // /Applications kann so niemals ein privates Bundle zu Systemrechten aufwerten.
        let expectedSystemRaw = configuration.systemApplicationsDirectory
            .appendingPathComponent("TagExplosion.app").standardizedFileURL.path
        let expectedUserRaw = configuration.homeDirectory
            .appendingPathComponent("Applications/TagExplosion.app").standardizedFileURL.path
        let expectedSystemCanonical = canonicalPath(expectedSystemRaw)
        let expectedUserCanonical = canonicalPath(expectedUserRaw)

        let candidates: [String]
        if rawBundlePath == expectedSystemRaw && canonicalBundle == expectedSystemCanonical {
            candidates = configuration.systemCandidateDirectories + [configuration.userCandidateDirectory]
        } else if rawBundlePath == expectedUserRaw && canonicalBundle == expectedUserCanonical {
            candidates = [configuration.userCandidateDirectory]
        } else {
            return .ineligible(
                reason: "Install Tag Explosion in /Applications or ~/Applications to enable automatic CLI linking.",
                cliPath: isRegularExecutableFile(cliPath) ? cliPath : nil
            )
        }

        guard isRegularExecutableFile(cliPath) else {
            return .ineligible(reason: "Bundled tagx binary is missing or not executable.", cliPath: nil)
        }
        return .eligible(cliPath: cliPath, candidates: candidates)
    }

    private static func scanCandidates(_ candidates: [String], expectedTarget: String, home: URL) -> CandidateScan {
        for directory in candidates {
            guard let dirfd = openTrustedDirectory(directory, home: home, requireWritable: false) else {
                // Nicht existierendes Verzeichnis überspringen; unsicheres Verzeichnis beim Schreiben ablehnen.
                continue
            }
            defer { close(dirfd) }
            var st = stat()
            if fstatat(dirfd, "tagx", &st, AT_SYMLINK_NOFOLLOW) != 0 {
                continue
            }
            if (st.st_mode & S_IFMT) == S_IFLNK,
               let target = readLinkInDirectory(dirfd, name: "tagx"),
               target == expectedTarget {
                return .alreadyInstalled("\(directory)/tagx")
            }
            // Jeder abweichende Eintrag (fremde Datei, Verzeichnis, anderer/defekter Symlink): Konflikt.
            return .conflict("\(directory)/tagx")
        }
        return .absent
    }

    private static func isRegularExecutableFile(_ path: String) -> Bool {
        var st = stat()
        guard lstat(path, &st) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFREG && access(path, X_OK) == 0
    }

    private static func canonicalPath(_ path: String) -> String {
        if let resolved = realpath(path, nil) {
            defer { free(resolved) }
            return String(cString: resolved)
        }
        return URL(fileURLWithPath: path).standardizedFileURL.path
    }

    private static func readLinkInDirectory(_ dirfd: Int32, name: String) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = readlinkat(dirfd, name, &buffer, buffer.count - 1)
        guard length > 0 else { return nil }
        buffer[length] = 0
        return String(decoding: buffer.prefix(length).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    private static func firstWritableDirectory(
        in candidates: [String],
        allowCreateUserDir: Bool,
        userDirectory: String,
        home: URL
    ) -> String? {
        for directory in candidates {
            if let fd = openTrustedWritableDirectory(directory, home: home) {
                close(fd)
                return directory
            }
            if allowCreateUserDir && directory == userDirectory {
                return directory
            }
        }
        return nil
    }

    private static func openTrustedWritableDirectory(_ path: String, home: URL) -> Int32? {
        openTrustedDirectory(path, home: home, requireWritable: true)
    }

    private static func cleanAbsolutePathWithoutParentTraversal(_ rawPath: String) -> String? {
        guard rawPath.hasPrefix("/") else { return nil }
        let parts = rawPath.split(separator: "/").map(String.init)
        guard !parts.contains("..") else { return nil }
        let filtered = parts.filter { !$0.isEmpty && $0 != "." }
        return "/" + filtered.joined(separator: "/")
    }

    /// Übersetzt ausschließlich das Benutzer-Home sowie bekannte, root-kontrollierte
    /// macOS-Systempräfixe (`/var`, `/tmp`, `/etc` → `/private/...`), ohne Symlinks
    /// in den eigentlichen Kandidaten- oder Benutzerkomponenten aufzulösen.
    private static func normalizeCandidatePath(_ rawPath: String, home: URL) -> String? {
        guard let clean = cleanAbsolutePathWithoutParentTraversal(rawPath) else { return nil }
        if let cleanHome = cleanAbsolutePathWithoutParentTraversal(home.path),
           clean == cleanHome || clean.hasPrefix(cleanHome + "/") {
            let canonicalHome = canonicalPath(cleanHome)
            return canonicalHome + clean.dropFirst(cleanHome.count)
        }
        for (prefix, target) in [("/var", "/private/var"), ("/tmp", "/private/tmp"), ("/etc", "/private/etc")] {
            guard clean == prefix || clean.hasPrefix(prefix + "/") else { continue }
            var st = stat()
            if lstat(prefix, &st) == 0,
               (st.st_mode & S_IFMT) == S_IFLNK,
               st.st_uid == 0,
               canonicalPath(prefix) == target {
                return target + clean.dropFirst(prefix.count)
            }
        }
        return clean
    }

    /// Öffnet die gesamte Pfadkette ab `/` komponentenweise über Deskriptoren (`openat`
    /// mit `O_NOFOLLOW`), prüft Eigentümer und fehlende Welt-Schreibbarkeit auf jeder
    /// Komponente (Sticky-Bit gilt nur für root-eigene Zwischenverzeichnisse, niemals
    /// am Zielordner) und wertet Schreibrechte am geöffneten Deskriptor aus.
    private static func openTrustedDirectory(_ rawPath: String, home: URL, requireWritable: Bool) -> Int32? {
        guard let normalized = normalizeCandidatePath(rawPath, home: home),
              normalized.hasPrefix("/") else { return nil }
        let components = normalized.split(separator: "/").map(String.init)
        guard !components.isEmpty else { return nil }
        var fd = open("/", O_RDONLY | O_DIRECTORY)
        guard fd >= 0 else { return nil }

        let euid = geteuid()
        for (index, component) in components.enumerated() {
            let isLeaf = (index == components.count - 1)
            let next = openat(fd, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
            close(fd)
            guard next >= 0 else { return nil }
            var st = stat()
            guard fstat(next, &st) == 0 else {
                close(next)
                return nil
            }
            let ownerOK = (st.st_uid == euid || st.st_uid == 0)
            let worldWritable = (st.st_mode & S_IWOTH) != 0
            let stickyRootIntermediate = !isLeaf && st.st_uid == 0 && (st.st_mode & S_ISVTX) != 0
            guard ownerOK, (!worldWritable || stickyRootIntermediate) else {
                close(next)
                return nil
            }
            fd = next
        }

        if requireWritable {
            var st = stat()
            guard fstat(fd, &st) == 0 else {
                close(fd)
                return nil
            }
            // Schreibrecht am geöffneten Deskriptor prüfen statt erneut pfadbasiert über `access`.
            let writable = (faccessat(fd, ".", W_OK | X_OK, AT_EACCESS) == 0)
            guard writable else {
                close(fd)
                return nil
            }
        }
        return fd
    }

    /// Legt `~/.local/bin` innerhalb `home` komponentenweise descriptor-relativ an,
    /// ohne Symlinks zu folgen.
    private static func ensureSafeUserDirectory(_ directory: String, home: URL) -> Bool {
        guard let cleanHome = cleanAbsolutePathWithoutParentTraversal(home.path),
              let target = normalizeCandidatePath(directory, home: home) else { return false }
        let homePath = canonicalPath(cleanHome)
        guard target == homePath || target.hasPrefix(homePath + "/") else { return false }

        guard var fd = openTrustedDirectory(homePath, home: home, requireWritable: false) else { return false }
        let euid = geteuid()
        let relative = String(target.dropFirst(homePath.count))
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        for component in relative.split(separator: "/").map(String.init) {
            var next = openat(fd, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
            if next < 0 && errno == ENOENT {
                guard mkdirat(fd, component, 0o755) == 0 else {
                    close(fd)
                    return false
                }
                next = openat(fd, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
            }
            close(fd)
            guard next >= 0 else { return false }
            var st = stat()
            guard fstat(next, &st) == 0,
                  st.st_uid == euid,
                  (st.st_mode & S_IWOTH) == 0 else {
                close(next)
                return false
            }
            fd = next
        }
        close(fd)
        return true
    }
}
#endif
