#!/usr/bin/env python3
"""Erzeugt neutrale Inspektor-Fixtures ohne externe Vorlagen."""

import argparse
import base64
import hashlib
import io
import json
from pathlib import Path
import struct
import tarfile
import zipfile
import zlib


WRITE_PRO = """\ufeff<!DOCTYPE html>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:wp="http://www.4D.com">
<head><title>Formularprobe</title>
<meta name="author" content="Testperson"/>
<meta name="subject" content="Synthetische Prüfung"/>
<meta name="datetimeCreation" content="2026-01-02T03:04:05Z"/>
<style>
html { -d4-version: 2.20; }
div.section0 { -d4-page-width: 595pt; -d4-page-height: 842pt; -d4-page-margin: 40pt; }
div.section1First { -d4-page-margin: 50pt; }
div.section1FirstHeader { margin: 10pt; height: 20pt; }
table.rows { -d4-ref: "Rows()"; }
</style></head>
<body>
<div class="section1FirstHeader"><p style="-d4-ref: 'Heading()'">Kopf</p></div>
<div class="section1"><p style="font-family: serif">Prüfungstext</p>
<table id="row-table" class="rows"><tr><td style="-d4-ref: 'Row.value'">Wert</td></tr></table>
<img src="assets/sample.png" alt="Farbprobe"/>
</div></body></html>
"""

PAGE_PREVIEW = """<!DOCTYPE html>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:wp="http://www.4D.com">
<head><title>Seitenprobe</title>
<style>
html { -d4-version: 2.20; }
div.section1 { -d4-page-width: 595pt; -d4-page-height: 842pt; -d4-page-margin: 48pt; }
</style></head>
<body>
<div class="section1FirstHeader"><p>Probekopf</p></div>
<div class="section1">
<h1>Vorschauprobe</h1>
<p>&lt;mark&gt;Nur Text&lt;/mark&gt; · <a href="https://example.invalid/probe">Verweis</a></p>
<table><tr><td>Erste Spalte</td><td>Zweite Spalte</td></tr></table>
<script>document.body.dataset.documentScript = "ausgeführt";</script>
<img src="https://example.invalid/bild.png" alt="Farbprobe"/>
<iframe src="file:///not-an-inspector-resource"></iframe>
<p style="page-break-before: always">Zweites Blatt</p>
</div></body></html>
"""


def raster(width=8, height=8):
    def chunk(tag, data):
        return struct.pack('>I', len(data)) + tag + data + struct.pack('>I', zlib.crc32(tag + data))
    scanline = b'\x00' + bytes([14, 70, 180]) * width
    return (b'\x89PNG\r\n\x1a\n'
            + chunk(b'IHDR', struct.pack('>IIBBBBB', width, height, 8, 2, 0, 0, 0))
            + chunk(b'IDAT', zlib.compress(scanline * height))
            + chunk(b'IEND', b''))


def write_pro(document=WRITE_PRO, *, attachments=True):
    stream = io.BytesIO()
    with zipfile.ZipFile(stream, 'w', compression=zipfile.ZIP_DEFLATED) as archive:
        archive.writestr('form.html', document)
        if attachments:
            archive.writestr('assets/sample.png', raster())
            archive.writestr('assets/vector.svg',
                             '<svg xmlns="http://www.w3.org/2000/svg" width="10" height="12"/>')
    return stream.getvalue()


def epub():
    stream = io.BytesIO()
    with zipfile.ZipFile(stream, 'w') as archive:
        archive.writestr('mimetype', 'application/epub+zip')
        archive.writestr('META-INF/container.xml', """<?xml version="1.0"?>
<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container" version="1.0">
<rootfiles><rootfile full-path="Book/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
</container>""")
        archive.writestr('Book/content.opf', """<?xml version="1.0"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="book-id">
<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
<dc:identifier id="book-id">urn:example:synthetic-test-book</dc:identifier>
<dc:title>Abschnittsprobe</dc:title><dc:creator>Testperson</dc:creator>
<dc:language>de</dc:language><dc:description>Synthetisches Testbuch</dc:description>
</metadata>
<manifest><item id="cover" href="cover.png" media-type="image/png" properties="cover-image"/>
<item id="chapter" href="chapter.xhtml" media-type="application/xhtml+xml"/></manifest>
<spine><itemref idref="chapter"/></spine></package>""")
        archive.writestr('Book/chapter.xhtml', '<html xmlns="http://www.w3.org/1999/xhtml">'
                         '<head><title>Probe</title></head><body><p>Beispieltext.</p></body></html>')
        archive.writestr('Book/cover.png', raster())
    return stream.getvalue()


