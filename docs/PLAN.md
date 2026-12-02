# Tag Explosion — Architekturplan

Stand: 2026-12-02. Dieses Dokument beschreibt die aktuelle Architektur und
abgeschlossene Meilensteine; offene Erweiterungen stehen in der Roadmap.

## Ziel

Desktop-App für macOS und Linux zum Anzeigen und Bearbeiten von Medien-Metadaten:

- **Anzeigen**: alles, was `mediainfo` ausgeben kann (technische Details aller Container/Codecs).
- **Bearbeiten**: alles, was kid3 kann (Tags inkl. Coverbilder für mp3/ID3, m4a/m4b/MP4,
  ogg/Vorbis, opus, flac, wav, aiff, ape, wavpack, dsf …) — aber schick, modern, Apple-like.
- **Prioritäten**: 1. Audio (Einzeldatei), 2. Batch, 3. Bilder (EXIF/IPTC/XMP), 4. Video (nice-to-have).
- Open Source, MIT. macOS mit SwiftUI, Linux mit Rust/Tauri; gemeinsame Swift-Anwendungslogik.

## Architektur

Ein Monorepo mit zwei Swift-Packages und einem Rust-Desktopclient unter `Linux/`.

```text
SwiftUI-App ───────────────────────→ TagExplosionApplication
Linux Tauri/Rust → tagx-engine ────→ TagExplosionApplication
                                              │
Finder-Vorschau ───────────────────────────────┼→ TagExplosionCore → CTagShim → TagLib
CLI tagx ──────────────────────────────────────┘        │
                                                       └→ EInvoiceCore
```

`TagExplosionApplication` enthält `AppModel`, `FileEntry`, Lade-/Speicherabläufe,
Konfliktentscheidungen, Regeln und gemeinsame Darstellungsregeln. macOS verwendet
die Objekte direkt. Linux spricht mit genau einer langlebigen `tagx-engine` über
begrenztes JSONL auf stdin/stdout; jedes Fenster besitzt eine eigene Sitzung.
Revisionen schützen Bearbeitungspuffer vor veralteten Anfragen. Dateimutationen
bleiben in den bisherigen atomaren Core-Schreibwegen.

`MediaFormats` wählt bei Ordnerscans Kandidaten anhand der Endung. Beim
direkten Öffnen prüft es lokale Verfügbarkeit und Inhalt. Dateien mit
fehlender oder widersprüchlicher Endung öffnen schreibgeschützt. Ein
typisierter TagLib-Leser übernimmt erkannte Audioformate über einen
Nur-Lese-Dateideskriptor. Der Archivimport berücksichtigt bei Symlinks
auch den ausgewählten Namen.

`InspectorSession` bindet Bericht, Tabellenseiten und eingebettete Mitglieder
an den Dateistempel des Originals. `tagx inspect`, SwiftUI und der Linux-Worker
verwenden denselben Kern. Tabellen und Vorschauen haben eigene Größenlimits.
TAR+XZ wird gestreamt, BAM-Archive bleiben bis zum Öffnen als Base64-Bereiche
indiziert. Details und Messwerte stehen in der
[Inspektor-Roadmap](inspector-and-detection-roadmap.md).

`EInvoiceCore` ist der eigenständige Rechnungsleser ohne TagLib-/ZIP-Abhängigkeit.
PDF-Objekte liefert CoreGraphics auf macOS beziehungsweise ein kleiner QPDF-Shim
auf Linux. Der begrenzte Durchlauf und die Rechnungsregeln bleiben gemeinsam.
Finder-Vorschau und Finder-Dienst sind macOS-spezifisch. Linux verwendet native
Dateidialoge und Secret Service. Paketierung, Voraussetzungen und begründete
Plattformunterschiede stehen in [linux.md](linux.md).

Die E-Rechnungsvalidierung für XRechnung, aktuelle Factur-X-Profile und hybride PDF-Träger liegt in `TagExplosionCore`: Ein unveränderter
XML-/PDF-Schnappschuss verbindet Anzeige und Prüfergebnis. Der gemeinsame Dienst
startet das geprüfte private KoSIT-/Java-Paket; die App bündelt es samt Regeln und
Lizenzen. Bericht, Abbruch und Dateiwächter liegen in den Rechnungsansichten.
Andere Profile und PDF-Containerprüfungen folgen der
[Validierungs-Roadmap](e-invoice-validation-roadmap.md).

