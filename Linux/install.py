#!/usr/bin/env python3
"""Signiertes AppImage im Benutzerkonto mit Desktop-Eintrag installieren."""
import argparse
import base64
import errno
import hashlib
import json
import os
from pathlib import Path
import shutil
import stat
import subprocess
import sys
import tempfile

PUBLIC_KEY = 'dW50cnVzdGVkIGNvbW1lbnQ6IG1pbmlzaWduIHB1YmxpYyBrZXk6IEY2QTBDNEI5RUYyOTM2OTQKUldTVU5pbnZ1Y1NnOXI4U05nQTliSVh1cHptNzFYdWozZ2YzbElZeldGQnQzRW1vaThjYlpUSW8K'


def verify(image, signature):
    key = base64.b64decode(base64.b64decode(PUBLIC_KEY).decode().splitlines()[1], validate=True)
    lines = base64.b64decode(signature.read_text().strip(), validate=True).decode().splitlines()
    signed = base64.b64decode(lines[1], validate=True)
    global_signature = base64.b64decode(lines[3], validate=True)
    if len(key) != 42 or len(signed) != 74 or signed[:2] != b'ED' or key[2:10] != signed[2:10] or not lines[2].startswith('trusted comment: '):
        raise ValueError('Ungültige Herausgebersignatur')
    digest = hashlib.blake2b()
    with image.open('rb') as source:
        while block := source.read(1024 * 1024):
            digest.update(block)
    with tempfile.TemporaryDirectory(prefix='tagx-signature-') as temporary:
        work = Path(temporary)
        (work / 'public.der').write_bytes(bytes.fromhex('302a300506032b6570032100') + key[10:])
        for content, proof in [(digest.digest(), signed[10:]), (signed[10:] + lines[2][17:].encode(), global_signature)]:
            (work / 'content').write_bytes(content)
            (work / 'signature').write_bytes(proof)
            checked = subprocess.run(['openssl', 'pkeyutl', '-verify', '-pubin', '-keyform', 'DER', '-inkey', str(work / 'public.der'), '-rawin', '-in', str(work / 'content'), '-sigfile', str(work / 'signature')], capture_output=True)
            if checked.returncode:
                raise ValueError('Signaturprüfung fehlgeschlagen; Installation unverändert')


def own_file(path):
    if path.is_symlink() or (path.exists() and (not path.is_file() or path.stat().st_uid != os.getuid())):
        raise ValueError('Ziel ist keine eigene reguläre Datei: ' + str(path))


def atomic_copy(source, destination):
    own_file(destination)
    with tempfile.NamedTemporaryFile(prefix='.tagx-install-', dir=destination.parent, delete=False) as staged:
        path = Path(staged.name)
        try:
            with source.open('rb') as incoming:
                shutil.copyfileobj(incoming, staged)
            staged.flush()
            os.fsync(staged.fileno())
            path.chmod(0o755)
            os.replace(path, destination)
        finally:
            path.unlink(missing_ok=True)


def open_trusted_dir_chain(path, create_missing_under=None):
    """Öffnet eine Verzeichniskette ab `/` komponentenweise ohne Symlink-Verfolgung."""
    resolved_base = None
    if create_missing_under is not None:
        resolved_base = Path(os.path.realpath(create_missing_under))
    target = Path(os.path.normpath(str(path)))
    if not target.is_absolute():
        raise ValueError('Pfad muss absolut sein: ' + str(path))
    euid = os.geteuid()
    fd = os.open('/', os.O_RDONLY | os.O_DIRECTORY)
    current = Path('/')
    try:
        for part in target.parts[1:]:
            current = current / part
            can_create = (
                resolved_base is not None
                and (current == resolved_base or resolved_base in current.parents)
            )
            try:
                next_fd = os.open(part, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=fd)
            except FileNotFoundError:
                if not can_create:
                    raise
                os.mkdir(part, 0o755, dir_fd=fd)
                next_fd = os.open(part, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=fd)
            except NotADirectoryError:
                raise ValueError('Pfadkomponente ist kein Verzeichnis: ' + str(current))
            except OSError as exc:
                if exc.errno == errno.ELOOP:
                    raise ValueError('Pfadkomponente darf kein Symlink sein: ' + str(current))
                raise
            os.close(fd)
            fd = next_fd
            st = os.fstat(fd)
            if st.st_uid not in (euid, 0):
                raise ValueError('Verzeichnis gehört fremdem Benutzer: ' + str(current))
            if (st.st_mode & 0o002) and not (st.st_mode & 0o1000):
                raise ValueError('Verzeichnis ist unsicher weltbeschreibbar: ' + str(current))
        return fd
    except BaseException:
        os.close(fd)
        raise


def save_cli_link_preference(mode):
    """Speichert die CLI-Link-Entscheidung persistent für künftige GUI-Starts."""
    config_root = Path(os.environ.get('XDG_CONFIG_HOME', str(Path.home() / '.config'))).expanduser().absolute()
    config_dir = config_root / 'tag-explosion'
    dirfd = open_trusted_dir_chain(config_dir, create_missing_under=config_root.parent)
    try:
        st = os.fstat(dirfd)
        if st.st_uid != os.geteuid():
            return
        temp_name = f'.cli-link-{os.getpid()}.json'
        fd = os.open(temp_name, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600, dir_fd=dirfd)
        try:
            os.write(fd, (json.dumps({'mode': mode}) + '\n').encode('utf-8'))
            os.fsync(fd)
        finally:
            os.close(fd)
        os.replace(temp_name, 'cli-link.json', src_dir_fd=dirfd, dst_dir_fd=dirfd)
    finally:
        os.close(dirfd)


