// Ein externer Prozess muss stdout und stderr parallel leeren. Sonst kann ein
// einzelner voller Pipe-Puffer den Kindprozess und damit den Testlauf festhalten.
import Foundation
import TagExplosionTestSupport
import Testing
@testable import TagExplosionCore

@Suite("MediaInfoReader Prozess")
struct MediaInfoReaderProcessTests {

    @Test("Gleichnamige Windows-GUI ist kein MediaInfo-Kommandozeilenprogramm")
    func windowsConsoleSubsystem() {
        var header = Data(repeating: 0, count: 512)
        header[0] = 0x4d
        header[1] = 0x5a
        header[60] = 128
        header[128] = 0x50
        header[129] = 0x45
        header[148] = 240
        header[152] = 0x0b
        header[153] = 2
        header[220] = 2
        #expect(!MediaInfoReader.isWindowsConsoleExecutable(header))
        header[220] = 3
        #expect(MediaInfoReader.isWindowsConsoleExecutable(header))
        header[153] = 1
        #expect(MediaInfoReader.isWindowsConsoleExecutable(header))
        #expect(!MediaInfoReader.isWindowsConsoleExecutable(header.prefix(220)))
        header[63] = 0xff
        #expect(!MediaInfoReader.isWindowsConsoleExecutable(header))
    }

