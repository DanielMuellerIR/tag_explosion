# Tag Explosion CLI (`tagx`) — Reference for AI Agents and Scripts

`tagx` is the scriptable command-line interface bundled with Tag Explosion on macOS, Linux and Windows. It shares the same Swift core, format detection, safe atomic write path, trash backups, and bundled offline e-invoice validators as the desktop apps.

## 1. Quick Start

Run this sequence first in any new environment. Do not guess subcommands, tool availability, or write semantics — query `capabilities --json` once:

```sh
tagx --version
tagx capabilities --json
tagx inspect file.flac --json
tagx show file.flac --json
tagx set file.flac -t 'ARTIST=Miles Davis' --dry-run --json
tagx set file.flac -t 'ARTIST=Miles Davis' --json
tagx show file.flac --json
```

## 2. Invocation and PATH

### macOS

`tagx` ships inside the notarized app bundle:

```sh
/Applications/TagExplosion.app/Contents/MacOS/tagx
```

When Tag Explosion launches from `/Applications/TagExplosion.app` (including after a Sparkle update), it links `tagx` automatically into the first safely writable standard PATH directory without privilege escalation:

1. `/usr/local/bin/tagx`
2. `/opt/homebrew/bin/tagx`
3. `~/.local/bin/tagx`

If installed in `~/Applications/TagExplosion.app`, only `~/.local/bin/tagx` is used. Existing foreign `tagx` files or symlinks are never overwritten or shadowed. Shell profiles (`.zshrc`, `.bashrc`, `/etc/paths.d`) are never modified automatically. You can inspect, reinstall, or remove the link under **Settings → Command line (tagx)**, or invoke `/Applications/TagExplosion.app/Contents/MacOS/tagx` directly.

### Linux

`tagx` ships inside the x86_64 AppImage (`usr/bin/tagx`) alongside `tagx-engine` and shares the bundled libraries (`usr/lib/tagx`) and offline invoice validators.

- **Installed via `install.py` (or after GUI migration):** `~/.local/bin/tagx` symlinks to `~/.local/opt/tag-explosion/TagExplosion.AppImage`. In-app updates replace the AppImage atomically at the same path, so the `tagx` link continues working.
- **Direct invocation without symlink:**
  ```sh
  ./TagExplosion.AppImage --tagx capabilities --json
  ```
- **Headless / container / without FUSE:**
  ```sh
  ./TagExplosion.AppImage --appimage-extract-and-run --tagx capabilities --json
  APPIMAGE_EXTRACT_AND_RUN=1 tagx --version
  ```
  Note: Without FUSE, each invocation extracts the AppImage to a temporary directory. For high-frequency headless loops, extract once with `--appimage-extract` and run `squashfs-root/usr/bin/tagx` directly.

### Windows

