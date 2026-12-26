#if os(macOS)
import Foundation
import Testing
@testable import TagExplosionCore

struct PreviewDecoderTests {
    @Test("Unbekannte Nebenstreams ohne codec_type verhindern keine Wiedergabe")
    func unknownStream() throws {
        let data = Data(#"[{"index":0},{"index":1,"codec_type":"audio"}]"#.utf8)
        let tracks = try JSONDecoder().decode([PreviewDecoder.Track].self, from: data)
        #expect(tracks.filter { $0.codec_type == "audio" }.map(\.index) == [1])
    }

    @Test("Spurende auf der gemeinsamen Zeitachse aus Dauer oder Matroska-Tag")
    func endTime() throws {
        let data = Data("""
            [{"index":0,"start_time":"2","duration":"5"},
             {"index":1,"tags":{"DURATION":"00:00:04.500"}},
             {"index":2,"duration":"nan"},
             {"index":3,"duration":"3","start_time":"inf"}]
            """.utf8)
        let tracks = try JSONDecoder().decode([PreviewDecoder.Track].self, from: data)
        #expect(tracks[0].endTime(relativeTo: 1) == 6)
        #expect(tracks[1].endTime(relativeTo: 1) == 3.5)
        #expect(tracks[2].endTime(relativeTo: 1) == nil)
        #expect(tracks[3].endTime(relativeTo: 1) == 3)
    }

    @Test("Ein veraltetes DURATION-Tag verkürzt die Wiedergabe ohne Paketbestätigung nicht")
    func metadataDurationRequiresPacketConfirmation() {
        // Veraltetes kurzes Tag, aber Pakete nach Tag-Ende -> Containerdauer bleibt maßgeblich.
        #expect(PreviewDecoder.resolveTrackDuration(
            containerDuration: 10, streamEnd: nil, tagEnd: 2,
            hasPacketAfterTagEnd: true, scanCompletedToEnd: true
        ) == 10)
        // Unklarer/abgebrochener Scan -> Containerdauer bleibt maßgeblich.
        #expect(PreviewDecoder.resolveTrackDuration(
            containerDuration: 10, streamEnd: nil, tagEnd: 2,
            hasPacketAfterTagEnd: false, scanCompletedToEnd: false
        ) == 10)
        // Vollständig bis Containerende ohne spätere Pakete bestätigt -> tatsächlich kürzere Spur.
        #expect(PreviewDecoder.resolveTrackDuration(
            containerDuration: 10, streamEnd: nil, tagEnd: 2,
            hasPacketAfterTagEnd: false, scanCompletedToEnd: true
        ) == 2)
        // Verlässliche Stream-Dauer aus Containerfeldern gilt direkt.
        #expect(PreviewDecoder.resolveTrackDuration(
            containerDuration: 10, streamEnd: 4, tagEnd: 2,
            hasPacketAfterTagEnd: nil, scanCompletedToEnd: false
        ) == 4)
        // Paketzeitstempel-Parser zieht origin korrekt ab.
        let csv = Data("1.500,1.500\n4.250,N/A\nN/A,6.000\n".utf8)
        #expect(PreviewDecoder.parsePacketTimestamps(csv, origin: 1.0) == [0.5, 3.25, 5.0])
    }

    @Test("Nur vollständige lokale Installationen im selben Verzeichnis verwenden")
    func installedTools() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let a = root.appendingPathComponent("a")
        let b = root.appendingPathComponent("b")
        defer { try? FileManager.default.removeItem(at: root) }
        for directory in [a, b] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let paths = [a.path, b.path]
        #expect(throws: TagError.toolNotFound(name: "ffmpeg + ffprobe")) {
            try PreviewDecoder.toolDirectory(in: paths)
        }
        // Die Platzhalter dienen nur zur Prüfung der Pfadsuche.
        for file in [a.appendingPathComponent("ffmpeg"), b.appendingPathComponent("ffprobe")] {
            try FileManager.default.createSymbolicLink(atPath: file.path, withDestinationPath: "/usr/bin/true")
        }
        #expect(throws: TagError.toolNotFound(name: "ffmpeg + ffprobe")) {
            try PreviewDecoder.toolDirectory(in: paths)
        }
        try FileManager.default.createSymbolicLink(atPath: b.appendingPathComponent("ffmpeg").path,
                                                  withDestinationPath: "/usr/bin/true")
        #expect(try PreviewDecoder.toolDirectory(in: paths) == b.path)
    }
}
#endif