### Warum TagLib + eigener Shim?

- Der portable macOS-Release bündelt TagLib 2.3.2 für macOS 14;
  Entwicklungsbuilds verwenden die installierte Systembibliothek.
- TagLib ist die Referenz fürs *Schreiben* von Audio-Tags (kid3 nutzt es selbst),
  C++, läuft auf macOS und Linux. Lizenz LGPL-2.1-only **oder MPL-1.1**
  → als dynamisch gelinkte Systembibliothek problemlos mit MIT kompatibel.
- Die mitgelieferte C-API (`tag_c.h`) ist zu schmal (keine Kapitel, kein Frame-Zugriff).
  Deshalb eigener **MIT-lizenzierter C++-Shim** mit schlanker C-Schnittstelle,
  die Swift direkt importieren kann. Der Shim kapselt:
  - PropertyMap (alle Textfelder, beliebige Schlüssel) lesen/schreiben
  - Komplexe Properties (PICTURE = Cover, mehrere pro Datei) lesen/schreiben
  - AudioProperties (Dauer, Bitrate, Samplerate, Kanäle, Encoding-Details)
  - Kapitel, Tag-Schichten, USLT-/SYLT-Liedtexte und Podcast-Spezialfelder
  - offen: allgemeine Ansicht roher ID3v2-Frames
- Kein Swift-C++-Interop direkt gegen TagLib: zu fragil über TagLib-Versionen,
  C-Grenze ist stabil und Linux-tauglich.

### Anzeigen: MediaInfo

- `mediainfo --Output=JSON` (BSD-2-Lizenz, CLI vorhanden auf Mac & Linux) liefert die
  vollständige technische Ansicht. Wrapper in `TagExplosionCore` (Prozessaufruf, JSON-Decode).
  Kein Linken gegen libmediainfo nötig → einfach, robust, lizenzsauber.
- TagLib bleibt die Quelle der Wahrheit fürs *Editieren*; MediaInfo ist read-only-Panel.

### Bilder: exiftool

- exiftool (Perl, Artistic License, CLI) ist der De-facto-Standard für EXIF/IPTC/XMP
  lesen **und schreiben**. Der Wrapper startet je Operation einen Prozess
  (`exiftool -j` zum Lesen); eine `-stay_open`-Sitzung ist nicht implementiert.
- Anzeige-Vorschau über AppKit im App-Layer. Optionale Cover-Konvertierung
  nutzt ImageIO im Core ausschließlich auf Apple-Plattformen.

### Video

- Anzeige über MediaInfo. MP4/3GP und Matroska/WebM werden über TagLib bearbeitet;
  andere Videocontainer bleiben rein lesend. Ein ffmpeg-Remux-Fallback ist nicht
  implementiert. Kodi-NFO-Sidecars haben einen eigenen nativen Schreibweg.

## Datenmodell (Core)

- `TagData`: `[TagProperty]`, `[Artwork]`, `AudioInfo`, Kapitel, Tag-Schichten
  und Liedtexte samt Formatfähigkeiten. URL, Editierpuffer und Dirty-State
  hält `FileEntry` in der App; `FileSnapshot` verbindet Daten und Plattenstempel.
- `TagProperty`: Schlüssel (normalisiert, z.B. `ARTIST`) + einzelner Wert;
  mehrere Einträge mit demselben Schlüssel bilden ein mehrwertiges Feld.
  Bekannte Schlüssel bekommen Anzeige-Metadaten (deutscher Label, Reihenfolge, Editor-Typ),
  unbekannte werden generisch angezeigt (nichts verstecken!).
- `Artwork`: Daten, MIME (kann fehlen → aus Magic Bytes ableiten), Bildtyp (Front/Back/…), Beschreibung.
- Schreiben ist **atomar pro Datei**: Die Änderung entsteht an einer
  Geschwisterkopie, wird geprüft und ersetzt das Original erst per `rename`.
  TagLib `File::save()` schreibt in-place und wird deshalb nie direkt auf ein
  Original angewendet. Davor legt der abgesicherte Modus eine unveränderte
  Kopie in den Papierkorb (`knowledge/dateisicherheit-schreibwege.md`).

## GUI (Phase 1, Haupt-Prio)