Enable the option to add `tagx` to PATH during setup. You can also invoke
`tagx.exe` directly from the installation directory. See the
[Windows guide](https://github.com/DanielMuellerIR/tag_explosion/blob/main/docs/windows.md)
for the installation layout and bundled tools.

## 3. Machine Interface Contract

### Streams and JSON Guarantee

- Every one of the **52 executable command paths** accepts `--json`.
- When `--json` is passed and a command produces a report, **stdout contains exactly one complete UTF-8 JSON document** (sorted keys, pretty-printed). No progress lines or `OK` banners are written to stdout.
- Diagnostics, notices, and argument parser errors are written to **stderr**. On argument/usage failure (exit `64`), stdout remains empty.
- Existing read/plan commands preserve their established schemas (for example, `show --json` returns an array of per-file objects; `inspect --json` returns an inspector document/section/page).
- Write and export commands return a uniform versioned report (`schemaVersion: 1`), except `import` and `history restore`, which return dedicated `schemaVersion: 1` schemas containing archive/diff details (`changed`/`unchanged`/`missing`/`extra`/`failures` for `import`, and `version`/`backupDate`/`applied`/`changes` for `history restore`):
  ```json
  {
    "command": "set",
    "dryRun": false,
    "results": [
      {
        "backupCreated": true,
        "changedKeys": ["ARTIST"],
        "file": "/path/to/song.mp3",
        "status": "changed"
      }
    ],
    "schemaVersion": 1,
    "warnings": []
  }
  ```
  `backupCreated` reflects whether `TrashBackup` actually wrote a safety copy during this invocation — not merely whether safe mode was enabled.

### Exit Codes

Always check both the exit code and stdout JSON: several non-zero exit codes carry a complete JSON report on stdout.

| Exit | Meaning | Commands |
|---:|---|---|
| `0` | Success (including unchanged no-ops and informational warnings) | All |
| `1` | Runtime, IO, external tool, incomplete import/batch, or validation engine error | All |
| `2` | Rename target collision or unmatched parse pattern | `rename`, `parse` |
| `3` | Validation failed or `--strict` findings | `validate-invoice`, `validate-xrechnung`, `invoice --strict`, `cover info --strict` |
| `4` | Unsupported invoice profile or `--fail-on` threshold reached | `validate-invoice`, `validate-xrechnung`, `check --fail-on` |
| `5` | No online match found, or partial invoice validation (XML checked without PDF/A) | `lookup`, `validate-xrechnung --format common`, `validate-invoice` |
| `6` | Invoice source file changed during validation (stale input) | `validate-invoice`, `validate-xrechnung --format common` |
| `64` | Argument parsing, usage, invalid rules file, or missing required input | All |
| `124` | Invoice validation timed out | `validate-invoice`, `validate-xrechnung --format common` |
| `130` | Invoice validation cancelled by `SIGINT`/`SIGTERM` | `validate-invoice`, `validate-xrechnung` |

### Partial Failures

Never blindly retry a multi-file write command (`apply`, `import`, `rename`, `parse`, `cover convert`, `cover from-folder`, `lookup --apply`) after a non-zero exit. Parse the JSON report first to see which files already succeeded, which were skipped, and which failed.

## 4. Command Reference

Use `tagx capabilities --json` as the authoritative runtime catalog. Summary of all 52 executable command paths:

### Discovery and Read-Only Inspection

| Command | Purpose | Notable Flags / Notes |
|---|---|---|
| `tagx capabilities --json` | Machine-readable version, platform, tools, validators, formats, commands, exit codes | Side-effect-free (no network, Java, or keychain) |
| `tagx inspect <file> --json` | Universal content-based read-only inspector (media, docs, invoices, 4DWP, BAM, `.wwwoerter`, archives) | `--section <id>`, `--table <id> --offset N --limit N --filter <text>`, `--list-members`, `--member <id>` (repeatable up to 4 levels), `--max-text N` |
| `tagx show <file...> --json` | Audio tags, cover metadata, chapters, lyrics metadata, audio stream info | Default subcommand |
| `tagx info <file> --json` | Full `mediainfo` track/field report | Requires `mediainfo` (`TAGX_MEDIAINFO` override supported) |
| `tagx cover info <file...> --json` | Cover dimensions, format, color space, quality checks | `--strict` exits `3` on missing cover or issues |
| `tagx chapters show <file> --json` | Chapter list (timestamps in milliseconds) | MP3, MP4/M4A/M4B, Matroska |
| `tagx lyrics show <file> --json` | Plain and synchronized lyrics (SYLT or `.lrc` sidecar) | `--lrc` prints LRC text |
| `tagx layers show <file> --json` | Tag layers (ID3v1, ID3v2, APE, RIFF INFO, Vorbis) | Shows version, presence, strippability |
| `tagx exif show <file> --json` | MWG-harmonized image fields + optional raw tags | `--all` includes raw groups; overlays `.xmp` sidecar |
| `tagx ebook show <file> --json` | E-book metadata and cover metadata | EPUB native, PDF via `exiftool`, mobi/azw3/fb2 via `ebook-meta` |
| `tagx doc show <file> --json` | Document metadata + allowed fields (`docx/xlsx/pptx/odt/ods/odp/cbz/md`) | All native |
| `tagx playlist show <file> --json` | Playlist / cue sheet entries, resolved paths, missing files, total duration | Alias: `tagx cue show` |
| `tagx nfo show <file> --json` | Kodi/Jellyfin `.nfo` metadata (accepts `.nfo` or companion video) | Marks URL-only NFO as read-only |
| `tagx subtitle show <file> --json` | `.srt`/`.vtt` cue count, time span, encoding, language, WebVTT header | Native |
| `tagx invoice <file...> --json` | Read-only e-invoice fields (EN 16931 BT/BG terms) + basic checks | `--strict` exits `3` on warnings |
| `tagx validate-invoice <file...> --json` | Full local offline validation: KoSIT (XML) + veraPDF (PDF/A & embedding) | Auto-discovers bundled validators; optional `--bundle`, `--pdf-bundle` |
| `tagx validate-xrechnung <file...> --json` | Local KoSIT XML validation (preserves XML-only contract even for PDFs in `--format common`) | Auto-discovers bundled KoSIT validator; optional `--bundle`, `--format legacy\|common` |
| `tagx check <path...> --json` | Album/folder consistency audit (covers, track gaps, artist/year mismatches) | `--fail-on warning\|hint` (exit `4`), `--only <codes>` |
| `tagx history list <file> --json` | Recorded trash backup versions (1 = newest) | Works even if original file was deleted |
| `tagx history diff <file> --json` | Metadata differences against a recorded backup version | `--version N` (default `1`) |

### Dry-Run by Default (Require `--apply` to Write)

| Command | Purpose | Notes |
|---|---|---|
| `tagx rename <path...> -p <pattern> --json` | Rename files from tags | Exit `2` on target collision; add `--apply` to execute |
| `tagx parse <path...> -p <pattern> --json` | Parse tags from filenames | Exit `2` on unmatched pattern; add `--apply` to execute |
| `tagx apply <rules.json> <path...> --json` | Run ordered JSON rule pipeline on files/folders | `tagx apply --example` prints schema; add `--apply` to write |
| `tagx cue apply <file.cue> --json` | Copy cue sheet metadata into referenced audio files | Add `--apply` to write |
| `tagx history restore <file> --json` | Restore a recorded trash backup version | `--version N`; add `--apply` to restore |
| `tagx lookup <file...> --json` | Query MusicBrainz, Discogs, or AcoustID | Requires `TAGX_ONLINE=1` (or `true`/`yes`); `--privacy --json` prints notice offline; exit `5` if no match; add `--apply` to write |

### Immediate Write Commands (Mutate Unless Previewed)

| Command | Purpose | Preview / Safety Notes |
|---|---|---|
| `tagx set <file> -t KEY=VALUE ... --json` | Set/delete audio tags, copy fields (`-c TARGET=SOURCE`) | Supports `--dry-run`; empty value (`-t COMMENT=`) **deletes** field; `--replace-all` wipes all other fields; `--id3v23` writes ID3v2.3 |
| `tagx import <tags.json> --json` | Restore tags from an export archive | Supports `--dry-run`; external targets require `--allow-external-targets` |
| `tagx export <path...> -o <out.json> --json` | Export tags (and covers unless `--without-covers`) to JSON archive | Backs up overwritten archive if safe mode enabled |
| `tagx cover set <file> <image> --json` | Replace embedded cover art | Trash backup before write |
| `tagx cover remove <file> --json` | Remove all embedded cover art | Trash backup before write |
| `tagx cover export <file> --json` | Export embedded cover art to files | Refuses to overwrite existing files |
| `tagx cover convert <file...> --json` | Resize (`--max-size`), re-encode (`--jpeg`/`--png`), `--strip-metadata` | Trash backup before write |
| `tagx cover from-folder <file...> --json` | Embed `folder`/`cover`/`front` image from each file's folder | Validates all folders before writing any file |
| `tagx cover to-folder <file> --json` | Export embedded cover as `folder.jpg`/`folder.png` | Requires `--force` to replace existing file |
| `tagx chapters set <file> --from <path\|-> --json` | Replace chapters from JSON/text or piped stdin | Bounded stdin (4 MiB max, rejects TTY) |
| `tagx chapters clear <file> --json` | Remove all chapters | No-op if already empty |
| `tagx lyrics set <file> --from <path\|-> \| --text <str> --json` | Set plain or synchronized lyrics (SYLT or `.lrc` sidecar) | `--language <iso639-2>`, `--sidecar`; bounded stdin (4 MiB max, rejects TTY) |
| `tagx lyrics export <file> --json` | Export lyrics to `.lrc` or `.txt` (`--txt`) | Refuses to overwrite existing files |
| `tagx lyrics clear <file> --json` | Remove embedded lyrics and `.lrc` sidecar | Cleans both locations |
| `tagx layers strip <file> --layer <name...> --json` | Strip specific tag layers (`id3v1`, `id3v2`, `ape`, `info`, `vorbis`) | Rejects absent/non-strippable layers before backup |
| `tagx exif set <file> --json` | Edit image core fields or copy raw tags (`--copy`) | `--sidecar` writes `<name>.xmp`; forced for camera RAW/BMP/SVG |
| `tagx ebook set <file> --json` | Edit e-book fields and optional `--cover` | Rejects unsupported fields before write |
| `tagx doc set <file> --json` | Edit document core fields and `--custom KEY=VALUE` | Rejects unsupported format fields before write |
| `tagx playlist set <file> --json` | Edit playlist/cue header and `--entry-title N=TEXT` / `--entry-performer N=TEXT` | Alias: `tagx cue set` |
| `tagx playlist export <file...> --out <path> --json` | Write `.m3u`, `.m3u8`, `.pls`, or `.xspf` | `--format`, `--title`, `--absolute`, `--force` |
| `tagx nfo set <file> --json` | Edit `.nfo` sidecar (accepts `.nfo` or video path) | Never modifies video file; rejects URL-only `.nfo` |
| `tagx subtitle set <file.vtt> --json` | Edit WebVTT header `--title` and `--language` | Rejects `.srt` (no header) |
| `tagx subtitle shift <file> --seconds=<num> --json` | Shift all `.srt`/`.vtt` cue timestamps | Negative offsets require `=` (`--seconds=-1.5`) |
| `tagx history prune --json` | Remove stale or `--older-than N` journal entries | Never deletes files in the trash |

## 5. Safe Editing Protocol for Agents

1. **Inspect before editing:** Run `tagx inspect <file> --json` or the format-specific `show --json` command to confirm actual detected format, writability, and current values. Files with content/extension mismatches open read-only and refuse writes.
2. **Preview when available:** Use `--dry-run` (`set`, `import`) or default dry-run (`apply`, `rename`, `parse`, `cue apply`, `history restore`, `lookup`) before committing changes. Remember that a preview does not lock the file; concurrent external changes are detected by `FileStamp` checks at write time and fail safely rather than overwriting newer data.
3. **Know destructive syntax:**
   - Passing an empty value (`-t ARTIST=`, `--rating ""`, `--title ""`) **deletes** that field.
   - `--replace-all` on `tagx set` removes all unspecified tags.
   - Negative numeric values must use `=` syntax so ArgumentParser does not treat them as flags: `--rating=-1`, `--seconds=-1.5`.
4. **Trash backups:** Enabled by default for content-modifying commands (macOS Trash / Linux XDG Trash + undo journal; `rename` moves files in place and updates journal paths without copying to the trash, and `history prune` modifies only the journal). Pass `--no-backup` or set `TAGX_NO_BACKUP=1` in ephemeral CI/temp directories where trash copies are unwanted.
5. **Verify by reading back:** After writing, run the corresponding `show --json` command to verify final persisted values (especially for formats with key restrictions like tracker modules or ID3v2.3 date truncation).

## 6. Input Formats

- **Batch rules (`tagx apply`):** Versioned JSON document. Run `tagx apply --example` to print the current schema with all actions (`set`, `copy`, `replace`, `case`, `trim`, `remove`, `number`), filters (`kinds`, `when`), and placeholders (`%{artist}`).
- **Tag archives (`tagx export` / `tagx import`):** JSON archive matched by relative paths inside the archive directory. Targets outside the archive directory are rejected unless `--allow-external-targets` is explicitly passed.
- **Chapters (`tagx chapters set --from`):** Either JSON (`[{"title":"Intro","start":0,"end":12000}]` or `chapters show --json` output) or plain text lines (`HH:MM:SS.mmm Title`). Piped stdin (`--from -`) is capped at 4 MiB and rejected if stdin is an interactive TTY.
- **Lyrics (`tagx lyrics set --from`):** `.lrc` timestamped lines (`[mm:ss.xx] Line`) or UTF-8 plain text. Piped stdin (`--from -`) is capped at 4 MiB and rejected if stdin is an interactive TTY.
- **Comma-separated lists:** `--authors`, `--keywords`, `--subjects`, `--genre`, `--tag`, `--director` split on commas and trim whitespace.

## 7. Format Capabilities and External Tools

Query `tagx capabilities --json` to inspect live tool and validator availability on the current machine.

- **Native (no external tools required):** Audio/video tags via bundled TagLib, EPUB, Office (`docx/xlsx/pptx`), OpenDocument (`odt/ods/odp`), CBZ, Markdown frontmatter, playlists/cue sheets, `.nfo`, `.srt`/`.vtt`, e-invoice reading, and read-only inspection of `.4wp`, `.bamdoc`, and `.wwwoerter`.
- **Bundled offline invoice validators:** `validate-invoice` (KoSIT XML + veraPDF PDF/A & attachment check) and `validate-xrechnung` (KoSIT XML only) auto-discover the bundled validators inside the macOS app bundle and Linux AppImage. Use `validate-invoice` when you want full XML + PDF/A validation; `validate-xrechnung --format common` on a PDF intentionally checks only the embedded XML (`partial`, exit `5`).
- **Optional external tools:**
  - `mediainfo`: full stream reports (`info`, `inspect`). Override path with `TAGX_MEDIAINFO`.
  - `exiftool`: image EXIF/IPTC/XMP, camera RAW (always written to `.xmp` sidecar), and PDF metadata.
  - `ebook-meta` (Calibre): `mobi`, `azw3`, `fb2`.
  - `fpcalc` (Chromaprint): `lookup --source acoustid`.
  - `magick`/`convert` (ImageMagick, Linux only): cover decoding and conversion (`cover`).

## 8. Environment Variables and Privacy

| Variable | Effect | Secret |
|---|---|---|
| `TAGX_NO_BACKUP` | `1` or `true` disables trash safety copies before writes | No |
| `TAGX_MEDIAINFO` | Absolute path to `mediainfo` executable (fails strictly if invalid; no silent fallback) | No |
| `TAGX_VALIDATOR_BUNDLE` | Directory override for KoSIT validator bundle (fails strictly if invalid) | No |
| `TAGX_PDF_VALIDATOR_BUNDLE` | Directory override for veraPDF validator bundle (fails strictly if invalid) | No |
| `TAGX_ONLINE` | Set to `1`, `true`, or `yes` to allow network requests in `tagx lookup` | No |
| `TAGX_DISCOGS_TOKEN` | Optional Discogs API token for `tagx lookup --source discogs` | Yes |
| `TAGX_ACOUSTID_KEY` | AcoustID client key for `tagx lookup --source acoustid` | Yes |

`tagx` sends **no** telemetry and makes **no** network requests unless `tagx lookup` is explicitly invoked with `TAGX_ONLINE=1`. Pass API tokens exclusively via environment variables, never command-line arguments.

## 9. Agent Recipes

### Inspect an unknown file and inspect an embedded item

```sh
tagx inspect mysterious.bin --json
tagx inspect book.epub --list-members --json
tagx inspect book.epub --member cover --json
```

### Safely update audio tags with preview and verification

```sh
tagx set track.flac -t 'ARTIST=Miles Davis' 'ALBUM=Kind of Blue' --dry-run --json
tagx set track.flac -t 'ARTIST=Miles Davis' 'ALBUM=Kind of Blue' --json
tagx show track.flac --json
```

### Batch-normalize an album via JSON rules

```sh
tagx apply --example > rules.json
tagx apply rules.json Album/ --json              # preview only
tagx apply rules.json --apply Album/ --json      # write changes
tagx check Album/ --fail-on warning --json       # audit result (exit 4 on warnings)
```

### Validate an e-invoice PDF offline (macOS bundle or Linux AppImage)

```sh
tagx validate-invoice invoice.pdf --json
# Exit 0 = passed, 3 = failed, 4 = unsupported profile, 5 = partial, 6 = stale input
```

### Edit camera RAW metadata safely via XMP sidecar

```sh
tagx exif set IMG_0001.cr3 --rating 5 --keywords "portrait, studio" --json
# Never modifies IMG_0001.cr3; writes IMG_0001.xmp and reports target path in JSON.
```

## 10. Compatibility

- `schemaVersion: 1` introduced in **0.55.0** alongside `tagx capabilities --json`, `set --dry-run`, universal `--json` across all 52 command paths, `TAGX_MEDIAINFO`, bundled validator auto-discovery, and official macOS/Linux CLI packaging.
- Established read/plan JSON schemas (`show`, `inspect`, `apply`, `rename`, `parse`, `check`, `invoice`, `validate-xrechnung`, `validate-invoice`, `lookup`) remain backwards-compatible.