def install_cli_link(appimage_path):
    """Legt ~/.local/bin/tagx exklusiv an, ohne abweichende Einträge zu überschreiben."""
    home = Path(os.path.realpath(Path.home()))
    bin_dir = home / '.local/bin'
    dirfd = open_trusted_dir_chain(bin_dir, create_missing_under=home)
    try:
        st = os.fstat(dirfd)
        if st.st_uid != os.geteuid() or (st.st_mode & 0o022):
            raise ValueError('CLI-Zielverzeichnis hat unsichere Berechtigungen: ' + str(bin_dir))
        target = str(appimage_path)
        link_path = bin_dir / 'tagx'
        try:
            os.symlink(target, 'tagx', dir_fd=dirfd)
            return link_path, 'installed'
        except FileExistsError:
            entry_st = os.lstat('tagx', dir_fd=dirfd)
            if stat.S_ISLNK(entry_st.st_mode) and os.readlink('tagx', dir_fd=dirfd) == target:
                return link_path, 'unchanged'
            # Abweichende Dateien oder Symlinks niemals überschreiben oder entfernen.
            return link_path, 'conflict'
    finally:
        os.close(dirfd)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('appimage', type=Path)
    parser.add_argument('--signature', type=Path)
    parser.add_argument('--destination', type=Path, default=Path.home() / '.local/opt/tag-explosion')
    parser.add_argument('--no-desktop', action='store_true')
    parser.add_argument('--no-cli', action='store_true')
    args = parser.parse_args()
    image = args.appimage.resolve(strict=True)
    signature = args.signature or Path(str(image) + '.sig')
    verify(image, signature)
    with image.open('rb') as source:
        header = source.read(11)
    if header[:4] != b'\x7fELF' or header[8:11] != b'AI\x02':
        raise ValueError('Kein AppImage vom Typ 2')
    raw_dest = args.destination.expanduser().absolute()
    if raw_dest.is_symlink():
        raise ValueError('Installationsverzeichnis darf kein Dateiverweis sein')
    # Elternkette des Zielordners prüfen und sichere Benutzerrechte sicherstellen.
    dest_parent = Path(os.path.realpath(raw_dest.parent)) if raw_dest.parent.exists() else Path(os.path.realpath(Path.home()))
    dest_dir = Path(os.path.realpath(raw_dest.parent)) / raw_dest.name if raw_dest.parent.exists() else raw_dest
    dest_fd = open_trusted_dir_chain(dest_dir, create_missing_under=dest_parent)
    try:
        dest_st = os.fstat(dest_fd)
        if dest_st.st_uid != os.geteuid():
            raise ValueError('Installationsverzeichnis gehört einem anderen Benutzer')
        if dest_st.st_mode & 0o022:
            raise ValueError('Installationsverzeichnis darf nicht für Gruppe oder andere beschreibbar sein')
    finally:
        os.close(dest_fd)
    directory = dest_dir
    current = directory / 'TagExplosion.AppImage'
    own_file(current)
    previous = directory / 'TagExplosion.previous.AppImage'
    own_file(previous)
    # Erst die geprüfte neue Datei vollständig vorbereiten und die Kopie vor dem
    # atomaren Wechsel nochmals verifizieren (schließt TOCTOU-Fenster).
    with tempfile.TemporaryDirectory(prefix='.tagx-install-', dir=directory) as temporary:
        candidate = Path(temporary) / 'TagExplosion.AppImage'
        atomic_copy(image, candidate)
        verify(candidate, signature)
        if current.exists():
            atomic_copy(current, previous)
        os.replace(candidate, current)
    descriptor = os.open(directory, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        os.fsync(descriptor)
    finally:
        os.close(descriptor)
    if not args.no_desktop:
        data = Path(os.environ.get('XDG_DATA_HOME', str(Path.home() / '.local/share')))
        applications = data / 'applications'
        applications.mkdir(parents=True, exist_ok=True)
        desktop = applications / 'io.github.danielmuellerir.tagexplosion.desktop'
        own_file(desktop)
        # Desktop-Exec besitzt eigene Escape-Regeln; Prozentzeichen sind Feldcodes.
        escaped = str(current).replace('\\', '\\\\').replace('"', '\\"').replace('`', '\\`').replace('$', '\\$').replace('%', '%%')
        desktop.write_text('[Desktop Entry]\nType=Application\nName=Tag Explosion\nComment=Medien-Metadaten anzeigen und bearbeiten\nExec="' + escaped + '" %F\nIcon=tag-explosion\nTerminal=false\nCategories=Utility;\nMimeType=audio/mpeg;audio/flac;audio/ogg;audio/mp4;video/mp4;image/jpeg;image/png;application/pdf;application/epub+zip;\n')
        icon = Path(__file__).with_name('icon.png')
        if not icon.is_file():
            icon = Path(__file__).parent / 'icons/icon.png'
        if icon.is_file():
            target = data / 'icons/hicolor/512x512/apps/tag-explosion.png'
            target.parent.mkdir(parents=True, exist_ok=True)
            own_file(target)
            shutil.copyfile(icon, target)
        if shutil.which('update-desktop-database'):
            subprocess.run(['update-desktop-database', str(applications)], check=False, stdout=subprocess.DEVNULL)
    if args.no_cli:
        save_cli_link_preference('disabled')
    else:
        save_cli_link_preference('enabled')
        link_path, link_state = install_cli_link(current)
        if link_state == 'conflict':
            print(f'Hinweis: {link_path} gehört nicht zu Tag Explosion und blieb unverändert.', file=sys.stderr)
        else:
            print('CLI-Link: ' + str(link_path) + ' -> ' + str(current))
    print('Installiert: ' + str(current))
    print('Vorige Version, falls vorhanden: ' + str(previous))


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, IndexError, UnicodeError) as error:
        raise SystemExit(str(error))
