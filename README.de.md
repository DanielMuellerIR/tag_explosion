<p align="center">
  <img src="docs/app-icon.png" width="128" alt="Tag-Explosion-Symbol">
</p>

<h1 align="center">Tag Explosion</h1>

**🌐 Sprache / Language:** [English](README.md) · [Deutsch](README.de.md)

[Installation](#installation) · [Finder & Quick Look](#finder-integration) · [Formate](#unterstützte-formate) · [Dateisicherheit](#wie-die-dateien-geschützt-werden) · [CLI & KI-Agenten](#cli) · [Agenten-CLI-Referenz (EN)](docs/cli-agents.md)

<p align="center">
  <strong>Mit Tag Explosion bearbeitest du die Metadaten von Musik, Bildern, Videos, Dokumenten und E-Books unter macOS, Linux und Windows 11 – in der Desktop-App oder mit dem Kommandozeilenprogramm <code>tagx</code>.</strong>
</p>

<p align="center">
  <img alt="Lizenz: MIT" src="https://img.shields.io/badge/license-MIT-blue.svg">
  <img alt="Plattformen: macOS 14+, Linux x86_64 und Windows 11 x64" src="https://img.shields.io/badge/platform-macOS%2014%2B%20%7C%20Linux%20%7C%20Windows%2011-lightgrey.svg">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-orange.svg">
</p>

![MP3 mit Cover, Titeldaten und Kopiermenüs bearbeiten](docs/screenshots/de/audio.png)
*Der Audio-Editor zeigt die Maße und die Dateigröße des Covers an.
Mit dem Kopiermenü neben einem Feld übernimmst du den Wert eines anderen Tags.*

Alle drei [Installationspakete](#installation) enthalten `tagx` mit JSON-Ausgabe
für Skripte sowie KoSIT und veraPDF für die lokale Prüfung
von XRechnung und ZUGFeRD/Factur-X. E-Rechnungen öffnet die App schreibgeschützt.

Die Bildschirmfotos zeigen die macOS-App mit Beispieldateien. Die Apps für
[Linux](docs/linux.md) und [Windows](docs/windows.md) verwenden denselben
Swift-Code für die Dateiverarbeitung und eine Oberfläche aus Rust und Tauri.

## Installation

Unter [GitHub Releases](https://github.com/DanielMuellerIR/tag_explosion/releases)
findest du das signierte und notarisierte DMG für macOS und das signierte
AppImage für Linux x86_64 sowie den Windows-Installer ohne Authenticode-Signatur.
Die neuesten Pakete können in unterschiedlichen
Releases stehen. Die Markierung „Latest“ folgt dem Linux-Updatekanal.

**macOS:** DMG öffnen und `TagExplosion.app` auf den Ordner `Programme` ziehen.
Benötigt macOS 14 oder neuer und Apple Silicon (`arm64`). Es gibt keinen
Intel/x86_64- oder Universal-Build. Beim ersten Start aus `/Applications` (auch
nach einem Sparkle-Update) verlinkt Tag Explosion die mitgelieferte CLI `tagx`
automatisch im ersten sicher beschreibbaren Standard-PATH-Ordner
(`/usr/local/bin`, `/opt/homebrew/bin` oder `~/.local/bin`), ohne fremde Dateien
zu überschreiben oder Shell-Profile zu ändern. Status, Neuinstallation und
Entfernung stehen unter **Einstellungen → Kommandozeile (tagx)**; alternativ
funktioniert immer der direkte Aufruf `/Applications/TagExplosion.app/Contents/MacOS/tagx`.

**Linux:** Siehe [Linux-Anleitung](docs/linux.md). `install.py` installiert das
signierte AppImage nach `~/.local/opt/tag-explosion/` und richtet
`~/.local/bin/tagx` ein; alternativ startet `./TagExplosion.AppImage --tagx …`
die CLI direkt.

**Windows 11 x64** – Lade den [Installer für Windows](https://github.com/DanielMuellerIR/tag_explosion/releases/tag/v0.61.4)
herunter. **Der Installer hat keine Authenticode-Signatur.** Windows kann einen unbekannten
Herausgeber melden. Die Installation gilt für dein Benutzerkonto. Du kannst
`tagx` zum PATH hinzufügen und das Explorer-Kontextmenü aktivieren.
Ab 0.61.2 kannst du unter **Einstellungen → Windows-Integration & Updates**
nach Updates suchen. Die App prüft die Signaturen von Feed und Installer.
Starte die App nach der Installation neu. Die [Windows-Anleitung](docs/windows.md)
erklärt die Prüfung des Downloads und nennt die Voraussetzungen für WebView2 und optionale Werkzeuge.

**Werkzeuge für macOS** – TagLib steckt im App-Bundle. Für den vollen Funktionsumfang die beiden
externen Werkzeuge installieren, die die App aufruft:

```sh
brew install mediainfo exiftool   # Technik-Panel, Bild- und PDF-Metadaten
```

Fehlen die Werkzeuge, bietet die App das bei jedem Start selbst an: Mit
vorhandenem Homebrew installiert sie die fehlenden Formeln auf Klick, ohne
Homebrew verweist sie auf [brew.sh](https://brew.sh). Das Angebot endet,
sobald nichts mehr fehlt oder „Nicht mehr fragen" gewählt wurde.

Optional: mit installiertem [Calibre](https://calibre-ebook.com) bearbeitet
die App zusätzlich mobi/azw3/fb2 über dessen Kommandozeilenwerkzeug
`ebook-meta`.

Unter macOS kommen Updates über den eingebauten Updater
(**Tag Explosion → Nach Updates suchen …**). Dabei ruft die App den
Update-Feed auf GitHub Pages ab. Informationen zum getrennten Nachschlagen
von Metadaten stehen unter [Datenschutz](#datenschutz-online-dienste).

## Funktionen

- Audio-Tags und Cover in einzelnen Dateien oder ganzen Alben bearbeiten.
- EXIF, IPTC und XMP in Bildern bearbeiten, bei Kamera-RAW über XMP-Begleitdateien.
- Video-Tags, Kapitel, Liedtexte, E-Book- und Dokumentmetadaten sowie Wiedergabelisten bearbeiten.
- E-Rechnungen ansehen und unterstützte Profile offline prüfen.
- Stapeländerungen in der Vorschau ansehen, die Mediathek prüfen und gesicherte Tags wiederherstellen.

Der [Funktionsüberblick](docs/features.de.md) erklärt die Besonderheiten der Formate und zeigt Screenshots.

## Wie die Dateien geschützt werden

Beim Öffnen einzelner Dateien erkennt Tag Explosion PDF, JPEG, PNG, GIF,
WebP, Rechnungs-XML und Kodi-NFO auch anhand ihres Inhalts. Fehlt die passende
Endung, bleibt die Datei schreibgeschützt. Das gilt auch für zugehörige
Sidecars, das Umbenennen und Tag-Archive. Bei Ordnern filtert die Anwendung
nach Endung. Bekannte Cloud-Platzhalter werden übersprungen.

**Jede Änderung entsteht zuerst an einer Kopie.** Die neue Fassung wird neben
dem Original angelegt, geprüft (lässt sich die Datei noch öffnen, sind Kanäle,
Samplerate und Spielzeit unverändert, stimmt die Zahl der Cover), mit dem
Dateisystem synchronisiert und an die Stelle des Originals verschoben. Unter
macOS und Linux ist der abschließende Austausch atomar. Format- und Schreibfehler
vor dem Austausch
lassen das Original unverändert. Die Wiederherstellung nach Stromausfall oder
Systemabsturz hängt vom Dateisystem und dem Speichermedium ab. Auf APFS kann
die anfängliche Kopie Blöcke mit dem Original teilen. Geänderte Blöcke brauchen
weiterhin Platz.

**Windows** speichert Sicherungskopien unter `%LOCALAPPDATA%\TagExplosion\Backups`.
Vor dem Wiederherstellen einer älteren Version sichert die Windows-App die
vorhandene Datei auch dann, wenn die Sicherung beim normalen Speichern aus ist.
Beim Beenden löscht die App nur unveränderte Kopien, die sie der eigenen
Sitzung zuordnen kann. Nach einem Absturz bleiben sie erhalten. Die CLI
bewahrt ihre Kopien auch nach dem Beenden auf. Die [Windows-Anleitung](docs/windows.md#kommandozeile-und-sicherungen)
zeigt, wie du frühere Fassungen wiederherstellst. Scheitert der Windows-Austausch,
nachdem die alte Datei bereits verschoben wurde, versucht die App den Austausch
abzuschließen. Scheitert auch dieser Versuch, behält sie die vorbereitete Datei
und zeigt ihren Pfad an.

**Unter macOS und Linux liegt die alte Fassung im Papierkorb.** Vor jeder
Änderung wandert eine unveränderte Kopie der Datei dorthin — gesammelt in einem
Ordner je Sitzung und Datenträger, benannt `Tag Explosion Sicherung
<Zeitstempel>`. Stellt sich eine Änderung als falsch heraus, ziehst du die
Kopie zurück. Beim Leeren des Papierkorbs werden diese Kopien entfernt.
Auf APFS kann sich die Sicherung Datenblöcke mit dem Original teilen. Der
abgesicherte Modus ist voreingestellt. Du kannst ihn in den Einstellungen
oder in der CLI mit `--no-backup` oder `TAGX_NO_BACKUP=1` abschalten.

**Papierkorb-Sicherungen unter macOS und Linux bilden eine Undo-Historie.**
Kopien stehen normalerweise in `backup-journal.json` unter
`~/Library/Application Support/TagExplosion/` auf dem Mac oder
`${XDG_DATA_HOME:-$HOME/.local/share}/TagExplosion/` unter Linux. Das Journal
vermerkt Original- und Sicherungspfad, Zeitpunkt, Größe, gegebenenfalls
Prüfsumme und Auslöser. Es enthält bis zu 5.000 Einträge. Dateien über 512 MiB
werden anhand ihrer Größe geprüft. Scheitert der Journaleintrag, bleibt die
Kopie im Papierkorb erhalten, erscheint aber nicht in der Historie. Der Knopf „Versionen …“ im Editor listet die
Sicherungen der geöffneten Datei, zeigt je Version, welche Felder sich vom
jetzigen Stand unterscheiden, und stellt eine gewählte Version wieder her;
„Ablage → Letzte Änderung rückgängig“ (⌘⇧Z) holt die jüngste zurück.
Wiederherstellen ist ein normaler Schreibweg: Der jetzige Stand wandert
vorher in den Papierkorb, ein Undo lässt sich also selbst rückgängig machen.
In der CLI: `tagx history list|diff|restore|prune`. Mit dem Leeren des
Papierkorbs endet die Historie — das Journal verzeichnet nur Kopien, die noch
existieren, und die App löscht nie etwas aus dem Papierkorb.

**Fremde Änderungen werden nicht stillschweigend überschrieben.** Hat sich eine
Datei nach dem Öffnen auf der Platte geändert, hält das Speichern an und fragt
nach. Bei „Trotzdem speichern“ sichert der abgesicherte Modus zuerst die
aktuelle Fassung auf dem Datenträger. Metadaten-Reads werden vorher und nachher als ein Schnappschuss geprüft
— bei E-Books Felder und Cover gemeinsam — und erneut vor einer No-op-Meldung
oder dem atomaren Austausch. Eine Ersetzung am gleichen Pfad fällt durch ihre
neue Dateiidentität auf und gilt nicht als die zuvor gelesene Datei.

**Vor dem Kopieren wird der verfügbare Platz auf Datenträgern ohne Klonfunktion
geprüft.** Die Prüfung gilt pro Datei. Ein Stapel kann daher nach bereits
gespeicherten Dateien an Platzmangel scheitern.

**Vor Batch-Speichern entsteht zusätzlich ein Tag-Backup.** Bei mehr als einer
Datei wird ein `tags-backup-<Zeitstempel>.json` mit dem bisherigen Zustand
(inklusive Cover) standardmäßig neben die Dateien gelegt. Über Import oder
`tagx import` kannst du die Tags wiederherstellen. Die Sicherung lässt sich in
den Einstellungen abschalten.

**Schreibfähigkeiten gelten je Format und Feld.** Container ohne sicheren
TagLib-Schreibweg bleiben read-only. PDF-Metadaten sind editierbar, Cover und
Serie nicht. Calibre-Formate stehen erst mit installiertem Calibre zur Verfügung.
Ein Feld, das ein Format nicht aufnehmen kann, wird vor dem Schreiben abgelehnt
und nicht stillschweigend verworfen.

Die Testsuite prüft unter anderem die unveränderte Audiospur nach
Tag-Änderungen, den Inhalt der Sicherungen sowie schreibgeschützte Ziele,
Platzmangel, abgeschnittene Dateien und Dateinamen mit führendem Bindestrich.
[Automatisierte Projektprüfungen](.github/workflows/tests.yml)

## Datenschutz: Online-Dienste

Tag Explosion sendet keine Nutzungsdaten und schlägt beim Öffnen einer Datei
keine Metadaten nach. Unter macOS kannst du der automatischen Updatesuche
über Sparkle zustimmen. Die Onlinesuche ist standardmäßig deaktiviert
(Einstellungen → „Online-Dienste erlauben“) und zeigt vor der
ersten Anfrage, welche Daten wohin gehen: Suchbegriffe (Interpret, Album,
Titel, Jahr, Titelanzahl) an MusicBrainz und Discogs, die Release-Kennung ans
Cover Art Archive für Cover sowie ein Audio-Fingerabdruck (nicht das Audio)
mit Spieldauer und deinem Client-Key an AcoustID. Jede Anfrage trägt den
User-Agent `TagExplosion/<Version>` mit der Projektadresse, wie MusicBrainz es
verlangt; je Dienst geht höchstens eine Anfrage pro Sekunde. Die App speichert das Discogs-Token
und den AcoustID-Schlüssel in der Anmeldeinformationsverwaltung von Windows
oder im jeweiligen Schlüsselbund des Systems. Die CLI liest die Zugangsdaten
aus `TAGX_DISCOGS_TOKEN` und `TAGX_ACOUSTID_KEY` und sendet nur
mit `TAGX_ONLINE=1` (`tagx lookup --privacy` zeigt den Hinweis).

## Unterstützte Formate

| Medium | Dateiformate | Tag-Formate |
|--------|--------------|-------------|
| Audio | mp3, mp2, m4a, m4b, m4r, mp4, aac, flac, ogg, oga, opus, spx, wav, aiff, aif, aifc, wv, ape, mpc, tta, dsf, dff, wma, asf, mka (kein Cover) · mod, s3m, xm, it (nur Titel und Kommentar) · au (nur Anzeige) | ID3v1/v2, MP4-Atome, Vorbis Comments, APEv2, ASF, RIFF-Info, Matroska-Tags, Tracker-Kopfdaten · Kapitel: ID3v2 CHAP/CTOC, MP4 (Nero + QuickTime), Matroska · Tag-Schichten einzeln anzeigen/entfernen für mp3/mp2, wav, aiff, flac, ape, mpc, wv, tta, dsf; ID3v2.3-Option für mp3/mp2, wav, aiff, dsf |
| Bilder | jpg, jpeg, png, heic, heif, tif, tiff, webp, dng, gif, avif, jxl, psd · bmp, svg (nur Sidecar) · xmp | EXIF, IPTC, XMP (MWG-harmonisiert) |
| Kamera-RAW | cr2, cr3, nef, arw, raf, orf, rw2, pef | eingebettet lesen; schreiben nur in die XMP-Sidecar `<name>.xmp` |
| Video | mp4, m4v, 3gp, 3g2, mkv, webm (bearbeitbar) · mov, avi, ogv (nur Anzeige) | MP4-Atome, Matroska-Tags |
| Video-Sidecars | nfo (Kodi/Jellyfin-XML; Nur-URL-NFO nur Anzeige) · srt (nur Anzeige, Sprache über den Dateinamen) · vtt (Kopf editierbar) | NFO-Elemente (unbekannte bleiben erhalten), WebVTT-Kopf; Zeitverschiebung der Cues für srt/vtt |
| E-Books | epub, pdf · mobi, azw3, fb2 (mit Calibre) | EPUB-OPF, PDF Info/XMP (PDF: keine Serie/kein Cover; AZW3: keine Serienänderung) |
| Dokumente | docx, xlsx, pptx · odt, ods, odp · cbz · md, markdown | OOXML core.xml (+ app.xml nur Anzeige), ODF meta.xml, ComicInfo.xml (Cover = erste Seite, nur Anzeige), YAML-Frontmatter (fremde Schlüssel bleiben erhalten) |
| Playlists | cue · m3u, m3u8 · pls · xspf | Cue-Kopf/Track-Zeilen, `#PLAYLIST`/`#EXTINF`, `TitleN`, XSPF title/creator (Anzeige: Pfade, Existenz, Dauer; Bearbeiten: nur Beschriftung; Export: m3u8/pls/xspf) |
| E-Rechnungen (nur Anzeige) | xml · pdf (eingebettete Rechnung) | ZUGFeRD/Factur-X, XRechnung, Peppol BIS, EN 16931 — CII und UBL, Felder mit BT-/BG-Bezeichnungen; Order-X und Peppol-Bestellungen mit Order-X-Bezeichnungen; Hinweise der Grundvalidierung |

![Startbildschirm mit der Format-Übersicht](docs/screenshots/de/empty.png)
*Der Startbildschirm gruppiert die Formate nach Dateityp, von Audio bis E-Rechnungen.*

## Finder-Integration

Welche Vorschau erscheint, hängt davon ab, wie du die Datei öffnest.

| Aufruf unter macOS | Audio | Video | EPUB |
| --- | --- | --- | --- |
| Quick Look, wenn macOS Tag Explosion auswählt | Wiedergabe mit Wellenform, Tempo und Kapiteln | Metadaten | Leseprobe mit Inhaltsverzeichnis |
| Finder-Dienst „Metadatenvorschau in Tag Explosion“ | Wie Quick Look, optional weitere Codecs | Metadaten, optional MediaInfo | Dieselbe Leseprobe |
| Optionaler Leertastenhelfer | Wiedergabe wie im Dienst | Wiedergabe mit Spurwahl und Details | Leertaste bleibt bei Quick Look |

Für eine bestimmte Hörbuchstelle klickst du in die Wellenform. Bei EPUB
wählst du im Inhaltsverzeichnis, wo die Leseprobe mit bis zu vier Textseiten beginnt.
Beides geht ohne geöffneten Editor.

### Leertaste für Audio und Video

Unter **Tag Explosion → Einstellungen → Finder** lässt sich die Vorschau
für die normale Leertaste einschalten. Sie ist zunächst aus. Erlaube
**Tag Explosion Finder** unter **Systemeinstellungen → Datenschutz & Sicherheit →
Bedienungshilfen** den Zugriff. Falls macOS zusätzlich nach dem Anmeldeobjekt
fragt, bestätige es unter **Allgemein → Anmeldeobjekte & Erweiterungen**.
Der Helfer läuft auch bei geschlossenem Editor. Derselbe Schalter beendet
ihn und entfernt das Anmeldeobjekt.

Markiere eine einzelne lokale Datei in einem Finder-Fenster und drücke die
Leertaste. Die Leertaste oder Escape schließt das Fenster wieder.

- **Audio** – Abspielbare Dateien starten sofort, auch MP4 ohne Videospur.
  Unter Cover und Metadaten kannst du pausieren, fortsetzen, zehn Sekunden
  springen oder in die Wellenform klicken und ziehen. Senkrechte Linien
  markieren Kapitel. Mit den äußeren Tasten wechselst du zum vorigen oder
  nächsten Kapitel. Wähle ein Kapitel im Menü oder in der aufgeklappten
  Liste. Das Tempomenü reicht von 0,5× bis 2×. Unter der Wellenform
  stehen Position und Restzeit auf der Zeitachse. Ein Sprung während
  der Pause lässt die Wiedergabe pausiert. Bei nicht unterstützten Codecs
  bleiben die verfügbaren Metadaten sichtbar.
- **Tasten für Audio und Video** – **K** pausiert oder setzt fort.
  **← / →** springen zehn Sekunden zurück bzw. vor, **⌘↓ / ⌘↑** eine
  Minute. Halte die Tasten zum wiederholten Springen gedrückt. Das geht
  auch bei Pause. **↑ / ↓** wechseln die Datei in der Finder-Sortierung.
  Beim Schließen bleibt diese Datei im Finder markiert.
- **Video** – MP4, M4V und MOV starten bei unterstütztem Codec sofort.
  Unter dem Bild stehen Laufzeit, Videoformat und Auflösung, bei
  ausreichender Breite auch Tonformat, Audiobitrate und Dateigröße.
  Ein Klick auf die Zeile öffnet oder schließt rechts die Details.
  Bei Hochkantvideos wird das Fenster dafür nach Möglichkeit breiter.
  Auch bei **Alle Tags**, **MediaInfo** und den einzelnen Spuren lässt
  sich die ganze Überschriftszeile anklicken.

  Ein Klick ins Bild pausiert den Film oder setzt ihn fort.
  Bewegst du die Maus über das Bild, erscheinen Zeitachse,
  Lautstärke und bei nativen Dateien AirPlay. Über die Sprechblase neben
  den Details kannst du bei mehreren Tonspuren die Sprache wechseln oder
  vorhandene Untertitel ein- und ausschalten. Für **MKV und WebM** benötigt
  der Helfer die unten beschriebenen Zusatzprogramme.

  Die Videovorschau merkt sich ihre Fensterposition und — nach manueller
  Größenänderung — auch deine Wunschgröße unabhängig vom Seitenverhältnis
  des nächsten Videos. Bei Änderungen an den Bildschirmen wird das Fenster
  vollständig in den sichtbaren Bereich geklemmt, damit es stets erreichbar
  und verschiebbar bleibt. Der Button rechts neben den Details oder **⌘0**
  setzt die Größe wieder auf den Standardwert zurück.
- **Andere Dateien** – Bei Textfeldern, Mehrfachauswahl und nicht erkannten
  Dateien bleibt die Leertaste beim Finder. Wechselt die Auswahl auf einen
  anderen Dateityp ohne eigene Vorschau, schließt sich das Fenster. Die
  nächste Leertaste öffnet Quick Look.

Der Helfer prüft nur Tastaturereignisse, die an den Finder gehen. Er speichert
keine Tasteneingaben. Die Freigabe für Bedienungshilfen ist weiter gefasst.
Öffnen mit Doppelklick, Standardprogramme, die rechte Vorschauspalte und
Tastenkombinationen wie ⌥ Leertaste bleiben unverändert.

### Zusätzliche Codecs unter macOS

Der Leertastenhelfer kann MKV und WebM mit separat installiertem FFmpeg
abspielen. Er und der Finder-Dienst nutzen es außerdem für Audio, das
macOS nicht selbst decodiert, etwa WMA, WavPack, True Audio oder MKA.
Bei Bedarf kannst du es über Homebrew mit `brew install ffmpeg` installieren.
Die Vorschau sucht `ffmpeg` und `ffprobe` gemeinsam in `/opt/homebrew/bin`,
`/usr/local/bin` oder `/opt/local/bin`. Video benötigt den Encoder
`h264_videotoolbox`, Ton den AAC-Encoder. Die App lädt nichts nach.

Die Vorschau berechnet die angeforderten Abschnitte lokal und reicht sie
über die Loopback-Adresse des Mac an den Player weiter. Das Original bleibt
unverändert. Der Start kann dadurch etwas länger dauern. Die Vorschau
begrenzt das Bild auf 1920 × 1080 und den Ton auf Stereo. Sie unterstützt
eingebettete Textuntertitel, keine Bilduntertitel wie PGS. Ist keine
Wiedergabe möglich, lassen sich die verfügbaren Details weiterhin öffnen.
Mehr zu [Lizenzen und Auslieferung](THIRD-PARTY-NOTICES.md#optionale-medienvorschau-und-ffmpeg).

### Finder-Dienste und Quick Look

Im Finder öffnet **Dienste → Metadatenvorschau in Tag Explosion** ein
eigenes Fenster für Audio, Video und EPUB. Bei Mehrfachauswahl wechseln
**↑ / ↓** zwischen den Dateien. Escape schließt die Vorschau. Ein
Tastenkürzel lässt sich unter **Systemeinstellungen → Tastatur →
Tastaturkurzbefehle → Dienste** zuweisen.

Die Vorschau zeigt Cover, Titel und je nach Datei Laufzeit, Kapitelzahl,
Dateigröße, Format, Bitrate, Abtastrate, Kanäle und Encoder. Tags und
Kapitel lassen sich aufklappen. Für Audio und Video ergänzt der Dienst
bei verfügbarem MediaInfo den Bitratenmodus und den Bericht nach Spuren.
Der gemeldete Modus belegt keine bestimmte Encoder-Einstellung.

Auch im Dienst und in unserer Quick-Look-Erweiterung startet unterstütztes
Audio beim Anzeigen. Zeitachse, Kapitelwahl und Wiedergabetasten sind
direkt im Fenster verfügbar. Auch hier pausiert **K** und du kannst mit
**← / →** und **⌘↓ / ⌘↑** springen oder die Tasten gedrückt halten.
In Quick Look gilt das für Tasten, die macOS an die Erweiterung weitergibt.
Für Filme zeigen diese beiden Ansichten nur Metadaten. Den Videoplayer
bietet der Leertastenhelfer.

Bei **EPUB** kannst du im Dienst und in der Erweiterung bis zu vier
Textseiten ab Buchanfang lesen. Über das Inhaltsverzeichnis öffnest du
eine neue Leseprobe am gewählten Abschnitt. Die Seiten werden aus dem Text
gebildet. Externe Inhalte und Skripte bleiben deaktiviert.

Ohne Helfer öffnet die Leertaste Quick Look. Die Erweiterung bietet dieselbe
Ansicht mit lokal gelesenen Daten für MP3, M4A/M4B, AIFF, WAV, FLAC,
Ogg/Opus, WMA, True Audio, WavPack, MP4/M4V, Matroska und EPUB an.
macOS wählt die Vorschau. Beim Test unter macOS 26.7.3 öffnete der Finder
für MP3, M4A/M4B, FLAC, Ogg/Opus, WAV und AIFF den integrierten Player.
Die Erweiterung startet keine externen Programme. Die Vorschau für `.wwwoerter` bleibt beim Anbieter des Formats.

**Dienste → In Tag Explosion öffnen** öffnet Dateien und Ordner im Editor.
Fehlende Dienste und Erweiterungen lassen sich in den Systemeinstellungen
aktivieren.

## CLI

Unter macOS, Linux und Windows gehört `tagx` zur Installation. Die CLI bietet
deterministische JSON-Ausgabe mit `--json`, feste Exit-Codes und atomare
Schreibvorgänge mit standardmäßig aktivierten Sicherungen. Sie erkennt die
mitgelieferten E-Rechnungsprüfer automatisch.

Den vollständigen maschinenlesbaren Vertrag, Exit-Codes, sichere
Bearbeitungsabläufe und Rezepte für KI-Agenten und Skripte beschreibt die
englische **[CLI-Referenz für KI-Agenten und Skripte](docs/cli-agents.md)**.

```sh
tagx --version                 # eingebettete Release-Version
tagx capabilities --json       # maschinenlesbarer Katalog aller Befehle, Werkzeuge, Formate & Exit-Codes
tagx inspect recording.flac --json
tagx set song.mp3 -t 'ARTIST=Miles Davis' --dry-run --json
tagx validate-invoice invoice.pdf --json   # nutzt gebündeltes KoSIT + veraPDF automatisch
```

Die [CLI-Beispiele](docs/cli-examples.de.md) zeigen den Inspector,
die Stapelbearbeitung von Tags, Wiedergabelisten und Sicherungen.

## Aus dem Quelltext bauen

Zum Bauen unter macOS brauchst du die Xcode-Toolchain und Homebrew mit
`taglib`. Die automatischen macOS-Tests verwenden Xcode 27. Swift 6.3.3 aus
Xcode 26.6 stürzt beim Übersetzen der Finder-Einstellungen ab. Für die
Tests können außerdem `mediainfo`, `exiftool` und `ffmpeg` nötig sein.

```sh
./build.sh          # baut tagx in .build/ und TagExplosion.app in build/macos/
swift test          # Tests generieren sich ihre Fixtures selbst
swift test --package-path App   # App-Tests (headless, ohne Fenster)
```

Mit einer Apple Developer ID im Schlüsselbund gibt es zwei weitere Skripte.
Beide fragen einmalig nach dem lokalen notarytool-Schlüsselbundprofil und
merken sich dessen Namen nur für diesen Clone:

```sh
./install.sh        # notarisierter Build, installiert nach /Applications
./release.sh        # notarisiertes DMG mit Hintergrundbild, fertig zum Veröffentlichen
```

`install.sh` kopiert erst nach `/Applications`, wenn Stapler, Gatekeeper und
Signatur bestätigen, dass das Bundle wirklich notarisiert ist;
`./install.sh --no-notarize` baut ein schnelles Testbundle, das im Projektordner
bleibt. Scheitert die Endprüfung der eingesetzten App, wird eine vorhandene
Installation wiederhergestellt; eine abgelehnte Erstinstallation wird entfernt.

Core-Bibliothek und CLI bleiben frei von AppKit/SwiftUI und bauen und testen
auch unter Linux (CI-Job auf Ubuntu 24.04; `scripts/linux-deps.sh` installiert
die Abhängigkeiten und baut TagLib 2.3.1 aus dem Quelltext, weil das
Distributionspaket noch TagLib 1.x ist). Der abgesicherte Modus funktioniert
dort ebenfalls: Die Sicherungskopie landet im freedesktop-Papierkorb
(`~/.local/share/Trash`, auf anderen Datenträgern `.Trash-<uid>` im
Einhängepunkt), den jeder Dateimanager anzeigt. Architektur und Meilensteine
stehen in [docs/PLAN.md](docs/PLAN.md), der Release-Ablauf in
[docs/sparkle-release.md](docs/sparkle-release.md).

Für die anderen Desktop-Builds gibt es die [Linux-Bauanleitung](docs/linux.md#selbst-bauen)
und den [Leitfaden für Windows x64](docs/windows/packaging.md).

## Lizenz

MIT (siehe [LICENSE](LICENSE)), © 2026 Daniel Müller.

Die Software und ihre Prüfergebnisse werden im gesetzlich zulässigen Umfang
ohne Gewähr für Richtigkeit, Vollständigkeit oder Eignung für einen bestimmten
Zweck bereitgestellt. Zwingende gesetzliche Haftung bleibt unberührt.
E-Rechnungsprüfungen sichern weder rechtliche oder steuerliche Gültigkeit
noch die Annahme durch einen Empfänger zu. Siehe
[Prüfumfang und Grenzen](docs/e-invoice-validation.md).

Die MIT-Lizenz gilt für den eigenen Code. Tag Explosion nutzt TagLib
dynamisch, ZIPFoundation und Swift Argument Parser sowie auf dem Mac
Sparkle. KoSIT und veraPDF laufen mit einer eigenen Java-Laufzeit.
Die zugehörigen Quellen liegen beim jeweiligen Download. Für macOS sind
das zwei Prüfer-ZIPs und ab 0.61.2 das TagLib-Archiv. Für Linux und Windows gibt es
je zwei Prüfer-ZIPs und ein Archiv für die nativen Bibliotheken. MediaInfo, ExifTool, Calibre,
Chromaprint und FFmpeg sind separat installierbare Programme.

Die Feldbezeichnungen der E-Rechnungs-Anzeige folgen dem
semantischen Modell der EN 16931 und den UNTDID-/UN-ECE-Codelisten; es wird
kein Text aus den Normdokumenten wiedergegeben, die Kurzbezeichnungen sind
eigene Formulierungen. [Drittanbieterhinweise](THIRD-PARTY-NOTICES.md)

Die Demo-Dateien und Cover in den Screenshots sind vollständig für diese
Dokumentation generiert — die Titel, Autoren und Künstler existieren nicht.
