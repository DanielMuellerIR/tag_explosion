# Tag Explosion für Windows — Packaging, Updates, Signierung & Lizenz-Compliance

Stand: 2026-12-26 (Basis: [docs/validation-licenses.md](../validation-licenses.md), [docs/linux.md](../linux.md), [ADR 0001](decisions/0001-windows-port-baseline-e1-e8.md))

## 1. Installationslayout (Per-User-NSIS-Installer)

Kein Administratorrecht für Installation oder Updates erforderlich.

```text
%LOCALAPPDATA%\Programs\TagExplosion\
├── launcher.exe                 # Stabiler Einstiegspunkt (Startmenü, Dateizuordnung, Kontextmenü)
├── current.json                 # Zeigt atomar auf die aktive Version (+ Vorgängerversion für Rollback)
├── bin\
│   └── tagx.exe                 # Stabiler CLI-Launcher/Wrapper im Benutzer-PATH
└── versions\
    ├── <version>\
    │   ├── TagExplosion.exe     # Tauri-2-Desktop-App
    │   ├── tagx-engine.exe      # Swift-JSONL-Worker
    │   ├── tagx.exe             # Swift-CLI
    │   ├── *.dll                # Swift-x64-Runtime, TagLib (dynamisch!), QPDF, libcurl, liblzma
    │   ├── validators\
    │   │   ├── xrechnung\       # KoSIT + Regeln + private Windows-Temurin-21-JRE
    │   │   └── pdf\             # veraPDF + Profile (nutzt dieselbe private JRE)
    │   └── THIRD-PARTY-NOTICES.md
    └── <previous-version>\      # Bleibt für sofortigen Rollback erhalten
```

## 2. Explorer- & Systemintegration (v1)

- **„Öffnen mit“** für unterstützte Medien-, Dokument-, Playlist- und
  Rechnungsformate (Per-User `HKCU\Software\Classes`).
- **Drag-and-drop** auf Fenster und Desktop-/Taskleisten-Verknüpfung.
- **Optionales Kontextmenü** im Windows Explorer („Mit Tag Explosion öffnen“),
  rein unter `HKCU`, im Installer und in den Einstellungen abschaltbar.
- **CLI im PATH:** Optionales Eintragen von `%LOCALAPPDATA%\Programs\TagExplosion\bin`
  in den Benutzer-`PATH` (fremde `tagx`-Einträge bleiben unberührt).
- **Kein QuickLook in v1** ([ADR 0001](decisions/0001-windows-port-baseline-e1-e8.md)).

## 3. Update-Kanal, Signierung & Sicherheit

- **Update-Kanal:** Eigenes Release-Tag `windows-stable` mit signierter
  `windows-feed.json` (analog `linux-stable/linux-feed.json`, ohne „Latest“-Marker;
  verarbeitet durch `Desktop/core/src/update_feed.rs` mit `PlatformFeed::WindowsNsis`).
- **Kryptografische Prüfung:**
  - **Minisign** für `windows-feed.json` und Installer-Nutzlast (Bindung von
    Produkt `tag-explosion`, Architektur `x86_64`, Pakettyp `nsis`, Version,
    exakter GitHub-Release-URL, Größe und SHA-256). `verify-windows-distribution.py`
    prüft beide Ed25519/BLAKE2b-Signaturen kryptografisch gegen den in
    `Windows/tauri.conf.json` eingebetteten öffentlichen Schlüssel.
  - Die Windows-App prüft Updates ab 0.61.2. Für den manuellen Download
    fehlt eine Authenticode-Signatur. Windows kann einen unbekannten
    Herausgeber anzeigen.
