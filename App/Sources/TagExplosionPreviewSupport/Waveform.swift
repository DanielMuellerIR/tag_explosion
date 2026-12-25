import AVFoundation
import SwiftUI
import TagExplosionCore

enum Waveform {
    static func amplitude(_ peaks: [Float], bar: Int, of bars: Int) -> Float {
        guard !peaks.isEmpty else { return 0 }
        let start = peaks.count * bar / bars
        let end = max(start + 1, peaks.count * (bar + 1) / bars)
        return peaks[start..<end].max() ?? 0
    }

    /// Kurze Dateien vollständig, lange Hörbücher an gleichmäßig verteilten
    /// Stellen messen. Speicher und Anzahl der PCM-Lesungen bleiben begrenzt.
    static func sample(_ media: FinderSelectedMedia) throws -> [Float] {
        try LocalFile.requireReadable(media.url)
        try FileStamp.requireUnchanged(media.stamp, at: media.url)
        let file = try AVAudioFile(forReading: media.url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let length = file.length
        let format = file.processingFormat
        guard length > 0, length < Int64.max / 640, (1...32).contains(format.channelCount),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096),
              let channels = buffer.floatChannelData else { return [] }
        let count = min(Int(length), 640)
        var peaks = [Float]()
        for bin in 0..<count {
            try Task.checkCancellation()
            let start = length * Int64(bin) / Int64(count)
            let end = length * Int64(bin + 1) / Int64(count)
            let frames = min(4096, end - start)
            let offset = start + (end - start - frames) / 2
            if file.framePosition != offset { file.framePosition = offset }
            do {
                try file.read(into: buffer, frameCount: AVAudioFrameCount(frames))
            } catch {
                // VBR-Dateien können weniger Frames als angekündigt enthalten.
                // Frühe Lesefehler nicht als vollständige Messung ausgeben.
                guard !peaks.isEmpty, (error as NSError).domain == NSOSStatusErrorDomain,
                      (error as NSError).code == Int(kAudioFileEndOfFileError) else { throw error }
                break
            }
            if buffer.frameLength == 0 { break }
            var peak: Float = 0
            for channel in 0..<Int(format.channelCount) {
                for sample in UnsafeBufferPointer(start: channels[channel], count: Int(buffer.frameLength)) {
                    if sample.isFinite { peak = max(peak, abs(sample)) }
                }
            }
            peaks.append(peak)
        }
        try FileStamp.requireUnchanged(media.stamp, at: media.url)
        peaks.append(contentsOf: repeatElement(0, count: count - peaks.count))
        let scale = max(peaks.max() ?? 0, 0.001)
        return peaks.map { sqrt($0 / scale) }
    }
}

struct WaveformTimeline: View {
    let playback: PreviewPlayback
    let time: Double
    let duration: Double
    let chapters: [Chapter]
    @State private var peaks: [Float] = []
    @GestureState private var dragging: CGFloat?

    var body: some View {
        let progress = dragging ?? CGFloat(min(time / duration, 1))
        GeometryReader { proxy in
            Canvas { context, size in
                let cursor = size.width * progress
                let bars = max(1, Int(size.width / 3))
                for i in 0..<bars {
                    let x = size.width * CGFloat(i) / CGFloat(bars)
                    let amplitude = CGFloat(Waveform.amplitude(peaks, bar: i, of: bars))
                    let height = max(2, (size.height - 8) * amplitude)
                    let bar = CGRect(x: x, y: (size.height - height) / 2, width: 2, height: height)
                    context.fill(Path(roundedRect: bar, cornerRadius: 1),
                                 with: .color(x <= cursor ? .accentColor : .secondary.opacity(0.6)))
                }
                for chapter in chapters.prefix(4096) {
                    let fraction = Double(chapter.startMilliseconds) / 1000 / duration
                    guard fraction > 0, fraction < 1 else { continue }
                    let x = size.width * fraction
                    var marker = Path()
                    marker.move(to: CGPoint(x: x, y: 0))
                    marker.addLine(to: CGPoint(x: x, y: size.height))
                    context.stroke(marker, with: .color(.primary.opacity(0.6)), lineWidth: 1)
                    context.fill(Path(ellipseIn: CGRect(x: x - 2, y: 0, width: 4, height: 4)), with: .color(.primary))
                }
                let line = CGRect(x: min(max(0, cursor - 1), max(0, size.width - 2)), y: 0, width: 2, height: size.height)
                context.fill(Path(line), with: .color(.accentColor))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($dragging) { value, state, _ in
                    state = min(1, max(0, value.location.x / max(1, proxy.size.width)))
                }
                .onEnded { value in playback.seek(to: duration * value.location.x / max(1, proxy.size.width)) })
        }
        .frame(height: 40)
        .accessibilityRepresentation {
            Slider(value: Binding(get: { min(time, duration) }, set: { playback.seek(to: $0) }), in: 0...duration)
                .accessibilityLabel("Wiedergabeposition")
                .accessibilityValue(Duration.seconds(time).formatted(.time(pattern: .hourMinuteSecond)))
        }
        .task(id: playback.source?.url) {
            guard let source = playback.source else { return }
            peaks = []
            if let decoder = playback.decoder {
                let values = try? await decoder.waveform()
                if !Task.isCancelled { peaks = values ?? [] }
                return
            }
            let work = Task.detached(priority: .utility) { try? Waveform.sample(source) }
            let values = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            if !Task.isCancelled { peaks = values ?? [] }
        }
    }
}