- SwiftUI, `NavigationSplitView`: links Datei-/Ordnerliste, Mitte/rechts Editor + Info.
- Einzeldatei: großes Cover (Austausch per Drag&Drop/Dateidialog), Kernfelder prominent
  (Titel, Künstler, Album, …), alle weiteren Felder in gruppierter, durchsuchbarer Liste,
  MediaInfo-Rohansicht als eigener Tab (durchsuchbar, kopierbar).
- Öffnen: Drag&Drop aufs Fenster/Dock, ⌘O, Ordner rekursiv.
- Änderungen gepuffert, expliziter Speichern-Schritt (⌘S), Dirty-Indikator, Undo.
- Performance: Verzeichnis-Scan und Tag-Reads nebenläufig (Swift Concurrency), UI bleibt flüssig.

## Build & Projektstruktur

```
tag_explosion/
├── Package.swift          # SPM: CTagShim, TagExplosionCore, tagx, Tests
├── Sources/
│   ├── CTagShim/          # C++-Shim (include/ + shim.cpp), linkt libtag
│   ├── EInvoiceCore/     # Rechnungsleser; CoreGraphics/QPDF als PDF-Adapter
│   ├── TagExplosionApplication/ # gemeinsames Desktop-Modell und Aktionen
│   ├── TagExplosionDesktopEngine/ # langlebiger JSONL-Adapter für Linux
│   ├── TagExplosionCore/  # portables Swift
│   └── tagx/              # CLI (swift-argument-parser)
├── App/                   # eigenes Swift-Package: SwiftUI-App + Quick-Look-Erweiterung
├── Linux/                 # Rust/Tauri, lokale WebKit-Oberfläche, AppImage-Bau
├── Tests/                 # Swift Testing und echte Desktop-IPC-/GUI-Prüfungen; Fixtures werden per ffmpeg-Skript generiert
│   └── TagExplosionCoreTests/Fixtures/generate_fixtures.sh
├── docs/PLAN.md           # dieses Dokument
├── VERSION                # semver, Quelle der Wahrheit
├── AGENTS.md · README.md · LICENSE (MIT)
```

- **Keine echten Mediendateien im Repo** (Urheberrecht): Test-Fixtures werden per
  ffmpeg generiert (Sinuston, 1–2 s, alle Formate). Reale lokale Testdateien dienen
  nur lokal-manuell (read-only bzw. Kopien).
- Versionierung: `VERSION`-Datei (semver), bei jedem abgeschlossenen Schritt Bump + Commit.
- Remotes: internes Backup-Remote als Standard; öffentliches GitHub-Repo
  seit 0.17.0 (Push dorthin nur auf ausdrücklichen Auftrag).

## Abgleich mit kid3 (2026-07-17, kid3 3.9.6)

Kreuzkompatibilität verifiziert: kid3-geschriebene Dateien (inkl. USLT-Lyrics,
BPM) liest tagx korrekt; tagx-geschriebene Custom-/Standard-Felder liest kid3
korrekt (Custom-Keys landen als TXXX). Was kid3 kann und wir (noch) nicht:

- ~~ID3v1/v2/APE getrennt anzeigen/strippen~~ — ✅ umgesetzt (AP6, 2026-09-02):
  Schichten mit Version und Feldern im Editor-Abschnitt „Tag-Schichten" und
  `tagx layers show/strip`; Bearbeiten bleibt bewusst TagLib-vereinheitlicht
  (eine Property-Map für alle Schichten, kid3 bietet je Schicht ein Formular).
- Frame-Detailansicht (rohe ID3-Frames)
- ~~ID3v2.3-Schreiboption~~ — ✅ umgesetzt (AP6, 2026-09-02): Einstellung
  „ID3v2.3 statt ID3v2.4 schreiben" und `tagx set --id3v23`; Grenzen in
  [knowledge/id3-schichten.md](../knowledge/id3-schichten.md).
- ~~Dateiname ↔ Tag mit Format-Mustern (beide Richtungen, Umbenennen aus Tags)~~
  — ✅ umgesetzt (AP3, 2026-09-02): `FilenamePattern`/`FileRenamer` im Core,
  `tagx rename`/`tagx parse`, Dialoge in Einzel- und Batch-Editor. Bewusst
  ohne Ordner-Anteil im Muster (kid3 legt auch Ordner an).
- ~~Online-Import (MusicBrainz/Discogs)~~ — ✅ umgesetzt (AP15, 2026-09-02):
  `OnlineLookupService` im Core (MusicBrainz, Discogs, AcoustID über fpcalc),
  `tagx lookup`, Sheet „Online nachschlagen …" in Einzel- und Batch-Editor;
  nur auf Klick, Einstellung „Online-Dienste erlauben" (aus) plus
  Datenschutzhinweis. Fallen: [knowledge/online-lookup-dienste.md](../knowledge/online-lookup-dienste.md).
