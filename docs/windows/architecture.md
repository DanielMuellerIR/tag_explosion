# Tag Explosion für Windows — Architektur

Stand: 2026-12-26 (Basis: Tag Explosion v0.61.2)

## 1. Gesamtziel und Architekturvertrag

Tag Explosion für Windows verwendet denselben portablen Swift-Kern wie macOS und
Linux sowie denselben Rust-/Tauri-2-Desktop-Ansatz wie Linux:

- **Gemeinsamer Swift-Kern:** `TagExplosionCore`, `EInvoiceCore`,
  `TagExplosionApplication`, `tagx.exe` (CLI) und `tagx-engine.exe`
  (Desktop-Worker).
- **Gemeinsamer Desktop-Client:** Rust + Tauri 2 (WebView2 unter Windows,
  WebKitGTK unter Linux) kommuniziert über das bestehende begrenzte
  JSONL-Protokoll (`stdin`/`stdout`, `_O_BINARY` unter Windows, maximale
  Nachrichtengröße 24 MiB, höchstens 64 offene Anfragen gleichzeitig, kein
  blindes Wiederholen bei unbekanntem Speicherausgang).
- **Schrittweise Herauslösung statt Komplettumbau:** `Linux/` bleibt während
  der Portierung stabil; bestehende Linux-CI und Linux-Releases bleiben
  durchgängig grün. Plattformneutrale Teile wandern schrittweise nach
  `Desktop/`. Eine sichtbare optische Umstellung von Linux erfolgt erst nach
  gesonderter Freigabe ([ADR 0001](decisions/0001-windows-port-baseline-e1-e8.md)).

## 2. Komponentenübersicht unter Windows

| Komponente | Rolle unter Windows | Besonderheiten |
|---|---|---|
| `CTagShim` (C++17) | Einziger Berührungspunkt zu TagLib | Dynamisch gelinkte `tag.dll` (MIT-Kompatibilität); UTF-16-Pfadübergabe (`wchar_t*`) für Lesen und Schreiben |
| `CPDFShim` / `CQPDF` (C++17) | PDF-Objektadapter für `EInvoiceCore` | Dynamisch gelinkte QPDF-DLL; ersetzt CoreGraphics wie unter Linux |
| `CLookupHTTP` (C) | Online-Lookup-HTTP-Schicht | Dynamisch gelinkte `libcurl` mit Windows-Schannel; LLP64-feste `int64_t`-Typen; `INIT_ONCE` statt `pthread_once` |
| `CXZShim` (C) | TAR+XZ-Dekodierung für Inspektor | Dynamisch gelinkte `liblzma`-DLL |
| `CWin32Shim` (C, ab P2) | Schlanker Win32-Dateisicherheits- und Prozess-Shim | `ReplaceFileW`, `MoveFileExW`, `FlushFileBuffers`, Dateiattribute (`FILE_ATTRIBUTE_OFFLINE`/`RECALL_*`), `CreateProcessW` + Job Objects |
| `TagxVersionPlugin` | Einbetten von `VERSION` in `tagx.exe` | Plattformneutral ohne `/bin/sh` |
| `TagExplosionCore` | Medienformate, Schreibwege, Werkzeuge, Validatoren | NTFS + exFAT ohne Hardlink-Zwang; Sitzungssicherungen unter `%LOCALAPPDATA%\TagExplosion\Backups\<session-id>\`; WIC + `magick.exe` für Cover |
| `TagExplosionApplication` | Gemeinsames `AppModel`, `FileEntry`, `DesktopService` | Update- und Shutdown-Sperre prüft offene ungespeicherte Entwürfe (`hasDirtyEntries`); `shutdown` bereinigt E1-Sitzungssicherungen bei regulärem Ende |
| `tagx-engine.exe` | Begrenzter JSONL-Worker | Binärmodus (`_O_BINARY`) für Pipes, `TagxVersionPlugin`-Version, erweitertes abwärtskompatibles `hello` (`platform`, `architecture`, `version`, `sessionBackup`), `shutdown` |
| `tagx.exe` | Vollständige CLI inkl. `capabilities --json` | Mitgeliefert im Paket (`bin\tagx.exe`) |
| `Desktop/core` (`tag-explosion-desktop-core`) | Gemeinsame Rust-Kernbibliothek für `Linux/` und `Windows/` | `engine` (inkl. Win32 Job Object `KILL_ON_JOB_CLOSE`, typisierte `EngineCallError`-Klassen, `CREATE_NO_WINDOW`), `credentials`, `localization` (inkl. `GetUserDefaultUILanguage`), `file_args`, `update_feed` (Minisign `LinuxAppImage` + `WindowsNsis`) |
| `Windows/` (Tauri-2-Desktop-Host) | Fenster, `WindowLifecycle`, DWM-Titelzeile, Windows Credential Manager, Single Instance, Dateidialoge, Updater | WebView2, eingebettetes `app.manifest` (`PerMonitorV2`, `UTF-8`, `longPathAware`), vereinheitlichte Toolbar + native Windows-Caption-Buttons rechts, Menüleiste standardmäßig verborgen (`Alt` + kompaktes Menü) |

## 3. Zielplattformen

- **Primäres v1-Ziel:** Windows 11 `x86_64`, einschließlich geprüfter
  Ausführung unter Windows 11 ARM64 via Prism-Emulation.
- **Folge-Meilenstein:** Natives Windows `arm64`.

## 4. Bewusste Abgrenzungen in v1

- **Kein QuickLook-Ersatz in v1:** Kein Explorer-Preview-Handler, kein globaler
  Leertastenhelfer, keine Portierung von `App/Sources/TagExplosionPreviewSupport/`.
  Details in [ADR 0001](decisions/0001-windows-port-baseline-e1-e8.md).
- **Netzlaufwerke (SMB/UNC):** Als begrenzt dokumentiert; volle v1-Garantie
  gilt für lokales NTFS und exFAT.

## 5. Weiterführende Verträge

- [Paritätsmatrix](parity-matrix.md)
- [Dateisicherheitsvertrag (NTFS & exFAT)](filesystem-contract.md)
- [Visuelle Referenz](visual-reference.md)
- [Packaging, Updates & Compliance](packaging.md)
- [Teststrategie](testing.md)
- [Entscheidungen (ADR)](decisions/README.md)
