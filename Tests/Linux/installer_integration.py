#!/usr/bin/env python3
"""Den veröffentlichten Installer gegen echte signierte AppImage-Bytes prüfen."""
import argparse
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('appimage', type=Path)
parser.add_argument('--signature', type=Path)
args = parser.parse_args()
root = Path(__file__).resolve().parents[2]
image = args.appimage.resolve()
signature = (args.signature or Path(str(image) + '.sig')).resolve()
with tempfile.TemporaryDirectory(prefix='tagx-installer-') as temporary:
    work = Path(temporary)
    fake_home = work / 'home'
    fake_home.mkdir()
    destination = work / 'installation with spaces'
    data = work / 'data'
    environment = dict(
        os.environ,
        HOME=str(fake_home),
        XDG_DATA_HOME=str(data),
        XDG_CONFIG_HOME=str(fake_home / '.config'),
    )
    def install(source=image, target=destination, success=True, extra_args=()):
        result = subprocess.run(['python3', str(root / 'Linux/install.py'), str(source), '--signature', str(signature), '--destination', str(target), *extra_args], env=environment, capture_output=True, text=True)
        assert (result.returncode == 0) == success, result.stdout + result.stderr
        return result
    install()
    current = destination / 'TagExplosion.AppImage'
    expected = hashlib.sha256(image.read_bytes()).digest()
    assert hashlib.sha256(current.read_bytes()).digest() == expected and os.access(current, os.X_OK)
    cli_link = fake_home / '.local/bin/tagx'
    assert cli_link.is_symlink() and os.readlink(cli_link) == str(current)
    desktop = data / 'applications/io.github.danielmuellerir.tagexplosion.desktop'
    assert 'Exec="' + str(current) + '" %F' in desktop.read_text()
    assert (data / 'icons/hicolor/512x512/apps/tag-explosion.png').is_file()
    if shutil.which('desktop-file-validate'):
        subprocess.run(['desktop-file-validate', str(desktop)], check=True)
    install()
    assert hashlib.sha256((destination / 'TagExplosion.previous.AppImage').read_bytes()).digest() == expected
    assert cli_link.is_symlink() and os.readlink(cli_link) == str(current)
    # Fremde tagx-Datei darf bei erneuter Installation nie überschrieben werden.
    cli_link.unlink()
    cli_link.write_text('foreign-cli')
    conflict_run = install()
    assert cli_link.read_text() == 'foreign-cli' and not cli_link.is_symlink()
    assert 'unverändert' in conflict_run.stderr
    # --no-cli legt keinen neuen Link an und speichert die Entscheidung persistent.
    cli_link.unlink()
    install(extra_args=('--no-cli',))
    assert not cli_link.exists() and not cli_link.is_symlink()
    cli_state = fake_home / '.config/tag-explosion/cli-link.json'
    assert cli_state.is_file() and '"disabled"' in cli_state.read_text()
    corrupt = work / 'corrupt.AppImage'; shutil.copy2(image, corrupt)
    with corrupt.open('r+b') as stream:
        stream.seek(4096); value = stream.read(1); stream.seek(4096); stream.write(bytes([value[0] ^ 1]))
    install(corrupt, success=False)
    assert hashlib.sha256(current.read_bytes()).digest() == expected
    guarded = work / 'guarded'; guarded.mkdir()
    protected = work / 'user-data'; protected.write_text('protected')
    (guarded / 'TagExplosion.AppImage').symlink_to(protected)
    install(target=guarded, success=False)
    assert protected.read_text() == 'protected' and (guarded / 'TagExplosion.AppImage').is_symlink()
    print('INSTALL: Signatur, CLI-Link, Fremdkonflikt, --no-cli, Desktop-Eintrag, erneute Installation, vorige Version, beschädigter Download und Dateiverweise bestanden.')
