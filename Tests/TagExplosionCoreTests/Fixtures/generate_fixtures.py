#!/usr/bin/env python3
"""Portabler Fixture-Generator für Tag Explosion (macOS, Linux, Windows).

Erzeugt denselben synthetischen Testdatensatz wie `generate_fixtures.sh`
(Sinuston 2 s in allen unterstützten Audio-/Videoformaten, Tracker-Module,
Testbilder, EPUB 2/3, DOCX, ODT, CBZ, PDF und Inspektor-Fixtures), benötigt
aber nur Python 3 und `ffmpeg` (keine POSIX-Shell, kein `zip`/`sed`).
Idempotent: bereits vorhandene Dateien werden übersprungen.
"""
from pathlib import Path
import shutil
import struct
import subprocess
import sys
import zipfile


def run_ffmpeg(ffmpeg: str, args: list[str]) -> None:
    subprocess.run([ffmpeg, "-nostdin", "-v", "error", "-y", *args], check=True)


def write_zip(destination: Path, entries: list[tuple[str, bytes, int]]) -> None:
    tmp = destination.with_suffix(destination.suffix + ".tmp")
    with zipfile.ZipFile(tmp, "w") as archive:
        for arcname, payload, compression in entries:
            info = zipfile.ZipInfo(arcname)
            info.compress_type = compression
            archive.writestr(info, payload)
    tmp.replace(destination)


def fixed_field(text: str, width: int) -> bytes:
    raw = text.encode("utf-8")[:width]
    return raw + bytes(width - len(raw))


def write_tracker_fixtures(out: Path) -> None:
    mod_path = out / "sample.mod"
    if not mod_path.exists():
        buf = bytearray()
        buf += fixed_field("Testmodul", 20)
        for index in range(1, 32):
            buf += fixed_field(f"Sample {index}", 22)
            buf += struct.pack(">HBBHH", 0, 0, 64, 0, 1)
        buf += bytes([1, 127])
        buf += bytes(128)
        buf += b"M.K."
        buf += bytes(1024)
        mod_path.write_bytes(buf)

    xm_path = out / "sample.xm"
    if not xm_path.exists():
        buf = bytearray()
        buf += b"Extended Module: "
        buf += fixed_field("Testmodul XM", 20)
        buf += bytes([26])
        buf += fixed_field("TagxTracker", 20)
        buf += struct.pack("<HIHHHHH", 260, 276, 1, 0, 4, 1, 1)
        buf += struct.pack("<HHH", 1, 6, 125)
        buf += bytes(256)
        buf += struct.pack("<IBHH", 9, 0, 64, 0)
        buf += struct.pack("<I", 29)
        buf += fixed_field("Instrument 1", 22)
        buf += struct.pack("<BH", 0, 0)
        xm_path.write_bytes(buf)

    s3m_path = out / "sample.s3m"
    if not s3m_path.exists():
        buf = bytearray()
        buf += fixed_field("Testmodul S3M", 28)
        buf += bytes([26, 16, 0, 0])
        buf += struct.pack("<HHHHHH", 1, 1, 0, 0, 4896, 2)
        buf += b"SCRM"
        buf += bytes([64, 6, 125, 48, 0, 0])
        buf += bytes(8)
        buf += struct.pack("<H", 0)
        buf += bytes([0, 1, 2, 3]) + bytes([255] * 28)
        buf += bytes([255])
        buf += struct.pack("<H", 7)
        buf += bytes(13)
        buf += bytes([1]) + fixed_field("INSTR1.SMP", 12) + bytes([0]) + struct.pack("<H", 0)
        buf += struct.pack("<III", 0, 0, 0)
        buf += bytes([64, 0, 0, 0]) + struct.pack("<I", 8363) + bytes(12)
        buf += fixed_field("Instrument 1", 28) + b"SCRS"
        s3m_path.write_bytes(buf)

    it_path = out / "sample.it"
    if not it_path.exists():
        buf = bytearray()
        buf += b"IMPM"
        buf += fixed_field("Testmodul IT", 26)
        buf += struct.pack("<HHHHHHHHH", 4100, 1, 0, 0, 0, 5120, 512, 73, 1)
        buf += bytes([128, 48, 6, 125, 128, 0])
        buf += struct.pack("<HI", 16, 193) + bytes(4)
        buf += bytes([32] * 4) + bytes([128] * 60) + bytes([64] * 64)
        buf += bytes([255])
        buf += b"Kommentar aus IT"
        it_path.write_bytes(buf)


