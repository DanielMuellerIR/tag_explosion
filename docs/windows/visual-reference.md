# Tag Explosion für Windows — Visuelle Referenz & Paritätskriterien

Stand: 2026-12-26 (Basis: macOS-App v0.61.2)

## 1. Gestaltungsziel

Die Windows-Oberfläche übernimmt Geometrie, Abstände, Hierarchie, Farbwerte
(Light und Dark), Icon-Sprache und Interaktionsregeln der macOS-App `App/` so
getreu wie technisch sinnvoll — kombiniert mit nativen Windows-Fensterbuttons
rechts.

## 2. Verbindliche Layout- und Geometriewerte (aus macOS `App/`)

| Element | Referenzwert (macOS `App/`) | Quelle |
|---|---|---|
| Standardfenstergröße | `1100 × 760` | `TagExplosionApp.swift` |
| Minimale Fenstergröße | `900 × 600` | `TagExplosionApp.swift` |
| Seitenleiste (`NavigationSplitView`) | min `220`, ideal `280` | `ContentView.swift` |
| Seitenleisten-Sichtbarkeit (`SidebarRule`) | Bei `<= 1` Datei ausgeblendet (`detailOnly`), bei `> 1` Datei sichtbar (`all`), manueller Toggle bis zur nächsten Anzahländerung erhalten | `WindowChrome.swift` |
| Dirty-Indikator in Dateiliste | Rechter oranger Kreis `8 × 8` (`#FF9500` Light / `#FF9F0A` Dark), daneben kleiner Spinner beim Speichern | `ContentView.swift` (`FileRow`) |
| Editor-Spalte | Zentriert, `maxWidth: 760`, Außenabstand `padding: 20`, Abschnittsabstand `20` | `EditorView.swift` |
| Segmented Control (Tags / Technik) | `maxWidth: 260`, vertikales Padding `8`, darunter `1 px` Trennlinie | `EditorView.swift` |
| `CoverWell` | `180 × 180`, Eckenradius `10`, Drop-Rahmen `3 px` Akzentfarbe, darunter Infos + Zahnrad-Button für Cover-Werkzeuge | `CoverWell.swift` |
| Empty State (`DropPlaceholder`) | 7 Spalten (`Audio`, `Bilder`, `Video`, `E-Books`, `Dokumente`, `Playlists`, `E-Rechnungen`), `spacing: 30`, Spalten-`maxWidth: 240`, Icon `56 pt`, Außenabstand `32` | `ContentView.swift` |
| Einstellungsdialog | `540 × 600`, gruppiertes Formular | `TagExplosionApp.swift` |
| Fensterkopf (`WindowChrome`) | 1 Datei: Titel + Untertitel (`Dateiname · Bearbeitet/Speichert …`); >1 Dateien: `N Dateien` + `M bearbeitet`; 0 Dateien: `Tag Explosion` | `WindowChrome.swift` |

## 3. Windows-spezifische Rahmen-, Menü- und Typografie-Festlegungen

- **Fensterrahmen (E3):** Vereinheitlichte Toolbar + native
  Windows-Caption-Buttons (Minimieren, Maximieren, Schließen) oben rechts über
  DWM-Erweiterung / angepasste Titelzeile. Sollten DWM-Grenzen auftreten, wird
  ein Fallback vor Umsetzung abgestimmt.
- **Menüleiste (E3):** Standardmäßig verborgen; über `Alt` sowie ein kompaktes
  Menü erreichbar. Tastenkürzel folgen Windows (`Ctrl` statt `Cmd`).
- **Schriftart (E4):** **`Inter` (SIL OFL, gebündelt)** — nach dem
  P1-A/B-Vergleich gegen `Segoe UI Variable` bei 100 % und 150 % DPI verbindlich
  festgelegt ([ADR 0002](decisions/0002-typography-and-chrome.md)).
- **Icons (E4):** Eigenständiges, offen lizenziertes SVG-Icon-Set mit konsistenter
  Strichstärke und Semantik zu den macOS-SF-Symbols. Keine Apple-Schriften und
  keine SF-Symbols-Exporte.

## 4. Dokumentierte plattformbedingte Abweichungen

Folgende Unterschiede sind technisch bedingt und zulässig:

1. **Schrift-Antialiasing:** DirectWrite/ClearType (Windows) gegenüber
   CoreText (macOS).
2. **Fenster-Caption-Buttons:** Native Windows-Steuerelemente oben rechts statt
   macOS-Ampel oben links.
3. **Systemdialoge:** Native Windows-Dateiauswahl- und Speicherndialoge
   (`IFileOpenDialog`/`IFileSaveDialog`) statt `NSOpenPanel`/`NSSavePanel`.
4. **Kontextmenü / Scrollbars:** Native oder dezente Windows-Overlay-Scrollbars.

## 5. Zweistufige visuelle Prüfung

1. **macOS ↔ Windows (Design-Parität):** Vergleich gegen frische
   macOS-Referenzscreenshots der Basisversion v0.61.2 (`Light`/`Dark`, `DE`/`EN`)
   anhand festgelegter Geometrie-, Kontrast- und Komponentenmerkmale mit
   dokumentierter Toleranz für Schrift-Rasterung und OS-Chrome.
