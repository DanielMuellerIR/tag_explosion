import Foundation
import Testing
@testable import TagExplosionApplication
import TagExplosionCore

@Suite("DesktopService Review", .serialized)
@MainActor
struct DesktopServiceReviewTests {
    private func audio(_ name: String, cover: Bool = true) -> FileEntry {
        FileEntry(url: URL(fileURLWithPath: "/tmp/tagx-own-buffer/\(name).mp3"),
                  loaded: .audio(TagData(properties: [], artworks: cover ? [Artwork(data: Data([1]), pictureType: "Front Cover")] : [], audio: nil)))
    }
    private func setup(_ entries: [FileEntry], convert: @escaping @Sendable (Artwork, CoverTools.Conversion, ExternalToolRunner.Cancellation) throws -> Artwork = { art, _, _ in art }) -> (DesktopService, AppModel) {
        let model = AppModel()
        model.entries = entries
        model.selection = Set(entries.map(\.url))
        return (DesktopService(models: ["main": model, "other": AppModel()], convertArtwork: convert), model)
    }
    private func call(_ service: DesktopService, _ method: String, _ params: [String: DesktopValue] = [:]) async -> DesktopResponse {
        await service.handle(DesktopRequest(id: 1, method: method, params: .object(["revision": .number(0)].merging(params) { _, new in new })))
    }

    @Test("Der Inspektor erhält Entwürfe und weist einen veralteten Dateistand zurück")
    func inspectionKeepsEditsAndDetectsStaleSource() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tagx-inspect-\(UUID()).nfo")
        try Data("<movie><title>Plattenstand</title></movie>".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let model = AppModel()
        await model.open(urls: [url])
        let entry = try #require(model.selectedEntry)
        entry.nfoFields.title = "Entwurf"
        let service = DesktopService(models: ["main": model], convertArtwork: { art, _, _ in art })
        let source: [String: DesktopValue] = ["path": .string(entry.url.path)]
        let opened = await call(service, "inspectorOpen", source)
        let handle = try #require(opened.result?["handle"].text)
        let values = try #require(opened.result?["document"]["sections"].values.first)
        #expect(values["fields"].values.contains { $0["value"].text == "Plattenstand" })
        #expect(entry.nfoFields.title == "Entwurf" && entry.isDirty)
        try Data("<movie><title>Neuer Stand</title></movie>".utf8).write(to: url, options: .atomic)
        let stale = await call(service, "inspectorCurrent", ["handle": .string(handle)])
        #expect(stale.result == .bool(false))
        let reopened = await call(service, "inspectorOpen", source.merging(["reload": .bool(true)]) { $1 })
        #expect(reopened.error == nil && reopened.result?["handle"].text != handle)
        #expect(entry.nfoFields.title == "Entwurf" && entry.isDirty)
    }

    @Test("Regelvorschau bindet Dokument, Auswahl und Revision", arguments: ["document", "selection", "revision"])
    func staleRulePreview(_ change: String) async throws {
        let entries = [audio("first", cover: false), audio("second", cover: false)]
        let (service, model) = setup(entries)
        let document = TagRuleDocument(rules: [TagRule(action: .set, field: "TITLE", value: "shown")])
        let encoded = try DesktopValue.encoding(document)
        let preview = await call(service, "rulesPreview", ["document": encoded, "confirmable": .bool(true)])
        let token = try #require(preview.result?["token"].text)
        #expect(preview.result?["plans"].values.count == 2)
        var apply: [String: DesktopValue] = ["token": .string(token), "document": encoded]
        switch change {
        case "document":
            apply["document"] = try .encoding(TagRuleDocument(rules: [TagRule(action: .set, field: "TITLE", value: "different")]))
        case "selection":
            model.selection = [entries[0].url]
        default:
            let changed = await call(service, "batchEdit", ["changes": .object(["TITLE": .array([.string("new")])])])
            try #require(changed.error == nil)
            apply["revision"] = .number(1)
        }
        let result = await call(service, "rulesApply", apply)
        #expect(result.error?.code == "stale_preview")
        #expect(entries.allSatisfy { $0.properties.first(where: { $0.key == "TITLE" })?.value == (change == "revision" ? "new" : nil) })
    }

    @Test("Bestätigtes Schließen für Neustart führt wartende Aktionen nicht aus")
    func recoveryCloseDiscardsOnlyTheEditor() async {
        let entry = audio("recovery", cover: false)
        entry.setSingleValue("TITLE", "draft")
        let (service, model) = setup([entry])
        var pendingActionRan = false
        await model.requestDestructiveAction(title: "Fixture", message: "", entries: [entry], perform: {
            pendingActionRan = true
        })
        let response = await call(service, "close", ["discardForRecovery": .bool(true)])
        #expect(response.result?["closed"].flag == true)
        #expect(!pendingActionRan)
        #expect(await call(service, "state").result?["entries"].values.isEmpty == true)
    }

