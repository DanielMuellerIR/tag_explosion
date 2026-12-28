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
for scripts, plus KoSIT and veraPDF for offline validation of XRechnung
and ZUGFeRD/Factur-X. The app opens e-invoices in read-only mode.

The screenshots show the macOS app with sample files. The
[Linux](docs/linux.md) and [Windows](docs/windows.md) apps use the same Swift
code for file processing with a Rust and Tauri interface.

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
GitHub Pages. See [Online services](#privacy-online-services) for separate
metadata lookups.

## Features

- Edit audio tags and cover art in one file or across an album.
- Edit EXIF, IPTC and XMP in images, with XMP sidecars for camera RAW files.
- Edit video tags, chapters, lyrics, e-book and document metadata, and playlists.
- Inspect e-invoices and validate supported profiles offline.
- Preview batch changes, check your library and restore backed-up tags.

See the [feature guide](docs/features.md) for format-specific behavior and screenshots.

## Keeping your files safe

When you open individual files, Tag Explosion can identify PDF, JPEG, PNG,
GIF, WebP, invoice XML, and Kodi NFO by their contents. Files without a
matching extension are read-only, including associated sidecars, renaming,
and tag archives. Folder scans filter by extension and skip known cloud
placeholders.

**Every change is written to a copy first.** The new version is created next to
the original, then checked (does the file still open, are channels, sample rate
and duration unchanged, is the cover count right), synchronized to the file
system, and moved into place. On macOS and Linux, the final replacement
is atomic. Format errors and write failures before replacement leave the
original in place. Recovery after power loss or a system crash depends on
the file system and storage hardware. On APFS the initial copy can share disk blocks with the
original. Changed blocks still require space.

**Windows** stores backups in `%LOCALAPPDATA%\TagExplosion\Backups`. Before
restoring an earlier version, the Windows app backs up the current file even
if backups for ordinary saves are off. When you quit, the app removes only
unchanged copies it can identify as its own. Backups survive a crash.
The CLI keeps its backups after it exits. See the [Windows guide](docs/windows.md#kommandozeile-und-sicherungen)
for restore commands. If a Windows file replacement fails after moving the
original, the app attempts to complete the replacement. If that also fails,
it keeps the prepared copy and reports its path.

**On macOS and Linux, safe mode uses the trash.** Before each change, an
untouched copy of the file goes to the trash — collected in one folder per
session and per volume, named `Tag Explosion Backup <timestamp>`. If a change
turns out to be wrong, drag the copy back. Empty the trash to remove these copies. On APFS the backup can share disk
blocks with the original. Safe mode is on by default. You can turn it off in
Settings or with `--no-backup` or `TAGX_NO_BACKUP=1` in the CLI.

**Trash backups on macOS and Linux provide an undo history.** Each copy is normally recorded
in `backup-journal.json` under `~/Library/Application Support/TagExplosion/`
on macOS or `${XDG_DATA_HOME:-$HOME/.local/share}/TagExplosion/` on Linux.
The journal records the original and backup paths, time, size, checksum
where applicable, and what triggered the backup. The editor's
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
written next to the files by default. Restore the tags with Import or
`tagx import`. You can disable this backup in Settings.

**Writing capabilities depend on the format and field.** Containers without a
safe TagLib write path stay read-only. PDF metadata is editable, its cover and
series are not. Calibre formats become available when Calibre is installed. A field that a format cannot store is
rejected before anything is written, not silently dropped.

The test suite checks unchanged audio after tag edits, backup contents,
and cases such as read-only targets, lack of disk space, truncated files
and file names starting with a dash. See the [CI workflow](.github/workflows/tests.yml).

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

See the [CLI examples](docs/cli-examples.md) for the Inspector,
batch tag editing, playlists, backups and more.

## Building from source

On macOS, install the Xcode toolchain and Homebrew `taglib`. The current
macOS CI uses Xcode 27. Swift 6.3.3 in Xcode 26.6 has a compiler crash when
building the Finder settings. The test suite can also use `mediainfo`,
`exiftool`, and `ffmpeg`.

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

See the [Linux desktop build guide](docs/linux.md#selbst-bauen) or the
[Windows x64 packaging guide](docs/windows/packaging.md) for the other
desktop builds.

## License

MIT (see [LICENSE](LICENSE)), © 2026 Daniel Müller.

The software and its validation results are provided without warranty of
accuracy, completeness or fitness for a particular purpose, to the extent
permitted by law. Mandatory statutory liability remains unaffected. E-invoice
checks do not establish legal or tax validity or guarantee acceptance by a
recipient. See [validation scope and limitations](docs/e-invoice-validation.md).

MIT covers this project's own code. Tag Explosion links TagLib dynamically and includes ZIPFoundation,
Swift Argument Parser, and Sparkle on macOS.
KoSIT and veraPDF run on a private Java runtime. Each release provides
the corresponding sources alongside the binary. Look for two validation
ZIPs and, from 0.61.2, the TagLib archive on macOS. Linux and Windows releases each
include two validation ZIPs and a native library source ZIP. MediaInfo, ExifTool, Calibre,
Chromaprint and FFmpeg are separate, optional programs.

The e-invoice field labels follow the semantic model of EN 16931
and the UNTDID/UN/ECE code lists; no text from the standard documents is
reproduced, the short labels are written in the project's own wording. See the [third-party license notices](THIRD-PARTY-NOTICES.md).

The demo files and cover art in the screenshots are entirely generated for
this documentation — the titles, authors, and artists do not exist.
