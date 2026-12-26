# Calibre `ebook-meta`: azw3-Serie, leere Felder und Cover-Grenze

**Trigger:** Arbeit am E-Book-Backend für mobi/azw3/fb2 (EbookTool → ebook-meta),
oder Nutzer wundert sich, dass eine Serie bei azw3 nach dem Speichern weg ist,
ein leeres Feld anders dargestellt wird oder ein Cover nicht entfernt werden kann.

## Serie wird bei azw3 nicht persistiert

`ebook-meta datei.azw3 --series X --index 7` meldet Erfolg, aber ein erneutes
`ebook-meta datei.azw3` zeigt keine Serie (verifiziert 2026-07-17, Calibre 7.7.0).
Bei EPUB funktioniert dasselbe Kommando. Auch `ebook-convert` epub→azw3 nimmt
die Serie nicht mit. Konsequenz im Code:

- Seit 0.47.4 lehnt der Schreibweg Änderungen an Serie/Serienindex vor der
  Mutation ab. Die App bietet sie für AZW3 nicht an.
- Der AZW3-Roundtrip verändert diese Felder nicht; ein zusätzlicher Test
  verlangt bei einem Serienwunsch einen Fehler und bytegleiches Original.
- Der schnelle Ordnerscan kann KF8-Dateien mit der Endung `.mobi` zunächst
  als MOBI einordnen. `AppFileIO.readDetected` erkennt beim Laden das
  AZW3-Format, bevor die Oberfläche die Serienfelder freigibt. Für Calibres
  Coverabfrage erhält auch die temporäre Kopie die erkannte Endung.

## Datum: reines Datum rutscht einen Tag zurück

`--date 2023-11-05` interpretiert Calibre in der lokalen Zeitzone, die Ausgabe
(`Published`) ist aber UTC → `2023-11-04T22:00:00+00:00`. Deshalb schreibt
`EbookTool.writeCalibre` reine Datumsangaben immer als `T00:00:00+00:00`
(UTC-Mitternacht); gelesen wird nur das Datums-Präfix.

Calibre 7.7 und 9.9 zeigen bei `--date ""` den Leerwert
`0101-01-01T00:00:00+00:00`. Unter Windows ließ Calibre 9.21 dagegen
das alte Datum trotz Exit-Code 0 unverändert. Tag Explosion übergibt den
Leerwert daher ausdrücklich. Beim AZW3-Probebuch entfiel damit die Zeile
`Published` unter 9.9 und 9.21. Unter 9.9 enthielt auch der OPF-Export
kein Datum mehr. Der Roundtrip-Test prüft die direkte Calibre-Ausgabe,
den erhaltenen Titel und das leere Datumsfeld in Tag Explosion.

## Serienindex: kein indexloser Serienzustand

`ebook-meta --index ""` bricht mit einem `ValueError` ab; Werte wie `nan`
können Metadaten beschädigen und sind keine Alternative. Wenn eine Serie
erhalten bleibt und ihr Index im Bearbeitungspuffer geleert wird, schreibt
Tag Explosion deshalb den sicheren Calibre-Default `--index 1`. Das entfernt
einen alten Index (zum Beispiel `#7`), stellt aber **keinen** Nullzustand dar;
der anschließende Read-back lautet wahrheitsgemäß `#1`.

## Cover: mit ebook-meta nicht sicher löschbar

Die öffentliche `ebook-meta`-CLI dokumentiert `--cover <datei>` zum Setzen,
aber keine Löschoperation. Auch ein existierender Pfad wie `/dev/null` meldet
Erfolg, lässt ein vorhandenes Cover bei Proben jedoch unverändert. Ein
Archiv-Eintrag mit `artworks: []` verlangt ausdrücklich das Entfernen und wird
für Calibre-E-Books mit vorhandenem Cover daher **vor allen Archivschreibvorgängen**
abgelehnt. Ist das Ziel bereits coverfrei, ist dieser Sollzustand erfüllt und
der Import zulässig.
`artworks: null` bedeutet dagegen weiterhin „nicht archiviert“ und bleibt
unverändert anwendbar. Keine interne `calibre-debug`-API als Workaround nutzen:
deren Verhalten ist nicht Teil der stabilen Calibre-CLI-Schnittstelle.

## Ausgabe-Parsing

Labels von `ebook-meta` sind lokalisiert → immer mit `LC_ALL=C` aufrufen
(`EbookTool.runCalibre` erledigt das via `/usr/bin/env`).


Beim gemeinsamen Lesen mit `--get-cover` folgt nach den Metadaten eine
lokalisierte Statuszeile mit dem Cover-Zielpfad. `LC_ALL=C` macht diese Zeile
unter macOS/Calibre 9.9 nicht englisch. Als Fortsetzung des letzten Felds würde
sie den Klappentext mit einem zufälligen Temp-Pfad verunreinigen; ein Archivimport
schriebe ihn anschließend ins Buch. Seit 0.47.1 wird ausschließlich die letzte
nichtleere Zeile mit dem einmaligen Zielpfad entfernt. Ähnlich formulierter
Buchtext bleibt erhalten. Echte AZW3-/FB2-Prüfungen vergleichen alle Felder
zwischen reinem und kombiniertem Lesen sowie nach unverändertem Archivimport.

Seit 0.47.3 erkennt der Leser Feldlabels an Calibres Ausrichtung auf Spalte 20.
Unformatierte Klappentextzeilen wie `Note: keep this` bleiben Fortsetzungen.
Der abschließende Ausgabezeilenumbruch ist nur ein Datensatztrenner und wird
nicht an den letzten Feldwert angehängt. Echte AZW3-Archivprüfungen kontrollieren
den vollständigen mehrzeiligen Text zusätzlich gegen die direkte Calibre-Ausgabe;
ein coverfreies FB2 bleibt nach Export, Dry-run und Import byte- und inodegleich.

Seit 0.47.4 werden Serienänderungen bei AZW3 vor dem Schreiben abgelehnt.
App-Felder bleiben ausgeblendet; Änderungen über CLI, Muster und Regeln werden
ebenfalls abgewiesen. Unveränderte Bestandswerte blockieren andere Felder nicht.

## Windows-Zeilenenden

Calibre 9.21 liefert auf Windows bei umgeleiteter Ausgabe UTF-8 mit CRLF.
Swift fasst CRLF als ein Zeichen auf. Wer nur an LF trennt, liest dann
Autor und weitere Felder als Teil des Titels. Der Leser behandelt CRLF
und LF vor der Auswertung der Cover-Meldung als Zeilengrenzen und erhält
Leerzeilen im Buchtext. Der Test `calibreLineEndings` deckt beide Fälle ab.
