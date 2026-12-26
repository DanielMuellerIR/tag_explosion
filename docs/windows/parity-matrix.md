# Tag Explosion für Windows — Funktions- und Format-Paritätsmatrix

Stand: 2026-12-26 (Basis: Tag Explosion v0.61.2)

Jede Fachfunktion, Medienart, CLI-Befehlsgruppe und GUI-Ansicht führt eine
eigene Zeile. Eine Zeile wechselt erst dann auf `erledigt`, wenn ein
tatsächlicher Windows-Nachweis (Testlauf, Screenshot oder Integrationslauf)
verlinkt ist.

Statuswerte: `offen` · `spike` · `in Arbeit` · `erledigt` · `nicht in v1`

Die [Abnahme](testing.md#abnahme-unter-windows-11) trennt den
Installationstest unter Prism vom Test der entpackten Nutzlast auf nativem
Windows x64. Der [Installer für 0.61.2](../windows.md) ist unsigniert.

## 1. Medienformate & Lese-/Schreibwege

| Bereich | Funktion / Format | macOS v0.61.2 | Windows-Ziel (v1) | Status | Nachweis / Test |
|---|---|---|---|---|---|
| Audio (TagLib) | MP3 / MP2 (ID3v1, ID3v2.3/v2.4, APE, Cover, USLT/SYLT, Kapitel) | Lesen & Schreiben | Lesen & Schreiben via dynamische `tag.dll` + UTF-16 | erledigt | P3/P4: Windows-x64-Testsuite (763/763) + nativer x86_64-Windows-11-Lauf ohne Dev-Toolchain (`Lied_Äöüß_日本語_🎵.mp3`, Backup/Restore, `tag.dll` in PE-Importtabelle) |
| Audio (TagLib) | MP4 / M4A / M4B / M4R (MP4-Atome, Cover, Kapitel, Lyrics, Podcast) | Lesen & Schreiben | Lesen & Schreiben via dynamische `tag.dll` | erledigt | P3/P4: Core-/CLI-Roundtrip-Tests (Kapitel, Cover, Podcast, Lyrics) auf Windows x64 grün |
| Audio (TagLib) | FLAC / OGG / OGA / Opus / Speex (Vorbis Comments, Cover) | Lesen & Schreiben | Lesen & Schreiben via dynamische `tag.dll` | erledigt | P3/P4: Core-/CLI-Roundtrip-Tests (Vorbis Comments, LRC-Sidecar, Cover) auf Windows x64 grün |
| Audio (TagLib) | WAV / AIFF / AIF / AIFC (ID3v2, RIFF INFO) | Lesen & Schreiben | Lesen & Schreiben via dynamische `tag.dll` | erledigt | P3/P4: Format- und TagLib-Roundtrip-Tests auf Windows x64 grün |
| Audio (TagLib) | WavPack / APE / MPC / TTA / DSF / DFF / WMA / ASF / MKA | Lesen & Schreiben | Lesen & Schreiben via dynamische `tag.dll` | erledigt | P3/P4: TagLib-Formattests auf Windows x64 grün |
| Audio (Tracker) | MOD / S3M / XM / IT (nur `TITLE`, `COMMENT`, `TRACKERNAME`, kein Cover) | Lesen & Schreiben (eingeschränkt) | Gleiche Schlüsselbegrenzung | erledigt | P3/P4: Tracker-Schreibschutz- und Schlüsseltests auf Windows x64 grün |
| Audio/Video (Anzeige) | AU / OGV / AVI / MOV / Roh-AAC (nur Anzeige + MediaInfo) | Schreibgeschützt | Schreibgeschützt | erledigt | P3/P4: `MediaInfo.exe`-Unicode-Lauf (Prism + natives Windows 11 x64) + Core-Tests grün |
| Video (TagLib) | MP4 / M4V / 3GP / 3G2 / MKV / WebM | Lesen & Schreiben (kein Cover in MKV/WebM) | Gleiche Regeln via `tag.dll` | erledigt | P3/P4: Format- und Cover-Sperrtests auf Windows x64 grün |
| Bilder (ExifTool) | JPG / PNG / HEIC / HEIF / TIFF / WebP / DNG / GIF / AVIF / JXL / PSD | EXIF/IPTC/XMP (MWG) via `exiftool` | Gleicher Weg via `exiftool` (Unicode-Pfade geprüft) | erledigt | P3/P4: UTF-8-Argfile (`-@`), `-config` auf CLI, mehrzeilige Werte (`-TAG<=`), Unicode-Roundtrip (`Bild_Äöüß_日本語_🎵.jpg`) & `tagx exif`-Suite auf Windows x64 grün |
| Bilder (Sidecar-Pflicht) | Kamera-RAW (`cr2`, `cr3`, `nef`, `arw`, `raf`, `orf`, `rw2`, `pef`), `bmp`, `svg`, einzelne `.xmp` | Immer in `<name>.xmp` | Immer in `<name>.xmp` (NTFS + exFAT) | erledigt | P3/P4: `ExifCommandTests` & `FileIntegrityTests` (Sidecar-Umleitung, `rename` mit XMP-Sidecar) auf Windows x64 grün |
| E-Books (nativ) | EPUB (OPF, Cover, ZIPFoundation) | Lesen & Schreiben | Lesen & Schreiben via `ZIPFoundation` + `FoundationXML` | erledigt | P3/P4: Komplette `EbookTool`-EPUB-2/3- & Cover-Suite auf Windows x64 grün |
| E-Books (ExifTool) | PDF (Info/XMP + eingebettete E-Rechnung) | Lesen & Schreiben | Lesen & Schreiben (`exiftool` + QPDF für E-Rechnung) | erledigt | P3/P4: `EbookTool`-PDF-Roundtrip mit `exiftool.exe` + Hybrid-PDF-Extraktion via `qpdf30.dll` auf Windows x64 grün |
| E-Books (Calibre) | MOBI / AZW3 / FB2 via optionales `ebook-meta` | Optional bei installiertem Calibre | Optional bei installiertem Calibre (`ebook-meta.exe`) | erledigt | Calibre 9.21 las und schrieb ein AZW3 mit Umlauten und japanischen Zeichen. Ein Regressionstest prüft Feldgrenzen und mehrzeilige Beschreibungen bei CRLF und LF. |
| Dokumente (nativ) | OOXML (`docx`, `xlsx`, `pptx` — `core.xml`) | Lesen & Schreiben | Lesen & Schreiben nativ | erledigt | P3/P4: `DocumentToolTests` auf Windows x64 grün |
| Dokumente (nativ) | OpenDocument (`odt`, `ods`, `odp` — `meta.xml`) | Lesen & Schreiben | Lesen & Schreiben nativ | erledigt | P3/P4: `DocumentToolTests` auf Windows x64 grün |
| Dokumente (nativ) | Comic-Archive (`cbz` — `ComicInfo.xml`) | Lesen & Schreiben | Lesen & Schreiben nativ | erledigt | P3/P4: `DocumentToolTests` auf Windows x64 grün |
| Dokumente (nativ) | Markdown mit YAML-Frontmatter (`md`, `markdown`) | Lesen & Schreiben | Lesen & Schreiben nativ | erledigt | P3/P4: `DocumentToolTests` auf Windows x64 grün |
| Sidecars | Kodi/Jellyfin `.nfo` (eigenständig & neben Video) | Lesen & Schreiben | Lesen & Schreiben | erledigt | P3/P4: `SidecarTests` inkl. `windows-1252`-Roundtrip & `tagx nfo`-CLI-Suite auf Windows x64 grün |
| Sidecars | Untertitel `.srt` / `.vtt` (Anzeige, WebVTT-Kopf, Zeitversatz) | Lesen, Header, Shift | Gleiche Funktionen | erledigt | P3/P4: `SidecarTests` & `tagx subtitle`-CLI-Suite auf Windows x64 grün |
| Playlists | Cue-Sheet (`.cue`), M3U / M3U8, PLS, XSPF | Lesen, Beschriftung, Export, `cue apply` | Gleiche Funktionen inkl. Windows-Pfadnormalisierung | erledigt | P3/P4: `PlaylistTests` & `tagx playlist/cue`-CLI-Suite inkl. Laufwerks-/UNC- & Cross-Volume-Regeln auf Windows x64 grün |
| E-Rechnungen (Anzeige) | ZUGFeRD / Factur-X / XRechnung / Peppol / Order-X (CII + UBL, XML & PDF) | Nur Anzeige mit EN-16931-Feldnamen | Nur Anzeige via `EInvoiceCore` + QPDF-DLL | erledigt | P3/P4: `EInvoiceCore`- & `tagx invoice`-Suite + `qpdf30.dll` auf Windows x64 grün |
| E-Rechnungen (Validierung) | Lokale XSD-/Schematron-/PDF/A-3-Prüfung via KoSIT + veraPDF | Gebündelte Temurin-21-JRE | Gebündelte Windows-Temurin-21-JRE + Compliance-Prüfung | erledigt | P3/P4: Cold-Cache-Compliance (`validation_compliance.py` `passed`, 17 Java-Artefakte, 64 Quellenarchive) + echter `tagx.exe validate-xrechnung`-Lauf auf `Rechnung_Äöüß_日本語.xml` (Prism + natives Windows 11 x64 ohne Dev-Toolchain, ignoriert System-Java 8) |
| Inspektor (nur Anzeige) | Inhaltsbasierter Inspektor (ZIP, TAR/XZ, 4DWP `.4wp`/XHTML, BAM `.bamdoc`, `.wwwoerter`, unbekannte Dateien) | Read-only-Inspektion + 4DWP/BAM-Seitenvorschau | Identischer Inspektor + Seitenvorschau über Engine | erledigt | P3/P4: `BuiltinInspector`, `FourDWritePro*`, `BamDocument*`, `WwwWoerter*` & `tagx inspect`-Suite auf Windows x64 grün |

## 2. Dateisicherheit, Werkzeuge & Systemintegration

| Bereich | Funktion | macOS v0.61.2 | Windows-Ziel (v1) | Status | Nachweis / Test |
|---|---|---|---|---|---|
| Dateisicherheit | Atomarer Austausch (`AtomicFileRewrite`) | Geschwisterkopie + fsync + `rename` | Geschwisterkopie + `FlushFileBuffers` + `ReplaceFileW`/`MoveFileExW` (NTFS & exFAT) | erledigt | P2: `CWin32Shim` (`ReplaceFileW` + exFAT-Fallback + Sharing-Violation-Backoff transient & persistent + exklusives `MoveFileExW`), verifiziert auf lokalem NTFS & exFAT-VHDX |
| Dateisicherheit | Stale-Check & Dateiidentität (`FileStamp`) | Device + Inode + Größe + mtime | Volume Serial + File Index (NTFS) / pragmatischer Datei-Stempel auf exFAT | erledigt | P2: `GetFileInformationByHandle` + `GetVolumeInformationByHandleW` (NTFS `inode != nil`, exFAT `inode == nil`), Stale-Konflikt & Langpfad `> 260` auf NTFS & exFAT geprüft |
| Dateisicherheit | Cloud-Platzhalter-Schutz (`LocalFile`) | `SF_DATALESS` / iCloud / Nextcloud | `FILE_ATTRIBUTE_OFFLINE` / `FILE_ATTRIBUTE_RECALL_ON_*` (OneDrive/Nextcloud) ohne Hydratisierung | erledigt | P2: Handle-Prüfung + Cloud-Reparse-Tags in `CWin32Shim` & `CTagShim` (`tx_open` + `tx_open_readonly`), `FILE_ATTRIBUTE_OFFLINE`-Test grün |
| Dateisicherheit | Sicherungsspeicher & Undo-Historie (`TrashBackup` / `BackupJournal`) | Papierkorb-Sitzungsordner + Journal | `%LOCALAPPDATA%\TagExplosion\Backups\<session-id>\`, Aufräumen bei regulärem App-Ende, Erhalt bei Absturz, CLI nicht-destruktiv ([ADR 0001](decisions/0001-windows-port-baseline-e1-e8.md)) | erledigt | P2: Eindeutige Session-IDs + exklusives `CreateDirectoryW` (Owner-DACL auf NTFS), Ziel-Volume-`VolumeSpace`, `cleanUpSessionOnExit`, Absturz-Restore, CLI `history list/restore/prune` auf NTFS & exFAT grün |
| Dateisicherheit | Umbenennen (`FileRenamer`) | Konfliktschutz + Journal-Nachführung | NTFS-/exFAT-Case-only-Rename, reservierte Gerätenamen, Langpfade `\\?\`, Sidecars | erledigt | P2: Zweistufiges Case-only-Rename mit Rollback, reservierte Namen (`CON` → `CON_`), case-insensitives `.LRC`/`.XMP`-Sidecar-Handling & `BackupJournal.relocate` auf NTFS & exFAT geprüft |
| Cover-Werkzeuge | Decodieren, Skalieren, Konvertieren, Metadaten strippen (`CoverTools`) | ImageIO | WIC (Windows Imaging Component) + `magick.exe` | erledigt | P3/P4: Natives WIC inkl. EXIF-Orientierung, Alpha-Compositing & Dimensionsgrenzen + optionaler `magick.exe`-Fallback; auf Prism & nativem Windows 11 x64 (`cover-alpha.png` → JPEG 32×32) geprüft |
| Externe Werkzeuge | Prozessstart, Timeout, Abbruch, Prozessbaum-Ende (`ExternalToolRunner`) | `posix_spawn` + Prozessgruppe | `CreateProcessW` + Job Objects + `CREATE_NO_WINDOW` + Unicode-Argumente | erledigt | P3/P4: `CreateProcessW` + `PROC_THREAD_ATTRIBUTE_HANDLE_LIST` + geschlossene anonyme `stdin`-Pipe + `KILL_ON_JOB_CLOSE` + MSVCRT-Quoting- & Job-Abbruchtests auf Windows x64 grün |
| Online-Lookup | MusicBrainz, Discogs, AcoustID (`fpcalc`) + Opt-in | `libcurl` + macOS Keychain | `libcurl` (Schannel, Proxy/Zertifikate) + Windows Credential Manager | erledigt | P3–P5: Schannel (`CURLSSLOPT_REVOKE_BEST_EFFORT`) + WinHTTP-Systemproxy + MusicBrainz-HTTPS-Lauf auf nativem Windows 11 x64 + gemeinsamer `Desktop/core`-Credential-Store (`keyring = "=4.1.4"`, Windows Credential Manager, Allowlist-Tests) grün |
| Desktop-Integration | Öffnen mit, Drag-and-drop, Single Instance | macOS Finder / Dock | Explorer, optionales Kontextmenü, eine App-Instanz | erledigt | Fensterverwaltung und Argumentnormalisierung geprüft. Die Registrierung unter HKCU und das Umschalten des Kontextmenüs funktionierten. Eine aus dem Explorer auf das Fenster gezogene MP3 öffnete sich mit dem erwarteten Titel. |
| Desktop-Integration | QuickLook / Explorer-Vorschau | QuickLook-Extension + Finder-Panel | Bewusst weggelassen in v1 ([ADR 0001](decisions/0001-windows-port-baseline-e1-e8.md)) | nicht in v1 | ADR 0001 (E7) |
| Updates | Entwurfsschutz, Installation und Rollback | Sparkle | Signierter Windows-Feed und NSIS | in Arbeit | [Paketprüfung](testing.md#paketpruefung), Engine-Sperre und Minisign-Testvektoren. Authenticode und öffentlicher Updatekanal stehen aus. |
| Installation | Installation pro Benutzer, optionaler PATH, Deinstallation | App-Bundle | NSIS, versionierte Ordner und atomarer Versionswechsel | erledigt | [Paketprüfung A–F unter Windows 11](testing.md#paketpruefung) |

## 3. Desktop-GUI (Parität zu macOS `App/`)

| Bereich | Funktion / Ansicht | macOS v0.61.2 | Windows-Ziel (v1) | Status | Nachweis / Test |
|---|---|---|---|---|---|
| Fensterrahmen | Vereinheitlichte Toolbar, Titel/Untertitel (`WindowChrome`), Light/Dark, DE/EN | AppKit / SwiftUI | DWM-Titelzeile + native Windows-Caption-Buttons rechts, versteckte Menüleiste (`Alt` + kompaktes Menü) | erledigt | P6: `Windows/src/dwm.rs` (`DwmExtendFrameIntoClientArea`, `DWMWA_USE_IMMERSIVE_DARK_MODE`, `DWMWA_WINDOW_CORNER_PREFERENCE`, `WM_NCCALCSIZE`/`WM_NCHITTEST` inkl. 100 %/150 %-DPI-Tests) + `Inter` (SIL OFL) + eigenes SVG-Icon-Set + `Alt`-Menüleiste & kompaktes Menü; 7 Live-Screenshots (`Light`/`Dark`, `DE`/`EN`) gegen macOS v0.61.2 geprüft |
| Seitenleiste | Dateiliste (`220–280 px`), `SidebarRule`, Filter/Suche, rechter oranger `8×8`-Dirty-Punkt, Lade-/Speicherfortschritt | `ContentView` + `FileList` | Identische Geometrie, Verhalten und Zustände | erledigt | P6/P7: Seitenleiste (`220–280 px`), `SidebarRule`, Suche/Medienart/Sortierung/Checkboxen, Statuszeile, oranger `8×8`-Dirty-Punkt, Lade-/Cover-Fortschrittsbalken + Abbruch, `aria-multiselectable`/`aria-activedescendant`, `:focus-visible` & Kontextmenü live unter Windows 11 verifiziert |
| Empty State | 7-spaltige Formatübersicht (`DropPlaceholder`) | 7 Spalten inkl. dynamischem Calibre-Hinweis | Identische 7 Spalten | erledigt | P6: 7 Spalten inkl. dynamischem Calibre-Hinweis (`tools`-RPC) in `Light`/`Dark` und `DE`/`EN` live unter Windows 11 verifiziert |
| Einzeleditor | Audio/Video (`EditorView`, `CoverWell` + Zahnrad-Menü, Kernfelder, Weitere Felder, Lyrics, Loudness, Podcast, Kapitel, Video-NFO, Tag-Schichten, Technik-Tab) | `EditorView.swift` | Volle Parität | erledigt | P6/P7: Alle Kern-/Zusatzfelder (stabile Objektidentität), `CoverWell` + Zahnrad-Menü, Lyrics + LRC-Import/Export, Loudness, Podcast, Kapitel-Editor (`start`/`end` in ms, Validierung bei `input`), Video-NFO (`credits` als String), Tag-Schichten (`present`/`strippable` + Dirty-Sperre) & Technik-Tab in `Tests/Windows/review_frontend.mjs` & Windows-11-Livelauf grün |
| Einzeleditor | Bilder (`ImageEditorView` inkl. RAW/XMP-Sidecar-Steuerung) | `ImageEditorView.swift` | Volle Parität | erledigt | P7: `renderImageEditor` (Vorschau, Core-Felder, XMP-Sidecar-Ziel/-Badges, Copy-from-RAW, Bewertung, Alle EXIF/IPTC/XMP-Tags) in `Tests/Windows/review_frontend.mjs` geprüft |
| Einzeleditor | E-Books (`EbookEditorView` inkl. eingebettetem Rechnungs-Tab bei ZUGFeRD-PDF) | `EbookEditorView.swift` | Volle Parität | erledigt | P7: `renderEbookEditor` (Cover, Serie, Metadaten, Technik, eingebetteter E-Rechnungs-Tab bei PDF) live unter Windows 11 (`win-p7-ebook.png`, `0,0 %` Pixel-MAD im Wiederholungslauf) & `Tests/Windows/review_frontend.mjs` grün |
| Einzeleditor | Dokumente (`DocumentEditorView`) | `DocumentEditorView.swift` | Volle Parität | erledigt | P7: `renderDocumentEditor` (`supportedFields`, `DocumentInfoItem[]`, CBZ-Cover) in `Tests/Windows/review_frontend.mjs` geprüft |
| Einzeleditor | Sidecars (`SidecarEditorView` für NFO, SRT/VTT inkl. Zeitversatz) | `SidecarEditorView.swift` | Volle Parität | erledigt | P7: `renderSidecarEditor` (Kodi/Jellyfin NFO mit `credits: String`, SRT/VTT + exakte `shiftSubtitle`-Prüfung) in `Tests/Windows/review_frontend.mjs` geprüft |
| Einzeleditor | Playlists & Cue-Sheets (`PlaylistEditorView`, `PlaylistExportMenu`) | `PlaylistEditorView.swift` | Volle Parität | erledigt | P7: `renderPlaylistEditor` (`playlist.entries` getrennt von `fields.entries`, `supportedFields`) + `PlaylistExportMenu` (M3U8/M3U/PLS/XSPF ohne CUE) auf ausgewählten Mediendateien im Audio-Batch geprüft |
| Anzeige | E-Rechnung & lokale Validierung (`InvoiceView`, `InvoiceValidationView`) | `InvoiceView.swift` | Volle Parität | erledigt | P7: `renderInvoiceView` (`EInvoiceProfile`/`EInvoiceField`, filterbare EN-16931-Tabelle, KoSIT-/veraPDF-Prüfung, `passed`/`passedWithWarnings`/`issues`/`current`, Prüfbericht-Export) live unter Windows 11 (`win-p7-invoice.png`) & `Tests/Windows/review_frontend.mjs` grün |
| Anzeige | Inhaltsbasierter Inspektor + 4DWP/BAM-Seitenvorschau (`InspectorView`, `InspectorPagePreviewView`) | `InspectorView.swift` | Volle Parität | erledigt | P7: `inspector.js` (`inspectorOpen`/`inspectorChild`-Drill-down + Breadcrumbs, paginierte/filterbare Tabellen, `inspectorPreview`, 4DWP/BAM-`inspectorPagePreview` mit begrenzten Papiermaßen, `inspectorCurrent`/`inspectorClose`, `Ctrl+I`) in `Tests/Windows/review_frontend.mjs` grün |
| Batch-Editoren | Audio-Batch (`BatchEditorView`) | `BatchEditorView.swift` | Volle Parität | erledigt | P7: `batch.js` (`batchInfo`/`batchEdit`/`batchCoverPreview`/`batchCover`/`batchNumber`/`batchTitles`/`copyField`, ReplayGain/R128, `PlaylistExportMenu`, serialisierter Retry-Flusher, `hiddenSelection`) live unter Windows 11 (`win-p7-batch-audio.png`, `Ctrl+A`) & `Tests/Windows/review_frontend.mjs` grün |
| Batch-Editoren | Bild-Batch (`ImageBatchEditorView`) | `ImageBatchEditorView.swift` | Volle Parität | erledigt | P7: `renderImageBatchInto` (inkl. Bewertung, `supportedFields`, `hiddenSelection`, Schutzmeldungen für gemischte/Einzeltypen) in `Tests/Windows/review_frontend.mjs` grün |
| Batch-Editoren | E-Book-Batch (`EbookBatchEditorView`) | `EbookBatchEditorView.swift` | Volle Parität | erledigt | P7: `renderEbookBatchInto` (`supportedFields`, serialisierter Flusher) in `Tests/Windows/review_frontend.mjs` grün |
| Batch-Editoren | Dokument-Batch (`DocumentBatchEditorView`) | `DocumentBatchEditorView.swift` | Volle Parität | erledigt | P7: `renderDocumentBatchInto` (`supportedFields`, serialisierter Flusher) in `Tests/Windows/review_frontend.mjs` grün |
| Dialoge & Werkzeuge | Tag-Regeln (`TagRulesSheet` inkl. Vorlagen & Vorschau) | `TagRulesSheet.swift` | Volle Parität | erledigt | P7: `openRulesDialog` (Vorlagen, `when.is` + `ignoreCase`, exklusive `kinds`, Datei laden/speichern mit Revisionsübernahme, sequenzierte Vorschau-Token-Bindung mit `old`/`new`/`oldValues`/`newValues`) in `Tests/Windows/review_frontend.mjs` grün |
| Dialoge & Werkzeuge | Dateiname ↔ Tags (`FilenamePatternSheets`: Rename & Parse) | `FilenamePatternSheets.swift` | Volle Parität | erledigt | P7: `openFilenameDialog` (`%{track} - %{title}`, `renamePreview` mit `target` & Konfliktgrund, `rename`/`parseFilename`) in `Tests/Windows/review_frontend.mjs` grün |
| Dialoge & Werkzeuge | Online-Lookup (`OnlineLookupSheet`, `OnlineLookupDetails`) | `OnlineLookupSheet.swift` | Volle Parität | erledigt | P7: `openLookupDialog` (MusicBrainz/Discogs/AcoustID, Race-Schutz für `lookupSearch` & `lookupDetails`/`lookupPreview`, Options-Invalidierung, `lookupApply`) in `Tests/Windows/review_frontend.mjs` grün |
| Dialoge & Werkzeuge | Konsistenzprüfung (`LibraryCheckSheet`) | `LibraryCheckSheet.swift` | Volle Parität | erledigt | P7: `openLibraryCheckDialog` (`check`-RPC, klickbare Einzelfiles aus `finding.files`) in `Tests/Windows/review_frontend.mjs` grün |
| Dialoge & Werkzeuge | Versionshistorie / Undo (`VersionHistoryView`) | `VersionHistoryView.swift` | Volle Parität mit Sitzungsspeicher | erledigt | P7: `openHistoryDialog` (`history`, `historyDiff` als `[BackupFieldChange]`, Live-`entry.dirty`-Warnung vor `restore`) in `Tests/Windows/review_frontend.mjs` grün |
| Dialoge & Werkzeuge | Speicherergebnisse, Stale-Konfliktdialog, Export/Import-Archiv (`BatchSaveResults`, `ApplicationDialogs`, `ArchiveButtons`) | macOS-Dialoge | Volle Parität | erledigt | P7: `openBatchResultsDialog` (`BatchSaveResult.Status` + `retry`), `openConflictModal` (`conflict`/`staleWrite`/`externalImport`, Escape/X-Mapping, Verdrängungsschutz, mehrstufige Konflikte & Close-Fortsetzung), Tag-Archiv Export/Import mit Revisionsübernahme in `Tests/Windows/review_frontend.mjs` grün |
| Einstellungen | Sicherungsmodus, Auto-Backup, XMP-Sidecar, ID3v2.3, Online-Lookup-Schlüssel, MediaInfo-Pfad, CLI-PATH, Updates, WinGet-Werkzeugangebot | `SettingsView` + `BrewToolInstallOffer` | Volle Parität + WinGet-Angebot statt Homebrew | erledigt | P7: `openSettingsDialog` (`AppPreferences`, Windows Credential Manager via `save_credential`, MediaInfo-Pfad, Light/Dark, DE/EN, WinGet-Werkzeugangebot für 5 optionale Tools) live unter Windows 11 (`win-p7-settings-winget.png`, `Ctrl+,`) & `Tests/Windows/review_frontend.mjs` grün + P8: PATH-Schalter und Update-Dialog im Frontend-Test |

## 4. CLI (`tagx.exe`) — Alle Befehlspfade mit `--json`

| Befehlspfad | Beschreibung | Windows-Ziel | Status | Nachweis / Test |
|---|---|---|---|---|
| `capabilities` | Selbstbeschreibung (`platform: "windows"`, Architektur, Befehle, Werkzeuge, Validatoren) | Vollständig inkl. `--json` | erledigt | P3/P4: `CapabilitiesAndJSONTests` + nativer Windows-11-x64-Lauf (`platform=windows`, `x86_64`, 52 Befehle) |
| `show` / `set` / `info` / `inspect` | Anzeige, Schreiben, MediaInfo, Universal-Inspektor | Vollständig | erledigt | P3/P4: `TagxTests` + nativer Windows-11-x64-Lauf (Unicode `set`/`show`/`info`) |
| `cover info\|set\|remove\|export\|convert\|from-folder\|to-folder` | Alle 7 Cover-Befehle | Vollständig (WIC + `magick.exe`) | erledigt | P3/P4: `CoverToolCommands`-Tests (Windows x64) + nativer WIC-Lauf (`cover set`/`convert`/`info`) |
| `chapters show\|set\|clear` | Kapitel-Verwaltung inkl. piped stdin | Vollständig (`_O_BINARY`/UTF-8) | erledigt | P3/P4: `ChapterTests` & `TagxTests` auf Windows x64 grün |
| `lyrics show\|set\|export\|clear` | Lyrics & `.lrc`-Sidecar inkl. piped stdin | Vollständig | erledigt | P3/P4: `tagx lyrics`-CLI-Suite auf Windows x64 grün |
| `layers show\|strip` | Tag-Schichten anzeigen & entfernen | Vollständig | erledigt | P3/P4: `tagx layers`-CLI-Suite auf Windows x64 grün |
| `exif show\|set` | Bild-Metadaten & XMP-Sidecars | Vollständig | erledigt | P3/P4: `tagx exif`-CLI-Suite + mehrzeiliger Unicode-Roundtrip auf Windows x64 grün |
| `ebook show\|set` | EPUB, PDF, Calibre | Vollständig | erledigt | P3/P4: `EbookTool`- & `tagx ebook`-Suite auf Windows x64 grün |
| `doc show\|set` | Office, ODF, CBZ, Markdown | Vollständig | erledigt | P3/P4: `DocumentTool`- & `tagx doc`-Suite auf Windows x64 grün |
| `invoice` / `validate-xrechnung` / `validate-invoice` | E-Rechnung & lokale KoSIT-/veraPDF-Prüfung | Vollständig inkl. Exit-Codes | erledigt | P3/P4: `tagx invoice`-Suite + echter `validate-xrechnung`-Lauf auf `Rechnung_Äöüß_日本語.xml` (Prism + natives Windows 11 x64) |
| `export` / `import` | Tag-Archive exportieren & wiederherstellen | Vollständig inkl. Pfadnormalisierung | erledigt | P3/P4: `TagArchiveTests` & `tagx export`-Suite inkl. Case-Sensitivity- & Cross-Volume-Schutz auf Windows x64 grün |
| `rename` / `parse` / `apply` | Muster-Umbenennen, Parsen, Regel-Engine | Vollständig (Dry-Run per Default) | erledigt | P3/P4: `tagx rename/parse`- & `tagx apply`-Suite auf Windows x64 grün |
| `playlist show\|set\|export` & `cue show\|set\|apply` | Playlists & Cue-Sheets | Vollständig | erledigt | P3/P4: `tagx playlist/cue CLI`-Suite auf Windows x64 grün |
| `nfo show\|set` & `subtitle show\|set\|shift` | Video-Sidecars | Vollständig | erledigt | P3/P4: `tagx nfo/subtitle CLI`-Suite auf Windows x64 grün |
| `check` | Konsistenzprüfung mit `--fail-on` | Vollständig | erledigt | P3/P4: `tagx check`-Tests auf Windows x64 grün |
| `history list\|diff\|restore\|prune` | Sicherungshistorie über Windows-Sicherungsspeicher | Vollständig | erledigt | P2–P4: `tagx history`-Suite auf NTFS & exFAT-VHDX + nativer Windows-11-x64-Lauf |
| `lookup` | Online-Lookup (`TAGX_ONLINE=1`) | Vollständig | erledigt | P3/P4: `tagx lookup`-Suite + Schannel-MusicBrainz-Lauf auf nativem Windows 11 x64 |


## 5. Windows-Paket 0.61.2

| Prüfung | Status | Nachweis |
|---|---|---|
| Paketinhalt, Lizenzen und drei Quellenarchive | erledigt | [NSIS- und Compliance-Prüfung](testing.md#paketpruefung) |
| Launcher und Startansicht über Prism | erledigt | [Sichttest und UI Automation](testing.md#abnahme-unter-windows-11) |
| CLI, NTFS, Wiederherstellung, KoSIT, veraPDF und Engine auf x64 | erledigt | [Native Abnahme](testing.md#abnahme-unter-windows-11) |
| Authenticode und öffentlich signierter Updatepfad | offen | [Signierung und Freigabe](packaging.md) |
