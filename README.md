<p align="center">
  <img src="docs/app-icon.png" width="128" alt="Tag Explosion icon">
</p>

<h1 align="center">Tag Explosion</h1>

**🌐 Sprache / Language:** [English](README.md) · [Deutsch](README.de.md)

[Installation](#installation) · [Finder & Quick Look](#finder-integration) · [Formats](#supported-formats) · [File safety](#keeping-your-files-safe) · [CLI & AI agents](#cli) · [Agent CLI reference](docs/cli-agents.md)

<p align="center">
  <strong>Tag Explosion lets you edit metadata for audio, images, videos, documents and e-books on macOS, Linux and Windows 11 with the desktop app or the <code>tagx</code> command line tool.</strong>
</p>

<p align="center">
  <img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-blue.svg">
  <img alt="Platforms: macOS 14+, Linux x86_64 and Windows 11 x64" src="https://img.shields.io/badge/platform-macOS%2014%2B%20%7C%20Linux%20%7C%20Windows%2011-lightgrey.svg">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-orange.svg">
</p>

![Editing an MP3 with cover art, track information and per-field copy menus](docs/screenshots/en/audio.png)
*The audio editor shows the cover dimensions and file size above the tags.
Use the copy menu beside a field to fill it from another tag.*

All three [installation packages](#installation) include `tagx` with JSON output
for scripts and AI agents, plus KoSIT and veraPDF for offline validation of
XRechnung and ZUGFeRD/Factur-X. The app opens e-invoices in read-only mode.

The [Linux](docs/linux.md) and [Windows](docs/windows.md) desktop apps use
Rust and Tauri. All three platforms share the same Swift code for file
processing. Screenshots show the macOS app (0.61.2) with sample files.

## Features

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
  online services in Settings and confirm the privacy notice — see below.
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
  extra "E-Invoice" tab. [Validate e-invoices](docs/e-invoice-validation-app.md)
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
  [Keeping your files safe](#keeping-your-files-safe).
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

![Batch editing an album](docs/screenshots/en/batch.png)
*Select several tracks to edit their shared album information. The sidebar
shows how many selected tracks a filter hides.*

![Image metadata editor](docs/screenshots/en/image.png)
*The image editor with MWG-harmonized EXIF/IPTC/XMP fields.*

![E-book metadata editor](docs/screenshots/en/ebook.png)
*The e-book editor: Calibre-style metadata, with cover support depending on
the format. PDF metadata has no cover or series editor; AZW3 does not support series changes.*

## Keeping your files safe

Tag Explosion edits files you cannot easily recreate. Losing an audiobook or a
scanned photo to a botched write would be a poor trade for a corrected artist
name, so the app is built to make that outcome unlikely — and recoverable when
it happens anyway.

When you open individual files, Tag Explosion can identify PDF, JPEG, PNG,
GIF, WebP, invoice XML, and Kodi NFO by their contents. Files without a
matching extension are read-only, including associated sidecars, renaming,
and tag archives. Folder scans filter by extension and skip known cloud
placeholders.

**Every change is written to a copy first.** The new version is created next to
the original, then checked (does the file still open, are channels, sample rate
and duration unchanged, is the cover count right), synchronized to the file
system, and published in a single atomic step. A process crash leaves the
original path pointing to either the old file or the complete replacement.
Format errors and write failures before publication leave the original in
place. Recovery after power loss or a system crash depends on the file system
and storage hardware. On APFS the initial copy can share disk blocks with the
original. Changed blocks still require space.

**Windows** stores backups in `%LOCALAPPDATA%\TagExplosion\Backups`. Before
restoring an earlier version, the Windows app backs up the current file even
if backups for ordinary saves are off. When you quit, the app removes only
unchanged copies it can identify as its own. Backups survive a crash.
The CLI keeps its backups after it exits. See the [Windows guide](docs/windows.md#kommandozeile-und-sicherungen)
for restore commands.

**On macOS and Linux, safe mode uses the trash.** Before each change, an
untouched copy of the file goes to the trash — collected in one folder per
session and per volume, named `Tag Explosion Backup <timestamp>`. If a change
turns out to be wrong, drag the copy back. To clean up, empty the trash; nothing
piles up in a hidden folder you never look at. On APFS the copy is a clone
again, so it only takes up the space that actually changes. Safe mode is on by
default while the app is young; turn it off under ⌘, or with `--no-backup` /
`TAGX_NO_BACKUP=1` in the CLI.

**Trash backups on macOS and Linux provide an undo history.** Each copy is normally recorded
in a small journal (`~/Library/Application Support/TagExplosion/backup-journal.json`:
original path, trash path, time, size, SHA-256, trigger). The editor's
"Versions …" button lists the backups of the open file, shows which fields
differ from the current state, and restores a chosen version; "File → Undo
Last Change" (⌘⇧Z) restores the newest one. Restoring is a normal write: the
current state goes to the trash first, so an undo can itself be undone. The
CLI does the same with `tagx history list|diff|restore|prune`. Emptying the
trash ends the history — the journal only indexes copies that still exist,
and nothing is ever deleted from the trash by the app. The journal retains
at most 5,000 entries; a journal write error leaves the backup in the trash
without listing it in the history. Files over 512 MiB are checked by size
instead of SHA-256 when restored.

**Changes made by other programs are not overwritten silently.** If a file
changed on disk after you opened it, saving stops and asks. If you choose "Save anyway",
safe mode first backs up the current version on disk. Metadata reads are checked before and after as one snapshot — e-book
fields and cover together — and checked again before a no-op result or the
atomic replacement. Replacing a file at the same path is detected by its changed
file identity, not mistaken for the file that was read.

**Before copying, the app checks available space on volumes without file
cloning.** Each file is saved independently. A later failure in a batch leaves
earlier successful saves in place and is reported per file; the batch is not
a transaction across all files.

**Batch saves also write a tag backup.** Before saving more than one file, a
`tags-backup-<timestamp>.json` with the previous state (covers included) is
written next to the files, restorable through the same import path or
`tagx import`.

**Writing capabilities depend on the format and field.** Containers without a
safe TagLib write path stay read-only. PDF metadata is editable, its cover and
series are not. Calibre formats become available when Calibre is installed. A field that a format cannot store is
rejected before anything is written, not silently dropped.

**Verified by tests, not by hope.** The test suite checks that the audio stream
is bit-identical before and after a tag write, that a failed write leaves the
original byte-for-byte intact, that a read-only file, a read-only folder and a
genuinely full disk are refused, that broken and hostile input (empty,
truncated, random bytes, a leading dash in the file name) cannot damage
anything, and that the backup copy really holds the state from before the change.
These run on every push (see `.github/workflows/tests.yml`).

## Privacy: online services

Tag Explosion sends no telemetry and does not look up metadata when you
open a file. On macOS, you can opt in to Sparkle update checks. The
online lookup is off by default (Settings → "Allow online services") and
shows, before the first request, which data goes where: search terms (artist,
album, title, year, track count) to MusicBrainz and Discogs, the release id to
the Cover Art Archive for covers, and an audio fingerprint (not the audio) plus
duration and your client key to AcoustID. Every request carries the user agent
`TagExplosion/<version>` with the project address, as MusicBrainz requires;
requests are limited to one per second per service. The app stores the Discogs token
and AcoustID key in the system credential store, such as Windows Credential
Manager or the macOS Keychain. The CLI reads them from `TAGX_DISCOGS_TOKEN` and `TAGX_ACOUSTID_KEY` and refuses to
send anything unless `TAGX_ONLINE=1` is set (`tagx lookup --privacy` prints
the notice).

## Supported formats

| Media | File formats | Tag formats |
|-------|--------------|-------------|
| Audio | mp3, mp2, m4a, m4b, m4r, mp4, aac, flac, ogg, oga, opus, spx, wav, aiff, aif, aifc, wv, ape, mpc, tta, dsf, dff, wma, asf, mka (no cover) · mod, s3m, xm, it (title and comment only) · au (view only) | ID3v1/v2, MP4 atoms, Vorbis Comments, APEv2, ASF, RIFF INFO, Matroska tags, tracker headers · chapters: ID3v2 CHAP/CTOC, MP4 (Nero + QuickTime), Matroska · tag layers shown and removable per layer for mp3/mp2, wav, aiff, flac, ape, mpc, wv, tta, dsf; ID3v2.3 option for mp3/mp2, wav, aiff, dsf |
| Images | jpg, jpeg, png, heic, heif, tif, tiff, webp, dng, gif, avif, jxl, psd · bmp, svg (sidecar only) · xmp | EXIF, IPTC, XMP (MWG-harmonized) |
| Camera RAW | cr2, cr3, nef, arw, raf, orf, rw2, pef | read embedded; write to XMP sidecar `<name>.xmp` only |
| Video | mp4, m4v, 3gp, 3g2, mkv, webm (editable) · mov, avi, ogv (view only) | MP4 atoms, Matroska tags |
| Video sidecars | nfo (Kodi/Jellyfin XML; URL-only NFOs view only) · srt (view only, language via file name) · vtt (header editable) | NFO elements (unknown ones preserved), WebVTT header; cue time shift for srt/vtt |
| E-books | epub, pdf · mobi, azw3, fb2 (with Calibre) | EPUB OPF, PDF Info/XMP (PDF: no series/cover; AZW3: no series changes) |
| Documents | docx, xlsx, pptx · odt, ods, odp · cbz · md, markdown | OOXML core.xml (+ app.xml view only), ODF meta.xml, ComicInfo.xml (cover = first page, view only), YAML front matter (unknown keys preserved) |
| Playlists | cue · m3u, m3u8 · pls · xspf | Cue header/track lines, `#PLAYLIST`/`#EXTINF`, `TitleN`, XSPF title/creator (view: paths, existence, duration; edit: labels only; export: m3u8/pls/xspf) |
| E-invoices (read only) | xml · pdf (embedded invoice) | ZUGFeRD/Factur-X, XRechnung, Peppol BIS, EN 16931 — CII and UBL, fields labeled with BT/BG terms; Order-X and Peppol orders with Order-X labels; basic validation warnings |

![Start screen with the format overview](docs/screenshots/en/empty.png)
*The start screen groups file formats by type, from audio files to electronic invoices.*

## Finder integration

The way you open a file determines which preview you get.

| How to open it on macOS | Audio | Video | EPUB |
| --- | --- | --- | --- |
| Quick Look when macOS selects Tag Explosion | Playback with waveform, speed and chapter controls | Metadata | Sample with table of contents |
| Finder service “Preview Metadata in Tag Explosion” | Same as Quick Look, with optional extra codecs | Metadata and optional MediaInfo report | Same sample |
| Optional Space helper | Same playback as the service | Playback with track selection and details | Space still opens Quick Look |

Click the waveform to find a passage in an audiobook. In an EPUB, pick
an entry in the table of contents to read up to four pages from that point.
Both work with the editor closed.

### Preview audio and video with Space

In **Tag Explosion → Settings → Finder**, turn on **Use Space for audio and
video**. This option is off by default. Allow **Tag Explosion Finder** in
**System Settings → Privacy & Security → Accessibility**. If macOS asks you
to approve the login item, go to **General → Login Items & Extensions**.
The helper runs even when the editor is closed. Turning the option off
stops it and removes the login item.

Select one local file in a Finder window and press Space. Press Space again
or Escape to close the preview.

- **Audio** – Supported files start playing immediately, including audio-only
  MP4 files. Below the artwork and metadata, pause or resume playback, skip
  ten seconds, or click and drag on the waveform. Vertical lines mark
  chapters. Jump to the previous or next chapter with the outer buttons,
  choose from the menu or click an entry in the expanded list. Change speed
  from 0.5× to 2×. Position and remaining media time appear below the
  waveform. Seeking while
  paused keeps playback paused. If the codec is unsupported, the preview
  still shows available metadata.
- **Audio and video shortcuts** – Press **K** to pause or resume.
  **← / →** skip back or forward ten seconds and **⌘↓ / ⌘↑** skip back
  or forward one minute. Hold the keys to keep skipping, even while paused.
  **↑ / ↓** move through files in Finder order. The current file remains
  selected when you close the preview.
- **Video** – MP4, M4V and MOV files with supported codecs start playing
  immediately. The strip below the picture shows duration, video format
  and resolution. When space permits, it also shows audio format, audio
  bit rate and file size. Click anywhere on the strip to show or hide
  details on the right. For portrait videos the window widens if space
  permits. Click anywhere on a section heading to expand **All tags**,
  **MediaInfo** or an individual track.

  Click the picture to pause or resume.
  Move the pointer over the picture to reveal the timeline, volume and
  AirPlay for native files. Use the speech bubble next to Details to
  switch audio tracks or turn available subtitles on or off. **MKV and
  WebM** require the optional tools described below.

  The video preview remembers its window position and, once manually
  resized, reuses your custom size regardless of the next video's aspect
  ratio. After display changes the window is clamped fully inside a
  visible screen so its title bar stays reachable and movable. Click the
  reset button next to Details or press **⌘0** to restore the default size.
- **Other files** – Finder handles Space in text fields, for multiple
  selections and for unrecognized files. Moving to an unsupported file
  closes the helper window. Press Space to open Quick Look.

The helper checks keyboard events directed to Finder and does not store
keystrokes. The Accessibility permission itself is broader. Double-clicking,
default apps, the Finder preview pane and shortcuts such as Option-Space
are unchanged.

### Additional codecs on macOS

The Space helper plays MKV and WebM using a separate installation of FFmpeg.
The helper and Finder service can also use it for audio that macOS cannot
decode, including WMA, WavPack, True Audio and MKA. To install it with
Homebrew, run `brew install ffmpeg`. The preview looks for `ffmpeg` and
`ffprobe` together in `/opt/homebrew/bin`, `/usr/local/bin` or
`/opt/local/bin`. Video requires the `h264_videotoolbox` encoder and audio
requires AAC encoding. The app does not download components.

The preview converts requested segments locally and serves them to the
player through the Mac's loopback interface. This can add a short startup
delay. The source stays unchanged. Preview output is limited to 1920 × 1080
and stereo. Embedded text subtitles are supported. Image subtitles such as
PGS are unavailable. If playback fails, you can still open available
details. See the [license and distribution notes](THIRD-PARTY-NOTICES.md#optionale-medienvorschau-und-ffmpeg).

### Finder services and Quick Look

In Finder, **Services → Preview Metadata in Tag Explosion** opens a
separate window for audio, video, and EPUB. Use **↑ / ↓** to browse a
selection and Escape to close the preview. Assign a shortcut under
**System Settings → Keyboard → Keyboard Shortcuts → Services**.

The preview shows cover art, title and, when available, duration, chapter
count, file size, format, bit rate, sample rate, channels, and encoder.
Expand tags and chapters for details. For audio and video, the service
also shows the bit rate mode and a per-track report when MediaInfo is
available. The reported mode does not establish the original encoder settings.

The service and our Quick Look extension also start supported audio when
the preview appears. Both include the timeline, chapter menu and playback
controls. Press **K** to pause or resume and hold **← / →** or **⌘↓ / ⌘↑**
to keep skipping. In Quick Look, shortcuts work when macOS forwards the
keys to the extension. For movies, these two views show metadata only.
Use the Space helper for video playback.

For **EPUB**, the service and extension display up to four pages of text
from the start of the book. Choose an entry in the table of contents to
read a sample from that section. Pagination follows the extracted text.
Scripts and external resources stay disabled.

With the helper off, Space invokes Quick Look. The extension offers the same view using
local readers for MP3, M4A/M4B, AIFF, WAV, FLAC, Ogg/Opus, WMA, True Audio,
WavPack, MP4/M4V, Matroska, and EPUB. macOS chooses the preview based on the
file type. On macOS 26.7.3, the built-in player takes precedence for MP3,
M4A/M4B, FLAC, Ogg/Opus, WAV, and AIFF.
The extension runs no external tools. The originating app provides the
Quick Look preview for `.wwwoerter`.

**Services → Open in Tag Explosion** opens files and folders in the editor.
Check System Settings if a service or extension is disabled.

## Installation

Find the signed and notarized macOS DMG, signed Linux x86_64 AppImage
and Windows installer (without Authenticode) on [GitHub Releases](https://github.com/DanielMuellerIR/tag_explosion/releases).
The newest packages may be in different releases. The “Latest” label
tracks the Linux update channel.

**macOS:** Open the DMG and drag `TagExplosion.app` onto `Applications`.
`TagExplosion.app` is Apple-Silicon-only (`arm64`) and requires macOS 14 or
later. There is no Intel/x86_64 or universal build. On first launch from
`/Applications` (including after Sparkle updates), Tag Explosion automatically
links the bundled `tagx` CLI into the first safely writable standard PATH
directory (`/usr/local/bin`, `/opt/homebrew/bin`, or `~/.local/bin`) without
overwriting foreign files or modifying shell profiles. You can inspect,
reinstall, or remove the link under **Settings → Command line (tagx)**, or run
`/Applications/TagExplosion.app/Contents/MacOS/tagx` directly.

**Linux:** See [the Linux guide](docs/linux.md). `install.py` installs the
signed AppImage into `~/.local/opt/tag-explosion/` and links `~/.local/bin/tagx`
to it; you can also invoke `./TagExplosion.AppImage --tagx …` directly.

**Windows 11 x64** — Download the [Windows installer](https://github.com/DanielMuellerIR/tag_explosion/releases/tag/v0.61.4).
**The installer has no Authenticode signature.** Windows may report an unknown publisher.
Setup installs the app for your account and lets you add `tagx` to PATH
and enable the File Explorer context menu. To update from 0.61.2 or later, open
**Settings → Windows Integration & Updates** and check for updates. The app
verifies the feed and installer signatures. Restart the app after installation.
See the [Windows guide](docs/windows.md) for the checksum, WebView2 and optional tools.

**macOS tools** — TagLib ships inside the app bundle. For the full feature set install the two
external tools the app calls:

```sh
brew install mediainfo exiftool   # tech panel, image and PDF metadata
```

If the tools are missing, the app offers this itself at every launch: with
Homebrew present it installs the missing formulae on click, without Homebrew
it points to [brew.sh](https://brew.sh). The offer stops once nothing is
missing or "Don't Ask Again" is chosen.

Optional: with [Calibre](https://calibre-ebook.com) installed the app also
edits mobi/azw3/fb2 through its `ebook-meta` command line tool.

On macOS, updates arrive through the built-in updater
(**Tag Explosion → Check for Updates …**). It fetches the update feed from
GitHub Pages; the app sends no other data.

## CLI

Tag Explosion includes `tagx` on macOS, Linux and Windows. The CLI provides
deterministic `--json` output, explicit exit codes and atomic writes with
backups enabled by default. It detects the bundled e-invoice validators
automatically.

For the full machine-readable contract, exit-code table, safe editing protocol,
input formats, and recipes tailored to AI agents and scripts, see the
**[CLI Reference for AI Agents and Scripts](docs/cli-agents.md)**.

```sh
tagx --version                 # embedded release version
tagx capabilities --json       # complete machine-readable catalog of commands, tools, formats & exit codes
tagx inspect recording.flac --json
tagx set song.mp3 -t 'ARTIST=Miles Davis' --dry-run --json
tagx validate-invoice invoice.pdf --json   # uses bundled KoSIT + veraPDF automatically
```

`tagx inspect` reads media, documents, e-invoices, playlists and sidecars
through one read-only interface. The desktop apps expose the same inspection
in the Inspector view. JSON includes stable section, table and member IDs.

Opening a file directly checks its content. A recognized file with a missing
or conflicting extension opens read-only, including through the format-specific
CLI readers. Folder scans use extensions to select candidates.

The Inspector loads table pages and embedded files on demand. A page contains
at most 64 rows. Embedded items are read-only and can be opened up to four
levels deep. JSON reports indicate when values were shortened.

4D Write Pro (`.4wp`) opens directly in the Inspector. It shows document
metadata, page layouts, 4D expressions, a text excerpt and embedded images.
Expressions and resource references are displayed as text. Matching ZIP
documents can also be opened without a filename extension. Loose UTF-8 4D
Write Pro XHTML opens directly when its root declares the 4D namespace,
including with `.html`, `.xhtml`, another extension, or no extension.

`.wwwoerter` companion files from an unpublished macOS and Linux project
can be opened as ZIP or TAR+XZ. The Inspector shows audio chapters, edition
candidates, alignment tables and summaries. Synopsis and chapter summaries
are collapsed on opening. Embedded EPUBs and their covers open read-only.

`.bamdoc` files from an unpublished office application for macOS and Linux
show layout, references, recorded values and additional fields. Embedded
4D Write Pro documents and images are decoded on demand and open read-only.

On both platforms, the **Page preview** tab opens a simplified view of 4D
Write Pro and BAM documents. It shows text, tables, headers and footers.
Page breaks and layout are approximated. Embedded images are available
through the Inspector's file list. The page view uses local text and
layout data with no scripts or external resources.

```sh
tagx inspect recording.flac --json
tagx inspect report.4wp --table expressions --json
tagx inspect report.xhtml --table image-references --json
tagx inspect book.epub --list-members --json
tagx inspect book.epub --member cover --json
tagx inspect companion.wwwoerter --member epub_0.epub --member cover --json
tagx inspect document.bamdoc --member originalArchive --list-members --json
tagx inspect playlist.m3u8 --table entries --offset 24 --limit 24 --json
```

Use the member ID shown by `--list-members` and repeat `--member` for nested
items. Use `--section <id>` to select a field group, `--filter <text>` for
table rows and `--max-text <characters>` to limit text previews. Inspection
returns exit code 1 if it cannot read the requested file or item.

```sh
tagx show --json song.mp3                      # all tags as JSON
tagx set song.mp3 -t ARTIST="Miles Davis"      # set fields
tagx set song.mp3 -c ALBUMARTIST=ARTIST        # copy one tag into another
tagx cover set song.mp3 cover.jpg              # embed cover art
tagx cover info --json *.mp3                   # cover size/format/color plus checks (too small, not square, CMYK …)
tagx cover convert --max-size 1000 --jpeg 0.85 *.flac   # shrink and re-encode the embedded cover (--png, --strip-metadata)
tagx cover from-folder Album/*.mp3             # embed folder.jpg/cover.jpg/front.jpg (or .png) from the folder
tagx cover to-folder song.mp3                  # write the embedded cover as folder.jpg (--force replaces)
tagx chapters show book.m4b --json             # chapters as JSON (times in ms)
tagx chapters set book.m4b --from chapters.txt # replace chapters (JSON or "HH:MM:SS.mmm Title" lines)
tagx chapters clear book.m4b                   # remove all chapters
tagx layers show song.mp3 --json               # tag layers (ID3v1/ID3v2/APE …) with version and fields
tagx layers strip song.mp3 --layer id3v1       # remove one layer, keep the others
tagx set song.mp3 -t TITLE=X --id3v23          # write ID3v2.3 instead of v2.4 (old players)
tagx lyrics set song.mp3 --from song.lrc --language deu   # LRC → SYLT (+ text, language)
tagx lyrics set song.flac --from song.lrc      # no ID3v2: writes the song.lrc sidecar
tagx lyrics set song.mp3 --from song.lrc --sidecar   # force the sidecar; refused while SYLT exists (embedded wins)
tagx lyrics show song.mp3 --lrc                # synchronized lines as LRC (SYLT, else the sidecar)
tagx lyrics export song.mp3                    # → song.lrc (or .txt without sync)
tagx set song.mp3 -t REPLAYGAIN_TRACK_GAIN="-6.50 dB" PODCAST=1 TVSEASON=2   # range-checked, exit 1 if invalid
tagx exif set photo.jpg --copy description=IFD0:ImageDescription
tagx exif set IMG_0001.cr2 --rating 5        # RAW: written to IMG_0001.xmp
tagx exif set photo.jpg --sidecar --title X  # any image: sidecar instead of file
tagx ebook set book.epub --series "Foundation" --series-index 2
tagx doc set report.docx --title "Q3 report" --keywords "sales, 2026"
tagx doc set comic.cbz --custom Series=Foo Number=2   # ComicInfo extra fields
tagx playlist show album.cue                   # header, tracks, resolved paths, missing files, total duration
tagx playlist set list.m3u8 --title "Mix" --entry-title 2="Second song"
tagx playlist export --out Album/album.m3u8 Album/*.flac   # relative paths; --absolute, --format pls|xspf
tagx cue apply album.cue --apply               # write cue titles/performers/track numbers into the audio files
tagx nfo set movie.mkv --title "Title" --year 2019    # writes movie.nfo, not the video
tagx subtitle show movie.en.srt --json         # cues, span, encoding, language
tagx subtitle shift movie.srt --seconds=-1.5   # shift all cues (negative: use "=")
tagx check Music/ --json                       # consistency report per album/folder (covers, track gaps, empty fields …)
tagx check Album/ --fail-on warning            # exit 4 on warnings; --only track-gap,missing-cover; -p '%{track:2} - %{title}'
tagx history list song.mp3                     # backups of this file (undo history), newest first
tagx history restore song.mp3 --version 1 --apply   # bring back the newest backup (dry run without --apply)
tagx apply --example > rules.json              # commented sample rules file
tagx apply rules.json Album/                   # preview: FIELD: old -> new per file
tagx apply rules.json --apply Album/           # write the changes (backup copy, atomic replace)
tagx export Album/ -o tags.json                # back up supported tags (covers embedded)
tagx import --dry-run tags.json                # preview a restore
tagx info video.mkv                            # full mediainfo report
tagx invoice invoice.pdf                       # e-invoice profile, warnings + all fields (BT terms)
tagx invoice order.xml --strict                # exit 3 if the basic validation reports warnings
TAGX_ONLINE=1 tagx lookup Album/*.flac         # MusicBrainz candidates + plan (old -> new), dry run
TAGX_ONLINE=1 tagx lookup --source discogs --choose 2 --apply --cover Album/*.flac   # write candidate 2 incl. cover
TAGX_ONLINE=1 TAGX_ACOUSTID_KEY=… tagx lookup --source acoustid song.mp3   # identify by fingerprint (fpcalc); exit 5 = no match
tagx set song.mp3 -t ARTIST="X" --no-backup    # skip the backup
```

Imports only target files inside the JSON file's directory by default. An
archive that intentionally references external files requires the explicit
`--allow-external-targets` flag; `tagx` prints the complete resolved target
list before applying it. Ratings accept only integers from 0 through 5; only
an explicitly empty `--rating` value deletes the field.

## Building from source

Requirements: Xcode toolchain, Homebrew with `taglib`; `mediainfo` at
runtime, optional `exiftool` and `ffmpeg` for the tests.

```sh
./build.sh          # builds tagx in .build/ and TagExplosion.app in build/macos/
swift test          # tests generate their own fixtures
swift test --package-path App   # app tests (headless, no window)
```

With an Apple Developer ID in the keychain there are two more scripts. Both ask
once for the local notarytool keychain profile and remember its name for this
clone only:

```sh
./install.sh        # notarized build, installed to /Applications
./release.sh        # notarized DMG with background image, ready to publish
```

`install.sh` copies to `/Applications` only after stapler, Gatekeeper and the
signature confirm the bundle really is notarized; `./install.sh --no-notarize`
builds a quick test bundle that stays in the project folder. If the installed
bundle fails its final checks, an existing installation is restored; a rejected
first installation is removed again.

The core library and CLI are kept free of AppKit/SwiftUI and build and test on
Linux as well (CI job on Ubuntu 24.04; `scripts/linux-deps.sh` installs the
dependencies and builds TagLib 2.3.1 from source because the distribution
package is still TagLib 1.x). Safe mode works there too: the backup copy goes
to the freedesktop trash (`~/.local/share/Trash`, or `.Trash-<uid>` on the
file's own volume), where every file manager shows it. See
[docs/PLAN.md](docs/PLAN.md) for architecture and milestones and
[docs/sparkle-release.md](docs/sparkle-release.md) for the release process.

For Windows x64, see the [build guide](docs/windows/packaging.md) for
dependencies and instructions for building the installer.

## License

MIT (see [LICENSE](LICENSE)), © 2026 Daniel Müller.

The software and its validation results are provided without warranty of
accuracy, completeness or fitness for a particular purpose, to the extent
permitted by law. Mandatory statutory liability remains unaffected. E-invoice
checks do not establish legal or tax validity or guarantee acceptance by a
recipient. See [validation scope and limitations](docs/e-invoice-validation.md).

MIT covers this project's own code. Tag Explosion uses dynamically linked
TagLib, ZIPFoundation, Swift Argument Parser and, on macOS, Sparkle.
KoSIT and veraPDF run on a private Java runtime. Each release provides
the corresponding sources alongside the binary. Look for two validation
ZIPs and, from 0.61.2, the TagLib archive on macOS. Linux and Windows releases each
include two validation ZIPs and a native library source ZIP. MediaInfo, ExifTool, Calibre,
Chromaprint and FFmpeg are separate, optional programs.

The e-invoice field labels follow the semantic model of EN 16931
and the UNTDID/UN/ECE code lists; no text from the standard documents is
reproduced, the short labels are written in the project's own wording. Full
licence texts and the reasoning:
[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

The demo files and cover art in the screenshots are entirely generated for
this documentation — the titles, authors, and artists do not exist.
