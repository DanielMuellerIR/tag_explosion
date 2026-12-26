import AppKit
import TagExplosionPreviewSupport
import TagExplosionCore
import os

/// Der Finder kann während eines Fensterwechsels, bei Dateizugängen im Ordner
/// oder auf Netzlaufwerken kurz blockieren. Tastatur- und Nachführungsabfragen
/// laufen deshalb auf getrennten Queues mit eigenen Element-Timeouts.
final class FinderSelection: Sendable {
    struct Reply: Sendable {
        let generation: UInt64
        let observation: FinderSelectionObservation
        let context: MediaContext?
    }

    private enum AXRead<T> {
        case value(T)
        case missing
        case transientError
    }

    private struct FocusState {
        var generation: UInt64 = 0
        var textFocus = false
    }

    let pid: pid_t
    private let keyQueue = DispatchQueue(label: "FinderSelection.key", qos: .userInteractive)
    private let followQueue = DispatchQueue(label: "FinderSelection.follow", qos: .userInitiated)
    private let keySlot = DispatchSemaphore(value: 1)
    private let followSlot = DispatchSemaphore(value: 1)
    private let nextGeneration = OSAllocatedUnfairLock<UInt64>(initialState: 0)
    struct MediaContext: Sendable {
        enum Document: Equatable, Sendable {
            case unknown, virtual, folder(String)
        }

        let window: CFHashCode
        let document: Document

        func differs(from previous: Self?) -> Bool {
            guard let previous else { return false }
            return previous.window != window ||
                (previous.document != .unknown && document != .unknown && document != previous.document)
        }
    }

    private let mediaContext = OSAllocatedUnfairLock<MediaContext?>(initialState: nil)

    // Nur das Panel entscheidet, welche Beobachtung tatsächlich sichtbar wird.
    /// Übernimmt den sichtbaren Kontext; bei gleicher Fensterkennung verwirft ein
    /// bloßer `AXDocument`-Timeout (`.unknown`) den zuletzt bekannten Ordner nicht.
    /// `nil` setzt den Kontext beim Schließen vollständig zurück.
    func setVisibleContext(_ context: MediaContext?) {
        mediaContext.withLock { previous in
            guard let context else {
                previous = nil
                return
            }
            if previous?.window != context.window || context.document != .unknown {
                previous = context
            }
        }
    }

    /// Auch dieselbe Datei kann in einem anderen Fenster oder einer Suche
    /// ausgewählt sein. Ein Timeout allein verwirft den bekannten Ordner nicht.
    func confirmVisibleContext(_ context: MediaContext) {
        setVisibleContext(context)
    }

    func contextChanged(_ candidate: MediaContext) -> Bool {
        mediaContext.withLock { candidate.differs(from: $0) }
    }

    private let focusState = OSAllocatedUnfairLock(initialState: FocusState())

    private static let keyTimeout: Float = 0.035
    private static let followTimeout: Float = 0.25
    private static let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox"]
    private static let transientWindowSubroles: Set<String> = ["AXDialog", "AXFloatingWindow", "AXSystemDialog"]

    var hasKnownTextFocus: Bool { focusState.withLock { $0.textFocus } }

    init(pid: pid_t) { self.pid = pid }

    /// Vergibt eine neue Generationsnummer, um ältere laufende AX-Abfragen nach
    /// einer expliziten Benutzernavigation sauber auszusortieren.
    func reserveGeneration() -> UInt64 {
        nextGeneration.withLock { value in
            value &+= 1
            return value
        }
    }

    /// Eine blockierte Dateiprüfung darf über mehrere Fenster hinweg nur
    /// einen Nachführungsauftrag festhalten.
    func follow(_ result: @escaping @Sendable (Reply) -> Void) -> Bool {
        guard followSlot.wait(timeout: .now()) == .success else { return false }
        let generation = reserveGeneration()
        followQueue.async { [self, followSlot] in
            let reply = current(timeout: Self.followTimeout, requireFrontmostWindow: false, generation: generation)
            followSlot.signal()
            result(reply)
        }
        return true
    }

