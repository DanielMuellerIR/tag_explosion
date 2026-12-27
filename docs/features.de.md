# Funktionen von Tag Explosion

[Tag-Explosion-Übersicht](../README.de.md) · [English](features.md)

- **Audio** — alle Tag-Felder inklusive Custom-Keys, Coverbilder und
  Batch-Bearbeitung: gemeinsame Felder, Tracks nummerieren, Titel aus
  Dateinamen, ein Cover für alle Dateien.
  Cover-Werkzeuge: Maße, Format und Prüfhinweise unter dem Cover (zu klein,
  zu groß, nicht quadratisch, progressives JPEG, CMYK); verkleinern auf
  500/1000/1500 px, nach JPEG wandeln, Bild-Metadaten entfernen,
  `folder.jpg`/`cover.jpg`/`front.jpg` aus dem Ordner übernehmen oder das
  Cover als `folder.jpg` exportieren — für eine Datei oder die ganze Auswahl.
- **Online nachschlagen** — „Online nachschlagen …" im Einzel- und
  Batch-Editor fragt MusicBrainz oder Discogs nach einem Release (Interpret +
  Album, bei einer einzelnen Datei Interpret + Titel) oder erkennt eine Datei
  per Audio-Fingerabdruck über AcoustID (`fpcalc` aus Homebrew `chromaprint`,
  braucht einen kostenlosen Client-Key). Kandidaten, Zuordnung Datei → Titel
  (Tracknummer, sonst Dauer ±3 s und Titelähnlichkeit) und Vorschau je Feld
  (alt → neu, Cover-Vorschau); „Übernehmen" füllt nur den Editor, gespeichert
  wird wie gewohnt. Schreibt auch die Kennungen von MusicBrainz, Discogs und
  AcoustID. Gesendet wird nichts, solange Online-Dienste nicht in den
  Einstellungen erlaubt und der Datenschutzhinweis bestätigt sind.
  Weitere Einzelheiten stehen unter [Datenschutz](../README.de.md#datenschutz-online-dienste).
- **Bilder** — EXIF/IPTC/XMP nach MWG harmonisiert (Titel, Beschreibung,
  Schlagwörter, Ersteller, Copyright, Datum, Bewertung, GPS), dazu eine
  vollständige Ansicht aller rohen Metadaten-Gruppen.
- **Kamera-RAW und XMP-Sidecars** — cr2, cr3, nef, arw, raf, orf, rw2, pef
  werden über exiftool gelesen und nie direkt beschrieben: Änderungen gehen
  in die XMP-Sidecar `<name>.xmp` neben der Datei (wird bei Bedarf angelegt).
  Beim Lesen überlagern Sidecar-Werte die eingebetteten feldweise, wie in
  Lightroom und Bridge; der Editor markiert, welche Werte aus der Sidecar
  stammen. Eine `.xmp` allein öffnet sich wie ein Bild ohne Pixel. Für alle
  Bildformate wählbar („Sidecar statt Original schreiben", `tagx exif set
  --sidecar`); für RAW und für Formate, die exiftool nicht schreiben kann
  (bmp, svg), erzwungen.
- **Video** — MP4- und Matroska-Tags bearbeitbar; andere Container werden
  read-only angezeigt.
- **Video-Sidecars** — Kodi/Jellyfin `.nfo` (movie, episodedetails, tvshow,
  musicvideo, album, artist): Titel, Original-/Sortiertitel, Jahr, Premiere,
  Handlung, Kurzbeschreibung, Tagline, Genres, Tags, Studio, Regie,
  Drehbuch, Bewertung, Altersfreigabe, Laufzeit, Staffel/Folge; Darsteller,
  IDs und Artwork nur zur Anzeige. Unbekannte Elemente, ihre Reihenfolge und
  die Einrückung der Datei überstehen das Speichern; eine Nur-URL-NFO wird
  angezeigt, nie beschrieben. Ein Video mit `<name>.nfo` daneben bekommt im
  Editor den Abschnitt „NFO-Sidecar“. Beim Speichern landen dessen Felder
  in der NFO. Die App schreibt auch die Videodatei, wenn du deren eigene
  Tags geändert hast. Untertitel `.srt`/`.vtt`: Anzahl Cues, Zeitspanne, Zeichensatz
  (UTF-8/BOM/Latin-1), Sprache und Flags aus dem Dateinamen
  (`film.en.forced.vtt`), der WebVTT-Kopf (Titel und `Language:`
  editierbar) und die Zeitverschiebung aller Cues (`tagx subtitle shift`).
- **Kapitel** — für Hörbücher und Podcasts: editierbare Kapitelliste (Titel,
  Beginn, Ende) mit Import/Export als JSON oder Text (`HH:MM:SS.mmm Titel`,
  eine Zeile je Kapitel). MP3 (ID3v2 CHAP/CTOC), MP4/M4A/M4B (Nero-`chpl`
  und QuickTime-Kapitelspur, beide werden geschrieben) und Matroska/WebM.
  MP4 speichert nur Startzeiten; das Ende eines Kapitels ergibt sich aus dem
  nächsten Beginn.
- **Tag-Schichten** — MP3-Dateien tragen oft ID3v1 *und* ID3v2 (manchmal
  auch APEv2), WAV trägt ID3v2 und RIFF INFO, FLAC Vorbis plus verirrte
  ID3-Tags. Der Editor listet jede Schicht mit Version (ID3v2.3/2.4, APEv2)
  und Feldanzahl und entfernt auf Wunsch eine einzelne Schicht — die anderen
  Schichten und der Audiostream bleiben unangetastet (`tagx layers show` /
  `tagx layers strip`). Optionale Einstellung: ID3v2.3 statt v2.4 schreiben
  für alte Player (`tagx set --id3v23`); v2.3 speichert Text als UTF-16 und
  kürzt Datumsangaben auf die Minute.
- **Lyrics, Lautheit, Podcast-Felder** — feste Felder mit Prüfung:
  mehrzeilige Lyrics mit Sprache (ID3v2 USLT; MP4 `©lyr`; Vorbis/APE
  `LYRICS`), synchronisierte Lyrics als ID3v2 SYLT mit LRC-Import/-Export —
  Formate ohne ID3v2 bekommen eine Sidecar `<name>.lrc` neben der Datei;
  ReplayGain Track/Album Gain und Peak (`-6.50 dB`, `0.987654`) und Opus R128
  (Q7.8-Ganzzahl, als dB angezeigt) mit Wertebereichsprüfung (Gain −60…+60
  dB, Peak 0…10, R128 −32768…32767) — ein ungültiger Wert wird mit Feldname
  abgelehnt, bevor etwas geschrieben wird; Podcast-Felder für MP3 und MP4
  (Flag, Feed-URL, Episoden-GUID, Kategorie, Stichwörter, Staffel, Episode,
  Beschreibung; ID3v2 PCST/WFED/TGID/TCAT/TKWD/TVSN/TVEP/TDES, MP4
  pcst/purl/egid/catg/keyw/tvsn/tves/desc/ldes). Lautheitswerte werden nur
  gespeichert und geprüft, nicht aus dem Audio berechnet.
- **E-Books/Dokumente** — der Metadaten-Umfang von Calibres Dialog (Titel,
  Autoren, Serie, Beschreibung, Cover, ISBN, Verlag, Sprache, Datum,
  Schlagwörter). EPUB nativ, PDF über exiftool; mit installiertem Calibre
  werden mobi/azw3/fb2 über dessen CLI `ebook-meta` bearbeitet.
- **Dokumente** — Office (docx, xlsx, pptx: `docProps/core.xml`),
  OpenDocument (odt, ods, odp: `meta.xml`), Comic-Archive (cbz:
  `ComicInfo.xml`, erste Seite als Cover) und Markdown mit YAML-Frontmatter:
  Titel, Autoren, Thema, Beschreibung, Schlagwörter, Verlag, Sprache,
  Kategorie, Daten plus formatspezifische Zusatzfelder (ComicInfo
  Serie/Nummer/Band, OOXML-Revision, beliebige Markdown-Schlüssel). Alles
  nativ ohne externe Programme; Felder, die ein Format nicht speichern kann,
  werden vor dem Schreiben abgelehnt statt still verworfen.
- **Playlists und Cue-Sheets** — `.cue` (Album-Kopf, Trackliste mit
  INDEX-Zeiten und ISRC), `.m3u`/`.m3u8`, `.pls` und `.xspf`: Einträge mit
  aufgelöstem Pfad, Prüfung auf fehlende Dateien und Gesamtdauer. Bearbeitbar
  sind Titel, Interpret, Datum und Genre der Liste (soweit das Format sie
  speichert) sowie Titel/Interpret je Eintrag; Reihenfolge und Pfade bleiben,
  ebenso fremde Zeilen, Zeilenenden und Einrückung. Jede Auswahl lässt sich
  als m3u8/pls/xspf exportieren (Pfade relativ zur Playlist), und `tagx cue
  apply` schreibt Titel, Interpreten und Tracknummern eines Cue-Sheets in die
  referenzierten Audiodateien (eine Datei je Track).
- **E-Rechnungen (nur Anzeige)** — erkennt Standard und Profil aus der
  Spezifikationskennung (BT-24): ZUGFeRD 2.x/Factur-X (MINIMUM bis EXTENDED),
  XRechnung, Peppol BIS und reine EN 16931, in beiden Syntaxen (UN/CEFACT CII
  und OASIS UBL, Rechnung und Gutschrift), dazu Bestellungen: Order-X
  (BASIC/COMFORT/EXTENDED, im PDF als `order-x.xml`) und Peppol
  Order/OrderResponse — Bestellfelder tragen Order-X-Bezeichnungen statt
  BT-Nummern. Die Dokumentart (Rechnung, Gutschrift, Bestellung,
  Bestellantwort) steht als eigenes Feld. Eine Grundvalidierung listet
  Hinweise: fehlende Pflichtfelder nach EN 16931 (XRechnung: auch die
  Leitweg-ID) und die Summenrechnung BT-106 … BT-115 mit Toleranz 0,01 —
  keine vollständige Schematron-Prüfung. Jedes befüllte Feld erscheint mit
  seiner EN-16931-Feldbezeichnung (BT-/BG-Nummer und Name); Felder ohne
  Zuordnung bleiben mit ihrem Rohpfad sichtbar, häufige Codes werden
  entschlüsselt (Rechnungstyp, USt-Kategorie, Zahlungsart, Einheiten).
  Funktioniert für eigenständige XML-Dateien und für PDFs mit eingebetteter
  Rechnung — die bekommen einen zusätzlichen Tab „E-Rechnung“.
  **[E-Rechnung prüfen](e-invoice-validation-app.md)** prüft das originale
  XML lokal gegen XSD und Schematron mit der mitgelieferten privaten Java-Laufzeit,
  ohne zusätzliche Installation. Ergebnisse unterscheiden Warnungen, Rechnungsfehler,
  nicht unterstützte Profile, Abbruch und Werkzeugfehler; Berichte enthalten
  Quellenprüfsummen und den Gewährleistungshinweis. Bei hybriden PDFs werden XML,
  PDF/A und Einbettung getrennt geprüft, unter anderem mit dem gebündelten veraPDF.
  Alle fünf aktuellen ZUGFeRD-2.5.2-/Factur-X-1.09.2-Profile haben eigene Schemata
  und Profilregeln. Reduzierte Profile und mehrdeutige Dokumentversionen bleiben
  sichtbar. PDF/A-3a/3b/3u und PDF/A-4f werden als Träger unterstützt. Sichtbarer
  Rechnungsinhalt, Signaturen und steuerliche Voraussetzungen bleiben ungeprüft.
  Die vollständige Peppol-Validierung steht noch aus.
- **Dateinamen aus Tags, Tags aus Dateinamen** — Muster im kid3-Stil wie
  `%{track:2} - %{artist} - %{title}` (jeder Tag-Schlüssel geht, `%{track:2}`
  füllt mit Nullen auf). Das Umbenennen zeigt eine Vorschau und verweigert
  Konflikte wie doppelte, belegte oder leere Zielnamen. Gleichnamige
  Begleitdateien ziehen mit, etwa `.xmp` bei Bildern, `.lrc` bei Audio und
  `.nfo` bei Video. Die Sicherungshistorie folgt dem neuen Namen. Beim
  umgekehrten Weg füllt der Dateiname die Felder im Editor. Für Audio, Video, Bilder (`%{creator}`, `%{date}`) und E-Books
  (`%{author}`, `%{series}`), in den Editoren und als `tagx rename` /
  `tagx parse` (Probelauf per Voreinstellung, `--apply`, `--json`).
- **Konsistenzprüfung** — ein Bericht über einen Ordner oder eine Auswahl:
  fehlendes Cover, Cover-Größe/-Format im Album uneinheitlich, Album-Interpret
  uneinheitlich oder bei einer Compilation fehlend, Track- und Disc-Nummern
  (fehlend, null oder negativ, Lücken, Dubletten, ohne Gesamtzahl, größer als die Gesamtzahl),
  Jahr, Genre und Album-Schreibweise im Album uneinheitlich, leere Felder
  Titel/Interpret/Album, gleicher Titel + Interpret + Dauer (±2 s) über alle
  Dateien und optional Dateinamen gegen ein Muster. Gruppiert wird nach Album
  (ALBUM + ALBUMARTIST, Schreibweise egal), ohne Album-Tag nach Ordner;
  Bilder, E-Books und Dokumente werden nur auf leeren Titel geprüft (E-Books
  auch auf fehlendes Cover). Korrigiert wird nichts automatisch: Der Bericht
  nennt die Dateien, ein Klick wählt eine aus, der Text lässt sich kopieren.
  In der App („Prüfen …" im Batch-Editor, Werkzeugleisten-Knopf für alle
  geladenen Dateien) und als `tagx check` (`--json`, `--pattern`,
  `--only <codes>`, `--fail-on warning|hint` → Exit 4).
- **Batch-Regeln als Skript** — eine JSON-Regeldatei, die der Reihe nach
  über eine Auswahl läuft: `set` (mit Platzhaltern wie `%{artist}`), `copy`
  (wahlweise nur in leere Felder), `replace` (wörtlich oder Regex mit
  `$1`-Gruppen), `case` (Groß, Klein, Titel-Schreibweise mit einstellbarer
  Liste kleiner Wörter, Satz-Schreibweise), `trim`, `remove` und `number`
  (Tracknummern nach Dateiname oder Feld, wahlweise als `n/gesamt`). Jede
  Regel lässt sich auf Medienarten und eine Feld-Bedingung (leer, nicht
  leer, gleich, enthält, Regex) einschränken. Im Batch-Editor gibt es dafür
  einen Regel-Editor mit Vorlagen, Laden/Speichern, zuletzt benutzten
  Dateien und Vorschautabelle (Datei, Feld, alt → neu); in der CLI
  `tagx apply regeln.json [--apply] [--json] <Dateien|Ordner>` (Probelauf
  per Voreinstellung, `--example` gibt eine kommentierte Beispieldatei aus,
  Exit 64 bei ungültiger Regeldatei). Geschrieben wird über den gewohnten
  sicheren Weg.
- **Werte zwischen Tags kopieren** — die allgemeinen Audio-Textfelder und
  typkompatible Bild-Textfelder können Werte pro Datei aus einem anderen Tag übernehmen. Funktioniert
  auch über Tag-Formate hinweg (z. B. EXIF → IPTC/XMP), beschränkt auf
  typkompatible Textfelder.
- **Abgesicherter Modus** — die App sichert vor jeder Änderung das Original und
  schreibt die Änderungen zunächst in eine Kopie. Sie prüft diese Kopie,
  bevor sie die Datei ersetzt. Siehe [Wie die Dateien geschützt werden](../README.de.md#wie-die-dateien-geschützt-werden).
- **Tag-Export/-Import mit Auto-Backup** — die Batch-Editoren exportieren die
  unterstützten Tags einer Auswahl (Cover eingebettet; bei Audio auch Kapitel
  und eingebettete Lyrics mit Sprache) in eine selbständige JSON-Datei und
  stellen daraus wieder her; vor Batch-Speichern legt die App automatisch ein
  `tags-backup-<Zeitstempel>.json` neben die Dateien (Einstellung, Default an).
- **Technik-Panel** — der vollständige `mediainfo`-Bericht für Audio und Video,
  filterbar und kopierbar; `tagx info` liest auch andere unterstützte Dateien.
- **Updates unter macOS** — über [Sparkle](https://sparkle-project.org); installiert
  wird nur nach Bestätigung.
- **CLI `tagx`** — alles auch headless, mit JSON-Ausgabe und Exit-Codes:
  `tagx show --json`, `tagx set`, `tagx cover`, `tagx chapters`, `tagx info`, `tagx exif`,
  `tagx ebook`, `tagx doc`, `tagx invoice`.

Die Oberfläche der App ist deutsch und englisch (folgt der Systemsprache);
die CLI spricht Englisch. Eine Ausnahme: Die E-Rechnungs-Anzeige beschriftet
Felder in App und CLI mit deutschen
Bezeichnungen für die EN-16931-Felder; die
BT-/BG-Nummern daneben sind sprachunabhängig.

![Batch-Bearbeitung eines Albums](screenshots/de/batch.png)
*Markiere mehrere Titel, um gemeinsame Albumdaten zu ändern. Die Seitenleiste
zeigt, wie viele ausgewählte Titel ein Filter ausblendet.*

![Bild-Metadaten-Editor](screenshots/de/image.png)
*Der Bild-Editor mit MWG-harmonisierten EXIF/IPTC/XMP-Feldern.*

![E-Book-Metadaten-Editor](screenshots/de/ebook.png)
*Der E-Book-Editor: Metadaten wie in Calibre; Cover je nach Format. PDF hat
keinen Cover- oder Serieneditor; AZW3 unterstützt keine Serienänderungen.*
