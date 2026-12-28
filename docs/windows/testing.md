# Tag Explosion für Windows — Test- und Abnahmestrategie

Stand: 2026-12-26

## 1. Testumgebungen & Rollen

| Umgebung | Rolle | Pflichtprüfungen |
|---|---|---|
| **GitHub Actions (`windows-*` x64)** | Verbindliche Wahrheit für native x64-Builds | Swift-Core- & CLI-Build, komplette XCTest-Suite, `tagx-engine.exe` IPC-Tests, Validator-Compliance, Lizenz-/Quellencheck |
| **Windows 11 ARM64 (Prism-Emulation)** | Lokaler Prüfstand für x64-Ausführung & UI | P1-Spike, Dateisicherheit auf lokalem NTFS & exFAT-Image, WebView2-/DWM-Tests, UIA-/Tastaturtests, DPI-Screenshots (`100 %` & `150 %`), Prism-Abnahme |
| **Sauberes Windows-x64-System (ohne Dev-Toolchain)** | Endabnahme (KoSIT-Probe und Installation) | Start ohne Swift-/MSVC-/Rust-Toolchain, Installer, PATH, Explorer-Integration, Update & Rollback, KoSIT/veraPDF |
| **macOS & Linux CI** | Regressionsschutz | Bestehende `tests.yml`-Jobs (`test`, `test-linux`, `linux-gui`) bleiben nach jeder Phase grün |

## 2. Pflicht-Testklassen nach Phase

- **P1 (Spike):**
  - Swift 6.x Windows x64 Release-Build + gebündelte DLLs (`tag.dll`, QPDF, `libcurl`, `liblzma`, Swift Runtime)
  - Unicode-Dateipfade (Umlaute, Akzente, Emojis/CJK) beim Lesen und Schreiben über `CTagShim`
  - `ZIPFoundation` + `FoundationXML` Stresstest (EPUB, OOXML, ODF, CBZ, große/verschachtelte Einträge)
  - Pipe-IPC-Test (`_O_BINARY`: `\n` bleibt `0x0A`, kein `\r\n`-Umschreiben, Binärdaten/Base64 bis Limit)
  - `tagx.exe` Smoke-Test (`--version`, `capabilities --json`, `show`, `set`)
  - 1 echter KoSIT-Validierungslauf mit privater Windows-Temurin-21-JRE ohne Dev-Toolchain im `PATH`
  - WebView2-DWM-Titelzeilen-Prototyp + A/B-Screenshots `Inter` vs. `Segoe UI Variable` (`100 %` / `150 %` DPI, Light / Dark)
- **P2 (Dateisicherheit):**
  - Tests ausschließlich auf lokalem Windows-Dateisystem (NTFS und echtes exFAT-Testvolume/VHD, niemals auf umgeleiteten Host-Ordnern)
  - `AtomicFileRewrite` (Ersetzen, Neuanlage ohne Hardlinks auf exFAT, `FlushFileBuffers`, Sharing Violation durch offenen Reader/Writer)
  - `FileStamp` (Stale-Erkennung auf NTFS & exFAT)
  - `LocalFile` (simulierte `FILE_ATTRIBUTE_OFFLINE` / `RECALL`-Attribute ohne Hydratisierung)
  - Sitzungssicherungsspeicher (Aufräumen bei regulärem Ende, Erhalt bei simuliertem Absturz, CLI-Erhalt)
  - `FileRenamer` (NTFS-Case-only, reservierte Namen `CON`/`NUL`, Langpfade `> 260` Zeichen, Sidecars)
- **P3–P4 (Werkzeuge & voller Core):**
  - `ExternalToolRunner` (Job Object beendet Kindprozessbaum bei Timeout/Abbruch, `CREATE_NO_WINDOW`, Quoting, Unicode-Pfade für `mediainfo`, `exiftool`, `ebook-meta`, `ffmpeg`, `fpcalc`, `java`)
  - `CLookupHTTP` (TLS via Schannel, Proxy, Timeout, Abbruch)
  - `CoverTools` (WIC + `magick.exe`)
  - Vollständige Core- und CLI-Testsuite grün
- **P5–P7 (Engine & GUI):**
  - Windows-IPC-Integrationssuite (`Tests/Linux/engine_integration.py` erweitert bzw. geteilt)
  - UIA-/Tastatur-Automatisierungstests (Fokus, Shortcuts `Ctrl+O`/`Ctrl+S`/`Alt`-Menü, Konfliktdialoge)
  - Zweistufige Screenshot-Prüfung: macOS↔Windows Design-Abgleich + Windows↔Windows Pixelregression bei `100 %` und `150 %` DPI (Light & Dark)
