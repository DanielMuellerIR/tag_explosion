import SwiftUI
import TagExplosionCore

/// Gleiche Startzeiten bleiben im Menü sichtbar, bilden beim Springen
/// aber nur eine Position. Die Reihenfolge in den Tags bleibt unverändert.
struct ChapterNavigation {
    let chapters: [Chapter]

    init(_ chapters: [Chapter]) {
        self.chapters = chapters.sorted { $0.startMilliseconds < $1.startMilliseconds }
    }

    func current(at time: Double) -> Int? {
        chapters.lastIndex { Double($0.startMilliseconds) / 1000 <= time }
    }

    func target(previous: Bool, at time: Double) -> Double? {
        let chapter: Chapter?
        if previous {
            guard let index = current(at: time) else { return nil }
            chapter = chapters[..<index].last { $0.startMilliseconds < chapters[index].startMilliseconds }
        } else {
            chapter = chapters.first { Double($0.startMilliseconds) / 1000 > time }
        }
        return chapter.map { Double($0.startMilliseconds) / 1000 }
    }
}

/// Bleibt auch bei weit aufgeklappten Tags am unteren Fensterrand erreichbar.
struct AudioControls: View {
    let playback: PreviewPlayback
    private let navigation: ChapterNavigation
    private var chapters: [Chapter] { navigation.chapters }

    init(playback: PreviewPlayback, chapters: [Chapter]) {
        self.playback = playback
        navigation = ChapterNavigation(chapters)
    }

    var body: some View {
        if playback.ready {
            Divider()
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                let time = playback.position
                let paused = playback.isPaused
                VStack(spacing: 8) {
                    HStack(spacing: 12) {
                        if !chapters.isEmpty {
                            chapterButton(previous: true, time: time)
                        }
                        Button { playback.seek(-10) } label: {
                            Label("10 Sekunden zurück", systemImage: "gobackward.10")
                        }.disabled(playback.duration == nil)
                        Button { playback.togglePlayback() } label: {
                            Label(paused ? String(localized: "Wiedergabe") : String(localized: "Pause"),
                                  systemImage: paused ? "play.fill" : "pause.fill")
                                .font(.title2).frame(width: 32, height: 32)
                                .background(.tint, in: .circle).foregroundStyle(.white)
                        }
                        Button { playback.seek(10) } label: {
                            Label("10 Sekunden vor", systemImage: "goforward.10")
                        }.disabled(playback.duration == nil)
                        if !chapters.isEmpty {
                            chapterButton(previous: false, time: time)
                        }
                        Spacer(minLength: 0)
                        speedMenu
                        if !chapters.isEmpty, playback.duration != nil {
                            chapterMenu(at: time).frame(maxWidth: 270)
                        }
                    }
                    .font(.title3).buttonStyle(.plain).labelStyle(.iconOnly)
                    if let duration = playback.duration {
                        WaveformTimeline(playback: playback, time: time, duration: duration, chapters: chapters)
                        HStack {
                            Text(clock(time, duration: duration))
                            Spacer()
                            Text("−" + clock(max(0, duration - time), duration: duration))
                                .accessibilityLabel("Restzeit")
                                .accessibilityValue(clock(max(0, duration - time), duration: duration))
                        }.monospacedDigit().font(.callout).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 20).padding(.vertical, 12)
            }
            .background { AudioPreviewKeys(playback: playback) }
        } else if let failure = playback.failure {
            Divider()
            Label {
                if failure == PreviewPlayback.missingDecoder { Text(verbatim: failure).lineLimit(2) }
                else { Text("Audio nicht abspielbar") }
            } icon: { Image(systemName: "speaker.slash") }
            .foregroundStyle(.secondary).padding(12).help(failure)
        }
    }

    private var speedMenu: some View {
        Menu {
            Picker("Tempo", selection: Binding(get: { playback.speed }, set: { playback.setSpeed($0) })) {
                ForEach([Float(0.5), 0.75, 1, 1.25, 1.5, 1.75, 2], id: \.self) { value in
                    Text(value.formatted() + "×").tag(value)
                }
            }.pickerStyle(.inline)
        } label: { Text(playback.speed.formatted() + "×") }
        .font(.body).menuStyle(.borderlessButton).fixedSize()
        .accessibilityLabel("Tempo").accessibilityValue(playback.speed.formatted() + "×")
    }

    private func chapterButton(previous: Bool, time: Double) -> some View {
        let target = navigation.target(previous: previous, at: time)
        return Button {
            if let target { playback.seek(to: target) }
        } label: {
            if previous { Label("Vorheriges Kapitel", systemImage: "backward.end.fill") }
            else { Label("Nächstes Kapitel", systemImage: "forward.end.fill") }
        }.disabled(target == nil || playback.duration == nil)
    }

    private func chapterMenu(at time: Double) -> some View {
        let current = navigation.current(at: time)
        let name = current.map { chapters[$0].displayTitle($0) } ?? String(localized: "Kapitel")
        return Menu {
            ForEach(chapters.indices, id: \.self) { i in
                let chapter = chapters[i]
                Button { playback.seek(to: Double(chapter.startMilliseconds) / 1000) } label: {
                    let title = MetadataPreview.time(chapter.startMilliseconds) + "   " + chapter.displayTitle(i)
                    if current == i { Label(title, systemImage: "checkmark") }
                    else { Text(title) }
                }
            }
        } label: {
            Label(name, systemImage: "list.bullet").lineLimit(1)
        }
        .font(.body).labelStyle(.titleAndIcon).menuStyle(.borderlessButton)
        .menuIndicator(.visible).fixedSize(horizontal: false, vertical: true)
        .accessibilityLabel("Kapitel").accessibilityValue(name)
    }

    private func clock(_ seconds: Double, duration: Double) -> String {
        Duration.seconds(seconds.rounded(.down)).formatted(.time(pattern: duration >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }
}

extension Chapter {
    func displayTitle(_ index: Int) -> String {
        title.isEmpty ? String(localized: "Kapitel") + " \(index + 1)" : title
    }
}