    /// Die Frist gilt für die gesamte Prüfung einschließlich lstat. Ein
    /// verspätetes Ergebnis kann keine bereits durchgereichte Taste übernehmen.
    func forKey(requireFrontmostWindow: Bool = true) -> Reply {
        let generation = reserveGeneration()
        let busy = Reply(generation: generation, observation: .busy(fileViewFocused: false), context: nil)
        guard keySlot.wait(timeout: .now()) == .success else { return busy }
        let reply = OSAllocatedUnfairLock(initialState: busy)
        let done = DispatchSemaphore(value: 0)
        keyQueue.async { [self, keySlot] in
            let result = current(timeout: Self.keyTimeout, requireFrontmostWindow: requireFrontmostWindow, generation: generation)
            keySlot.signal()
            reply.withLock { $0 = result }
            done.signal()
        }
        guard done.wait(timeout: .now() + .milliseconds(55)) == .success else { return busy }
        return reply.withLock { $0 }
    }

    /// Prüft eine lokale Datei konsistent wie die reguläre Finder-Auswahl:
    /// unterstützte Endung, reguläre Datei via `lstat`, kein `SF_DATALESS`-Platzhalter,
    /// aktueller `FileStamp`.
    static func inspectLocalMedia(at url: URL, fileViewFocused: Bool = false) -> FinderSelectionObservation {
        guard FinderMedia.kind(for: url) != nil else {
            return .nonMedia(textFocus: false)
        }
        var info = stat()
        if lstat(url.path, &info) != 0 {
            let code = errno
            if code == ENOENT || code == ENOTDIR || code == EACCES || code == ENAMETOOLONG {
                return .nonMedia(textFocus: false)
            }
            return .busy(fileViewFocused: fileViewFocused)
        }
        guard info.st_mode & S_IFMT == S_IFREG,
              info.st_flags & UInt32(SF_DATALESS) == 0 else {
            return .nonMedia(textFocus: false)
        }
        guard let stamp = FileStamp.current(of: url) else {
            return .busy(fileViewFocused: fileViewFocused)
        }
        return .media(FinderSelectedMedia(url: url, stamp: stamp))
    }

    private func recordTextFocus(_ isText: Bool, generation: UInt64) {
        focusState.withLock { state in
            if generation >= state.generation {
                state.generation = generation
                state.textFocus = isText
            }
        }
    }

    private func current(timeout: Float, requireFrontmostWindow: Bool, generation: UInt64) -> Reply {
        var context: MediaContext?
        let observation = observe(timeout: timeout, requireFrontmostWindow: requireFrontmostWindow,
                                  generation: generation, context: &context)
        return Reply(generation: generation, observation: observation, context: context)
    }

