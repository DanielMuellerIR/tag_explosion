# Tag Explosion unter Linux

Die Linux-Oberfläche verwendet Tauri 2 und Rust. Dieselben Swift-Module wie
unter macOS lesen und schreiben die Dateien: `TagExplosionApplication`,
`TagExplosionCore`, `EInvoiceCore` und der dynamisch gelinkte TagLib-Shim.
Die lokalen Programme `tagx-engine` (Desktop-Worker) und `tagx` (CLI) gehören
zum Paket; Swift muss auf dem Zielsystem nicht installiert sein. Die Oberfläche
lädt keine entfernten Webseiten. Sie verwendet wie die Windows-Fassung die lokal
eingebettete Schrift Inter 4.1 in geraden und kursiven Schnitten. Für technische
Ausgaben haben Cascadia Mono und Consolas Vorrang vor der System-Festbreitenschrift.
Eine systemweite Schriftinstallation ist nicht erforderlich.

## Voraussetzungen und Installation

Das x86_64-AppImage wird auf Ubuntu 24.04 gebaut (glibc mindestens 2.39).
Linux Mint 22 und aktuelle Arch-basierte Distributionen werden unterstützt.
GTK 3, WebKitGTK 4.1, FUSE 2 und ein Secret-Service-Schlüsselbund gehören zur
Desktopumgebung. Ohne FUSE kann das AppImage mit
`--appimage-extract-and-run` gestartet werden.

MediaInfo, ExifTool, FFmpeg, ImageMagick, Chromaprint und gegebenenfalls Calibre
bleiben getrennte Systemprogramme. Sie ermöglichen technische Informationen,
Bild-/PDF-Metadaten, Cover-Konvertierung, Fingerabdrücke beziehungsweise weitere
E-Book-Formate. Die TagLib- und QPDF-Bibliotheken sowie die geprüften lokalen
Rechnungsprüfer einschließlich Java werden mitgeliefert.

Linux Mint / Ubuntu:

```sh
sudo apt install libfuse2t64 libgtk-3-0t64 libwebkit2gtk-4.1-0 \
  mediainfo libimage-exiftool-perl ffmpeg imagemagick libchromaprint-tools
# Für MOBI/AZW3/FB2 zusätzlich:
sudo apt install calibre
```

Arch-basierte Distributionen:

```sh
sudo pacman -S fuse2 gtk3 webkit2gtk-4.1 mediainfo perl-image-exiftool \
  ffmpeg imagemagick chromaprint
# Für MOBI/AZW3/FB2 zusätzlich:
sudo pacman -S calibre
```

Aus einem Linux-Release das AppImage, seine `.sig`, `install.py` und `icon.png`
in denselben Ordner laden. Die drei Quellen-ZIPs gehören ebenfalls zum Release. Das Installationsskript prüft die eingebettete
Herausgebersignatur mit OpenSSL, bevor es Dateien ersetzt:

```sh
python3 install.py TagExplosion-VERSION-x86_64.AppImage
```

Installation, CLI-Link (`~/.local/bin/tagx`) und Desktop-Eintrag liegen im
Benutzerkonto. Mit `--no-cli` lässt sich die Einrichtung des CLI-Links
abschalten; `--no-desktop` verzichtet auf den Desktop-Eintrag (nützlich auf
Headless-Systemen). Fremde `tagx`-Dateien oder -Symlinks bleiben stets
unberührt. Es ist kein Root-Zugriff für Installation oder Updates erforderlich.
Originaldateien werden über dieselben abgesicherten Schreibwege wie in der
Mac-App bearbeitet.

## CLI (`tagx`) im AppImage

Das AppImage startet `usr/bin/tagx` ohne grafische Oberfläche, wenn es über den
Symlink `tagx` (ausgewertet über `ARGV0`) oder explizit mit `--tagx` aufgerufen
wird:

```sh
tagx capabilities --json
./TagExplosion-VERSION-x86_64.AppImage --tagx capabilities --json
# Ohne FUSE (Container, Headless-Server):
./TagExplosion-VERSION-x86_64.AppImage --appimage-extract-and-run --tagx --version
APPIMAGE_EXTRACT_AND_RUN=1 tagx --version
```

