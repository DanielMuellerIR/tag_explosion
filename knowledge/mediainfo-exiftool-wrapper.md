# mediainfo/exiftool-Wrapper: Fallen (Stand 2026-12-26)

## Windows: gleichnamige Programme

Die GUI und die Kommandozeile heißen beide `MediaInfo.exe`. Bei automatischer
Suche kann auch ohne PATH-Eintrag die GUI im Programme-Ordner auftauchen.
Sie wartet auf Eingaben, bis der Inspektor nach 15 Sekunden abbricht.
`MediaInfoReader` prüft deshalb vor dem Aufruf das Subsystem im PE-Header.
Nur Konsolenprogramme kommen infrage, auch bei expliziter Pfadangabe.
Der [WinGet-Eintrag für die CLI](https://github.com/microsoft/winget-pkgs/tree/master/manifests/m/MediaArea/MediaInfo/26.12)
heißt `MediaArea.MediaInfo`.

## mediainfo (26.05)

- **JSON kann kaputtes UTF-8 enthalten:** Latin1-/MacRoman-Bytes aus
  ID3v1/v2.3-Tags werden als Lone-Surrogates escaped (`\udcfc` = Byte 0xFC,
  à la Python surrogateescape). JSON-Parser verlieren/verweigern das →
  `MediaInfoReader.repairSurrogateEscapes` stellt unabhängig von der
  Großschreibung der Hexziffern das ROHE Byte wieder her; erst `decodeLossyJSON`
  entscheidet die Kodierung. Eine vorschnelle Latin1-Deutung machte aus
  `\udc8a` (MacRoman „ä") das Steuerzeichen U+008A.
  Diese Reparatur gilt ausschließlich für den vom Aufrufer als JSON benannten
  Ausgabepfad. In MediaInfo-/Calibre-Klartext und stderr kann `\udcfc`
  wörtlicher Text sein — auch nach einer führenden `[`- oder `{`-Klammer.
  Deshalb wählen die Aufrufer ausdrücklich `decodeLossyJSON` oder
  `decodeLossyPlainText`; eine Heuristik anhand des ersten Zeichens machte aus
  einer Fehlermeldung wie `[Warnung] \udcfc` fälschlich „ü"
  (Review-Fund 2026-08-30).
- **Kodierungs-Fallback je Textfeld, nie global:** Scheitert die strikte
  UTF-8-Dekodierung, bleiben gültige UTF-8-Sequenzen erhalten; nur die
  tatsächlich ungültigen Bytes werden dekodiert. Ein globaler Umschalter würde
  wegen eines einzigen Fremd-Bytes auch korrekte UTF-8-Tags zerlegen: Die
  Fortsetzungsbytes von Emoji (z.B. `F0 9F 98 80`) liegen selbst im
  C1-Bereich und sind KEIN MacRoman-Signal.
  - **Entscheidungseinheit ist das TEXTFELD**, nicht der Bericht und nicht der
    einzelne Byte-Lauf. Eine Entscheidung pro Bericht ließ ein C1-Byte alle
    anderen Felder verfälschen (Review-Fund 2026-08-17); eine pro Lauf mischte
    innerhalb eines Feldes zwei Kodierungen und machte aus „Bäckereistraße"
    ein „Bäckereistra§e" (Review-Fund 2026-08-18).
  - **Feldgrenze:** immer der Zeilenumbruch; NUR bei JSON zusätzlich das
    unmaskierte Anführungszeichen. Beginnt die Ausgabe nach Weißraum mit `{`
    oder `[`, gilt sie als JSON. Galt das Anführungszeichen überall als
    Grenze, zerteilte es in einer Klartextzeile den Wert selbst
    (`Titel: Der "Bär" aus der Straße`) und nahm dem zweiten Teil sein
    MacRoman-Signal (Review-Fund 2026-08-20).
  - **Zur Wahl stehen MacRoman und Windows-1252**, nicht MacRoman und reines
    Latin-1: cp1252 ist in ID3v2.3 die real verbreitete Kodierung und belegt
    0x80–0x9F mit sichtbaren Zeichen (Gedankenstrich 0x96, typografischer
    Apostroph 0x92, Auslassungspunkte 0x85); ab 0xA0 sind beide gleich. Die
    Tabelle für 0x80–0x9F steht ausgeschrieben in `MediaInfoReader`, weil
    `String.Encoding.windowsCP1252` nicht auf jeder Plattform verfügbar ist.
  - **Gewählt wird über eine Plausibilitätswertung des ganzen Feldes**, nicht
    mehr allein am Vorkommen eines C1-Bytes: Ein Buchstabe zählt mehr als ein
    Symbol, und ein Großbuchstabe direkt hinter einem Buchstaben („BŠckerei")
    zählt stark dagegen. Bei Gleichstand entscheidet weiterhin das C1-Byte für
    MacRoman — dann fehlt schlicht der Zusammenhang, etwa bei einem Feld aus
    einem einzigen Byte. Die reine C1-Regel zog sonst ein „Café – Bar" (é plus
    Gedankenstrich) komplett auf MacRoman und machte „CafÈ ñ Bar" daraus
    (Review-Fund 2026-08-20).
- JSON-Objekt-Reihenfolge geht durch `JSONSerialization` verloren → Original-
  Reihenfolge je Track und verschachteltem `extra`-Objekt mit dem kleinen
  strukturtreuen Lexer aus dem JSON-Text rekonstruieren. Eine globale Suche
  übernimmt ab dem zweiten Track fälschlich die Reihenfolge des ersten.
- Kaputtes oder strukturell falsches MediaInfo-JSON ist ein Fehler, kein
  erfolgreicher Bericht mit null Tracks. stdout und stderr externer Werkzeuge
  immer gleichzeitig leeren, damit keine volle Pipe den Prozess blockiert.
- Die App liest JSON plus Text zum Kopieren. `tagx info` fordert nur Text
  oder bei `--json` nur JSON an (jeweils ein Werkzeugprozess).
- `MediaInfoTab` nutzt `MediaInfoCache`: Schlüssel aus kanonischem Pfad,
  FileStamp und Ausgabeart; höchstens acht Berichte/8 MiB Textdaten, älteste
  Benutzung zuerst verdrängt. Neue Stempel verwerfen alte Berichte.
  Identische laufende Anfragen teilen einen Prozessauftrag, besitzen aber
  getrennte Continuations: Abbruch beendet den eigenen Aufrufer sofort; erst
  der letzte Abonnent beendet den gemeinsamen Werkzeugprozess.
- `ExternalToolRunner` startet über `posix_spawn` eine eigene Prozessgruppe.
  stdout und stderr werden parallel geleert. Abbruch sendet SIGTERM an die
  Gruppe, nach 300 ms SIGKILL. Auch Nachkommen mit geerbten Pipes werden so
  beendet. Reaping und Freigabe der PID erfolgen unter dem Signal-Lock, damit
  kein verzögertes Signal eine wiederverwendete PID treffen kann. Bei Abbruch
  bleibt der Leiter bis zum Gruppen-SIGKILL unreaped, auch wenn Nachkommen
  ihre Pipes bereits geschlossen haben. Eine eigene
  Queue verhindert, dass IO-Last die Abbruchsignale hinten anstellt.
  Normale produktive Aufrufe haben weiterhin kein pauschales Zeitlimit.
- Byte-Dekodierung liegt in `ExternalToolText`; Prozessrunner und andere
  Backends benötigen dadurch keine MediaInfo-Parserlogik.
- **Linux-Engine: Pfadänderungen über einen Prozessneustart prüfen.** Unter
  Swift 6.2.1 konnte ein direkt nach `UserDefaults.set` beendeter Prozess den
  MediaInfo-Pfad verlieren. `AppPreferences` prüft deshalb den Rückgabewert
  von `synchronize()`. Zum Nachweis den Pfad setzen beziehungsweise
  zurücksetzen und das Ergebnis jeweils aus einer neu gestarteten IPC-Engine
  lesen.

### Messung 2026-09-05

`MediaInfoCacheTests.demandAndCache` vergleicht die bisherige Doppelabfrage
(`both`) mit Textbedarf und Cache. Fake-Werkzeug mit 50 ms Pause pro Aufruf,
Einzelmessung im vollständigen Core-Testlauf: beide Ausgaben 0,227 s, nur Text
0,065 s, Cache 0,000179 s. Prozessanzahl und Ausgabeidentität sind die stabilen
Nachweise (2 → 1 bzw. 0); diese Zeiten gelten nicht allgemein für reale Medien.
Der forkende Pipe-Test brauchte vor der Prozessgruppen-Korrektur 2,002 s nach
Abbruch; danach 0,508 s unter voller Testlast (isoliert etwa 0,35 s).

### Vereinfachung 2026-09-08

`ExternalToolText` merkt die Positionen fremder Byteabschnitte je Feld beim
Durchlauf. Die Kodierungswertung besucht nur diese Abschnitte, statt für
jedes Feld erneut den gesamten Bericht zu durchsuchen. Ein optimierter
Standalone-Build mit 10.000 MacRoman-Zeilen benötigte vorher 159 ms, danach
21 ms; die vollständige UTF-8-Ausgabe war bytegleich.

Der Bedarfstest zählt weiterhin sämtliche Prozessaufrufe, Invalidierungen
und Verdrängungen. Seine künstlichen 50-ms-Pausen und die davon bestimmten
Benchmark-Ausgaben entfallen. Geteilte laufende Anfragen prüft der separate
Abonnententest über eine ausdrückliche Freigabe. Der isolierte Bedarfstest
sank von 1,358 auf 0,235 s; unabhängige Cache-/Abbruchtests laufen parallel.
Nachweis: 500 Core-Tests und 119 App-Tests bestanden.

## exiftool (13.55)

- **MWG-Tags brauchen `-use MWG`** in JEDEM Aufruf (lesen und schreiben),
  sonst „MWG:Title doesn't exist or isn't writable".
- **MWG hat KEIN Title-Tag!** Writable: City, Copyright, Country, CreateDate,
  Creator, DateTimeOriginal, Description, Keywords, Location, ModifyDate,
  Orientation, Rating, State. Titel → `XMP-dc:Title` (so auch Apple Fotos).
- Listen ersetzen: `-MWG:Keywords=` (löschen) gefolgt von `-MWG:Keywords+=wert`
  pro Eintrag.
- GPS bequem: `-GPSLatitude*=50.9` (mit Stern) setzt Wert UND Ref-Tag aus dem
  Vorzeichen. Löschen: alle vier Tags (`GPSLatitude/Longitude` + `…Ref`) leeren.
- exiftool prüft die fachlichen Wertebereiche nicht: Es speichert etwa Breite
  91°, Länge 181° und Bewertung 99 mit Exit-Code 0. Die Prüfung ist deshalb
  bewusst ZWEIGETEILT (Review-Fund 2026-08-17, siehe
  [archiv-restore-vertrag.md](archiv-restore-vertrag.md)):
  - `ExifTool.requireValidCoreFields` prüft die Wertebereiche der Oberfläche
    (Bewertung −1…5, GPS-Grenzen). Sie gilt für eine vom Nutzer gewünschte
    Änderung — CLI (`Sources/tagx/ExifCommand.swift`) und App
    (`AppModel.swift`).
  - `ExifTool.requireWritableCoreFields` prüft nur die technische
    Schreibbarkeit (GPS vollständig und endlich). Sie gilt für den
    Archivimport (`TagArchive.swift`): Ein Bestandswert wie Bewertung 6 lag
    vor dem Backup wirklich in der Datei und muss dorthin zurückkönnen.
- **Bewertung ist ein Optional:** `ImageCoreFields.rating` ist `Int?`; nil
  heißt „die Datei trägt gar kein Rating-Tag", jeder Wert ist ein echter Wert.
  −1 ist Adobes dokumentiertes „abgelehnt" und wird von Bridge und Lightroom
  wirklich geschrieben — als Leerwert missverstanden löschte ein Restore genau
  dieses Tag, und der Read-back konnte es nicht merken (Review-Fund
  2026-08-20). Im Archivschema 1 stand −1 noch für beides; `TagArchiveIO`
  rechnet solche Archive beim Lesen um.
- `-overwrite_original` verhindert `_original`-Duplikate; `-n` für numerische
  Werte (GPS dezimal), sonst kommen formatierte Strings.

## Synchrone Leser und Swift-Tasks (2026-09-08)

`Task.detached` ist kein eigener Thread für blockierende Arbeit. Ein synchroner
MediaInfo-Leser kann einen Thread des begrenzten Swift-Executors belegen,
während Abbruch und weitere Abonnenten auf eben diese Threads warten.
Auf dem macOS-CI-Runner schlugen dadurch Abbruch- und Gate-Tests nach 60 s
fehl; längere Prozesslaufzeiten behoben die Konkurrenz nicht.

`MediaInfoCache` führt den synchronen Leser deshalb über
`DispatchQueue.global(qos: .userInitiated).async` aus. Nur die fertige Antwort
kehrt als Task zum Actor zurück. Die direkten Prozess-Abbruchtests benutzen
Dispatch plus Continuation; sie blockieren den Swift-Executor ebenfalls nicht.
Der gezielte Lauf aller fünf Cache-/Abbruchtests mit
`LIBDISPATCH_COOPERATIVE_POOL_STRICT=1` besteht in 0,641 s.
