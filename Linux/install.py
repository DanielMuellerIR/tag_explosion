#!/usr/bin/env python3
"""Signiertes AppImage im Benutzerkonto mit Desktop-Eintrag installieren."""
import argparse
import base64
import errno
import grp
import hashlib
import json
import os
from pathlib import Path
import pwd
import shlex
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


def _nss_uses_only_local_accounts():
    """Prüft, ob /etc/nsswitch.conf für passwd/group nur lokale Quellen zulässt."""
    nsswitch = Path('/etc/nsswitch.conf')
    if not nsswitch.exists():
        return True
    try:
        content = nsswitch.read_text(encoding='utf-8', errors='replace')
    except OSError:
        return False
    allowed = {'files', 'systemd'}
    for raw_line in content.splitlines():
        line = raw_line.split('#', 1)[0].strip()
        if ':' not in line:
            continue
        database, rest = line.split(':', 1)
        if database.strip() not in ('passwd', 'group'):
            continue
        cleaned = []
        in_bracket = False
        for ch in rest:
            if ch == '[':
                in_bracket = True
            elif ch == ']':
                in_bracket = False
            elif not in_bracket:
                cleaned.append(ch)
        services = ''.join(cleaned).split()
        if not services or any(service not in allowed for service in services):
            return False
    return True


def _has_posix_access_acl(fd):
    """Liefert True, wenn eine erweiterte POSIX-Access-ACL vorliegt oder der Status unklar ist."""
    if not hasattr(os, 'getxattr'):
        return True
    try:
        os.getxattr(fd, 'system.posix_acl_access')
        return True
    except OSError as exc:
        if exc.errno in (errno.ENODATA, errno.EOPNOTSUPP):
            return False
        return True


def is_local_private_user_group(fd, gid, euid):
    """Erlaubt 0775 nur für nachweislich lokale Einzelbenutzer-Privatgruppen ohne Access-ACL (Linux)."""
    if not sys.platform.startswith('linux'):
        return False
    if gid != os.getegid():
        return False
    if not _nss_uses_only_local_accounts():
        return False
    try:
        user = pwd.getpwuid(euid)
        group = grp.getgrgid(gid)
    except KeyError:
        return False
    if user.pw_gid != gid or group.gr_name != user.pw_name:
        return False
    # Alle Gruppeneinträge mit derselben GID prüfen (nicht nur den ersten Treffer von getgrgid).
    matching_groups = [entry for entry in grp.getgrall() if entry.gr_gid == gid]
    if not matching_groups:
        return False
    for entry in matching_groups:
        if entry.gr_name != user.pw_name:
            return False
        if any(member != user.pw_name for member in entry.gr_mem):
            return False
    if any(entry.pw_gid == gid and entry.pw_uid != euid for entry in pwd.getpwall()):
        return False
    return not _has_posix_access_acl(fd)


def _raw_home_path():
    raw = os.environ.get('HOME')
    if raw:
        return Path(raw)
    return Path.home()


def _trusted_system_symlink_prefixes():
    """Akzeptiert ausschließlich bekannte, root-kontrollierte System-Symlinks als Präfix."""
    if sys.platform == 'darwin':
        candidates = (('/var', '/private/var'), ('/tmp', '/private/tmp'), ('/etc', '/private/etc'))
    else:
        candidates = (('/home', '/var/home'), ('/var/run', '/run'))
    verified = []
    for link_prefix, expected_target in candidates:
        try:
            link_st = os.lstat(link_prefix)
            if not stat.S_ISLNK(link_st.st_mode) or link_st.st_uid != 0:
                continue
            parent_st = os.lstat(os.path.dirname(link_prefix))
            if parent_st.st_uid != 0 or (parent_st.st_mode & 0o022):
                continue
            if os.path.realpath(link_prefix) == expected_target:
                verified.append((Path(link_prefix), Path(expected_target)))
        except OSError:
            continue
    return verified


def normalize_trusted_path(raw_path):
    """Lehnt relative Pfade und `..` ab und löst nur HOME oder bekannte Systempräfixe auf."""
    raw_text = os.fspath(raw_path)
    if not raw_text.startswith('/'):
        raise ValueError('Pfad muss absolut sein: ' + raw_text)
    raw_parts = Path(raw_text).parts
    if '..' in raw_parts:
        raise ValueError('Pfad darf keine `..`-Komponenten enthalten: ' + raw_text)
    clean = Path(*[p for p in raw_parts if p != '.'])

    raw_home = _raw_home_path()
    if raw_home.is_absolute() and '..' not in raw_home.parts:
        clean_home = Path(*[p for p in raw_home.parts if p != '.'])
        if clean == clean_home or clean_home in clean.parents:
            canonical_home = Path(os.path.realpath(clean_home))
            return canonical_home / clean.relative_to(clean_home)

    for prefix, target in _trusted_system_symlink_prefixes():
        if clean == prefix or prefix in clean.parents:
            return target / clean.relative_to(prefix)
    return clean


def resolve_xdg_config_root():
    """Verwendet XDG_CONFIG_HOME laut XDG-Spezifikation nur, wenn nicht leer und absolut."""
    raw_xdg = os.environ.get('XDG_CONFIG_HOME', '')
    if raw_xdg and raw_xdg.startswith('/'):
        # Absoluter XDG-Pfad mit `..` wird explizit abgelehnt statt still auf ~/.config auszuweichen.
        return normalize_trusted_path(raw_xdg)
    return normalize_trusted_path(_raw_home_path() / '.config')