    @Test("Jeder Track behält seine eigene Feldreihenfolge")
    func preservesOrderPerTrack() throws {
        let json = #"""
        {
          "media": {
            "track": [
              {"@type":"General", "First":"1", "Second":"2"},
              {"@type":"Audio", "Second":"3", "First":"4",
               "extra":{"Zeta":"z", "Alpha":"a"}}
            ]
          }
        }
        """#

        let tracks = try MediaInfoReader.parseTracks(jsonData: Data(json.utf8))

        #expect(tracks.count == 2)
        #expect(tracks[0].fields.map(\.key) == ["First", "Second"])
        #expect(tracks[1].fields.map(\.key) == [
            "Second", "First", "extra.Zeta", "extra.Alpha",
        ])
    }

    @Test("Unlesbares MediaInfo-JSON wird nicht als leerer Erfolg gemeldet")
    func invalidJSONThrows() {
        #expect(throws: (any Error).self) {
            _ = try MediaInfoReader.parseTracks(jsonData: Data("kein JSON".utf8))
        }
        #expect(throws: (any Error).self) {
            _ = try MediaInfoReader.parseTracks(jsonData: Data(#"{"media":{}}"#.utf8))
        }
    }

    @Test("Surrogate-Escapes werden unabhängig von der Hex-Schreibweise repariert")
    func repairsUppercaseSurrogateEscape() {
        let raw = Data(#"{"value":"B\uDCFCro"}"#.utf8)
        // Die Reparatur stellt das ROHE Byte wieder her (0xFC); erst die
        // Kodierungsentscheidung in decodeLossyJSON deutet es (hier: Latin1 „ü“).
        let expected = Data(#"{"value":"B"#.utf8) + Data([0xFC]) + Data(#"ro"}"#.utf8)
        #expect(MediaInfoReader.repairSurrogateEscapes(in: raw) == expected)
        #expect(MediaInfoReader.decodeLossyJSON(raw) == #"{"value":"Büro"}"#)
    }

    @Test("Surrogate-Escape eines MacRoman-Bytes erreicht den MacRoman-Fallback")
    func surrogateEscapeKeepsMacRomanSignal() {
        // \udc8a steht für das Rohbyte 0x8A — MacRomans „ä“. Würde die
        // Reparatur es vorschnell als Latin1 deuten, entstünde das
        // Steuerzeichen U+008A statt des Umlauts.
        let raw = Data(#"{"value":"B\udc8ackerei"}"#.utf8)
        #expect(MediaInfoReader.decodeLossyJSON(raw) == #"{"value":"Bäckerei"}"#)
    }

    @Test("MacRoman-Steuerbereich und häufiges Latin-1 bleiben unterscheidbar")
    func decodesMacRomanBeforeLatin1() {
        // 0x8A ist in MacRoman „ä“, in Latin-1 dagegen ein Steuerzeichen.
        #expect(MediaInfoReader.decodeLossyPlainText(Data([0x8A])) == "ä")
        // 0xFC ist dagegen das häufige Latin-1-„ü“; MacRoman würde daraus
        // ein Cedille-Zeichen machen und darf hier nicht blind gewinnen.
        #expect(MediaInfoReader.decodeLossyPlainText(Data([0xFC])) == "ü")
    }

    @Test("Gültiges UTF-8 bleibt trotz einzelner fremd kodierter Bytes erhalten")
    func keepsValidUTF8NextToForeignBytes() {
        // Die Fortsetzungsbytes von „😀“ (F0 9F 98 80) liegen teils im
        // C1-Bereich. Ein einzelnes Latin1-Byte daneben darf den Bericht
        // nicht komplett auf MacRoman umschalten und das Emoji zerlegen.
        let raw = Data("Titel 😀 ".utf8) + Data([0xE4]) + Data(" Ende".utf8)
        #expect(MediaInfoReader.decodeLossyPlainText(raw) == "Titel 😀 ä Ende")
        // Und umgekehrt: Ein echtes MacRoman-Signal (C1-Byte 0x8A unter den
        // UNGÜLTIGEN Bytes) gewinnt weiterhin, ohne das Emoji anzutasten.
        let macRoman = Data("Titel 😀 ".utf8) + Data([0x8A]) + Data(" Ende".utf8)
        #expect(MediaInfoReader.decodeLossyPlainText(macRoman) == "Titel 😀 ä Ende")
    }

    // Swift Testing akzeptiert Zeitgrenzen bewusst nur in Minuten. Eine Minute
    // ist hier ein harter Hänger-Schutz; der lokale Hilfsprozess braucht sonst
    // nur Millisekunden.
    @Test("Große stdout- und stderr-Pipes enden mit vollständigem Fehlertext", .timeLimit(.minutes(1)))
    func drainsBothPipesBeforeReportingFailure() throws {
        // 256 KiB je Stream liegen deutlich über den üblichen Pipe-Puffern.
        let repetitions = 256
        let stdoutChunk = String(repeating: "O", count: 1024)
        let stderrChunk = String(repeating: "E", count: 1024)
        let script = """
        i=0
        while [ "$i" -lt \(repetitions) ]; do
          printf '%s' '\(stdoutChunk)'
          printf '%s' '\(stderrChunk)' >&2
          i=$((i + 1))
        done
        exit 23
        """

        do {
            #if os(Windows)
            let python = try #require(TestProcessTools.pythonExecutable())
            let pyScript = """
            import sys
            for _ in range(\(repetitions)):
                sys.stdout.write('\(stdoutChunk)')
                sys.stderr.write('\(stderrChunk)')
            sys.stdout.flush()
            sys.stderr.flush()
            sys.exit(23)
            """
            _ = try MediaInfoReader.run(python, ["-c", pyScript], processTimeout: 5)
            #else
            _ = try MediaInfoReader.run(
                "/bin/sh",
                ["-c", script],
                // Der Prozess-Timeout beendet einen echten Pipe-Hänger auch,
                // wenn die Swift-Testing-Zeitgrenze den blockierten Aufruf
                // selbst nicht unterbrechen kann.
                processTimeout: 5
            )
            #endif
            Issue.record("Der Hilfsprozess muss mit Exit 23 fehlschlagen")
        } catch MediaInfoReader.ProcessTimeoutError.exceeded {
            Issue.record("Der Hilfsprozess überschritt den Prozess-Timeout")
        } catch let error as TagError {
            guard case .toolFailed(let name, let exitCode, let stderr) = error else {
                Issue.record("Unerwarteter TagError: \(error)")
                return
            }
            #if !os(Windows)
            #expect(name == "sh")
            #else
            #expect(!name.isEmpty)
            #endif
            #expect(exitCode == 23)
            #expect(stderr == String(repeating: stderrChunk, count: repetitions))
        }
    }

    #if !os(Windows)
    @Test("Ein Signal wird von einem identischen Exitcode unterschieden")
    func distinguishesSignalFromExitCode() throws {
        #expect(throws: TagError.toolFailed(name: "sh", exitCode: 15, stderr: "")) {
            _ = try ExternalToolRunner.run("/bin/sh", ["-c", "exit 15"])
        }
        #expect(throws: TagError.toolTerminated(name: "sh", signal: 15, stderr: "")) {
            _ = try ExternalToolRunner.run("/bin/sh", ["-c", "kill -TERM $$"])
        }
    }
    #endif

    // MARK: - Review-Fund 2026-08-17

    @Test("MacRoman und Latin-1 duerfen im selben Bericht nebeneinander stehen")
    func decidesEncodingPerInvalidRun() {
        // Ein einziges C1-Byte irgendwo im Bericht zog vorher ALLE unguel­tigen
        // Laeufe auf MacRoman: Ein Feld mit 0x8A (MacRoman „ae") verfaelschte
        // damit ein anderes Feld mit 0xFC (Latin-1 „ue").
        var raw = Data(#"{"a":"B"#.utf8)
        raw.append(0x8A)                      // MacRoman „ä"
        raw.append(contentsOf: Data(#"ckerei","b":"T"#.utf8))
        raw.append(0xFC)                      // Latin-1 „ü"
        raw.append(contentsOf: Data(#"r"}"#.utf8))

        let decoded = MediaInfoReader.decodeLossyJSON(raw)

        #expect(decoded.contains("Bäckerei"))
        #expect(decoded.contains("Tür"))
    }

    @Test("Ein gueltiges Surrogatpaar bleibt unangetastet")
    func keepsValidSurrogatePairs() {
        // `\ud83d\udcfc` ist ein echtes Zeichen jenseits der BMP. Die zweite
        // Haelfte wurde vorher zum Rohbyte 0xFC umgebaut und das JSON damit
        // zerstoert.
        let raw = Data(#"{"v":"\ud83d\udcfc"}"#.utf8)
        let repaired = MediaInfoReader.repairSurrogateEscapes(in: raw)
        #expect(repaired == raw)
        // Und das Ergebnis bleibt gueltiges JSON mit dem richtigen Zeichen.
        struct Wrapper: Decodable { let v: String }
        let decoded = try? JSONDecoder().decode(Wrapper.self, from: repaired)
        #expect(decoded?.v == "📼")
    }

    @Test("Ein doppelter Backslash leitet keine Escape-Folge ein")
    func keepsLiteralBackslashEscapes() {
        // `\\udcfc` meint in JSON den Text „udcfc" hinter einem literalen
        // Backslash — kein Escape. Vorher wurde daraus ein Rohbyte.
        let raw = Data(##"{"v":"\\udcfc"}"##.utf8)
        #expect(MediaInfoReader.repairSurrogateEscapes(in: raw) == raw)
    }

    @Test("Klammer-beginnender Surrogat-Text bleibt in stderr wörtlich")
    func bracketedPlainTextDoesNotRepairSurrogateSpelling() {
        // Lone-Surrogate-Escapes erzeugt MediaInfo nur im JSON. In einer
        // Fehlerzeile kann dieselbe Zeichenfolge wörtlich vorkommen und mit
        // einer Klammer beginnen. Der Aufrufer kennt stderr als Klartext; eine
        // Heuristik anhand des ersten Zeichens würde daraus fälschlich „ü“.
        let expected = #"[Warnung] \udcfc"#
        do {
            #if os(Windows)
            let python = try #require(TestProcessTools.pythonExecutable())
            _ = try MediaInfoReader.run(
                python, ["-c", #"import sys; sys.stderr.write(r'[Warnung] \udcfc'); sys.exit(7)"#])
            #else
            _ = try MediaInfoReader.run(
                "/bin/sh", ["-c", "printf '%s' '\(expected)' >&2; exit 7"])
            #endif
            Issue.record("Der Hilfsprozess muss mit Exit 7 fehlschlagen")
        } catch let error as TagError {
            guard case .toolFailed(_, let exitCode, let stderr) = error else {
                Issue.record("Unerwarteter TagError: \(error)")
                return
            }
            #expect(exitCode == 7)
            #expect(stderr == expected)
        } catch {
            Issue.record("Unerwarteter Fehler: \(error)")
        }
    }

    @Test("Ein einzelnes Byte-Escape wird weiterhin zum Rohbyte")
    func stillRepairsLoneByteEscapes() {
        let raw = Data(#"{"v":"T\udcfcr"}"#.utf8)
        var erwartet = Data(#"{"v":"T"#.utf8)
        erwartet.append(0xFC)
        erwartet.append(contentsOf: Data(#"r"}"#.utf8))
        #expect(MediaInfoReader.repairSurrogateEscapes(in: raw) == erwartet)
    }

    // MARK: - Review-Fund 2026-08-18

    @Test("Ein MacRoman-Feld bleibt trotz Nicht-C1-Bytes vollstaendig MacRoman")
    func decidesEncodingPerField() {
        // „Bäckereistraße" in MacRoman: das ä ist 0x8A (C1-Bereich, eindeutiges
        // MacRoman-Signal), das ß dagegen 0xA7 — dazwischen liegt gültiges
        // ASCII. Die Entscheidung je ungültigem LAUF nahm für den zweiten Lauf
        // mangels C1-Byte Latin-1 an und machte aus dem ß ein „§".
        var raw = Data(#"{"a":"B"#.utf8)
        raw.append(0x8A)                      // MacRoman „ä"
        raw.append(contentsOf: Data("ckereistra".utf8))
        raw.append(0xA7)                      // MacRoman „ß", in Latin-1 „§"
        raw.append(contentsOf: Data(#"e","b":"T"#.utf8))
        raw.append(0xFC)                      // Latin-1 „ü" im NACHBARFELD
        raw.append(contentsOf: Data(#"r"}"#.utf8))

        let decoded = MediaInfoReader.decodeLossyJSON(raw)

        #expect(decoded.contains("Bäckereistraße"))
        // Das Nachbarfeld bleibt davon unberührt — sonst wäre nur der alte
        // Fehler „ein C1-Byte schaltet den ganzen Bericht um" zurück.
        #expect(decoded.contains("Tür"))
    }

    // MARK: - Review-Fund 2026-08-20

    @Test("Ein Anfuehrungszeichen im Wert trennt eine Klartextzeile nicht")
    func quotesInsidePlainTextValueDoNotSplitField() {
        // „Der \"Bär\" aus der Straße" in MacRoman. Das Anführungszeichen galt
        // in JEDER Ausgabe als Feldgrenze; damit lag das ß (0xA7) in einem
        // eigenen Feld ohne C1-Signal und wurde zum „§".
        var raw = Data("Titel: Der \"B".utf8)
        raw.append(0x8A)                      // MacRoman „ä"
        raw.append(contentsOf: Data("r\" aus der Stra".utf8))
        raw.append(0xA7)                      // MacRoman „ß"
        raw.append(contentsOf: Data("e".utf8))

        let decoded = MediaInfoReader.decodeLossyPlainText(raw)

        #expect(decoded == "Titel: Der \"Bär\" aus der Straße")
    }

    @Test("Ein maskiertes Anfuehrungszeichen trennt auch im JSON nicht")
    func escapedQuoteInJSONDoesNotSplitField() {
        // Im JSON IST das Anführungszeichen die Feldgrenze — ein maskiertes
        // \" gehört aber zum Wert.
        var raw = Data(#"{"a":"B"#.utf8)
        raw.append(0x8A)                      // MacRoman „ä"
        raw.append(contentsOf: Data(##"r \" Stra"##.utf8))
        raw.append(0xA7)                      // MacRoman „ß"
        raw.append(contentsOf: Data(#"e"}"#.utf8))

        let decoded = MediaInfoReader.decodeLossyJSON(raw)

        #expect(decoded.contains(#"Bär \" Straße"#))
    }

    @Test("Ein cp1252-Gedankenstrich zieht das Feld nicht auf MacRoman")
    func windows1252PunctuationKeepsUmlautsIntact() {
        // „Café – Bar": 0xE9 ist in Windows-1252 „é", 0x96 der Gedankenstrich.
        // Das C1-Byte 0x96 schaltete vorher das GANZE Feld auf MacRoman und
        // machte aus dem é ein „È".
        var raw = Data("Caf".utf8)
        raw.append(0xE9)
        raw.append(contentsOf: Data(" ".utf8))
        raw.append(0x96)
        raw.append(contentsOf: Data(" Bar".utf8))

        #expect(MediaInfoReader.decodeLossyPlainText(raw) == "Café – Bar")
    }

    @Test("Ein Grossbuchstabe am Wortanfang bleibt Windows-1252")
    func uppercaseAtWordStartStaysWindows1252() {
        // 0xC4/0xD6 sind in Windows-1252 „Ä"/„Ö" und stehen am Wortanfang —
        // eine Bewertung, die jeden Großbuchstaben bestraft, läge hier falsch.
        var raw = Data("Testk".utf8)
        raw.append(0xFC)
        raw.append(contentsOf: Data("nstler ".utf8))
        raw.append(0xC4)
        raw.append(contentsOf: Data("rger ".utf8))
        raw.append(0xD6)
        raw.append(contentsOf: Data("se".utf8))

        #expect(MediaInfoReader.decodeLossyPlainText(raw) == "Testkünstler Ärger Öse")
    }

    @Test("Zeilen einer Klartextausgabe entscheiden getrennt")
    func decidesEncodingPerLineInPlainText() {
        // Calibre und mediainfo geben auch reinen Text aus; dort ist die Zeile
        // die Feldgrenze.
        var raw = Data("Titel: B".utf8)
        raw.append(0x8A)                      // MacRoman „ä"
        raw.append(contentsOf: Data("r\nAutor: T".utf8))
        raw.append(0xFC)                      // Latin-1 „ü"
        raw.append(contentsOf: Data("r".utf8))

        let decoded = MediaInfoReader.decodeLossyPlainText(raw)

        #expect(decoded.contains("Bär"))
        #expect(decoded.contains("Tür"))
    }
}
