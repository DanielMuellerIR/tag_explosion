# Tag Explosion CLI Examples

[Tag Explosion overview](../README.md#cli) · [Deutsch](cli-examples.de.md)

## Inspect files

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

On macOS, Linux and Windows, the **Page preview** tab opens a simplified view of 4D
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

## Edit tags and perform other tasks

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
