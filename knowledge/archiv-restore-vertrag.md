# Archiv-/Backup-Vertrag: Export sichert Bestand, Import prüft Änderungen

Trigger: Arbeit an `TagArchive`/`TagArchiveIO`, an Wertebereichs-Prüfungen
(`requireValidCoreFields`, `requireStorableSeries`, `requireSupportedCover`)
oder wenn ein Export/Auto-Backup unerwartet scheitert.

## Der Vertrag (seit 2026-08-16)

- **Export/`validate` prüft nur strukturell** (Schema, Pflichtfelder,
  erkennbare Cover-Signatur). Fachliche Wertebereiche gehören dort NICHT hin:
  exiftool liest auch unmögliche Bestandswerte (Rating 6, GPS 91/181), und
  fremde EPUBs tragen `calibre:series_index` ohne Serie oder GIF-Cover. Ein
  Backup muss genau diesen Bestand sichern können — eine Wertebereichs-
  Prüfung im Export ließ `AppModel.backupIfNeeded` und damit JEDEN
  Batch-Save solcher Dateien scheitern, obwohl ganz andere Felder geändert
  wurden.
- **Der Import prüft je Eintrag zielbezogen**, in `applyEntry` VOR der
  Dry-run-Antwort und VOR `TrashBackup`: Ein Wert, den dieser Import nicht
  ändert (`original:` = frisch gelesener Zielstand), ist erlaubt; nur eine
  echte Änderung auf einen ungültigen/unspeicherbaren Wert scheitert — im
  Dry-run und im echten Lauf identisch, ohne vorher eine Papierkorb-
  Sicherung anzulegen.
- **Schreibfähigkeit ist Backend-Sache:** Was der Export sichern darf, muss
  das jeweilige Ziel-Backend auch wieder SETZEN können, sonst widersprechen
  sich Export- und Import-Vertrag (nicht wiederherstellbares Backup).
  Deshalb backendbezogen: EPUB speichert Serienindex ohne Serie
  (`calibre:series_index`) und Cover in JPEG/PNG/GIF sowie bei EPUB 3 in WebP;
  ebook-meta-Formate bleiben bei JPEG/PNG und lehnen den nackten Index ab.
  WebP gehört erst seit EPUB 3.3 zu den Kernformaten. Das OPF-Attribut bleibt
  auch dort `version="3.0"`; der Schreibweg kann daher nur EPUB 2 von der
  aktuellen EPUB-3-Fassung unterscheiden.
- Beim Audio-Zweig gilt dasselbe seit 2026-09-10: `TagFile.write` bekommt vom
  Archiv-Restore `allowingArchivedValues: true` und überspringt damit
  `FixedFields.validate`. Vorher lehnte der Import genau die Bestandswerte ab,
  die der eigene Export sichert (etwa `REPLAYGAIN_TRACK_GAIN` mit −99.00 dB aus
  älteren Scannern, ebenso R128, `TVSEASON`/`TVEPISODE`, `PODCASTURL`), und
  zwar erst im echten Lauf: Der Dry-run meldete „WOULD CHANGE", weil die
  Prüfung nicht in `applyEntry`, sondern erst im Schreibweg saß. Das Auto-Backup
  der App vor jedem Mehrfach-Speichern verwendet denselben Export.
- Bei Bildwerten schreibt der Archivweg den Sollwert schon für Dry-run und
  Import auf die Geschwisterkopie von `AtomicFileRewrite` und liest ihn dort
  exakt zurück. Normalisiert exiftool beispielsweise `48.1000` zu `48.1`,
  scheitern Dry-run und Import übereinstimmend, bevor eine Papierkorb-Sicherung
  entsteht. Beim echten Import setzt der Rahmen genau dieselbe geprüfte Kopie
  atomar ein; das Original bleibt bei einem Fehler bytegleich
  (Review-Fund 2026-08-30).

## Bewertung: „kein Tag" ist kein Wert (seit 2026-08-20)

- `ImageCoreFields.rating` ist `Int?`. nil heißt „die Datei trägt gar kein
  Rating-Tag"; JEDER Wert ist ein echter Wert und wird wörtlich
  zurückgeschrieben. Solange −1 zugleich der Leerwert war, löschte ein Restore
  genau das Tag, das Adobe Bridge und Lightroom für „abgelehnt" schreiben — und
  der Read-back konnte den Fehler nicht sehen, weil er das gelöschte Tag wieder
  als −1 las (Review-Fund 2026-08-20).
- Diese Unterscheidung wurde mit Archivschema **2** eingeführt. Schema 1 kannte nur `Int` und
  schrieb −1 für beides; `TagArchiveIO.normalizingLegacyValues` rechnet solche
  Archive beim Import auf nil um. Ohne diese Umrechnung schriebe ein alter
  Bestand plötzlich ein −1-Tag in Dateien, die vorher keines hatten. Beide
  Schemata bleiben importierbar.

## Restlücke (bewusst)