- **Freigabe:** Der [manuelle Workflow](../../.github/workflows/windows-release.yml)
  baut ohne privaten Schlüssel. Prüfe den Commit und die Herkunft des
  GitHub-Actions-Artefakts. Es enthält den Installer, drei Quellen-ZIPs und
  das Bauprotokoll `windows-build.json`. Das Protokoll dient dem Abgleich
  innerhalb eines vertrauenswürdigen Builds.
  1. Entpacke die installierten Dateien aus dem NSIS-Paket in einen leeren
     Staging-Ordner und lege dort das Bauprotokoll als `.tagx-build.json` ab.
  2. Signiere lokal mit der Tauri-CLI über
     `python scripts/windows/package-windows.py --stage STAGE --output DIST --sign-existing-installer DIST/TagExplosion-VERSION-windows-x64-setup.exe`.
     Ersetze die Platzhalter durch die lokalen Pfade und die Versionsnummer.
     Das Skript prüft Paketinhalt, Quellen und alle vier SHA-256-Werte vor
     der Signierung und beide Signaturen danach.
  3. Veröffentliche Installer, drei Quellenarchive und `SHA256SUMS` unter
     `v<VERSION>` ohne „Latest“-Marker. Prüfe den heruntergeladenen Installer
     gegen den signierten Feed, bevor du `windows-feed.json` unter
     `windows-stable` bereitstellst. Prüfe danach beide öffentlichen Downloads erneut.
- **Update-Sicherheit:**
  - `DesktopService.swift` sperrt `prepareUpdate`/`beginUpdate` zwingend bei
    offenen ungespeicherten Entwürfen (`hasDirtyEntries`) und laufenden
    Dateioperationen — `Windows/src/updater.rs` prüft zusätzlich, dass kein
    weiteres Tag-Explosion-Fenster mit lokalen Stapel-Entwürfen geöffnet ist,
    und startet den stillen Installer (`/S /D=...` unquotiert als letztes Argument)
    erst nach erneuter `beginUpdate`-Freigabe.
  - Der Per-User-NSIS-Installer [`scripts/windows/installer.nsi`](../../scripts/windows/installer.nsi)
    weist fremde nicht-leere Zielverzeichnisse ab, entpackt die neue Version
    parallel unter `versions\<neu>\` und delegiert Aktivierung (`MoveFileExW`
    mit `MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH`), UTF-16-Registry-
    Integration (`HKCU\Environment\Path` / Kontextmenü ohne PowerShell-Quoting)
    und eigentumsgeprüfte Deinstallation direkt an `launcher.exe`. Bei stillen
    Updates bleibt eine abgewählte PATH-Integration unverändert.
  - `launcher.exe` (`Windows/src/bin/tagx-launcher.rs`) und `bin\tagx.exe`
    (`Windows/src/bin/tagx-cli-shim.rs`) prüfen beim Start die Zielversion
    (`TagExplosion.exe` + `tagx-engine.exe` bzw. `tagx.exe`) und schalten bei
    fehlenden Dateien oder eindeutigen Windows-Ladefehlern (`0xC0000135`,
    `0xC000007B`, `0xC000012F`, `0xC0000139`, `0xC0000142`) einmalig und
    atomar auf `previous` zurück (gewöhnliche CLI-Exit-Codes lösen keinen
    Rollback aus).
  - Ab 0.61.6 erzeugt der Paketbau in jedem Versionsordner ein SHA-256-Inventar
    (`.tagx-files.json`). Nach einer erfolgreichen Aktivierung bleiben die aktive
    Version und das unmittelbare Rückfallziel erhalten. Der Starter prüft ältere
    Pakete nur bei exklusivem Zugriff auf die Installation. Er entfernt sie
    ausschließlich bei vollständiger Übereinstimmung mit dem Inventar.
    Altinstallationen ohne Inventar, zusätzliche oder geänderte Dateien, belegte
    Pakete, Verknüpfungen und zusätzliche NTFS-Datenströme bleiben erhalten.
    Die nächste Installation versucht die Bereinigung erneut.

## 4. Lizenz- und Validator-Compliance (Bausperre)

Alle MIT- und Drittlizenz-Anforderungen gelten unter Windows ohne Aufweichung
und werden durch [`scripts/windows/verify-windows-distribution.py`](../../scripts/windows/verify-windows-distribution.py)
sowie [`scripts/windows/package-windows.py`](../../scripts/windows/package-windows.py)
als verbindliche Bausperre vor dem NSIS-Bau erzwungen:

1. **TagLib zwingend dynamisch (`tag.dll`):** Niemals statisch linken; einzige
   Schnittstelle bleibt `Sources/CTagShim/`. `verify-windows-distribution.py`
   liest die PE32+-Importtabelle von `tagx.exe` und `tagx-engine.exe` und
   bricht ab, falls `tag.dll` fehlt.
2. **Dynamische Bibliotheken vollständig erfassen:** Version, Herkunft,
   Original-Lizenzen und passende Quellen für `TagLib`, `QPDF`, `libcurl`,
   `liblzma`, `zlib`, `UTF8-CPP` und `Inter` sind in
   [`THIRD-PARTY-NOTICES.md`](../../THIRD-PARTY-NOTICES.md) unter
   `## Windows-Distribution` dokumentiert.
