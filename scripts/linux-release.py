#!/usr/bin/env python3
"""Geprüfte Linux-Artefakte signieren und einen statischen Updatefeed erzeugen."""
import hashlib
import json
import os
import runpy
from pathlib import Path
import subprocess
import tempfile
from datetime import datetime, timezone

root = Path(__file__).resolve().parent.parent
version = (root / 'VERSION').read_text().strip()
output = root / 'dist/linux'
archive = output / f'TagExplosion-{version}-x86_64.AppImage'
if not os.environ.get('TAURI_SIGNING_PRIVATE_KEY') and not os.environ.get('TAURI_SIGNING_PRIVATE_KEY_PATH'):
    raise SystemExit('Linux-Release benötigt den eigenen TAURI_SIGNING_PRIVATE_KEY oder dessen Dateipfad; kein Zugriff auf fremde Projektschlüssel')
if not archive.is_file():
    raise SystemExit('Das geprüfte Linux-AppImage fehlt')
manifest = json.loads((output / 'package-manifest.json').read_text())
installer = runpy.run_path(str(root / 'Linux/install.py'))
app_key = json.loads((root / 'Linux/tauri.conf.json').read_text())['plugins']['updater']['pubkey']
if installer['PUBLIC_KEY'] != app_key:
    raise SystemExit('Installationsprogramm und Updater verwenden verschiedene Signierschlüssel')

def sha256(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def sign(path):
    subprocess.run(
        ['npm', 'exec', '--cache', str(root / '.build/npm-cache'), '--yes', '--package',
         '@tauri-apps/cli@2.11.4', '--', 'tauri', 'signer', 'sign', str(path)],
        check=True, stdin=subprocess.DEVNULL,
    )
    proof = Path(str(path) + '.sig')
    installer['verify'](path, proof)
    return proof.read_text().strip()


digest = sha256(archive)
if manifest.get('version') != version or manifest.get('appimageSHA256') != digest:
    raise SystemExit('Paket und Prüfmanifest stimmen nicht überein')
size = archive.stat().st_size
if not 0 < size <= 512 * 1024 * 1024:
    raise SystemExit('Linux-AppImage überschreitet die Updategrenze')
signature = sign(archive)
if archive.stat().st_size != size or sha256(archive) != digest:
    raise SystemExit('Linux-AppImage hat sich während der Signierung geändert')
url = f'https://github.com/DanielMuellerIR/tag_explosion/releases/download/v{version}/{archive.name}'
notes = 'Tag Explosion ' + version
legacy = {'version': version, 'pub_date': datetime.now(timezone.utc).isoformat().replace('+00:00', 'Z'),
          'notes': notes, 'platforms': {'linux-x86_64-appimage': {'signature': signature, 'url': url}}}
data = {'schema': 1, 'product': 'tag-explosion', 'arch': 'x86_64', 'package': 'appimage',
        'version': version, 'notes': notes, 'url': url, 'size': size, 'sha256': digest,
        'signature': signature}
with tempfile.TemporaryDirectory(prefix='.linux-feed-', dir=output) as directory:
    payload = Path(directory) / 'manifest.json'
    payload.write_text(json.dumps(data, sort_keys=True) + '\n', encoding='utf-8')
    envelope = {'payload': payload.read_text(encoding='utf-8'), 'signature': sign(payload)}
    for name, value in [('linux-feed.json', envelope), ('linux-updates.json', legacy)]:
        path = Path(directory) / name
        path.write_text(json.dumps(value, indent=2) + '\n', encoding='utf-8')
        path.replace(output / name)
expected_files = [
    archive.name,
    archive.name + '.sig',
    f'TagExplosion-{version}-linux-library-sources.zip',
    f'TagExplosion-{version}-linux-validation-sources.zip',
    f'TagExplosion-{version}-linux-pdf-validation-sources.zip',
    'install.py',
    'icon.png',
    'updates.pub',
    'package-manifest.json',
    'linux-feed.json',
    'linux-updates.json',
]
checksums = []
for name in sorted(expected_files):
    path = output / name
    if not path.is_file():
        raise SystemExit('Erwartete Linux-Release-Datei fehlt: ' + name)
    checksums.append(sha256(path) + '  ' + name)
(output / 'SHA256SUMS').write_text('\n'.join(checksums) + '\n')
print('RELEASE OK:', output)
