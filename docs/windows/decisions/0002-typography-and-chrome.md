# ADR 0002: Schriftart (`Inter` OFL) und DWM-Fensterrahmen unter Windows

- **Datum:** 2026-12-25
- **Status:** Akzeptiert (Checkpoint 1 nach P1-Prototyp)
- **Ergänzt:** [ADR 0001](0001-windows-port-baseline-e1-e8.md) (E3, E4)

## Entscheidung

Auf Basis des visuellen A/B-Vergleichs aus dem P1-WebView2-/DWM-Prototyp (Light
und Dark bei 100 % und 150 % DPI gegenüber den macOS-v0.61.2-Referenzen) gelten
für Windows v1 verbindlich:

1. **Schriftart (E4): `Inter` (SIL Open Font License, gebündelt).**
   - Die gebündelte Schrift sichert ein konsistentes, macOS-nahes Schriftbild
     unabhängig von Windows-Schriftvarianten.
   - Die SIL-OFL-Lizenz von `Inter` wird vollständig in `THIRD-PARTY-NOTICES.md`
     und den Windows-Quellenpaketen mitgeführt.
2. **Fensterrahmen (E3): Vereinheitlichte DWM-Toolbar + native Windows-11-Caption-Buttons rechts.**
   - Bestätigt wird der in P1 verifizierte DWM-Ansatz (`DwmExtendFrameIntoClientArea`,
     `DWMWA_USE_IMMERSIVE_DARK_MODE`, `DWMWA_WINDOW_CORNER_PREFERENCE`) mit
     korrekten `WM_NCHITTEST`-Zonen (`HTMINBUTTON`, `HTMAXBUTTON` inkl.
     Windows-11-Snap-Layouts, `HTCLOSE` vor `HTRIGHT`).
   - Die Menüleiste bleibt standardmäßig verborgen (`Alt` + kompaktes Menü).
   - Die schwere Standard-Chromium-Scrollbar wird in P6 durch dezente
     Overlay-Scrollbars im Design-System ersetzt.
