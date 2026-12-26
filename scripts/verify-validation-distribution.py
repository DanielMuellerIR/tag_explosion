#!/usr/bin/env python3
"""Prüft die tatsächlich verteilten Quellen-ZIPs gegen App oder DMG."""
import argparse
import json
import os
from pathlib import Path, PurePosixPath
import plistlib
import re
import stat
import subprocess
import tempfile
import unicodedata
import zipfile

import validation_compliance as core
import pdf_validation_compliance as pdf


def unpack_sources(archive, destination):
    with zipfile.ZipFile(archive) as source:
        entries = source.infolist()
        if len(entries) > 10_000 or sum(item.file_size for item in entries) > 512 * 1024 * 1024:
            raise core.ComplianceError("Quellen-ZIP überschreitet die Verpackungsgrenze")
        names = set()
        for item in entries:
            path = PurePosixPath(item.filename)
            normalized = unicodedata.normalize("NFC", item.filename.rstrip("/")).casefold()
            mode = item.external_attr >> 16
            if (path.is_absolute() or ".." in path.parts or "\\" in item.filename
                    or not path.parts or "__MACOSX" in path.parts
                    or normalized in names or stat.S_ISLNK(mode)
                    or stat.S_IFMT(mode) not in (0, stat.S_IFREG, stat.S_IFDIR)):
                raise core.ComplianceError("Unsicherer oder doppelter Quellen-ZIP-Eintrag")
            names.add(normalized)
        source.extractall(destination)
    roots = list(destination.iterdir())
    if len(roots) != 1 or not roots[0].is_dir():
        raise core.ComplianceError("Quellen-ZIP benötigt genau ein Stammverzeichnis")
    return roots[0]


# FFmpeg ist ausschließlich ein separat installiertes CLI-Werkzeug. Auch
# indirekte Links aus mitgelieferten Frameworks oder Helfern zurückweisen.
DECODER_NAME = re.compile(
    r"^(?:ffmpeg|ffprobe|ffplay|lib(?:avcodec|avdevice|avfilter|avformat|avutil|postproc|swresample|swscale))"
    r"(?:[.\-_0-9].*)?$", re.IGNORECASE)


def verify_preview_dependencies(app):
    root = app.resolve(strict=True)
    binaries = []
    for path in app.rglob("*"):
        if DECODER_NAME.fullmatch(path.name):
            raise core.ComplianceError("FFmpeg-Bestandteil im App-Bundle: " + str(path.relative_to(app)))
        if path.is_symlink():
            # Frameworks enthalten reguläre Aliasse. Ihr Ziel muss selbst
            # Teil der Prüfung sein, auch bei mehrstufigen Verweisen.
            try:
                target = Path(os.readlink(path))
                path.resolve(strict=True).relative_to(root)
            except (OSError, RuntimeError, ValueError) as error:
                raise core.ComplianceError("Ungültiger Bundle-Verweis: " + str(path.relative_to(app))) from error
            if any(DECODER_NAME.fullmatch(part) for part in target.parts):
                raise core.ComplianceError("FFmpeg-Verweis im App-Bundle: " + str(path.relative_to(app)))
            continue
        if not path.is_file():
            continue
        with path.open("rb") as stream:
            header = stream.read(8)
        # Mach-O (beide Bytefolgen) und Universal Binaries. Java-Klassen
        # beginnen ebenfalls mit CAFEBABE, tragen danach aber die JVM-Version.
        if len(header) < 8:
            continue
        magic = header[:4].hex()
        if magic in ("cafebabe", "cafebabf", "bebafeca", "bfbafeca"):
            order = "big" if magic.startswith("ca") else "little"
            if not 0 < int.from_bytes(header[4:], order) <= 32:
                continue
        elif magic not in ("feedface", "feedfacf", "cefaedfe", "cffaedfe"):
            continue
        binaries.append(path)
    if not binaries:
        raise core.ComplianceError("Keine Mach-O-Dateien für die FFmpeg-Prüfung gefunden")
    for start in range(0, len(binaries), 48):
        output = subprocess.check_output(
            ["/usr/bin/otool", "-arch", "all", "-L", *binaries[start:start + 48]], text=True)
        for line in output.splitlines():
            if line.startswith("\t"):
                dependency = line.strip().split(" (compatibility version", 1)[0]
                if any(DECODER_NAME.fullmatch(part) for part in PurePosixPath(dependency).parts):
                    raise core.ComplianceError("FFmpeg-Verknüpfung im App-Bundle: " + dependency)
    return len(binaries)


