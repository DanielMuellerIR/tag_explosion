# Tag Explosion für Windows — Dateisicherheitsvertrag (NTFS & exFAT)

Stand: 2026-12-25 (Basis: `knowledge/dateisicherheit-schreibwege.md` und [ADR 0001](decisions/0001-windows-port-baseline-e1-e8.md))

## 1. Leitprinzip

Tag Explosion ist ein pragmatisches Metadaten-Werkzeug für lokale
Mediensammlungen, keine Datenbank- oder Finanztransaktions-Engine. Bewährte
Dateisicherheit bleibt verbindlich: keine beschädigten Mediendateien, kein
stilles Überschreiben fremder Änderungen, keine ungewollte Cloud-Hydratisierung.
Gleichzeitig werden Dateisystem-Eigenheiten — insbesondere **exFAT** — sauber
und praxisgerecht unterstützt, ohne die Anwendung durch übertriebene
Sonderfall-Konstruktionen auszubremsen.

Verbindliche v1-Dateisysteme: **NTFS** und **exFAT** (lokal bzw. Wechselmedien).
Netzlaufwerke (SMB/UNC) sind als begrenzt dokumentiert.

## 2. Zwei Schutzschichten

### Schicht 1: Atomarer Austausch (`AtomicFileRewrite`)

Jeder Schreibweg folgt derselben Reihenfolge:

1. Originalstempel erfassen (`FileStamp`) und Cloud-Verfügbarkeit prüfen (`LocalFile`).
2. Vollständige Geschwisterkopie im selben Zielverzeichnis erzeugen.
3. Alle Mutationen (TagLib, `exiftool`, `ZIPFoundation`, `ebook-meta`, Text-/XML-Schreiber) ausschließlich an der Geschwisterkopie ausführen und das Ergebnis prüfen.
4. Geschwisterkopie per `FlushFileBuffers` auf den Datenträger spülen.
5. Originalstempel erneut prüfen; bei Abweichung abbrechen (Stale-Konflikt).
6. Im abgesicherten Modus bestätigte Sicherung des unveränderten Originals anlegen (Schicht 2).
7. Originaldatei **ohne vorheriges Löschen** austauschen:
   - Bestehende Zieldatei: `ReplaceFileW` (erhält auf NTFS Metadaten/ACLs und tauscht sicher aus), mit sauber dokumentiertem Fallback auf `MoveFileExW(..., MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)` für Fälle, in denen `ReplaceFileW` auf exFAT oder bestimmten Treibern nicht unterstützt wird.
   - **Teilfehler `1176`/`1177` bei `ReplaceFileW`:** Bei `ERROR_UNABLE_TO_MOVE_REPLACEMENT` (1176) und `ERROR_UNABLE_TO_MOVE_REPLACEMENT_2` (1177) kann das Original bereits fehlen. `AtomicFileRewrite` startet dann einen einmaligen Rettungsversuch per `MoveFileExW` und bewahrt bei erneutem Fehlschlag die Ersatzdatei samt Pfadangabe (bei echten Nutzeroriginalen, nicht bei entbehrlichen ZIP-Arbeitskopien).
   - Neue Zieldatei (`AtomicFileRewrite.create`): **kein Hardlink-Zwang**, da exFAT keine Hardlinks unterstützt. Exklusive Neuanlage über Win32 `CreateFileW` mit `CREATE_NEW` (oder atomares Verschieben ohne `MOVEFILE_REPLACE_EXISTING`, sofern das Ziel nicht existiert) plus `FlushFileBuffers`. Bei Konflikt (`ERROR_FILE_EXISTS` / `ERROR_ALREADY_EXISTS`) bricht der Schreibweg sauber ab, ohne fremde Dateien zu überschreiben.
8. **Sharing Violations (`ERROR_SHARING_VIOLATION` / `ERROR_LOCK_VIOLATION`):**
   Offene Handles (z. B. Mediaplayer, Explorer-Vorschau, Virenscanner) werden
   mit kurzem, begrenztem Backoff behandelt und bei anhaltender Sperre mit
   einer verständlichen deutschen/englischen Fehlermeldung ohne Datenverlust
   abgebrochen; die temporäre Geschwisterdatei wird bereinigt.
   - **TagLib-Sonderfall bei `FILE_SHARE_READ`:** Ist eine Datei lesend durch ein anderes Programm (z. B. Mediaplayer) geöffnet, meldet TagLib unter Windows fälschlich `isReadOnly = true`. `TagFile.write` darf diesen Fall nicht vorzeitig als `TagError.readOnly` abbrechen, damit das Sharing-Violation-Backoff in `AtomicFileRewrite` greift.

### Schicht 2: Sitzungsbezogener Sicherungsspeicher (Entscheidung E1)

Unter Windows nutzt Tag Explosion **nicht** den Windows-Papierkorb
(`$Recycle.Bin`), sondern einen eigenen, für den Nutzer unauffälligen
Sicherungsspeicher:

- **Ablageort:** `%LOCALAPPDATA%\TagExplosion\Backups\<session-id>\`
- **Kein Speicherlimit / keine Quotenverwaltung:** Pragmatischer Verzicht auf
  komplexe Verdrängungslogik. Vor dem Kopieren prüft `VolumeSpace` weiterhin
  den freien Speicherplatz auf dem Ziel-Volume des Sicherungsspeichers.
- **Konsistenz:** Quellstempel vor und nach der Kopie prüfen; nur ein
  unverändert kopierter Stand wird im `BackupJournal` eingetragen und erlaubt
  die anschließende Mutation.
- **Desktop-App-Lebenszyklus:**
  - Die Historie zeigt je Datei die jüngsten 5.000 Versionen. Das Journal
    behält auch ältere Einträge, damit die Bereinigung alle Kopien erreicht.
  - Beim Wiederherstellen in der Windows-App wird der vorhandene Zielstand
    auch dann gesichert, wenn die Sicherung beim normalen Speichern aus ist.
  - Beim regulären Beenden prüft die App die Identität des Sitzungsordners
    und der einzelnen Kopien. Sie löscht nur eigene, unveränderte Kopien
    und entfernt anschließend leere Ordner. Ohne stabile Datei-ID bleiben
    die Sicherungen erhalten.
  - **Bei Absturz oder hartem Prozessende** bleiben die Sicherungen unter
    `%LOCALAPPDATA%\TagExplosion\Backups\<session-id>\` erhalten, sodass ein
    späteres Wiederherstellen oder manuelles Bereinigen möglich bleibt.
- **CLI-Lebenszyklus (`tagx.exe`):**
  - Ein einzelner `tagx.exe`-Aufruf löscht seine eigene Sicherung **nicht**
    sofort beim Prozessende, damit `tagx history list|diff|restore` nach
    schreibenden CLI-Aufrufen nutzbar bleibt.
  - Alte CLI-Sicherungen lassen sich gezielt über `tagx history prune`
    bereinigen: Unter Windows entfernt `prune` sowohl abgelaufene
    Journaleinträge als auch die zugehörigen Sicherungsdateien strikt
    innerhalb von `%LOCALAPPDATA%\TagExplosion\Backups\` samt leer gewordener
    Sitzungs-Unterordner. Bei einem Löschfehler bleibt der Verweis für einen
    erneuten Versuch erhalten.

## 3. Dateiidentität und Stale-Prüfung (`FileStamp`)

- **NTFS:** `GetFileInformationByHandle` liefert `dwVolumeSerialNumber`,
  `nFileIndexHigh`/`nFileIndexLow`, Dateigröße und Schreibzeit (`ftLastWriteTime`
  in 100-ns-Ticks).
- **exFAT:** Dateigröße, `ftLastWriteTime` (beachte 10-ms-/2-s-Auflösung je
  nach Zeitstempelfeld) und Volume-Seriennummer. Da exFAT keine dauerhaften
  NTFS-File-IDs garantiert, behandelt `FileStamp` einen fehlenden/instabilen
  File-Index pragmatisch ohne falsche Blockaden, erkennt aber inhaltliche
  Änderungen an Größe und Änderungszeit zuverlässig.

## 4. Schutz vor Cloud-Platzhaltern (`LocalFile`)

Beim Scannen, Erkennen und Inspizieren darf Tag Explosion keine
OneDrive-/Nextcloud-Platzhalterdateien ungewollt herunterladen (hydratisieren):

- Prüfung vor jedem Öffnen per `GetFileAttributesW` (ohne die Datei zu öffnen):
  - `FILE_ATTRIBUTE_OFFLINE` (`0x1000`)
  - `FILE_ATTRIBUTE_RECALL_ON_OPEN` (`0x00040000`)
  - `FILE_ATTRIBUTE_RECALL_ON_DATA_ACCESS` (`0x00400000`)
- Trifft eines dieser Flags zu (oder ist ein nicht-lokaler Cloud-Reparse-Point
  gesetzt), meldet `LocalFile` `TagError.notLocallyAvailable`, ohne
  Inhaltsbytes zu lesen.

## 5. Umbenennen, Pfade und Sonderfälle (`FileRenamer`)

- **NTFS- und exFAT-Case-only-Rename** (`lied.mp3` → `Lied.mp3`): Erkennen,
  dass Quelle und Ziel auf dieselbe Datei zeigen, und stets zweistufig über
  einen eindeutigen Geschwister-Tempnamen mit Rollback umbenennen (unter
  Windows behandelt der exFAT-Treiber ein einstufiges `MoveFileExW` mit
  reiner Groß-/Kleinschreibungsänderung sonst still als No-op).
- **Reservierte Windows-Gerätenamen:** `CON`, `PRN`, `AUX`, `NUL`, `COM1`–`COM9`,
  `LPT1`–`LPT9` (auch mit Dateiendung wie `CON.mp3`), abschließende Punkte oder
  Leerzeichen sowie verbotene Zeichen (`< > : " / \ | ? *`, Steuerzeichen
  `0x00–0x1F`) werden abgewiesen bzw. bereinigt. Bei Gerätenamen steht der
  ergänzte Unterstrich vor dem ersten Punkt, etwa `lpt9_.backup.mp3`.
- **Langpfade:** Pfade über 260 Zeichen werden in Win32-APIs mit Extended-Length-
  Präfix (`\\?\` bzw. `\\?\UNC\`) behandelt; das App-Manifest aktiviert
  `longPathAware`.
- **Sidecars:** Begleitende `.xmp`, `.lrc` und `.nfo` werden konsistent
  mitgeführt. Abweichende Groß- und Kleinschreibung ist nur zulässig, wenn
  das Elternverzeichnis die Schreibweisen gleich behandelt.
- **Unicode:** Sämtliche C-/C++-Shims und Win32-Aufrufe arbeiten konsequent in
  UTF-16 (`wchar_t*`), niemals über die aktuelle ANSI-Codepage.
