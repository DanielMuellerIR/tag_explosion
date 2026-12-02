"""Versionsgleiche Quelldateien bereitstellen und identische Release-ZIPs lokal teilen."""
import argparse
from contextlib import contextmanager
import errno
import fcntl
import os
from pathlib import Path
import stat
import subprocess
import tempfile
import zipfile

from validation_compliance_support import digest


@contextmanager
def directory_lock(directory):
    handle = os.open(directory, os.O_RDONLY)
    try:
        fcntl.flock(handle, fcntl.LOCK_EX)
        yield
    finally:
        os.close(handle)


def archives(directory):
    return sorted(path for path in directory.glob("TagExplosion-*-validation-sources.zip")
                  if stat.S_ISREG(path.lstat().st_mode))


def install(staged, destination):
    # Öffentlich geforderte Versionsnamen müssen reguläre Dateien bleiben.
    # Neue Builds ersetzen sie per rename, damit ältere Hardlinks unverändert bleiben.
    with directory_lock(destination.parent):
        size = staged.stat().st_size
        checksum = digest(staged)
        for previous in archives(destination.parent):
            if previous.stat().st_size == size and digest(previous) == checksum:
                linked = staged.with_name("shared.zip")
                try:
                    os.link(previous, linked)
                except OSError as error:
                    if error.errno not in (errno.ENOTSUP, errno.EPERM, errno.EMLINK):
                        raise
                    break
                os.replace(linked, destination)
                return
        os.replace(staged, destination)


def create_archive(sources, destination, *, mac=False):
    with tempfile.TemporaryDirectory(dir=destination.parent) as temp:
        staged = Path(temp) / "sources.zip"
        if mac:
            subprocess.run(["ditto", "--norsrc", "--noextattr", "--noqtn", "-c", "-k",
                            "--keepParent", sources, staged], check=True)
        else:
            with zipfile.ZipFile(staged, "w", zipfile.ZIP_DEFLATED) as package:
                for path in sorted(sources.rglob("*")):
                    if path.is_file():
                        package.write(path, str(path.relative_to(sources.parent)))
        with zipfile.ZipFile(staged) as package:
            bad = package.testzip()
            if bad:
                raise ValueError(f"Beschädigtes Quellen-ZIP: {bad}")
        install(staged, destination)


def deduplicate(directory):
    with directory_lock(directory), tempfile.TemporaryDirectory(dir=directory) as temp:
        seen = {}
        for path in archives(directory):
            key = path.stat().st_size, digest(path)
            previous = seen.setdefault(key, path)
            if path.samefile(previous):
                continue
            linked = Path(temp) / "shared.zip"
            try:
                os.link(previous, linked)
            except OSError as error:
                if error.errno == errno.EMLINK:
                    seen[key] = path
                    continue
                if error.errno in (errno.ENOTSUP, errno.EPERM):
                    return
                raise
            os.replace(linked, path)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    pack = commands.add_parser("mac")
    pack.add_argument("sources", type=Path)
    pack.add_argument("destination", type=Path)
    compact = commands.add_parser("deduplicate")
    compact.add_argument("directory", type=Path)
    args = parser.parse_args()
    if args.command == "mac":
        create_archive(args.sources, args.destination, mac=True)
    else:
        deduplicate(args.directory)