def expected_taglib_source():
    script = (core.ROOT / "scripts/prepare-portable-taglib.sh").read_text(encoding="utf-8")
    version_match = re.search(r'^version="([^"]+)"', script, re.MULTILINE)
    if not version_match:
        raise core.ComplianceError("Portable TagLib-Version in scripts/prepare-portable-taglib.sh nicht gefunden")
    taglib_version = version_match.group(1)
    archive_name = f"taglib-{taglib_version}.tar.gz"
    notices = (core.ROOT / "THIRD-PARTY-NOTICES.md").read_text(encoding="utf-8")
    pattern = re.compile(
        re.escape(archive_name) + r".{0,400}?SHA-256[^`]*`([0-9a-f]{64})`",
        re.DOTALL,
    )
    sha_match = pattern.search(notices)
    if not sha_match:
        raise core.ComplianceError(
            f"SHA-256 für {archive_name} in THIRD-PARTY-NOTICES.md nicht gefunden"
        )
    return archive_name, sha_match.group(1)


def verify_taglib_source(artifacts):
    archive_name, expected_sha = expected_taglib_source()
    archive = artifacts / archive_name
    if not archive.is_file() or archive.is_symlink():
        raise core.ComplianceError("Verpflichtendes TagLib-Quellenarchiv fehlt: " + archive_name)
    actual_sha = core.digest(archive)
    if actual_sha != expected_sha:
        raise core.ComplianceError(
            f"SHA-256 von {archive_name} weicht ab: erwartet {expected_sha}, erhalten {actual_sha}"
        )
    return {"file": archive_name, "sha256": actual_sha}


def verify_app(app, artifacts, version, require_taglib_source=False):
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?", version):
        raise core.ComplianceError("Ungültige Releaseversion")
    with (app / "Contents/Info.plist").open("rb") as stream:
        info = plistlib.load(stream)
    if (info.get("CFBundleIdentifier") != "io.github.danielmuellerir.tagexplosion"
            or info.get("CFBundleShortVersionString") != version
            or info.get("CFBundleVersion") != version):
        raise core.ComplianceError("App und Releaseversion passen nicht zusammen")
    for source, name in [(core.ROOT / "LICENSE", "LICENSE"),
                         (core.ROOT / "THIRD-PARTY-NOTICES.md", "Third-Party-Licenses.md")]:
        target = app / "Contents/Resources" / name
        if not target.is_file() or target.is_symlink() or core.digest(target) != core.digest(source):
            raise core.ComplianceError("Vollständiger App-Lizenzhinweis fehlt oder wurde verändert: " + name)
    cli = app / "Contents/MacOS/tagx"
    if not cli.is_file() or cli.is_symlink() or not os.access(cli, os.X_OK):
        raise core.ComplianceError("Ausführbare CLI Contents/MacOS/tagx fehlt im App-Bundle")
    result = {"version": version, "status": "passed", "cli": {"file": "Contents/MacOS/tagx", "sha256": core.digest(cli)}, "sources": {}}
    result["preview_checked_mach_o"] = verify_preview_dependencies(app)
    with tempfile.TemporaryDirectory(prefix="tagx-release-sources-") as temporary:
        for label, verifier, bundle, suffix in [
            ("xml", core, "XRechnungValidator", "validation-sources"),
            ("pdf", pdf, "PDFValidator", "pdf-validation-sources"),
        ]:
            archive = artifacts / f"TagExplosion-{version}-{suffix}.zip"
            if not archive.is_file() or archive.is_symlink():
                raise core.ComplianceError("Verpflichtendes Quellen-ZIP fehlt: " + archive.name)
            destination = Path(temporary) / label
            destination.mkdir()
            sources = unpack_sources(archive, destination)
            verification = verifier.verify(app / "Contents/Resources" / bundle, sources)
            result["sources"][label] = {"file": archive.name, "sha256": core.digest(archive), **verification}
    if require_taglib_source:
        result["sources"]["taglib"] = verify_taglib_source(artifacts)
    return result


