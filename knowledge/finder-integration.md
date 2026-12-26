# Finder-Integration ohne Xcode-Projekt

**Trigger:** Quick-Look-Vorschau, Leertastenhelfer, Finder-Dienst,
Erweiterungsbuild oder Signierung der eingebetteten Komponenten.

Seit 0.47.0 baut das App-SwiftPM-Paket ein zusätzliches Executable mit
`-parse-as-library`, `-application-extension` und dem Foundation-Einstieg
`NSExtensionMain`. `build.sh` verpackt es als moderne `.appex` unter
`Contents/PlugIns`. Das Projekt benötigt weiterhin kein Xcode-Projekt.

## Leertaste ab 0.57.0

Die normale Leertaste im Finder lässt sich in den App-Einstellungen
optional für Audio und Video verwenden. Das eingebettete Anmeldeobjekt
`Contents/Library/LoginItems/Tag Explosion Finder.app` wird über
[SMAppService](https://developer.apple.com/documentation/servicemanagement/smappservice/loginitem%28identifier%3A%29)
registriert. Beim Ausschalten beendet macOS den Helfer wieder. Er hat
eigene signierte TagLib-Bibliotheken, Lokalisierungen und eine eigene
Freigabe für Bedienungshilfen. Die App prüft den gemeldeten Status gegen
die Prozess-ID. Weder Dateipfade noch Tasteneingaben landen im Status.

- `FinderKeys` bindet den Event-Tap nur an die aktuelle Finder-Prozess-ID.
  Ein eigener Thread trennt ihn von AppKit und der Videowiedergabe.
  Bei einer neuen Finder-Instanz richtet der Helfer den Tap neu ein.
- `FinderSelection` trennt Tastatur- (`keyQueue`, 35 ms Element-Timeout,
  55 ms Gesamtfrist) und Nachführungsabfragen (`followQueue`, 250 ms
  Element-Timeout), erhält AX-Fehler statt sie zu leeren Arrays zu falten
  und unterscheidet bestätigte Nicht-Mediendateien, Textfokus, fehlende
  Standardfenster, leere Auswahl, ausgelagerte (off-screen) Zeilen ohne
  `AXURL` und vorübergehende Finder-Blockaden. Symlinks und `SF_DATALESS`
  werden weiterhin nicht geöffnet. Erst die übernommene Auswahl legt das
  Vergleichsfenster und den Ordner fest. Ein fehlendes `AXDocument` bezeichnet
  eine virtuelle Ansicht, ein Timeout lässt den Ordner unbekannt.
- `FinderPanel` bleibt ohne Tastaturfokus und steuert die Nachführung über
  `FinderFollowPolicy`. Ein noch ausstehender AX-Aufruf zählt nie als
  Fehlversuch; `.busy`, `.selectedRowUnavailable` und `.emptySelection`
  beenden ein laufendes Video nicht (etwa wenn in einem aktiven Ordner
  fortlaufend neue Dateien eintreffen und die markierte Zeile verschieben).
  Beim App-Wechsel stoppt der Player weiterhin sofort; bei gelöschter
  Datei schließt ein periodischer `FileStamp`-Abgleich das Fenster.
- **Navigation und Zeitsprünge (ab 0.57.5):** Einfache **↑ / ↓**-Tasten
  gehen auch bei offenem Video unverändert an den Finder, sodass das
  Vorschaufenster direkt in der Finder-Sortierung weiterblättert und die
  Datei beim Schließen im Finder markiert bleibt (in der Symbolansicht
  navigieren Pfeile wie üblich räumlich). **← / →** springen ±10 s,
  **⌘↓ / ⌘↑** springen ±60 s und **⌘0** (Haupttastatur 29 oder Ziffernblock 82)
  sowie der Button in der Unterleiste setzen die Fenstergröße auf Standard
  zurück. `mediaKind = .video` greift bereits beim Laden, damit **⌘↑ / ⌘↓**
  und **⌘0** während des Ladens nie versehentlich an den Finder fallen.
- **Fenstergeometrie (ab 0.57.5):** `MovieWindowGeometry` speichert
  Basis-Position (`topLeft`) und optionale manuelle Wunschgröße getrennt
  von einer temporären Seitenleisten-Verbreiterung (`extraWidth`/`shift`).
  `MovieLayout.resolvedFrame` und `clampedFrame` klemmen das Fenster
  horizontal und vertikal vollständig in einen vorhandenen Bildschirm
  (auch bei `didChangeScreenParametersNotification`), ohne die gespeicherte
  Wunschgröße durch temporäres Display-Clamping zu überschreiben.
- Der Finder-Dienst und die Audiovorschau verwenden `PreviewPage`. Die
  Filmansicht `MovieFrame` lädt über dasselbe `PreviewData` einmal pro
  Datei die Tags und MediaInfo. Die Kurzinfo und die rechte Spalte teilen
  sich den Bericht. Bei MOV, MP4 und M4V prüft AVFoundation die Videospur.
  Bei MKV und WebM prüft ab 0.61.0 das separat installierte ffprobe die
  Spuren. Ohne Videospur übernimmt die Audiowiedergabe den Prüfbefund
  für dieselbe Datei und denselben Dateistempel.
- `AVPlayerItem.presentationSize` berücksichtigt die Drehung der Spur.
  Ohne gespeicherte Wunschgröße passt `FinderPanel` das Fenster an das
  Seitenverhältnis an und behält dabei die gespeicherte Position; mit
  gespeicherter Wunschgröße bleibt das Fenster unverändert. Das Video
  bleibt beim Umschalten der Seitenleiste im selben `AVPlayerView`. Die
  Laufzeit stammt vorrangig aus dem Player, die Audiobitrate aus der Tonspur.
- **Wiedergabe ab 0.58.0** – Audio und Video teilen sich in
  `PreviewPlayback` die Zeitsprünge und **K** für Pause und Wiedergabe.
  Beim Halten wiederholt der Event-Tap ausschließlich Sprünge, solange
  Vorschau, Dateifassung und Modifikatoren passen. Jede neue Vorschau hat
  eine eigene Sitzungsnummer. Der Tap liest die Finder-Auswahl beim ersten
  Druck. Die laufende Nachführung ersetzt wiederholte synchrone AX-Abfragen.
  Offene Sprungziele werden aufsummiert, während höchstens ein Sprung beim
  Decoder liegt. **↑ / ↓** bleiben beim Finder, **⌘0** gilt nur für Videos.
  Siehe [Bedienungsanleitung](../README.de.md#finder-integration).
- Die Audioleiste bleibt außerhalb der scrollbaren Angaben sichtbar.
  Leertastenhelfer und Dienst starten den Player unabhängig von MediaInfo.
  Die Erweiterung startet erst nach `viewDidAppear` und erfolgreicher
  Vorbereitung. Wechsel und Ausblenden trennen das Player-Item. So löst
  das Vorladen einer weiteren Datei keine zweite Wiedergabe aus.
  `AudioPreviewKeys` behandelt nur lokale Tastenereignisse des jeweiligen
  Vorschaufensters. Quick Look entscheidet, was die Erweiterung erhält.
  Im Dienst wechseln **↑ / ↓** die Datei bei Mehrfachauswahl.
- **Ogg-Zeitbasis** – Unter macOS 26.7.3 meldete AVFoundation bei jeweils
  60 Sekunden Stille für Vorbis 0 Sekunden und für Opus 91 Sekunden.
  `AVURLAssetPreferPreciseDurationAndTimingKey` lieferte für beide rund 60
  Sekunden und erlaubte den Sprung auf Sekunde 15. Nur für Ogg-Varianten
  diese genauere Ermittlung anfordern.

Zur Abnahme die [Versuche mit der Finder-Leertaste](quick-look-auswahl.md#lokaler-helfer-für-die-normale-leertaste)
am installierten Bundle wiederholen. Beim Videotest einen Film mit
eingeblendetem Sekundenzähler verwenden. Auswahl, Bild und Zeit prüfen,
dann das Fenster schließen und die Navigation im Finder erneut testen.

**Abnahme vom 2026-12-16 auf macOS 26.7.3.** Der notarisiert installierte
Helfer meldete nach der Freigabe der Bedienungshilfen den aktiven Zustand
und blieb nach Beenden des Editors aktiv. Beim ersten Audiolauf schloss sich
die Vorschau einmal vor dem ersten Pfeiltastendruck. Die Ursache blieb
offen. Bei der Wiederholung folgte dasselbe Fenster M4B → M4A → MP3 → M4A.
Die zweite Leertaste schloss es. Beim stummen H.264-Testfilm bestätigte
der Zähler im Bild den Sofortstart und beide Sprungweiten in beide
Richtungen. Escape schloss das Video. Suche und Umbenennen nahmen
Leerzeichen an, die Mehrfachauswahl und Textdatei gingen an Quick Look.
Die separate Erweiterung zeigte Titel und Teaser eines gültigen
`.wwwoerter`-Testbuchs. Die Prüfsummen aller zwölf Dateien blieben gleich.
Neuanmeldung, Finder-Neustart und andere macOS-Versionen wurden nicht geprüft.

Bei größeren Änderungen an der Videovorschau zuerst Layoutvarianten als
Mockups abstimmen. Erst die gewählte Variante vollständig bauen und für die
Auslieferung notarisieren. Beim Vergleich den sofortigen Filmstart, die
kompakte Laufzeitangabe und die über die ganze Überschrift aufklappbare
Seitenleiste berücksichtigen.

**Videovorschau 0.57.1 vom 2026-12-16.** Im installierten Helfer
blieb der Testfilm beim Aufklappen der Tags pausiert. Die vier Pfeile
führten den Zähler von 0 über 10, 70 und 60 zurück auf 0 Sekunden.
**K** setzte die Wiedergabe fort. Beim gedrehten MOV blieb die Bildhöhe
mit und ohne MediaInfo-Spur gleich. Der Wechsel zu M4B zeigte wieder
die Audiovorschau. Die Ausgabe an ein AirPlay-Gerät wurde nicht geprüft.

### Erweiterungen der Vorschau ab 0.59.0

- EPUB 2 und 3 liefern eine Textprobe ab Buchanfang oder Inhaltsziel.
  `EpubReading` folgt der OPF-Lesereihenfolge und wertet Navigation bzw.
  NCX im Archiv aus. Eine Probe umfasst bis zu vier Textseiten mit je
  höchstens 1100 Zeichen. Es gibt keine Webansicht und keine externen Abrufe.
- Ab 0.60.0 misst `Waveform` höchstens 640 Abschnitte mit jeweils maximal
  4096 PCM-Frames. Lange Aufnahmen werden stichprobenartig ausgewertet.
  Kapitelmarken und Sprünge beziehen sich auf die Originalzeit, auch beim
  Wechsel des Tempos. Über die Bedienungshilfen ist die Wellenform ein Regler.
- Ab 0.61.0 startet `PreviewDecoder` für MKV/WebM und bei unterstützten
  Audioformaten nach einem Fehler des Systemdecoders lokale, getrennte
  Prozesse. Die Quick-Look-Erweiterung gibt diesen Weg nie frei.
  Das Eingabeformat und das Protokoll `file` sind fest vorgegeben. Jeder
  Aufruf prüft die Dateifassung vor und nach dem Lesen. Laufzeit und
  Ausgabemengen sind begrenzt. Die Wellenform ist optional.
- `LocalPreviewStream` bedient nur eine Sitzung auf 127.0.0.1. Die
  [ATS-Ausnahme](https://developer.apple.com/documentation/bundleresources/information-property-list/nsapptransportsecurity/nsexceptiondomains)
  gilt nur für diese Adresse in App und Helfer. Die Erweiterung erhält keine
  Ausnahme. Ein ungebündeltes lokales Testfenster ohne App-`Info.plist` deckt
  diese ATS-Konfiguration nicht ab; im gebauten Paket daher prüfen, dass genau
  Haupt-App und Finder-Helfer die `127.0.0.1`-Ausnahme tragen und die
  Quick-Look-Erweiterung nicht. Die HLS-Wiedergabelisten enden an der jeweiligen Spurgrenze,
  bei unbekannter Spurdauer am Containerende (maximal sieben Tage).
  Nur abgerufene Stücke von etwa vier Sekunden werden umgewandelt.
  `PreviewResources` teilt gleichzeitige Abrufe und hält bis zu fünf
  Medienressourcen im Speicher. Ein TCP-Reset meldet den Empfänger sofort
  ab. Ein FIN allein lässt die Antwort noch zu. Sind alle acht Plätze
  belegt, weicht die älteste noch wartende Verbindung mit FIN zuerst.
  Es gibt keine temporäre Filmkopie. `stop()` trennt den Player, schließt
  die Verbindungen und bricht die Prozesse ab. AirPlay ist für diese
  Sitzungen deaktiviert. Die Medienauswahl nutzt für native Filme und
  HLS dieselben AVFoundation-Gruppen. Teste Spurwechsel nach dem
  Einblenden der AVPlayerView, da sie die Anfangsauswahl ändern kann.
- [Lizenz- und Paketgrenzen](../THIRD-PARTY-NOTICES.md#optionale-medienvorschau-und-ffmpeg)
  gelten auch beim Prüfen des DMG. FFmpeg wird weder eingebaut noch geladen.

### Rechte Spalte im Finder

Der [Vorschaubereich](https://support.apple.com/de-de/guide/mac-help/-mchl1e4644c2/mac)
gehört zum Finder. Unter „Darstellung → Vorschauoptionen einblenden“
bestimmt der Anwender, welche der für den Dateityp angebotenen Felder
erscheinen. Für eigene Zeilen in diesem Informationsblock ist keine
öffentliche Schnittstelle bekannt. Die [Schnellaktionen](https://support.apple.com/de-de/guide/mac-help/mchl97ff9142/26/mac/26)
am unteren Rand lassen sich separat anpassen. Eine Aktion kann ein
eigenes Fenster öffnen. Der Leertastenhelfer ändert diese Spalte nicht.

## Quick Look

[Auswahl im Finder und Testmatrix](quick-look-auswahl.md) dokumentiert,
wann die Leertaste den Systemplayer öffnet und welche Kennungen die
Metadatenvorschau erreichen.

Die Erweiterung liest Tags, Audiodaten, Kapitel und Cover über den Core
und ermittelt den Audiocodec mit AudioToolbox. Sie läuft in der Sandbox
und startet keine externen Werkzeuge. Die Typen stehen in
`App/Extensions/Preview-Info.plist`. M4B hat unter macOS eine eigene Kennung
(`com.apple.protected-mpeg-4-audio-b`). Die Kennung allein sagt nichts über
einen tatsächlichen Kopierschutz der Datei aus. macOS entscheidet auch bei
aktivierter Erweiterung selbst über den Vorrang der Systemvorschau.

Für fremde Formate muss die App die Kennung des Anbieters
[importieren](https://developer.apple.com/documentation/uniformtypeidentifiers/defining-file-and-data-types-for-your-app).
Eine zweite Kennung für dieselbe Endung kann die fremde Vorschau verdrängen.
Bei `.wwwoerter` stimmte der Spotlight-Index noch mit dem Anbieter überein,
während `URL.resourceValues(forKeys: [.contentTypeKey])` die abweichende
Kennung lieferte und der Finder auf die generische Vorschau zurückfiel.
Die App importiert deshalb die ursprüngliche Kennung, bleibt alternativer
Betrachter und beansprucht die Vorschau nicht. Bei der Diagnose die aktuelle
Datei-URL, die Deklarationen beider Bundles und die tatsächliche Wahl des
Finders prüfen. Der Bundle-Test sichert diese Zuordnung ab.

Die Stammansicht des `NSViewController` muss bestehen bleiben: Der Quick-Look-
Host bettet sie vor dem asynchronen Lesen ein. Ein späterer Austausch von
`controller.view` hinterließ im echten Lauf eine leere Vorschau. Deshalb wird
nur eine gehostete SwiftUI-Ansicht in den vorhandenen Container eingefügt.
Blockierendes Lesen läuft über `BlockingWork`, die UI-Aktualisierung auf dem
MainActor. Die Metadatenleser schließen die Datei nach dem Lesen. Nur
der Player benötigt während der Wiedergabe weiter Zugriff auf die Datei.

Die Erweiterung hat eigene TagLib-dylibs in `Contents/Frameworks`, weil ihr
`executable_path` ein anderer ist als derjenige der App. Der Release signiert
Bibliotheken, Erweiterung und App in dieser Reihenfolge. Die Prüfung auf
macOS 14 umfasst auch `Contents/PlugIns`.

## Finder-Dienste

„Metadatenvorschau in Tag Explosion“ öffnet ein wiederverwendbares Fenster
für die Auswahl. Die gemeinsame SwiftUI-Ansicht liegt in
`TagExplosionPreviewSupport`. Im Dienst und im Leertastenhelfer
ergänzt `MediaInfoCache` die Audio- und Videodaten. Der Dateistempel verhindert die Kombination
verschiedener Dateistände. Auswahlwechsel erzeugen eine neue Seitenidentität,
damit Zustand und asynchrone Ergebnisse bei der jeweiligen Datei bleiben.

„In Tag Explosion öffnen“ steht unter Dienste im Finder-Kontextmenü. Der Dienst
übernimmt Datei-URLs und ältere `NSFilenamesPboardType`-Listen; Text und
Netzwerk-URLs werden abgelehnt. Die vorhandene `WindowSessions`-Verwaltung
übernimmt Öffnen, Mehrfachauswahl und Kaltstart. macOS kann die Anzeige eines
Dienstes oder einer Quick-Look-Erweiterung pro Benutzer deaktivieren; die
Systemeinstellungen erlauben deren Auswahl.

Ein eigener Finder-Sync-Prozess entfällt: Apple sieht Finder Sync für
Synchronisationsordner vor, nicht als allgemeine Finder-Oberflächen-Erweiterung.
Grundlagen: [Finder Sync](https://developer.apple.com/library/archive/documentation/General/Conceptual/ExtensibilityPG/Finder.html),
[Services Properties](https://developer.apple.com/library/archive/documentation/Cocoa/Conceptual/SysServices/Articles/properties.html),
[QLPreviewingController](https://developer.apple.com/documentation/quicklookui/qlpreviewingcontroller).

## Prüfstand 2026-10-04

- Native EPUB-Vorschau im echten `QLPreviewView`-Host einschließlich Cover,
  Feldern und Scrollbereich visuell geprüft, ohne Fokusübernahme.
- Native MP3-/EPUB-Leser auf synthetischen Dateien geprüft; Originalbytes
  bleiben unverändert. Finder-Dienst prüft Unicode, Leerzeichen,
  Mehrfachauswahl, alte Dateilisten und abgelehnte Nicht-Datei-URLs.
- 143 App-/Vorschau-Tests und Shell-Regressionen für die Mindestversion bestehen.
  Die macOS-Diensteregistrierung enthält den richtigen Selector und den
  deutschen Menütext; dies wurde an der tatsächlichen `pbs`-Registrierung geprüft.
- Release-Bundle einschließlich Erweiterung signiert, notarisiert und von
  Gatekeeper akzeptiert; 9 Mach-O-Dateien erfüllen macOS 14.

## Prüfstand 2026-10-05

- Der echte Finder-Kontextmenüaufruf „Dienste → In Tag Explosion öffnen“
  startet die installierte 0.47.0 kalt und übernimmt beide ausgewählten Dateien
  (MP3 mit Unicode/Leerzeichen sowie EPUB) in die Seitenleiste. Das sichtbare
  MP3 zeigt Titel, Künstler und Cover; die Test-App wurde danach ausgeblendet.
- Der installierte EPUB-Provider zeigt im echten Quick-Look-Host Cover und
  Metadaten. Beim Wechsel vom früheren ad-hoc signierten Testprovider zur
  Developer-ID-Erweiterung verlangte macOS einmal „Dennoch öffnen“; danach
  funktioniert die Vorschau. App-Signatur, Stapler und Gatekeeper bestanden.
- MP3 wird sowohl im Finder als auch im Quick-Look-Host von der Systemvorschau
  dargestellt. Dies ist kein Erfolgsbeleg für unseren MP3-Provider. Aus der
  aktivierten Erweiterung darf kein pauschaler Ersatz der Audio-/Video-
  Inhaltsvorschau abgeleitet werden; weitere Formate wurden nicht visuell geprüft.
- Die synthetischen Auswahl-Dateien bleiben bytegleich. Die Vordergrundtests
  sind kurze Stichproben, kein Langzeit- oder Mehrversionsnachweis.

- 0.47.1 ebenfalls notarisiert installiert und die installierte EPUB-Vorschau
  erneut visuell geprüft; die Developer-ID-Identität bleibt dabei stabil.

## Prüfstand 2026-12-16

- Im nativen Quick-Look-Host unter macOS 26 wählte das System nach der
  Installation von 0.56.0 für M4B, M4A, MP3, FLAC, Ogg, Opus, WAV und AIFF
  den Musikplayer und für MP4 den Filmplayer. MKV und EPUB nutzten
  Erweiterungen. Die EPUB-Ansicht und die fremde Vorschau für
  `.wwwoerter` waren mit Inhalt sichtbar.
- Die Dienstansicht zeigte im lokalen App-Bundle die Audiodaten, eine
  aufklappbare Kapitelliste und beim Wechsel innerhalb der Auswahl ein EPUB.
  Geprüft wurde auch ein AU ohne TagLib-Leser mit aufklappbarem MediaInfo-Bericht.

## Prüfstand 2026-12-24 · 0.58.0

- Unter macOS 26.7.3 liefen stumme Testdateien mit den Endungen AAC, AIFF,
  AU, FLAC, M4A, M4B, MP2, MP3, OGA, OGG, OPUS und WAV. Die Testdateien
  für MKA, TTA, WMA und WV konnte AVPlayer nicht abspielen. Die MKA-Ansicht
  zeigte weiterhin Metadaten und den Wiedergabehinweis. Die Ergebnisse
  gelten für die getesteten Dateien, nicht für jeden Codec im Container.
- Im lokalen Testfenster zeigten die gemeinsame Seite und der
  Quick-Look-Controller die Audioleiste. Die Bedienungshilfen lösten
  Pause, Kapitelwechsel auf Sekunde 90 und Fortsetzen aus. Die Zeitachse
  der gemeinsamen Seite sprang von 90 auf 120 Sekunden. Das Vorladen im
  Controller blieb stumm, das Schließen trennte das Player-Item.
- Synthetische Tastendrücke mit Autorepeat-Flag erreichten über
  `FinderKeys` und `PreviewPlayback` im pausierten H.264-Testfilm die
  Positionen 90, 210, 170 und 50 Sekunden. Die Auswahlabfrage war im
  Test vorgegeben. Die Systemwahl der Erweiterung und den Event-Tap im
  installierten Finder-Helfer für diese Version separat prüfen.
- In den lokalen Testfenstern für die Dienstansicht und den Controller
  erreichten synthetische AppKit-Tasten die Audiovorschau. Ausgehend
  von Pause ergaben dreimal **→**, zweimal **⌘↑**, zweimal **←** und
  einmal **⌘↓** insgesamt 70 Sekunden Vorlauf. **K** setzte fort.

## Prüfstand 2026-12-24 · 0.59.0 bis 0.61.0

- Lokale Testfenster unter macOS 26.7.3 zeigten EPUB-Text und Inhaltsmenü,
  die Audiosteuerung bei 440 Punkten Breite und den Spurauswahlschalter
  auch bei 320 Punkten Videobreite. Die Bedienungshilfen erkannten die
  Menüs und den Positionsregler.
- Die stumm geprüften MP4-, MKV- und WebM-Testfilme wechselten zur zweiten
  Tonspur und zeigten Textuntertitel. Zwei aufeinanderfolgende Sprünge
  um zehn Sekunden erhielten die Pause. Fortsetzen und Schließen funktionierten.
  Für WMA, WV, MKA und TTA lief die Zeitachse mit installiertem FFmpeg
  9.1. Bei zwei Stunden WavPack sprang der pausierte Player auf Sekunde
  7120 und setzte dort fort.
- Die Prüfungen verwendeten die App-Ansichten in einem lokalen Testfenster.
  Die Auswahl durch den installierten Finder sowie die Tonqualität und
  die Synchronität zwischen Bild und Ton sind damit nicht geprüft.