Nach einem In-App-Update einer älteren Installation legt die Linux-App beim
ersten Start der neuen Version einmalig `~/.local/bin/tagx` an, sofern sie als
reguläre Benutzerinstallation (`~/.local/opt/tag-explosion/TagExplosion.AppImage`)
läuft und dort kein fremdes `tagx` liegt. Da Updates das AppImage atomar am
selben Pfad ersetzen, bleibt der Link bei künftigen Updates gültig. Bei einer
Rückkehr auf `TagExplosion.previous.AppImage` vor `0.55.0` enthält die vorige
Datei noch keinen CLI-Dispatch. Vollständige CLI-Referenz für Skripte und
KI-Agenten: [docs/cli-agents.md](cli-agents.md).

## Updates und Rückkehr zur vorigen Version

Die App prüft ab 0.54.29 täglich den eigenen Linux-Kanal. Die Einstellung
„Automatisch nach Updates suchen“ lässt sich abschalten. Der Kanal
`linux-stable` liefert `linux-feed.json`. Das mit dem vorhandenen
Tauri-Schlüssel signierte Manifest bindet Produkt, Architektur, Pakettyp,
Version, Adresse, Größe, SHA-256 und AppImage-Signatur an die Freigabe.
Die App prüft diese Angaben vor der Installation. Die neue Datei wird nach
Zustimmung im selben Verzeichnis vollständig geschrieben und atomar eingesetzt.
Während Dateioperationen ist
der Wechsel gesperrt. Offene Bearbeitungen bleiben bis zum regulären Beenden im
laufenden Prozess; Schließen fragt nach ungespeicherten Änderungen.

Die bisherige Datei bleibt als `TagExplosion.previous.AppImage` erhalten und kann
bei Startproblemen direkt geöffnet werden. Eine automatische Erkennung beliebiger
Startprobleme mit anschließendem Rollback findet nicht statt.

### Linux-Feed veröffentlichen und Altversionen erreichen

`./release.sh --linux` erzeugt neben `linux-updates.json` für bestehende
Clients das signierte `linux-feed.json`. Den Feed veröffentlichen, sobald die
im Manifest verlinkte Paketdatei und alle Quellen im Versionsrelease verfügbar
sind. Dafür `linux-feed.json` in das getrennte GitHub-Release mit Tag
`linux-stable` übernehmen. Dieses Release ohne „Latest“-Marker führen.

Bis ältere Installationen das Brückenrelease erhalten haben, muss GitHubs
„Latest“ weiterhin ein vollständiges Linux-Release mit `linux-updates.json`
bezeichnen. macOS liefert Updates unabhängig davon über Sparkle. Das
Brückenrelease muss mit dem bereits in Altversionen eingebauten Schlüssel
signiert werden. Schlüssel und Zugangsdaten verschlüsselt sichern und eine
Wiederherstellung durch eine Testsignatur gegen diesen öffentlichen Schlüssel
belegen. Bei dauerhaftem Schlüsselverlust ist für bisherige Clients eine
authentisierte manuelle Neuinstallation erforderlich.

## Unterschiede zu macOS

SwiftUI, AppKit, Finder-Dienste und Sparkle sind Apple-spezifisch. Linux verwendet
eine lokale WebKit-Oberfläche, native Linux-Dateidialoge, Secret Service und den
signierten Tauri-Updatekanal. Fensterrahmen, Dateidialoge, Schriften und
Tastenkürzel folgen dem Desktop. Formulargruppen, Felder, Konfliktentscheidungen
und Dateiverarbeitung orientieren sich an der Mac-App.

PDF-Anhänge liest QPDF anstelle von CoreGraphics; Auswahl, Grenzen und
Rechnungsinterpretation bleiben im gemeinsamen Swift-Code. ImageMagick übernimmt
die Cover-Decodierung und -Konvertierung anstelle von ImageIO. Unterschiedliche
JPEG-/PNG-Encoder können trotz gleicher Bildgröße unterschiedliche Bytes erzeugen.
Für TAR+XZ nutzt die Engine `liblzma`. Der Builder verwendet `liblzma-dev`
aus Ubuntu. Das AppImage enthält die passende Laufzeitbibliothek, das
Quellen-ZIP enthält ihr Distributionspaket samt Lizenzinformationen.

