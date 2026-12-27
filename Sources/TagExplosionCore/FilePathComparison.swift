import Foundation

/// Vergleichsregeln für bestehende und geplante Dateipfade.
/// Bei unbekannter Groß-/Kleinschreibung bleiben Namen unterscheidbar.
enum FilePathComparison {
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

    static func parentDirectoryPath(rawRoot: String, components: [String], count: Int) -> String {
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

    static func platformCaseSensitivity(_ path: String) -> Bool? {
        #if os(Windows)
        return WindowsPlatform.directoryCaseSensitivity(URL(fileURLWithPath: path, isDirectory: true))
        #else
        return true
        #endif
    }

    static func canonicalPathKey(_ path: String) -> String {
        #if os(Windows)
        return canonicalPathKey(path, caseSensitivity: platformCaseSensitivity)
        #else
        return path
        #endif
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
}