- Ein BMP-Cover in einem (spec-widrigen) fremden EPUB ist archivierbar und
  als No-op wiederherstellbar; hat sich das Ziel-Cover geändert, scheitert
  genau dieser Eintrag sauber in Dry-run UND Import (BMP ist kein
  EPUB-Kernformat und wird bewusst nicht geschrieben).

## Tests

- `TagArchiveTests`: „Bestand mit fachfremden Bildwerten…“, „Änderung AUF
  ungültige Bildwerte…“, „EPUB: Serienindex ohne Serie…“, „EPUB: GIF-Cover…“.
- `EbookToolTests`: „Serienindex ohne Serie: EPUB speichert ihn…“,
  GIF-Abschnitt in „Cover ohne gültige Bildsignatur wird abgelehnt“.

## Zielprüfung großer Archive

`validateResolvedEntries` hält kanonische Pfade und vorhandene Datenträger-/
Inode-Paare in getrennten Mengen. So benötigt ein neues Ziel keinen Vergleich
mit sämtlichen früheren Einträgen. Fehlende Ziele werden weiterhin anhand
des Pfads dedupliziert. Die bisherigen Symlink- und Hardlink-Regressionsfälle
prüfen denselben Ablehnungsvertrag.

Für das Zielformat zählen die Endungen des ausgewählten Pfads und des
kanonischen Ziels. Ein Konflikt zwischen erkanntem Format oder Unterformat
sperrt den Import vor Sicherung und Schreibzugriff. Die Regression prüft falsch
benannte Symlinks in beiden NFO-/MP3-Richtungen.

Eine temporäre Debug-Messung mit 10.000 nicht vorhandenen Audiozielen ergab
am 2026-09-08 lokal 6,377 Sekunden vor und 0,537 Sekunden nach der Änderung.
Der Messcode ist kein dauerhafter Test; er soll die Suite nicht verlängern.
Die Zahlen sind kein fester Grenzwert für andere Rechner oder Dateisysteme.

NFO-Nutzdaten gehören ausschließlich zu `kind: sidecar`. Die Schemaprüfung
lehnt sie auch dann ab, wenn ein anderer Medientyp seine eigenen Pflichtfelder
korrekt mitliefert; sonst würde der Import diesen Teil still ignorieren.

## Kapitel, Lyrics und abgeleitete Schreibziele (2026-10-06, 0.47.4)

Schema 5 sichert bei unterstützten Audioformaten Kapitel, SYLT-Zeilen und
getrennte USLT-/SYLT-Sprachen. Fehlende Felder in Schema 1–4 bleiben unarchiviert;
leere Arrays und leere Sprachen in Schema 5 sind bekannte leere Sollzustände.
Mehrere fremde Lyrics-Frames, unbekannte ID3-Frames, Tag-Schichten und externe
LRC-/Video-NFO-Dateien werden dadurch nicht zu einem vollständigen Dateiabzug.
Dafür dienen die unveränderten Papierkorbkopien.

Die Zielliste eines Bildimports enthält auch das kanonische XMP-Schreibziel.
Externe Sidecars brauchen dieselbe Freigabe wie externe Originaldateien. Quelle,
Schreibziel, Identität und Sidecar-Auswahl werden vor dem Lesen und Austausch
erneut geprüft; zwei Archiveinträge dürfen kein Schreibziel gemeinsam benutzen.
NUL in Tag-Texten ist technisch nicht darstellbar und wird auch für archivierte
Bestandswerte vor jeder Mutation abgelehnt.

## Lesbare Audio-Bestände und Editor-Zuordnung (2026-10-11, 0.47.6)

Überlappende Kapitel sind in fremden CHAP-Frames lesbar. Der Export prüft deren
Zeiten nur auf negative Werte; die fachliche Prüfung auf Reihenfolge, Ende und
Überlappung gilt weiterhin für tatsächlich bearbeitete Kapitel. Der Archiv-Restore
verwendet `allowingArchivedValues` auch für Kapitel, damit eine Sicherung nach
einer zwischenzeitlichen Änderung wiederherstellbar bleibt. Die Formatgrenzen
des Shims und die Prüfung der geschriebenen Kopie gelten weiterhin.

Ein leerer SYLT-Frame kann eine Sprache tragen. Schema 5 sichert diesen Zustand
als `syncedLyrics: []` plus nichtleere `syncedLyricsLanguage`. Der Archiv-Restore
setzt dafür ausdrücklich `preserve_empty` im Shim; normales `syncedLyrics: []`
entfernt weiterhin sämtliche SYLT-Frames. Bei leerer Sprache unterscheidet das
Schema einen fehlenden Frame weiterhin nicht von einem leeren Frame mit
unbekannter Sprache.

`validatedTargetPlan` liefert die Quellenzuordnung nach Archivpfad und getrennt
die vollständigen Zugriffs-URLs einschließlich XMP. Die App verwendet letztere
für Freigaben und Konflikte, die Quellenzuordnung dagegen zum Neuladen geänderter
Editoren. Die flache Zugriffsliste darf nicht mit den Archiveinträgen gezippt
werden, weil ein Bildeintrag mehrere URLs liefern kann.