3. **Validatoren & private Windows-Temurin-21-JRE:**
   - Gleiche KoSIT- und veraPDF-Komponenteninventare wie auf macOS/Linux.
   - `.gitattributes` schützt sämtliche Dateien unter `licenses/**` und
     `scripts/resources/**` per `-text -whitespace` vor CRLF-Umwandlung,
     damit Baum-Hashes unter Windows, macOS und Linux byteidentisch sind.
   - `scripts/validation_compliance.py` und `scripts/pdf_validation_compliance.py`
     prüfen das Windows-x64-Temurin-21-JRE-Paket und alle Inventare ohne
     Aufweichung.
4. **Drei versionsgleiche Quellen-ZIPs:**
   - `TagExplosion-<version>-windows-native-sources.zip` (TagLib, UTF8-CPP, zlib, XZ Utils, libcurl + QPDF-Hinweise & Manifest)
   - `TagExplosion-<version>-windows-validation-sources.zip` (KoSIT, XRechnung-/Factur-X-Regeln, Temurin-/OpenJDK-Quellen)
   - `TagExplosion-<version>-windows-pdf-validation-sources.zip` (veraPDF-CLI & Profile)
   Fehlende Quellen, Notices oder fehlerhafte Prüfsummen blockieren den
   Paketbau vor der Signierung.
5. **Keine FFmpeg-Bündelung:** `verify-windows-distribution.py` prüft alle
   Dateinamen und PE-Importtabellen im Staging-Baum auf FFmpeg-Programme oder
   `avcodec`/`avformat`/`avutil`/`swresample`/`swscale`-DLLs. MediaInfo,
   ExifTool, ImageMagick, Chromaprint (`fpcalc`) und Calibre (`ebook-meta`)
   bleiben getrennte Benutzerprogramme (optionales WinGet-Installationsangebot
   in den Einstellungen).

## 5. P1-Referenz-Build, Manifest-Einbettung und gepinnte Windows-x64-Bibliotheken

Die folgende Tabelle dokumentiert die im P1-Go/No-Go-Spike verifizierten
Windows-x64-Komponenten (MSVC 14.44, Swift 6.4.4, alle nativen C/C++-Bibliotheken
dynamisch als DLL gelinkt):

| Komponente | Version | Quelle / Artefakt | Bindung | SHA-256 (Quelldatei / Archiv) |
|---|---|---|---|---|
| `zlib` | `1.4` | `zlib-1.4.tar.gz` (zlib.net) | dynamisch (`libz.dll`) | `02dd159783677a749c04adbdd02b55b8a2bcc7e054f51b76b549199a916ad584` |
| `utfcpp` | `5.0.1` | `utfcpp-5.0.1.tar.gz` (nemtrif/utfcpp) | Header-only (TagLib-Build) | `e9f2bf7fa5f6a0729cbdb9084658951a05016962c223924b956b1f0f1f607942` |
| `TagLib` | `2.3.2` | `taglib-2.3.2.tar.gz` (taglib.org) | **dynamisch** (`tag.dll`, `tag_c.dll`) | `3ca2d8afaa7f1cf7f6ed10e511ebc368bfacd6dcaa3dbfa690b89e502e8963dc` |
| `XZ Utils` | `5.8.5` | `xz-5.8.5.tar.gz` (tukaani.org / GitHub) | dynamisch (`liblzma.dll`) | `7393bd41ebac79c9817547f27b599a55db5574978f5902453f5a9e6665fec789` |
| `libcurl` | `8.24.0` | `curl-8.24.0.tar.gz` (curl.se, Schannel-TLS) | dynamisch (`libcurl.dll`, `libcurl_imp.lib`) | `879678355aba249bff88332d297dae28c606dbd435720faa52d166c2abf15ef4` |
| `QPDF` | `12.4.4` | `qpdf-12.4.4-msvc64.zip` (qpdf/qpdf) | dynamisch (`qpdf30.dll`, `qpdf_static.lib` entfernt) | `1923ff288877af3ed67dcf3cfa2ef17eebb7e7b230f6775beeb2aa85dbd6cdad` |
| Temurin JRE 21 | `21.0.12.1+1` | `OpenJDK21U-jre_x64_windows_hotspot_21.0.12.1_1.zip` | private Laufzeit | `d35f31e712f0fcf6ac5a093edc90204fbff22f720ba3950bd09d331d5e621636` |
| KoSIT Validator | `1.6.3` | `validator-1.6.3-standalone.jar` (ohne Jansi-Natives/`ui/`) | getrenntes Java-Tool | `799e64befca97d4080e03608c80b85dd5a5ecc5f4ae4f35d1116ec2855b9a7c9` |
| XRechnung-Regeln | `3.0.2` (`2026-08-31`) | `xrechnung-3.0.2-validator-configuration-2026-08-31.zip` | getrenntes Regelpaket | `2530cd107c414511c5d0462ec10f886910395abfca820db82e83d70bf01221a8` |

