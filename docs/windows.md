# Tag Explosion unter Windows

[Tag Explosion 0.61.4 für Windows 11 x64](https://github.com/DanielMuellerIR/tag_explosion/releases/tag/v0.61.4)
enthält die Desktop-App und das Kommandozeilenprogramm `tagx`. Auf Windows 11
ARM64 läuft die x64-Anwendung über Prism. Die Oberfläche benötigt die
WebView2-Runtime.

## Installation und erster Start

**Der Installer hat keine Authenticode-Signatur.** Windows kann einen unbekannten Herausgeber
melden. Lade `TagExplosion-0.61.4-windows-x64-setup.exe` von der oben
verlinkten Release-Seite herunter. Mit PowerShell kannst du im Downloadordner
die SHA-256-Prüfsumme berechnen.

```powershell
Get-FileHash .\TagExplosion-0.61.4-windows-x64-setup.exe -Algorithm SHA256
```

Vergleiche das Ergebnis mit dem Eintrag für die EXE in `SHA256SUMS` auf der
Release-Seite. Bei einer Abweichung brich die Installation ab. Die Prüfsumme
bestätigt die Übereinstimmung der Datei, eine Herausgebersignatur fehlt.

1. Starte den Installer. Er installiert nur für dein
   Benutzerkonto. Der Standardordner ist `%LOCALAPPDATA%\Programs\TagExplosion`.
   Wähle bei einer Erstinstallation ein neues oder leeres Verzeichnis.
2. Lass **CLI (tagx) im Benutzer-PATH eintragen** aktiviert, wenn du
   `tagx` direkt im Terminal aufrufen möchtest. Das Explorer-Kontextmenü
   kannst du zusätzlich auswählen. Beide Optionen lassen sich später unter
   **Einstellungen → Windows-Integration & Updates** ändern.
3. Öffne Tag Explosion im Startmenü. Ziehe Dateien ins Fenster oder drücke
   **Strg+O**. Mit **Strg+S** speicherst du Änderungen. **Alt** blendet die
   Menüleiste ein.

Die App und die Kommandozeile verwenden denselben Swift-Kern.
TagLib, die Swift-Laufzeit, KoSIT, veraPDF und eine private Java-Laufzeit
sind im Paket enthalten. Für die lokale Rechnungsprüfung ist keine separate
Java-Installation nötig.

## Optionale Werkzeuge

In den Einstellungen kannst du die passenden WinGet-Befehle kopieren.
Installiere nur die Werkzeuge, die du benötigst.

| Aufgabe | Werkzeug |
|---|---|
| Technische Medieninformationen | MediaInfo CLI (`MediaArea.MediaInfo`) |
| Bild- und PDF-Metadaten | ExifTool |
| MOBI, AZW3 und FB2 | Calibre mit `ebook-meta` |
| Audio-Fingerabdruck für AcoustID | Chromaprint mit `fpcalc` |
| Zusätzliche Bildkonvertierungen | ImageMagick |

Die grafische Ausgabe von MediaInfo hat denselben Dateinamen wie die CLI.
Wähle bei manueller Konfiguration die Kommandozeilenversion.
Für die üblichen Cover-Konvertierungen nutzt die App Windows Imaging
Component. Die macOS-Funktionen Quick Look, Finder-Dienste und
Leertastenvorschau sind unter Windows nicht verfügbar.
Die [Paritätsmatrix](windows/parity-matrix.md) führt die getesteten
Formate und die noch offenen Prüfungen auf.

## Kommandozeile und Sicherungen

Öffne nach einer PATH-Änderung ein neues PowerShell-Fenster. Ohne PATH-Eintrag
startest du die CLI über
`& "$env:LOCALAPPDATA\Programs\TagExplosion\bin\tagx.exe" --version`
oder über den entsprechenden Pfad in deinem Installationsordner.

```powershell
tagx capabilities --json
tagx show '.\Musik\Hörprobe.mp3' --json
tagx set '.\Musik\Hörprobe.mp3' -t 'TITLE=Neuer Titel' --dry-run
tagx validate-xrechnung --json '.\Rechnung.xml'
```

Entferne `--dry-run` erst, wenn die Vorschau stimmt. Bei aktivierter
Sicherung liegen die Kopien unter `%LOCALAPPDATA%\TagExplosion\Backups`.
Ihre Historie steht in `backup-journal.json.sqlite3` daneben im Ordner
`%LOCALAPPDATA%\TagExplosion`. Bestehende Einträge aus `backup-journal.json`
werden übernommen. `TAGX_BACKUP_JOURNAL` legt bei Bedarf den Basispfad fest.
Vor einer Wiederherstellung sichert die Desktop-App die vorhandene Datei
auch bei ausgeschalteter Sicherung. Beim Beenden entfernt sie nur
unveränderte Kopien, die sie der eigenen Sitzung zuordnen kann. Nach einem
Absturz bleiben die Sicherungen erhalten. Die CLI behält ihre Kopien auch
nach Prozessende. Ohne `--apply` zeigt `tagx history restore` eine Vorschau.

```powershell
tagx history list '.\Musik\Hörprobe.mp3'
tagx history restore '.\Musik\Hörprobe.mp3' --version 1
tagx history restore '.\Musik\Hörprobe.mp3' --version 1 --apply
```

Details stehen im [Dateisicherheitsvertrag](windows/filesystem-contract.md)
und in der [CLI-Referenz](cli-agents.md).

## Updates und Deinstallation

Speichere oder verwirf offene Entwürfe und schließe weitere Fenster vor
einem Update. Ab 0.61.2 wählst du **Einstellungen → Windows-Integration & Updates
→ Nach Updates suchen …** und bei einer neueren Version **Jetzt aktualisieren**.
Die App prüft den Feed und den Installer mit dem eingebauten öffentlichen
Schlüssel. Bei einem Fehler bricht sie ab. Diese Signaturen gelten für den
Updatevorgang in der App. Windows selbst kann weiterhin einen unbekannten
Herausgeber melden.

Ein Update legt die neue Version in einem eigenen Ordner ab. Starte die App
danach neu. Verwende immer den Startmenüeintrag oder `launcher.exe` und für
die CLI `bin\tagx.exe`. Diese Programme lesen `current.json` und können
bei fehlenden Programmdateien oder einem erkannten Windows-Ladefehler
automatisch auf die vorige Version zurückschalten. Gewöhnliche CLI-Fehler
lösen keinen Versionswechsel aus. Ab 0.61.6 kann der Starter ältere Pakete
nach einem erfolgreichen Update aufräumen. Er behält die aktive Version, das
unmittelbare Rückfallziel sowie Versionen ohne passendes Dateiinventar.

Seit 0.61.4 bricht das Setup ab, wenn der Versionsordner bereits
existiert. Eine laufende App oder CLI blockiert die Deinstallation. Ab 0.61.7
bricht sie auch bei gesperrten Paketdateien vor dem Löschen ab.
Nach einem fehlgeschlagenen Download kannst du die Installation über
denselben Dialog erneut versuchen.

Beende App und CLI vor der Deinstallation über **Einstellungen → Apps →
Installierte Apps**. Bewahre eigene Dateien außerhalb der verwalteten
Versionsordner auf. Prüfe vor dem Bereinigen der Sicherungen, ob du
eine frühere Dateiversion noch brauchst.

## Selbst bauen und prüfen

Der [Build- und Paketleitfaden](windows/packaging.md) beschreibt die
x64-Abhängigkeiten, das Installationslayout und die drei Quellenarchive.
Der [manuelle Build-Workflow](../.github/workflows/windows-release.yml)
zeigt die Aufrufreihenfolge. Die [Testanleitung](windows/testing.md)
beschreibt die Abnahme von Installer, CLI und Engine.