def ww_members():
    def json_bytes(value):
        return json.dumps(value, ensure_ascii=False).encode('utf-8')

    manifest = {
        'schema_version': '1.0', 'builder_version': '0.1.0', 'kind': 'audiobook_epub_alignment',
        'created_at': '2026-01-02T03:04:05Z', 'has_parallel_texts': True,
        'audio': {'logical_path': 'Synthetisch/ton.m4b', 'rel_path': 'ton.m4b',
                  'title_guess': 'Tonprobe', 'language_hint': 'de', 'media_kind': 'audiobook',
                  'duration_seconds': 30.0},
        'chapters': [{'title': 'Auftakt', 'start_time': 0.0, 'end_time': 15.0},
                     {'title': 'Schluss', 'start_time': 15.0, 'end_time': 30.0}],
        'candidates': [{'candidate_index': 0, 'title': 'Abschnittsprobe', 'creator': 'Testperson',
                        'language': 'de', 'original_title': 'Section sample',
                        'path': 'buch.epub', 'rel_path': 'buch.epub', 'score': 0.91, 'block_count': 145}],
        'anchors': [{'audio_time': 0.5, 'candidate_index': 0, 'block_index': 0.0}],
        'backmatter': {'verdict': 'nachspann', 'start_time': 28.0, 'candidate_index': 0,
                       'sample_count': 3, 'max_score': 0.12},
        'text_uncertainty_regions': [{'audio_start': 20.0, 'audio_end': 23.0, 'candidate_index': 0,
                                      'reason': 'Synthetische Prüfung', 'sample_count': 2, 'max_score': 0.23}],
    }
    summary = {
        'title': 'Abschnittsprobe', 'author': 'Testperson', 'language': 'de', 'candidate_index': 0,
        'teaser': 'Einordnung', 'kurz': 'Kurzfassung', 'synopsis': 'Inhalt bis zum Ende',
        'chapters': [{'n': 1, 'title': 'Auftakt', 'summary': 'Zusammenfassung des Auftakts'}],
        'translations': {'en': {'teaser': 'Example teaser', 'kurz': 'Example summary'}},
    }
    blocks = [{'block_index': n, 'candidate_index': 0, 'text': f'Probe {n:03}',
               'chapter_id': '01'} for n in range(145)]
    anchors = [{'audio_time': 0.5, 'candidate_index': 0, 'block_index': 0.0}]
    return {
        'manifest.json': json_bytes(manifest),
        'text_blocks.jsonl': b'\n'.join(map(json_bytes, blocks)) + b'\n',
        'anchors.jsonl': json_bytes(anchors[0]) + b'\n',
        'parallel_texts.jsonl': json_bytes({'block_index': 0, 'text': 'Translation'}) + b'\n',
        'word_alignments.jsonl': json_bytes({'block_index': 0, 'text': 'Probe'}) + b'\n',
        'summary.json': json_bytes(summary),
        'summary.md': b'# Zusammenfassung\n\nSynthetischer Markdown-Text.\n',
        'epub_0.epub': epub(),
        'summary_audio/intro.m4a': b'synthetic placeholder',
    }


def ww_archive(members, *, xz=False):
    stream = io.BytesIO()
    if xz:
        with tarfile.open(fileobj=stream, mode='w:xz') as archive:
            for name, payload in members.items():
                entry = tarfile.TarInfo(name)
                entry.size = len(payload)
                archive.addfile(entry, io.BytesIO(payload))
    else:
        with zipfile.ZipFile(stream, 'w', compression=zipfile.ZIP_DEFLATED) as archive:
            for name, payload in members.items():
                archive.writestr(name, payload)
    return stream.getvalue()


