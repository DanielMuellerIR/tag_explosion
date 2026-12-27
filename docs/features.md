# Tag Explosion Features

[Tag Explosion overview](../README.md) · [Deutsch](features.de.md)

- **Audio** — every tag field including custom keys, cover art, and batch
  editing: shared fields, track numbering, titles from file names, one cover
  for all files.
  Cover tools: size, format, and checks shown under the cover (too small,
  too large, not square, progressive JPEG, CMYK); shrink to 500/1000/1500 px,
  convert to JPEG, strip image metadata, use `folder.jpg`/`cover.jpg`/
  `front.jpg` from the folder, or export the cover as `folder.jpg` — for one
  file or the whole selection.
- **Online lookup** — "Look up online …" in the single and batch editor
  asks MusicBrainz or Discogs for a release (artist + album, or artist +
  title for a single file) or identifies a file by audio fingerprint via
  AcoustID (`fpcalc` from Homebrew `chromaprint`, needs a free client key).
  Candidates, track assignment (by track number, otherwise duration ±3 s and
  title similarity) and a per-field preview (old → new, cover preview);
  "Apply" only fills the editor, saving stays the usual way. Writes the
  MusicBrainz/Discogs/AcoustID ids too. Nothing is sent unless you enable
  online services in Settings and confirm the privacy notice.
  See [Privacy](../README.md#privacy-online-services).
- **Images** — EXIF/IPTC/XMP harmonized the MWG way (title, description,
  keywords, creator, copyright, date, rating, GPS), plus a complete read-only
  view of all raw metadata groups.
- **Camera RAW and XMP sidecars** — cr2, cr3, nef, arw, raf, orf, rw2, pef
  are read via exiftool and never written directly: changes go into the XMP
  sidecar `<name>.xmp` next to the file (created on demand). Sidecar values
  overlay the embedded ones per field when reading, the way Lightroom and
  Bridge do, and the editor marks which values come from the sidecar. A
  `.xmp` on its own opens like an image without pixels. Optional for every
  image format ("write sidecar instead of original", `tagx exif set
  --sidecar`); forced for RAW and for formats exiftool cannot write (bmp, svg).
- **Video** — MP4 and Matroska tags editable; other containers shown
  read-only.
- **Video sidecars** — Kodi/Jellyfin `.nfo` (movie, episodedetails, tvshow,
  musicvideo, album, artist): title, original/sort title, year, premiered,
  plot, outline, tagline, genres, tags, studio, directors, writer, rating,
  age rating, runtime, season/episode; actors, unique ids and artwork are
  shown read-only. Unknown elements, their order and the file's indentation
  survive a save; a URL-only NFO is shown but never written. A video with
  `<name>.nfo` next to it gets an "NFO sidecar" section in its editor; its
  fields are saved together with the entry (⌘S) and count as unsaved changes
  when closing — only the NFO is written unless the video's own tags changed
  too. Subtitles `.srt`/`.vtt`: cue count,
  time span, encoding (UTF-8/BOM/Latin-1), language and flags from the file
  name (`film.en.forced.vtt`), the WebVTT header (title and `Language:`
  editable) and a time shift for all cues (`tagx subtitle shift`).
- **Chapters** — for audiobooks and podcasts: an editable chapter list
  (title, start, end) with import/export as JSON or plain text
  (`HH:MM:SS.mmm Title`, one line per chapter). MP3 (ID3v2 CHAP/CTOC),
  MP4/M4A/M4B (Nero `chpl` and QuickTime chapter track, both written) and
  Matroska/WebM chapters. MP4 stores start times only; the end of a chapter
  is derived from the next start.
- **Tag layers** — MP3 files often carry ID3v1 *and* ID3v2 (sometimes APEv2
  too), WAV carries ID3v2 and RIFF INFO, FLAC Vorbis plus stray ID3 tags. The
  editor lists each layer with its version (ID3v2.3/2.4, APEv2) and field
  count and removes a single layer on request — the other layers and the
  audio stream stay untouched (`tagx layers show` / `tagx layers strip`).
  Optional setting: write ID3v2.3 instead of v2.4 for old players (`tagx set
  --id3v23`); v2.3 stores text as UTF-16 and trims dates to the minute.
- **Lyrics, loudness, podcast fields** — fixed fields with validation:
  multi-line lyrics with language (ID3v2 USLT; MP4 `©lyr`; Vorbis/APE
  `LYRICS`), synchronized lyrics as ID3v2 SYLT with LRC import/export — for
  formats without ID3v2 they live in a `<name>.lrc` sidecar next to the file;
  ReplayGain track/album gain and peak (`-6.50 dB`, `0.987654`) and Opus R128
  (Q7.8 integer, shown as dB) with range checks (gain −60…+60 dB, peak 0…10,
  R128 −32768…32767) — an invalid value is rejected by field name before
  anything is written; podcast fields for MP3 and MP4 (flag, feed URL,
  episode GUID, category, keywords, season, episode, description; ID3v2
  PCST/WFED/TGID/TCAT/TKWD/TVSN/TVEP/TDES, MP4
  pcst/purl/egid/catg/keyw/tvsn/tves/desc/ldes). Loudness values are only
  stored and checked, never calculated from the audio.
- **E-books/documents** — the Calibre-style metadata set (title, authors,
  series, description, cover, ISBN, publisher, language, date, tags). EPUB is
  handled natively, PDF via exiftool; with Calibre installed, mobi/azw3/fb2
  are edited through its `ebook-meta` CLI.
- **Documents** — Office (docx, xlsx, pptx: `docProps/core.xml`),
  OpenDocument (odt, ods, odp: `meta.xml`), comic archives (cbz:
  `ComicInfo.xml`, first page shown as cover) and Markdown with YAML front
  matter: title, authors, subject, description, keywords, publisher,
  language, category, dates plus format-specific extra fields (ComicInfo
  series/number/volume, OOXML revision, any Markdown key). All native, no
  external tools; fields a format cannot store are rejected before writing
  instead of being dropped silently.
- **Playlists and cue sheets** — `.cue` (album header, track list with
  INDEX times and ISRC), `.m3u`/`.m3u8`, `.pls` and `.xspf`: entries with
  resolved paths, missing-file check and total duration. Editable are the
  playlist/album title, performer, date and genre (where the format stores
  them) and the title/performer of each entry; order and paths stay as they
  are, unknown lines, line endings and indentation are preserved. Any
  selection can be exported as m3u8/pls/xspf (paths relative to the
  playlist), and `tagx cue apply` writes a cue sheet's titles, performers and
  track numbers into the referenced audio files (one file per track).
- **E-invoices (read-only)** — detects the standard and profile from the
  specification identifier (BT-24): ZUGFeRD 2.x/Factur-X (MINIMUM through
  EXTENDED), XRechnung, Peppol BIS and plain EN 16931, in both syntaxes
  (UN/CEFACT CII and OASIS UBL, invoices and credit notes), plus orders:
  Order-X (BASIC/COMFORT/EXTENDED, embedded as `order-x.xml`) and Peppol
  Order/OrderResponse — order fields carry Order-X labels instead of BT
  numbers. The document kind (invoice, credit note, order, order response)
  is shown separately. A basic validation lists warnings: missing EN 16931
  mandatory fields (XRechnung: also the buyer reference, such as a Leitweg-ID) and the totals
  arithmetic BT-106 … BT-115 with a tolerance of 0.01. These basic checks remain
  separate from the explicit full validation. Every populated
  field is shown with its EN 16931 business term (BT/BG number and label);
  unmapped fields stay visible with their raw path, and common codes are
  decoded (document type, VAT category, payment means, units). Works on
  standalone XML files and on PDFs with an embedded invoice, which get an
  extra "E-Invoice" tab. [Validate e-invoices](e-invoice-validation-app.md)
  checks the original XML against XSD and Schematron using the bundled private
  Java runtime, without a separate installation. Results distinguish warnings,
  invoice errors, unsupported profiles, cancellation and tool errors; reports
  include source hashes and a warranty notice. Hybrid PDFs receive separate XML,
  PDF/A and embedding results using bundled veraPDF. All five current ZUGFeRD 2.5.2 /
  Factur-X 1.09.2 profiles have their own schema and profile rules. Reduced
  profiles and ambiguous document versions are stated explicitly. PDF/A-3a/3b/3u
  and PDF/A-4f carriers are supported. Visible invoice content, signatures and
  tax eligibility are not verified. Peppol validation awaits documented rule
  redistribution rights.
- **File names from tags, tags from file names** — kid3-style patterns such
  as `%{track:2} - %{artist} - %{title}` (any tag key works, `%{track:2}` pads
  with zeros). Renaming shows a preview and refuses conflicts (same target
  name twice, target already taken, empty name); same-name sidecars move
  along (`.xmp` with images, `.lrc` with audio, `.nfo` with videos) and the
  undo history follows the new name; the reverse direction fills
  the fields from the name and is saved the usual way. Available for audio,
  video, images (`%{creator}`, `%{date}`) and e-books (`%{author}`,
  `%{series}`), in the editors and as `tagx rename` / `tagx parse` (dry run by
  default, `--apply`, `--json`).
- **Consistency check** — one report for a folder or selection: missing
  cover art, cover size/format differing within an album, album artist
  differing or missing on a compilation, track and disc numbers (missing,
  zero or negative, gaps, duplicates, no total, above the total), year, genre and album
  spelling differing within an album, empty title/artist/album, the same
  title + artist + duration (±2 s) across all files, and optionally file
  names against a pattern. Files are grouped by album (ALBUM + ALBUMARTIST,
  spelling ignored) or, without an album tag, by folder; images, e-books and
  documents are only checked for an empty title (e-books also for a missing
  cover). Nothing is corrected automatically: the report lists the files,
  a click selects one, and the text can be copied. In the app ("Check…" in
  the batch editor, toolbar button for all loaded files) and as `tagx check`
  (`--json`, `--pattern`, `--only <codes>`, `--fail-on warning|hint` → exit 4).
- **Batch rules as a script** — a JSON rules file that runs in order over a
  selection: `set` (with `%{artist}`-style placeholders), `copy` (optionally
  only into empty fields), `replace` (literal or regex with `$1` groups),
  `case` (upper, lower, title case with a configurable list of small words,
  sentence case), `trim`, `remove` and `number` (track numbers in file name
  or field order, optionally as `n/total`). Each rule can be limited to
  media kinds and a field condition (empty, not empty, equals, contains,
  matches). The batch editor has a rule editor with templates, load/save,
  recent files and a preview table (file, field, old → new); the CLI is
  `tagx apply rules.json [--apply] [--json] <files|folders>` (dry run by
  default, `--example` prints a commented sample file, exit 64 for an
  invalid rules file). Writing goes through the usual safe path.
- **Copy values between tags** — the general audio text fields and compatible
  image text fields can take their values from another tag, per file. Works across tag formats (for
  example EXIF → IPTC/XMP), restricted to type-compatible text fields.
- **Safe mode** — the app backs up the original before every change and
  writes to a separate copy that it checks before replacing the file. See
  [Keeping your files safe](../README.md#keeping-your-files-safe).
- **Tag export/import with auto-backup** — the batch editors export supported tags
  of a selection (covers embedded; audio includes chapters and embedded lyrics
  with their languages) into one self-contained JSON file and
  restore from it; before batch saves the app automatically writes a
  `tags-backup-<timestamp>.json` next to the files (setting, on by default).
- **Tech panel** — the full `mediainfo` report for audio and video, filterable
  and copyable; `tagx info` also reads other supported files.
- **macOS updates** — via [Sparkle](https://sparkle-project.org); the app only
  installs updates after you confirm.
- **CLI `tagx`** — everything scriptable with JSON output and exit codes:
  `tagx show --json`, `tagx set`, `tagx cover`, `tagx chapters`, `tagx info`,
  `tagx exif`, `tagx ebook`, `tagx doc`, `tagx invoice`.

The app's user interface is available in English and German (it follows the
system language); the CLI speaks English. One exception: the e-invoice view
labels fields in both app and CLI with German descriptions written for
the project and based on the EN 16931 business terms — the BT/BG
numbers next to them are language-independent.

![Batch editing an album](screenshots/en/batch.png)
*Select several tracks to edit their shared album information. The sidebar
shows how many selected tracks a filter hides.*

![Image metadata editor](screenshots/en/image.png)
*The image editor with MWG-harmonized EXIF/IPTC/XMP fields.*

![E-book metadata editor](screenshots/en/ebook.png)
*The e-book editor: Calibre-style metadata, with cover support depending on
the format. PDF metadata has no cover or series editor; AZW3 does not support series changes.*