def verify_dmg(image, artifacts, version):
    subprocess.run(["xcrun", "stapler", "validate", str(image)], check=True, stdout=subprocess.DEVNULL)
    subprocess.run(["spctl", "--assess", "--type", "open", "--context", "context:primary-signature", str(image)], check=True)
    with tempfile.TemporaryDirectory(prefix="tagx-release-mount-") as temporary:
        mount = Path(temporary).resolve() / "volume"
        mount.mkdir()
        device = None
        try:
            completion = subprocess.run(["hdiutil", "attach", "-readonly", "-nobrowse", "-plist",
                "-mountpoint", str(mount), str(image)], check=True, capture_output=True)
            entities = plistlib.loads(completion.stdout).get("system-entities", [])
            device = next((item["dev-entry"] for item in entities
                           if item.get("mount-point") and Path(item["mount-point"]).resolve() == mount), None)
            if not device:
                raise core.ComplianceError("Eigenes DMG-Gerät nicht ermittelt")
            apps = list(mount.glob("*.app"))
            if len(apps) != 1 or apps[0].is_symlink():
                raise core.ComplianceError("DMG benötigt genau ein App-Bundle")
            subprocess.run(["codesign", "--verify", "--deep", "--strict", str(apps[0])], check=True)
            subprocess.run(["xcrun", "stapler", "validate", str(apps[0])], check=True, stdout=subprocess.DEVNULL)
            subprocess.run(["spctl", "--assess", "--type", "execute", str(apps[0])], check=True)
            result = verify_app(apps[0], artifacts, version, require_taglib_source=True)
            cli = apps[0] / "Contents/MacOS/tagx"
            subprocess.run(["codesign", "--verify", "--strict", str(cli)], check=True)
            clean_env = {k: v for k, v in os.environ.items()
                         if not k.startswith("DYLD_") and not k.startswith("TAGX_")}
            version_out = subprocess.run([str(cli), "--version"], check=True, capture_output=True, text=True,
                                         env=clean_env).stdout.strip()
            if version_out != version:
                raise core.ComplianceError(f"DMG-CLI meldet Version '{version_out}' statt '{version}'")
            caps_raw = subprocess.run([str(cli), "capabilities", "--json"], check=True, capture_output=True, text=True,
                                      env=clean_env).stdout
            caps = json.loads(caps_raw)
            if (caps.get("version") != version
                    or not caps.get("installation", {}).get("hasBundledResources")
                    or not caps.get("validators", {}).get("kositAvailable")
                    or not caps.get("validators", {}).get("pdfAvailable")):
                raise core.ComplianceError("DMG-CLI erkennt gebündelte Ressourcen oder Validatoren nicht")
            result["dmg"] = {"file": image.name, "sha256": core.digest(image)}
            return result
        finally:
            if device:
                subprocess.run(["hdiutil", "detach", device, "-quiet"], check=True)
            elif mount.is_mount():
                # Der einzigartige Pfad gehört diesem Attach-Versuch; niemals fremde Volumes aushängen.
                subprocess.run(["hdiutil", "detach", str(mount), "-quiet"], check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("target", type=Path, help="App-Bundle oder notarisiertes DMG")
    parser.add_argument("--artifacts", type=Path, required=True)
    parser.add_argument("--version", required=True)
    parser.add_argument("--require-taglib-source", action="store_true",
                        help="TagLib-Originalarchiv verpflichtend prüfen (für DMG-Releases immer aktiv)")
    args = parser.parse_args()
    try:
        if args.target.suffix.lower() == ".dmg":
            payload = verify_dmg(args.target.resolve(), args.artifacts.resolve(), args.version)
        else:
            payload = verify_app(args.target.resolve(), args.artifacts.resolve(), args.version,
                                 require_taglib_source=args.require_taglib_source)
        print(json.dumps(payload))
    except (OSError, ValueError, KeyError, zipfile.BadZipFile, subprocess.CalledProcessError) as error:
        parser.exit(1, "Auslieferungsprüfung fehlgeschlagen: " + str(error) + "\n")


if __name__ == "__main__":
    main()