def check_trusted_dir_stat(fd, st, current, euid, *, is_leaf):
    """Prüft Eigentümer und Schreibrechte einer mit O_NOFOLLOW geöffneten Verzeichniskomponente."""
    if is_leaf:
        if st.st_uid != euid:
            raise ValueError('Verzeichnis gehört einem anderen Benutzer: ' + str(current))
    elif st.st_uid not in (euid, 0):
        raise ValueError('Verzeichnis gehört fremdem Benutzer: ' + str(current))

    is_sticky_root = (not is_leaf) and st.st_uid == 0 and bool(st.st_mode & 0o1000)
    if st.st_mode & 0o002:
        if not is_sticky_root:
            raise ValueError(
                f'Verzeichnis ist unsicher weltbeschreibbar: {current} '
                f'(Berechtigungen einschränken mit: chmod go-w -- {shlex.quote(str(current))})'
            )
    if st.st_mode & 0o020:
        if is_sticky_root:
            return
        if st.st_uid == euid and is_local_private_user_group(fd, st.st_gid, euid):
            return
        raise ValueError(
            f'Verzeichnis ist unsicher gruppenbeschreibbar: {current} '
            f'(Berechtigungen einschränken mit: chmod go-w -- {shlex.quote(str(current))})'
        )


def open_trusted_dir_chain(path, *, create_under_owned_parent=False):
    """Öffnet eine Verzeichniskette ab `/` komponentenweise ohne Symlink-Verfolgung."""
    target = Path(path)
    if not target.is_absolute() or '..' in target.parts:
        raise ValueError('Pfad muss absolut und ohne `..` sein: ' + str(path))
    parts = [p for p in target.parts[1:] if p and p != '.']
    if not parts:
        raise ValueError('Zielpfad darf nicht das Wurzelverzeichnis sein: ' + str(path))
    euid = os.geteuid()
    fd = os.open('/', os.O_RDONLY | os.O_DIRECTORY)
    current = Path('/')
    try:
        parent_st = os.fstat(fd)
        for index, part in enumerate(parts):
            current = current / part
            is_leaf = (index == len(parts) - 1)
            try:
                next_fd = os.open(part, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=fd)
            except FileNotFoundError:
                if not (create_under_owned_parent and parent_st.st_uid == euid):
                    raise
                os.mkdir(part, 0o755, dir_fd=fd)
                next_fd = os.open(part, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=fd)
            except NotADirectoryError:
                try:
                    entry_st = os.lstat(part, dir_fd=fd)
                    if stat.S_ISLNK(entry_st.st_mode):
                        raise ValueError(
                            f'Pfadkomponente darf kein Symlink sein: {current} '
                            '(bitte den direkten Zielpfad ohne Symlinks angeben)'
                        )
                except OSError:
                    pass
                raise ValueError('Pfadkomponente ist kein Verzeichnis: ' + str(current))
            except OSError as exc:
                if exc.errno == errno.ELOOP:
                    raise ValueError(
                        f'Pfadkomponente darf kein Symlink sein: {current} '
                        '(bitte den direkten Zielpfad ohne Symlinks angeben)'
                    )
                raise
            os.close(fd)
            fd = next_fd
            st = os.fstat(fd)
            check_trusted_dir_stat(fd, st, current, euid, is_leaf=is_leaf)
            parent_st = st
        return fd
    except BaseException:
        os.close(fd)
        raise


def save_cli_link_preference(mode):
    """Speichert die CLI-Link-Entscheidung persistent für künftige GUI-Starts."""
    config_dir = resolve_xdg_config_root() / 'tag-explosion'
    dirfd = open_trusted_dir_chain(config_dir, create_under_owned_parent=True)
    try:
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
    bin_dir = normalize_trusted_path(_raw_home_path() / '.local/bin')
    dirfd = open_trusted_dir_chain(bin_dir, create_under_owned_parent=True)
    try:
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
    raw_arg = os.path.expanduser(os.fspath(args.destination))
    if '..' in Path(raw_arg).parts:
        raise ValueError('Installationsverzeichnis darf keine `..`-Komponenten enthalten')
    raw_dest = Path(raw_arg) if Path(raw_arg).is_absolute() else (Path.cwd() / raw_arg)
    # Elternkette des Zielordners komponentenweise prüfen und sichere Benutzerrechte sicherstellen.
    dest_dir = normalize_trusted_path(raw_dest)
    dest_fd = open_trusted_dir_chain(dest_dir, create_under_owned_parent=True)
    try:
        dest_st = os.fstat(dest_fd)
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
            check_st = os.lstat(directory)
            if (check_st.st_dev, check_st.st_ino) != (dest_st.st_dev, dest_st.st_ino):
                raise ValueError('Installationsverzeichnis wurde während der Installation verändert')
            os.replace(candidate, current)
        os.fsync(dest_fd)
    finally:
        os.close(dest_fd)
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
        link_path, link_state = install_cli_link(current)
        if link_state == 'conflict':
            print(f'Hinweis: {link_path} gehört nicht zu Tag Explosion und blieb unverändert.', file=sys.stderr)
        else:
            save_cli_link_preference('enabled')
            print('CLI-Link: ' + str(link_path) + ' -> ' + str(current))
    print('Installiert: ' + str(current))
    print('Vorige Version, falls vorhanden: ' + str(previous))


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, IndexError, UnicodeError) as error:
        raise SystemExit(str(error))
