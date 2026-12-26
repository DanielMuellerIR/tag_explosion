#!/usr/bin/env python3
"""Reale IPC-, Konflikt- und Schreibwege ohne Browser prüfen."""
import argparse
import json
import os
from pathlib import Path
import select
import selectors
import shutil
import signal
import subprocess
import tempfile
import time
import sys

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--engine', type=Path, default=Path('.build/debug/tagx-engine'))
args = parser.parse_args()
with tempfile.TemporaryDirectory(prefix='tagx-ipc-') as temporary:
    work = Path(temporary)
    environment = dict(os.environ, HOME=str(work), XDG_DATA_HOME=str(work / 'data'), XDG_CONFIG_HOME=str(work / 'config'))
    tools = work / 'tools'; tools.mkdir()
    marker = work / 'mediainfo-started'
    block_info = work / 'block-mediainfo'
    fake = tools / 'mediainfo'
    fake.write_text(
        f'#!{sys.executable}\n'
        'from pathlib import Path\nimport json\nimport os\nimport signal\nimport sys\nimport time\n'
        f'block = Path({str(block_info)!r})\n'
        f'real = {shutil.which("mediainfo")!r}\n'
        'try:\n    block.unlink()\n'
        'except FileNotFoundError:\n'
        '    if real: os.execv(real, [real, *sys.argv[1:]])\n'
        '    sys.exit(127)\n'
        'stdin = os.fstat(0)\nnull = os.stat(os.devnull)\n'
        'isolated = (stdin.st_dev, stdin.st_ino) == (null.st_dev, null.st_ino)\n'
        'signal.signal(signal.SIGTERM, signal.SIG_IGN)\n'
        'child = os.fork()\n'
        'if child == 0:\n'
        '    os.close(1)\n    os.close(2)\n    time.sleep(60)\n    os._exit(0)\n'
        f'marker = Path({str(marker)!r})\n'
        'staging = marker.with_suffix(".tmp")\n'
        'staging.write_text(json.dumps({"stdin": isolated and not os.read(0, 1),\n'
        '                               "tool": os.getpid(), "child": child}))\n'
        'staging.rename(marker)\n'
        'time.sleep(60)\n'
    )
    fake.chmod(0o755)
    environment['PATH'] = str(tools) + os.pathsep + os.environ.get('PATH', '')
    engine = subprocess.Popen([str(args.engine.resolve())], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, env=environment, bufsize=0)
    selector = selectors.DefaultSelector()
    selector.register(engine.stdout, selectors.EVENT_READ)
    sequence = 0
    responses = {}
    tool_fds = []
    def call(method, params=None, session='main', error=None):
        global sequence
        sequence += 1
        engine.stdin.write(json.dumps({'id': sequence, 'session': session, 'method': method, 'params': params or {}}).encode() + b'\n')
        engine.stdin.flush()
        while sequence not in responses:
            assert selector.select(30), 'Engine antwortet nicht: ' + method
            incoming = json.loads(engine.stdout.readline())
            responses[incoming['id']] = incoming
        response = responses.pop(sequence)
        if error:
            assert response['error']['code'] == error, response
            return
        assert not response.get('error'), response
        return response.get('result')

    def start_info(session, path):
        global sequence
        marker.unlink(missing_ok=True)
        block_info.touch()
        sequence += 1
        engine.stdin.write(json.dumps({
            'id': sequence, 'session': session, 'method': 'info', 'params': {'path': str(path)},
        }).encode() + b'\n')
        engine.stdin.flush()
        deadline = time.monotonic() + 10
        while not marker.exists() and time.monotonic() < deadline:
            time.sleep(.02)
        assert marker.exists(), 'MediaInfo-Auftrag wurde nicht gestartet'
        started = json.loads(marker.read_text())
        assert started['stdin'], 'Werkzeug hat keinen getrennten stdin'
        fds = []
        for key in ('tool', 'child'):
            descriptor = os.pidfd_open(started[key])
            tool_fds.append(descriptor)
            fds.append(descriptor)
        return sequence, *fds

    def info_cancelled(request_id):
        while request_id not in responses:
            assert selector.select(5), 'MediaInfo-Abbruch blieb hängen'
            incoming = json.loads(engine.stdout.readline())
            responses[incoming['id']] = incoming
        assert responses.pop(request_id)['result']['cancelled'] is True

    def assert_tool_exited(tool_fd, child_fd):
        assert select.select([tool_fd], [], [], 0)[0], 'MediaInfo läuft nach der Abschlussantwort noch'
        # Der Worker wartet auf den Prozessleiter. Der Nachkomme kann erst
        # beim nächsten Scheduling auf den Gruppenabbruch reagieren.
        assert select.select([child_fd], [], [], 2)[0], 'Nachkomme überlebte den Gruppenabbruch'

    try:
        requested_language = {'LANGUAGE', 'LC_ALL', 'LC_MESSAGES', 'LANG', 'TAGX_DESKTOP_LANGUAGE'}
        locale_base = {key: value for key, value in environment.items() if key not in requested_language}
        invalid = b'{"id":1,"session":"locale","method":"unknown","params":{}}\n'
        for locale, expected in [
            ({'LC_MESSAGES': 'de_DE.UTF-8', 'LANG': 'en_US.UTF-8'}, 'Der Vorgang ist unbekannt.'),
            ({'LANGUAGE': 'fr:en:de', 'LC_MESSAGES': 'de_DE.UTF-8'}, 'Unknown desktop operation.'),
        ]:
            probe = subprocess.run([str(args.engine.resolve())], input=invalid, env=locale_base | locale,
                                   capture_output=True, check=True, timeout=10)
            failure = json.loads(probe.stdout)['error']
            assert failure == {'code': 'unknown_method', 'message': expected}, failure
        # EOF direkt nach dem Speichern erzwingt einen Worker-Neustart, bevor
        # Foundation Änderungen im Hintergrund auf die Platte schreiben könnte.
        path_key = 'mediaInfoExecutablePath'
        bool_key = 'writeID3v23'
        prefs_environment = environment | {'XDG_CONFIG_HOME': str(work / 'restart-config')}
        for values, expected in [
            ({bool_key: True}, {path_key: '', bool_key: True}),
            (None, {path_key: '', bool_key: True}),
            ({path_key: str(fake), bool_key: False}, {path_key: str(fake), bool_key: False}),
            (None, {path_key: str(fake), bool_key: False}),
            ({path_key: ''}, {path_key: '', bool_key: False}),
            (None, {path_key: '', bool_key: False}),
        ]:
            request = {'id': 1, 'session': 'settings', 'method': 'preferences',
                       'params': {} if values is None else {'values': values}}
            probe = subprocess.run([str(args.engine.resolve())], input=json.dumps(request) + '\n',
                                   env=prefs_environment, text=True, capture_output=True, check=True, timeout=10)
            response = json.loads(probe.stdout)
            for key, expected_value in expected.items():
                assert response.get('result', {}).get(key) == expected_value, (key, response)
        assert call('hello')['protocolVersion'] == 1
        assert call('state')['total'] == 0
        disguised = work / 'Sidecar.epub'
        sidecar_bytes = b'<movie><title>Probe</title></movie>'
        disguised.write_bytes(sidecar_bytes)
        placeholder = work / 'Offline.nfo.nextcloud'
        placeholder.write_bytes(sidecar_bytes)
        detected = call('open', {'paths': [str(disguised), str(placeholder)]}, session='detection')
        assert detected['total'] == 1 and 'Offline.nfo.nextcloud' in detected['alert'], detected
        entry = call('entry', {'path': str(disguised)}, session='detection')
        assert entry['kind'] == 'sidecar' and entry['fields']['title'] == 'Probe', entry
        assert entry['readOnly'] and entry['detectedFormat']['hasExtensionMismatch'], entry
        call('edit', {'path': str(disguised), 'values': {'title': 'Updated'},
                      'revision': detected['revision']}, session='detection', error='read_only')
        assert disguised.read_bytes() == sidecar_bytes
        assert call('close', session='detection')['closed']
        playlist = work / 'Paging.m3u8'
        playlist.write_text('#EXTM3U\n' + ''.join(
            f'#EXTINF:1,{"Odd" if i % 2 else "Even"} {i} {"ü" * 800}\nprobe-{i}.mp3\n'
            for i in range(150)), encoding='utf-8')
        call('open', {'paths': [str(playlist)]}, session='inspection')
        inspector = call('inspectorOpen', {'path': str(playlist)}, session='inspection')
        handle = inspector['handle']
        assert inspector['document']['formatID'] == 'm3u8', inspector
        table = next(x for x in inspector['document']['tables'] if x['id'] == 'entries')['firstPage']
        assert len(table['rows']) == 12 and table['hasMore'], table
        page = call('inspectorPage', {'handle': handle, 'tableID': 'entries', 'offset': 4,
                                      'limit': 200, 'filter': 'odd'}, session='inspection')
        assert len(page['rows']) == 64 and page['totalRows'] == 75
        assert page['rows'][0][1] == 'probe-9.mp3', page['rows'][0]
        assert len(json.dumps(page).encode()) < 1024 * 1024
        for invalid in ({'offset': 1.5}, {'limit': '10'}, {'filter': ['odd']}):
            call('inspectorPage', {'handle': handle, 'tableID': 'entries', **invalid},
                 session='inspection', error='operation_failed')
        defaults = call('inspectorPage', {'handle': handle, 'tableID': 'entries', 'limit': None},
                        session='inspection')
        assert defaults['offset'] == 0 and defaults['limit'] == 12
        call('inspectorCurrent', {'handle': handle}, error='inspector_closed')
        playlist.write_text('#EXTM3U\n#EXTINF:1,Neue Version\nneu.mp3\n', encoding='utf-8')
        assert call('inspectorCurrent', {'handle': handle}, session='inspection') is False
        call('inspectorPage', {'handle': handle, 'tableID': 'entries'},
             session='inspection', error='inspector_stale')
        call('inspectorClose', {'handle': handle}, session='inspection')
        assert call('close', session='inspection')['closed']
        fixture_generator = Path(__file__).resolve().parents[1] / 'Support/inspector_fixtures.py'
        subprocess.run([sys.executable, str(fixture_generator), str(work)], check=True)
        writepro = work / 'Inhalt.epub'
        shutil.copyfile(work / 'writepro.4wp', writepro)
        opened = call('open', {'paths': [str(writepro)]}, session='writepro')
        value = call('entry', {'path': str(writepro)}, session='writepro')
        assert value['kind'] == 'inspector' and value['readOnly'], value
        report = call('inspectorOpen', {'path': str(writepro)}, session='writepro')
        assert report['document']['formatID'] == 'fourDWritePro'
        assert report['document']['formatVersion'] == '2.20'
        assert report['hasPagePreview'] and 'pages' not in report['document']
        paper = call('inspectorPagePreview', {'handle': report['handle']}, session='writepro')
        assert paper['pages'][0]['header'] == 'Kopf', paper
        assert any(block.get('text') == 'Prüfungstext' for block in paper['pages'][0]['blocks']), paper
        child = call('inspectorChild', {'handle': report['handle'], 'memberID': 'assets/sample.png'},
                     session='writepro')
        assert child['hasPreview'] and not child['hasPagePreview'] and child['document']['formatID'] == 'png', child
        assert call('inspectorPagePreview', {'handle': child['handle']}, session='writepro') is None
        call('edit', {'path': str(writepro), 'revision': opened['revision'], 'values': {}},
             session='writepro', error='read_only')
        writepro.write_bytes(b'anderer Stand')
        call('inspectorPagePreview', {'handle': report['handle']}, session='writepro', error='inspector_stale')
        assert call('close', session='writepro')['closed']
        raw_writepro = work / 'Loses Dokument'
        shutil.copyfile(work / 'page-preview.xhtml', raw_writepro)
        original = raw_writepro.read_bytes()
        opened = call('open', {'paths': [str(raw_writepro)]}, session='writepro-raw')
        value = call('entry', {'path': str(raw_writepro)}, session='writepro-raw')
        assert value['kind'] == 'inspector' and value['readOnly'], value
        report = call('inspectorOpen', {'path': str(raw_writepro)}, session='writepro-raw')
        assert report['document']['formatID'] == 'fourDWritePro' and report['hasPagePreview']
        assert report['document']['detectionNote'] and report['document']['embeddedItems'] == []
        images = call('inspectorPage', {'handle': report['handle'], 'tableID': 'image-references'},
                      session='writepro-raw')
        assert images['rows'] == [['https://example.invalid/bild.png', 'Farbprobe']], images
        paper = call('inspectorPagePreview', {'handle': report['handle']}, session='writepro-raw')
        assert len(paper['pages']) == 2, paper
        call('edit', {'path': str(raw_writepro), 'revision': opened['revision'], 'values': {}},
             session='writepro-raw', error='read_only')
        assert raw_writepro.read_bytes() == original
        assert call('close', session='writepro-raw')['closed']
        for transport in ('zip', 'xz'):
            session = 'companion-' + transport
            companion = work / (session + '.wwwoerter')
            call('open', {'paths': [str(companion)]}, session=session)
            value = call('entry', {'path': str(companion)}, session=session)
            assert value['kind'] == 'inspector' and value['readOnly'], value
            report = call('inspectorOpen', {'path': str(companion)}, session=session)
            assert report['document']['formatID'] == 'wwwoerter'
            page = call('inspectorPage', {'handle': report['handle'], 'tableID': 'text-blocks',
                                          'offset': 74, 'limit': 3, 'filter': 'probe'}, session=session)
            assert [row[-1] for row in page['rows']] == ['Probe 074', 'Probe 075', 'Probe 076'], page
            ebook = call('inspectorChild', {'handle': report['handle'], 'memberID': 'epub_0.epub'}, session=session)
            assert ebook['document']['formatID'] == 'epub'
            assert ebook['displayName'] == 'epub_0.epub'
            cover = call('inspectorChild', {'handle': ebook['handle'], 'memberID': 'cover'}, session=session)
            assert cover['hasPreview'] and cover['displayName'] == 'cover.png'
            assert call('close', session=session)['closed']
        office = work / 'Schreibgeschütztes Dokument'
        shutil.copyfile(work / 'office.bamdoc', office)
        opened = call('open', {'paths': [str(office)]}, session='bamdoc')
        entry = call('entry', {'path': str(office)}, session='bamdoc')
        assert entry['kind'] == 'inspector' and entry['readOnly'], entry
        report = call('inspectorOpen', {'path': str(office)}, session='bamdoc')
        assert report['document']['formatID'] == 'bamdoc' and report['hasPagePreview']
        paper = call('inspectorPagePreview', {'handle': report['handle']}, session='bamdoc')
        assert paper['pages'][0]['header'] == 'Synthetischer Kopf', paper
        assert 'Violette Probe' in paper['pages'][0]['blocks'][0]['text'], paper
        archive = call('inspectorChild', {'handle': report['handle'], 'memberID': 'originalArchive'}, session='bamdoc')
        assert archive['document']['formatID'] == 'fourDWritePro'
        image = call('inspectorChild', {'handle': archive['handle'], 'memberID': 'assets/sample.png'}, session='bamdoc')
        assert image['hasPreview'] and image['document']['formatID'] == 'png'
        call('edit', {'path': str(office), 'revision': opened['revision'], 'values': {}},
             session='bamdoc', error='read_only')
        assert call('close', session='bamdoc')['closed']
        known_flac = work / 'Inhaltsprobe.docx'
        subprocess.run(['ffmpeg', '-loglevel', 'error', '-f', 'lavfi', '-i', 'sine=duration=1',
                        '-metadata', 'title=Kontrollton', '-c:a', 'flac', '-f', 'flac', str(known_flac)], check=True)
        originally = known_flac.read_bytes()
        opened = call('open', {'paths': [str(known_flac)]}, session='content')
        entry = call('entry', {'path': str(known_flac)}, session='content')
        assert entry['kind'] == 'audio' and entry['readOnly'], entry
        assert any(p['key'] == 'TITLE' and p['value'] == 'Kontrollton' for p in entry['properties']), entry
        report = call('inspectorOpen', {'path': str(known_flac)}, session='content')
        assert report['document']['formatID'] == 'flac'
        call('edit', {'path': str(known_flac), 'revision': opened['revision'], 'values': {}},
             session='content', error='read_only')
        assert known_flac.read_bytes() == originally
        assert call('close', session='content')['closed']
        media = work / 'Signal.mp3'
        subprocess.run(['ffmpeg', '-loglevel', 'error', '-f', 'lavfi', '-i', 'sine=duration=1', '-metadata', 'title=Original', str(media)], check=True)
        state = call('open', {'paths': [str(media)]})
        assert state['total'] == 1, state
        values = call('entry', {'path': str(media)})
        values['properties'] = [{'key': 'TITLE', 'value': 'Geändert'}, {'key': 'ARTIST', 'value': 'Überprüfung'}]
        call('edit', {'path': str(media), 'values': values, 'revision': -1}, error='revision_changed')
        state = call('edit', {'path': str(media), 'values': values, 'revision': state['revision']})
        assert state['dirty']
        other = call('open', {'paths': [str(media)]}, session='other')
        assert not other['dirty']
        state = call('saveAll', {'revision': state['revision']})
        assert not state['dirty'] and not state.get('alert'), state
        tags = json.loads(subprocess.check_output(['ffprobe', '-v', 'error', '-show_entries', 'format_tags', '-of', 'json', str(media)]))['format']['tags']
        assert tags['title'] == 'Geändert' and tags['artist'] == 'Überprüfung', tags
        # Das zweite Fenster hat noch die alte Dateifassung. Kein stiller Verlust.
        old = call('entry', {'path': str(media)}, session='other')
        old['properties'] = [{'key': 'TITLE', 'value': 'Stale'}]
        other = call('edit', {'path': str(media), 'values': old, 'revision': other['revision']}, session='other')
        other = call('saveAll', {'revision': other['revision']}, session='other')
        assert other.get('staleWrite'), other
        call('resolve', {'overwrite': False}, session='other')
        assert any(item['key'] == 'TITLE' and item['value'] == 'Geändert' for item in call('entry', {'path': str(media)})['properties'])
        close = call('close', session='other')
        assert not close['closed'] and close['state'].get('conflict'), close
        call('resolve', {'dirty': 'cancel'}, session='other')
        assert call('state', session='other')['dirty']
        # Offene ungespeicherte Entwürfe blockieren Updates zuverlässig.
        assert call('prepareUpdate') is False
        assert call('beginUpdate') is False
        close = call('close', session='other')
        assert not close['closed'] and close['state'].get('conflict'), close
        call('resolve', {'dirty': 'discard'}, session='other')
        assert call('prepareUpdate') is True
        assert call('beginUpdate') is True
        call('edit', {'path': str(media), 'values': values, 'revision': state['revision']}, error='busy')
        call('endUpdate')
        second = work / '02 - Zweiter Titel.mp3'
        shutil.copyfile(media, second)
        state = call('open', {'paths': [str(second)]})
        state = call('select', {'paths': [str(media), str(second)]})
        schema = call('batchInfo')
        assert schema['common']['TITLE'] == ['Geändert'], schema
        state = call('batchEdit', {'changes': {'ARTIST': ['Gemeinsamer Interpret']}, 'revision': state['revision']})
        state = call('batchNumber', {'revision': state['revision']})
        cover = Path(__file__).resolve().parents[1] / 'TagExplosionCoreTests/Fixtures/generated/cover.png'
        if cover.is_file():
            state = call('batchCover', {'action': 'set', 'source': str(cover), 'revision': state['revision']})
            assert call('batchCoverPreview')
        pipe = work / 'cover.fifo'
        os.mkfifo(pipe)
        call('batchCover', {'action': 'set', 'source': str(pipe), 'revision': state['revision']}, error='invalid_file')
        oversized = work / 'oversized.png'
        with oversized.open('wb') as file:
            file.truncate(16 * 1024 * 1024 + 1)
        call('batchCover', {'action': 'set', 'source': str(oversized), 'revision': state['revision']}, error='input_too_large')
        state = call('saveAll', {'revision': state['revision']})
        assert not state['dirty'] and not state.get('alert'), state
        for index, path in enumerate([media, second]):
            tags = json.loads(subprocess.check_output(['ffprobe', '-v', 'error', '-show_entries', 'format_tags', '-of', 'json', str(path)]))['format']['tags']
            assert tags['artist'] == 'Gemeinsamer Interpret' and tags['track'] == str(index + 1) + '/2', tags
        if shutil.which('exiftool'):
            pictures = [work / 'Bild1.png', work / 'Bild2.png']
            subprocess.run(['ffmpeg', '-loglevel', 'error', '-f', 'lavfi', '-i', 'color=s=32x32', '-frames:v', '1', '-threads', '1', str(pictures[0])], check=True)
            shutil.copyfile(pictures[0], pictures[1])
            state = call('open', {'paths': [str(p) for p in pictures]})
            state = call('select', {'paths': [str(p) for p in pictures]})
            assert 'rating' in call('batchInfo')['supportedFields']
            state = call('batchEdit', {'changes': {'rating': 3}, 'revision': state['revision']})
            state = call('saveAll', {'revision': state['revision']})
            assert not state['dirty'] and not state.get('alert'), state
            for picture in pictures:
                assert subprocess.check_output(['exiftool', '-s3', '-XMP-xmp:Rating', str(picture)], text=True).strip() == '3'
            sidecar = pictures[0].with_suffix('.xmp')
            subprocess.run(['exiftool', '-o', str(sidecar), '-XMP-dc:Title=Sidecar-Titel', str(pictures[0])], check=True, stdout=subprocess.DEVNULL)
            state = call('open', {'paths': [str(pictures[0])]}, session='image-sidecar')
            groups = call('imageMetadata', {'path': str(pictures[0])}, session='image-sidecar')
            assert any(g['name'].startswith('Sidecar · ') and any(f['value'] == 'Sidecar-Titel' for f in g['fields']) for g in groups), groups
            assert call('entry', {'path': str(pictures[0])}, session='image-sidecar')['writeDestination']
        # Das Schließen bricht den laufenden Werkzeugauftrag selbst ab und
        # wartet auf sein Ende, bevor die Sitzung freigegeben wird.
        call('open', {'paths': [str(media)]}, session='closing')
        closing_info_id, tool_fd, child_fd = start_info('closing', media)
        assert call('close', session='closing')['closed'] is True
        assert_tool_exited(tool_fd, child_fd)
        info_cancelled(closing_info_id)
        assert call('prepareUpdate') is True
        # Ein lang laufendes Werkzeug muss unabhängig von der UI-Auftragskette
        # abbrechbar bleiben und währenddessen den Paketwechsel sperren.
        info_id, tool_fd, child_fd = start_info('main', media)
        assert call('prepareUpdate') is False
        started = time.monotonic()
        call('cancel', {'operation': 'info'})
        info_cancelled(info_id)
        assert_tool_exited(tool_fd, child_fd)
        assert time.monotonic() - started < 5
        assert call('prepareUpdate') is True
        # Ungültige JSON-Zeile beendet den Worker mit definiertem Fehler, ohne
        # einen vorher akzeptierten Speichervorgang ungeprüft zu wiederholen.
        engine.stdin.write(b'{not-json}\n')
        engine.stdin.flush()
        engine.stdin.close()
        engine.wait(timeout=10)
        print('IPC: Version, Revision, getrennte Fenster, Unicode-Speichern, veraltete Datei, Schließen, Bildbewertung, Sidecar-Anzeige, Werkzeugabbruch und Updatesperre bestanden.')
    finally:
        for descriptor in tool_fds:
            try:
                signal.pidfd_send_signal(descriptor, signal.SIGKILL)
            except ProcessLookupError:
                pass
            finally:
                os.close(descriptor)
        selector.close()
        if engine.poll() is None:
            engine.terminate()
            engine.wait(timeout=5)
