import AppKit
import TagExplosionPreviewSupport
import os

/// Nur der eigene Runloop berührt den Event-Tap. Fensterzustand und
/// Lebenszyklus werden in kurzen, voneinander unabhängigen Abschnitten geteilt.
final class FinderKeys: Sendable {
    enum Action: Sendable {
        case toggle(FinderSelectedMedia, FinderSelection.MediaContext?)
        case close
        case seek(FinderSelectedMedia, Double)
        case playback(FinderSelectedMedia)
        case resetSize(FinderSelectedMedia)
        case navigationHint(UInt64)
    }

    struct State {
        var listening = false
        var stopped = false
        var visible: FinderSelectedMedia? {
            didSet { if visible != oldValue { session &+= 1 } }
        }
        private(set) var session: UInt64 = 0
        /// Bereits beim Laden gesetzt, damit ⌘↓ keine Datei im Finder öffnet.
        /// Nach einem Wiedergabefehler erhält der Finder seine Tasten zurück.
        var mediaKind: FinderMedia?
        /// Erst aktiv, wenn der Player die Datei öffnen konnte.
        var playable = false
    }

    let selection: FinderSelection
    let state = OSAllocatedUnfairLock(initialState: State())
    private let perform: @MainActor @Sendable (Action) -> Void
    // Nur der Tap-Thread bearbeitet Tastendrücke. Die Sitzungsnummer
    // verhindert, dass eine gehaltene Taste die nächste Vorschau steuert.
    private let held = OSAllocatedUnfairLock(initialState: [Int: (action: Action, session: UInt64)]())

    init(pid: pid_t, perform: @escaping @MainActor @Sendable (Action) -> Void) {
        self.selection = FinderSelection(pid: pid)
        self.perform = perform
    }