2. **Windows ↔ Windows (Pixelregression):** Deterministische
   Screenshot-Regression bei **100 %** und **150 % DPI** in Light und Dark zur
   Absicherung gegen ungewollte Layout-Verschiebungen.

## 6. macOS-Referenzscreenshots (v0.61.2)

Die Referenzbilder wurden in P0 aus der lokal gebauten v0.61.2-App erzeugt
(`Light`/`Dark`, `DE`/`EN`) und werden für die Abnahme in P1, P6 und P7
herangezogen. Die Rohdateien liegen außerhalb des öffentlichen Repositories.

| Variante | Ansicht | Datei / Nachweis (SHA-256-Präfix) | Status |
|---|---|---|---|
| Light · DE | Empty State (7 Spalten) | `macos-0.61.2-light-de-empty.png` (`ad657e57`) | erledigt |
| Dark · DE | Empty State (7 Spalten) | `macos-0.61.2-dark-de-empty.png` (`215963cd`) | erledigt |
| Light · EN | Empty State (7 Spalten) | `macos-0.61.2-light-en-empty.png` (`45749eab`) | erledigt |
| Dark · EN | Empty State (7 Spalten) | `macos-0.61.2-dark-en-empty.png` (`e09f2bed`) | erledigt |
| Light · DE | Audio-Einzeleditor | `macos-0.61.2-light-de-audio.png` (`6c9ee093`) | erledigt |
| Dark · DE | Audio-Einzeleditor | `macos-0.61.2-dark-de-audio.png` (`be999122`) | erledigt |
| Light · DE | Mehrdatei-Ansicht mit Seitenleiste | `macos-0.61.2-light-de-multi.png` (`6d6cffe9`) | erledigt |

## 7. P1-Befunde aus dem frühen DWM- und Schrift-Prototyp

Ein nativer Win32-/DWM-/WebView2-Prototyp (`x86_64`) hat in P1 folgende Punkte
verifiziert:

- **DWM-Rahmen & Snap Layouts:** `DwmExtendFrameIntoClientArea`,
  `DWMWA_USE_IMMERSIVE_DARK_MODE` und `DWMWA_WINDOW_CORNER_PREFERENCE`
  (`DWMWCP_ROUND`) lieferten `S_OK`. Alle sechs `WM_NCHITTEST`-Zonen (`HTTOP`,
  `HTCAPTION`, `HTMINBUTTON`, `HTMAXBUTTON` inkl. Windows-11-Snap-Layouts,
  `HTCLOSE`, `HTCLIENT`) griffen bei 100 % und 150 % DPI exakt. Dabei müssen
  die Caption-Buttons vor `HTRIGHT` geprüft werden, damit die äußere rechte
  Kante von Schließen nicht vom Resize-Rand abgefangen wird.
- **Scrollbars:** Die Standard-Chromium-Scrollbar wirkt in WebView2 im
  Vergleich zu macOS zu massiv; in P6 werden schmale Overlay-Scrollbars im
  Design-System ergänzt.
- **Schriftvergleich (`Inter` OFL vs. `Segoe UI Variable`):** Beide Varianten
  wurden in Light und Dark bei 100 % und 150 % DPI gegenübergestellt. `Inter`
  wirkt geometrisch sehr nahe an macOS SF Pro (~5 % breiter), während
  `Segoe UI Variable` bei 100 % ClearType etwas kompakter und schärfer wirkt.
  Entscheidung an Checkpoint 1: **`Inter` (OFL, gebündelt)** sowie Bestätigung
  des DWM-Fensterrahmens ([ADR 0002](decisions/0002-typography-and-chrome.md)).

## 8. P6-Ergebnisse des visuellen Prototyps (Tauri 2 + WebView2 + `tagx-engine.exe`)

- **DWM-Fensterchrom (`Windows/src/dwm.rs`):** `DwmExtendFrameIntoClientArea`,
  `DWMWA_USE_IMMERSIVE_DARK_MODE`, `DWMWA_WINDOW_CORNER_PREFERENCE`
  (`DWMWCP_ROUND`), `WM_NCCALCSIZE` (rahmenlose Unified Toolbar ohne Verlust
  von Schatten/Rundung/Resize) und `WM_NCHITTEST` (Caption-Buttons vor
  `HTRIGHT`, 100 % & 150 % DPI als Unit-Tests abgesichert).
- **Typografie & Icons:** `Inter` v4.1 (`InterVariable.woff2`,
  `InterVariable-Italic.woff2`, `OFL.txt` unter `Windows/frontend/fonts/`,
  SHA-256 `9883fdd4...` des Upstream-Archivs) + eigenständiges MIT-SVG-Icon-Set
  (`Windows/frontend/icons.js`, `1.5 px` Strichstärke, keine Apple-Ressourcen).
- **Live-Abnahme-Screenshots unter Windows 11 (`x86_64`, `2226×1591 px`, `192 DPI`,
  `PerMonitorV2`):** Alle 7 Ansichten (Empty State Light/Dark × DE/EN,
  Audio-Einzeleditor Light/Dark inkl. eingebettetem Cover & Cover-Analyse,
  Mehrdatei-Ansicht mit Seitenleiste & `SidebarRule`) an echter
  `tagx-engine.exe` aufgenommen und gegen die 7 macOS-v0.61.2-Referenzen
  abgeglichen. Schmale macOS-ähnliche Overlay-Scrollbars ohne Chromium-Pfeile
  aktiv.