    private func observe(timeout: Float, requireFrontmostWindow: Bool, generation: UInt64,
                         context: inout MediaContext?) -> FinderSelectionObservation {
        let app = AXUIElementCreateApplication(pid)

        switch readBool(app, "AXFrontmost", timeout: timeout) {
        case .transientError:
            return .busy(fileViewFocused: false)
        case .missing:
            return .noStandardWindow
        case .value(let frontmost):
            if !frontmost { return .noStandardWindow }
        }

        let window: AXUIElement
        switch readElement(app, "AXFocusedWindow", timeout: timeout) {
        case .transientError:
            return .busy(fileViewFocused: false)
        case .missing:
            switch readElements(app, "AXWindows", timeout: timeout) {
            case .transientError: return .busy(fileViewFocused: false)
            case .missing, .value: return .noStandardWindow
            }
        case .value(let focusedWindow):
            window = focusedWindow
        }

        switch readString(window, "AXSubrole", timeout: timeout) {
        case .transientError:
            return .busy(fileViewFocused: false)
        case .missing:
            return .noStandardWindow
        case .value(let subrole):
            if subrole != "AXStandardWindow" {
                if case .value(let focused) = readElement(app, "AXFocusedUIElement", timeout: timeout),
                   case .value(let role) = readString(focused, "AXRole", timeout: timeout) {
                    let isText = Self.textRoles.contains(role)
                    recordTextFocus(isText, generation: generation)
                    if isText { return .nonMedia(textFocus: true) }
                }
                if !requireFrontmostWindow && Self.transientWindowSubroles.contains(subrole) {
                    // Ein offenes Kopierfortschritts- oder Hilfsfenster darf ein
                    // laufendes Video nicht abbrechen, solange ein Standardfenster offen ist.
                    switch hasAnyStandardWindow(in: app, timeout: timeout) {
                    case .transientError, .value(true):
                        return .busy(fileViewFocused: false)
                    case .missing, .value(false):
                        return .noStandardWindow
                    }
                }
                return .noStandardWindow
            }
        }

        if requireFrontmostWindow {
            switch readElements(app, "AXWindows", timeout: timeout) {
            case .transientError:
                return .busy(fileViewFocused: false)
            case .missing:
                return .noStandardWindow
            case .value(let windows):
                guard let front = windows.first, CFEqual(front, window) else {
                    return .noStandardWindow
                }
            }
        }

        let focus: AXUIElement
        switch readElement(app, "AXFocusedUIElement", timeout: timeout) {
        case .transientError, .missing:
            return .busy(fileViewFocused: false)
        case .value(let focused):
            focus = focused
        }

        let role: String
        switch readString(focus, "AXRole", timeout: timeout) {
        case .transientError, .missing:
            return .busy(fileViewFocused: false)
        case .value(let foundRole):
            role = foundRole
        }

        let isText = Self.textRoles.contains(role)
        recordTextFocus(isText, generation: generation)
        if isText {
            return .nonMedia(textFocus: true)
        }

        switch readElement(focus, "AXWindow", timeout: timeout) {
        case .transientError, .missing:
            return .busy(fileViewFocused: false)
        case .value(let owner):
            guard CFEqual(owner, window) else { return .busy(fileViewFocused: false) }
        }

        // Auch die Finder-Seitenleiste kann ein AXOutline sein.
        for attribute in ["AXIdentifier", "AXSubrole"] {
            if case .value(let value) = readString(focus, attribute, timeout: timeout),
               value.localizedCaseInsensitiveContains("sidebar") || value == "AXSourceList" {
                return .nonMedia(textFocus: false)
            }
        }
        let document: MediaContext.Document
        switch readString(window, "AXDocument", timeout: timeout) {
        case .value(let path): document = .folder(path)
        case .missing: document = .virtual
        case .transientError: document = .unknown
        }
        let candidate = MediaContext(window: CFHash(window), document: document)
        context = candidate
        let changed = contextChanged(candidate)
        let ambiguous: FinderSelectionObservation = changed ? .nonMedia(textFocus: false) : .emptySelection
        let rowsRead: AXRead<[AXUIElement]>
        switch role {
        case "AXOutline":
            rowsRead = readElements(focus, "AXSelectedRows", timeout: timeout)
        case "AXList":
            rowsRead = readElements(focus, "AXSelectedChildren", timeout: timeout)
        default:
            return .nonMedia(textFocus: false)
        }

        // Ab hier ist in genau dieser Abfrage belegt, dass eine Dateiansicht
        // (AXOutline/AXList) fokussiert ist — kein Textfeld für Suche/Umbenennen.
        let rows: [AXUIElement]
        switch rowsRead {
        case .transientError:
            return .busy(fileViewFocused: !changed)
        case .missing:
            return ambiguous
        case .value(let foundRows):
            rows = foundRows
        }

        guard rows.count == 1 else {
            return rows.isEmpty ? ambiguous : .nonMedia(textFocus: false)
        }

        let cells: [AXUIElement]
        switch readElements(rows[0], "AXChildren", timeout: timeout) {
        case .transientError:
            return .busy(fileViewFocused: !changed)
        case .missing:
            return changed ? .nonMedia(textFocus: false) : .selectedRowUnavailable
        case .value(let foundCells):
            cells = foundCells
        }

        var sawTransientError = false
        for cell in cells.prefix(5) {
            let items: [AXUIElement]
            switch readString(cell, "AXRole", timeout: timeout) {
            case .transientError:
                sawTransientError = true
                continue
            case .value("AXCell"):
                switch readElements(cell, "AXChildren", timeout: timeout) {
                case .transientError:
                    sawTransientError = true
                    continue
                case .missing:
                    continue
                case .value(let cellItems):
                    items = cellItems
                }
            case .missing, .value:
                items = [cell]
            }

            for item in items {
                switch readURL(item, "AXURL", timeout: timeout) {
                case .transientError:
                    sawTransientError = true
                    continue
                case .missing:
                    continue
                case .value(let url):
                    return Self.inspectLocalMedia(at: url, fileViewFocused: !changed)
                }
            }
        }

        if sawTransientError { return .busy(fileViewFocused: !changed) }
        return changed ? .nonMedia(textFocus: false) : .selectedRowUnavailable
    }

