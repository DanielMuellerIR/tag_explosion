# Inhaltsbasierte Erkennung und Inspektor

Seit 0.54.28 steht der Inspektor für macOS, Linux und `tagx inspect` zur
Verfügung. Beim direkten Öffnen prüft Tag Explosion den Dateiinhalt.
Erkannte Dateien mit falscher oder fehlender Endung bleiben schreibgeschützt.
Ordnerscans wählen Kandidaten anhand der Endung. Bekannte Cloud-Platzhalter
werden vor der Inhaltsprüfung übersprungen.

Der Inspektor zeigt Metadaten, Text und filterbare Tabellen. Tabellen
werden seitenweise geladen. Bericht, Vorschau und eingebettete Dateien
beziehen sich auf denselben Dateistand.

- 4D Write Pro öffnet als `.4wp`-Archiv oder direkt als UTF-8-XHTML mit
  4D-Namensraum am Wurzelelement.
- `.wwwoerter`-Begleitarchive in ZIP und TAR+XZ zeigen Kapitel,
  Alignment-Tabellen und Zusammenfassungen. Eingebettete EPUBs und Cover
  lassen sich direkt im Inspektor öffnen.
- `.bamdoc`-Dateien zeigen Layout, Referenzen und aufgezeichnete Werte.
  Eingebettete 4D-Write-Pro-Archive werden beim Öffnen dekodiert.

Die vereinfachte Seitenvorschau für 4D Write Pro und BAM verwendet lokale
Text- und Layoutdaten. Sie zeigt Text, Tabellen sowie Kopf- und Fußzeilen.
Umbrüche und Layout sind angenähert.

Für ein synthetisches TAR+XZ-Archiv mit 13,6 MB betrug die mediane Ladezeit
170 ms auf macOS und 225 ms auf Linux. Die Messung umfasst fünf warme
CLI-Aufrufe pro Plattform einschließlich Prozessstart.

Weitere Beispiele stehen in der [CLI-Dokumentation](../README.de.md#cli).
Die Entwicklung der Funktionen ist im [Changelog](../CHANGELOG.md) dokumentiert.