    @Test("Erstes Kapitel und erste Lyricszeile entsprechen dem echten Codable-Vertrag")
    func emptyLists() async throws {
        let entry = audio("lists", cover: false)
        let (service, _) = setup([entry])
        let description = try #require(await call(service, "entry", ["path": .string(entry.url.path)]).result)
        var values = description.fields
        values["chapters"] = .array([.object(["title": .string(""), "start": .number(0), "end": .number(0)])])
        values["syncedLyrics"] = .array([.object(["time": .number(0), "text": .string("")])])
        let result = await call(service, "edit", ["path": .string(entry.url.path), "values": .object(values)])
        #expect(result.error == nil)
        #expect(entry.chapters == [Chapter(title: "", startMilliseconds: 0, endMilliseconds: 0)])
        #expect(entry.syncedLyrics == [SyncedLyricLine(milliseconds: 0, text: "")])
        // Ungültige alte Schlüssel dürfen keine Teiländerung am Puffer hinterlassen.
        values["chapters"] = .array([.object(["title": .string("bad"), "startMilliseconds": .number(0), "endMilliseconds": .number(0)])])
        let bad = await call(service, "edit", ["revision": .number(1), "path": .string(entry.url.path), "values": .object(values)])
        #expect(bad.error != nil)
        #expect(entry.chapters.first?.title == "")
    }

    @Test("NFO-Stapelbewertung behält String und lehnt Zahl ohne Teilübernahme ab")
    func nfoRating() async {
        let entries = ["a", "b"].map { name in
            FileEntry(url: URL(fileURLWithPath: "/tmp/tagx-own-buffer/\(name).nfo"), loaded: .sidecar(.nfo(NFOContents(rootName: "movie", fields: NFOFields(), info: [], urls: []))))
        }
        let (service, _) = setup(entries)
        let bad = await call(service, "batchEdit", ["changes": .object(["rating": .number(7.5)])])
        #expect(bad.error != nil)
        #expect(entries.allSatisfy { $0.nfoFields.rating == "" })
        let good = await call(service, "batchEdit", ["changes": .object(["rating": .string("7.50")])])
        #expect(good.error == nil)
        #expect(entries.allSatisfy { $0.nfoFields.rating == "7.50" })
        let clear = await call(service, "batchEdit", ["revision": .number(1), "changes": .object(["rating": .string("")])])
        #expect(clear.error == nil)
        #expect(entries.allSatisfy { $0.nfoFields.rating == "" })
    }

    @Test("Batch-Cover meldet Fehler und überspringt fehlende Cover ohne andere Ergebnisse zu verlieren")
    func coverErrors() async {
        let entries = [audio("bad"), audio("good"), audio("bare", cover: false)]
        entries[1].artworks[0].data = Data([3])
        let (service, _) = setup(entries) { art, _, _ in
            if art.data == Data([1]) { throw CoverToolError.unsupportedImage }
            var converted = art; converted.data = Data([2]); return converted
        }
        let response = await call(service, "batchCover", ["action": .string("convert")])
        #expect(response.error == nil)
        #expect(response.result?["alert"].text?.contains("bad.mp3") == true)
        #expect(entries[0].frontCover?.data == Data([1]))
        #expect(entries[1].frontCover?.data == Data([2]))
        #expect(entries[2].frontCover == nil)
    }

    @Test("Batch-Cover startet nicht mit ausstehender Entscheidung oder Save", arguments: ["decision", "saving"])
    func coverInitialLock(_ mode: String) async {
        let entry = audio("locked")
        let (service, model) = setup([entry])
        entry.setSingleValue("TITLE", "dirty")
        if mode == "decision" {
            await model.requestWindowClose {}
            #expect(model.pendingConflict != nil)
        } else {
            #expect(entry.beginSaving() != nil)
        }
        let response = await call(service, "batchCover", ["action": .string("convert")])
        #expect(response.error?.code == "busy")
        #expect(entry.frontCover?.data == Data([1]))
        if mode == "saving" { entry.finishSaving() }
    }

