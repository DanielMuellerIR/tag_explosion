import AVKit
import SwiftUI
import TagExplosionCore
import TagExplosionPreviewSupport

@MainActor
@Observable
final class MoviePreview {
    let playback = PreviewPlayback()
    var player: AVPlayer { playback.player }
    var failure: String?
    var size = CGSize.zero
    var duration: Double?
    var expanded = false
    var hasCustomSize = false
    var extraWidth: CGFloat = 0
    var shift: CGFloat = 0
}

private struct MovieSurface: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .none
        view.videoGravity = .resizeAspect
        view.showsFullScreenToggleButton = false
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {}
}

struct MoviePage: View {
    let movie: MoviePreview
    let url: URL
    let stamp: FileStamp
    let toggle: () -> Void
    let resetSize: () -> Void
    let playbackFailed: () -> Void
    @State private var hovering = false
    @State private var overTimeline = false
    @State private var sliding = false
    @State private var hideTask: Task<Void, Never>?

    var body: some View {
        MovieFrame(player: movie.failure == nil ? movie.player : nil, url: url, stamp: stamp,
                   size: movie.playback.sourceVideoSize ?? movie.size, duration: movie.duration,
                   expanded: movie.expanded, hasCustomSize: movie.hasCustomSize,
                   toggle: toggle, resetSize: resetSize) {
            if let failure = movie.failure {
                ContentUnavailableView("Video nicht abspielbar", systemImage: "video.slash",
                                       description: Text(failure)).environment(\.colorScheme, .dark)
            } else {
                MovieSurface(player: movie.player)
                    .overlay {
                        Color.clear.contentShape(Rectangle()).onTapGesture { movie.playback.togglePlayback() }
                            .accessibilityLabel("Wiedergabe oder Pause")
                            .accessibilityAction { movie.playback.togglePlayback() }
                    }
                    .overlay(alignment: .bottom) {
                        if let duration = movie.duration, duration.isFinite, duration > 0,
                           hovering || overTimeline || sliding {
                            MovieTimeline(movie: movie, duration: duration, sliding: $sliding)
                                .onHover { overTimeline = $0 }
                                .padding(10)
                        }
                    }
                    .onContinuousHover { phase in
                        hideTask?.cancel()
                        switch phase {
                        case .active:
                            hovering = true
                            hideTask = Task {
                                try? await Task.sleep(for: .seconds(2))
                                if !Task.isCancelled { hovering = false }
                            }
                        case .ended:
                            hovering = false
                            overTimeline = false
                        }
                    }
                    .onDisappear { hideTask?.cancel() }
            }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled, let item = movie.player.currentItem else { return }
                if movie.duration == nil { movie.duration = movie.playback.duration }
                if item.status == .failed {
                    movie.failure = item.error?.localizedDescription ?? String(localized: "Video nicht abspielbar")
                    playbackFailed()
                    return
                }
            }
        }
    }
}

private struct MovieTimeline: View {
    let movie: MoviePreview
    let duration: Double
    @Binding var sliding: Bool
    @State private var scrubbing: Double?
    @State private var volume: Float = 1

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            let time = scrubbing ?? max(0, min(duration, movie.playback.position))
            HStack(spacing: 10) {
                Text(Duration.seconds(time).formatted(.time(pattern: duration >= 3600 ? .hourMinuteSecond : .minuteSecond)))
                    .monospacedDigit()
                Slider(value: Binding(get: { time }, set: { scrubbing = $0 }), in: 0...duration) { editing in
                    sliding = editing
                    if !editing, let target = scrubbing {
                        movie.playback.seek(to: target)
                        scrubbing = nil
                    }
                }
                .accessibilityLabel("Wiedergabeposition")
                Image(systemName: volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .accessibilityHidden(true)
                Slider(value: $volume, in: 0...1, onEditingChanged: { sliding = $0 })
                    .frame(width: 60).accessibilityLabel("Lautstärke")
                    .onChange(of: volume) { movie.player.volume = volume }
                if movie.player.allowsExternalPlayback {
                    RoutePicker(player: movie.player).frame(width: 26, height: 26)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 4)
            .background(.black.opacity(0.78), in: .rect(cornerRadius: 9))
            .environment(\.colorScheme, .dark)
        }
        .onAppear { volume = movie.player.volume }
    }
}

private struct RoutePicker: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.player = player
        return picker
    }

    func updateNSView(_ view: AVRoutePickerView, context: Context) {}
}
