# Welche Vorschau öffnet die Leertaste im Finder?

**Prüfstand 2026-12-16 · macOS 26.7.3 (25G342), Apple Silicon.** Die
Finder-Leertaste öffnet ohne den [optionalen Helfer](finder-integration.md#leertaste-ab-0570)
bei M4B, M4A, MP3, FLAC, Ogg, Opus, WAV und AIFF den
Apple-Player. Quick Look findet dafür die Erweiterung von Tag Explosion.
Der Systemgenerator erhält trotzdem Vorrang. Bei MKA ist die Lage anders.
Hier zeigt der Finder die Metadaten, obwohl auch dieser Typ zu `public.audio`
gehört. Für weitere Formate lohnt sich deshalb der Test pro Kennung.

## Was Apple dokumentiert

1. LaunchServices kennt die App-Bundles und ihre Typdeklarationen. Ein
   [UTType](https://developer.apple.com/videos/play/tech-talks/10696/)
   beschreibt die Datei, ihre Tags (etwa Endungen) und übergeordnete Typen.
   Die aktuelle URL mit `contentTypeKey` prüfen. Eine Endung kann mehrere
   Kennungen haben. Ein älterer Spotlight-Eintrag kann abweichen.
2. Für **dieselbe** Kennung hat die exportierte Deklaration Vorrang vor
   der importierten. Das ist keine Rangfolge für Vorschauen. Fremde Typen
   [unter ihrer bestehenden Kennung importieren](https://developer.apple.com/documentation/uniformtypeidentifiers/defining-file-and-data-types-for-your-app).
   `CFBundleDocumentTypes`, Rolle und
   [LSHandlerRank](https://developer.apple.com/documentation/bundleresources/information-property-list/cfbundledocumenttypes/lshandlerrank)
   betreffen die Zuständigkeit der App beim Öffnen.
3. Eine Preview Extension meldet ihre Typen in
   `NSExtension.NSExtensionAttributes.QLSupportedContentTypes` an.
   [WWDC19, Session 719](https://developer.apple.com/videos/play/wwdc2019/719/)
   verlangt exakte Kennungen. Auf einen Obertyp als Sammelregistrierung
   ist kein Verlass. Die
   [Quick-Look-UI-Dokumentation](https://developer.apple.com/documentation/quicklookui/)
   beschreibt einen View-Controller oder einen Datenlieferanten
   (`QLPreviewProvider` mit `QLPreviewReply`). Beide verwenden denselben
   Erweiterungspunkt. Keiner bietet einen öffentlichen Prioritätsparameter.
4. Über [Anmeldeobjekte und Erweiterungen](https://support.apple.com/guide/mac-help/mtusr003/mac)
   lässt sich die Erweiterung aktivieren. `man pluginkit` beschreibt die
   benutzerbezogenen Zustände `use`, `ignore` und `default`. Eine Rangfolge
   **pro Typ** ist dort nicht beschrieben.

Unter macOS 14 konnten ältere Generatoren und moderne Erweiterungen
nebeneinander vorkommen. [macOS 15, Abschnitt Quick Look, 116791365](https://developer.apple.com/documentation/macos-release-notes/macos-15-release-notes)
kündigt den Wegfall der alten Generatoren an.
[Howard Oakley dokumentiert die Umstellung](https://eclecticlight.co/2024/10/31/how-sequoia-has-changed-quicklook-and-its-thumbnails/).
Auch auf 26 existieren noch systemeigene `.qlgenerator`-Bundles. Daraus folgt
keine Unterstützung für eigene Generatoren. Für 14 und 15 gab es keinen
Vergleichslauf. Eine Änderung der Audiopriorität zwischen diesen Versionen
ist damit weder belegt noch ausgeschlossen.

## Was auf diesem System entschieden hat

Im eigenen Testprozess ließ sich der Weg von `QLPreviewView` mit LLDB
nachvollziehen. Die folgenden **privaten Implementierungsdetails** gelten
für diesen Build. Die App verwendet keine dieser privaten Schnittstellen.

- `QLPreview` fragt bei einer Datei über
  `QLGeneratorUTIManager.pluginExistsForPreviewType…` nach dem Anbieter.
  In `_pluginExistsForType:extensionType:outIsViewBased:outShouldUseLegacyGenerator:`
  werden die interne Zuständigkeit, eine Ausnahmeliste, die verfügbare
  Erweiterung, ihr exakter Treffer und ihre Apple-Herkunft getrennt geprüft.
- Bei **allen acht** Zielendungen lag ein exakter Treffer einer fremden
  Erweiterung vor. Die Kennung war zugleich intern beansprucht. Der
  beobachtete Zweig führte zur Suche des Systemgenerators. Das erklärt,
  warum eine zusätzliche exakte Registrierung hier keine Abhilfe schafft.
  Die Systemdatei `Audio.qlgenerator/Contents/Info.plist` nennt den Obertyp
  `public.audio`. Der spätere Renderer heißt `com.apple.qldisplay.Music`.
- **FLAC ist der Gegencheck.** `org.xiph.flac` steht sogar in
  `typesForWhichExternalGeneratorsArePreferred`. Der Zweig für intern
  beanspruchte Typen greift vorher. Anders bei XML und JSON, die ebenfalls
  auf der Liste standen, intern aber nicht beansprucht waren.
- `QLUTIManager.claimedAVTypes` filtert die von AVFoundation über
  `audiovisualTypes` gelieferten Kennungen anhand ihrer Typkonformität.
  `internallyClaimedTypes` übernimmt diese Menge neben weiteren Gruppen
  etwa für Bilder und PDF. Die acht Zielendungen sind in der gefilterten
  Menge vertreten, MKA fehlt. Die AVFoundation-Liste allein garantiert
  keine bestimmte Vorschau.
- Die Auswahl unter Erweiterungen ist ein eigener Schritt.
  `QLExtensionManagerCache.bestMatchingExtensions…` vergleicht unter
  anderem die Kennungen und die Herkunft der Anbieter. Intern gibt es
  auch Suchpfade für Elterntypen. Ein gefundener Kandidat kann danach
  immer noch am Vorrang des Systemgenerators scheitern.
- Im Log des Hosts sieht man über `com.apple.extensionkit:NSExtension` und
  die XPC-Verbindung, welche Erweiterung eine Anfrage bearbeitet.
  PlugInKit meldet verfügbare Kopien und Aktivierung. Quick Look entscheidet
  über die Ausgabe. Bei einer Datenantwort kann das Display-Bundle etwa
  `Text` heißen, obwohl eine Drittanbieter-Erweiterung den Text erzeugt hat.
  Deshalb neben dem Display-Bundle immer den Empfänger nachweisen.

## Finder-Matrix

Stumme, sechs Sekunden lange Dateien im eigenen Finder-Listenfenster.
Auswahl und sichtbares Quick-Look-Fenster über die Bedienungshilfen geprüft,
Leertaste, Pfeil abwärts und erneut Leertaste. Die Zeilen nennen die an der
Datei ermittelte Kennung. `Music` und `Movie` sind Apples Display-Bundles.
`TE` bedeutet `io.github.danielmuellerir.tagexplosion.preview` über
`com.apple.qldisplay.Extensions`. Die Registrierung ist nur dann exakt,
wenn die tatsächlich ermittelte Kennung in der Erweiterung steht.

| Datei | Kennung auf dem Testsystem | Exakt bei TE | Finder 0.56.0 |
|---|---|---|---|
| M4B | `com.apple.protected-mpeg-4-audio-b` | ja | Music |
| M4A | `com.apple.m4a-audio` | ja | Music |
| MP3 | `public.mp3` | ja | Music |
| FLAC | `org.xiph.flac` | ja | Music |
| Ogg, Opus | beide `org.xiph.ogg-audio` | ja | Music |
| WAV | `com.microsoft.waveform-audio` | ja | Music |
| AIFF | `public.aiff-audio` | ja | Music |
| MKA | `org.matroska.mka` | ja | TE |
| MKV | `org.matroska.mkv` | ja | TE |
| MP4 | `public.mpeg-4` | ja | Movie |
| EPUB | `org.idpf.epub-container` | ja | TE |
| WMA | `com.microsoft.windows-media-wma` | erst ab 0.56.1 | Music |
| WavPack | `org.videolan.wv` | erst ab 0.56.1 | Music |
| True Audio | `org.videolan.tta` | erst ab 0.56.1 | Music |
| `.wwwoerter` | `de.danielmueller.wwwoerter` | bewusst nein | eigene Erweiterung des Anbieters |

Die zusätzlichen Kennungen setzen vorhandene Typdeklarationen voraus.
Andere installierte Programme können für dieselbe Endung andere Kennungen
liefern. Für Opus war auch `org.xiph.opus` registriert, die URL hatte aber
die Ogg-Kennung. Die App beansprucht keine fremden Endungen über neue
Exporte. Sie ändert weder Standardprogramme noch Dokumentenränge.

## Abnahme von 0.56.1

Das installierte Bundle bestand die Signatur-, Stapler- und Gatekeeper-Prüfung.
Die Plist-Prüfung scheiterte bei 0.56.0 an den drei fehlenden Kennungen und
bestand im lokalen Build und an der Installation. Die Info.plist der Haupt-App
unterscheidet sich nur in den beiden Versionsfeldern. PlugInKit meldete
genau eine Kopie der Erweiterung, aus der installierten App.

Im Finder öffnete die Leertaste für die erste Datei die Vorschau. Mit Pfeil
abwärts folgten die übrigen Dateien. Die zweite Leertaste schloss das Fenster.
Nach zwei App-Starts, erneuter Registrierung der App bei LaunchServices und
`qlmanage -r` wurde derselbe Ablauf wiederholt. Die Registrierung bekam eine
neue UUID. Die geladenen Prozesse stammten aus den installierten Bundles.
Anschließend wurden M4B, M4A, MP3, WMA, WV und TTA jeweils einzeln per
Leertaste geöffnet, visuell geprüft und wieder per Leertaste geschlossen.
Alle sechs Einzelaufrufe bestätigten die Auswahl beim Blättern.

| Dateien | Ergebnis vor und nach Neuregistrierung |
|---|---|
| M4B, M4A, MP3 | Apple-Player mit Wiedergabesteuerung. Bei M4B blieb Bücher, bei M4A und MP3 Musik als Öffnungsprogramm eingetragen. |
| MKA | Tag Explosion. Im ersten Durchlauf beim Aufnahmezeitpunkt noch Ladeanzeige, im zweiten mit Audiodaten. |
| WMA, WV, TTA | Wechsel von Music (0.56.0) zu Tag Explosion. Laufzeit, Dateigröße, Bitrate und Kanäle sichtbar. Das Öffnungsprogramm blieb jeweils gleich. |
| `.wwwoerter` | Separate Erweiterung mit sichtbarem Inhalt des Testbuchs. |

Bei der mit FFmpeg erzeugten TTA-Datei zeigten Vorschau und `tagx show`
keine APEv2-Tags, während `ffprobe` Titel und Künstler las. Eine zweite
synthetische TTA-Datei mit ID3v2.4 zeigte beide Felder. Diese Einschränkung
betrifft den vorhandenen Leser und ist unabhängig von der Anbieterwahl.

Alle 16 Dateien der Matrix einschließlich Ogg und Opus
wurden anschließend mit `QLPreviewView` geprüft. Gegenüber 0.56.0 änderte
sich die Auswahl nur für die drei neu angemeldeten Typen. FLAC, Ogg, Opus,
WAV und AIFF wurden mit 0.56.0 im Finder und mit 0.56.1 im eingebetteten
Host geprüft.

## Kontrollversuche

| Versuch | Beobachtung |
|---|---|
| Öffnen mit Tag Explosion nur für drei synthetische Dateien über `NSWorkspace.setDefaultApplication(at:toOpenFileAt:)` | Die URL-Abfrage bestätigte die neue App für M4B, M4A und MP3. Finder und eingebettete Vorschau blieben bei Music. Vergleichsdateien öffneten weiterhin mit Bücher bzw. Musik. |
| MP3-Bytes unverändert unter neuen Endungen, exakte Daten-Erweiterung A | Die eigenen Typen `qzaud` (unter `public.audio`) und `qzmp` (unter `public.mp3`) gingen von Music zu A. Finder zeigte die Textantwort von A. Die reguläre MP3 blieb bei Music. |
| Nur Elterntyp `qzbase` angemeldet | `qzbase` erreichte A, `qzchild` blieb generisch. Die Test-UTIs verwendeten jeweils denselben eindeutigen Präfix. |
| Zwei Erweiterungen für `qzdual`, A liefert Daten, B eine Ansicht | A erhielt die Anfrage, obwohl B Öffnungsprogramm war. In `QLPreviewView` änderten umgekehrte Anmeldereihenfolge, Neuanmeldung und der Rangwechsel von B von Alternate zu Owner daran nichts. A auf ignore schaltete zu B, erneutes use zurück zu A. Finder bestätigte A bei Owner-Rang von B und B beim nur von B angemeldeten Typ `qzsecond`. |
| Dieselben Testanbieter für reale UTIs | M4B, M4A und MP3 blieben auch mit A und B bei Music. In `QLPreviewView` erhielt A auch für FLAC, Ogg, Opus, WAV und AIFF keinen Aufruf. B übernahm im Finder `public.xml` und `public.json` von Apples Textanzeige. |
| Weitere Kontrollen in `QLPreviewView` | AAC (`public.aac-audio`) blieb mit exakter Testanmeldung bei Music. Nur mit A blieben `public.html`, `public.png` und `com.adobe.pdf` bei Web2, Image und PDFKit. |
| Vorhandene Dateien, nur lesend | Je eine echte M4B, M4A und MP3 ergab dieselbe URL-Kennung und Music in `QLPreviewView`. Das vorhandene Sidecar ging an Extensions. SHA-256 der vier Dateien blieb gleich. |

Aus der Konkurrenzprobe lässt sich keine allgemeine Reihenfolge für
zwei fremde Anbieter herleiten. A war zugleich der Exporteur des Testtyps.
Der [Bericht im Apple Developer Forum](https://developer.apple.com/forums/thread/817354)
beschreibt einen anderen Fall ohne erfolgreichen Wechsel nach Deaktivierung.
Er enthält keine Bestätigung von Apple.

## Warum der Testweg zählt

Finder-Vorschauleiste, eingebettetes `QLPreviewView` und separates
`QLPreviewPanel` zeigten für M4B/M4A/MP3 Music, für MKA und EPUB die
Erweiterung. Die Seitenleiste hat weniger Platz und eigene Zusatzfelder.
`qlmanage -p -o` erzeugte für M4B und MP3 eine URL-Antwort, für MKA und
EPUB trotz Exit 0 keine Vorschau. `qlmanage -m plugins` führte den
Systemgenerator für `public.audio`. Weder diese Liste noch ein mit
`-c` oder `-g` erzwungener Test belegt die Finder-Auswahl.

Für einen erneuten Test zuerst die normale und die vollständige Abfrage
vergleichen. Dann die Datei im Finder markieren und mit der Leertaste öffnen.
Bei einem Wechsel mit Pfeiltasten die Uhrzeit und die ausgewählte Datei
festhalten. Das Log kann mehrere Ladeereignisse pro Datei enthalten.

```sh
id=io.github.danielmuellerir.tagexplosion.preview
pluginkit -m -v -i "$id"
pluginkit -m -A -D -v -i "$id"
/usr/bin/log show --last 30s --info --style compact --predicate \
  'process == "Finder" AND (eventMessage CONTAINS "got displayBundleID" OR eventMessage CONTAINS "tagexplosion.preview")'
```

## Andere Ansätze und Grenzen

- [SourceCodeSyntaxHighlight](https://github.com/sbarex/SourceCodeSyntaxHighlight)
  verwendet einen [View-Controller](https://github.com/sbarex/SourceCodeSyntaxHighlight/blob/master/QLExtension/PreviewViewController.swift)
  und dokumentiert versionsabhängige Ausnahmen. Der XML-/JSON-Versuch
  bestätigt, dass ein Ersatz einer Apple-Vorschau grundsätzlich möglich ist.
  [FluxMarkdown #40](https://github.com/xykong/flux-markdown/issues/40)
  behandelt einen abweichenden realen UTI. Bei den acht Audioendungen ist
  die exakte Kennung bereits vorhanden.
- [QuickLookVideo](https://github.com/Marginal/QuickLookVideo/wiki/Troubleshooting)
  und [QLCodec](https://github.com/Oil3/QLCodec) zielen auf nicht nativ
  unterstützte Medien. Kein verifizierter Beispielcode ersetzte auf diesem
  System die Vorschau der drei priorisierten Originaltypen.
- Vicious SID Player führt mehrere SID-Kennungen für die View-Erweiterung.
  Savage Mod Player kennt auch VLC-Typen und liefert über eine Datenantwort
  eine WAV-Datei. Ein sichtbarer Player allein verrät deshalb den Anbieter
  nicht. Die separate Sidecar-Vorschau verwendet ihren eigenen exakten Typ.
  Keines dieser Verfahren verleiht Vorrang für `public.mp3`.
- Eigene Endungen funktionieren im Versuch, setzen aber Umbenennung oder
  Begleitdateien voraus. Eine konkurrierende Kennung für eine bestehende
  Endung könnte Öffnen, Suche und andere Apps beeinflussen. Die URL-Eigenschaft
  `contentTypeKey` ist laut Foundation-Header `NSURL.h` schreibgeschützt. Keine Umdeklaration im Produkt.
- Der Finder-Dienst bleibt verfügbar. Eine Einstellung zum Überschreiben des
  internen Vorrangs wurde nicht gefunden.

## Lokaler Helfer für die normale Leertaste

**Versuch vom 2026-12-16 mit Tag Explosion 0.56.1 auf macOS 26.7.3.** Eine
separate Testanwendung konnte die Metadaten direkt im Finder anzeigen.
Die Auswahl des Quick-Look-Anbieters blieb dabei unverändert. Der Versuch
war auf acht stumme Audiodateien in einem Testfenster beschränkt. Der
Prototyp wurde anschließend entfernt. Die
[Umsetzung ab 0.57.0](finder-integration.md#leertaste-ab-0570) verwendet einen eigenen signierten Helfer.

### Ablauf

1. Ein [Core-Graphics-Event-Tap für die Prozess-ID des Finders](https://developer.apple.com/documentation/coregraphics/cgevent/tapcreateforpid%28pid%3Aplace%3Aoptions%3Aeventsofinterest%3Acallback%3Auserinfo%3A%29)
   erhält die an den Finder gerichteten Tastendrücke und das Loslassen.
   Nur die Leertaste ohne Umschalt-, Steuer-, Wahl-, Befehls- oder Fn-Taste
   löst die Auswahlprüfung aus. Andere Tasten gehen unverändert weiter.
2. Über die Bedienungshilfen prüft der Helfer das vorderste Fenster, den
   Tastaturfokus und genau eine Auswahl in der Dateiansicht. Er liest
   `AXURL` aus der ausgewählten Zeile bzw. dem ausgewählten Symbol.
   Fehlt ein eindeutiger Treffer oder dauert die Abfrage länger als 65 ms,
   geht die Leertaste an den Finder. Bei einem Treffer unterdrückt der
   Helfer auch Wiederholungen und das zugehörige Loslassen.
3. Ein [nicht aktivierendes NSPanel](https://developer.apple.com/documentation/appkit/nswindow/stylemask-swift.struct/nonactivatingpanel)
   zeigt den vorhandenen `MetadataPreviewController`. Der Finder behält den
   Tastaturfokus. Die nächste Leertaste bei Audio schließt das Fenster.
4. Nur bei offenem Fenster prüft der Helfer alle 65 ms die Auswahl. Beim
   ersten Versuch schloss eine kurzzeitig fehlende Auswahl das Fenster
   schon beim ersten Pfeiltastendruck. Zwei weitere Abfragen überbrückten
   diese Lücke. Bei dauerhaft fehlendem Treffer oder beim Wechsel in eine
   andere App schließt das Fenster.

### Beobachtungen im echten Finder

Die Tastendrücke kamen automatisiert über System Events. Geprüft wurden
Finder-Auswahl, Fensterzustand und Ladeergebnis, bei Stichproben auch der
sichtbare Inhalt.

| Test | Ergebnis |
| --- | --- |
| M4B in Listen-, Symbol- und Spaltenansicht | Leertaste öffnete und schloss die Metadaten. Kein zusätzliches Quick-Look-Fenster. |
| Pfeil ab in der Liste | Dasselbe Fenster zeigte der Reihe nach M4B, M4A, MP3, FLAC, Ogg, Opus, WAV und AIFF. Nach sechs schnellen Schritten ab M4B stimmten WAV-Auswahl und sichtbarer Inhalt überein. |
| Wechsel auf Text | Das Metadatenfenster schloss sich. Erst die nächste Leertaste öffnete Apples Vorschau. |
| Aus Apples offener Textvorschau per Pfeil zu AIFF | Die Leertaste schloss die laufende Apple-Vorschau. |
| Umbenennen und Finder-Suche | Beide Eingabefelder enthielten das eingegebene Leerzeichen. Die Umbenennung wurde abgebrochen. |
| Zwei markierte Audiodateien | Die Leertaste öffnete und schloss das normale Quick-Look-Fenster. |
| Datei mit Endung `.wwwoerter` | Die separate Erweiterung zeigte Titel und Teaser des Testbuchs. |
| Testfenster geschlossen und Fokus zurückgegeben | Das Metadatenfenster verschwand. Die Prüfsummen aller zehn Testdateien blieben gleich. |

### Grenzen für den Einsatz

Der Testprozess hatte bereits Zugriff auf die Bedienungshilfen. Ein separat
installierter Helfer müsste diesen Zugriff selbst prüfen. Die Berechtigung
ist weitreichender als der hier auf den Finder begrenzte Einsatz. Die
Diktierkombination mit der Wahltaste wurde im Code ausgenommen und im
Versuch bewusst nicht ausgelöst.

Die Struktur der Finder-Bedienungshilfen kann sich ändern. Nach Systemupdates
die obigen Fälle wiederholen. Vor einem Dauereinsatz zusätzlich Neustarts
des Finders, Schreibtisch, Galerie, Dialoge, Cloud-Platzhalter und träge
Dateisysteme prüfen. Die Zeitgrenze verwirft verspätete Ergebnisse erst nach
der Abfrage. Eine blockierende Abfrage kann die Tastenzustellung verzögern.
Für einen Dauerbetrieb müsste auch bei einem solchen Fehler die normale
Finder-Bedienung zuverlässig erhalten bleiben.