Der Inspektor verwendet dieselben Formaterkennungen, Tabellen und
Mitglieds-IDs wie macOS und `tagx inspect`. Eine Antwort des Inspektors
bleibt unter 8 MiB JSON. Bildvorschauen bis 3 MiB Rohdaten werden getrennt
geladen. Die Engine-Trennung begrenzt jede IPC-Nachricht auf 24 MiB.

Die Seitenvorschau von 4D Write Pro und BAM-Dokumenten fordert das
Seitenmodell über eine eigene Engine-Operation an. Die Oberfläche
stellt die gelieferten Texte und Maße mit festen Elementen dar.
Die Darstellung ist vereinfacht und ohne Druck- oder Layoutgarantie.
Loses 4DWP-XHTML kann direkt in der Dateiauswahl geöffnet werden. Der
Inspektor zeigt Bildverweise als Text und verwendet dieselbe Seitenvorschau
wie beim ZIP-Format.

## Selbst bauen

```sh
./build.sh --linux --debug
./build.sh --linux
```

Docker kapselt Swift, Rust und Systembibliotheken auf Ubuntu 24.04. Der zweite
Aufruf erzeugt unter `dist/linux/` das AppImage sowie die versionsgleichen
Quellen-ZIPs der Bibliotheken und beider Rechnungsprüfer. Der Lizenz-/Quellencheck ist eine Bausperre.
`./release.sh --linux` verlangt zusätzlich den eigenen
`TAURI_SIGNING_PRIVATE_KEY` oder `TAURI_SIGNING_PRIVATE_KEY_PATH` und erzeugt
Signatur, Updatefeed und Prüfsummen. Er veröffentlicht keine Dateien. Für einen
signierenden Paketbau genau eine Schlüsselquelle setzen: Inline-Inhalt oder
Dateipfad. Sind beide gesetzt, bricht der Bau vor dem Docker-Aufruf ab.
Ein relativer Schlüsselpfad bezieht sich auf das Arbeitsverzeichnis beim
Aufruf. Die Schlüsseldatei wird separat und ausschließlich lesend in den
Container eingebunden. Debug-, unsignierte und reine Bauten ohne Paket erhalten keinen
Signierschlüssel.

Für `Tests/Linux/update_smoke.py` ein Debug-AppImage als Ausgangsversion und
zwei mit demselben Testschlüssel signierte Feeds verwenden. Den öffentlichen
Testschlüssel beim Debug-Bau in `Linux/tauri.conf.json` und `Linux/updates.pub`
setzen. `Tests/Linux/make_update_probe.py` bündelt den Debug-Host in einem
vorbereiteten AppImage. `--feed` bietet die
tatsächliche Paketversion an. Für `--wrong-version-feed` dieselbe Nutzlast mit
einer anderen, gegenüber der Ausgangsversion neueren Version und entsprechend
angepasster Download-URL neu signieren. Größe, SHA-256 und Paketsignatur bleiben
identisch. Der Test bestätigt diese Angebotsversion und prüft die Ablehnung
anhand der internen Paketversion. Die Testfeeds bleiben lokal.

Die Browseroberfläche verwendet lokale JavaScript-Module ohne separaten
Frontend-Bundler. Übersetzungen werden aus dem gemeinsamen String-Catalog
abgeleitet. Die Versionsdatei `VERSION` wird vor dem Bau in Rust/Tauri übernommen.

Der Desktop-Nachrichtenvertrag begrenzt einzelne Nachrichten auf 24 MiB.
Neu importierte Cover sind auf 16 MiB begrenzt; diese Grenze verhindert große
Base64-Kopien in der Oberfläche. Größere Cover vorher mit ImageMagick verkleinern.

Der Inspektor begrenzt strukturierte Antworten auf 8 MiB und liefert
Tabellenseiten mit höchstens 64 Zeilen. Bildvorschauen werden separat
angefordert und auf 3 MiB Bilddaten begrenzt. Eingebettete Dateien öffnen
im Detailbereich über ihren Eintrag. Ändert sich die ursprüngliche Datei,
meldet der Inspektor den Stand als veraltet und bietet erneutes Öffnen an.
