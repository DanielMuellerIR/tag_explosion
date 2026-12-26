import AppKit
import Testing
import TagExplosionCore
import TagExplosionPreviewSupport
@testable import TagExplosionFinder

@MainActor
struct FinderKeysTests {
    @Test("Virtuelle Ansichten sind bekannt, AX-Timeouts belegen keinen Ordnerwechsel")
    func mediaContext() {
        typealias Context = FinderSelection.MediaContext
        let virtual = Context(window: 1, document: .virtual)
        let folder = Context(window: 1, document: .folder("A"))
        let timeout = Context(window: 1, document: .unknown)
        #expect(folder.differs(from: virtual))
        #expect(virtual.differs(from: folder))
        #expect(!folder.differs(from: timeout))
        #expect(!timeout.differs(from: folder))
        #expect(!folder.differs(from: nil))
        #expect(!folder.differs(from: folder))
        #expect(Context(window: 2, document: .unknown).differs(from: timeout))
        #expect(Context(window: 1, document: .folder("B")).differs(from: folder))
    }

    @Test("Dieselbe Datei in einem anderen Fenster übernimmt dessen Kontext erst nach Bestätigung")
    func visibleContext() {
        typealias Context = FinderSelection.MediaContext
        let selection = FinderSelection(pid: getpid())
        let folder = Context(window: 1, document: .folder("A"))
        let search = Context(window: 2, document: .virtual)
        selection.setVisibleContext(folder)
        #expect(selection.contextChanged(search))
        #expect(!selection.contextChanged(folder))
        selection.confirmVisibleContext(search)
        #expect(!selection.contextChanged(search))
        #expect(selection.contextChanged(folder))
        selection.confirmVisibleContext(Context(window: 2, document: .unknown))
        let other = Context(window: 2, document: .folder("B"))
        #expect(selection.contextChanged(other))
        selection.confirmVisibleContext(other)
        #expect(!selection.contextChanged(other))
        #expect(selection.contextChanged(search))
        selection.setVisibleContext(nil)
        #expect(!selection.contextChanged(search))
    }

    @Test("Dateiauswahl mit AXDocument-Timeout im selben Fenster bewahrt den bekannten Ordner für spätere Wechsel")
    func setVisibleContextPreservesKnownFolderOnTimeout() {
        typealias Context = FinderSelection.MediaContext
        let selection = FinderSelection(pid: getpid())
        let folderA = Context(window: 1, document: .folder("A"))
        let timeoutSameWindow = Context(window: 1, document: .unknown)
        let folderB = Context(window: 1, document: .folder("B"))

        selection.setVisibleContext(folderA)
        // Wechsel auf andere Datei im selben Fenster während AXDocument-Timeout
        selection.setVisibleContext(timeoutSameWindow)
        // Nachfolgender Wechsel in Ordner B muss weiterhin als Ordnerwechsel erkannt werden.
        #expect(selection.contextChanged(folderB))
        // Fensterwechsel mit .unknown überschreibt den alten Fensterkontext weiterhin.
        let otherWindow = Context(window: 2, document: .unknown)
        selection.setVisibleContext(otherWindow)
        #expect(selection.contextChanged(folderA))
    }

    @Test("Nur Zeitsprünge wiederholen, bis zum Loslassen und nur in derselben Vorschau",
          arguments: [FinderMedia.video, FinderMedia.audio])
    func repeatedKeys(kind: FinderMedia) async throws {
        let media = FinderSelectedMedia(url: URL(fileURLWithPath: kind == .video ? "/film.mp4" : "/buch.m4b"),
                                        stamp: FileStamp(size: 12, modified: 1))
        var jumps: [Double] = []
        var toggles = 0
        let keys = FinderKeys(pid: getpid()) { action in
            switch action {
            case .seek(_, let offset): jumps.append(offset)
            case .playback: toggles += 1
            default: Issue.record("Unerwarteter Befehl")
            }
        }
        keys.state.withLock {
            $0.visible = media
            $0.mediaKind = kind
            $0.playable = true
        }

        func send(_ code: CGKeyCode, _ flags: CGEventFlags = [], repeated: Bool = false, up: Bool = false) throws -> Bool {
            let event = try #require(CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: !up))
            event.flags = flags
            event.setIntegerValueField(.keyboardEventAutorepeat, value: repeated ? 1 : 0)
            return keys.consume(event, kind: up ? .keyUp : .keyDown) { _ in
                if repeated || up { Issue.record("Erneute Auswahlabfrage im Event-Tap") }
                return FinderSelection.Reply(generation: 1, observation: .media(media), context: nil)
            }
        }

        keys.state.withLock { $0.playable = false }
        #expect(try send(126, .maskCommand))
        #expect(try send(126, up: true))
        #expect(try !send(124))
        keys.state.withLock { $0.playable = true }
        #expect(try send(124))
        #expect(try send(124, repeated: true))
        #expect(try send(124, .maskShift, repeated: true))
        #expect(try send(124, up: true))
        #expect(try !send(124, repeated: true))
        #expect(try send(40))
        #expect(try send(40, repeated: true))
        #expect(try send(40, up: true))
        #expect(try send(125, .maskCommand))
        #expect(try send(125, .maskCommand, repeated: true))
        #expect(try send(125, repeated: true))
        keys.state.withLock { $0.visible = nil; $0.visible = media }
        #expect(try send(125, .maskCommand, repeated: true))
        #expect(try send(125, up: true))
        await withCheckedContinuation { reply in DispatchQueue.main.async { reply.resume() } }
        #expect(jumps == [60, 10, 10, -60, -60])
        #expect(toggles == 1)
    }
}