- ~~Groß-/Kleinschreibungs-Werkzeuge~~ — ✅ umgesetzt (AP13, 2026-09-02):
  Batch-Regeln als JSON-Skript (`TagRules.swift` im Core: set, copy,
  replace, case, trim, remove, number mit Filtern), `tagx apply` und der
  Regel-Editor im Batch-Editor. Fallen in
  [knowledge/batch-regeln.md](../knowledge/batch-regeln.md).
- Playlist-Export — ✅ umgesetzt (AP8, 2026-09-02): `PlaylistExporter` im
  Core (m3u8/pls/xspf, Pfade relativ zur Playlist), Menü „Playlist
  exportieren …" im Batch-Editor, `tagx playlist export`. Dazu Anzeige und
  Beschriftung von cue/m3u/m3u8/pls/xspf und `tagx cue apply`.
- Dafür haben wir: MediaInfo-Vollansicht, Bilder (EXIF/IPTC/XMP), moderne UI,
  Matroska-Tags, maschinenlesbare CLI (JSON)

## App-Icon

- Motiv: Comic-Explosions-Sprechblase mit Preisschild („M1a"), generiert mit
  MiniMax image-01 (2026-07-17; Outputs gehören laut MiniMax-Platform-ToS dem
  Nutzer — MIT-kompatibel). Quelle: `App/Resources/AppIcon-Quelle.png`.
- **Bewusst Full-Bleed** statt Apple-HIG-Raster (824/1024-Kachel): Icon füllt
  die komplette Squircle-Fläche → wirkt im Dock so groß wie Chrome/Firefox
  statt kleiner (bewusste Gestaltungsentscheidung). Neu erzeugen:
  `swift scripts/icon-from-image.swift App/Resources/AppIcon-Quelle.png App/Resources`
- `scripts/make-icon.swift` bleibt als programmatischer Fallback erhalten.

## Geplante Features (entschieden 2026-07-17, nächste Sessions)

### E-Books/Dokumente — ✅ umgesetzt in 0.13.0
- Umfang wie Calibres Metadaten-Dialog: Titel, Autor(en), Serie + Serienindex,
  Klappentext, Cover, ISBN, Verlag, Sprache, Datum, Schlagwörter. KEIN
  Volltext-/XHTML-Editor.
- Hybrid-Backend: EPUB nativ im Core (`EpubFile`, ZIPFoundation + OPF-XML via
  FoundationXML; EPUB 2 + 3, Cover-Tausch); PDF über exiftool (Info-Dict + XMP,
  ohne Serie/Cover); mobi/azw3/fb2 NUR bei installiertem Calibre über dessen
  CLI `ebook-meta` (GPL — nur externes Programm; graceful degradation).
  Quirks (azw3 verliert Serien, Datums-Zeitzone):
  `knowledge/ebook-meta-calibre-quirks.md`.
- App: `MediaKind.ebook`, Einzel-Editor (`EbookEditorView`, Cover per Dialog/
  Drag&Drop) + Batch-Editor, vierte Startbildschirm-Spalte; CLI
  `tagx ebook show/set` (inkl. `--cover`); READMEs erweitert; Tests mit
  generierten EPUB-2/3-, PDF- und azw3-Fixtures.

### Batch-Export/Import + Tag-Backup (JSON) — ✅ umgesetzt in 0.14.0
- `tagx export <dateien/ordner> -o tags.json [--without-covers]` /
  `tagx import tags.json [--dry-run]` und GUI-Buttons in allen drei
  Batch-Editoren (Audio, Bild, E-Book). Nur JSONEncoder/JSONDecoder.
- Schema (`TagArchive` im Core): je Datei relativer Pfad + Medienart; Audio/
  Video mit vollständiger PropertyMap (mehrwertig als Arrays) + Covern
  (Base64), Bilder mit ImageCoreFields, E-Books mit EbookCoreFields + Cover.
  Seit Schema 5 (0.47.4) zusätzlich Audio-Kapitel und eingebettete Lyrics mit
  getrennten USLT-/SYLT-Sprachen; fehlende Felder älterer Archive bleiben unangetastet.
- Auto-Backup: vor Batch-Speichern (>1 Datei; Einstellung ⌘,, Default an)
  `tags-backup-<Zeitstempel>.json` je betroffenem Ordner; Wiederherstellen =
  derselbe Import-Weg. Import matcht ausschließlich über den relativen Pfad
  zur JSON-Datei und meldet fehlende/zusätzliche Dateien; Exit-Code 1 bei
  unvollständiger Wiederherstellung.

### Englische Lokalisierung — ✅ umgesetzt in 0.15.0/0.15.1
- App: String Catalog `App/Sources/TagExplosionApp/Resources/Localizable.xcstrings`
  (Quelle Deutsch = Keys, vollständige en-Übersetzung). Abweichung vom Plan:
  `swift build` kompiliert .xcstrings NICHT (nur Xcodes Build-System) —
  deshalb kompiliert build.sh den Katalog per `xcrun xcstringstool compile`
  direkt nach Contents/Resources (Main-Bundle, wo SwiftUI sucht); `swift run`
  aus dem Checkout zeigt daher immer Deutsch. Info.plist:
  CFBundleLocalizations de+en. Strings außerhalb von LocalizedStringKey-
  Kontexten laufen über `String(localized:)`.
- CLI `tagx` und Core-Fehlertexte (TagError): Englisch (Open-Source-Konvention);
  die App stellt Fehlern deutsche Kontextzeilen voran.
- Screenshots zweisprachig (0.15.1): `docs/screenshots/de/` + `en/` mit je
  fünf Motiven (empty/audio/batch/image/ebook), README.md nutzt en,
  README.de.md de. Sprache pro Lauf über das AppleLanguages-Default der App
  gesetzt. Demo-Dateien zweisprachig neu erzeugt (ffmpeg + tagx; Artwork
  MiniMax ohne Text + deterministische CoreText-Typo — Bildmodelle
  verschreiben sich sonst im Titel); für die Aufnahme auf dem Schreibtisch
  abgelegt (lesbarer Pfad im Editor-Kopf), danach entfernt.

### Review: Sicherheit und Zuverlässigkeit — ✅ umgesetzt in 0.15.3
- Alle elf Review-Befunde geschlossen: kanonische Datei-/Zielpfade verhindern
  Exportkollisionen auch über Symlinks und Hardlinks; Archive werden vollständig
  validiert und Alias-Ziele dedupliziert, bevor irgendeine Datei verändert wird.
  Medienformate und EPUB/Calibre-Quirks folgen beim Cover dem klaren Tri-State:
  `[]` löscht ein Audio-/EPUB-Cover, `nil` lässt ein vorhandenes Cover unverändert;
  Calibre lehnt ein nicht unterstütztes Entfernen vor jeder Mutation ab.
- Backend und CLI haben Regressionen für Kollisionen, Archiv-Validierung und
  -Import, Medienformat-Auswahl, E-Book-Roundtrips sowie große stdout-/stderr-
  Pipes externer Prozesse. Der MediaInfo-Wrapper leert beide Pipes parallel und
  schützt den Hänger-Regressionstest zusätzlich durch einen begrenzten
  Prozess-Timeout.
- Saves nutzen und serialisieren geprüfte Platten-Snapshots. Import-, Entfernen-,
  Fenster-Schließen- und Quit-Aktionen mit möglichem Dirty-Konflikt laufen zentral
  durch Save/Discard/Cancel und warten auf bereits laufende Saves. Headless-App-
  Tests prüfen diesen Zustand; der echte AX-Selbsttest prüft Bearbeitung,
  Speichern, Screenshot und sauberes Beenden. Root- und App-Tests sowie Debug-/
  Release-Builds wurden ausgeführt.

### Review-Nachlauf: atomare Importe und portable Builds — ✅ umgesetzt in 0.15.4

- Archivimporte beschränken Ziele standardmäßig auf den JSON-Ordner. Externe
  Ziele brauchen in CLI bzw. App eine ausdrückliche Freigabe mit vollständiger
  kanonischer Zielliste; direkt vor dem Schreiben wird erneut geprüft.
  Symlinks und Hardlinks werden dabei als dieselbe Datei erkannt.
- E-Book-Felder und Cover werden pro Datei über eine Geschwisterkopie
  transaktional geschrieben. EPUB ersetzt das Original erst nach Prüfung von
  `mimetype`, OPF und deklarierter Cover-Ressource; Cover-Neuanlagen verwenden
  kollisionsfreie Manifest-IDs und -Pfade.
- Die App-Abhängigkeit zum Root-Paket besitzt einen stabilen expliziten Namen
  und baut daher auch in anders benannten Worktrees. Der TagLib-FrameFactory-
  Default wird threadsicher genau einmal gesetzt. Die CLI validiert Bewertungen
  strikt als 0–5 und behandelt nur einen explizit leeren Wert als Löschwunsch.

### Distribution: DMG statt ZIP — ✅ umgesetzt in 0.12.0
- Notarisiertes DMG mit /Applications-Symlink und Hintergrundbild; Bau in
  `build.sh --release` (hdiutil UDRW/HFS+ → Finder-Layout per AppleScript →
  UDZO; headless per `--no-finder-layout`), Hintergrund aus
  `scripts/generate-dmg-background.swift`. DMG selbst signiert → notarisiert →
  gestapelt. Appcast-Workflow erwartet `*.dmg`; docs/sparkle-release.md und
  READMEs angepasst. GitHub-Releases-Seite: DMG als Asset + gepflegte
  Release-Notes (werden vom Appcast-Workflow als Sparkle-Release-Notes
  übernommen).

### Dateisicherheit: abgesicherter Modus — ✅ umgesetzt in 0.16.0

- Zwei Schichten, die zusammengehören: (1) Jede Änderung entsteht an einer
  Geschwisterkopie und ersetzt das Original erst nach einer Prüfung —
  jetzt auch für Audio/Video, die bis dahin als einziger Weg in-place
  schrieben. (2) `TrashBackup` legt vor jeder Änderung eine unveränderte
  Kopie in den Papierkorb, gesammelt in einem Ordner je Sitzung und
  Datenträger; auf APFS als Klon, also zunächst ohne Platzbedarf.
- Bewusst der Papierkorb statt eines eigenen Sicherungsordners: sichtbar,
  jeder weiß, wie man ihn leert, und es entsteht kein unbemerkt wachsender
  Datenhaufen. Standard an, solange die App jung ist; abschaltbar in den
  Einstellungen und per `--no-backup`/`TAGX_NO_BACKUP=1`.
- Dazu: Erkennung fremder Änderungen zwischen Öffnen und Speichern (mit
  Rückfrage statt stillem Überschreiben), Freiplatz-Prüfung und absolute
  Pfade an alle externen Programme.
- Tests prüfen jetzt Unversehrtheit statt nur Verhalten: Audiostream vor/nach
  dem Tag-Schreiben identisch (ffmpeg-Prüfsumme), Abbruch in der Prüfung,
  schreibgeschützte Datei und schreibgeschützter Ordner, voller Datenträger
  (eigenes hdiutil-Volume), kaputte und feindselige Eingaben, Papierkorb-
  Sicherung und Batch mit einer fehlschlagenden Datei. Details und Fallen:
  `knowledge/dateisicherheit-schreibwege.md`.

## Backlog / Notizen

- Offene Erweiterungen und abgeschlossene Arbeitspakete stehen in
  [ROADMAP.md](ROADMAP.md).

- **Linux: abgesicherter Modus** — bis 0.38.0 warf `TrashBackup.backUp`
  außerhalb von macOS immer („trash is only available on macOS"), also
  scheiterte dort jeder ändernde Befehl ohne `--no-backup`. Seit 0.39.0
  (AP16) sichert `XDGTrash` nach der freedesktop-Spezifikation, und ein
  Linux-Job in `.github/workflows/tests.yml` baut und testet Core und CLI
  unter Ubuntu 24.04 (TagLib 2.3.1 aus dem Quelltext, `scripts/linux-deps.sh`).
  Fallen und Docker-Bau sind im [Linux-Papierkorb](../knowledge/linux-xdg-papierkorb.md)
  beschrieben. Seit 0.54.0 nutzt auch die [Linux-App](linux.md) den gemeinsamen
  Anwendungskern und diesen Sicherungsweg.

- E-Book-Effizienz aus dem Review 2026-07-18: erledigt mit 0.46.98.
  EPUB-Schnappschüsse und Schreibprüfungen teilen Archiv und OPF; kombinierte
  Änderungen aktualisieren die OPF einmal. ZIPFoundation kopiert unveränderte
  komprimierte Einträge, statt sie neu zu komprimieren. Beim gemeinsamen
  Tag-/Covertausch bleiben zwei Archivdurchläufe erforderlich (vorher drei).
  Calibre liest und schreibt Felder plus Cover mit jeweils einem Prozess.
  Vergleich und Grenzen: [ebook-performance.md](../knowledge/ebook-performance.md).

- ID3v2.3 ist seit AP6 verfügbar: `tagx set --id3v23` und App-Einstellung
  für ältere Player. Standard bleibt ID3v2.4; Formatgrenzen stehen in
  [id3-schichten.md](../knowledge/id3-schichten.md).
- ~~Kapitel (CHAP/CTOC bzw. MP4-Chapters) für Hörbücher: eigener Shim-Teil, später.~~
  Erledigt (AP5): `tx_get_chapters`/`tx_set_chapters` im Shim für MP3, MP4 und
  Matroska, `Chapter` im Modell, `tagx chapters`, Kapitel-Abschnitt im Editor;
  Fallen in [knowledge/kapitel-hoerbuch.md](../knowledge/kapitel-hoerbuch.md).
- Homebrew-ffmpeg hier ohne libvorbis — Fixtures nutzen den eingebauten
  Vorbis-Encoder (kann nur Stereo, daher `-ac 2`).
- GUI-Tests: Maus-Klicks via CGEvent funktionieren, synthetische Tastatur-Events
  erreichen SwiftUI-TextFields nicht zuverlässig → UI-Tests setzen Werte über die
  Accessibility-API (`scripts/dev-uitest.sh`) und speichern über den Menüpunkt.
- Fensterverhalten (öffnen, schließen, wieder öffnen, Seitenleiste, Datei-Icon
  im Titel) prüft `scripts/dev-windowtest.sh` ebenfalls über die
  Accessibility-API; Hintergründe in
  [knowledge/fenster-und-layout.md](../knowledge/fenster-und-layout.md).

## Verifikation

- Unit-Tests: Roundtrip (schreiben → lesen → vergleichen) für jedes Format; Edge-Cases
  (fehlender MIME-Type beim Cover, Latin1-Umlaute in ID3v1/v2.3, mehrwertige Felder).
- Cross-Check: `kid3-cli` (in /Applications/kid3.app) und `mediainfo` lesen unsere
  Schreibergebnisse gegen; ffprobe als dritter Zeuge.
- GUI-Tests headless soweit möglich; computer-use nur kurz und App danach ausblenden.

## Meilensteine / Versionen

Die Tabelle dokumentiert die frühe Entwicklung bis 0.21.0. Neuere
Quellstände stehen im [Changelog](../CHANGELOG.md), ausgelieferte Builds bei
den [Releases](https://github.com/DanielMuellerIR/tag_explosion/releases).

| Version | Inhalt |
|---------|--------|
| 0.1.0   | Repo-Gerüst, Core liest Tags+Cover+AudioProps (mp3, m4a/m4b, flac, ogg, opus), tagx `show` — ✅ zusammen mit 0.2.0 gelandet |
| 0.2.0   | Schreiben inkl. Cover, Roundtrip-Tests grün, tagx `set`/`cover` — ✅ (kid3-cli/ffprobe-Gegenprobe ok) |
| 0.3.0   | MediaInfo-Panel-Daten, App-Gerüst mit Einzeldatei-Editor (read-only) — ✅ zusammen mit 0.4.0 |
| 0.4.0   | App editiert + speichert, Cover-Tausch, Revert — ✅ (AX-End-to-End-Test grün; echtes Undo noch offen) |
| 0.5.0   | Dateiliste/Ordner, Batch-Edit — ✅ (AX-Test über mp3/flac/m4a) |
| 0.6.0   | Bilder (exiftool, MWG-harmonisiert): Editor, Batch, tagx exif — ✅ |
| 0.7.0   | Video-Anzeige/-Tags: mp4/m4v/mkv editierbar, mov/avi read-only via mediainfo — ✅ |
| 0.9.0   | Distribution: build.sh --release (TagLib gebündelt, Developer-ID + Hardened Runtime, notariert + gestapelt) — ✅ |
| 0.10.0  | Sparkle-Auto-Update (Feed via GitHub Pages, siehe docs/sparkle-release.md), Batch-Umkopieren von Tag-Werten (auch EXIF→IPTC/XMP, `tagx set -c` / `tagx exif set --copy`), Drop-Zone mit Format-Übersicht, zweisprachige READMEs + Screenshots — ✅ |
| 0.11.0  | Tag-Umkopieren auch in den Einzel-Editoren (Audio + Bild), echte Pixelmaße statt NSImage-Punktgröße, Lizenzhinweise im App-Bundle — ✅ (Sparkle-Bootstrap-Version) |
| 0.12.0  | Distribution als notarisiertes DMG (Hintergrundbild, /Applications-Symlink, Finder-Layout), Appcast-Workflow auf `*.dmg` — ✅ |
| 0.13.0  | E-Books/Dokumente: EPUB nativ, PDF via exiftool, mobi/azw3/fb2 via Calibre; Editor + Batch + `tagx ebook` — ✅ |
| 0.14.0  | Tag-Export/-Import als JSON (`tagx export/import`, GUI-Buttons) + Auto-Backup vor Batch-Speichern — ✅ |
| 0.15.0  | Englische Lokalisierung: App (String Catalog de→en), CLI + Core-Fehler englisch — ✅ |
| 0.15.1  | Zweisprachige Screenshots (de/en, inkl. E-Book-Editor) mit neuen Demo-Dateien; GUI-Regressionstest; Release-DMG-Testlauf — ✅ |
| 0.15.2  | Cleanup-Pass nach 4-Perspektiven-Review: Duplikate zusammengelegt (Tool-Suche, Komma-Splits, Batch-Textfeld, MediaKind, Cover-Drop), Backup-Konvention in den Core — ✅ |
| 0.15.3  | Elf Review-Sicherheits-/Zuverlässigkeitsfixes: sichere Archiv-/Exportpfade, vollständige Vorabvalidierung, robuste E-Book- und Prozessbehandlung sowie Save-/Fenster-/GUI-Prüfungen mit Regressionstests — ✅ |
| 0.15.4  | Review-Nachlauf: explizit freigegebene externe Importziele, atomare E-Book-/EPUB-Schreibvorgänge, kollisionsfreie Cover, portable App-Paketidentität, threadsichere TagLib-Initialisierung und strikte Rating-Validierung — ✅ |
| 0.16.0  | Abgesicherter Modus: Papierkorb-Kopie vor jeder Änderung, atomarer Audio-/Video-Schreibweg mit Prüfung, Erkennung fremder Änderungen, Freiplatz-Prüfung, Integritäts-Tests und Test-CI — ✅ |
| 0.16.1  | Datei aus dem Finder öffnen wieder möglich (beim Start mit Datei legte SwiftUI kein Fenster an) — ✅ |
| 0.17.0  | Verteilung: `install.sh` (notarisiert nach /Applications) und `release.sh` (notarisiertes DMG), public-safe Notary-Profil je Mac, vollständige Third-Party-Lizenzen, READMEs mit Icon und Sicherheitsabschnitt, AVI-Read-only-Fallback repariert — ✅ |
| 0.21.0  | E-Rechnungs-Anzeige (nur Lesen): ZUGFeRD/Factur-X/XRechnung/Peppol in CII + UBL, Profil aus BT-24, alle Felder mit EN-16931-Bezeichnungen (BT/BG), eigenes Modul `EInvoiceCore`, `tagx invoice`, App-Ansicht + PDF-Tab — ✅ (0.18–0.20 siehe CHANGELOG) |

## Zuständigkeiten der App (2026-09-05)

- `FileEntry.swift`: Originalzustand, Bearbeitungspuffer, Snapshot-Erzeugung und
  Übernahme von Speicherrückmeldungen. Keine Auswahl-/Fensterverwaltung.
- `LoadedData.swift`: unveränderliche Backend-Ergebnisse mit Sidecar-Stempeln.
- `AppModel+Loading.swift`: Reservierung, acht Leser pro Auftrag, frühe Übernahme,
  Abbruch und Fortschritt. Der Zustand gehört jeweils einem Fenster.
- `AppFileIO.swift`: gemeinsame Lese-/Schreibadapter und Stempel-Retry. Kein
  Zugriff auf AppModel oder UserDefaults; die Speichersteuerung übergibt
  Bild-Sidecar- und ID3-Optionen explizit. Fachliche Formatregeln bleiben im Core.
- `AppModel.swift`: Auswahl, Fenster, Archive, Speicheraufträge und zentrale
  Entscheidungen bei Puffer- oder Dateikonflikten. Bestehende Lese-Einstiege
  delegieren an den IO-Adapter, damit Aufrufer und Tests kompatibel bleiben.
