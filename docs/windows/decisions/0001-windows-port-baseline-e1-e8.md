# ADR 0001: Verbindliche Ausgangsfestlegungen für Windows v1 (E1–E8)

- **Datum:** 2026-12-25
- **Status:** Akzeptiert
- **Basis:** Tag Explosion v0.61.2

## Entscheidungen

### E1 — Sicherungen (pragmatischer Sitzungsspeicher statt `$Recycle.Bin`)

Tag Explosion legt Sicherungskopien unter Windows in einem eigenen, für den
Nutzer unauffälligen Ordner `%LOCALAPPDATA%\TagExplosion\Backups\<session-id>\`
ab statt im Windows-Papierkorb (`$Recycle.Bin`).

- **Kein Speicherlimit** und keine komplexe Quotenverwaltung.
- Während der laufenden App-Sitzung funktioniert die Undo-/Versionshistorie
  wie auf macOS und Linux.
- **Beim regulären Beenden** der Desktop-App werden die abgeschlossenen
  Sitzungssicherungen aufgeräumt; bei einem Absturz bleiben sie bis zur
  Wiederherstellung oder manuellen Bereinigung erhalten.
- **CLI (`tagx.exe`):** Eine CLI-Ausführung löscht ihre eigene Sicherung nicht
  sofort beim Prozessende, damit `tagx history` nach schreibenden Befehlen
  benutzbar bleibt.

### E2 — Zielplattform und Reihenfolge

Windows 11 `x86_64` ist das erste verbindliche Ziel (einschließlich geprüfter
Ausführung unter Windows 11 ARM64 via Prism-Emulation). Natives Windows `arm64`
folgt als eigener Folge-Meilenstein.

### E3 — Fensterrahmen und Menüleiste

Die Desktop-App nutzt eine vereinheitlichte Toolbar mit nativen
Windows-Caption-Buttons oben rechts (früher DWM-Spike bereits in P1
erfolgreich durchgeführt; ein eventueller Fallback bei DWM-Problemen wird
separat abgestimmt). Die Menüleiste ist standardmäßig verborgen und über
`Alt` sowie ein kompaktes Menü erreichbar.

### E4 — Schriftart und Icons

`Inter` (OFL) und `Segoe UI Variable` werden im frühen visuellen Prototyp im
A/B-Vergleich bewertet. Alle Icons stammen aus einem eigenständigen, offen
lizenzierten SVG-Icon-Set (keine Apple-Schriften, keine SF-Symbols-Exporte).

### E5 — Linux-Optik unverändert lassen

Die technische Desktop-Basis wird schrittweise zwischen Linux und Windows
geteilt (`Linux/` → `Desktop/`). Eine sichtbare optische Umgestaltung der
Linux-App erfolgt nicht ohne ausdrückliche separate Freigabe.

### E6 — Signierung

Die App prüft den [Updatekanal](../packaging.md) und den Installer mit
Minisign. Die Freigabe erfolgt lokal nach der Paketprüfung. Authenticode
bleibt optional. Ohne diese Signatur kann Windows einen unbekannten
Herausgeber melden.

### E7 — Explorer-Integration und Verzicht auf QuickLook in v1

- **Enthalten in v1:** „Öffnen mit“, Drag-and-drop und optionales
  `HKCU`-Kontextmenü im Windows Explorer.
- **Bewusst nicht in v1:** QuickLook unter Windows (kein Explorer-Preview-Handler,
  kein globaler Leertastenhelfer, keine Portierung von
  `App/Sources/TagExplosionPreviewSupport/`).
- **Zukünftige Ausbaumöglichkeit:** Falls später eine Schnellvorschau unter
  Windows gewünscht wird, sind vor jeder Eigenentwicklung bestehende
  Open-Source-Lösungen für QuickLook-für-Windows (z. B. QuickLook / Seer-Ökosystem
  mit Plugin-Schnittstelle) zu prüfen.

### E8 — Dateisysteme (NTFS & exFAT) und Pragmatismus

**NTFS und exFAT** sind beide verbindliche v1-Ziele (exFAT kommt bei
Wechselmedien und Mediensammlungen häufig vor — daher kein Hardlink-Zwang).
Netzlaufwerke werden als begrenzt dokumentiert. Leitprinzip: bewährte
Dateisicherheit ohne Over-Engineering, das Funktionalität, Einfachheit oder
exFAT-Unterstützung ausbremst.