- **P8–P9 (Paketierung und Auslieferung):**
  - Update-Test mit offenen ungespeicherten Entwürfen (muss blockieren!)
  - Signaturprüfung (falscher Schlüssel / manipulierte Version wird abgewiesen) + Rollback auf Vorversion
  - Compliance-Bausperre (3 Quellen-ZIPs, Baum-Hashes, `THIRD-PARTY-NOTICES.md`, keine FFmpeg-Bündelung)

<a id="paketpruefung"></a>
## Paketprüfung

Die Pakettests verwenden synthetische Windows-Programme und Testschlüssel.
Die zweite Prüfung benötigt den vollständigen Paketbaum und alle drei
Quellenarchive derselben Version. Sie prüft die tatsächlichen PE-Importe,
Manifeste, Lizenzdateien und Validatoren.

```powershell
python -X utf8 Tests/Windows/packaging_tests.py
python -X utf8 scripts/windows/verify-windows-distribution.py --stage $stage --artifacts $dist
```

Die Installationsprüfung läuft in einem separaten Windows-Testkonto.
Vor und nach dem Test den Wert und den Typ des Benutzer-PATH vergleichen.

| Fall | Eingriff | Erwartetes Ergebnis |
|---|---|---|
| A | Belegter Zielordner mit fremder `current.json` | Abbruch ohne Überschreiben |
| B | Neuinstallation in einen Ordner mit Apostroph und Umlauten | CLI über `bin\tagx.exe`, lokale KoSIT-Prüfung mit reinem Windows-PATH |
| C | Benutzer-PATH abwählen, stilles Update mit `/S` | Kein neuer PATH-Eintrag, vorherige Version bleibt verfügbar |
| D | Dieselbe Testversion erneut installieren | `previous` bleibt erhalten |
| E | `tag.dll` der Testversion entfernen, CLI starten | Ladefehler `0xC0000135`, automatische Rückkehr zur funktionsfähigen Version |
| F | Eigene Testdateien im Stamm, in `bin` und in einem fremden Versionsordner anlegen, deinstallieren | Die Testdateien bleiben erhalten, die Programmversionen werden entfernt |

Für C bis E dient eine zweite Versionsnummer mit denselben Programmen und
ohne erneute Kopie der Validatoren als Testpaket. Damit lässt sich der
Versionswechsel prüfen. Die Signierung und der Download über den öffentlichen
Kanal benötigen eine eigene Abnahme.

### Ergebnis für den Testbau 0.61.2

Am 2026-12-26 bestanden alle sechs Fälle mit NSIS 3.11 unter Windows 11
ARM64 mit x64-Emulation. Die absichtlich unvollständige XRechnung ergab
einen KoSIT-Prüfbericht mit fachlichen Fehlern. Das ist der erwartete
Ausgang für diese Eingabe. Alle 1.144 Dateien aus dem Paketbaum stimmten
nach Installation bytegenau mit den Vorlagen überein. Das zusätzlich von
NSIS erzeugte Deinstallationsprogramm gehört nicht zu diesem x64-Paketbaum.

Die Prüfung der drei Quellenarchive umfasste fünf gepinnte native
Quellarchive, 17 Java-Artefakte mit 4.954 Klassen und 64 Quellarchiven
für KoSIT sowie 26 Java-Artefakte mit 6.824 Klassen und 70 Quellartefakten
für veraPDF. Die [Pakettests](../../Tests/Windows/packaging_tests.py)
prüfen unter anderem eine veraltete CLI bei aktueller Engine, fehlende
Lizenzen, ausgetauschte Installer und manipulierte Signaturen.

Zusatzprüfung am installierten Paket: Die Einträge für „Öffnen mit“ und
das optionale Kontextmenü verwiesen auf den Launcher. Bei gesperrter
`tag.dll` endete die Deinstallation mit Code 2. Uninstaller, Launcher und
Registrierung blieben verfügbar. Nach Freigabe der DLL gelang der zweite
Versuch mit Code 0. Der Benutzer-PATH einschließlich Registry-Typ blieb
nach dem Test unverändert.

Am 2026-12-27 deckte ein zusätzlicher Startversuch eine Lücke auf. Trotz
Fehlercode und erhaltener Registrierung fehlte nach einer gesperrten DLL
die CLI. Seit 0.61.7 prüft die Deinstallation alle eigenen Paketdateien
und Unterordner vorab. Nach dem Abbruch müssen GUI, Engine und CLI
weiterhin vorhanden sein. Nach Freigabe der Sperre muss der nächste
Versuch auch den Launcher entfernen.