### Reproduzierbarer P1-Build und verpflichtende Manifest-Einbettung

1. **Kompilieren (`x86_64`, Release):**
   Auf Windows-x64- und ARM64-Build-Umgebungen mit Swift 6.x wird explizit
   `--build-system native --triple x86_64-unknown-windows-msvc` verwendet,
   damit zuverlässig `PE=0x8664` erzeugt wird (`<DEPS>` = Installationspräfix
   der oben genannten Bibliotheken mit `include\` und `lib\`, inkl. Alias
   `zlib.lib`/`z.lib` auf `libz.lib`):

   ```powershell
   python -X utf8 scripts/windows/build-swift.py --deps $deps --config release --jobs 4
   ```

   Für GUI, Launcher und CLI-Starter folgt `python -X utf8 scripts/windows/build-host.py`.
   Das Host-Skript aktiviert mit `tauri/custom-protocol` den Produktionsmodus.
   Der Entwicklungskontext enthält sonst den absoluten Konfigurationspfad.
   Beide Release-Skripte ersetzen lokale Pfade beim Kompilieren. Die Paketprüfung
   prüft alle EXE- und DLL-Dateien auf Pfade zum lokalen Benutzerverzeichnis
   und zum Quellbaum. Für die fünf eigenen Programme beanstandet sie zusätzlich
   Benutzerpfade anderer Build-Rechner. Prüfe vor Auslieferung auch das
   entpackte Paket auf weitere lokale Angaben.

   Das Swift-Skript baut `tagx` und `tagx-engine` in zwei Aufrufen. Ein einzelner
   Aufruf mit zwei `--product`-Optionen kann eine alte CLI zurücklassen.
   Vor dem Paketbau müssen beide Programme die aktuellen Prüfsummen der
   Validatorinventare enthalten.

2. **Manifest einbetten (zwingend für Unicode-ZIP-Pfade):**
   `ZIPFoundation 0.9.21` öffnet Dateien intern noch über CRT `fopen`. Ohne
   UTF-8-Codepage-Manifest schlagen Nicht-ASCII-Pfade unter Windows fehl.
   Jedes erzeugte Windows-Executable (`tagx.exe`, `tagx-engine.exe` und ab P5
   die Desktop-Binaries) **muss** daher [scripts/windows/tagx.manifest](../../scripts/windows/tagx.manifest)
   (`activeCodePage=UTF-8`, `longPathAware=true`) einbetten:

   ```powershell
   mt.exe -nologo -manifest scripts\windows\tagx.manifest -outputresource:tagx.exe;#1
   mt.exe -nologo -manifest scripts\windows\tagx.manifest -outputresource:tagx-engine.exe;#1
   ```

   Die Automatisierung dieses Build- und Manifest-Schritts als festes
   Windows-Build-/CI-Skript ist Teil von P4/P8.
