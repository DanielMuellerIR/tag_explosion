import AVFoundation
import Combine
import SwiftUI

@MainActor @Observable
final class MovieTracks {
    private(set) var audio: AVMediaSelectionGroup?
    private(set) var subtitles: AVMediaSelectionGroup?
    private(set) var selectedAudio: AVMediaSelectionOption?
    private(set) var selectedSubtitle: AVMediaSelectionOption?
    private weak var player: AVPlayer?
    private weak var item: AVPlayerItem?
    private var observation: NSKeyValueObservation?
    private var selection: AnyCancellable?
    private var loading: Task<Void, Never>?

    func observe(_ player: AVPlayer?) {
        observation = nil
        self.player = player
        updateItem()
        observation = player?.observe(\.currentItem, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor in self?.updateItem() }
        }
    }

    private func updateItem() {
        let next = player?.currentItem
        guard next !== item || next == nil else { return }
        loading?.cancel()
        loading = nil
        selection = nil
        audio = nil
        subtitles = nil
        selectedAudio = nil
        selectedSubtitle = nil
        item = next
        guard let next else { return }
        selection = NotificationCenter.default.publisher(for: AVPlayerItem.mediaSelectionDidChangeNotification, object: next)
            .sink { @Sendable [weak self] _ in
                Task { @MainActor in self?.refreshSelection() }
            }
        loading = Task { [weak self] in await self?.load(next) }
    }

    private func load(_ item: AVPlayerItem) async {
        let audible = try? await item.asset.loadMediaSelectionGroup(for: .audible)
        guard !Task.isCancelled, player?.currentItem === item else { return }
        let legible = try? await item.asset.loadMediaSelectionGroup(for: .legible)
        guard !Task.isCancelled, self.item === item, player?.currentItem === item else { return }
        audio = audible
        subtitles = legible
        refreshSelection()
    }

    private func refreshSelection() {
        guard let item, player?.currentItem === item else { return }
        selectedAudio = audio.flatMap { item.currentMediaSelection.selectedMediaOption(in: $0) }
        selectedSubtitle = subtitles.flatMap { item.currentMediaSelection.selectedMediaOption(in: $0) }
    }

    func select(_ option: AVMediaSelectionOption?, in group: AVMediaSelectionGroup) {
        guard let item, player?.currentItem === item, group === audio || group === subtitles else { return }
        item.select(option, in: group)
        if group === audio { selectedAudio = option }
        else { selectedSubtitle = option }
    }
}

struct MovieTrackMenu: View {
    let player: AVPlayer
    @State private var tracks = MovieTracks()

    var body: some View {
        HStack(spacing: 0) {
            if (tracks.audio?.options.count ?? 0) > 1 || tracks.subtitles?.options.isEmpty == false {
                Divider().frame(height: 16)
                Menu {
                    if let audio = tracks.audio, audio.options.count > 1 {
                        Section("Tonspur") { options(audio, selected: tracks.selectedAudio) }
                    }
                    if let subtitles = tracks.subtitles, !subtitles.options.isEmpty {
                        Section("Untertitel") {
                            if subtitles.allowsEmptySelection {
                                Button { tracks.select(nil, in: subtitles) } label: {
                                    if tracks.selectedSubtitle == nil { Label("Aus", systemImage: "checkmark") }
                                    else { Text("Aus") }
                                }
                            }
                            options(subtitles, selected: tracks.selectedSubtitle)
                        }
                    }
                } label: {
                    Image(systemName: "captions.bubble").frame(width: 34, height: MovieLayout.strip)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Tonspur und Untertitel").help("Tonspur und Untertitel")
            }
        }
        .task(id: player) { tracks.observe(player) }
        .onDisappear { tracks.observe(nil) }
    }

    @ViewBuilder private func options(_ group: AVMediaSelectionGroup, selected: AVMediaSelectionOption?) -> some View {
        ForEach(group.options.indices, id: \.self) { i in
            let option = group.options[i]
            let prefix = "\(i + 1) · "
            let title = option.displayName.hasPrefix(prefix) ? option.displayName : prefix + option.displayName
            Button { tracks.select(option, in: group) } label: {
                if option == selected { Label(title, systemImage: "checkmark") }
                else { Text(title) }
            }
        }
    }
}
