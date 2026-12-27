# CLI-Beispiele für Tag Explosion

[Tag-Explosion-Übersicht](../README.de.md#cli) · [English](cli-examples.md)

## Untersuchen

`tagx inspect` liest Medien, Dokumente, E-Rechnungen, Playlists und Sidecars
über einen gemeinsamen schreibgeschützten Einstieg. Alle drei Desktop-Apps
bieten dieselbe Ansicht im Inspektor. JSON enthält feste IDs für Abschnitte,
Tabellen und eingebettete Dateien.

Beim direkten Öffnen prüft Tag Explosion den Inhalt. Erkannte Dateien mit
fehlender oder widersprüchlicher Endung öffnen schreibgeschützt, auch in den
formatspezifischen CLI-Lesern. Ordnerscans wählen Kandidaten anhand der Endung.

Der Inspektor lädt Tabellenseiten und eingebettete Dateien bei Bedarf. Eine
Seite enthält bis zu 64 Zeilen, eingebettete Dateien lassen sich bis zur
vierten Ebene öffnen. Der JSON-Bericht kennzeichnet gekürzte Werte.

4D Write Pro (`.4wp`) öffnet direkt im Inspektor. Er zeigt Dokumentmetadaten,
Seitenlayout, 4D-Ausdrücke, einen Textauszug und eingebettete Bilder.
Ausdrücke und Ressourcenverweise erscheinen als Text. Passende ZIP-Dokumente
lassen sich auch ohne Dateiendung öffnen. Loses 4D-Write-Pro-XHTML in UTF-8
öffnet direkt, wenn das Wurzelelement den 4D-Namensraum deklariert. Das
gilt für `.html`, `.xhtml`, eine abweichende oder fehlende Endung.

`.wwwoerter`-Begleitdateien eines unveröffentlichten Projekts für macOS und
Linux lassen sich als ZIP oder TAR+XZ öffnen. Der Inspektor zeigt Audiokapitel,
Ausgaben, Alignment-Tabellen und Zusammenfassungen. Synopsis und
Kapitelzusammenfassungen sind beim Öffnen eingeklappt. Eingebettete EPUBs
und ihre Cover lassen sich schreibgeschützt öffnen.

`.bamdoc`-Dateien einer unveröffentlichten Büroanwendung für macOS und Linux
zeigen Layout, Referenzen, aufgezeichnete Werte und Zusatzfelder. Eingebettete
4D-Write-Pro-Dokumente und Bilder werden beim Öffnen des Mitglieds dekodiert
und erscheinen schreibgeschützt im selben Inspektor.

Der Tab **Seitenvorschau** zeigt auf macOS, Linux und Windows eine vereinfachte
Darstellung von 4D-Write-Pro- und BAM-Dokumenten mit Text, Tabellen sowie
Kopf- und Fußzeilen. Seitenumbrüche und Layout sind angenähert.
Eingebettete Bilder öffnen weiterhin aus der Dateiliste des Inspektors.
Die Seitenansicht verwendet lokale Text- und Layoutdaten ohne Skripte oder
externe Ressourcen.

```sh
tagx inspect aufnahme.flac --json
tagx inspect bericht.4wp --table expressions --json
tagx inspect bericht.xhtml --table image-references --json
tagx inspect buch.epub --list-members --json
tagx inspect buch.epub --member cover --json
tagx inspect begleitdatei.wwwoerter --member epub_0.epub --member cover --json
tagx inspect dokument.bamdoc --member originalArchive --list-members --json
tagx inspect liste.m3u8 --table entries --offset 24 --limit 24 --json
```

Die Mitglieds-ID liefert `--list-members`. Für verschachtelte Inhalte
`--member` wiederholen. `--section <id>` wählt einen Abschnitt, `--filter <text>`
filtert Tabellenzeilen und `--max-text <zeichen>` begrenzt Textvorschauen.
Kann der Inspektor die Datei oder den gewählten Eintrag nicht lesen, liefert
der Befehl Exit-Code 1.

## Tags bearbeiten und weitere Aufgaben

```sh
tagx show --json song.mp3                      # alle Tags als JSON
tagx set song.mp3 -t ARTIST="Miles Davis"      # Felder setzen
tagx set song.mp3 -c ALBUMARTIST=ARTIST        # Tag in anderes Feld kopieren
tagx cover set song.mp3 cover.jpg              # Cover einbetten
tagx cover info --json *.mp3                   # Cover-Maße/Format/Farbe plus Prüfungen (zu klein, nicht quadratisch, CMYK …)
tagx cover convert --max-size 1000 --jpeg 0.85 *.flac   # eingebettetes Cover verkleinern und neu kodieren (--png, --strip-metadata)
tagx cover from-folder Album/*.mp3             # folder.jpg/cover.jpg/front.jpg (oder .png) aus dem Ordner einbetten
tagx cover to-folder song.mp3                  # eingebettetes Cover als folder.jpg schreiben (--force ersetzt)
tagx chapters show buch.m4b --json             # Kapitel als JSON (Zeiten in ms)
tagx chapters set buch.m4b --from kapitel.txt  # Kapitel ersetzen (JSON oder Zeilen "HH:MM:SS.mmm Titel")
tagx chapters clear buch.m4b                   # alle Kapitel entfernen
tagx layers show song.mp3 --json               # Tag-Schichten (ID3v1/ID3v2/APE …) mit Version und Feldern
tagx layers strip song.mp3 --layer id3v1       # eine Schicht entfernen, die anderen bleiben
tagx set song.mp3 -t TITLE=X --id3v23          # ID3v2.3 statt v2.4 schreiben (alte Player)
tagx lyrics set song.mp3 --from song.lrc --language deu   # LRC → SYLT (+ Text, Sprache)
tagx lyrics set song.flac --from song.lrc      # ohne ID3v2: schreibt die Sidecar song.lrc
tagx lyrics set song.mp3 --from song.lrc --sidecar  # schreibt die Begleitdatei, sofern kein eingebettetes SYLT vorhanden ist
tagx lyrics show song.mp3 --lrc                # synchronisierte Zeilen als LRC
tagx lyrics export song.mp3                    # → song.lrc (ohne Sync: .txt)
tagx set song.mp3 -t REPLAYGAIN_TRACK_GAIN="-6.50 dB" PODCAST=1 TVSEASON=2   # geprüft, Exit 1 bei ungültigem Wert
tagx exif set foto.jpg --copy description=IFD0:ImageDescription
tagx exif set IMG_0001.cr2 --rating 5        # RAW: landet in IMG_0001.xmp
tagx exif set foto.jpg --sidecar --title X   # jedes Bild: Sidecar statt Datei
tagx ebook set buch.epub --series "Foundation" --series-index 2
tagx doc set bericht.docx --title "Q3-Bericht" --keywords "Vertrieb, 2026"
tagx doc set comic.cbz --custom Series=Foo Number=2   # ComicInfo-Zusatzfelder
tagx playlist show album.cue                   # Kopf, Tracks, aufgelöste Pfade, fehlende Dateien, Gesamtdauer
tagx playlist set liste.m3u8 --title "Mix" --entry-title 2="Zweites Lied"
tagx playlist export --out Album/album.m3u8 Album/*.flac   # relative Pfade; --absolute, --format pls|xspf
tagx cue apply album.cue --apply               # Cue-Titel/-Interpreten/-Tracknummern in die Audiodateien schreiben
tagx nfo set film.mkv --title "Titel" --year 2019     # schreibt film.nfo, nicht das Video
tagx subtitle show film.de.srt --json          # Cues, Zeitspanne, Zeichensatz, Sprache
tagx subtitle shift film.srt --seconds=-1.5    # alle Cues verschieben (negativ: mit "=")
tagx check Musik/ --json                       # Konsistenzbericht je Album/Ordner (Cover, Track-Lücken, leere Felder …)
tagx check Album/ --fail-on warning            # Exit 4 bei Warnungen; --only track-gap,missing-cover; -p '%{track:2} - %{title}'
tagx history list song.mp3                     # Sicherungen dieser Datei (Undo-Historie), jüngste zuerst
tagx history restore song.mp3 --version 1 --apply   # jüngste Sicherung zurückholen (ohne --apply nur Vorschau)
tagx apply --example > regeln.json             # kommentierte Beispiel-Regeldatei
tagx apply regeln.json Album/                  # Vorschau: FELD: alt -> neu je Datei
tagx apply regeln.json --apply Album/          # Änderungen schreiben (Sicherungskopie, atomarer Austausch)
tagx export Album/ -o tags.json                # unterstützte Tags sichern (Cover eingebettet)
tagx import --dry-run tags.json                # Wiederherstellung als Vorschau
tagx info video.mkv                            # vollständiger mediainfo-Bericht
tagx invoice rechnung.pdf                      # E-Rechnung: Profil, Hinweise + alle Felder (BT-Nummern)
tagx invoice bestellung.xml --strict           # Exit 3, wenn die Grundvalidierung Hinweise meldet
TAGX_ONLINE=1 tagx lookup Album/*.flac         # MusicBrainz-Kandidaten + Plan (alt -> neu), nur Vorschau
TAGX_ONLINE=1 tagx lookup --source discogs --choose 2 --apply --cover Album/*.flac   # Kandidat 2 samt Cover schreiben
TAGX_ONLINE=1 TAGX_ACOUSTID_KEY=… tagx lookup --source acoustid song.mp3   # per Fingerabdruck erkennen (fpcalc); Exit 5 = kein Treffer
tagx set song.mp3 -t ARTIST="X" --no-backup    # ohne Sicherungskopie
```

Importe bearbeiten standardmäßig nur Dateien innerhalb des JSON-Ordners. Ein
Archiv mit absichtlich externen Zielen braucht ausdrücklich
`--allow-external-targets`; `tagx` gibt vor dem Anwenden die vollständige
aufgelöste Zielliste aus. Bewertungen akzeptieren nur ganze Zahlen von 0 bis
5; ausschließlich ein explizit leerer `--rating`-Wert löscht das Feld.
