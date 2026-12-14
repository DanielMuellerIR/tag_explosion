# AGENTS.md — tag_explosion

## Typ & Zweck

- **Typ:** macOS-App (SwiftUI), Linux-App (Rust/Tauri) + gemeinsamer Swift-Core + CLI
- **Zweck:** Medien-Metadaten anzeigen (alles, was mediainfo kann) und editieren
  (alles, was kid3 kann: Tags + Cover für mp3, m4a/m4b, flac, ogg, opus, wav, aiff …),
  Apple-like und schnell. Dazu Bilder (EXIF/IPTC/XMP via exiftool), Video,
  E-Books (EPUB nativ, PDF via exiftool, mobi/azw3/fb2 via Calibre-CLI) und
  E-Rechnungen (ZUGFeRD/Factur-X/XRechnung/Peppol, CII + UBL — lesende Anzeige:
  Profil aus BT-24 plus alle Felder mit EN-16931-Bezeichnungen;
  XRechnung und aktuelle ZUGFeRD-/Factur-X-Profile zusätzlich lokal mit
  XSD/Schematron über KoSIT prüfen).
- **Plattform:** macOS und Linux x86_64 (Mint 22 / Arch-basiert, glibc ≥ 2.39). Open Source, MIT.

## Architektur

Details in [docs/PLAN.md](docs/PLAN.md). Kurzfassung:

- `Sources/CTagShim/` — eigener C++-Shim (MIT) über System-TagLib (Homebrew/apt,
  LGPL/MPL) mit C-Schnittstelle. **Einziger** TagLib-Berührungspunkt.
- `Sources/EInvoiceCore/` — E-Rechnungs-Leser und begrenzte PDF-Inspektion, ohne
  TagLib-/ZIP-Abhängigkeit; PDF-Objekte kommen aus CoreGraphics (macOS) oder QPDF (Linux). Fallen: [knowledge/e-rechnung-anzeige.md](knowledge/e-rechnung-anzeige.md).
- `Sources/TagExplosionCore/` — portables Swift: Datenmodell, Tag-IO über Shim,
  MediaInfo-JSON-Wrapper und Rechnungsvalidierung über Prozessaufrufe.
  `InvoiceValidationInput` bindet Anzeige/Prüfung an Originalbytes;
  `InvoiceValidationService` liefert abgestufte Ergebnisse. Kein AppKit/SwiftUI hier.
- `Sources/TagExplosionApplication/` — gemeinsames AppModel/FileEntry und Desktop-Aktionen;
  macOS bindet direkt, Linux über `tagx-engine` (begrenztes JSONL, eine Engine,
  eine Sitzung pro Fenster). Beobachtungs-Makros nur auf macOS.
- `Linux/` — Rust/Tauri-Host, lokale WebKit-Oberfläche, Secret Service und
  signierter GitHub-Updatekanal. Bau/Installation: [docs/linux.md](docs/linux.md).
- `Sources/CPDFShim/` / `CQPDF/` — Linux-PDF-Objektadapter für denselben
  begrenzten EInvoiceCore-Durchlauf; QPDF dynamisch, kein zweiter Rechnungsleser.
- `Sources/tagx/` — CLI (maschinenlesbare Ausgabe, Exit-Codes, Selbstbeschreibung
  über `tagx capabilities --json`) für Headless-Betrieb, KI-Agenten, Skripte und
  Tests. Wird unter macOS als `TagExplosion.app/Contents/MacOS/tagx` und unter
  Linux als `usr/bin/tagx` im AppImage (Multi-Call via `ARGV0=tagx` oder `--tagx`)
  mitgeliefert. Jeder ausführbare Befehlspfad muss `--json` unterstützen sowie in
  `Capabilities.commandCatalog()` und [docs/cli-agents.md](docs/cli-agents.md)
  gepflegt sein.
- `App/` — SwiftUI-App; wird als SPM-Executable gebaut und per `build.sh` zu
  `TagExplosion.app` gebündelt (kein gepflegtes .xcodeproj; bewusst headless-baubar).

## Konventionen