def write_minimal_pdf(destination: Path) -> None:
    if destination.exists():
        return
    objects = [
        b"1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n",
        b"2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n",
        b"3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 64 64] >>\nendobj\n",
    ]
    out = bytearray(b"%PDF-1.4\n%\xe2\xe3\xcf\xd3\n")
    offsets = [0]
    for obj in objects:
        offsets.append(len(out))
        out += obj
    xref_pos = len(out)
    out += f"xref\n0 {len(offsets)}\n".encode("ascii")
    out += b"0000000000 65535 f \n"
    for offset in offsets[1:]:
        out += f"{offset:010d} 00000 n \n".encode("ascii")
    out += (
        f"trailer\n<< /Size {len(offsets)} /Root 1 0 R >>\n"
        f"startxref\n{xref_pos}\n%%EOF\n"
    ).encode("ascii")
    destination.write_bytes(out)


def write_document_and_ebook_fixtures(out: Path) -> None:
    cover_jpg = (out / "cover.jpg").read_bytes()
    cover_png = (out / "cover.png").read_bytes()

    if not (out / "book2.epub").exists():
        write_zip(
            out / "book2.epub",
            [
                ("mimetype", b"application/epub+zip", zipfile.ZIP_STORED),
                (
                    "META-INF/container.xml",
                    b'<?xml version="1.0" encoding="UTF-8"?>\n'
                    b'<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">\n'
                    b'  <rootfiles>\n'
                    b'    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>\n'
                    b'  </rootfiles>\n'
                    b'</container>\n',
                    zipfile.ZIP_DEFLATED,
                ),
                (
                    "OEBPS/content.opf",
                    b'<?xml version="1.0" encoding="UTF-8"?>\n'
                    b'<package xmlns="http://www.idpf.org/2007/opf" xmlns:opf="http://www.idpf.org/2007/opf" unique-identifier="uid" version="2.0">\n'
                    b'  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">\n'
                    b'    <dc:title>Testbuch Zwei</dc:title>\n'
                    b'    <dc:creator opf:role="aut">Erika Beispiel</dc:creator>\n'
                    b'    <dc:description>Ein kleines Testbuch.</dc:description>\n'
                    b'    <dc:publisher>Testverlag</dc:publisher>\n'
                    b'    <dc:language>de</dc:language>\n'
                    b'    <dc:date>2020-01-01</dc:date>\n'
                    b'    <dc:subject>Test</dc:subject>\n'
                    b'    <dc:subject>Fixtures</dc:subject>\n'
                    b'    <dc:identifier id="uid" opf:scheme="ISBN">9783161484100</dc:identifier>\n'
                    b'    <meta name="calibre:series" content="Testreihe"/>\n'
                    b'    <meta name="calibre:series_index" content="2.0"/>\n'
                    b'    <meta name="cover" content="cover-image"/>\n'
                    b'  </metadata>\n'
                    b'  <manifest>\n'
                    b'    <item id="cover-image" href="cover.jpg" media-type="image/jpeg"/>\n'
                    b'    <item id="text" href="text.xhtml" media-type="application/xhtml+xml"/>\n'
                    b'  </manifest>\n'
                    b'  <spine><itemref idref="text"/></spine>\n'
                    b'</package>\n',
                    zipfile.ZIP_DEFLATED,
                ),
                (
                    "OEBPS/text.xhtml",
                    b'<?xml version="1.0" encoding="UTF-8"?>\n'
                    b'<html xmlns="http://www.w3.org/1999/xhtml"><head><title>Test</title></head>\n'
                    b'<body><p>Hallo.</p></body></html>\n',
                    zipfile.ZIP_DEFLATED,
                ),
                ("OEBPS/cover.jpg", cover_jpg, zipfile.ZIP_DEFLATED),
            ],
        )

    if not (out / "book3.epub").exists():
        write_zip(
            out / "book3.epub",
            [
                ("mimetype", b"application/epub+zip", zipfile.ZIP_STORED),
                (
                    "META-INF/container.xml",
                    b'<?xml version="1.0" encoding="UTF-8"?>\n'
                    b'<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">\n'
                    b'  <rootfiles>\n'
                    b'    <rootfile full-path="OEBPS/package.opf" media-type="application/oebps-package+xml"/>\n'
                    b'  </rootfiles>\n'
                    b'</container>\n',
                    zipfile.ZIP_DEFLATED,
                ),
                (
                    "OEBPS/package.opf",
                    b'<?xml version="1.0" encoding="UTF-8"?>\n'
                    b'<package xmlns="http://www.idpf.org/2007/opf" unique-identifier="uid" version="3.0">\n'
                    b'  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">\n'
                    b'    <dc:title>Testbuch Drei</dc:title>\n'
                    b'    <dc:creator>Max Muster</dc:creator>\n'
                    b'    <dc:creator>Erika Beispiel</dc:creator>\n'
                    b'    <dc:language>en</dc:language>\n'
                    b'    <dc:date>2021-06-15</dc:date>\n'
                    b'    <dc:identifier id="uid">urn:isbn:9780306406157</dc:identifier>\n'
                    b'    <meta property="belongs-to-collection" id="c01">Dreierreihe</meta>\n'
                    b'    <meta refines="#c01" property="group-position">3</meta>\n'
                    b'    <meta property="dcterms:modified">2021-06-15T00:00:00Z</meta>\n'
                    b'  </metadata>\n'
                    b'  <manifest>\n'
                    b'    <item id="cover-image" href="cover.png" media-type="image/png" properties="cover-image"/>\n'
                    b'    <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>\n'
                    b'  </manifest>\n'
                    b'  <spine><itemref idref="nav"/></spine>\n'
                    b'</package>\n',
                    zipfile.ZIP_DEFLATED,
                ),
                (
                    "OEBPS/nav.xhtml",
                    b'<?xml version="1.0" encoding="UTF-8"?>\n'
                    b'<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">\n'
                    b'<head><title>Nav</title></head>\n'
                    b'<body><nav epub:type="toc"><ol><li><a href="nav.xhtml">Start</a></li></ol></nav></body></html>\n',
                    zipfile.ZIP_DEFLATED,
                ),
                ("OEBPS/cover.png", cover_png, zipfile.ZIP_DEFLATED),
            ],
        )

    write_minimal_pdf(out / "book.pdf")

    content_types = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
        '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">\n'
        '  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>\n'
        '  <Default Extension="xml" ContentType="application/xml"/>\n'
        '  <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>\n'
        '  <Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>\n'
        '  <Override PartName="/docProps/app.xml" ContentType="application/vnd.openxmlformats-officedocument.extended-properties+xml"/>\n'
        '</Types>\n'
    )
    rels = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\n'
        '  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>\n'
        '  <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>\n'
        '  <Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties" Target="docProps/app.xml"/>\n'
        '</Relationships>\n'
    )
    core_xml = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
        '<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" xmlns:dcmitype="http://purl.org/dc/dcmitype/" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">\n'
        '  <dc:title>Testdokument</dc:title>\n'
        '  <dc:subject>Thema</dc:subject>\n'
        '  <dc:creator>Erika Beispiel; Max Muster</dc:creator>\n'
        '  <cp:keywords>Test, Fixtures</cp:keywords>\n'
        '  <dc:description>Ein kleines Testdokument.</dc:description>\n'
        '  <cp:lastModifiedBy>Max Muster</cp:lastModifiedBy>\n'
        '  <cp:revision>3</cp:revision>\n'
        '  <dcterms:created xsi:type="dcterms:W3CDTF">2020-01-01T10:00:00Z</dcterms:created>\n'
        '  <dcterms:modified xsi:type="dcterms:W3CDTF">2021-06-15T12:30:00Z</dcterms:modified>\n'
        '  <cp:category>Bericht</cp:category>\n'
        '  <dc:language>de-DE</dc:language>\n'
        '</cp:coreProperties>\n'
    )
    app_xml = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
        '<Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties" xmlns:vt="http://schemas.openxmlformats.org/officeDocument/2006/docPropsVTypes">\n'
        '  <Application>Tag Explosion Fixture</Application>\n'
        '  <Pages>2</Pages>\n'
        '  <Words>42</Words>\n'
        '  <HeadingPairs><vt:vector size="2" baseType="variant"><vt:variant><vt:lpstr>Title</vt:lpstr></vt:variant><vt:variant><vt:i4>1</vt:i4></vt:variant></vt:vector></HeadingPairs>\n'
        '</Properties>\n'
    )
    document_xml = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
        '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body><w:p><w:r><w:t>Hallo.</w:t></w:r></w:p></w:body></w:document>\n'
    )

    if not (out / "doc.docx").exists():
        write_zip(
            out / "doc.docx",
            [
                ("[Content_Types].xml", content_types.encode("utf-8"), zipfile.ZIP_DEFLATED),
                ("_rels/.rels", rels.encode("utf-8"), zipfile.ZIP_DEFLATED),
                ("docProps/core.xml", core_xml.encode("utf-8"), zipfile.ZIP_DEFLATED),
                ("docProps/app.xml", app_xml.encode("utf-8"), zipfile.ZIP_DEFLATED),
                ("word/document.xml", document_xml.encode("utf-8"), zipfile.ZIP_DEFLATED),
            ],
        )

    if not (out / "doc-nocore.docx").exists():
        ct_nocore = "".join(line for line in content_types.splitlines(True) if "core-properties" not in line)
        rels_nocore = "".join(line for line in rels.splitlines(True) if "core-properties" not in line)
        write_zip(
            out / "doc-nocore.docx",
            [
                ("[Content_Types].xml", ct_nocore.encode("utf-8"), zipfile.ZIP_DEFLATED),
                ("_rels/.rels", rels_nocore.encode("utf-8"), zipfile.ZIP_DEFLATED),
                ("docProps/app.xml", app_xml.encode("utf-8"), zipfile.ZIP_DEFLATED),
                ("word/document.xml", document_xml.encode("utf-8"), zipfile.ZIP_DEFLATED),
            ],
        )

    if not (out / "doc.odt").exists():
        write_zip(
            out / "doc.odt",
            [
                ("mimetype", b"application/vnd.oasis.opendocument.text", zipfile.ZIP_STORED),
                (
                    "META-INF/manifest.xml",
                    b'<?xml version="1.0" encoding="UTF-8"?>\n'
                    b'<manifest:manifest xmlns:manifest="urn:oasis:names:tc:opendocument:xmlns:manifest:1.0" manifest:version="1.3">\n'
                    b'  <manifest:file-entry manifest:full-path="/" manifest:version="1.3" manifest:media-type="application/vnd.oasis.opendocument.text"/>\n'
                    b'  <manifest:file-entry manifest:full-path="content.xml" manifest:media-type="text/xml"/>\n'
                    b'  <manifest:file-entry manifest:full-path="meta.xml" manifest:media-type="text/xml"/>\n'
                    b'</manifest:manifest>\n',
                    zipfile.ZIP_DEFLATED,
                ),
                (
                    "meta.xml",
                    b'<?xml version="1.0" encoding="UTF-8"?>\n'
                    b'<office:document-meta xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:meta="urn:oasis:names:tc:opendocument:xmlns:meta:1.0" xmlns:dc="http://purl.org/dc/elements/1.1/" office:version="1.3">\n'
                    b'  <office:meta>\n'
                    b'    <meta:generator>Tag Explosion Fixture/1.0</meta:generator>\n'
                    b'    <meta:initial-creator>Erika Beispiel</meta:initial-creator>\n'
                    b'    <meta:creation-date>2020-01-01T10:00:00</meta:creation-date>\n'
                    b'    <dc:creator>Max Muster</dc:creator>\n'
                    b'    <dc:date>2021-06-15T12:30:00</dc:date>\n'
                    b'    <dc:title>Testtext</dc:title>\n'
                    b'    <dc:subject>Thema</dc:subject>\n'
                    b'    <dc:description>Ein kleiner Testtext.</dc:description>\n'
                    b'    <meta:keyword>Test</meta:keyword>\n'
                    b'    <meta:keyword>Fixtures</meta:keyword>\n'
                    b'    <dc:language>de-DE</dc:language>\n'
                    b'    <meta:editing-cycles>3</meta:editing-cycles>\n'
                    b'    <meta:document-statistic meta:page-count="1" meta:word-count="3" meta:character-count="17"/>\n'
                    b'  </office:meta>\n'
                    b'</office:document-meta>\n',
                    zipfile.ZIP_DEFLATED,
                ),
                (
                    "content.xml",
                    b'<?xml version="1.0" encoding="UTF-8"?>\n'
                    b'<office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" office:version="1.3"><office:body><office:text><text:p>Hallo Welt.</text:p></office:text></office:body></office:document-content>\n',
                    zipfile.ZIP_DEFLATED,
                ),
            ],
        )

    comic_info = (
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<ComicInfo xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema">\n'
        '  <Title>Testheft</Title>\n'
        '  <Series>Testreihe</Series>\n'
        '  <Number>2</Number>\n'
        '  <Volume>1</Volume>\n'
        '  <Summary>Ein kleines Testheft.</Summary>\n'
        '  <Year>2020</Year>\n'
        '  <Month>3</Month>\n'
        '  <Day>5</Day>\n'
        '  <Writer>Erika Beispiel, Max Muster</Writer>\n'
        '  <Penciller>Zeichnerin</Penciller>\n'
        '  <Publisher>Testverlag</Publisher>\n'
        '  <Genre>Abenteuer</Genre>\n'
        '  <PageCount>2</PageCount>\n'
        '  <LanguageISO>de</LanguageISO>\n'
        '</ComicInfo>\n'
    ).encode("utf-8")

    if not (out / "comic.cbz").exists():
        write_zip(
            out / "comic.cbz",
            [
                ("page-10.png", cover_png, zipfile.ZIP_DEFLATED),
                ("page-2.jpg", cover_jpg, zipfile.ZIP_DEFLATED),
                ("ComicInfo.xml", comic_info, zipfile.ZIP_DEFLATED),
            ],
        )

    if not (out / "comic-noinfo.cbz").exists():
        write_zip(
            out / "comic-noinfo.cbz",
            [
                ("page-10.png", cover_png, zipfile.ZIP_DEFLATED),
                ("page-2.jpg", cover_jpg, zipfile.ZIP_DEFLATED),
            ],
        )


