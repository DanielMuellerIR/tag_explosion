import Foundation
import TagExplosionCore

public enum FinderMedia: Sendable {
    case audio, video

    public static let appID = "io.github.danielmuellerir.tagexplosion"
    public static let helperID = appID + ".finder"

    static func requiresDecoder(_ url: URL) -> Bool {
        ["mkv", "webm"].contains(url.pathExtension.lowercased())
    }

    public static func kind(for url: URL) -> FinderMedia? {
        guard url.isFileURL, !url.hasDirectoryPath else { return nil }
        let ext = url.pathExtension.lowercased()
        // MP4 gehört im Editor auch zu Audio. Hier entscheidet die Videospur
        // beim Laden, welche Ansicht das Fenster braucht.
        if requiresDecoder(url) || ["mov", "mp4", "m4v"].contains(ext) { return .video }
        guard MediaFormats.audio.contains(ext), !MediaFormats.tracker.contains(ext) else { return nil }
        return .audio
    }

    /// Zeitsprünge bei laufender oder pausierter Wiedergabe: ←/→ springen ±10 s, ⌘↓/⌘↑ springen ±60 s.
    /// Einfache ↑/↓-Tasten bleiben frei, damit der Finder zur vorigen/nächsten Datei navigiert.
    public static func jump(key: Int, command: Bool = false, showing: FinderMedia?) -> Double? {
        guard showing != nil else { return nil }
        switch (key, command) {
        case (123, false): return -10
        case (124, false): return 10
        case (125, true): return -60
        case (126, true): return 60
        default: return nil
        }
    }

    /// ⌘0 (Haupttastatur 29 oder Ziffernblock 82) setzt die Videofenstergröße auf Standard zurück.
    public static func isResetSizeKey(key: Int, command: Bool, showing: FinderMedia?) -> Bool {
        guard showing == .video, command else { return false }
        return key == 29 || key == 82
    }

    public static func target(from time: Double, offset: Double, duration: Double) -> Double? {
        guard time.isFinite, duration.isFinite, duration > 0 else { return nil }
        return min(duration, max(0, time + offset))
    }
}
