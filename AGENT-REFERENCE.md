# Technische Hinweise nach Aufgabe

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

## macOS-Paket und Updates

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

## Linux-Paket und Updates

- Linux-Updates: Downloadsignatur und internes Paketmanifest vor dem Wechsel
  prüfen; `TagExplosion.previous.AppImage` bewahrt die vorige Datei. GTK/WebKit
  kommen vom System; Engine-Bibliotheken ausschließlich unter `usr/lib/tagx`.
  `scripts/linux-package.py` verlangt Prüfer- und Bibliotheksquellen samt Notices.
  Ab 0.54.29 prüft die Linux-App das signierte Manifest unter `linux-stable`.
  Bis zur Migration setzt der ältere Updater ein vollständiges Linux-Release
  als GitHubs „Latest“ voraus. macOS nutzt unabhängig davon Sparkle.
  [Linux-Releaseablauf](docs/linux.md#linux-feed-veröffentlichen-und-altversionen-erreichen).