def main() -> int:
    here = Path(__file__).resolve().parent
    out = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else here / "generated"
    out.mkdir(parents=True, exist_ok=True)

    inspector_expected = [
        "writepro.4wp",
        "book-inspector.epub",
        "companion-zip.wwwoerter",
        "companion-xz.wwwoerter",
        "companion-unsafe.wwwoerter",
        "office.bamdoc",
        "office-future.bamdoc",
        "office-malformed.bamdoc",
    ]
    if any(not (out / name).exists() for name in inspector_expected):
        subprocess.run(
            [sys.executable, str(here.parent.parent / "Support" / "inspector_fixtures.py"), str(out)],
            check=True,
        )

    ffmpeg = shutil.which("ffmpeg")
    src = out / "source.wav"
    if not src.exists():
        if not ffmpeg:
            raise RuntimeError("ffmpeg not found in PATH")
        run_ffmpeg(ffmpeg, ["-f", "lavfi", "-i", "sine=frequency=440:duration=2", str(src)])

    def gen(name: str, *args: str) -> None:
        target = out / name
        if target.exists():
            return
        if not ffmpeg:
            raise RuntimeError(f"ffmpeg not found in PATH (needed for {name})")
        run_ffmpeg(ffmpeg, ["-i", str(src), *args, str(target)])

    gen("sample.mp3", "-codec:a", "libmp3lame", "-b:a", "64k")
    gen("sample.m4a", "-codec:a", "aac", "-b:a", "64k")
    gen("sample.flac", "-codec:a", "flac")
    gen("sample.ogg", "-ac", "2", "-codec:a", "vorbis", "-strict", "experimental")
    gen("sample.opus", "-codec:a", "libopus", "-b:a", "64k")
    gen("sample.wav", "-codec:a", "pcm_s16le")
    gen("sample.aiff", "-codec:a", "pcm_s16be")
    gen("sample.wv", "-codec:a", "wavpack")

    if not (out / "sample.m4b").exists():
        shutil.copyfile(out / "sample.m4a", out / "sample.m4b")

    def genv(name: str, *args: str) -> None:
        target = out / name
        if target.exists():
            return
        if not ffmpeg:
            raise RuntimeError(f"ffmpeg not found in PATH (needed for {name})")
        run_ffmpeg(
            ffmpeg,
            [
                "-f", "lavfi", "-i", "testsrc=size=128x96:duration=1:rate=10",
                "-i", str(src), "-t", "1",
                "-codec:v", "libx264", "-preset", "ultrafast",
                "-codec:a", "aac", "-b:a", "48k",
                *args, str(target),
            ],
        )

    genv("sample.mp4")
    genv("sample.mkv")
    genv("sample.m4v")

    meta = out / "chapters.ffmeta"
    if not meta.exists():
        meta.write_text(
            ";FFMETADATA1\n"
            "[CHAPTER]\nTIMEBASE=1/1000\nSTART=0\nEND=1000\ntitle=Intro\n"
            "[CHAPTER]\nTIMEBASE=1/1000\nSTART=1000\nEND=2000\ntitle=Kapitel Zwei\n",
            encoding="utf-8",
            newline="\n",
        )

    def genc(name: str, *args: str) -> None:
        target = out / name
        if target.exists():
            return
        if not ffmpeg:
            raise RuntimeError(f"ffmpeg not found in PATH (needed for {name})")
        run_ffmpeg(ffmpeg, ["-i", str(src), "-i", str(meta), "-map_metadata", "1", *args, str(target)])

    genc("chapters.mp3", "-codec:a", "libmp3lame", "-b:a", "64k")
    genc("chapters.m4b", "-codec:a", "aac", "-b:a", "64k", "-f", "mp4")
    genc("chapters.mkv", "-codec:a", "aac", "-b:a", "64k")

    gen("sample.mp2", "-codec:a", "mp2", "-b:a", "64k")
    gen("sample.aifc", "-codec:a", "pcm_s16le", "-f", "aiff")
    gen("sample.au", "-codec:a", "pcm_mulaw", "-f", "au")
    gen("sample.mka", "-codec:a", "libopus", "-b:a", "48k", "-f", "matroska")
    gen("sample.3gp", "-codec:a", "aac", "-b:a", "48k", "-f", "3gp")
    gen("sample.3g2", "-codec:a", "aac", "-b:a", "48k", "-f", "3g2")

    if not (out / "sample.ogv").exists():
        if not ffmpeg:
            raise RuntimeError("ffmpeg not found in PATH (needed for sample.ogv)")
        run_ffmpeg(
            ffmpeg,
            [
                "-f", "lavfi", "-i", "testsrc=size=128x96:duration=1:rate=10",
                "-i", str(src), "-t", "1",
                "-codec:v", "libvpx", "-ac", "2", "-codec:a", "vorbis", "-strict", "experimental",
                "-f", "ogg", str(out / "sample.ogv"),
            ],
        )

    write_tracker_fixtures(out)

    image_specs = [
        ("cover.jpg", "color=red:size=64x64:duration=0.04", []),
        ("cover.png", "color=blue:size=64x64:duration=0.04", []),
        ("cover-large.jpg", "color=orange:size=1200x800:duration=0.04", []),
        ("cover-alpha.png", "color=blue@0.5:size=64x64:duration=0.04,format=rgba", ["-pix_fmt", "rgba"]),
        ("cover.tif", "color=green:size=8x8:duration=0.04", []),
        ("cover.bmp", "color=green:size=8x8:duration=0.04", []),
    ]
    for name, filter_spec, extra in image_specs:
        target = out / name
        if not target.exists():
            if not ffmpeg:
                raise RuntimeError(f"ffmpeg not found in PATH (needed for {name})")
            run_ffmpeg(ffmpeg, ["-f", "lavfi", "-i", filter_spec, "-frames:v", "1", *extra, str(target)])

    write_document_and_ebook_fixtures(out)

    ebook_convert = shutil.which("ebook-convert")
    if not ebook_convert:
        for candidate in (
            Path(r"C:\Program Files\Calibre2\ebook-convert.exe"),
            Path(r"C:\Program Files (x86)\Calibre2\ebook-convert.exe"),
            Path("/Applications/calibre.app/Contents/MacOS/ebook-convert"),
        ):
            if candidate.exists():
                ebook_convert = str(candidate)
                break
    if not (out / "book.azw3").exists() and ebook_convert:
        subprocess.run(
            [ebook_convert, str(out / "book2.epub"), str(out / "book.azw3")],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            check=False,
        )

    print(out)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
