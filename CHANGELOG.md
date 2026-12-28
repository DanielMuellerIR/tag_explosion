# Changelog

Produktgeschichte von Tag Explosion. Format nach
[Keep a Changelog](https://keepachangelog.com/de/1.1.0/), Versionierung nach
[Semantic Versioning](https://semver.org/lang/de/).

Diese Datei beginnt mit 0.16.0. Die Entwicklungsschritte davor stehen in den
Meilensteinen in [docs/PLAN.md](docs/PLAN.md); die ausführliche Begründung
jeder Entscheidung steht im jeweiligen Commit.

Die Versionsabschnitte dokumentieren Quellstände. Veröffentlichte Builds und
ihre Plattformen stehen unter [Releases](https://github.com/DanielMuellerIR/tag_explosion/releases).

## 0.61.8 — 2026-12-28

- Windows prüft vollständige Pakete vor der Aktivierung und kann eine unterbrochene Installation fortsetzen. Die Deinstallation reserviert auch Starter und Laufzeitdateien. Ein späterer Start holt die Altversionsbereinigung nach.
- Die Windows-Kapitelansicht zeigt abgeleitete Endzeiten schreibgeschützt an. Beim Entfernen eines Kapitels verschwindet auch sein Eingabefehler.
- Pflichtsicherungen erzeugen eine neue Kopie. Die Windows-Historie verwendet einen nach Originalpfad indexierten Speicher, und die Sitzungsbereinigung prüft die Identität am Löschhandle.
- Windows löst Begleitdateien nach den Regeln des Dateisystems auf. Die EPUB-Vorschau behält CDATA-Text auch nach kombinierenden Zeichen wörtlich bei.

## 0.61.7 — 2026-12-27

- Die Windows-Deinstallation prüft vor dem Löschen, ob sich die Paketdateien
  entfernen lassen. Ist eine Datei gesperrt, bricht sie ab und behält die
  installierten Versionen.

## 0.61.6 — 2026-12-27

- Nach einem erfolgreichen Windows-Update behält der Starter die aktive
  Version und das unmittelbare Rückfallziel. Ältere Pakete entfernt er nur
  bei exklusivem Zugriff und vollständiger Übereinstimmung mit dem
  Dateiinventar des jeweiligen Pakets.

## 0.61.5 — 2026-12-27

- Linux verwendet jetzt wie Windows die mitgelieferte Schrift Inter.
- Das Linux-Paket entfernt beim Verpacken von `tagx` und `tagx-engine`
  die Debugsymbole. Die lokalen Build-Dateien behalten sie.

## 0.61.4 — 2026-12-27

- Unter Windows beachten Sicherungen, Begleitdateien, Umbenennungen und
  Archivimporte die Regeln des jeweiligen Ordners für Groß- und Kleinschreibung.
- Die Windows-App sichert vor dem Wiederherstellen den aktuellen Stand.
  Die Bereinigung schont fremde Dateien und behält Verweise auf gesperrte
  Kopien für den nächsten Versuch.
- Der Windows-Editor übernimmt offene Eingaben vor dem erneuten Speichern,
  zeigt Anfang und Ende jedes Kapitels und prüft auch ausgeblendete Dateien.
  Cover behalten beim Umrechnen ihre Farben und beim Export die passende Endung.
- Windows-Updates schützen bestehende Versionen und lassen sich nach einem
  Downloadfehler erneut starten. Die Deinstallation prüft laufende Programme.
- Die EPUB-Vorschau verarbeitet viele Kommentare schneller. Die macOS-Vorschau
  begrenzt die Prüfung von Spurdauern und berücksichtigt ungenaue Suchsprünge.

## 0.61.3 für Windows — 2026-12-26

- Ab 0.61.2 kannst du unter **Einstellungen → Windows-Integration & Updates**
  nach Updates suchen und die neue Version installieren. Die App prüft die
  Minisign-Signaturen des Feeds und des Installers. Starte die App danach neu.
- Der Installer hat keine Authenticode-Signatur. Windows kann beim manuellen
  Download einen unbekannten Herausgeber melden.

## 0.61.2 für Windows — 2026-12-26

- Die Desktop-App und `tagx` sind für Windows 11 x64 verfügbar.
  Die lokale Rechnungsprüfung enthält KoSIT, veraPDF und eine eigene Java-Laufzeit.
- Der unsignierte Installer richtet Tag Explosion pro Benutzer ein. Der CLI-Pfad und
  das Explorer-Kontextmenü sind wählbar. Bei einem Ladefehler können
  Launcher und CLI zur vorigen Installation zurückkehren.
- Bei E-Books mit Calibre liest Tag Explosion auch unter Windows Titel,
  Autoren und mehrzeilige Beschreibung als getrennte Felder. Auch mit
  Calibre 9.21 lässt sich das Veröffentlichungsdatum wieder löschen.
- Die [Windows-Anleitung](docs/windows.md) erklärt Installation,
  Sicherungen, optionale Werkzeuge und den Stand des Updatekanals.

## 0.61.2 — 2026-12-25

- Die Anleitung vergleicht Quick Look, Finder-Dienst und Leertastenhelfer.
  Sie führt zu den Downloads für die jeweilige Plattform.
- Das macOS-Release enthält zusätzlich den Quellcode von TagLib 2.3.2.
  Die Lizenzhinweise nennen auch UTF8-CPP.

## 0.61.1 — 2026-12-25

- Die Finder-Vorschau erkennt Wechsel zwischen virtuellen Ansichten und
  Ordnern zuverlässiger. Zeitsprünge warten auf die Wiedergabefreigabe.
- Gleichzeitige Anfragen für dasselbe Filmsegment teilen sich einen
  FFmpeg-Aufruf. Die Vorschau berücksichtigt kürzere Ton- und Videospuren
  und aktualisiert das Spurmenü beim Filmwechsel.
- Die Audiovorschau überspringt doppelte Kapitelzeiten beim Blättern.
  Breite Wellenformen zeigen auch bei wenigen Messwerten durchgehend Pegel.
- EPUB-Leseproben erhalten wörtlichen Text in CDATA-Abschnitten. Kapitel
  und Cover verwenden dieselbe Prüfung für Verweise innerhalb des Buchs.
- Die macOS-Paketprüfung kontrolliert auch die Ziele symbolischer Links.

## 0.61.0 — 2026-12-24

- Der macOS-Leertastenhelfer spielt MKV und WebM mit separat installiertem
  FFmpeg. Im Film lassen sich Tonspur und Textuntertitel wählen. Helfer
  und Finder-Dienst spielen damit auch zusätzliche Audioformate wie WMA,
  WavPack, True Audio und Matroska-Audio.
- Die EPUB-Leseprobe erkennt ältere Kapitelanker und benannte XHTML-Zeichen.
  Fehlt das Sprungziel, beginnt die Probe am Anfang der Kapiteldatei.
- Die Lizenzhinweise beschreiben die Trennung von FFmpeg und App. Die
  Auslieferungsprüfung weist FFmpeg-Programme und Bibliotheken im App-Bundle
  sowie dynamische Verknüpfungen mit diesen Bibliotheken zurück.

## 0.60.0 — 2026-12-24

- Hörbücher und Musik zeigen eine anklickbare Wellenform mit Kapitelmarken, Spiel- und Restzeit. Tempo von 0,5× bis 2× und Tasten für das vorige und nächste Kapitel ergänzen das Kapitelmenü.

## 0.59.0 — 2026-12-24

- Die EPUB-Vorschau in Quick Look und im Finder-Dienst zeigt bis zu vier
  Textseiten ab Buchanfang oder ab einem Eintrag im Inhaltsverzeichnis.
  Sie unterstützt EPUB-2-NCX, EPUB-3-Navigation und die Lesereihenfolge
  aus dem Buchpaket. Skripte und externe Inhalte werden nicht geladen.

## 0.58.0 — 2026-12-24

- Die macOS-Audiovorschau spielt unterstützte Dateien beim Öffnen ab.
  Im Leertastenhelfer, im Finder-Dienst und in der Quick-Look-Erweiterung
  gibt es Pause, Zehn-Sekunden-Sprünge, eine Zeitachse und Kapitelwahl.
  Bei nicht abspielbaren Dateien bleiben die verfügbaren Metadaten sichtbar.
- Im Leertastenhelfer spulen gehaltene **← / →** und **⌘↓ / ⌘↑** bei
  Audio und Video wiederholt, auch in Pause. **K** pausiert oder setzt fort.
  **↑ / ↓** wechseln weiterhin die Datei im Finder.

## 0.57.5 — 2026-12-21

- Die Finder-Videovorschau merkt sich ihre Fensterposition und — nach manueller
  Größenänderung — auch die gewählte Fenstergröße unabhängig vom Seitenverhältnis
  des nächsten Videos. Bei Display-Wechseln wird der gesamte Fensterrahmen
  vollständig in einen sichtbaren Bildschirm geklemmt, sodass die Titelleiste
  stets erreichbar und verschiebbar bleibt.
- Ein Button in der Unterleiste neben den Details sowie **⌘0** setzen die
  Videofenstergröße wieder auf die videotypische Standardgröße zurück.
- Laufende Videos werden nicht mehr unterbrochen oder geschlossen, wenn in einem
  aktiven Ordner fortlaufend neue Dateien eintreffen, der Finder kurz blockiert
  oder die markierte Zeile aus dem sichtbaren Ausschnitt geschoben wird.
- Einfache **↑ / ↓**-Tasten wechseln auch bei offenem Video direkt zur
  vorherigen bzw. nächsten Datei in der aktuellen Finder-Sortierung; die
  gewählte Datei bleibt beim Schließen im Finder markiert. Minutensprünge
  (±60 s) liegen auf **⌘↓ / ⌘↑**, **← / →** springen weiterhin ±10 s.

## 0.57.4 — 2026-12-19

- Die Finder-Vorschau startet die erste Auswahl-Nachführung ohne künstlichen
  Start-Fehlversuch und gibt den Nachführungs-Slot frei, bevor die Antwort
  zugestellt wird.
- Die MediaInfo-Pfadwahl für den Finder-Helfer ist ausgelagert und über
  Unit-Tests abgesichert.

## 0.57.3 — 2026-12-17

- Scheitert das Speichern einer Begleitdatei, nennt die Fehlermeldung wieder
  die Dateinamen der bereits geschriebenen Ziele in Schreibreihenfolge.

## 0.57.2 — 2026-12-17

- Der Finder-Dienst öffnet den Editor auch bei allein sichtbarer Metadatenvorschau.
- Die Finder-Vorschau reagiert auf Escape auch bei blockierter Auswahlprüfung
  und schließt bei ausbleibender Antwort. Wird ein Film am selben Pfad ersetzt,
  lädt die Vorschau die neue Fassung. Wiedergabefehler geben die Steuertasten frei.
- Die Finder-Vorschau übernimmt den MediaInfo-Pfad aus den Einstellungen der App.

## 0.57.1 — 2026-12-16

- In der macOS-Findervorschau nutzt der Film die ganze Breite. Ein Klick
  auf die Kurzinfo unter dem Bild öffnet rechts die technischen Daten und
  Tags. Bei Hochformat wächst das Fenster nach Möglichkeit in die Breite.
- Ein Klick ins Bild oder **K** pausiert den Film und setzt ihn fort.
  Zeitachse und Lautstärke erscheinen bei Mausbewegung. Die Pfeiltasten
  behalten ihre Sprungweiten.
- In der Metadatenvorschau lassen sich Abschnitte über die ganze
  Überschriftszeile öffnen und schließen.

## 0.57.0 — 2026-12-16

- In den macOS-Einstellungen von Tag Explosion lässt sich die Leertaste
  im Finder für Audio und Video aktivieren. Der optionale Helfer zeigt
  Metadaten und folgt bei Audio der Finder-Auswahl.
- MP4, M4V und MOV mit unterstütztem Codec starten direkt neben den
  Metadaten. Links und rechts springen zehn Sekunden, unten und oben
  eine Minute zurück bzw. vor.

## 0.56.1 — 2026-12-16

- Quick Look kann für WMA, True Audio (TTA) und WavPack (WV) die
  Metadatenvorschau anzeigen, wenn macOS die registrierten Typkennungen
  verwendet. Die Zuordnung zum Öffnen der Dateien bleibt unverändert.

## 0.56.0 — 2026-12-16

- macOS importiert für `.wwwoerter` die ursprüngliche Typkennung. Damit
  kann Quick Look die Vorschau der zugehörigen Anwendung auswählen.
- Die Metadatenvorschau zeigt Cover, Tags, Kennzahlen und aufklappbare
  Kapitel. Der Finder-Dienst „Metadatenvorschau in Tag Explosion“ öffnet
  dieselbe Ansicht unabhängig vom Systemplayer, blättert durch eine Auswahl
  und ergänzt Audio- und Videodaten bei verfügbarem MediaInfo.

## 0.55.1 — 2026-12-15

- Linux-Installer und CLI-Link-Migration (`Linux/install.py`, `Linux/src/cli_link.rs`):
  - Erlauben `0775`-Benutzerverzeichnisse auf Linux-Systemen mit nachweislich
    lokaler Einzelbenutzer-Privatgruppe (ohne fremde GID-Teilung, ohne fremde
    NSS-Quellen und ohne erweiterte POSIX-Access-ACL) und prüfen dieselben
    Schreibrechte durchgängig entlang der gesamten Verzeichniskette; bei
    unsicheren Rechten nennt der Installer konkret `chmod go-w -- <pfad>`.
  - Verarbeiten `XDG_CONFIG_HOME` nach XDG-Spezifikation (ignorieren leere
    oder relative Werte), lösen nur `$HOME` sowie bekannte, root-kontrollierte
    Systempräfixe statt beliebiger Symlinks auf, unterstützen mehrstufige
    `--destination`-Pfade außerhalb von `$HOME` und schreiben `cli-link.json`
    erst nach erfolgreichem Linkaufbau (bzw. `EEXIST` bei der Migration).
- macOS-CLI-Verlinkung (`CLIInstallation`):
  - Prüft Ziel- und Benutzerverzeichnisse durchgängig ohne vorab ausgeführtes
    `realpath` auf Kandidatenkomponenten und lehnt weltbeschreibbare
    Zielverzeichnisse auch mit gesetztem Sticky-Bit ab.
- CLI (`tagx`) und Core:
  - Plattformunabhängige Zählung geänderter Felder in `tagx parse --apply` /
    `tagx apply --apply` ohne `NSObject`-Bridging (korrekte Feldzahlen auch
    unter Linux).
  - `EbookTool.readCover(url:format: nil)` reicht das erkannte Subformat an
    Calibre weiter, auch bei abweichender Datei- oder Symlink-Endung.
  - `tagx cover convert` prüft alle Eingabepfade vorab (einheitlich Exit `64`
    bei fehlenden Dateien); `cover convert` und `cover from-folder` verhalten
    sich bei Stapelfehlern in Text- und `--json`-Ausgabe identisch.
  - Zentrale Fehlerformatierung (`describeCLIError`) liefert bei
    `ValidationError` den eigentlichen Fehlergrund in `parse`, `apply`,
    `cover convert` und `cover from-folder`.
  - `tagx lyrics set` und `lyrics clear` erfassen reine `.lrc`-Sidecar-Backups
    korrekt in `backupCreated`.
  - `tagx capabilities` nutzt direkt `EbookTool.calibreAvailable` und
    `CoverTools.isConversionAvailable` (inkl. `/usr/bin/magick` unter Linux)
    und meldet fehlende `PDFValidator`-Ordner konsistent als `unavailable`.
  - Dynamische Katalogprüfung gegen `Tagx.configuration.subcommands`,
    korrigierte `--fail-on warning|hint`-Referenz in `docs/cli-agents.md`,
    `INSTALL OK:` wieder als letzte Erfolgszeile in `install.sh`, enge
    Job-Berechtigungen im Appcast-Workflow, isoliertes `XDG_CONFIG_HOME` im
    Linux-Installer-Test sowie vereinheitlichte Fehlertexte im Linux-Frontend.

## 0.55.0 — 2026-12-14

- Offizielle CLI-Auslieferung (`tagx`) auf macOS und Linux:
  - macOS bündelt `tagx` signiert und notarisiert in `TagExplosion.app/Contents/MacOS/tagx`
    gegen dieselben gebündelten TagLib-Bibliotheken; beim regulären Start aus
    `/Applications` (auch nach Sparkle-Updates) richtet die App automatisch und
    sicher ohne Rechteerhöhung einen Symlink im ersten beschreibbaren
    Standard-PATH-Ordner (`/usr/local/bin`, `/opt/homebrew/bin` oder `~/.local/bin`)
    ein, ohne fremde Dateien zu überschreiben. Status, Neuinstallation und
    Entfernung sind unter „Einstellungen → Kommandozeile (tagx)“ einsehbar.
  - Linux bündelt `usr/bin/tagx` neben `tagx-engine` im AppImage (Multi-Call
    über den Symlink `tagx` via `ARGV0` oder explizit `--tagx`, inklusive
    FUSE-freiem Betrieb). `Linux/install.py` verlinkt `~/.local/bin/tagx`
    (abschaltbar mit `--no-cli`) und verifiziert die gestagte Kopie vor dem
    atomaren Wechsel erneut; bestehende Installationen erhalten den Link nach
    dem Update beim nächsten App-Start.
- Verbesserungen gezielt für KI-Agenten und Skripte:
  - Neuer Befehl `tagx capabilities --json` beschreibt Version, Plattform,
    gebündelte Validatoren, externe Werkzeuge, Umgebungsvariablen, Exit-Codes,
    Formate und alle 52 ausführbaren Befehlspfade maschinenlesbar.
  - Durchgängige `--json`-Unterstützung auf allen 52 Befehlspfaden mit
    einheitlichem Ergebnismodell (`schemaVersion: 1`, `backupCreated` aus
    tatsächlicher Sicherung), `--dry-run` für `tagx set`, strukturiertes
    `lookup --privacy --json`, eingebettete Release-Version aus `VERSION` und
    begrenztes `stdin` ohne TTY-Blockade für `chapters set` / `lyrics set`.
  - Automatische Erkennung des gebündelten KoSIT-Prüfers in `validate-xrechnung`
    sowie von KoSIT und veraPDF in `validate-invoice` (optional überschreibbar
    über `--bundle`/`--pdf-bundle` bzw. `TAGX_VALIDATOR_BUNDLE`/`TAGX_PDF_VALIDATOR_BUNDLE`)
    sowie `TAGX_MEDIAINFO` als expliziter MediaInfo-Override.
- Neue agentenorientierte CLI-Referenz in [docs/cli-agents.md](docs/cli-agents.md)
  sowie aktualisierte Installations- und CLI-Hinweise in `README.md`,
  `README.de.md` und `docs/linux.md`.

## 0.54.34 — 2026-12-13

- Schreibgeschützte Container-Formate (`avi`, `mov`, `au`, `ogv`, `aac`) öffnen
  ohne installiertes `mediainfo` anhand ihrer Dateisignatur; beschädigte
  TagLib-Videoformate (`mkv`, `webm`, `m4v`, `3gp`, `3g2`) bleiben als Fehler
  erkennbar.
- Manuelle Rückänderungen nach einem fehlgeschlagenen Rücklesen bleiben als
  ungespeichert markiert und gehen beim Schließen oder „Alle speichern“ nicht
  verloren.
- E-Book-Cover- und Serien-Fähigkeiten nutzen durchgehend das erkannte Format;
  ordnergescannte KF8-Dateien mit `.mobi`-Endung werden beim Laden verfeinert,
  und schreibgeschützte E-Books sperren die Cover-Auswahl.
- Linux-Einstellungen speichern alle Optionen gemeinsam mit Synchronisierung,
  halten Fehler und Updateprüfungen im Dialog und brechen laufende
  Technikabfragen bei geändertem MediaInfo-Pfad ab.
- `tagx parse` weist Untertitel, Nur-URL-NFOs und Symlink-Endungsaliase vorab
  ab; die MediaInfo-Pfadprüfung verlangt reguläre Dateien, und der
  ZIP-Inspektor unterscheidet Datei-Öffnungsfehler von Strukturfehlern.

## 0.54.33 — 2026-12-12

- In den Einstellungen unter „Externe Werkzeuge“ lässt sich die MediaInfo-Programmdatei
  wählen. Ein leeres Feld aktiviert die automatische Suche. ([#1](https://github.com/DanielMuellerIR/tag_explosion/issues/1))

## 0.54.32 — 2026-12-08

- „Neu einlesen“ erhält spätere Eingaben. „Alle speichern“ und „Speichern“
  in Konfliktdialogen schreiben sie nach dem Rücklesen. Umbenennen und
  Regelanwendung warten auf aktuelle Dateidaten.
- Serienänderungen an KF8 werden auch bei `.mobi`-Endung abgelehnt.
  Unlesbare Medien erscheinen in der Konsistenzprüfung. Die CLI lehnt
  Inspektordokumente beim Ableiten von Tags aus Dateinamen ab.
- Die 4D-Write-Pro-Vorschau verarbeitet Tabellen robuster. Der Inspektor
  meldet ungültige ZIP-Verzeichnisse einheitlich.
- Linux-Updateangebote warten auf offene Entscheidungen. Ein abgeschlossener
  Download lässt den gerade geöffneten Dialog stehen.

## 0.54.31 — 2026-12-07

- Ein Rücklesefehler nennt die bereits geschriebenen Ziele. „Neu einlesen“
  lädt den gespeicherten Stand, ohne ihn erneut zu schreiben oder spätere
  Eingaben zu verwerfen.
- Die Linux-Dateiliste setzt einen ausgefilterten Auswahlanker beim nächsten
  Umschalt-Klick neu. Änderungen in ausgeblendeten Einträgen bleiben speicherbar.

## 0.54.30 — 2026-12-02

- Automatische Linux-Updateangebote warten, bis der offene Dialog beendet ist.
  Zeitüberschreitungen bei der Inspektion sperren nachfolgende Schreibbefehle nicht.
- Die CLI prüft erkannte Formate auch bei abweichender Endung, meldet
  unlesbare Medien als Fehler und schützt falsch benannte Symlinks beim
  Tag-Export. KF8-Dateien mit `.mobi` bleiben bearbeitbar.
- Der Inspektor erkennt unvollständige ZIP-Inventare und liest lange
  Unicode-Namen aus GNU-TAR. Vorschauen erhalten BAM-Textumbrüche,
  die Zuordnung zusammengeführter Tabellenspalten und Kapiteltexte neben
  langen Zusammenfassungen.

## 0.54.29 — 2026-12-02

- Linux prüft einen eigenen signierten Updatekanal. Vor dem Paketwechsel
  müssen Herausgebersignatur, Größe, Prüfsumme und Paketidentität stimmen.

## 0.54.28 — 2026-12-02

- Loses 4D-Write-Pro-XHTML öffnet beim direkten Auswählen mit passender,
  fehlender oder falscher Endung schreibgeschützt im Inspektor.
  `tagx inspect` zeigt Metadaten, Layout, 4D-Ausdrücke, Text und Bildverweise.

## 0.54.27 — 2026-12-02

- 4D Write Pro und BAM-Dokumente haben eine schreibgeschützte
  Seitenvorschau auf macOS und Linux. Sie zeigt Text, Tabellen sowie
  Kopf- und Fußzeilen und lädt beim Öffnen des Vorschautabs.

## 0.54.26 — 2026-12-02

- Falsch benannte Symlinks bleiben geschützt. Umbenennungen prüfen den
  Dateistempel unmittelbar vor jedem Umzug. Der Regelimport überspringt
  Cloud-Platzhalter.
- Der Inspektor begrenzt die TagLib-Textübernahme, meldet abgeschnittene
  Felder und lehnt ungültige Seitenparameter ab. Beim Blättern bleibt
  die Seitengröße in beiden Apps gleich.

## 0.54.25 — 2026-12-02

- Die explizite Dateiauswahl erkennt gängige Audio-, Video-, Bild-,
  Dokument-, E-Book- und Textformate auch mit fehlender oder falscher
  Endung. Typisierte Leser liefern bei solchen Dateien die Metadaten
  schreibgeschützt in beiden Apps und in den lesenden CLI-Befehlen.

## 0.54.24 — 2026-12-02

- BAM-Dokumente öffnen schreibgeschützt mit Vorlagenstatus, Seitenlayout,
  Referenzen und aufgezeichneten Werten. Eingebettete 4D-Write-Pro-Dokumente
  und Bilder werden erst beim Öffnen eines Mitglieds dekodiert.

## 0.54.23 — 2026-12-02

- `.wwwoerter`-Begleitdateien in ZIP und TAR+XZ zeigen Manifest, Audio- und
  Alignment-Daten, filterbare Tabellen und Zusammenfassungen. Eingebettete
  EPUBs und ihre Cover öffnen sich schreibgeschützt im selben Inspektor.

## 0.54.22 — 2026-12-02

- 4D Write Pro öffnet auch mit fehlender oder falscher Endung im
  schreibgeschützten Inspektor. Er zeigt Dokumentmetadaten, Layout, 4D-Ausdrücke,
  Text und ein Bildinventar mit Vorschau für eingebettete Rasterbilder.

## 0.54.21 — 2026-12-02

- Ein gemeinsamer Inspektor zeigt Metadaten, Textvorschauen und filterbare
  Tabellen auf macOS und Linux. Eingebettete Bilder öffnen schreibgeschützt
  mit Rücknavigation. Änderungen an der Quelldatei machen die Ansicht veraltet.
- `tagx inspect` liefert dieselben Informationen als Text oder JSON, auch für
  einzelne Abschnitte, Tabellenseiten und eingebettete Mitglieder.

## 0.54.20 — 2026-12-02

- Beim expliziten Öffnen erkennt die App PDF, häufige Rasterbilder,
  Rechnungs-XML und Kodi-NFO mit fehlender oder falscher Endung. Diese
  Dateien bleiben auch bei Umbenennung, Sidecars und Tag-Archiven geschützt.
- Ordnerscans filtern weiter nach Endung. Dateiproben überspringen bekannte
  Cloud-Platzhalter und melden sie bei expliziter Auswahl.

## 0.54.19 — 2026-12-02

- Distributionsdateien landen unter `dist/` (macOS) und `dist/linux/`
  (Linux). Das lokale macOS-App-Bundle liegt unter `build/macos/`.

## 0.54.18 — 2026-12-02

- Linux aktualisiert den Dateistand und die Abbrechen-Schaltfläche nach der
  Validierung und nach dem Übernehmen von Tags aus Dateinamen. Beim Schließen
  bleibt die Rückfrage auch erreichbar, wenn der Worker inzwischen in den
  Wiederherstellungszustand gewechselt ist.
- Der Online-Lookup gibt Redirect-Antworten ohne Ziel zurück und respektiert
  eine ausdrückliche Proxy-Ablehnung auch bei einem späteren Timeout.
- Identische Validator-Quellarchive bleiben bei erreichtem Hardlink-Limit unter
  ihren Versionsnamen erhalten. Weitere Exemplare können die nächste Datei teilen.

## 0.54.16 — 2026-11-21

- Regeln speichern genau die zuvor bestätigte Vorschau. Alte Sicherungen
  lassen sich auch bei schreibgeschützten Dateirechten wiederherstellen.
- Der Online-Lookup verwendet unter macOS die Systemeinstellungen für
  automatische Proxy-Erkennung. Bereits begonnene Übertragungen werden
  bei einem Zeitlimit nicht über einen zweiten Weg wiederholt.
- Linux meldet hängende Update-Vorbereitungen und hält die Schließoption
  nach bestätigtem Verwerfen erreichbar. Abgebrochene Cover-Suchen zeigen
  den endgültigen Zustand.

## 0.54.15 — 2026-11-21

- Die HTTP-Loopback-Tests beenden ihre Testserver mit einer festen Frist.

## 0.54.14 — 2026-11-21

- Der Online-Lookup begrenzt den Empfang einschließlich Weiterleitungen unter
  macOS und Linux. macOS wertet die Systemproxyregeln für jedes Ziel aus.
- Der ZIP-Neuaufbau lehnt widersprüchliche Verzeichnisenden ab.

## 0.54.13 — 2026-11-21

- Nach der Regelplanung prüft die App erneut die Editorzeilen und unter Linux
  zusätzlich Sitzung und Revision. Ein unpassender Lesestand nach einem
  Datei-Schreibvorgang wird als Fehler gemeldet.
- Die optionalen Rechnungs-Laufzeittests prüfen ihre Eingaben vor dem Start.
  Ruff prüft die Python-Skripte in CI.

## 0.54.12 — 2026-11-21

- Dokumentation und Versionshinweise unterscheiden Quellstände und
  veröffentlichte Builds. CI prüft relative Markdown-Links und Übersetzungen.
- Tests für Rechnungen, E-Books und Editorabläufe sind nach Szenarien gegliedert.

## 0.54.11 — 2026-11-21

- macOS: Einheitliche Stapel-Ansichten. Die Regelvorschau wird im Hintergrund
  erstellt und vor dem Anwenden mit den aktuellen Eingaben abgeglichen.
- Linux: Der Editor wartet beim Verwerfen auf die Bestätigung des Workers.
  Die letzte Medienanalyse wartet beim Schließen auf das Ende des Werkzeugs.
- Die Desktop-Editoren verwenden einen nach Medienart typisierten Zustand.

## 0.54.10 — 2026-11-21

- Beim Neuaufbau werden unvollständige ZIP- und ZIP64-Verzeichnisse erkannt.
- Archivberichte behalten die beschreibbare Swift-Tupelliste für Fehler und
  bieten zusätzlich typisierte Fehlerdetails.

## 0.54.9 — 2026-11-21

- App-Bundle, Signierung und DMG-Erstellung haben getrennte Build-Schritte.
  Die Optionen und Namen der Auslieferungsdateien bleiben erhalten.
- Die KoSIT- und veraPDF-Pakete teilen Prüfmechanismen für Downloads,
  Lizenzhinweise und Manifeste. Beide Paketprüfungen bleiben eigenständig.

## 0.54.8 — 2026-11-21

- Linux: Das native Verwerfen-Menü öffnet die Bestätigung und verwirft
  Editorentwürfe. Tastaturaktionen melden Fehler einmal. Playlists werden am
  bestätigten Pfad geschrieben.
- Linux: Oberfläche, zugängliche Namen und Engine-Meldungen verwenden dieselbe
  Sprachwahl. Die Dateiliste behält unveränderte Zeilen und reagiert auch bei
  großen Auswahlen auf Änderungen.
- Unterbrochene Engine-Anfragen werden aufgeräumt. Lesetimeouts lassen den
  Worker verfügbar. Die Update-Installation hält und löst die Workersperre
  unabhängig vom Fensteraufruf.
- Desktop-Dateileser lassen andere Aufträge weiterlaufen. Stapel-Edits werden
  vor der Übernahme vollständig vorbereitet. App-Einstellungen sind separat
  testbar.

## 0.54.7 — 2026-11-21

- Regelplanung, Regeldateien und Textoperationen sind getrennt. Reguläre
  Ausdrücke werden pro Plan vorbereitet. Bestehende Regeldateien bleiben lesbar.
- Archivexport, Import und Zielprüfung sind getrennt. Fehlermeldungen gehören
  zum Ergebnisvergleich. Bestehende Archive und die CLI-Ausgabe bleiben gültig.

## 0.54.6 — 2026-11-21

- Beide Rechnungsbefehle teilen die Ausführungslogik. `validate-invoice`
  akzeptiert `--pdf-bundle` und behält die Suche neben dem KoSIT-Paket bei.
- Fehler in veraPDF-Berichten nennen die betroffene Prüfgruppe.
- ExifTool-Gruppen behalten ihre Reihenfolge auch bei eingerücktem JSON und
  gemischt kodierten Metadaten.

## 0.54.5 — 2026-11-21

- Die Online-Suche begrenzt Metadaten- und Bildantworten beim Empfang. Der
  Linux-Transport liest bei Weiterleitungen nur die Antwort-Header und
  übermittelt dienstspezifische Zugangsdaten nur an deren Ursprung.

## 0.54.4 — 2026-11-21

- Dokumentarchive prüfen entpackte Blocklängen, Prüfsummen und die vollständige
  Übernahme des ZIP-Verzeichnisses vor dem Austausch.
- Atomare Schreibwege prüfen effektive Rechte und synchronisieren die geprüfte
  Kopie vor dem Austausch. Automatische Archivkopien ohne Hardlinks werden
  blockweise geschrieben.
- TagLib- und QPDF-Adapter behandeln ungültige Eingaben und Fehler an der
  C-Schnittstelle. Das Auflösen von PDF-Anhängen nutzt Objektidentitäten.
- Externe Werkzeuge erhalten einen eigenen leeren Eingabekanal. Prozesssignale
  und Exitcodes sind getrennt, beim Abbruch wird die Prozessgruppe bereinigt.

## 0.54.3 — 2026-11-09

- Linux: Erste Kapitel und synchronisierte Liedtextzeilen lassen sich wieder
  hinzufügen; NFO-Stapelbewertungen behalten ihren Texttyp.
- Stapel-Coverkonvertierungen halten die Desktop-Engine während der Arbeit
  erreichbar. Abbruch und zwischenzeitliche Änderungen verhindern eine veraltete
  Übernahme; der externe Bildprozess lässt sich abbrechen.
- Dateiargumente eines Linux-Zweitstarts werden im Arbeitsverzeichnis dieses
  Aufrufs aufgelöst.
- Dateibasierte Linux-Signierschlüssel werden beim signierenden Paketbau lesend
  eingebunden. Widersprüchliche Schlüsselquellen werden vor dem Bau abgewiesen;
  andere Bauarten benötigen keine Schlüsselweitergabe.
- Die Coveranalyse wird pro Beschreibung nur einmal ausgeführt.

## 0.54.2 — 2026-11-08

- ExifTool unter Arch-basierten Distributionen auch dann finden, wenn das
  Startmenü den Perl-Werkzeugordner nicht im Suchpfad hat.

## 0.54.1 — 2026-11-08

- Lange Prüfmeldungen unter Linux in lesbaren Blöcken mit Schweregrad,
  Fehlercode und aufklappbarer Fundstelle anzeigen. Ergebnisdialoge öffnen
  am Anfang des Berichts.

## 0.54.0 — 2026-11-08

- Linux-Desktopclient mit Rust/Tauri und lokaler WebKit-Oberfläche: Datei- und
  Stapelbearbeitung, Cover, Kapitel/LRC, Technikdaten, Bilder, E-Books,
  Dokumente, Sidecars, Playlists und E-Rechnungsanzeige/-prüfung.
- Gemeinsame Swift-Anwendungsschicht für Mac und Linux. Lade-, Speicher-,
  Backup-, Konflikt- und Regelabläufe werden von beiden Oberflächen verwendet.
- Linux-PDF-Adapter über QPDF und Cover-Konvertierung über ImageMagick.
  Linux-Prüfpaket mit eigener, inventarisierter Java-Laufzeit.
- AppImage, Benutzerinstallation und signierte Updates aus GitHub Releases.
  Atomarer Paketwechsel mit erhaltener voriger Version; Lizenzhinweise und
  passende Bibliotheks-/Prüferquellen gehören zur Distribution.
- Linux-GUI- und IPC-Prüfungen sowie bestehende Mac-Regressionen.

## 0.53.2 — 2026-10-16

- Eigene vollständige MIT-Lizenz im Bundle mitliefern; Auslieferungsprüfung
  verlangt auch unveränderte eigene und Drittanbieter-Lizenzhinweise.
- Primäres CII-Dokument für das hybride XRechnung-Referenzprofil verlangen.
  Ein gültiges UBL-XML wird weiterhin getrennt bestätigt, erhält aber keinen
  unzutreffenden Erfolg für diesen Hybridträger.
- Die zulässige zusätzliche UBL-Darstellung `factur-xubl.xml` berücksichtigen.
  Andere Namen und doppelte primäre Rechnungen bleiben Fehler. Der Bericht
  kennzeichnet Regeln und Inhaltsgleichheit des Zusatzdokuments als ungeprüft.

## 0.53.1 — 2026-10-16

- Zusätzliche, über ihren MIME-Typ als XML deklarierte Rechnungsanhänge auch
  bei abweichender Dateiendung erkennen. Ein zweites Rechnungsdokument kann
  dadurch nicht mehr allein mit einem `.txt`-Namen die Hybridprüfung umgehen.
- Hybrid-Abnahme um alle fünf aktuellen Profile und XRechnung ergänzt.

## 0.53.0 — 2026-10-16

- Tatsächlich erzeugte XML-/PDF-Quellen-ZIPs vor Bündelabschluss portabel
  entpacken und gegen die mitgelieferten Komponenten prüfen. Fehlende Quellen,
  Versionskonflikte und unsichere ZIP-Einträge verhindern die Auslieferung.
- Der Release-Abschluss prüft zusätzlich das notariserte DMG und die darin
  enthaltene App samt beider Quellenpakete. Eigene Mounts werden gezielt gelöst.
- Sparkle-Publikationsworkflow am konkreten Release-Tag ausführen und beide
  passenden Quellenpakete vor der Feed-Erzeugung prüfen. Die Änderung allein
  veröffentlicht kein Release und keinen Feed.

## 0.52.0 — 2026-10-16

- Hybride Rechnungen lokal mit veraPDF 1.30.3 auf PDF/A-3a, 3b, 3u oder 4f
  prüfen. XML, PDF/A und Einbettung erhalten getrennte Ergebnisse in App,
  Bericht und allgemeinem CLI-Befehl `validate-invoice`.
- Originale PDF-Schnappschüsse, XMP-Erweiterung, eindeutige Rechnungsanhänge,
  AF-/Namensbaum-Zuordnung, MIME-Typ, Dateiname und Profil prüfen. Warnungen
  bleiben Warnungen; technische PDF/A-Fehler bestätigen keinen gültigen Träger.
- Privates Java mitbenutzen; kein zusätzlicher Installationsschritt. Gepinntes
  PDF-Lizenzinventar, originale Notices und passendes zweites Quellenpaket
  werden vor der Bündelung verbindlich geprüft.
- Sichtbaren Inhalt, Signaturen und steuerliche Voraussetzungen ausdrücklich
  als ungeprüft ausweisen. Gewährleistungshinweis gilt auch für PDF-Ergebnisse.
- CLI-Hilfe präzisiert: Exit 124 für Zeitüberschreitung gehört zur gemeinsamen
  Ausgabe; die kompatible Prototyp-Ausgabe behält Exit 1.

## 0.51.0 — 2026-10-16

- Alle fünf aktuellen ZUGFeRD-2.5.2-/Factur-X-1.09.2-Profile mit eigenen
  D22B-Schemata, originalen Schematron-Regeln und Codelisten lokal prüfen.
  App und allgemeiner CLI-Befehl `validate-invoice` nutzen denselben Dienst.
- Profilabhängige Prüfkette und Regelmetadaten; reduzierte Profile und die
  Mehrdeutigkeit der Dokumentversion stehen ausdrücklich am Ergebnis.
  Nichtfatale Factur-X-Warnungen bleiben sichtbar und verhindern keinen Erfolg.
- Lizenzinventar und verpflichtendes Quellenpaket um 40 technische
  Originaldateien erweitert; Apache-Lizenz und FeRD-/CEN-/DIN-Nutzungshinweis
  mitgeliefert. Norm-PDFs, Spezifikationstabellen und Logos werden nicht verpackt.
- Grundprüfung für MINIMUM korrigiert: eine nicht vorhandene
  Steueraufschlüsselung wird nicht mehr als Steuerbetrag null behandelt.

## 0.50.0 — 2026-10-16

- XRechnung in der App prüfen: XML-Ansicht und PDF-Rechnungstab erhalten eine
  gemeinsame Prüfleiste mit Fortschritt, Abbruch, klaren Ergebniszuständen und
  sichtbarem Gewährleistungshinweis. Die bisherige Grundprüfung bleibt getrennt.
- Prüfbericht mit Meldungsstufen, Regelcodes, eindeutigen Feldbezeichnungen,
  Original-Fundstellen, Prüfschritten und Regelstand; Kopieren und sicherer
  Textexport einschließlich vollständigem Hinweis und Quellenprüfsummen.
  Rechnung, Symlinks und Hardlinks darauf sind als Exportziel geschützt.
- Dateiwächter und Auswahlrevision verwerfen überholte Ergebnisse. Anzeige und
  Prüfung verwenden bei der Prüfaktion denselben frischen Quellstand.
- Geprüfte private KoSIT-/Java-Laufzeit samt Lizenzen im App-Build; passendes
  Quellen-ZIP wird mit erzeugt. Der Paketcache bleibt außerhalb der Swift-
  Release-Bereinigung erhalten. Der Mindestversions-Check erfasst auch Java.
- Eigene Prüfbeschriftungen und Gewährleistungshinweise auf Deutsch/Englisch.
  PDF/A-/Einbettungsprüfung und weitere E-Rechnungsprofile folgen getrennt.

## 0.49.0 — 2026-10-16

- Gemeinsamer Rechnungsvalidierungsdienst mit unveränderten XML-Quelldaten
  für Anzeige und Prüfung. Auch PDF-Anhänge werden aus einem konsistenten
  Träger-Schnappschuss gelesen; Quellen und Ergebnisse sind über SHA-256 und
  Dateistand verbunden. Veraltete oder überholte Ergebnisse werden verworfen.
- Versionsgebundene XRechnung-Profile und Prüfung des tatsächlichen JAR-,
  Regel- und Runtime-Inhalts gegen das freigegebene Inventar. Abbruch,
  Zeitüberschreitung, Teilprüfung und technische Fehler bleiben eigene Zustände.
  Prozessausgabe und Bericht sind begrenzt; JVM-Umgebungsoptionen werden isoliert.
- `tagx validate-xrechnung --format common` ergänzt strukturierte XML-/PDF-
  Ergebnisse samt Gewährleistungshinweis. Die bisherige XML-Ausgabe bleibt
  Standard. Terminal-Abbruch beendet auch das Java-Kind. PDF/A und hybride
  Einbettung bleiben ausdrücklich ungeprüft; eine erfolgreiche XML-Prüfung
  im PDF wird als Teilprüfung ausgewiesen. Die App-Oberfläche folgt getrennt.

## 0.48.1 — 2026-10-16

- Lizenz- und Quellenbasis für das KoSIT-/Temurin-Prüfpaket umgesetzt:
  tatsächlicher Java-Code inventarisiert, Original-Notices/Lizenztexte erhalten
  und passende Java-, OpenJDK- und Regelquellen mit dem Binärstand verbunden.
- Die Probe-Verpackung prüft jetzt Lizenzen, Quellen, Runtime, Regeln und JAR
  vor Signierung. Fehlende Notices, fehlende Quellen oder ungeprüfte Änderungen
  blockieren den Paketbau. Ungenutzte KoSIT-Daemon-Webressourcen entfallen.
- Weitere Meilensteine für App-Integration, ZUGFeRD/Factur-X, Peppol, PDF-Prüfung
  und reguläre Distribution dokumentiert. Die native App hat noch keine
  vollständige Rechnungsvalidierung.

## 0.48.0 — 2026-10-16

- Separater CLI-Prototyp `tagx validate-xrechnung`: XRechnung-XML lokal mit
  KoSIT gegen XSD, EN-16931- und XRechnung-Schematron prüfen. Strukturierte
  Ergebnisse unterscheiden bestandene, fehlgeschlagene und nicht unterstützte
  Prüfungen; ein Werkzeugfehler bestätigt niemals eine Rechnung.
- Reproduzierbares Prüfpaket mit gepinnten Downloads, SHA-256-Prüfung und
  privater Temurin-Laufzeit. Signierte App-Hülle zur Untersuchung der
  Auslieferung ohne zusätzliche Java-Installation; die reguläre App enthält
  die Funktion noch nicht. Verpackungsnachweis und offene Integrationsarbeit:
  [KoSIT-Prototyp](knowledge/xrechnung-kosit-prototyp.md).
- Hinweise zum Prüfumfang sowie zum Gewährleistungs- und Haftungsausschluss
  in Text-/JSON-Ergebnissen und Dokumentation ergänzt. Zwingende gesetzliche
  Haftung bleibt unberührt.

## 0.47.7 — 2026-10-13

- Anzeige, Export, Einzel-/Stapeleditor und Cover-Werkzeuge wählen das Frontcover
  nach Bildtyp. Online- und Ordner-Cover ersetzen dasselbe Bild; Booklets und
  andere typisierte Bilder bleiben auch beim Entfernen des Covers erhalten.
- Archivimporte laden separat geöffnete XMP-Editoren neu, wenn ihre Sidecar
  zu einem erfolgreich geschriebenen Archiveintrag gehört.
- Exporte und automatische Backups lehnen gemeinsame Schreibziele vor dem
  Anlegen der Sicherung ab. Zwei Bilder mit derselben XMP-Sidecar erzeugen
  dadurch kein scheinbar erfolgreiches, nicht wiederherstellbares Backup.

## 0.47.6 — 2026-10-11

- EPUBs mit externen XML-Entities werden beim Öffnen und vor dem Schreiben
  abgelehnt. Lokale Dateien können dadurch nicht als Metadaten eingelesen werden.
- Online-Cover ersetzen das vorhandene Frontcover anhand seines Bildtyps.
  Booklets und andere eingebettete Bilder bleiben erhalten.
- Archivimporte laden auch nach Bild-Einträgen mit XMP-Sidecar die richtigen
  geöffneten Dateien neu.
- Überlappende Bestandskapitel und leere SYLT-Frames mit Sprache lassen sich
  sichern und wiederherstellen. Solche Bestände blockieren das automatische
  Backup vor einem Stapel-Speichern nicht mehr.
- Gezielte Regressionstests und Archiv-Dokumentation ergänzt.
  Prüfbericht: [Code-Review 2026-10-11](docs/CODE-REVIEW-2026-10-11.md).

## 0.47.5 — 2026-10-07

- Der Finder-Layoutschritt beim DMG-Bau adressiert das eingehängte Volume als
  Finder-Ordner. Ein roher AppleScript-Alias scheiterte bei `open` mit Fehler -1708.

## 0.47.4 — 2026-10-06

- Speichern bestätigt noch fokussierte Eingaben. Ungültige Entwürfe verhindern
  das Schreiben; gemischte Stapelwerte und spätere Eingaben bleiben erhalten.
- Reine Tagänderungen lassen Kapitel-Unterframes stehen. SYLT behält seine
  eigene Sprache, auch bei unbekannter Sprache und neu angelegten ID3-Tags.
- Archivschema 5 sichert Audio-Kapitel, synchronisierte Lyrics und beide
  Lyrics-Sprachen. Alte Archive verändern diese nicht gesicherten Felder nicht.
- Archivimporte berücksichtigen tatsächliche XMP-Schreibziele bei Freigabe,
  Dublettenprüfung und Schutz vor zwischenzeitlichen Dateiänderungen.
- XML-Bearbeitung lehnt defekte und externe Deklarationen ab, erhält gewöhnliche
  interne Entities und umgeht zwei Abstürze in FoundationXML unter Linux.
  ZIP-Metadaten und Cover werden mit begrenzter Entpackungsgröße gelesen.
- Office-Beziehungsziele folgen Paket-URIs; EPUB 2 erhält passende Metadaten;
  XSPF berücksichtigt `xml:base`. Nicht speicherbare AZW3-Serienänderungen
  werden vor dem Schreiben abgelehnt.
- Widerrufene Online-Freigaben stoppen weitere Ergebnisübernahme und Coverabrufe.
  MusicBrainz-Jahresfilter verwenden die richtigen Suchfelder. Online-Cover
  erhalten andere eingebettete Bilder; Stapelaktionen beachten Formatfähigkeiten.
- Quick Look verwirft überholte Leseergebnisse und leert die vorige Ansicht.
  Der Stapel-Editor zeigt vollständig lesbare Aktionsbeschriftungen.
- NUL in Audiometadaten wird vor dem Schreiben abgelehnt. CLI-Änderungszahlen
  zählen tatsächliche Zielfelder; exportierte GIF/WebP/BMP-Ordner-Cover werden
  wieder gefunden.
- Der portable macOS-14-Build verwendet TagLib 2.3.2 mit MP4-Kapiteln und
  Matroska-Unterstützung. DMG-Aufräumen betrifft nur das eigene Volume;
  Cachepfade mit Sonderzeichen und GUI-Test-Prozessbesitz sind abgesichert.
- Dokumentation, Lizenzangaben und gezielte Regressionstests aktualisiert.
  Prüfbericht: [Code-Review 2026-10-06](docs/CODE-REVIEW-2026-10-06.md).

## 0.47.3 — 2026-10-06

- Mehrzeilige Calibre-Klappentexte behalten unformatierte Zeilen mit Doppelpunkt
  vollständig beim Lesen und beim Wiederherstellen aus einem Archiv.
- Coverfreie Calibre-E-Books lassen sich mit dem standardmäßig exportierten
  leeren Coverzustand unverändert importieren. Erforderliche, nicht unterstützte
  Coverlöschungen werden weiterhin vor allen Archivmutationen abgelehnt.
- Der abschließende Ausgabezeilenumbruch wird nicht mehr an skalare
  Metadatenwerte angehängt; unveränderte Sprachwerte lösen keinen Schreibvorgang aus.

## 0.47.2 — 2026-10-05

- Die Quick-Look-Erweiterung enthält das von SwiftPMs nativem Bausystem
  erwartete main-Symbol. Der tatsächliche Erweiterungseinstieg bleibt
  NSExtensionMain. Damit lassen sich App und Tests auch dort sauber linken.

## 0.47.1 — 2026-10-05

- Calibres lokalisierte Cover-Statuszeile wird vom Metadatenteil getrennt.
  Ein unveränderter Archivexport/-import erhält dadurch den Buchtext.
- Der Installer räumt eigene Haupt- und Hilfssperren auch bei einem Abbruch
  während des Neuerwerbs auf; fremde Sperren bleiben erhalten.
- Finder-Dienst mit Mehrfachauswahl und installierte EPUB-Vorschau im echten
  Lauf geprüft. Für MP3 wählt macOS hier seine Systemvorschau; die Beschreibung
  verspricht deshalb keinen generellen Ersatz der Inhaltsvorschau mehr.

## 0.47.0 — 2026-10-04

- Quick Look zeigt Tags, technische Audiodaten, Kapitel und Cover für native
  Audio-/MP4-/Matroska-Formate und EPUB. Die Erweiterung liest ausschließlich
  lokal und verändert keine Dateien.
- Der Finder-Dienst „In Tag Explosion öffnen“ übernimmt einzelne Dateien,
  Mehrfachauswahlen und Ordner in die vorhandene Fensterverwaltung.
- SwiftPM und `build.sh` bauen die Erweiterung ohne Xcode-Projekt. Der
  Release bündelt und signiert ihre TagLib-Bibliotheken im Erweiterungsbundle;
  die Mindestversionsprüfung berücksichtigt auch alle Erweiterungen.

## 0.46.98 — 2026-10-04

- EPUB-Schnappschüsse lesen Felder und Cover aus derselben geöffneten OPF.
  Auch die Prüfung nach dem Schreiben teilt diesen Archivzugriff.
- Gemeinsame EPUB-Änderungen aktualisieren die OPF nur einmal; unveränderte
  ZIP-Einträge werden ohne erneute Kompression übernommen. Ein Tag-/Covertausch
  mit geändertem Bildformat benötigt zwei statt drei Archivdurchläufe.
- Calibre liest Felder und Cover in einem Prozess und schreibt beide mit einem
  gemeinsamen `ebook-meta`-Aufruf. Atomarer Austausch, Dateistempel und
  Coverprüfung bleiben erhalten.

## 0.46.97 — 2026-10-03

- Neuerwerb und Übernahme der Installer-Hauptsperre erfolgen unter demselben
  Hilfslock; ein lebender Installer kann keine neu belegte Hauptsperre verlieren.
- MusicBrainz wertet eine Trackliste erst bei passenden Titelzahlen aller Medien
  als vollständig. Der Änderungsplan erhält die tatsächliche Medienanzahl und
  erzeugt aus teilweise gelieferten Mehr-CD-Daten keine widersprüchliche CD-Nummer.

## 0.46.96 — 2026-10-03

- Liedtextsprachen bleiben bei kleingeschriebenen USLT-Beschreibungen erhalten;
  kollidierende normalisierte Property-Schlüssel werden vor dem Schreiben abgelehnt.
- DOCX-Datumsänderungen erhalten lokal anders gebundene Fremdattribute und lösen
  Typ- und Datentyppräfix am tatsächlichen Datumsfeld auf.
- EPUB-Coverentfernung verändert nur das namespacefreie `properties`-Attribut.
- W3CDTF-Zeitzonen sind auf ±14:00 begrenzt; ungenutzte XML-Suche entfernt.

## 0.46.95 — 2026-10-02

- Auch Element-Namensräume werden unter Linux anhand ihrer tatsächlichen
  Präfixbindung aufgelöst. ComicInfo-Felder bleiben dadurch sichtbar, und neu
  angelegte DOCX-Datumsfelder erhalten den vorgeschriebenen Typ.

## 0.46.94 — 2026-10-02

- XML-Attribute werden auch unter Linux sicher nach ihrem Namensraum ausgewählt.
  Der direkte URI-Zugriff der vorherigen Korrektur löste dort einen Absturz
  in FoundationXML aus; die Auflösung erfolgt jetzt am besitzenden Element.

## 0.46.93 — 2026-10-02

- Eingaben während Untertitelverschiebung, Tag-Schichtentfernung und
  Versionswiederherstellung bleiben als ungespeicherte Änderungen erhalten.
  Mehrere neue Fenster bekommen ihre jeweils angeforderten Dateien.
- XML-Metadaten unterscheiden gleichnamige Felder anhand ihres Namensraums.
  Fremde Erweiterungen bleiben erhalten; präfigierte EPUB-/DOCX-Pakete werden
  korrekt ergänzt. Fremde Rechnungsfelder erhalten keine falschen BT-Zuordnungen.
- Liedtextänderungen erhalten LRC-Metadaten einschließlich Zeitversatz sowie
  unterschiedliche USLT-Sprachen. Mehrdeutige USLT-Beschreibungen werden beim
  Tag-Schreiben abgelehnt, bevor die Originaldatei verändert wird.
- Dokumente lehnen ungültige Uhrzeiten ab. Vollständige Online-Treffer für eine
  einzelne CD korrigieren beim Überschreiben veraltete CD-Nummern.
- Der Installer entfernt verwaiste Übernahme-Hilfssperren nicht automatisch,
  damit konkurrierende Installationen keine neu erworbene Sperre verlieren.

## 0.46.92 — 2026-10-02

- Automatische Tag-Backups berücksichtigen jetzt auch den Linux-Fehlercode für
  fehlende Hardlinks auf exFAT. Vorhandene Ziele bleiben geschützt.

## 0.46.91 — 2026-10-02

- Automatische Tag-Backups funktionieren wieder auf Dateisystemen ohne Hardlinks.
  Archive werden dort exklusiv vollständig geschrieben und synchronisiert, bevor
  der Batch beginnt; vorhandene Ziele und Medien-Aliase bleiben erhalten.
- Ein bereits belegter Backupname blockiert den Batch nicht mehr, wenn die nächste
  Namensvariante frei ist.

## 0.46.90 — 2026-10-01

- Deutsche und englische Screenshots für Audio, Bilder und E-Books mit neutralen Beispieldateien und Ablagepfaden erneuert.

## 0.46.89 — 2026-09-12

- Schließen und Beenden sperren jetzt neue Exportaufträge, sobald sie auf
  bereits laufende Exporte warten. Ein später geplanter Export kann dadurch
  nicht mehr nach der letzten Zählerprüfung starten.
- Automatische Tag-Backups werden direkt als vollständige neue Datei
  veröffentlicht. Die frühere leere Namensreservierung erzeugte im
  abgesicherten Modus eine unbrauchbare Papierkorbversion samt Journaleintrag.

## 0.46.88 — 2026-09-10

- `build.sh` wartet vor dem DMG-Layout darauf, dass der Finder das frisch
  eingehängte Volume kennt. Ein direkt nach `hdiutil attach` folgendes
  `tell disk` scheiterte mit „kann nicht gelesen werden" (−1728) und brach
  damit den ganzen Release-Lauf nach der Notarisierung ab.

## 0.46.87 — 2026-09-10

- `tagx cue apply` nennt beim Abbruch die Dateien, die schon geschrieben sind.
  Bisher sah man nur den Fehler zur abbrechenden Datei und wusste nicht, dass
  die Tracks davor bereits geändert waren.
- Die Versionshistorie beschriftet Sicherungen aus einem Archiv-Import mit
  „Import" und aus `tagx chapters set` mit „Kapitel" statt beide mit
  „Speichern". Die Auslöser waren definiert und übersetzt, wurden aber nie
  gesetzt (515 Tests).

## 0.46.86 — 2026-09-10

- Ein Tag-Backup lässt sich jetzt auch bei Audio vollständig zurückspielen.
  Werte, die ältere Werkzeuge hinterlassen haben (etwa ein ReplayGain-Wert
  außerhalb von −60…+60 dB), sichert der Export — der Import lehnte genau sie
  ab, sobald sich die Zieldatei seit dem Export geändert hatte. Für Bilder galt
  die Ausnahme längst.
- Vorschau und echter Lauf stimmen dabei wieder überein: Die Prüfung saß im
  Schreibweg statt in der Eintragsprüfung, deshalb meldete `--dry-run`
  „WOULD CHANGE" und der echte Lauf danach einen Fehler (515 Tests).

## 0.46.85 — 2026-09-10

- Eine Serie für ein PDF wird jetzt überall abgelehnt statt still verworfen.
  Die CLI und der Archiv-Import taten das schon; in der App kamen „Tags aus
  Dateiname" und Batch-Regeln an dem ausgeblendeten Feld vorbei, die Datei
  wurde gesichert und durch eine inhaltsgleiche Kopie ersetzt, und das
  Speichern meldete Erfolg, obwohl der Wert nirgends landete.
- Die Prüfung liegt jetzt im gemeinsamen Schreibweg; die CLI macht daraus
  weiterhin einen Eingabefehler mit Exit-Code 64 (514 Tests).

## 0.46.84 — 2026-09-10

- `tagx playlist export --force` sichert eine vorhandene Playlist jetzt
  wirklich in den Papierkorb. Der Befehl war der einzige ändernde, dem der
  abgesicherte Modus fehlte; die Sicherung in seinem Schreibweg blieb dadurch
  wirkungslos, und `--no-backup` fehlte in seiner Hilfe.
- Der JSON-Export von Tags und der Export der Regeldatei ersetzen ein
  vorhandenes Ziel nicht mehr mit einem direkten Schreibzugriff, sondern über
  denselben Weg wie die übrigen Exporte: Sicherung in den Papierkorb, geprüfte
  Kopie, atomarer Austausch. `tagx export` kennt dafür jetzt `--no-backup`.
- Ein Test hält fest, dass jeder ersetzende CLI-Befehl den abgesicherten Modus
  anbietet (513 Tests).

## 0.46.83 — 2026-09-10

- Wechselt die Auswahl von einem PDF mit E-Rechnung auf eine andere Datei,
  erscheint dort kein E-Rechnungs-Tab mehr mit den Daten des vorigen Dokuments.
  Der abgebrochene Hintergrundleser schrieb sein Ergebnis in den bereits
  umgeschalteten Zustand.
- Die Versionshistorie bleibt nicht mehr bei „Analysiere …" stehen, wenn die
  Auswahl während des Feldvergleichs aufgehoben wird.

## 0.46.82 — 2026-09-10

- Melden zwei Dateien im selben Speicherlauf eine fremde Änderung, erscheint die
  zweite Frage erst, wenn die erste Entscheidung ausgeführt ist. Vorher stand
  sie sofort da, nahm aber keinen Klick an und präsentierte sich nach jedem
  Klick erneut.

## 0.46.81 — 2026-09-10

- Der Zeitversatz für Untertitel startet nicht mehr, während ein Dialog oder
  eine Fensteraktion läuft. Er war der einzige Schreibweg ohne diese Sperre;
  ein in diesem Zeitfenster gestarteter Versatz tauchte in der Entscheidung von
  ⌘W nicht mehr auf, und das Fenster schloss mitten im Umschreiben.

## 0.46.80 — 2026-09-10

- ⌘Q antwortet auch dann, wenn ein Fenster verschwunden ist, ohne sich bei der
  Registry abzumelden. Ein solches Modell kam mit seinen ungespeicherten
  Änderungen weiter in der Fragerunde dran; sein Dialog erschien nirgends, und
  die App ließ sich nur noch über „Sofort beenden" schließen. Die Runde wendet
  jetzt dasselbe Sicherheitsnetz an wie An- und Abmelden.
- Headless-Regression dazu, die ohne den Fix scheitert statt zu hängen
  (134 App-Tests).

## 0.46.79 — 2026-09-10

- Das Öffnen mehrerer Dateien liest wieder wirklich acht Dateien gleichzeitig.
  Die Leser warten auf TagLib, exiftool und mediainfo und belegten dabei
  Threads des Swift-Executors, dessen Breite die Kernzahl ist; auf Maschinen
  mit weniger als acht Kernen lief der Fächer entsprechend schmaler, und die
  übrige Hintergrundarbeit reihte sich dahinter ein.
- Der Kniff dafür liegt jetzt als `BlockingWork` an einer Stelle im Core, mit
  Messwerten und einem Test über `Kerne + 4` gleichzeitige Leser (512 Tests).

## 0.46.78 — 2026-09-10

- `tagx apply` bricht jetzt auch bei E-Books, Dokumenten und NFO-Sidecars ab,
  wenn die Datei sich zwischen Regelplanung und Schreiben geändert hat. Bisher
  las der Schreibweg dieser drei Medienarten die fremde Datei einfach neu ein
  und schrieb die aus dem alten Stand geplanten Werte hinein; Audio und Bild
  prüften den Stempel bereits.
- Regression dazu über alle drei Medienarten (510 Tests).

## 0.46.77 — 2026-09-10

- Der Bild-Schnappschuss (Dateistempel vor und nach dem Lesen, Prüfung der
  XMP-Sidecar) liegt wieder an genau einer Stelle. `tagx apply` baute ihn seit
  0.46.71 selbst nach, um den Lesestand der Regelplanung zu behalten; der
  Core-Schnappschuss nimmt diesen Stand jetzt selbst entgegen. Verhalten
  unverändert (509 Tests).

## 0.46.76 — 2026-09-10

- Auch der Playlist-Export hält Beenden und Fensterschließen auf. Er sichert
  eine vorhandene Playlist in den Papierkorb und ersetzt sie atomar; ⌘Q konnte
  bisher genau dazwischen durchgehen. Damit melden sich alle drei Exportwege
  (Datei-Export, JSON-Archiv, Playlist) einheitlich als laufende Arbeit an.
- Headless-Regression dazu (133 App-Tests).

## 0.46.75 — 2026-09-10

- Auch der JSON-Archivexport hält Beenden und Fensterschließen auf. Er meldet
  sich wie die übrigen Exporte vor seinem Hintergrundauftrag an; ⌘Q antwortete
  bisher sofort und beendete die App mitten im Sammeln und Schreiben.
- Headless-Regression dazu: Die Terminierung bleibt unbeantwortet, bis der
  angehaltene Archivexport fertig ist (132 App-Tests).

## 0.46.74 — 2026-09-09

- Ein laufender Cover-, Kapitel- oder LRC-Export hält Beenden und
  Fensterschließen auf. Der Export meldet sich vor seinem Hintergrundauftrag
  an; ⌘Q antwortet erst nach dem atomaren Austausch statt mittendrin.
- Headless-Regression dazu: Der angehaltene Export bleibt unbeantwortet, bis er
  fertig ist (131 App-Tests).

## 0.46.73 — 2026-09-08

- MediaInfo-Prozessleser laufen auf einer Dispatch-Queue. Blockierende
  Werkzeugaufrufe belegen damit keine Swift-Task-Threads, die für Abbruch
  und weitere Abonnenten benötigt werden. Die Abbruchtests verwenden
  dieselbe Trennung für ihre kontrollierten Hilfsprozesse.

## 0.46.72 — 2026-09-08

- Der Prozess-Abbruchtest wartet zuverlässig auf den Abbruch, statt bei hoher
  CI-Last vorzeitig durch die natürliche Laufzeit seines Hilfsprozesses zu enden.
  Ein unabhängiges Prozesslimit schützt weiterhin vor hängenden Tests.

## 0.46.71 — 2026-09-08

- Bestätigtes Überschreiben löst auch Konflikte mit geänderten oder inzwischen
  angelegten XMP-Sidecars. Weitere Änderungen während des Schreibens bleiben
  geschützt.
- CLI-Regeln bewahren den XMP-Lesestand von der Planung bis zum Schreiben;
  fremde Sidecar-Änderungen werden als Konflikt erkannt.
- Regressionen mit echten Bild-/XMP-Kopien ergänzt: 509 Core-/CLI- und
  130 App-Tests bestehen unter macOS.

## 0.46.70 — 2026-09-08

- Code-QA mit 27 geprüften Bereichen und 20 abgeschlossenen Querschnittsfunden
  dokumentiert. Architekturbeurteilung, Teständerungen, Vergleichsmessungen
  und Abschlussprüfung stehen in `docs/CODEQA-2026-09-08.md`.
- Abschlussprüfung: 508 Core-/CLI- und 129 App-Tests unter macOS, 502 Tests
  unter Linux sowie headless Prüfungen der Icon-Generatoren bestanden.

## 0.46.69 — 2026-09-08

- Textbericht und App gruppieren Bibliotheksbefunde einmal, statt sie je
  Gruppe erneut zu durchsuchen. Die Ausgabe für 3.000 Gruppen sinkt bei
  bytegleichem Text von 1,69 s auf 24 ms.

## 0.46.68 — 2026-09-08

- Die Dublettenprüfung berechnet Dauerdifferenzen ohne Ganzzahlüberlauf.
- Berichtstests erzeugen ihre Dateien direkt über den Core; neun zusätzliche
  CLI-Aufrufe entfallen. Unabhängige Berichts- und Fixture-Tests laufen parallel.

## 0.46.67 — 2026-09-08

- Die Bibliotheksprüfung trennt Album- und Interpretenwerte auch bei
  enthaltenen Trennzeichen. Gleiche Anzeigenamen erhalten eindeutige Zusätze,
  damit ihre Befunde getrennt bleiben.
- Unlesbare Dateien stehen auch in der Dateiliste des JSON-Berichts;
  Regelfilter erhalten diese Liste vollständig.

## 0.46.66 — 2026-09-08

- Track- und Disc-Lücken werden aus vorhandenen Nummern ermittelt. Große
  Lücken erscheinen als Zahlenbereiche; falsche Gesamtzahlen bis Int.max
  erzeugen keine Millionen Einträge mehr. Bis 20 fehlende Nummern je Lücke
  bleibt die bisherige Einzelauflistung erhalten.

## 0.46.65 — 2026-09-08

- Der Einzel-Coverexport bestimmt die vorgeschlagene Endung aus den Bildbytes,
  damit eine falsche MIME-Angabe keine PNG-Datei als JPEG beschriftet.

## 0.46.64 — 2026-09-08

- Cover-, Kapitel- und LRC-Export teilen einen sicheren Core-Schreibweg:
  Bytes prüfen, vorhandenen Stand sichern, atomar ersetzen. Neue Ziele
  werden exklusiv angelegt.
- Exporte laufen im Hintergrund; die App zeigt Schreibfehler an.

## 0.46.63 — 2026-09-08

- Bildansichten übernehmen keine Vorschauen oder Roh-Tags abgebrochener
  Ladeaufträge; geänderte Sidecar-Ziele lösen das Nachladen der Gruppen aus.
- Entfernte Zusatzfelder vertragen spätere Zugriffe ihrer bisherigen Bindings.

## 0.46.62 — 2026-09-08

- Kapitel-Felder teilen einen geprüften Array-Zugriff. Bindings einer gerade
  entfernten Zeile lesen Ersatzwerte und schreiben nichts, statt abzustürzen.

## 0.46.61 — 2026-09-08

- Geprüfte Textfelder übertragen nur tatsächliche Eingaben. Fokusverlust
  löscht damit keine gemischten Lautheitswerte einer Mehrfachauswahl.
  Normalisierung, bewusstes Leeren und Neuladen teilen einen getesteten
  Textentwurf; ungültige Eingaben bleiben korrigierbar.

## 0.46.60 — 2026-09-08

- Der Bewertungstest verwendet das echte Binding des Bild-Batch-Editors.
  Die nachgebaute Setter-Logik und ein dadurch redundanter Test entfallen;
  gemischte Werte, Löschen und geänderte Puffer bleiben geprüft.

## 0.46.59 — 2026-09-08

- Die gemeinsame Online-JSON-Konvertierung verwirft Bruchteile und nicht
  darstellbare Ganzzahlen, statt sie abzuschneiden oder umzubrechen.

## 0.46.58 — 2026-09-08

- Der Online-Matcher bereitet Titel einmal vor und verwendet die Zeichenlisten
  für alle Vergleiche wieder. Eine Messung mit 300 Dateien und 300 Titeln
  sinkt bei bytegleichen Zuordnungen von 300 auf 73 ms.
- Unabhängige Lookup-CLI-Tests laufen parallel.

## 0.46.57 — 2026-09-08

- Die Online-Auswahl verwirft verspätete Details, Cover und Fehlermeldungen.
  Ihr Ladezustand ist unabhängig von SwiftUI auf Antwortreihenfolgen testbar.
- Kandidaten werden einmal geladen und teilen den Ratenbegrenzer der Suche.
  Nachträglich aktivierte Cover werden geladen; währenddessen ist die
  Übernahme gesperrt.

## 0.46.56 — 2026-09-08

- Online-Antworten vertragen doppelte Header-Schreibweisen und übergroße
  Trackanzahlen. Der Dauervergleich prüft die Differenz ohne Überlauf.

## 0.46.55 — 2026-09-08

- Online-Parser prüfen Dauern vor der Umrechnung und behandeln übergroße
  Werte ohne Prozessabbruch. AcoustID-Bewertungen bleiben zwischen 0 und 100.
- Discogs-Zeitangaben mit leeren oder negativen Komponenten bleiben ungültig.

## 0.46.54 — 2026-09-08

- Beim Nachladen einer Online-Trackliste entscheidet die Recording-ID über
  die AcoustID-Zuordnung. Die Position greift nur ohne bekannte ID.

## 0.46.53 — 2026-09-08

- Drag-and-drop erhält die Dateireihenfolge trotz unterschiedlich schneller
  Antworten der Datenanbieter.
- Eine erneut installierte Fensterbrücke übernimmt keine Dateien, die für
  ein neues Fenster vorgemerkt sind, und beendet dessen Anforderung nicht.
- Unabhängige Fenstertests laufen parallel; die gemeinsame Wartehilfe ersetzt
  eine doppelte Abfrage im Beenden-Test.

## 0.46.52 — 2026-09-08

- Prozess-Abbruchtests teilen die Bereitschaftsabfrage anhand der gestarteten
  PID. Beim unbegrenzt laufenden Werkzeug ersetzt die Prüfung auf tatsächliche
  Beendigung eine knappe Zwei-Sekunden-Annahme.

## 0.46.51 — 2026-09-08

- Rechnungs-Summenprüfung setzt unlesbare optionale Beträge nicht als null
  ein und verlangt vollständig lesbare Dezimalzahlen.
- Ähnliche unbekannte Peppol-Bestellkennungen bleiben unbekannt;
  Bestellköpfe zeigen keine Rechnungs-Termnummern.
- Rechnungs-CLI-Tests prüfen dekodierte JSON-Felder und laufen parallel.
  Zwei Kindprozess-Abbruchtests sind zusammengefasst und tolerieren
  Scheduler-Verzögerungen unter Linux bei weiterhin geprüftem Prozessende.

## 0.46.50 — 2026-09-08

- Cover-Analyse akzeptiert JPEG-/PNG-Ausschnitte ohne Absturz.
- PNG-Metadatenbereinigung lehnt abgeschnittene End-Chunks ab und erhält
  nachfolgende Bytes. Ordnersuche ignoriert Verzeichnisse mit Cover-Namen.
- Cover-Export folgt den tatsächlichen Bildbytes bei widersprüchlichem
  MIME-Type und prüft beim Ersetzen den Dateistempel vor der Sicherung.
- Die Prüfung auf Export-Tempdateien steckt im vorhandenen Roundtrip;
  unabhängige CLI-Cover-Tests laufen parallel.

## 0.46.49 — 2026-09-08

- Die Reparatur fremd kodierter Werkzeugausgaben durchsucht Byteabschnitte
  gezielt je Feld; 10.000 Testzeilen benötigen 21 statt 159 Millisekunden.
- Cache-Tests verzichten auf künstliche Werkzeugpausen; unabhängige
  Prozess- und Abbruchtests laufen parallel.

## 0.46.48 — 2026-09-08

- Nach dem Abbrechen lassen sich dieselben Dateien sofort erneut öffnen.
  Alte Leser geben keine neuen Reservierungen frei und überschreiben keine
  aktuellen Hinweise. Der Fortschritt gehört zum neuen Ladevorgang.
- Ladetests prüfen zusätzlich die Reihenfolge vorzeitig fertiger Dateien
  und erhaltene Bearbeitungspuffer; unabhängige Tests laufen parallel.

## 0.46.47 — 2026-09-08

- Die Dateiliste findet bearbeitete Playlist-/VTT-Titel und Playlist-
  Interpreten. VTT-Dateinamenmuster verwenden ebenfalls den aktuellen Titel.
- Filtern und Sortieren sind getrennt; jeder Sortierschlüssel entsteht nur
  einmal. Bei 10.000 Audioeinträgen sank die gemessene Titelsortierung von
  118 auf 10 Millisekunden, bei unveränderter Ergebnisreihenfolge.

## 0.46.46 — 2026-09-08

- NFO-Dateien verwenden beim Lesen und Schreiben denselben deklarierten
  Zeichensatz. Windows-1252-Zeichen erscheinen korrekt; unbekannte
  Kodierungen werden nicht mit einer falschen Deklaration überschrieben.
- Eigene XML-Namensräume bleiben auch unter Linux erhalten. Die Sidecar-
  Tests laufen parallel und benötigen keine Video-Fixture.
- Versteckte Untertitelnamen ohne Basisnamen werden nicht als Sprachsuffix
  oder Flag interpretiert.

## 0.46.45 — 2026-09-08

- NFO-Dateien behalten Kommentare und Verarbeitungsanweisungen vor und
  hinter dem Wurzelelement. Die Erkennung überspringt XML-Vorspänne korrekt;
  URL-Zeilen innerhalb von Kommentaren werden nicht als Scraper-URLs geführt.
- Die XML-Textgrenzen liegen getrennt von der NFO-Feldbearbeitung.

## 0.46.44 — 2026-09-08

- NFO-Dateien behalten eigene XML-Namensräume und Verarbeitungsanweisungen
  beim Bearbeiten. Dadurch bleiben fremde Inhalte erhalten, und zusätzliche
  Namensräume lassen den Schreibweg nicht mehr scheitern.

## 0.46.43 — 2026-09-08

- Untertitel verschieben nur die Zeiten echter Cue-Zeilen. Zeitangaben im
  gesprochenen Text und VTT-Kommentarblöcke bleiben unverändert.
- Verschiebungen über 99 Stunden funktionieren bis zur erlaubten Grenze
  von 1000 Stunden. Core-Aufrufe prüfen ebenfalls den Zahlenbereich;
  ungültige Zeitangaben und Überläufe führen nicht zum Absturz.

## 0.46.42 — 2026-09-08

- PLS berücksichtigt Dateiverweise und Titel nur im Abschnitt `[playlist]`.
  Gleichnamige Schlüssel fremder Abschnitte verdrängen keine Einträge mehr
  und bleiben beim Bearbeiten unverändert.

## 0.46.41 — 2026-09-08

- Die CUE-Dauerberechnung findet folgende Tracks mit einem Durchlauf durch
  die Liste. Bei 10.000 Einträgen sank die gemessene JSON-Anzeige von 6,19
  auf 0,18 Sekunden bei unverändertem Ergebnis.

## 0.46.40 — 2026-09-08

- `cue apply` erkennt Symlinks und Hardlinks auf dieselbe Audiodatei als
  gemeinsames Image und lehnt mehrere Track-Schreibaufträge darauf ab.
- Playlist-Exporte prüfen beim Überschreiben auch den Dateistand vor der
  Sicherung. Die voneinander unabhängigen Playlist-Tests laufen parallel.

## 0.46.39 — 2026-09-08

- Playlist-Verweise erhalten Prozentzeichen, Raute und Doppelpunkt in
  Dateinamen. Nicht eindeutig darstellbare Pfade lehnt der M3U-/PLS-Export
  vor dem Überschreiben ab; XSPF speichert diese Namen als kodierte URIs.

## 0.46.38 — 2026-09-08

- M3U und PLS lesen ihre Zeilenstruktur für mehrere Titeländerungen gemeinsam.
  Bei 1.000 Änderungen sank die gemessene CLI-Laufzeit von 2,28 auf 0,27
  Sekunden beziehungsweise von 8,16 auf 0,33 Sekunden; die Ausgaben blieben
  bytegleich. Einfügen, Ersetzen und Löschen teilen sich einen Zeilenhelfer.

## 0.46.37 — 2026-09-08

- Überlange CUE-/XSPF-Zeitangaben lassen die Playlist-Anzeige nicht mehr
  abstürzen. CUE prüft Sekunden und Frames; Anzeige und Export runden große
  Millisekundenwerte ohne Überlauf. Zu große Gesamtdauern werden begrenzt.

## 0.46.36 — 2026-09-08

- Unter Linux erben Metadaten-Werkzeuge keine fremden offenen Dateien mehr.
  Das verhindert unter anderem `Text file busy` bei parallelen Skriptstarts;
  stdin, stdout und stderr bleiben wie vorgesehen verbunden.

## 0.46.35 — 2026-09-08

- Die Ordnererkennung zeigt mitgelesene `.XMP`- und `.NFO`-Dateien auf
  Dateisystemen ohne Unterscheidung der Groß-/Kleinschreibung nicht doppelt
  an. Auf case-sensitiven Volumes bleiben eigenständige Sidecars sichtbar.

## 0.46.34 — 2026-09-08

- CLI, Archiv und Batch-Regeln gruppieren Tagwerte über eine gemeinsame
  Funktion im Datenmodell. Vier gleiche Schleifen entfallen; Reihenfolge,
  Duplikate und leere Werte bleiben erhalten. Der bestehende öffentliche
  Regel-Adapter bleibt kompatibel.

## 0.46.33 — 2026-09-08

- `tagx set --id3v23` berücksichtigt die ausdrücklich verlangte
  Versionsumstellung auch bei unveränderten Tagwerten. Ein wiederholter
  identischer Aufruf schreibt die Datei weiterhin nicht neu.
- Die doppelte Dateiersetzungsprüfung aus den CLI-Tests steckt jetzt im
  Core-Test für gleiche Größe und Änderungszeit. Er prüft den vollständigen
  Schnappschuss und benötigt dafür keine Audio-Fixture mehr.

## 0.46.32 — 2026-09-08

- Fehlgeschlagene Batch-Regeln speichern keine bereits vorhandenen
  Pufferänderungen des betroffenen Eintrags. Erfolgreiche Einträge desselben
  Laufs werden weiterhin gespeichert; der Gesamtfehler bleibt sichtbar.
- Die gemeinsame Platzhalterformatierung verwendet nur Breiten von 1 bis 9.
  Auch Regeltexte können dadurch keine unbegrenzt große Auffüllung anfordern;
  ungültige Breiten bleiben ohne Auffüllung.

## 0.46.31 — 2026-09-08

- Batch-Textregeln bereiten Regex und Wortmenge einmal je Regel vor.
  Einzelwerte benötigen keine Hilfswörterbücher und keine zweite
  Regelausführung mehr. Eine Messung mit 10.000 Einträgen sank von
  1,712 auf 0,950 Sekunden bei bytegleichen Änderungsplänen.
- Der Regel-Dialog berechnet pro Darstellung einen gemeinsamen Plan für
  Tabelle, Zusammenfassung und Anwenden-Knopf statt drei Pläne.
  Gleichnamige Dateien aus verschiedenen Ordnern behalten eigene Vorschauzeilen.

## 0.46.30 — 2026-09-08

- Batch-Nummerierung prüft den gesamten Zahlenbereich vor der Planung.
  Ein Überlauf beendet die CLI mit Exit 64 und Regelnummer, statt beim
  zweiten Eintrag abzustürzen. Ein einzelner maximaler Integer bleibt gültig.

## 0.46.29 — 2026-09-08

- Bild-Schnappschüsse prüfen auch den XMP-Lesestand nach dem Werkzeuglauf.
  Schreiben und Archiv-Probeläufe kontrollieren Bild und Sidecar gemeinsam;
  auch ohne Feldänderung wird eine nachträglich angelegte Sidecar erkannt.
- Die Bild-Schreibwege verwenden die gemeinsame Dateizustandsprüfung.
  CLI-Anzeige und Dateinamen-Import berücksichtigen den Sidecar-Lesestand.
- ExifTool-Tests laufen mit getrennten Arbeitskopien parallel und entfernen
  ihre Arbeitsordner; der gezielte Lauf sank lokal von 3,816 auf 0,670 Sekunden.

## 0.46.28 — 2026-09-08

- Umbenennen berücksichtigt alle namensgebundenen Sidecars, auch NFO und LRC
  neben derselben MP4. Alle Ziele werden vorab geprüft; nach einem Fehler
  laufen die Rückwege bereits umbenannter Dateien in umgekehrter Reihenfolge.
- Scheitert der gemeinsame XMP-Umzug eines RAW-/JPEG-Paars, bleibt auch die
  abhängige Datei unverändert. Nach Erfolg kennen beide App-Einträge den
  neuen XMP-Pfad.
- Vorschau und CLI zeigen zusätzliche Sidecars. Warnungen zur nachgeführten
  Sicherungshistorie erscheinen in der App und auf stderr; JSON enthält
  weiterhin die bisherigen Einzelpfade und ergänzt weitere Pfade optional.

## 0.46.27 — 2026-09-08

- Dateinamen-Import übernimmt Bild-, E-Book-, Dokument- und NFO-Felder erst,
  wenn alle Schlüssel gültig sind. Abgelehnte Muster lassen die bisherigen
  Bearbeitungswerte vollständig erhalten.
- Führende Punkte werden auch bei dazwischenliegenden Leerzeichen entfernt,
  damit Umbenennungsmuster keine versehentlich versteckten Dateien erzeugen.

## 0.46.26 — 2026-09-08

- E-Book-, Dokument- und Playlist-Schreibwege ordnen Fehler temporärer
  Kopien über eine gemeinsame Funktion der Originaldatei zu. Neue
  Fehlerarten werden zentral beim Fehlertyp berücksichtigt.

## 0.46.25 — 2026-09-08

- Dokument- und Comic-Metadaten verwenden die gemeinsame Kalenderprüfung.
  Unmögliche Tage und Monate werden vor dem Schreiben abgelehnt;
  Schaltjahre und verkürzte Comic-Daten bleiben unterstützt.
- Die bestehenden Prüfungen ungültiger Dokumentwerte decken jetzt sowohl
  OOXML als auch OpenDocument ab.

## 0.46.24 — 2026-09-08

- Der Calibre-Serienindex-Test erzeugt sein kleines FB2 direkt statt bei
  jedem Lauf ein EPUB zu konvertieren. Die echte ebook-meta-Prüfung bleibt;
  der Test benötigt weder ebook-convert noch eine AZW3-Fixture.
- Direkte Calibre-Testaufrufe verwenden den gemeinsamen Prozessstarter
  mit Zeitlimit und getrennt erfassten Ausgaben.

## 0.46.23 — 2026-09-08

- Dokumente und EPUB vergleichen die CRC32 jedes gelesenen ZIP-Eintrags
  mit der gespeicherten Prüfsumme. Beschädigte Metadaten und Cover werden
  abgelehnt; beschädigte Dokumentinhalte verhindern den ZIP-Neuaufbau.
- Ein gemeinsamer ZIP-Leser ersetzt vier getrennte EPUB-Lesewege.

## 0.46.22 — 2026-09-08

- Die ZIP-Längenprüfung berücksichtigt die abschließende Deflate-Anfrage
  am Dateiende. Große komprimierte Einträge lassen sich wieder schreiben;
  unerwartet kurze Datenblöcke bleiben ein Fehler.

## 0.46.21 — 2026-09-08

- Große unveränderte ZIP-Einträge werden blockweise kopiert. Unter macOS
  begrenzt der Leser zusätzlich temporäre Foundation-Puffer; der gemessene
  Spitzenspeicher einer Titeländerung mit 128-MiB-Anhang sinkt von 271 auf 15 MiB.
- Dokumenttests prüfen große komprimierte und unkomprimierte Einträge,
  verwenden den gemeinsamen Prozessstarter und räumen Markdown-Arbeitsdateien auf.

## 0.46.20 — 2026-09-08

- Markdown-Dateien ohne letzten Zeilenumbruch können Frontmatter erhalten;
  der bisherige Text bleibt bytegleich.
- Frontmatter-Listen erhalten Kommas, Klammern, Apostrophe und maskierte
  Backslashes. Unklare Zusätze hinter zitierten Werten bleiben geschützt.

## 0.46.19 — 2026-09-08

- `lyrics set` und `lyrics clear` prüfen und sichern LRC-Sidecars vor
  der Medienänderung. Unlesbare Sidecars lassen das Medium unverändert.
- Bei einem späteren Sidecar-Schreibfehler nennt die CLI die bereits
  gespeicherte Mediendatei in stderr und behält den Fehler-Exit-Code.

## 0.46.18 — 2026-09-08

- Vier Testsuiten führen ffmpeg, ffprobe und kid3 über den gemeinsamen
  Prozessstarter mit Zeitlimit aus. Doppelte Pipe-Verwaltung entfällt.
- Ein installiertes, aber fehlschlagendes Prüfwerkzeug deaktiviert keine
  Integritätsprüfung mehr. kid3-Prüfungen finden auch die Linux-Installation.

## 0.46.17 — 2026-09-08

- `PODCAST=0`, `false` und `no` entfernen das Podcast-Flag in ID3v2 und
  MP4 korrekt, statt es wegen des nicht leeren Textwerts einzuschalten.
- MP3- und Matroska-Kapitel mit nicht darstellbaren Zeitgrenzen werden
  abgelehnt. Die Originaldatei bleibt dabei unverändert.

## 0.46.16 — 2026-09-08

- LRC-Export und Sidecar-Speicherung erhalten Millisekunden statt auf
  Hundertstelsekunden zu kürzen.
- Überlange Kapitel- und LRC-Zeitstempel werden ohne Ganzzahlüberlauf
  abgelehnt; große gültige Zeiten bleiben beim Text-Rundlauf erhalten.

## 0.46.15 — 2026-09-08

- Die App berücksichtigt beim Wiederherstellen von LRC-, NFO- und XMP-
  Sicherungen deren Lesestand. Fremde Änderungen und neu angelegte Sidecars
  bleiben bei einem Konflikt erhalten.
- Core und CLI unterscheiden beim Restore bekannte Existenz, Abwesenheit
  und unbekannten Zustand. Ein inzwischen gelöschtes bekanntes Ziel wird
  nicht ungefragt neu angelegt. Der bisherige Stempel-Aufruf bleibt verfügbar.

## 0.46.14 — 2026-09-08

- Linux-Abhängigkeiten enthalten `zip` für vollständige Fixtures; die
  TagLib-Bauparallelität lässt sich mit `TAGX_BUILD_JOBS` begrenzen.
- Die CI startet unmittelbar `swift test`, das Core, CLI und App selbst
  baut. Separate vorgeschaltete Builds entfallen.
- Der Plist-Test verwendet vorhandene Debug-Artefakte. Seine beiden Builds
  benötigten lokal 3 statt 71 Sekunden; die Bundle-Prüfung bleibt erhalten.

## 0.46.13 — 2026-09-08

- Archivziele werden über Mengen kanonischer Pfade und Dateiidentitäten
  dedupliziert. Eine lokale Prüfung mit 10.000 Zielen sank von 6,38 auf
  0,54 Sekunden; Symlink- und Hardlink-Kollisionen werden weiter abgelehnt.
- NFO-Daten in Audio-, Bild-, E-Book- oder Dokument-Einträgen werden vor
  dem Import abgelehnt. Archivtests räumen ihre temporären Medienordner auf.

## 0.46.12 — 2026-09-08

- Journale mit unbekannter Formatversion bleiben unverändert; schreibende
  Operationen melden einen Fehler. Mehrere defekte Journale werden getrennt
  aufbewahrt, statt die vorherige Diagnosekopie zu löschen.
- `history restore` prüft bei Sidecar-Versionen den Stempel der tatsächlichen
  Zieldatei. Ein bislang fälschlicher Konflikt mit dem Medium entfällt.
- Restore-Tests sind auch unter Linux aktiviert und räumen ihre eigenen
  Dateien auf. Ein Test ohne Bezug zum geprüften Journal wurde entfernt.

## 0.46.11 — 2026-09-08

- FileEntry nutzt beim Öffnen und Neuladen denselben Weg zum Übernehmen
  der Daten. Neue Felder müssen dadurch an weniger Stellen ergänzt werden.
- Beim Übertragen eines Eintrags auf einen neuen Pfad bleiben nun auch
  bearbeitete Kapitel, synchronisierte Lyrics und deren Sprache erhalten.

## 0.46.10 — 2026-09-08

- LRC und Video-NFO werden auch bei reinen Sidecar-Änderungen gemeinsam
  geprüft und gesichert. Ungültige NFO-Felder verhindern damit einen
  vorzeitigen LRC-Austausch; nach Korrektur gelingt der erneute Versuch.
- Beide Audio-Speicherzweige teilen Vorbereitung und Sidecar-Schreiber.
  Bei späteren Fehlern nennt die App bereits geschriebene Dateien.

## 0.46.9 — 2026-09-08

- Lyrics-Sidecars erkennen auch fremdes Anlegen oder Löschen seit dem Lesen.
  App und CLI unterscheiden bekannte Abwesenheit vom bewusst ungeprüften
  Überschreiben. Vorab erkannte Konflikte verhindern Änderungen an beiden Dateien.
- XMP und LRC teilen den Typ für den Sidecar-Lesestand; der bisherige
  LRC-Schreibaufruf mit optionalem Dateistempel bleibt verfügbar.

## 0.46.8 — 2026-09-08

- Core- und CLI-Konflikttests verwenden dieselbe Hilfe für den atomaren
  Dateiaustausch. Die Fixture-Sperre wird nicht an gestartete Werkzeuge vererbt.

## 0.46.7 — 2026-09-08

- Lyrics, deren Sprache und Video-NFO-Felder behalten Eingaben, die erst
  während eines laufenden Speichervorgangs begonnen wurden.
- Doppelte Testhilfen und AVI-Lesetests zusammengeführt; der Test für
  konsistente Dateischnappschüsse prüft nun auch den zurückgegebenen Inhalt.

## 0.46.6 — 2026-09-08

- Core-, CLI- und App-Tests teilen die Fixture-Erzeugung und Kopierhilfe.
  Eine Dateisperre verhindert überlappende Erzeugung in parallelen Testprozessen.
- Fehlende DOCX-/Comic-Varianten werden auch dann ergänzt, wenn ihre Basisdatei
  schon existiert. Vorhandene Dateien bleiben dabei bytegleich; vollständige
  Fixture-Sätze benötigen keinen erneuten ffmpeg-Aufruf.

## 0.46.5 — 2026-09-08

- Core- und CLI-Tests teilen einen Prozessstarter statt 16 Kopien. Er verwendet
  das Binary aus der laufenden Testkonfiguration und beendet hängende Prozesse
  mit einem Fehler. Wiederholte SwiftPM-Unterprozesse entfallen.
- Die unveränderte CLI-Suite mit 51 Tests benötigte im lokalen Vergleich
  1,12 statt 6,93 Sekunden; ein zusätzlicher Test prüft die Prozessfrist.

## 0.46.4 — 2026-09-08

- Sicherungen erkennen fremde Änderungen während der Kopie, bevor Größe und
  Prüfsumme als gesicherte Version im Journal landen.
- Der XDG-Papierkorb lehnt umgebogene oder fremd beschreibbare Verzeichnisse ab,
  ordnet verknüpfte Datenverzeichnisse dem richtigen Datenträger zu und ignoriert
  relative XDG-Datenpfade.
- Überlappende Sicherungstests zusammengeführt, temporäre Quellen aufgeräumt
  und die exklusive Dateineuanlage einschließlich Konflikten direkt geprüft.

## 0.46.3 — 2026-09-07

- ZIP-Dokumente behalten beim Speichern ihre äußeren Dateirechte, ACLs und
  erweiterten Attribute. Temporäre ZIP-Inhalte entstehen in einem privaten
  Verzeichnis und werden erst nach erfolgreichem Schreiben ausgetauscht.

## 0.46.2 — 2026-09-05

- Der MediaInfo-Abbruchtest lässt seinem gesteuerten Leser unter paralleler
  CI-Last mehr Zeit und gibt ihn auch bei einer fehlgeschlagenen Voraussetzung
  frei. Das Verhalten der App bleibt unverändert.

## 0.46.1 — 2026-09-05

- Laufende Speicheraufträge sperren konkurrierende Entfernen-/Import-/Schließen-
  Aktionen für alle Auftragsziele. Bestätigte Konfliktwiederholungen warten auf
  das Auftragsende und starten keinen parallelen Schreiber.
- Speicherfortschritt und Abbruch sind auch direkt unter der Dateiliste sichtbar.
- Mehrwertige Regelketten zusätzlich per CLI in MP3 und M4A geprüft; die Tests
  vergleichen die vollständigen JSON-Wertelisten.

## 0.46.0 — 2026-09-05

- FileEntry samt Speicher-Snapshots, geladene Daten, Ladeablauf und Medien-IO
  aus AppModel in ihre zuständigen Dateien verschoben. IO erhält Schreiboptionen
  als Parameter und kennt keinen Fensterzustand; Konfliktentscheidungen bleiben
  zentral im AppModel. Keine Änderung der Format- oder Speicherregeln.

## 0.45.0 — 2026-09-05

- `tagx info` startet nur die angeforderte JSON- oder Textabfrage.
- Die MediaInfo-Ansicht teilt identische Leseaufträge und nutzt einen nach
  Dateistempel invalidierten Cache (acht Berichte, acht MiB Textdaten).
- Abbruch beendet den eigenen Abonnenten sofort; beim letzten Abonnenten
  wird die Prozessgruppe mit SIGTERM, nötigenfalls SIGKILL beendet. Auch
  geerbte Ausgabepipes blockieren den Abschluss dann nicht mehr.

## 0.44.1 — 2026-09-05

- Gemeinsame Prozessausführung, Werkzeugauflösung und Byte-Dekodierung aus
  MediaInfoReader in ExternalToolRunner/ExternalToolText verschoben.
  ExifTool, Calibre und AcoustID verwenden diese Mechanik direkt; Verhalten
  und kompatible MediaInfo-Einstiege bleiben unverändert.

## 0.44.0 — 2026-09-05

- Dateiliste mit Suche, Medienart-/Änderungs-/Fehlerfilter und stabiler Sortierung.
  Ausgeblendete Auswahl bleibt erhalten und wird gezählt; gemischte Auswahl
  lässt sich auf eine Medienart begrenzen.
- Konsistenzprüfung läuft nach 250 ms Eingabepause im Hintergrund auf Snapshots.
  Veraltete Ergebnisse und Berichte zu ungültigen Mustern werden verworfen.

## 0.43.0 — 2026-09-05

- Speicheraufträge behalten Status und Ursache je Datei in einer Ergebnisliste.
  Fehlgeschlagene Dateien lassen sich gezielt wiederholen; Abbruch überspringt
  die verbleibenden Dateien nach dem laufenden sicheren Schreibvorgang.
- Konfliktentscheidungen aktualisieren das Dateiergebnis. Scheitert eine
  Audio-Sidecar nach dem Container, nennt die Fehlermeldung bereits geschriebene
  Ziele; der Bearbeitungspuffer bleibt erhalten.

## 0.42.0 — 2026-09-05

- Öffnen zeigt fertige Einträge während weitere Leser arbeiten. Dateizähler
  und Abbruch stehen unter der Dateiliste. Laufende Leser dürfen auslaufen;
  weitere Starts enden, Reservierungen werden anschließend freigegeben.
- Eingabereihenfolge, vorhandene Puffer und Benutzerauswahl bleiben erhalten.

## 0.41.0 — 2026-09-05

- Audio-Regeln erhalten mehrere Werte pro Feld bei Bereinigung und Kopieren.
  App und CLI zeigen vollständige Listen in der Vorschau; bestehende Regeldateien
  und skalare JSON-Felder bleiben kompatibel.
- CLI-Regelpläne prüfen den Dateistempel vor dem Schreiben; doppelte Eingabepfade
  erzeugen keine doppelten Aufträge.

## [0.40.0] — 2026-09-03

Abarbeitung des Code-Reviews vom 2026-09-02 (20 Funde, alle behoben).

### Behoben

- Lyrics-CLI: `lyrics set --sidecar` bei ID3v2-Dateien war für `show`,
  `export` und `clear` unsichtbar. Jetzt gilt überall dieselbe Regel:
  eingebettete SYLT-Zeilen haben Vorrang, sonst zählt die Sidecar
  `<name>.lrc` — auch bei MP3. `--sidecar` neben vorhandenem SYLT wird
  abgelehnt statt still geschrieben; `clear` räumt beide Speicherorte.
- App: Die `.lrc`-Sidecar bekommt beim Lesen einen eigenen Dateistempel.
  Ändert ein anderes Programm sie zwischen Öffnen und Speichern, erscheint
  der Konfliktdialog wie beim Medium; „Trotzdem überschreiben“ gilt dann
  auch für die Sidecar. Die CLI prüft den Stempel ebenso.
- App: Audio-Speichern läuft zweiphasig — erst Stempel, Feldprüfung und
  Papierkorb-Sicherung der Sidecars (`.lrc`, NFO), dann der Container,
  zuletzt der Sidecar-Austausch. Ein Save übernimmt so nie Containerfelder,
  während die Lyrics-Änderung an einem Sicherungsfehler scheitert.
- App: Die NFO-Felder neben einem Video liegen jetzt im Eintrag und werden
  mit ihm gespeichert (⌘S). Sie zählen zu den ungespeicherten Änderungen —
  Schließen und Beenden fragen nach, statt Eingaben still zu verwerfen. Am
  Video selbst ändert sich dabei nichts, wenn nur die NFO bearbeitet wurde.
- Kapitel: Überlappende Bereiche (`[0,1000]`, `[500,1500]`) werden wie
  dokumentiert abgelehnt; bisher prüfte die Validierung nur den Beginn gegen
  den vorigen Beginn.
- `tagx playlist export --force` und das Anlegen eines neuen Ordner-Covers
  (`folder.jpg`) laufen jetzt über Papierkorb-Sicherung beziehungsweise die
  geprüfte Geschwisterkopie mit atomarem Austausch wie jeder andere
  Schreibweg; ein Abbruch hinterlässt keine halbe Datei mehr.
- Untertitel-Verschiebung: Riesige oder unendliche Sekundenwerte (`1e16`,
  `inf`) enden als Fehler statt als Laufzeitabbruch (CLI und App); zulässig
  sind bis zu 1000 Stunden.
- NFO-Prüfung: `rating`/`userrating` nur als Zahl von 0 bis 10; `premiered`
  nur als existierender Kalendertag (`2026-02-31` wird abgelehnt).
- Markdown-Frontmatter: Leer- und Kommentarzeilen hinter einem geänderten
  oder entfernten Wert bleiben stehen.
- Playlists: Windows-Pfade (`C:\…`, `\\server\…`) gelten als absolut und
  werden nicht mehr an den Playlist-Ordner gehängt; unendliche oder riesige
  `#EXTINF`-/`Length`-Werte werden als unbekannte Dauer gelesen statt den
  Prozess zu beenden; Zeilenumbrüche in Titel oder Interpret landen beim
  M3U-/PLS-Export auf einer Zeile.
- Konsistenzprüfung: Track- und Disc-Nummern 0 oder negativ sind eigene
  Befunde (`track-invalid`, `disc-invalid`) und verdecken keine Lücken mehr.
- `lyrics set` lehnt Nicht-Audio (Bilder, Dokumente, unbekannte Endungen)
  vor dem Öffnen mit klarer Meldung ab.
- Umbenennen: Neben `.xmp` wandern jetzt auch `.lrc` (Audio) und `.nfo`
  (Video) mit; schlägt der Rückweg nach einem Sidecar-Fehler fehl, nennt das
  Ergebnis den Zustand ausdrücklich. Die Undo-Historie folgt dem neuen Namen
  (Journalpfade werden nachgezogen) und zeigt bei Audio und Video auch die
  Sicherungen ihrer `.lrc`-/`.nfo`-Sidecars.

## [0.39.0] — 2026-09-03

### Hinzugefügt

- Abgesicherter Modus unter Linux: Die Papierkorb-Sicherung folgt dort der
  freedesktop-Spezifikation (`~/.local/share/Trash/files` plus `.trashinfo`,
  auf anderen Datenträgern `.Trash/<uid>` oder `.Trash-<uid>` im
  Einhängepunkt). Damit laufen `set`, `cover`, `import` und die anderen
  ändernden `tagx`-Befehle unter Linux ohne `--no-backup`; die Kopie bleibt
  wie unter macOS auf dem Datenträger des Originals. Neuer Typ `XDGTrash`
  im Core, auf allen Plattformen testbar.
- Linux-Job in der Test-CI (Ubuntu 24.04, TagLib 2.3.1 aus dem Quelltext
  über `scripts/linux-deps.sh`); dasselbe Skript richtet einen lokalen
  `swift:6.0`-Docker-Container ein.

### Geändert

- Freiplatz-Prüfung vor dem Schreiben nutzt unter Linux `statvfs`
  (`attributesOfFileSystem`); die Volume-Schlüssel von `URL.resourceValues`
  gibt es dort nicht.

### Behoben

- Release-Build (`build.sh --release`) gegen die portable TagLib 2.1.1 brach
  im Shim ab, weil `mp4file.h` nur zusammen mit dem Kapitel-Header von
  TagLib 2.3 eingebunden wurde. Hinweis: Das verteilte DMG bringt TagLib
  2.1.1 mit (Mindestversion macOS 14); MP4- und Matroska-Kapitel brauchen
  TagLib 2.3 und sind dort deshalb nicht verfügbar, ID3-Kapitel (MP3) schon.
- Linux: Untertitel und Kodi-NFOs in Latin-1 oder Windows-1252 mit
  CRLF-Zeilenenden ließen sich weder lesen noch zurückschreiben
  (Linux-Foundation kodiert und dekodiert `\r\n` in diesen Kodierungen
  nicht; Umweg über `NSString` in `TextEncoding.swift`).
- Linux: Die Undo-Historie bekommt jetzt auch ohne CryptoKit SHA-256-
  Prüfsummen (`PortableSHA256`), damit „Zurückholen" die Kopie prüfen kann.
- mediainfo-Aufruf ohne UTF-8-Locale (Container, CI, `LANG=C`) lieferte
  Umlaute als „?"; der Wrapper gibt jetzt `LC_ALL=C.UTF-8` mit, wenn keine
  UTF-8-Locale gesetzt ist.

## [0.38.0] — 2026-09-02

### Hinzugefügt

- Online-Lookup: „Online nachschlagen …“ im Einzel- und Batch-Editor fragt
  MusicBrainz oder Discogs nach einem Release oder erkennt eine Datei per
  AcoustID-Fingerabdruck (`fpcalc`); Kandidatenliste, Zuordnung Datei → Titel
  (Tracknummer, sonst Dauer ±3 s und Titelähnlichkeit), Vorschau alt → neu je
  Feld, Cover-Vorschau. „Übernehmen“ füllt nur den Editor, gespeichert wird
  wie gewohnt. Schreibt MusicBrainz-, Discogs- und AcoustID-Kennungen.
  Netz- und Datenschutzregeln:
  [knowledge/online-lookup-dienste.md](knowledge/online-lookup-dienste.md).
- `tagx lookup [--source musicbrainz|discogs|acoustid] [--choose n] [--apply]
  [--cover] [--json]` (Probelauf per Voreinstellung, Exit 5 ohne Treffer;
  ohne `TAGX_ONLINE=1` kein Netzzugriff, `--privacy` zeigt den
  Datenschutzhinweis).
- Einstellungen „Online-Dienste erlauben“ (Voreinstellung aus), Discogs-Token
  und AcoustID-Key in der Keychain; Datenschutzhinweis vor der ersten
  Anfrage; Homebrew-Angebot für `chromaprint`, wenn `fpcalc` fehlt. Keine
  Suche beim Öffnen, keine Telemetrie.

### Geändert

- `tagx` wartet auf Netzantworten asynchron (Wurzelbefehl ist jetzt
  `AsyncParsableCommand`; übrige Befehle unverändert).

### Bekannte Grenzen

- Discogs- und AcoustID-Pfade sind nur mit Stub-Antworten getestet, nicht
  gegen die echten Dienste. AcoustID nimmt den Fingerabdruck der ersten Datei.

## [0.37.0] — 2026-09-02

### Hinzugefügt

- Batch-Regeln als Skript: JSON-Regeldatei mit den Aktionen `set`
  (Platzhalter wie `%{artist}`), `copy` (wahlweise nur in leere Felder),
  `replace` (wörtlich oder Regex mit Gruppen), `case` (Groß, Klein,
  Titel-Schreibweise mit einstellbaren kleinen Wörtern, Satz-Schreibweise),
  `trim`, `remove` und `number` (Tracknummern nach Dateiname oder Feld,
  wahlweise `n/gesamt`); je Regel Filter nach Medienart und Feld-Bedingung.
  Fallen: [knowledge/batch-regeln.md](knowledge/batch-regeln.md).
- `tagx apply <regeln.json> [--apply] [--json] <Dateien|Ordner>`: Probelauf
  per Voreinstellung mit Plan „Feld: alt -> neu“, `--example` gibt eine
  kommentierte Beispieldatei aus, Exit 64 bei ungültiger Regeldatei (Meldung
  nennt Regelnummer und Zeile).
- Batch-Editoren: „Regeln anwenden …“ mit Regel-Editor, Vorlagen,
  Laden/Speichern als JSON, zuletzt benutzten Regeldateien und
  Vorschautabelle; Anwenden schreibt über den gewohnten Speichern-Weg.

### Geändert

- kid3-Abgleich: Groß-/Kleinschreibungs-Werkzeuge gelten als umgesetzt.

### Bekannte Grenzen

- Die Regel-Engine sieht nur den ersten Wert mehrwertiger Felder; die
  Titel-Schreibweise macht aus „DJ“ ein „Dj“.

## [0.36.0] — 2026-09-02

### Hinzugefügt

- Undo-Historie: Jede Papierkorb-Sicherung wird in einem Journal
  (`Application Support/TagExplosion/backup-journal.json`) mit Originalpfad,
  Sicherungspfad, Zeit, Größe, SHA-256 und Auslöser verzeichnet. Der Knopf
  „Versionen …“ im Einzel-Editor (Audio, Bild, E-Book, Dokument) listet die
  Sicherungen, zeigt je Version die geänderten Felder und stellt eine Version
  nach Rückfrage wieder her; „Ablage → Letzte Änderung rückgängig“ (⌘⇧Z)
  holt die jüngste zurück. Wiederherstellen sichert vorher den jetzigen
  Stand, ein Undo bleibt also selbst umkehrbar. Begründung und Regeln:
  [knowledge/undo-historie-journal.md](knowledge/undo-historie-journal.md).
- CLI `tagx history list|diff|restore|prune` (Restore ohne `--apply` als
  Vorschau; `prune` räumt nur Journal-Einträge, nie den Papierkorb).

### Geändert

- `TrashBackup.backUp` nimmt einen Auslöser (`reason:`) entgegen; Einträge,
  deren Kopie im Papierkorb fehlt, gelten als verfallen und erscheinen nicht
  mehr in der Liste.

### Bekannte Grenzen

- Nach einem Umbenennen kennt das Journal nur den alten Pfad. `--version <n>`
  erscheint in der Hilfe neben ArgumentParsers globaler Versionsanzeige.

## [0.35.0] — 2026-09-02

### Hinzugefügt

- Konsistenzprüfung über Ordner und Auswahlen: fehlendes oder im Album
  uneinheitliches Cover, Album-Interpret uneinheitlich oder bei einer
  Compilation fehlend, Track- und Disc-Nummern (fehlend, Lücken, Dubletten,
  ohne Gesamtzahl, größer als die Gesamtzahl), Jahr, Genre und
  Album-Schreibweise je Album, leere Felder Titel/Interpret/Album, gleicher
  Titel + Interpret + Dauer (±2 s) über alle Dateien, optional Dateinamen
  gegen ein Muster. Bilder, E-Books und Dokumente nur auf leeren Titel
  (E-Books auch auf fehlendes Cover). Keine automatischen Korrekturen.
  Fallen: [knowledge/konsistenzpruefung.md](knowledge/konsistenzpruefung.md).
- `tagx check` mit `--json`, `--pattern`, `--only <codes>` und
  `--fail-on warning|hint` (Exit 4 bei Befunden ab dem Schweregrad).
- In der App „Prüfen …“ im Batch-Editor und ein Werkzeugleisten-Knopf für
  alle geladenen Dateien; Ergebnis-Sheet je Album/Ordner, Klick auf eine
  Datei wählt sie aus, Bericht als Text kopierbar.

## [0.34.0] — 2026-09-02

### Hinzugefügt

- Cover-Werkzeuge: Das Cover-Feld zeigt Format, Maße, Dateigröße und
  Prüfhinweise (zu klein, zu groß, nicht quadratisch, progressives JPEG,
  CMYK). Kontext- und Zahnradmenü: Verkleinern auf 500/1000/1500 px, nach
  JPEG wandeln, Bild-Metadaten entfernen, Ordner-Cover (folder/cover/front
  .jpg/.png) übernehmen, Cover als `folder.jpg` exportieren, im Einzel- und
  Batch-Editor. Fallen:
  [knowledge/cover-werkzeuge.md](knowledge/cover-werkzeuge.md).
- CLI: `tagx cover info [--json] [--strict]`,
  `tagx cover convert --max-size <px> [--jpeg <q>|--png] [--strip-metadata]`,
  `tagx cover from-folder`, `tagx cover to-folder [--force]`; auch für EPUB
  und Calibre-Formate.

### Geändert

- Fixture-Generator erzeugt zusätzlich `cover-large.jpg` und
  `cover-alpha.png`.

### Bekannte Grenzen

- Unter Linux fehlt die Neukodierung (ImageIO); Analyse und Metadaten-Strip
  laufen dort. Der E-Book-Editor hat das Cover-Menü noch nicht, die CLI deckt
  E-Books ab.

## [0.33.0] — 2026-09-02

### Hinzugefügt

- Lyrics als eigenes mehrzeiliges Feld mit Sprache (ID3v2 USLT);
  synchronisierte Lyrics als ID3v2 SYLT mit LRC-Import/-Export, für Formate
  ohne ID3v2 als Sidecar `<name>.lrc`; `tagx lyrics show|set|export|clear`.
- ReplayGain (Track/Album Gain und Peak) und Opus-R128 als geprüfte Felder
  mit Wertebereich; R128 wird als dB angezeigt. Ungültige Werte werden mit
  Feldname abgelehnt, bevor etwas gesichert oder geschrieben wird
  (`tagx set` Exit 1). Lautheit wird nicht berechnet, nur gelesen,
  geschrieben und geprüft.
- Podcast-Felder für MP3 und MP4 (Flag, Feed-URL, GUID, Kategorie,
  Stichwörter, Staffel, Episode, Beschreibungen) mit eigenem Abschnitt im
  Editor; der Batch-Editor setzt die Album-Lautheit für alle Dateien.
  Fallen: [knowledge/feste-felder-lyrics-lautheit-podcast.md](knowledge/feste-felder-lyrics-lautheit-podcast.md).

### Geändert

- Podcast-Flag, Stichwörter, Staffel/Episode (ID3) und lange Beschreibung
  (MP4) laufen als Frame/Atom statt über TagLibs PropertyMap; dort ging das
  PCST-Flag beim nächsten Speichern verloren.

### Bekannte Grenzen

- Umbenennen nimmt die `.lrc`-Sidecar noch nicht mit; die Sidecar hat keinen
  Stempel-Konfliktschutz.

## [0.32.0] — 2026-09-02

### Hinzugefügt

- Video-Sidecars als eigene Medienart: Kodi/Jellyfin `.nfo` (movie,
  episodedetails, tvshow, musicvideo, album, artist) anzeigen und bearbeiten;
  unbekannte Elemente, Reihenfolge und Einrückung bleiben erhalten, Nur-URL-
  NFOs werden angezeigt, nie beschrieben. Ein Video mit `<name>.nfo` daneben
  zeigt im Editor den Abschnitt „NFO-Sidecar“ (schreibt nur die NFO);
  Ordner-Drops blenden die NFO eines gelisteten Videos aus. Fallen:
  [knowledge/kodi-nfo-untertitel.md](knowledge/kodi-nfo-untertitel.md).
- Untertitel `.srt`/`.vtt`: Cues, Zeitspanne, Zeichensatz, Sprache und Flags
  aus dem Dateinamen, WebVTT-Kopf (Titel und `Language:` editierbar) und
  Zeitverschiebung aller Cues.
- CLI `tagx nfo show|set` und `tagx subtitle show|set|shift --seconds`;
  Muster `%{base}.%{lang}` zum Umbenennen von Untertiteln.
- Tag-Archiv sichert NFO-Felder (Schema 4); Untertitel bleiben außen vor.

### Bekannte Grenzen

- Der NFO-Abschnitt im Video-Editor hat einen eigenen Speichern-Knopf und
  hängt nicht an der Schließen-Rückfrage. Umbenennen eines Videos nimmt
  `.nfo`/`.srt` noch nicht mit.

## [0.31.0] — 2026-09-02

### Hinzugefügt

- Playlists und Cue-Sheets als neue Medienart: `.cue`, `.m3u`, `.m3u8`,
  `.pls`, `.xspf` anzeigen (Einträge mit aufgelöstem Pfad, Existenzprüfung,
  Gesamtdauer) und beschriften (Titel, Interpret, bei Cue-Sheets Datum und
  Genre; Titel/Interpret je Eintrag). Fremde Zeilen, Zeilenenden und
  Einrückung bleiben erhalten; Nicht-UTF-8-Dateien werden per
  Latin1/MacRoman-Fallback gelesen. Fallen:
  [knowledge/playlists-cue.md](knowledge/playlists-cue.md).
- Playlist-Export aus einer Dateiauswahl als m3u8, pls oder xspf (Pfade
  relativ zur Playlist, optional absolut): Menü „Playlist exportieren …“ im
  Batch-Editor und `tagx playlist export`.
- `tagx playlist show|set`, `tagx cue show|set` und `tagx cue apply`, das
  Titel, Interpreten und Tracknummern eines Cue-Sheets in die referenzierten
  Audiodateien schreibt (Probelauf als Voreinstellung, `--apply`; nur bei
  einer Datei je Track).
- Playlist-Editor in der App; Doppelklick auf einen Eintrag öffnet die Datei
  in einem neuen Fenster.

### Geändert

- Tag-Archiv (Export/Import) und Dateinamen-Muster lassen Playlists aus, wie
  bereits E-Rechnungen.

## [0.30.0] — 2026-09-02

### Hinzugefügt

- E-Rechnungen: Order-X-Bestellungen (BASIC/COMFORT/EXTENDED, auch als
  `order-x.xml` im PDF) sowie Peppol UBL Order und OrderResponse werden
  erkannt; ihre Felder tragen Order-X-Bezeichnungen ohne BT-Nummern, weil
  die Order-X-Nummerierung nicht verlässlich belegt werden konnte.
- Dokumentart (Rechnung, Gutschrift, Bestellung, Bestellantwort) als eigenes
  Feld in Ansicht und `tagx invoice --json` (`documentKind`); CII mit
  Typcode 381 gilt als Gutschrift.
- Grundvalidierung mit Hinweisen: fehlende Pflichtfelder nach EN 16931
  (XRechnung: auch Leitweg-ID) und Summenrechnung BT-106 … BT-115 mit
  Toleranz 0,01, Regelcodes der Norm (BR-…, BR-CO-…, BR-DE-15). Abschnitt
  „Hinweise“ in der Rechnungsansicht, `WARNINGS` in `tagx invoice`;
  `--strict` liefert Exit 3. Keine Schematron-Prüfung.

### Geändert

- `tagx invoice --terms-only` behält auch beschriftete Order-X-Felder.

## [0.29.0] — 2026-09-02

### Hinzugefügt

- Tag-Schichten: Der Audio-Editor zeigt je Datei die Schichten ID3v1, ID3v2
  (mit Version 2.3/2.4), APEv2, RIFF INFO und Vorbis mit Feldanzahl und
  entfernt eine einzelne Schicht nach Rückfrage; die übrigen Schichten und
  der Audiostream bleiben unverändert (mp3/mp2, wav, aiff, flac, ape, mpc,
  wv, tta, dsf). CLI: `tagx layers show [--json]` und
  `tagx layers strip --layer id3v1|id3v2|ape|info|vorbis`.
- ID3v2.3-Schreiboption für alte Player: Einstellung „ID3v2.3 statt ID3v2.4
  schreiben“ (Voreinstellung aus) und `tagx set --id3v23` (mp3/mp2, wav,
  aiff, dsf). Grenzen von v2.3 (UTF-16, Datum ohne Sekunden, Originaldatum
  nur Jahr): [knowledge/id3-schichten.md](knowledge/id3-schichten.md).

### Geändert

- `TagData` trägt die Schichtenliste (`layers`); `TagFile.write` nimmt
  `id3Version:` entgegen. Schichten werden nur angezeigt und entfernt, nicht
  getrennt bearbeitet.

## [0.28.0] — 2026-09-02

### Hinzugefügt

- Dokument-Metadaten nativ ohne externe Programme: Office (docx, xlsx, pptx —
  `docProps/core.xml`, `app.xml` als Anzeige), OpenDocument (odt, ods, odp —
  `meta.xml`), Comic-Archive (cbz — `ComicInfo.xml`, erste Seite als Cover)
  und Markdown mit YAML-Frontmatter (fremde Schlüssel und Body bleiben
  erhalten). Einzel- und Stapel-Editor in der App, `tagx doc show|set` mit
  `--json`, Export/Import im Tag-Archiv (Schema 3), Menü „Dateiname“ auch
  für Dokumente. Fallen:
  [knowledge/dokument-container-metadaten.md](knowledge/dokument-container-metadaten.md).

### Geändert

- Felder, die ein Dokumentformat nicht speichern kann, werden vor Sicherung
  und Schreibweg mit Feldname abgelehnt statt still verworfen.
- cbr (RAR) bleibt außen vor: ohne fremde Bibliothek nicht lesbar.

## [0.27.1] — 2026-09-02

### Geändert

- Umbenennen aus Tags nimmt die XMP-Sidecar `<name>.xmp` eines Bildes mit auf
  den neuen Namen; ein belegtes Sidecar-Ziel blockiert den Eintrag als
  Konflikt. RAW+JPEG-Paare teilen sich weiterhin eine Sidecar.

## [0.27.0] — 2026-09-02

### Hinzugefügt

- Kamera-RAW (cr2, cr3, nef, arw, raf, orf, rw2, pef) sowie avif, jxl, bmp,
  psd, svg werden als Bilder gelesen; `.xmp` öffnet sich als eigenes Format
  (gleiche Felder, ohne Pixel).
- XMP-Sidecar: RAW-Dateien werden nie direkt beschrieben; Änderungen gehen in
  `<name>.xmp` daneben (wird bei Bedarf angelegt). Sidecar-Werte überlagern
  beim Lesen die eingebetteten feldweise; Bild- und Batch-Editor zeigen
  Herkunft und Schreibziel. Fallen:
  [knowledge/raw-xmp-sidecar.md](knowledge/raw-xmp-sidecar.md).
- Einstellung „Bild-Metadaten in XMP-Sidecar schreiben statt in die
  Bilddatei“ und `tagx exif set --sidecar`; `tagx exif show` meldet Sidecar,
  Sidecar-Felder und Schreibziel.

### Geändert

- Bilder mit vorhandener Sidecar und Formate ohne exiftool-Schreibweg (bmp,
  svg) schreiben immer in die Sidecar; die Papierkorb-Sicherung gilt dann der
  Sidecar.

## [0.26.0] — 2026-09-02

### Hinzugefügt

- Dateinamen aus Tags und Tags aus Dateinamen mit Mustern im kid3-Stil
  (`%{track:2} - %{artist} - %{title}`, jeder Tag-Schlüssel, `%{year}`,
  Nullen-Auffüllung). Die Muster-Engine liegt im Core; das Umbenennen zeigt
  eine Vorschau und verweigert Konflikte (doppelter Zielname, belegtes Ziel,
  leerer Name, Groß-/Kleinschreibung auf APFS) als Ganzes.
- `tagx rename` und `tagx parse`: Probelauf per Voreinstellung, `--apply`,
  `--json`, Exit-Code 2 bei Konflikt oder nicht passendem Muster. Das
  Schreiben der Tags läuft über den bestehenden abgesicherten Weg.
- Menü „Dateiname“ in Einzel- und Batch-Editoren für Audio, Bilder und
  E-Books mit Musterfeld, zuletzt benutzten Mustern, Vorgaben und
  Vorschautabelle; die Dateiliste folgt umbenannten Dateien.

### Geändert

- Umbenennen läuft bewusst ohne Papierkorb-Sicherung: Der Inhalt bleibt
  unverändert, `moveItem` überschreibt nie
  ([knowledge/dateiname-muster-umbenennen.md](knowledge/dateiname-muster-umbenennen.md)).

## [0.25.0] — 2026-09-02

### Hinzugefügt

- Weitere Audio-/Container-Endungen über TagLib: mp2, aifc, mka, 3gp/3g2
  (Tags und Cover; Matroska ohne Cover) sowie Tracker-Module mod, s3m, xm, it
  (Titel, Kommentar und Tracker-Name). Sun-AU (`au`) und Ogg-Video (`ogv`)
  öffnen zur Anzeige im Technik-Tab. Was TagLib davon wirklich kann:
  [knowledge/weitere-endungen-taglib.md](knowledge/weitere-endungen-taglib.md).
- Fixture-Generator erzeugt die neuen Formate per ffmpeg und Tracker-Module
  als synthetische Minimaldateien; Roundtrip-, Ablehnungs- und
  mediainfo-Cross-Check-Tests dazu.

### Geändert

- Der Editor sperrt Felder, die ein Format nicht speichern kann (Tracker:
  alles außer Titel/Kommentar), und das Cover-Feld bei Formaten ohne
  Cover-Speicherort (Tracker, mkv/mka/webm, Anzeige-Formate), statt erst
  beim Speichern zu scheitern.

## [0.24.0] — 2026-09-02

### Hinzugefügt

- Kapitel für Hörbücher und Podcasts: MP3 (ID3v2 CHAP/CTOC), MP4/M4A/M4B
  (Nero `chpl` und QuickTime-Kapitelspur, beide werden geschrieben) und
  Matroska/WebM lesen und schreiben. Grenzen und Fallen:
  [knowledge/kapitel-hoerbuch.md](knowledge/kapitel-hoerbuch.md).
- Editor-Abschnitt „Kapitel“ (nur bei Formaten mit Kapiteln): Titel, Beginn,
  Ende bearbeiten, Kapitel hinzufügen/entfernen, Import und Export als JSON
  oder Text (`HH:MM:SS.mmm Titel`).
- `tagx chapters show [--json]`, `tagx chapters set --from <json|txt|->`,
  `tagx chapters clear`; `tagx show` listet Kapitel mit.
- Roadmap der offenen Erweiterungen in [docs/ROADMAP.md](docs/ROADMAP.md).

### Geändert

- Tag- und Cover-Schreiben lässt vorhandene Kapitel in allen drei Formaten
  stehen (Test je Format).
- Fixture-Generator erzeugt zusätzlich Kapitel-Dateien per ffmetadata.

## [0.23.15] — 2026-08-30

### Geprüft

- Die CodeQA-Folgekampagne hat die acht durch den Review-Fix veränderten
  Bereiche erneut geprüft: atomare Dateisicherheit, Archivimport,
  TagLib-Roundtripgrenze, Installer-Distribution, E-Book-Schreiben,
  Bildmetadaten sowie CLI- und Prozessausgabe. Alle 14 Bereiche und vier
  Querschnittsthemen stehen damit wieder auf aktuellem Stand.
- Das Schichtenmodell mit gemeinsamem portablem Core, CLI-Adaptern,
  SwiftUI-Beobachtungsmodell und Fensterkoordinator bleibt passend, aber
  gespannt. Die große AppModel-Zustandsschicht bleibt die begründete spätere
  Teilungsgrenze; ein Paradigmenwechsel lohnt den Migrations- und Testaufwand
  nicht.
- Der Abschlusslauf bestand mit 176 Root-Tests in 14 Suites, 65 App-Tests in
  8 Suites und der vollständigen Installer-Rollback-Suite. Ein sichtbarer
  GUI-Lauf war für die nichtvisuellen Änderungen nicht erforderlich.

## [0.23.14] — 2026-08-30

### Behoben

- Der Archiv-Dry-run schreibt Bildwerte nun auf eine Geschwisterkopie und liest
  sie exakt zurück. Normalisiert exiftool einen Wert, lehnen Dry-run und Import
  ihn vor der Papierkorb-Sicherung ab; der Import setzt andernfalls genau die
  geprüfte Kopie atomar ein.
- Klartext und Fehlermeldungen behalten wörtliche Surrogate-Schreibweisen auch
  dann, wenn sie mit `[` oder `{` beginnen. JSON- und Klartext-Aufrufer wählen
  ihren Dekodierweg jetzt ausdrücklich.
- Der Installer-Regressionstest trägt Hintergrundprozesse nach jedem `wait`
  unabhängig vom Exit-Code aus und vergleicht vor dem Aufräumen zusätzlich
  Eltern-PID und Startzeit. Eine wiederverwendete Prozessnummer kann dadurch
  keinen fremden Prozess treffen.
- Der echte Bild-CLI-Test hängt nur noch von der getrackten Bild-Fixture und
  exiftool ab; fehlendes ffmpeg überspringt ihn nicht mehr.

### Geprüft

- 66 gezielte Archiv-, Bild-, Dekodier- und CLI-Tests sowie die vollständige
  Installer-Rollback-Suite bestanden.

## [0.23.13] — 2026-08-29

### Geprüft

- Die CodeQA-Kampagne ist mit allen 14 Bereichen auf aktuellem Stand und
  allen vier Querschnittsthemen abgeschlossen. In diesem Lauf wurden sechs
  Bereiche verbessert und fünf erneut ohne weiteren Befund geprüft; die drei
  unveränderten Bereiche blieben durch ihren aktuellen Abdeckungsstand belegt.
- Der Abschlusslauf bestand mit 175 Root-Tests in 14 Suites, 65 App-Tests in
  8 Suites, einem vollständigen Release-Build und allen sechs CI-Shelltests
  für Tempordner, Bundle, Installer, Mindestversion, TagLib und Icons. Die
  sichtbaren GUI-Selbsttests wurden nicht gestartet.
- Die Schichten aus portablem Core, CLI-Adaptern, SwiftUI-App und
  Fensterkoordinator bleiben passend. `AppModel.swift` ist mit 1.357 Zeilen
  weiterhin die belegte spätere Teilungsgrenze für Laden, Speichern,
  Konflikte, Archivimport und Fensterlebenszyklus.

## [0.23.12] — 2026-08-29

### Behoben

- Der ältere CLI-Mutationsschutztest behandelt Bewertung −1 nicht mehr als
  ungültig. −1 ist der unterstützte XMP-Wert „abgelehnt“; der Test prüft jetzt
  nur noch wirklich ungültige Eingaben gegen den aktuellen Wertebereich und
  passt damit wieder zum separaten −1-Read-back-Test.

### Geprüft

- Die gezielten Export-/Exif-Tests bestanden mit 4 Tests in 2 Suites. Die
  vollständige Root-Suite bestand mit 175 Tests in 14 Suites.

## [0.23.11] — 2026-08-29

### Behoben

- Die GUI-Selbsttests finden Speichern und Neues Fenster jetzt in der
  deutschen wie in der englischen Menüleiste. Der Fenstertest belegt außerdem
  den vorgesehenen Shortcut ⌘N; bisher prüfte er nur den deutschen Titel
  und konnte einen fehlenden oder falschen Shortcut nicht erkennen.

### Geprüft

- CodeQA: Prozessbesitz, Start-/Abbruchfristen, Screenshot-Nachweis,
  Accessibility-Grenzen, Icon-Generatoren und die unveränderten Asset- und
  Fixture-Werkzeuge wurden erneut geprüft. Alle zusammengesetzten
  Swift-GUI-Programme, Shellskripte und Generatoren bestanden die Syntax-
  beziehungsweise Typprüfung; der parallele Icon-Regressionstest bestand.
  Ein sichtbarer GUI-Lauf wurde nicht gestartet.

## [0.23.10] — 2026-08-29

### Behoben

- Der Bewertungs-Picker übersetzt seine dynamisch erzeugten Einträge nun
  auch in der englischen Oberfläche. „keine“ und „— verschieden —“ blieben
  bisher deutsch; für „abgelehnt“ und sichtbare Fremdwerte fehlten zudem die
  englischen Katalogeinträge.

### Geprüft

- CodeQA: Einzel- und Batch-Bewertung samt fehlendem Tag, −1, 0…5,
  tolerierten Bestandswerten und Bild-Speichergrenzen wurden erneut geprüft.
  34 Editor-, Cover-, Speicher- und Lesepfadtests sowie die Kompilierung des
  deutschen und englischen String-Katalogs bestanden.

## [0.23.9] — 2026-08-29

### Geprüft

- CodeQA: Fenster-Registry, Dateiöffnung ohne sichtbares Fenster,
  begrenztes Nachfassen, fensterweise Beenden-Rückfragen, Delegate-Brücke,
  Dokument-URL, Fensterkopf, Seitenleistenregel und Homebrew-Angebot wurden
  erneut geprüft. 28 gezielte App-Tests und der App-Release-Build bestanden.

## [0.23.8] — 2026-08-29

### Geprüft

- CodeQA: E-Rechnungs-Erkennung, BT-24-Profilzuordnung, CII-/UBL-Feldmapping,
  PDF-Anhangs- und Dekompressionsgrenzen, XMP-Auswahl, reine CLI-/App-Anzeige
  sowie die neue adaptive BT-/BG-Spalte wurden erneut geprüft. 31 Core-/CLI-
  und 3 App-Layouttests bestanden; der bestehende Parservertrag lädt keine
  externen Entitäten.

## [0.23.7] — 2026-08-29

### Behoben

- Wörtlicher Text wie `\udcfc` bleibt in Klartextausgaben von MediaInfo,
  Calibre und externen Fehlermeldungen unverändert. Die Reparatur solcher
  Byte-Escapes gehört nur zu MediaInfo-JSON; bisher deutete der gemeinsame
  Decoder dieselbe Zeichenfolge in jedem Text fälschlich als „ü“.

### Geprüft

- CodeQA: Der Prozessrahmen wurde samt vollständigem parallelem Leeren von
  stdout/stderr, Timeout-Grenze, JSON-Struktur, UTF-8-Erhalt sowie
  feldbezogener MacRoman-/Windows-1252-Reparatur erneut geprüft. 20 gezielte
  Decoder-, Prozess- und reale MediaInfo-Tests bestanden.

## [0.23.6] — 2026-08-29

### Behoben

- `tagx exif set --rating=-1` setzt jetzt den gültigen XMP-Wert „abgelehnt“.
  Bisher wies die CLI ihn zurück, obwohl Core, Archiv und App −1 bereits als
  echten Wert behandeln; nur ein explizit leerer Optionswert löscht das Tag.
- Der Bild-Restore prüft die exakte exiftool-Rückgabe jetzt auf der Temp-Datei
  vor dem atomaren Austausch. Normalisiert oder verwirft exiftool einen
  Archivwert, bleibt das Original bytegleich, statt trotz Fehlermeldung bereits
  durch die abweichende Fassung ersetzt zu sein.

### Geprüft

- CodeQA: Bildfelder, Wertebereichs- und Archivgrenzen, exiftool-Argumente,
  Pfadbehandlung und atomarer Austausch wurden erneut geprüft. 12 gezielte
  Core-/CLI-Tests und 35 Archivtests bestanden.

## [0.23.5] — 2026-08-29

### Behoben

- `tagx ebook set` nennt bei einem abgelehnten Cover jetzt die Formate, die
  das konkrete Ziel tatsächlich schreiben kann. Für EPUB 2 versprach die
  Meldung bisher fälschlich WebP, obwohl dieses Format erst in der aktuellen
  EPUB-3-Spezifikation ohne Fallback zulässig ist.

### Geprüft

- CodeQA: Der transaktionale E-Book-Schreibweg wurde samt EPUB-OPF-Struktur,
  formatabhängigen Serien- und Covergrenzen, Calibre-/exiftool-Adaptern und
  exaktem Read-back erneut geprüft. 33 `EbookTool`-Tests bestanden.

## [0.23.4] — 2026-08-29

### Geprüft

- CodeQA: Build, Signatur-/Notarisierungsgrenzen und der atomare Installer
  wurden seit dem letzten Abdeckungsstand erneut auf Bundle-Prüfung,
  Sperrübernahme, Rollback und sichere Temp-Ziele geprüft. Installer-,
  Property-List-, Mindestversions-, Tempordner- und Ladepfadtests bestanden.

## [0.23.3] — 2026-08-29

### Geprüft

- CodeQA: Der TagLib-Shim, seine Swift-Fassade und der ausschließlich atomare
  Schreibzugang wurden nach dem geänderten MediaInfo-Testdelta erneut an ihren
  Speicher-, Cover- und Ladepfadgrenzen geprüft. 13 Roundtrip-/MediaInfo-Tests
  und der TagLib-Ladepfadtest bestanden.

## [0.23.2] — 2026-08-29

### Geprüft

- CodeQA: Archivexport und -import wurden seit dem letzten Abdeckungsstand
  erneut gegen Schema-1/2-Kompatibilität, Zielidentität, externe Freigaben,
  zielbezogene Schreibbarkeit und Read-back geprüft. 38 Archiv- und
  Exportkollisionstests bestätigen den unveränderten Vertrag.

## [0.23.1] — 2026-08-29

### Geprüft

- CodeQA: Die Save- und Konfliktkoordination in `AppModel` wurde seit dem
  letzten Abdeckungsstand samt Cover-No-op, konsistentem Datei-Schnappschuss,
  Dialogentscheidungen und aktuellen Fenstergrenzen erneut geprüft. Die 23
  gezielten AppModel-/Lesepfad-Tests bestätigen den unveränderten Vertrag.

## [0.23.0] — 2026-08-22

### Inkompatibel (Library-Produkte `TagExplosionCore`, `EInvoiceCore`)

Zwei Änderungen aus 0.22.2 waren quellinkompatibel und hätten dort keinen
Patch-Sprung verdient; sie werden hier als Minor-Sprung nachgetragen:

- `ImageCoreFields.rating` ist seit 0.22.2 `Int?` statt `Int`: `nil` heißt
  „die Datei trägt kein Rating-Tag“, −1 ist der echte Wert „abgelehnt“.
  Aufrufer, die `rating` als `Int` lesen oder `-1` als Leerwert benutzen,
  müssen auf das Optional umstellen. Die Abwesenheitssemantik bleibt, sie
  ist fachlich richtig (siehe 0.22.2).
- `EInvoiceReader.containsInvoice(url:)` war in 0.22.2 entfernt worden und
  ist wieder da — als veralteter Wrapper (`@available(*, deprecated)`) mit
  dem bisherigen Verhalten. Neuer Code nutzt `sniffXML(url:)` für XML und
  `read(url:)` für PDF.

### Behoben

- Der Bewertungs-Picker kennt jetzt „abgelehnt“ (−1). Vorher passte ein
  abgelehntes Bild zu keinem Eintrag im Einzel- und im Batch-Editor, und die
  Auswahl blieb leer, obwohl die Datei einen Wert trug. Andere tolerierte
  Bestandswerte (etwa 7 aus einer fremden Datei) erscheinen als eigener,
  sichtbarer Eintrag statt still zu verschwinden.
- Der Installer-Regressionstest vergisst jede Hintergrund-PID, sobald er sie
  eingesammelt hat, und beendet beim Abbruch nur noch Kinder, die wirklich
  noch laufen. Vorher konnte das Aufräumen eine inzwischen neu vergebene
  Prozessnummer — also einen fremden Prozess — treffen.

## [0.22.2] — 2026-08-20

### Behoben

- Eine E-Rechnung wird auch dann gefunden, wenn im PDF ein sehr großer
  Fremdanhang davor liegt. Vorher beendete ein einziger übergroßer Anhang die
  Suche, und die Datei galt als „keine E-Rechnung“, obwohl andere Programme
  die Rechnung anzeigten.
- Eine unkomprimiert eingebettete Rechnung über 256 KiB wird gelesen. Die
  Größenschranke gegen Dekompressionsbomben galt bisher auch für Anhänge, die
  gar nicht komprimiert sind.
- Ein Bild-Rating von −1 („abgelehnt“, so schreiben es Adobe Bridge und
  Lightroom) ist jetzt ein echter Wert und kein Leerwert mehr: Ein
  Wiederherstellen aus dem Backup schreibt es zurück, statt das Tag zu
  löschen. „Kein Rating“ heißt jetzt „das Feld fehlt“. Ältere Backups
  (Schema 1) werden weiterhin gelesen und dabei richtig umgedeutet.
- `tagx exif show` zeigt jedes vorhandene Rating an, auch ein negatives. Die
  Textausgabe verschwieg es, während `--json` es ausgab.
- Tags mit Anführungszeichen im Wert (`Der "Bär" aus der Straße`) werden
  wieder vollständig richtig gedeutet; das Anführungszeichen galt fälschlich
  auch außerhalb von JSON als Feldgrenze.
- Umlaute neben typografischen Zeichen bleiben erhalten: „Café – Bar“ wurde
  wegen des Gedankenstrichs komplett falsch gedeutet („CafÈ ñ Bar“). Die App
  wählt die Kodierung jetzt nach dem plausibleren Gesamtbild des Feldes und
  kennt Windows-1252, die in Musikdateien übliche Kodierung.
- Beim Beenden springt ein Fenster nur noch nach vorn, wenn dort auch
  wirklich eine Frage oder ein Dialog erscheint.
- Bleibt ein angefordertes Fenster aus, wird auch beim zweiten und jedem
  weiteren Mal nachgefasst. Nach dem ersten Fehlversuch war das Nachfassen
  vorher für den Rest der Sitzung abgeschaltet.

### Geändert

- Die drei GUI-Selbsttests teilen sich einen gemeinsamen Unterbau
  (`scripts/lib/gui-testkit.swift`) und heißen jetzt alle `.sh`. Sie beenden
  nur noch Instanzen, die sie selbst gestartet haben — auch dann, wenn während
  des Laufs eine weitere Tag Explosion dazukommt. `scripts/dev-uitest.sh`
  startet eine eigene Instanz, statt in die gerade geöffnete Datei des
  Nutzers zu schreiben.

## [0.22.1] — 2026-08-18

### Behoben

- Beim Beenden gehen keine Änderungen mehr verloren, die erst während der
  Rückfragen entstehen: Solange ein Fenster fragt, bleiben die übrigen
  bedienbar. Die App fragt jetzt in Runden gegen den aktuellen Stand und
  beendet sich erst, wenn wirklich kein Fenster mehr etwas zu verlieren hat —
  auch ein Fenster, das während der Runde dazukommt, wird gefragt.
- Bleibt ein angefordertes Fenster aus (etwa weil der Neustart des Programms
  scheitert), blockiert das nicht mehr jede weitere Anforderung bis zum
  nächsten Programmstart: Die Anforderung wird nach kurzer Frist einmal
  wiederholt und danach wieder freigegeben.
- Ein gesichertes negatives Bild-Rating (etwa −2 aus einer fremden Datei)
  wird beim Wiederherstellen exakt zurückgeschrieben. Vorher löschte der
  Import das Rating-Tag und meldete anschließend einen Fehler — nachdem die
  Datei bereits verändert war. „Kein Rating“ bleibt allein die −1.
- Umlaute innerhalb desselben Feldes werden einheitlich gedeutet: Aus dem
  MacRoman-Tag „Bäckereistraße“ wurde vorher „Bäckereistra§e“, weil die
  Kodierung je Byte-Folge statt je Feld entschieden wurde.
- Der Menüpunkt „Neues Fenster“ heißt bei englischer Systemsprache jetzt
  „New Window“.

### Geändert

- Bei präparierten PDFs endet die Anhangs-Suche nach 64 MiB entpackter
  Gesamtmenge; verworfene Anhänge zählen dabei mit. Dieselbe
  Dekompressionsbombe kann so nicht mehr beliebig oft entpackt werden.

## [0.22.0] — 2026-08-17

### Hinzugefügt

- „Neues Fenster“ (⌘N) im Ablage-Menü. Jedes Fenster hat seine eigene
  Dateiliste und Auswahl; Speichern und Verwerfen wirken immer auf das
  Fenster, in dem gerade gearbeitet wird.
- Der Fenstertitel vertritt jetzt die geöffnete Datei: mit Datei-Icon und
  dem gewohnten Pfadmenü bei Command-Klick auf den Titel. Weicht der
  Tag-Titel vom Dateinamen ab, steht der Dateiname daneben im Untertitel.

### Behoben

- Nach dem Schließen des letzten Fensters war die App eine Sackgasse: Es ließ
  sich kein Fenster mehr öffnen, und eine im Finder geöffnete Datei
  verschwand kommentarlos. Dateien landen jetzt im vordersten Fenster — und
  wenn keines offen ist, legt das Öffnen eines an.
- Die E-Rechnungs-Ansicht nutzt die Fensterbreite: Die Spalte mit den
  EN-16931-Bezeichnungen wächst mit der verfügbaren Breite, statt fest
  380 Punkte zu belegen. Damit brechen Elementnamen und Werte schon bei
  Standard-Fenstergröße nicht mehr mitten im Wort um.

### Geändert

- Die Seitenleiste mit der Dateiliste ist bei einer einzelnen Datei
  standardmäßig eingeklappt und öffnet sich ab der zweiten Datei. So steht
  dem Editor die volle Fensterbreite zur Verfügung.

## [0.21.25] — 2026-08-16

### Behoben

- Präparierte Rechnungs-PDFs können die App nicht mehr ausbremsen: Anhänge
  werden vor dem Entpacken an ihrer deklarierten Größe geprüft (Filterketten
  und angekündigte Riesen-Anhänge werden übersprungen), und die Suche im
  Namensbaum hat neben der Tiefen- jetzt auch eine Knoten-Obergrenze gegen
  sich selbst referenzierende Bäume.
- Eine gültige Factur-X-/ZUGFeRD-Rechnung im AF-Array wird auch dann
  gefunden, wenn viele fremde XML-Anhänge im Namensbaum davorstehen: Das
  AF-Array wird zuerst gelesen, und die in XMP deklarierte Rechnungsdatei
  hat einen reservierten Platz im Anhangs-Budget.
- Die Profil-Erkennung (BT-24) akzeptiert bekannte URN-Stämme nur noch am
  Anfang einer #-Komponente. Eine fremde Kennung, die einen echten Stamm
  lediglich enthält, erscheint jetzt ehrlich als „EN 16931-basiert?“.
- Das Auto-Backup vor einem Batch-Speichern scheitert nicht mehr an
  fachfremden Bestandswerten (etwa von exiftool gelesenes Rating 6 oder
  GPS 91/181): Der Export sichert den Bestand, und erst der Import prüft je
  Eintrag gegen den Zielzustand — vor der Papierkorb-Sicherung und im
  Dry-run genauso wie im echten Lauf.
- EPUB-Backups sind wieder vollständig wiederherstellbar: Ein Serienindex
  ohne Serie (calibre:series_index) und GIF-/WebP-Cover — beides in fremden
  EPUBs verbreitet — können jetzt auch geschrieben werden, nicht nur
  exportiert. Für mobi/azw3/fb2 gelten unverändert JPEG/PNG und die Regel
  „Index braucht Serie“.
- Ein einzelnes fremd kodiertes Byte in einem MediaInfo-Bericht verstümmelt
  keine gültigen UTF-8-Tags (etwa Emoji) mehr, und als Surrogate-Escape
  gelieferte MacRoman-Bytes (z.B. „ä“) werden korrekt gedeutet statt als
  Steuerzeichen zu enden.
- Wird während eines reinen Feld-Speicherns das unveränderte Originalcover
  erneut ausgewählt, gilt der Eintrag nach dem Speichern wieder als sauber,
  statt beim nächsten Speichern die Datei ohne Inhaltsänderung
  auszutauschen.
- Die Installer-Sperre entsteht jetzt atomar mitsamt Besitzerangabe
  (Symlink statt Verzeichnis + Datei), und die Übernahme einer verwaisten
  Sperre prüft den Besitzer im gegenseitigen Ausschluss erneut — zwei
  Wettläufe, in denen parallele Installationen dieselbe App gleichzeitig
  verändern konnten, sind damit geschlossen.
- Der GUI-Selbsttest `scripts/dev-screenshot.sh` beendet die Test-App auch
  in allen Fehlerpfaden zuverlässig (warten, notfalls hart beenden), statt
  sie sichtbar weiterlaufen zu lassen.

## [0.21.24] — 2026-08-15

### Geprüft

- Die CodeQA-Kampagne ist mit allen 14 Bereichen und vier
  Querschnittsthemen abgeschlossen. Zwölf Bereiche wurden verbessert; zwei
  Bereiche waren nach vollständiger Prüfung bereits sauber.
- Der Abschlusslauf bestand mit 138 Core-/CLI-Tests in 13 Suites, 30
  App-Tests in vier Suites und einem App-Release-Build ohne Swift-Warnung.
- Die Schichtentrennung zwischen portablem Core, CLI und App bleibt passend.
  Als belegte spätere Teilungsgrenze bleibt `AppModel.swift`, das Laden,
  Speichern, Konflikte, Archivimporte und App-Lebenszyklus bündelt.

## [0.21.23] — 2026-08-15

### Behoben

- Die beiden Icon-Generatoren verwenden je Lauf einen eigenen Tempordner und
  können parallel ausgeführt werden, ohne sich gegenseitig das Iconset zu
  löschen.
- Ein nicht anlegbarer Ausgabeordner oder ein fehlgeschlagener `iconutil`-
  Aufruf liefert jetzt einen Fehlercode, statt trotz „FEHLER“-Text erfolgreich
  zu enden. Ein headless Regressionstest läuft auch in der macOS-CI.
- Der Screenshot-Selbsttest meldet nur noch Erfolg, wenn App-Aktivierung,
  Fensterermittlung, `screencapture`, eine nichtleere PNG-Datei und die
  abschließende App-Terminierung tatsächlich erfolgreich waren.

## [0.21.22] — 2026-08-15

### Behoben

- Cover-Drop: Bei mehreren abgelegten Dateien werden die Provider jetzt in
  Reihenfolge bis zum ersten gültigen und für den Editor erlaubten Bild
  geprüft. Eine kaputte erste Datei oder ein für E-Books unzulässiges GIF
  verdeckt kein folgendes JPEG oder PNG mehr.
- Das gemeinsame asynchrone Drop-Handling erfüllt die Swift-6-
  Nebenläufigkeitsregeln; der App-Release-Build ist dadurch frei von
  Swift-Warnungen.
- Der Cover-Export verwendet für BMP-Daten `.bmp` und für unbekannte Daten
  `.bin`, statt beide fälschlich als JPEG zu benennen.

## [0.21.21] — 2026-08-15

### Geprüft

- CodeQA: App-Szene, Finder- und Datei-Drop-Öffnen, Fenster- und
  App-Terminierung, Konfliktdialoggrenzen, Einstellungen sowie das
  Homebrew-Installationsangebot wurden vollständig geprüft. Die App-Suite,
  der Release-Build und der große Fehlerausgabe-Test des Installers bestanden
  ohne Bereichsabweichung.

## [0.21.20] — 2026-08-15

### Behoben

- E-Rechnungen: Die Profilauflösung verlangt jetzt die bekannten
  XRechnung-, Peppol-, Factur-X- oder ZUGFeRD-URN-Stämme. Ähnlich benannte
  fremde Kennungen werden nicht mehr als bekannter Standard ausgegeben.
- Bei mehreren Rechnungs-XMLs in einem PDF gewinnt der in XMP deklarierte
  Dateiname. Ohne Deklaration bleibt die PDF-Anhangsreihenfolge erhalten,
  statt unbekannte Dateinamen alphabetisch umzudeuten.
- Nur veröffentlichte Factur-X-/ZUGFeRD-XMP-Namensräume dürfen die
  Rechnungsdeklaration und damit die Anhangsauswahl bestimmen.
- CII-Datumswerte im Format 102 erhalten nur dann eine ISO-Lesehilfe, wenn
  Jahr, Monat und Tag einen wirklichen Kalendertag bilden. Der Rohwert bleibt
  bei ungültigen Angaben unverändert sichtbar.

## [0.21.19] — 2026-08-15

### Behoben

- MediaInfo: Jeder Track und sein verschachtelter Zusatzblock behalten jetzt
  ihre eigene Feldreihenfolge. Zuvor übernahm jeder weitere Track unbemerkt
  die Reihenfolge des ersten.
- Kaputtes oder strukturell falsches MediaInfo-JSON wird als Fehler gemeldet,
  statt wie ein erfolgreicher Bericht ohne Tracks auszusehen.
- Großgeschriebene Surrogate-Escapes und MacRoman-Rohbytes aus alten Tags
  werden repariert, ohne dabei häufige Latin-1-Zeichen falsch umzudeuten.
- Ein langsamer alter MediaInfo-Aufruf kann nach einem Dateiwechsel nicht mehr
  den Bericht der nun ausgewählten Datei im SwiftUI-Tab überschreiben.

## [0.21.18] — 2026-08-15

### Geprüft

- CodeQA: TagLib-Ladepfad- und Auslieferungstests wurden nach dem gemeinsamen
  Tempordner-Helfer erneut geprüft. Ein echter Release-/Property-List-Build,
  Installer-Rollback, Mindestversionen und die drei Testtreiber bestanden auch
  mit einem gesetzten, nicht vorhandenen `TMPDIR`.

## [0.21.17] — 2026-08-15

### Behoben

- Tests: TagLib-, Installer- und Mindestversions-Regressionen wählen ihren
  Arbeitsordner über einen gemeinsamen Helfer. Ein gesetztes, aber nicht mehr
  vorhandenes oder nicht beschreibbares `TMPDIR` fällt kontrolliert auf
  `/tmp` zurück, statt die Suite vor dem eigentlichen Test abzubrechen.
- Ein eigener Shell-Test hält sowohl ein gültiges benutzerdefiniertes
  `TMPDIR` als auch den Rückfall bei einem fehlenden Elternordner fest und
  läuft in der macOS-CI mit.

## [0.21.16] — 2026-08-15

### Geprüft

- CodeQA: Medienerkennung und Ordnerfilterung wurden nach der neuen
  XML-Streaming-Erkennung erneut geprüft. Vier gezielte Tests bestätigen
  lange XML-Vorspänne, fremde Namensräume, reguläre Dateien und unveränderte
  kanonische Deduplizierung.

## [0.21.15] — 2026-08-15

### Behoben

- E-Rechnungen: Die schnelle XML-Erkennung liest als Stream bis zum ersten
  Start-Element und prüft dort Wurzelname und aufgelösten Namensraum. Gültige
  Rechnungen mit mehr als 8 KiB Prolog oder Kommentaren werden nicht mehr
  übersehen; gleichnamige Fremd-XMLs gelten nicht mehr als Rechnung.
- Medienerkennung, direkte XML-Prüfung und PDF-Anhangssuche verwenden damit
  dieselbe parserbasierte Regel, ohne große XML-Dateien für einen Ordner-Scan
  vollständig in den Speicher zu laden.

## [0.21.14] — 2026-08-15

### Geprüft

- CodeQA: Die zentrale Medienerkennung wurde vollständig auf Formatzuordnung,
  reguläre Dateien, rekursive Ordnerauflösung, Symlink-Deduplizierung und
  stabile Sortierung geprüft. Die abweichende XML-Rechnungserkennung ist als
  eigener priorisierter Querschnittsfund festgehalten.

## [0.21.13] — 2026-08-15

### Geprüft

- CodeQA: Archiv-/Kollisions- und CLI-Tagregressionen wurden nach der
  Konsolidierung ihrer Prozessausgabe erneut an den Aufrufgrenzen geprüft.
  Drei beziehungsweise sieben gezielte Tests sowie die vollständige Suite mit
  130 Tests bestätigen den unveränderten Fachvertrag.

## [0.21.12] — 2026-08-15

### Behoben

- Tests: Drei CLI-Prozesshelfer sind in einer gemeinsamen Implementierung
  zusammengeführt, die Standard- und Fehlerausgabe gleichzeitig leert. Große
  Ausgaben können das Kind dadurch nicht mehr an einer vollen zweiten Pipe
  blockieren; eine Regression prüft je 1 MiB auf beiden Kanälen.

## [0.21.11] — 2026-08-15

### Behoben

- CLI: `tagx set` lehnt leere Tag-Schlüssel sowie leere Quellen oder Ziele
  beim Kopieren vor jeder Dateiänderung ab. TagLib hatte einen leeren Schlüssel
  zuvor tatsächlich gespeichert.
- CLI: `tagx cover set` prüft die Bildsignatur, bevor eine Sicherung oder
  Änderung beginnt; beliebige Nicht-Bilddaten werden nicht mehr eingebettet.
- CLI: Der Cover-Export überschreibt keine vorhandenen Dateien mehr. Alle
  Zielkollisionen werden vorab geprüft und die Ausgaben zusätzlich exklusiv
  angelegt.
- CLI: BMP-Cover erhalten `.bmp`; unbekannte Typen werden als `.bin` statt
  fälschlich als JPEG exportiert.

## [0.21.10] — 2026-08-15

### Geprüft

- CodeQA: Die gemeinsame Bildfeldvalidierung wurde an ihren Grenzen in
  App-Speicherung, Archivimport und Bild-Schreibweg erneut geprüft. Die
  gezielten Regressionen sowie die vollständigen Suiten mit 125 Core-/CLI-
  und 27 App-Tests bestätigen, dass alle drei Bereiche aktuell bleiben.

## [0.21.9] — 2026-08-15

### Behoben

- Bildmetadaten: Eine gemeinsame Core-Regel lehnt Bewertungen außerhalb
  von -1…5, unvollständige GPS-Paare, nichtnumerische Koordinaten sowie Breiten
  außerhalb -90…90° und Längen außerhalb -180…180° ab. Core, CLI, App und
  Archivimport wenden sie vor Werkzeuglauf, Sicherung oder Batch-Mutation an.
- Bereits vorhandene fachfremde Werte blockieren das Bearbeiten anderer Felder
  nicht; erst eine Änderung des betroffenen Felds wird geprüft.

## [0.21.8] — 2026-08-15

### Geprüft

- CodeQA: Der Bild-Metadatenweg über exiftool wurde vollständig auf
  Feldabbildung, Prozessargumente, atomaren Austausch, Dateistempel und
  CLI-Sicherung geprüft. Die bereichsübergreifend uneinheitliche Prüfung von
  Bewertung und GPS ist als eigenes priorisiertes Querschnittsthema erfasst.

## [0.21.7] — 2026-08-15

### Behoben

- EPUB: Eine Änderung des dargestellten Haupttitels erhält weitere Titel wie
  Untertitel samt ihren OPF-Verfeinerungen. Beim ausdrücklichen Löschen werden
  Zielknoten und Verfeinerungen dagegen gemeinsam entfernt.
- EPUB: Ersetzte Schlagwörter hinterlassen keine `refines`-Verweise auf
  entfernte XML-IDs mehr.
- EPUB: Prozentkodierte Manifest-URLs werden vor dem Zugriff auf den
  zugehörigen ZIP-Eintrag dekodiert; Coverdateien mit Leerzeichen im Namen
  lassen sich dadurch lesen und ersetzen.

## [0.21.6] — 2026-08-15

### Behoben

- Build: Ein per `SPARKLE_FEED_URL` gesetzter Testfeed wird mit `plutil`
  statt als unkodierter XML-Text in die `Info.plist` geschrieben. Gültige
  URLs mit Query-Parametern erzeugen dadurch kein unlesbares App-Bundle mehr.
- Der macOS-CI-Test baut ein echtes lokales App-Bundle mit einer solchen URL
  und prüft sowohl die Property List als auch den unveränderten Feedwert.

## [0.21.5] — 2026-08-15

### Behoben

- TagLib-Shim: Der Versionsstring wird einmalig als unveränderlicher
  C++-`static` initialisiert. Parallele Abfragen schreiben nicht mehr
  unkoordiniert in dasselbe Zeichenarray.

## [0.21.4] — 2026-08-15

### Behoben

- Archivimport: Audio-PropertyMaps mit vorhandenen, aber leeren Wertlisten
  werden als unerreichbarer Soll-Zustand vor der ersten Batch-Mutation
  abgelehnt. Zuvor änderte der Import bereits frühere Dateien und meldete den
  unrepräsentierbaren Eintrag bei jedem weiteren Lauf erneut als geändert.

## [0.21.3] — 2026-08-15

### Behoben

- App: Solange die Entscheidung über eine extern geänderte Datei offen ist,
  werden konkurrierende destruktive Aktionen wie App-Terminierung, Import
  oder Entfernen abgewiesen. Dadurch können nicht mehr zwei Konfliktdialoge
  gleichzeitig denselben Editor-Puffer behandeln.

## [0.21.2] — 2026-08-15

### Geprüft

- CodeQA: Der vollständige Dateisicherheitskern (atomarer Austausch,
  Dateistempel, Papierkorb-Sicherung und Platzprüfung) wurde samt direkten
  Grenzen und Integritätstests korrektheitsorientiert geprüft. Es bestand
  kein Änderungsbedarf.

## [0.21.1] — 2026-08-15

Einundzwanzig Funde des Code-Reviews vom 2026-08-15 behoben.

### Behoben

- E-Rechnung: Attribute mit eigener EN-16931-Zuordnung werden jetzt als
  solche ausgewiesen — `unitCode` an Mengen (BT-130/BT-150) und das
  `name`-Attribut am UBL-Zahlungsart-Code (BT-82) erscheinen in App, CLI und
  JSON (`attributeTerms`) mit BT-Nummer und Namen.
- E-Rechnung: `ChargeIndicator` akzeptiert die XML-Schema-Booleans `1`/`0`;
  unbekannte Werte bekommen bewusst keine Nachlass-/Zuschlag-Zuordnung mehr
  (vorher wurde ein Zuschlag mit Wert `1` als Nachlass beschriftet).
- E-Rechnung (UBL): Eine `AdditionalDocumentReference` mit Typcode 130
  (Rechnungsgegenstand, BT-18) wird nicht mehr fälschlich als
  rechnungsbegründende Unterlage (BG-24) gruppiert.
- E-Rechnung: Der Inhalts-Schnelltest prüft jetzt das erste Start-Element
  statt beliebiger Teilstrings (ein Kommentar macht Fremd-XML nicht mehr zur
  Rechnung) und versteht UTF-16.
- E-Rechnung (PDF): Die XMP-Deklaration wird über den aufgelösten
  Attribut-Namensraum erkannt statt über konventionelle Präfixe; die
  Extraktion eingebetteter Dateien filtert Nicht-XML-Anhänge vor dem
  Entpacken und begrenzt Anzahl und Gesamtgröße.
- App: Ein Rechnungs-PDF öffnet auch ohne exiftool (als reine
  Rechnungs-Anzeige); der E-Book-Editor extrahiert und parst ein
  Rechnungs-PDF nur noch einmal statt doppelt.
- App: Eine Cover-Auswahl während eines laufenden Speicherns geht nicht mehr
  verloren; ein Serienindex ohne Serie wird vor der Papierkorb-Sicherung
  abgelehnt statt danach.
- Archiv: `validate` lehnt v1-Archive mit Serienindex-ohne-Serie oder
  Nicht-JPEG/PNG-Covern (z.B. GIF aus bestehenden EPUBs) nicht mehr ab —
  die engeren Regeln gelten erst am tatsächlichen Schreibweg.
- CLI: `tagx invoice --json --terms-only` filtert jetzt auch die
  JSON-Ausgabe; `tagx export` zählt E-Rechnungen nicht mehr als archivierte
  Dateien und lehnt reine Rechnungs-Eingaben ab.
- Installer: Die Sperre schreibt PID **und** Prozessstartzeit (eine
  wiederverwendete PID blockiert Updates nicht mehr), Übernahme verwaister
  Sperren läuft atomar über Umbenennen, das Initialisierungsfenster hat eine
  Wartefrist, und freigegeben wird nur die eigene Sperre. Die Tests warten
  auf die vollständig initialisierte Sperre und decken PID-Wiederverwendung
  und das Initialisierungsfenster ab.
- App-Lokalisierung: Die neuen Oberflächentexte der E-Rechnungs-Anzeige sind
  im String Catalog mit englischen Übersetzungen hinterlegt; die READMEs
  präzisieren, dass die EN-16931-Feldnamen (deutsche Benennungen) in App und
  CLI sprachunabhängig gleich bleiben. Die Drittanbieter-Hinweise nennen die
  Herkunft der Feldnamen jetzt widerspruchsfrei (Benennungen wie in der
  deutschen EN 16931/XRechnung-Spezifikation der KoSIT).
- Test-Attrappe für `install_name_tool` protokolliert Argumente einzeln
  (Argumentgrenzen-Regression war vorher unsichtbar);
  `knowledge/epub-opf-struktur.md` beschreibt Autoren- und Serien-Schreibweg
  jetzt zutreffend getrennt.

## [0.21.0] — 2026-08-14

### Hinzugefügt

- **E-Rechnungen anzeigen** (nur Lesen): ZUGFeRD, Factur-X, XRechnung und
  Peppol BIS in beiden Syntaxen (UN/CEFACT CII und OASIS UBL, Rechnung und
  Gutschrift). Erkannt werden Standard und Profil aus der
  Spezifikationskennung (BT-24, z.B. MINIMUM bis EXTENDED, XRechnung-Version);
  angezeigt wird jedes befüllte Feld mit seiner EN-16931-Feldbezeichnung
  (BT-/BG-Nummer und deutschem Namen). Felder ohne Zuordnung (z.B.
  EXTENDED-Zusatzfelder) bleiben mit Rohpfad sichtbar — es geht nichts
  verloren. Häufige Codes werden entschlüsselt (Rechnungstyp, USt-Kategorie,
  Zahlungsart, Mengeneinheiten, CII-Datumsformat als ISO-Lesehilfe).
- Neues portables Modul `EInvoiceCore` (ohne TagLib-Abhängigkeit) mit
  namensraum-kanonisierendem XML-Baum und den Pfad-Tabellen der
  EN-16931-Syntax-Bindings; PDF-Extraktion (eingebettete Dateien + Factur-X-
  XMP-Deklaration) über CoreGraphics.
- App: `.xml`-Dateien werden angenommen, wenn sie tatsächlich eine
  E-Rechnung enthalten (Inhalts-Schnelltest statt Endungs-Vertrauen); die
  Ansicht ist filterbar (Wert, Element, BT-Nummer, Feldname) und auf
  EN-16931-Felder einschränkbar. PDFs mit eingebetteter Rechnung bekommen im
  E-Book-Editor den zusätzlichen Tab „E-Rechnung“.
- CLI: `tagx invoice` (Text und `--json`, `--terms-only`) für XML- und
  PDF-Rechnungen.
- ZUGFeRD 1.0 (vor EN 16931) wird erkannt und vollständig roh angezeigt,
  bewusst ohne BT-Zuordnung.

## [0.20.2] — 2026-08-11

Alle Punkte dieser Version stammen aus dem Code-Review vom 2026-08-11.

### Geändert

- `tagx ebook show` liest Felder und Cover unter einem gemeinsamen Dateistempel
  und meldet einen Cover-Lesefehler als Fehler, statt ihn als „kein Cover"
  auszugeben. `tagx exif show --all` sichert Kernfelder und Metadatengruppen
  ebenso gemeinsam ab.
- Ein Serienindex ohne Serienname wird abgelehnt, statt einen Schreibvorgang
  auszulösen, bei dem der Index nirgends landet. Coverdaten müssen an ihrer
  Dateisignatur als JPEG oder PNG erkennbar sein — CLI, App und Archivimport
  prüfen das vor der Sicherungskopie.
- Dasselbe Cover in der App erneut auszuwählen ist keine Änderung mehr: Die
  Datei behält Identität und Änderungszeit, es entsteht keine Sicherung. Dafür
  hält die App das gelesene Cover jetzt im Modell — der Editor braucht keinen
  eigenen Dateizugriff mehr.

### Behoben

- `tagx cover set` und `tagx cover remove` reichen den gelesenen Dateistempel
  bis in den atomaren Austausch weiter. Eine zwischen Sicherung und Schreiben
  untergeschobene Datei wird nicht mehr überschrieben.
- Der Archivimport der App gibt die geprüfte Zielliste auch dann verbindlich
  mit, wenn kein Ziel außerhalb des Archivordners liegt. Ein während des
  Save/Discard-Dialogs umgebogener Symlink kann dadurch keine nie angezeigte
  Datei mehr ändern und keinen fremden Editor-Puffer verwerfen.
- Eine geänderte oder gelöschte ISBN lässt den `unique-identifier` des EPUB
  nicht mehr ins Leere zeigen (siehe
  [knowledge/epub-opf-struktur.md](knowledge/epub-opf-struktur.md)).
- `tagx exif set --copy` findet die Roh-Tags einer über eine Verknüpfung
  angegebenen Datei wieder; vorher blieb der Kopierwunsch wirkungslos und der
  Befehl meldete „No changes".
- Die Mindestversionsprüfung des Release-Builds schlägt jetzt geschlossen fehl:
  Ein Fehler von `vtool`, eine fehlende Angabe oder ein zu neuer zweiter
  Architektur-Slice werden nicht mehr übersprungen.
- Der Release-Build erkennt TagLib-Ladepfade auch in Build-Verzeichnissen mit
  Leerzeichen und prüft nach dem Umbiegen, dass jede TagLib-Referenz ins Bundle
  zeigt. Vorher konnte ein formal erfolgreicher Release auf fremden Macs nicht
  starten.
- Zwei gleichzeitige Installationen auf dasselbe Ziel werden über eine Sperre
  serialisiert; der zweite Lauf bricht ab, ohne etwas zu verändern. Während des
  Rollbacks werden Abbruchsignale ignoriert statt zugelassen.
- Die Shell-Tests der Auslieferungsskripte laufen in der CI. Neu dabei:
  Regressionen für die Mindestversionsprüfung und für die TagLib-Ladepfade.

## [0.20.1] — 2026-08-10

Alle Punkte dieser Version stammen aus dem Code-Review vom 2026-08-09.

### Geändert

- Audio-, Bild- und E-Book-Leser verwenden denselben Schnappschussvertrag:
  Inhalt und Datei-Stempel werden vor und nach allen zusammengehörigen Reads
  geprüft. Bei E-Books gehören Felder und Cover zu einem gemeinsamen Stand;
  auch ein vermeintlicher No-op wird vor der Erfolgsmeldung erneut geprüft.
- Die Dokumentation beschreibt jetzt korrekt, dass auch exiftool ausschließlich
  eine Geschwisterkopie innerhalb von `AtomicFileRewrite` verändert. Ein
  zweiter Hardlink bleibt beim atomaren Austausch bewusst auf der alten
  Fassung; behoben wurde die zuvor unerkannte Ersetzung am selben Pfad.

### Behoben

- Der verteilbare macOS-Build bündelt eine gepinnte, prüfsummenverifizierte
  TagLib mit Mindestziel macOS 14 und prüft alle Mach-O-Dateien im App-Bundle.
  Ein Build auf einem neueren macOS kann dadurch nicht mehr unbemerkt eine nur
  dort lauffähige Homebrew-Bibliothek in die als macOS 14+ ausgewiesene App
  übernehmen.
- Archivimporte erfassen Zielpfad, Dateiidentität und Stempel gemeinsam in der
  Vorprüfung und tragen genau diesen Stand bis zum Read, No-op oder atomaren
  Austausch. Eine neue Inode gilt niemals allein wegen desselben Pfads als die
  zuvor geprüfte Datei.
- `tagx exif set` und `tagx ebook set` reichen den gelesenen Stempel bis in den
  atomaren Schreibweg weiter. Fremde Änderungen nach dem Lesen werden weder
  überschrieben noch fälschlich als „No changes" bestätigt.
- E-Book-Backups können Felder und Cover nicht mehr aus zwei nacheinander am
  selben Pfad gesehenen Dateifassungen mischen.
- EPUB-Cover-IDs werden gegen alle IDs des OPF-Dokuments gewählt, nicht nur
  gegen Manifest-IDs.
- Der Installer entfernt ein bei der Endprüfung abgelehntes Bundle auch bei
  einer Erstinstallation. Bei Updates bleibt die gute alte Fassung erhalten,
  falls schon das Zurückholen fehlschlägt.

## [0.20.0] — 2026-08-07

Alle Punkte dieser Version stammen aus dem Code-Review vom 2026-08-06.

### Geändert

- Bild-Metadaten schreibt exiftool nicht mehr direkt in die Originaldatei,
  sondern in eine Geschwisterkopie; erst nach der Prüfung ersetzt sie das
  Original in einem atomaren Schritt, und der Datei-Stempel wird unmittelbar
  davor noch einmal verglichen. Eine fremde Änderung während des
  exiftool-Laufs kann so nicht mehr still verworfen werden. Nebenwirkung wie
  schon bei Audio: Die Datei bekommt eine neue Inode, zusätzliche Hardlinks
  zeigen danach weiter auf den alten Stand.
- `tagx set` bricht mit einer Fehlermeldung ab, wenn ein anderes Programm die
  Datei zwischen Lesen und Schreiben verändert hat — auch dann, wenn sich aus
  Sicht des gelesenen Standes gar nichts ändern müsste. Vorher meldete der
  Befehl in diesem Fall „0 field(s) changed" und Erfolg, obwohl der gewünschte
  Wert nicht in der Datei stand.

### Behoben

- Die Rückfrage „Datei wurde außerhalb geändert" führt genau die angeklickte
  Entscheidung aus. Vorher räumte das Schließen des Dialogs die bestätigte
  Datei aus der Warteschlange: Sie wurde nicht gespeichert, und die Bestätigung
  traf stattdessen die nächste Datei ohne deren eigene Rückfrage.
- Archiv-Import: Jedes Ziel wird unmittelbar vor seiner Änderung erneut auf
  Dateiidentität geprüft. Wird eine noch nicht bearbeitete Datei während des
  laufenden Imports durch eine Verknüpfung auf eine andere Datei ersetzt,
  bleibt diese unangetastet; der Eintrag erscheint als fehlgeschlagen. Der beim
  Lesen erhobene Stempel wandert außerdem bis in den Schreibvorgang.
- Tag-Export und Tag-Sicherung erzeugen kein Archiv mehr, das der eigene Import
  später ablehnen würde (etwa eine Bildbewertung außerhalb von -1 bis 5). Eine
  solche Sicherung ließe sich nicht wiederherstellen.
- EPUB: Die id einer neu geschriebenen Serie weicht allen im OPF vergebenen ids
  aus, nicht nur denen der `<meta>`-Elemente. Vorher konnte eine doppelte
  XML-ID entstehen und die zugehörigen `refines`-Verweise mehrdeutig machen.
- E-Book-Schreibweg: Innerhalb der Geschwisterkopie entsteht keine zweite
  Vollkopie mehr, und Fehlermeldungen nennen die gewählte Datei statt des
  versteckten Zwischenpfads.
- Eine Videodatei, die zwischen Auswahl und Lesen verschwindet, landet nicht
  mehr als schreibgeschützter Platzhalter in der Liste.
- `install.sh` stellt die bisherige Installation wieder her, wenn der Austausch
  abgebrochen wird oder die abschließende Prüfung des installierten Bundles
  fehlschlägt. Vorher konnte `/Applications/TagExplosion.app` ganz verschwinden
  oder ein abgelehntes Bundle stehen bleiben.
- `build.sh --debug` behält seine Debug-Symbole; gestrippt wird nur noch der
  Release-Build.
- Die CLI-Tests erzeugen ihre Audio-Fixture selbst. Ein gefilterter Testlauf
  auf einem frischen Checkout scheiterte vorher am fehlenden `sample.mp3`.

## [0.19.0] — 2026-08-03

### Behoben

- Dateisicherheit: Der beim Lesen erhobene Datei-Stempel wird jetzt bis
  unmittelbar vor den atomaren Austausch mitgeführt und dort erneut geprüft.
  Ändert ein anderes Programm die Datei währenddessen, bricht das Speichern ab,
  statt die fremde Änderung zu verwerfen. Der Stempel enthält zusätzlich die
  Dateikennung, damit auch eine gleich große Ersetzung mit erhaltener
  Änderungszeit auffällt.
- Die App liest Inhalt und Stempel als einen zusammengehörigen Schnappschuss.
  Vorher konnten alte Daten mit dem Stempel einer neueren, fremden Dateiversion
  zusammenkommen — das nächste Speichern hätte diese Version ungefragt
  überschrieben.
- Beim Speichern mehrerer Dateien bekommt jede Datei mit fremder Änderung ihre
  eigene Rückfrage. Vorher überschrieb ein zweiter Konflikt den ersten: Der
  Dialog gehörte dann zur falschen Datei.
- EPUB: Eine Autorenänderung löscht keine Mitwirkenden mit anderer Rolle
  (Herausgeber, Übersetzer) mehr, und eine Serienänderung lässt unabhängige
  Sammlungen des Buchs stehen. Platzmangel wird wieder als solcher gemeldet.
- Archiv-Import: Wird ein freigegebenes Ziel nach der Anzeige durch eine
  Verknüpfung auf eine andere Datei ersetzt, bricht der Import ab.
  Bildbewertungen außerhalb von -1 bis 5 und Serienangaben für PDF werden vor
  jeder Änderung abgelehnt. Zwei Sicherungen desselben Ordners innerhalb einer
  Sekunde überschreiben sich nicht mehr.
- Papierkorb-Sicherung: parallele Sicherungen laufen serialisiert, ein
  gemerkter Stand gilt nur solange seine Kopie wirklich existiert, und ein
  Stapel wird vor der ersten Kopie im Ganzen gegen den freien Platz geprüft.
  Auf Nicht-APFS-Datenträgern schlägt die Platzprüfung nicht mehr grundlos fehl.
- `tagx set` schreibt nur noch, wenn sich wirklich etwas ändert, und meldet die
  echte Zahl geänderter Felder.
- `./install.sh` beendet eine laufende App nur noch regulär und bricht ab, wenn
  sie nicht beendet wird; ungesicherte Änderungen gehen dadurch nicht mehr
  verloren. Das neue Bundle wird erst vollständig geprüft und dann eingesetzt —
  eine fehlgeschlagene Aktualisierung lässt die alte Installation stehen.

### Geändert

- Die in-place arbeitenden Backend-Methoden von `TagFile` und `EbookTool` sind
  nicht mehr Teil der öffentlichen Core-Schnittstelle. Schreiben läuft von außen
  ausschließlich über den abgesicherten Transaktionsweg.
- `THIRD-PARTY-NOTICES.md` und die READMEs beschreiben jetzt genau, was beim
  Bündeln an TagLib und Sparkle verändert wird (Install-Namen, entfernter
  `XPCServices`-Ordner, Neusignierung) statt sie pauschal „unverändert" zu
  nennen.

## [0.18.0] — 2026-07-29

### Hinzugefügt

- Fehlen `mediainfo` oder `exiftool`, bietet die App bei jedem Start an, die
  fehlenden Formeln über Homebrew zu installieren (mit Fortschrittsanzeige und
  ehrlicher Fehlermeldung); ohne Homebrew verweist sie auf brew.sh. „Später"
  verschiebt auf den nächsten Start, „Nicht mehr fragen" beendet das Angebot
  dauerhaft. Calibre bleibt bewusst außen vor (optionales Extra, Cask statt
  Formel).

## [0.17.3] — 2026-07-25

### Geändert

- `docs/sparkle-release.md` um die beiden Stolpersteine des ersten echten
  Release-Laufs ergänzt: Die Umgebung `github-pages` muss neben `main` auch
  Tags (`v*`) zum Deployment zulassen, sonst lehnt sie den vom Release
  ausgelösten Lauf ab; und `sign_update --verify` braucht `--account`, um den
  Feed gegen das DMG zu prüfen.

## [0.17.2] — 2026-07-25

### Hinzugefügt

- Social-Preview-Bild für GitHub (`docs/social-preview.png`) samt
  reproduzierbarem Generator `scripts/gen-social-preview.py`.

### Geändert

- `docs/sparkle-release.md`: genaue Befehle für den Export des
  Sparkle-Schlüssels (mit `--account`, ohne ihn je auf stdout zu zeigen), der
  Release-Ablauf verweist jetzt auf `release.sh`, und es steht dort, warum
  dieses Projekt seinen eigenen Schlüssel behält, obwohl Sparkle einen
  Schlüssel für beliebig viele Apps erlaubt: Jede bereits verteilte Fassung
  akzeptiert nur Updates, die zu ihrem eingebauten `SUPublicEDKey` passen.

## [0.17.1] — 2026-07-25

### Behoben

- Die Bildvorschau ließ ein `NSImage` aus einem Hintergrund-Task auf den
  MainActor wandern. Mit älteren Swift-6-Toolchains als der lokalen ist das ein
  Übersetzungsfehler — gefunden vom ersten CI-Lauf auf GitHub. Gelesen werden
  jetzt die Bytes, das Bild entsteht auf dem MainActor.

## [0.17.0] — 2026-07-25

### Hinzugefügt

- `install.sh`: baut die App als Release, signiert sie mit Developer ID und
  Hardened Runtime, notarisiert sie bei Apple, heftet das Ticket an und
  installiert sie nach `/Applications` — aber erst, nachdem Stapler,
  Gatekeeper und Signatur die Notarisierung bestätigt haben.
  `--no-notarize` baut ein schnelles Testbundle, das im Projektordner bleibt.
- `release.sh`: erzeugt das verteilbare, notarisierte DMG mit Hintergrundbild
  und Finder-Layout.
- Beide Skripte fragen einmal nach dem lokalen notarytool-Schlüsselbundprofil
  und merken sich nur dessen Namen clone-lokal. Damit laufen sie auf jedem Mac,
  ohne dass etwas Vertrauliches im Repository landet.
- `THIRD-PARTY-NOTICES.md` mit den vollständigen Lizenztexten der
  mitgelieferten und gelinkten Komponenten (TagLib, Sparkle, ZIPFoundation,
  swift-argument-parser) und der Begründung, warum die nur aufgerufenen
  Programme lizenzrechtlich nicht durchgreifen. Ersetzt `THIRD-PARTY.md` und
  liegt auch im App-Bundle.
- READMEs: App-Symbol im Kopf und ein eigener Abschnitt darüber, wie die
  Dateien geschützt werden.

### Behoben

- AVI-Dateien ließen sich nicht öffnen, obwohl sie als „nur Anzeige"
  angekündigt sind: TagLib kann AVI nicht lesen, und der Read-only-Fallback
  griff nur beim Öffnen, nicht beim Neuladen. Er liegt jetzt an einer Stelle
  für alle Lesewege. Eine wirklich kaputte Audiodatei meldet dagegen weiterhin
  einen Fehler, statt einen leeren Editor zu zeigen.

## [0.16.1] — 2026-07-25

### Behoben

- Eine Datei aus dem Finder zu öffnen („Öffnen mit …", Ziehen aufs
  Dock-Symbol, `open -a`) funktionierte nicht, wenn die App dabei startete:
  Sie lief unsichtbar ohne Fenster weiter und lud die Datei nie. Beim Start
  mit einer Datei legt SwiftUI kein Fenster an, und macOS liefert das
  Öffnen-Ereignis nur an ein vorhandenes Fenster aus. Die App sorgt jetzt
  selbst dafür, dass ein Fenster erscheint, und nimmt die Datei über den
  App-Delegate entgegen statt über SwiftUIs `onOpenURL`.

## [0.16.0] — 2026-07-25

### Hinzugefügt

- **Abgesicherter Modus** (Standard an): Vor jeder Änderung wandert eine
  unveränderte Kopie der Datei in den Papierkorb — gesammelt in einem Ordner
  je Sitzung und je Datenträger. Zum Wiederherstellen die Kopie zurückziehen,
  zum Aufräumen den Papierkorb leeren. Auf APFS entsteht die Kopie als Klon
  und belegt zunächst keinen zusätzlichen Platz. Abschaltbar in den
  Einstellungen (⌘,) sowie per `--no-backup` bzw. `TAGX_NO_BACKUP=1` in der
  CLI.
- Warnung, wenn eine geöffnete Datei zwischenzeitlich von einem anderen
  Programm geändert wurde. Gespeichert wird erst nach ausdrücklicher
  Bestätigung; der fremde Stand liegt dann als Kopie im Papierkorb.
- Prüfung des freien Speicherplatzes, bevor eine Datei geschrieben wird.
- GitHub-Actions-Workflow, der Core, CLI und App auf macOS baut und testet.

### Geändert

- Audio- und Video-Tags werden nicht mehr in-place geschrieben: Die Änderung
  entsteht an einer Geschwisterkopie, wird geprüft (Datei wieder lesbar,
  Kanäle, Samplerate und Spielzeit unverändert) und ersetzt das Original erst
  danach in einem atomaren Schritt. Ein Absturz, ein Formatfehler oder ein
  voller Datenträger kann keine halb geschriebene Datei mehr hinterlassen.
  Nebenwirkung: Die Datei bekommt dabei eine neue Inode, zusätzliche Hardlinks
  zeigen danach weiter auf den alten Stand.
- Dateipfade gehen immer absolut an mediainfo, exiftool und `ebook-meta`,
  damit ein Dateiname mit führendem Bindestrich nicht als Option gelesen wird.

### Behoben

- Die Prüfung auf fremde Änderungen war wirkungslos, weil `URL.resourceValues`
  einmal gelesene Werte zwischenspeichert. Sie liest den Dateizustand jetzt
  ungepuffert.