    private func hasAnyStandardWindow(in app: AXUIElement, timeout: Float) -> AXRead<Bool> {
        switch readElements(app, "AXWindows", timeout: timeout) {
        case .transientError:
            return .transientError
        case .missing:
            return .value(false)
        case .value(let windows):
            var sawTransientError = false
            for candidate in windows.prefix(8) {
                switch readString(candidate, "AXSubrole", timeout: timeout) {
                case .value("AXStandardWindow"):
                    return .value(true)
                case .transientError:
                    sawTransientError = true
                case .missing, .value:
                    break
                }
            }
            return sawTransientError ? .transientError : .value(false)
        }
    }

    private func readValue(_ element: AXUIElement, _ key: String, timeout: Float) -> AXRead<CFTypeRef> {
        AXUIElementSetMessagingTimeout(element, timeout)
        var result: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, key as CFString, &result)
        switch error {
        case .success:
            if let result { return .value(result) }
            return .missing
        case .noValue, .attributeUnsupported:
            return .missing
        default:
            return .transientError
        }
    }

    private func readBool(_ element: AXUIElement, _ key: String, timeout: Float) -> AXRead<Bool> {
        switch readValue(element, key, timeout: timeout) {
        case .value(let raw):
            if let flag = raw as? Bool { return .value(flag) }
            return .missing
        case .missing: return .missing
        case .transientError: return .transientError
        }
    }

    private func readString(_ element: AXUIElement, _ key: String, timeout: Float) -> AXRead<String> {
        switch readValue(element, key, timeout: timeout) {
        case .value(let raw):
            if let text = raw as? String { return .value(text) }
            return .missing
        case .missing: return .missing
        case .transientError: return .transientError
        }
    }

    private func readURL(_ element: AXUIElement, _ key: String, timeout: Float) -> AXRead<URL> {
        switch readValue(element, key, timeout: timeout) {
        case .value(let raw):
            if let url = raw as? URL { return .value(url) }
            return .missing
        case .missing: return .missing
        case .transientError: return .transientError
        }
    }

    private func readElement(_ parent: AXUIElement, _ key: String, timeout: Float) -> AXRead<AXUIElement> {
        switch readValue(parent, key, timeout: timeout) {
        case .value(let raw):
            guard CFGetTypeID(raw) == AXUIElementGetTypeID() else { return .missing }
            return .value(raw as! AXUIElement)
        case .missing: return .missing
        case .transientError: return .transientError
        }
    }

    private func readElements(_ parent: AXUIElement, _ key: String, timeout: Float) -> AXRead<[AXUIElement]> {
        switch readValue(parent, key, timeout: timeout) {
        case .value(let raw):
            if let items = raw as? [AXUIElement] { return .value(items) }
            return .missing
        case .missing: return .missing
        case .transientError: return .transientError
        }
    }
}