    @Test("Batch-Cover gibt MainActor frei; Abbruch, Revision und Sperren verhindern Übernahme", arguments: ["cancel", "revision", "saving", "decision", "cover", "removed", "success"])
    func coverReentrancy(_ mode: String) async throws {
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let entries = [audio("a"), audio("b"), audio("bare", cover: false)]
        let (service, model) = setup(entries) { art, _, cancellation in
            started.signal()
            guard release.wait(timeout: .now() + 5) == .success else { throw CancellationError() }
            if mode == "cancel" {
                #expect(throws: CancellationError.self) { try cancellation.check() }
            } else {
                try cancellation.check()
            }
            var converted = art; converted.data = Data([2]); return converted
        }
        let task = Task { await call(service, "batchCover", ["action": .string("convert")]) }
        defer { release.signal(); release.signal() }
        let running = try await BlockingWork.run { started.wait(timeout: .now() + 2) == .success }
        #expect(running)
        let state = await call(service, "state")
        #expect(state.result?["busy"].flag == true)
        #expect(state.result?["coverTotal"].integer == 3)
        #expect(await call(service, "prepareUpdate").result == .bool(false))
        #expect(await service.handle(DesktopRequest(id: 2, session: "other", method: "state")).error == nil)
        #expect(await call(service, "batchCover", ["action": .string("convert")]).error?.code == "busy")
        #expect(entries[0].frontCover?.data == Data([1]))
        if mode == "cover" {
            #expect(await call(service, "removeCover", ["path": .string(entries[0].url.path)]).error == nil)
        } else if mode == "cancel" {
            #expect(await call(service, "cancel").error == nil)
        } else if mode == "revision" {
            #expect(await call(service, "batchEdit", ["changes": .object(["TITLE": .array([.string("later")])])]).error == nil)
        } else if mode == "decision" {
            entries[0].setSingleValue("TITLE", "pending close")
            await model.requestWindowClose {}
            #expect(model.pendingConflict != nil)
        } else if mode == "removed" {
            model.entries.removeLast()
        } else if mode == "saving" {
            entries[0].setSingleValue("TITLE", "save snapshot")
            #expect(entries[0].beginSaving() != nil)
        }
        release.signal(); release.signal()
        let response = await task.value
        if mode == "success" {
            #expect(response.error == nil)
            #expect(entries[0].frontCover?.data == Data([2]))
            #expect(entries[1].frontCover?.data == Data([2]))
        } else {
            if mode == "cancel" {
                #expect(response.error == nil)
                #expect(response.result?["busy"].flag == false)
            } else {
                #expect(response.error != nil)
            }
            #expect(entries[0].frontCover?.data == (mode == "cover" ? nil : Data([1])))
            #expect(entries[1].frontCover?.data == Data([1]))
        }
        if mode == "revision" { #expect(entries[0].properties.first(where: { $0.key == "TITLE" })?.value == "later") }
        if mode == "saving" { entries[0].finishSaving() }
        #expect(await call(service, "state").result?["busy"].flag == false)
        #expect(model.entries.count == (mode == "removed" ? 2 : 3))
    }

    @Test("hello meldet Plattform-, Architektur-, Versions- und Sitzungssicherungsdaten")
    func helloReportsPlatformMetadata() async {
        let service = DesktopService(version: "0.61.2")
        let response = await service.handle(DesktopRequest(id: 1, session: "main", method: "hello", params: .object([:])))
        #expect(response.error == nil)
        #expect(response.result?["protocolVersion"].integer == 1)
        #expect(response.result?["version"].text == "0.61.2")
        #expect(response.result?["platform"].text == "macos")
        #expect(response.result?["architecture"].text?.isEmpty == false)
        #expect(response.result?["sessionBackup"].flag == false)
    }

    @Test("Ungespeicherte Entwürfe sperren prepareUpdate, beginUpdate und shutdown zuverlässig")
    func dirtyEntriesBlockUpdateAndShutdown() async {
        let entry = audio("dirty-check")
        let (service, _) = setup([entry]) { art, _, _ in art }
        #expect(await call(service, "prepareUpdate").result == .bool(true))
        #expect(await call(service, "shutdown").result?["ok"].flag == true)

        entry.setSingleValue("TITLE", "Ungespeicherter Entwurf")
        #expect(await call(service, "prepareUpdate").result == .bool(false))
        #expect(await call(service, "beginUpdate").result == .bool(false))
        #expect(await call(service, "shutdown").result?["ok"].flag == false)

        entry.revert()
        #expect(await call(service, "prepareUpdate").result == .bool(true))
        #expect(await call(service, "beginUpdate").result == .bool(true))
        #expect(await call(service, "endUpdate").result == .bool(true))
        #expect(await call(service, "shutdown").result?["ok"].flag == true)
    }
}
