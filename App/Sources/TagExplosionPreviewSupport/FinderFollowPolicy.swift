import Foundation
import TagExplosionCore

/// Aktuell im Finder ausgewählte, lokale und prüfbare Mediendatei samt Dateistempel.
public struct FinderSelectedMedia: Sendable, Equatable {
    public let url: URL
    public let stamp: FileStamp

    public init(url: URL, stamp: FileStamp) {
        self.url = url
        self.stamp = stamp
    }
}

/// Differenzierte Beobachtung der Finder-Auswahl für die Nachführung.
public enum FinderSelectionObservation: Sendable, Equatable {
    case media(FinderSelectedMedia)
    case nonMedia(textFocus: Bool)
    case selectedRowUnavailable
    case emptySelection
    case noStandardWindow
    /// Vorübergehender AX- oder Dateisystemfehler. `fileViewFocused == true`
    /// belegt, dass in genau dieser Abfrage `AXOutline` oder `AXList` (kein
    /// Textfeld) fokussiert war und erst das Lesen der Zeile/Datei stockte.
    case busy(fileViewFocused: Bool)
}

/// Entscheidung der Nachführung für das sichtbare Vorschaufenster.
public enum FinderFollowDecision: Sendable, Equatable {
    case keep
    case confirmSoon
    case switchTo(FinderSelectedMedia)
    case close
}

/// Zustandslose Regeln für die Nachführung der Finder-Auswahl, getrennt testbar
/// ohne laufenden Finder oder AX-Sitzung.
public struct FinderFollowPolicy: Sendable {
    private var pendingSwitch: FinderSelectedMedia?
    private var nonMediaCount = 0
    private var emptySelectionCount = 0
    private var noWindowCount = 0

    public init() {}

    public mutating func reset() {
        pendingSwitch = nil
        nonMediaCount = 0
        emptySelectionCount = 0
        noWindowCount = 0
    }

    public mutating func step(
        observation: FinderSelectionObservation,
        mode: FinderMedia,
        current: FinderSelectedMedia
    ) -> FinderFollowDecision {
        switch observation {
        case .busy:
            // Vorübergehend langsamer Finder oder recycelte AX-Zeile während
            // Dateiänderungen im Ordner: laufende Vorschau nie abbrechen.
            return .keep

        case .selectedRowUnavailable:
            // Eine einzelne Zeile ist im aktiven Dateibereich markiert, aber
            // z. B. durch neue Dateien aus dem sichtbaren Ausschnitt gerutscht.
            reset()
            return .keep

        case .emptySelection:
            pendingSwitch = nil
            nonMediaCount = 0
            noWindowCount = 0
            // Video toleriert rund zwei Sekunden durchgehend leere Auswahl.
            // Eine wieder markierte, noch nicht lesbare Zeile setzt die Frist zurück.
            emptySelectionCount += 1
            let limit = mode == .video ? 24 : 6
            return emptySelectionCount >= limit ? .close : .keep

        case .noStandardWindow:
            pendingSwitch = nil
            nonMediaCount = 0
            emptySelectionCount = 0
            noWindowCount += 1
            return noWindowCount >= 3 ? .close : .confirmSoon

        case .nonMedia(let textFocus):
            pendingSwitch = nil
            emptySelectionCount = 0
            noWindowCount = 0
            if textFocus || mode == .audio {
                return .close
            }
            nonMediaCount += 1
            return nonMediaCount >= 2 ? .close : .confirmSoon

        case .media(let next):
            nonMediaCount = 0
            emptySelectionCount = 0
            noWindowCount = 0
            if next == current {
                pendingSwitch = nil
                return .keep
            }
            if mode == .audio {
                pendingSwitch = nil
                return .switchTo(next)
            }
            // Bei laufendem Video einen Wechsel erst nach zweiter bestätigter
            // Abfrage übernehmen, damit ein einzelner Ausreißer beim
            // Ordner-Neuladen den Film nicht ersetzt.
            if pendingSwitch == next {
                pendingSwitch = nil
                return .switchTo(next)
            }
            pendingSwitch = next
            return .confirmSoon
        }
    }
}

public extension FinderSelectionObservation {
    func allowsPlaybackControl(visible: FinderSelectedMedia, command: Bool) -> Bool {
        switch self {
        case .media(let current):
            return current == visible || (command && FinderMedia.kind(for: current.url) != nil)
        case .selectedRowUnavailable, .emptySelection, .busy(fileViewFocused: true):
            return true
        case .busy(fileViewFocused: false), .nonMedia, .noStandardWindow:
            return false
        }
    }
}