def bam_document(version=1):
    archive = write_pro()
    margins = {'top': 40, 'right': 42, 'bottom': 44, 'left': 46}
    reference = {
        'id': 'ref-ernte', 'source': 'Probe.Wert', 'mode': 'value',
        'provenance': 'Referenzherkunft', 'valueType': 'text',
    }
    value = {
        'referenceID': reference['id'], 'value': 'Violette Probe',
        'provenance': 'Wert aus Testquelle',
    }
    image = base64.b64encode(raster()).decode('ascii')
    document = {
        'fixtureID': 'synthetischer-brief',
        'sourceSHA256': hashlib.sha256(archive).hexdigest(),
        'originalArchive': base64.b64encode(archive).decode('ascii'),
        'archiveMembers': [
            {'path': 'assets/archived.png', 'data': image},
        ],
        'anchoredImages': [{'id': 'probe', 'assetPath': 'assets/anchored.png', 'data': image,
                            'layout': 'page', 'frame': {'x': 12, 'y': 16, 'width': 8, 'height': 8}, 'fit': 'contain'}],
        'referenceImages': {'ref-bild': {'assetPath': 'assets/reference.png', 'data': image,
                                         'width': 8, 'height': 8, 'alt': 'Synthetische Farbprobe'}},
        'templateState': {'origin': {'templateKey': 'synthetische-vorlage', 'name': 'Briefvorlage', 'revision': 1},
                          'template': [{'fixtureID': 'ungefüllte-vorlage'}],
                          'baseline': [{'fixtureID': 'vergleichsstand'}], 'appliedAt': '2026-01-02T03:04:05Z'},
        'runs': [
            {'text': 'Synthetischer Brief für die Dokumentprüfung. ', 'paragraphID': 'p1', 'tabStops': []},
            {'text': value['value'], 'paragraphID': 'p1', 'tabStops': [], 'reference': reference},
        ],
        'paragraphs': [{'id': 'p1', 'tabStops': []}],
        'references': [reference],
        'losses': [{'path': 'body/table/row1', 'feature': 'tableLayout', 'reason': 'Synthetischer Layoutverlust'}],
        'expectedPDF': {
            'width': 595, 'height': 842, 'pageCount': 1, 'carrierBasis': 'unitTest',
            'carriers': [], 'forbiddenText': [], 'positionValidationAvailable': False,
        },
        'margins': margins,
        'firstPageMargins': {**margins, 'top': 50},
        'firstPageIsRight': True,
        'pageBands': [{
            'kind': 'firstHeader', 'margin': {**margins, 'top': 16},
            'runs': [{'text': 'Synthetischer Kopf', 'tabStops': []}],
        }],
        'pageBandsAutoFit': True,
        'tables': [{'id': 'table-probe', 'margin': margins, 'rows': []}],
        'futureLayout': {'kind': 'Rasterbogen'},
    }
    # Der native Export sortiert die Schlüssel und schreibt keine Formatierung.
    return json.dumps({'format': 'BAM-Dokument', 'version': version, 'document': document,
                       'values': [value], 'futureEnvelope': 'Zusatz im Dateikopf'},
                      ensure_ascii=False, sort_keys=True, separators=(',', ':')).encode('utf-8')


def generate(directory):
    directory.mkdir(parents=True, exist_ok=True)
    if not (directory / 'writepro.4wp').is_file():
        (directory / 'writepro.4wp').write_bytes(write_pro())
    fixtures = {
        'page-preview.4wp': lambda: write_pro(PAGE_PREVIEW, attachments=False),
        'page-preview.xhtml': lambda: PAGE_PREVIEW.encode('utf-8'),
        'book-inspector.epub': epub,
        'office.bamdoc': bam_document,
        'office-future.bamdoc': lambda: bam_document(version=99),
        'office-malformed.bamdoc': lambda: bam_document()[:-1],
        'companion-zip.wwwoerter': lambda: ww_archive(ww_members()),
        'companion-xz.wwwoerter': lambda: ww_archive(ww_members(), xz=True),
        'companion-unsafe.wwwoerter': lambda: ww_archive(ww_members() | {'../outside.txt': b'probe'}, xz=True),
    }
    for name, contents in fixtures.items():
        path = directory / name
        if not path.is_file():
            path.write_bytes(contents())


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('directory', type=Path)
    generate(parser.parse_args().directory)