    func start() {
        Thread.detachNewThread { [self] in
            let mask: CGEventMask = 1 << CGEventType.keyDown.rawValue | 1 << CGEventType.keyUp.rawValue
            guard let tap = CGEvent.tapCreateForPid(
                pid: selection.pid, place: .headInsertEventTap, options: .defaultTap,
                eventsOfInterest: mask, callback: { _, kind, event, context in
                    let pass = Unmanaged.passUnretained(event)
                    guard let context else { return pass }
                    let keys = Unmanaged<FinderKeys>.fromOpaque(context).takeUnretainedValue()
                    if kind == .tapDisabledByTimeout || kind == .tapDisabledByUserInput {
                        keys.state.withLock { $0.stopped = true }
                        return pass
                    }
                    return keys.consume(event, kind: kind, query: keys.selection.forKey) ? nil : pass
                }, userInfo: Unmanaged.passUnretained(self).toOpaque()
            ) else { state.withLock { $0.stopped = true }; return }
            let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .defaultMode)
            state.withLock { $0.listening = true }
            while !state.withLock({ $0.stopped }) && CFMachPortIsValid(tap) {
                autoreleasepool { _ = CFRunLoopRunInMode(.defaultMode, 0.4, true) }
            }
            CFMachPortInvalidate(tap)
            state.withLock { $0.stopped = true }
        }
    }

    func consume(_ event: CGEvent, kind: CGEventType, query: (Bool) -> FinderSelection.Reply) -> Bool {
        let key = Int(event.getIntegerValueField(.keyboardEventKeycode))
        guard key == 29 || key == 40 || key == 49 || key == 53 || key == 82 || (123...126).contains(key) else {
            return false
        }
        if kind == .keyUp { return held.withLock { $0.removeValue(forKey: key) != nil } }
        let repeatKey = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        let snapshot = state.withLock { $0 }
        let mods = event.flags.intersection([.maskShift, .maskControl, .maskAlternate, .maskCommand])
        if repeatKey {
            if let press = held.withLock({ $0[key] }) {
                // Keine blockierende AX-Abfrage pro Wiederholung. Die Nachführung
                // überwacht die Auswahl, das Panel prüft sie vor jedem Sprung.
                if case .seek(let media, let offset) = press.action,
                   !snapshot.stopped, snapshot.playable, snapshot.session == press.session,
                   snapshot.visible == media, !selection.hasKnownTextFocus,
                   mods.isEmpty || mods == [.maskCommand],
                   FinderMedia.jump(key: key, command: !mods.isEmpty, showing: snapshot.mediaKind) == offset {
                    DispatchQueue.main.async { [perform] in perform(press.action) }
                }
                return true
            }
            // Gedrückte ↑/↓ gehen direkt an den Finder; Nachführung mit frischer Generation anstoßen.
            if !snapshot.stopped, snapshot.visible != nil, mods.isEmpty, key == 125 || key == 126 {
                let gen = selection.reserveGeneration()
                DispatchQueue.main.async { [perform] in perform(.navigationHint(gen)) }
            }
            return false
        }
        _ = held.withLock { $0.removeValue(forKey: key) }
        guard !snapshot.stopped else { return false }

        let isPlain = mods.isEmpty
        let isCommandOnly = mods == [.maskCommand]
        // Pfeile tragen auf Apple-Tastaturen selbst das Function-Flag; Ziffernblock-0 trägt NumericPad.
        guard isPlain || isCommandOnly else { return false }
        if key != 82 && key < 123 && event.flags.contains(.maskSecondaryFn) { return false }

        // Einfache ↑/↓-Tasten navigieren im Finder in dessen Sortierung (wie Quick Look).
        if isPlain && (key == 125 || key == 126) {
            if snapshot.visible != nil {
                let gen = selection.reserveGeneration()
                DispatchQueue.main.async { [perform] in perform(.navigationHint(gen)) }
            }
            return false
        }

        let action: Action
        if key == 49 {
            guard isPlain else { return false }
            if snapshot.visible == nil {
                let reply = query(true)
                guard case .media(let media) = reply.observation else {
                    return false
                }
                action = .toggle(media, reply.context)
            } else {
                let reply = query(false)
                switch reply.observation {
                case .media(let media):
                    action = .toggle(media, reply.context)
                case .selectedRowUnavailable, .emptySelection, .busy(fileViewFocused: true):
                    action = .close
                case .busy(fileViewFocused: false), .nonMedia, .noStandardWindow:
                    // Ohne bestätigten Dateifokus darf die Leertaste in Suche oder
                    // Umbenennen nie verschluckt werden.
                    DispatchQueue.main.async { [perform] in perform(.close) }
                    return false
                }
            }
        } else {
            guard let visible = snapshot.visible else { return false }
            if key == 53 {
                guard isPlain else { return false }
                switch query(false).observation {
                case .nonMedia(textFocus: true):
                    return false
                case .busy(fileViewFocused: false):
                    guard !selection.hasKnownTextFocus else { return false }
                    action = .close
                default:
                    action = .close
                }
            } else if isCommandOnly && FinderMedia.isResetSizeKey(key: key, command: true, showing: snapshot.mediaKind) {
                guard query(false).observation.allowsPlaybackControl(visible: visible, command: true) else { return false }
                action = .resetSize(visible)
            } else if isCommandOnly, let offset = FinderMedia.jump(key: key, command: true, showing: snapshot.mediaKind) {
                guard query(false).observation.allowsPlaybackControl(visible: visible, command: true) else { return false }
                action = .seek(visible, offset)
            } else if isPlain && key == 40 {
                guard snapshot.playable, query(false).observation.allowsPlaybackControl(visible: visible, command: false) else {
                    return false
                }
                action = .playback(visible)
            } else if isPlain, snapshot.playable,
                      let offset = FinderMedia.jump(key: key, command: false, showing: snapshot.mediaKind) {
                guard query(false).observation.allowsPlaybackControl(visible: visible, command: false) else { return false }
                action = .seek(visible, offset)
            } else {
                return false
            }
        }

        held.withLock { $0[key] = (action, snapshot.session) }
        DispatchQueue.main.async { [perform] in perform(action) }
        return true
    }
}