Der Nachtest unter Windows 11 ARM64 verwendete drei lokale NSIS-Testpakete
mit der Nutzlast aus 0.61.3 und unterschiedlichen Versionsmarkern. Er
umfasste den Wechsel A → B → C, das Entfernen von A, einen erneuten
Installationsversuch derselben Version und den Rückfall auf B ohne
`tag.dll` in C. Nach einer Sperre der Engine und einer Sperre der DLL
startete die CLI jeweils erneut. Die abschließende Deinstallation erhielt
die fremden Dateien im Stammordner, in `bin` und in einem unmarkierten
Versionsordner. Die Prüfung deckt den Installationsablauf ab. Die Prüfung
des vollständigen Release-Artefakts bleibt Teil der Freigabe.

## Abnahme unter Windows 11

Am 2026-12-26 startete der installierte Launcher unter Windows 11 ARM64
über Prism. Der Sichttest zeigte die deutsche Startansicht mit sieben
Formatgruppen. UI Automation erfasste 45 Elemente einschließlich der
Schaltflächen zum Öffnen und Speichern und der Fenstersteuerung.

Auf nativem Windows 11 x64 lief die entpackte Nutzlast desselben Installers
in einem separaten NTFS-Verzeichnis. Der Prozess-PATH enthielt nur
`System32` und das Windows-Verzeichnis. Der Test änderte weder die
Benutzerinstallation noch den Benutzer-PATH.

- `tagx capabilities --json` meldete Windows x86_64, Version 0.61.2
  und beide lokalen Validatorpakete.
- Eine MP3-Datei mit Umlauten, japanischen Schriftzeichen und Emoji ließ
  sich lesen und ändern. Die Sicherung und die wiederhergestellte Datei
  hatten denselben SHA-256-Wert wie das Original.
- `validate-xrechnung` prüfte mit KoSIT 1.6.3 eine gültige UBL- und eine
  gültige CII-Rechnung. Beide bestanden. Eine UBL-Rechnung ohne
  Käuferreferenz wurde wie erwartet beanstandet.
- `validate-invoice` bestätigte bei einer Factur-X-Rechnung sowohl PDF/A-3b
  als auch die Einbettung des XML mit veraPDF 1.30.3. Bei der Gegenprobe
  ohne das erforderliche Erweiterungsschema scheiterten beide Prüfungen.
  Die synthetischen Testdateien prüfen die Struktur. Sie belegen keine
  inhaltliche Übereinstimmung von Sichtteil und XML.
- Mit installiertem Calibre 9.21 las `tagx ebook show` ein AZW3 mit
  Umlauten und japanischen Schriftzeichen im Pfad. Nach `tagx ebook set`
  enthielt der Titel den neuen Unicode-Text. Das Erscheinungsdatum ließ
  sich setzen und wieder löschen. Der direkte Aufruf von `ebook-meta.exe`
  bestätigte, dass das alte Datum entfernt war. Titel und Autor blieben
  erhalten. Unter Windows beendet CRLF jede Ausgabezeile.
  Ein Regressionstest sichert die getrennten Felder,
  Leerzeilen im Klappentext und die Erkennung der Cover-Meldung ab.
- Die [Engine-Integration](../../Tests/Windows/engine_integration.py)
  bestand mit dem ausgelieferten Worker. Sie prüft unter anderem die
  Sperre bei Entwürfen, Konflikte beim Speichern, WIC, Sitzungsbereinigung
  und den Erhalt der Sicherung nach einem simulierten Absturz.
- Eine fehlende DLL führte von der simulierten Folgeversion zurück auf
  0.61.2. Der reguläre CLI-Fehlercode 64 blieb unverändert und löste
  keinen Rollback aus.

Im installierten Paket unter Windows 11 ARM64 öffnete das Ziehen einer
MP3 aus dem Explorer den Audioeditor mit dem erwarteten Titel. Die
Sichtprüfung und UI Automation bestätigten den Wechsel aus der Startansicht.
Die Datei blieb durch das Öffnen unverändert.

Für die Abnahme des Updatekanals aus 0.61.2 nach Updates suchen, das
angebotene Update installieren und über das Startmenü neu starten.
App, CLI, vorherige Version in `current.json` und die erneute Updatesuche prüfen.