- Kommentare/Doku Deutsch, Identifier Englisch, Daten ISO 8601.
- Pfade relativ, nie absolute Home-Pfade.
- `VERSION`-Datei ist Single Source of Truth (semver); bei jedem abgeschlossenen
  Schritt Bump + Commit. Die öffentlich ausgelieferten Versionen je Plattform
  stehen unter [Releases](https://github.com/DanielMuellerIR/tag_explosion/releases).
- **Keine echten Mediendateien committen** (Urheberrecht) — Test-Fixtures werden
  per `Tests/TagExplosionCoreTests/Fixtures/generate_fixtures.sh` (ffmpeg) erzeugt.
- Lizenz-Regel: Abhängigkeiten müssen MIT-kompatibel bleiben (TagLib nur dynamisch
  als Systembibliothek linken; mediainfo/exiftool nur als CLI aufrufen). KoSIT/veraPDF und private Java-
  Laufzeit bleiben getrennte Programme mit eigenen Lizenzen. Beide gepinnten
  Komponenten-/Quelleninventare müssen vor Auslieferung bestehen; beide
  versionsgleichen Quellen-ZIPs gehören zur Binärdistribution.
  KoSIT/Java/Regeln werden als getrenntes Paket gebündelt; Inventar, Original-
  Lizenzen und passende Quellen vor Auslieferung mit `validation_compliance.py`
  prüfen. Details: [docs/validation-licenses.md](docs/validation-licenses.md).

## Test

- `swift test` — Unit-/Roundtrip-/Integritätstests (Fixtures werden bei Bedarf
  generiert). Dieselben Tests laufen in `.github/workflows/tests.yml` auf macOS.
- App-Tests: `swift test` im Ordner `App/`.
- Linux: `Tests/Linux/engine_integration.py` prüft den echten Worker; GUI über
  Tauri Driver/WebKitWebDriver in Xvfb oder eigener virtueller KWin-Sitzung.
  Docker mit `--init` betreiben, damit Prozessabbruchtests keine Zombies messen.
- Cross-Check der Schreibergebnisse: `kid3-cli` (unter macOS im Bundle
  /Applications/kid3.app/Contents/MacOS/), `mediainfo`, `ffprobe`.
- Reale lokale Testdateien nur lesend bzw. auf Kopien bearbeiten; nie committen.

## Fallen / Agent-Hinweise

- mediainfo-JSON kann UTF-8 mit fremden ID3-Bytes mischen. `ExternalToolText`
  erhält gültige UTF-8-Sequenzen und bewertet je Textfeld MacRoman bzw.
  Windows-1252; JSON-Surrogate-Reste werden zusätzlich repariert.
- Cover können ohne MIME-Type vorliegen → aus Magic Bytes ableiten.
- **Dateisicherheit hat Vorrang.** Jeder Schreibweg läuft über
  `AtomicFileRewrite` (Kopie → prüfen → atomar ersetzen) und ruft vorher
  `TrashBackup.shared.backUp(url)` auf. TagLib `File::save()` schreibt in-place
  und darf deshalb nie direkt auf eine Originaldatei angewendet werden.
  Fallen und Begründungen: [knowledge/dateisicherheit-schreibwege.md](knowledge/dateisicherheit-schreibwege.md).
- App läuft ohne Sandbox (externe CLI-Tools). Distribution über zwei Skripte,
  die beide das Notary-Profil über `scripts/notary-profile.sh` klären
  (`NOTARY_PROFILE`, sonst clone-lokale `git config`, sonst Abfrage):
  `./install.sh` (notarisierter Build nach `/Applications`, erst nach
  bestandener Stapler-/Gatekeeper-/Signaturprüfung) und `./release.sh`
  (verteilbares DMG mit Hintergrundbild, headless `--no-finder-layout`).
  Darunter liegt `build.sh --release [--no-dmg]`.
- Auto-Update via Sparkle (exakt gepinnt, `App/Package.swift`): build.sh bündelt
  `Sparkle.framework` immer (rpath `@loader_path/../Frameworks` — ohne Framework
  startet die App nicht) und signiert Sparkles Helfer innen→außen, nie `--deep`.
  Release-Ablauf + Schlüssel: [docs/sparkle-release.md](docs/sparkle-release.md).
  Erste Sparkle-Version muss einmal manuell installiert werden (Bootstrap).
- Projekt-Erkenntnisse (TagLib-Fallen, Format-Quirks) gehören nach `knowledge/`
  (eine Datei pro Problem + Zeile in `knowledge/INDEX.md`).

- Linux-Updates: Downloadsignatur und internes Paketmanifest vor dem Wechsel
  prüfen; `TagExplosion.previous.AppImage` bewahrt die vorige Datei. GTK/WebKit
  kommen vom System; Engine-Bibliotheken ausschließlich unter `usr/lib/tagx`.
  `scripts/linux-package.py` verlangt Prüfer- und Bibliotheksquellen samt Notices.
  Ab 0.54.29 prüft die Linux-App das signierte Manifest unter `linux-stable`.
  Bis zur Migration setzt der ältere Updater ein vollständiges Linux-Release
  als GitHubs „Latest“ voraus. macOS nutzt unabhängig davon Sparkle.
  [Linux-Releaseablauf](docs/linux.md#linux-feed-veröffentlichen-und-altversionen-erreichen).

## Status

- In Entwicklung, siehe [docs/PLAN.md](docs/PLAN.md) Meilensteine.

## Verzeichnisstruktur

<!-- directory-structure: generated -->
- [docs/PLAN.md](docs/PLAN.md) — Architekturplan und Meilensteine
- [docs/ROADMAP.md](docs/ROADMAP.md) — offene Arbeitspakete mit Status
- [Sources/](Sources/) — CTagShim (C++), TagExplosionCore (Swift), tagx (CLI)
- [App/](App/) — SwiftUI-App-Quellen
- [Tests/](Tests/) — XCTest + Fixture-Generator
- [VERSION](VERSION) — semver, Quelle der Wahrheit
- [CHANGELOG.md](CHANGELOG.md) — Produktgeschichte ab 0.16.0
- [build.sh](build.sh) — baut CLI und App-Bundle
- [install.sh](install.sh) · [release.sh](release.sh) — notarisierte Installation, verteilbares DMG
- [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) — Lizenzen der Dritt-Komponenten
- [knowledge/](knowledge/INDEX.md) — Projekt-Wissensbasis (eine Datei pro Problem)
- [scripts/](scripts/) — GUI-Selbsttests, Icon- und Social-Preview-Generator
<!-- /directory-structure -->
