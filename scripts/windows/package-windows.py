#!/usr/bin/env python3
"""Bündelt Tag Explosion für Windows x64, prüft die Compliance-Bausperre und erstellt NSIS-Installer + Feed.

Ablauf:
1. Prüft Argument-Invarianten (`--skip-validators` ist mit `--build-nsis` oder `--sign-feed` strikt verboten;
   `--stage` darf niemals ein fremdes nicht-leeres Verzeichnis überschreiben).
2. Staged `<stage>/versions/<ver>/` inkl. Original-Lizenzhinweisen (`legal/`), gepinnten DLLs,
   Swift-x64-Runtime, Validatoren (`validators/{xrechnung,pdf}`), `launcher.exe`, `bin/tagx.exe` und `current.json`.
3. Erstellt alle drei versionsgleichen Quellen-ZIPs unter `<output>/`.
4. Führt zwingend `verify-windows-distribution.py` als Bausperre aus — erst nach grünem Ergebnis
   baut `makensis` den Per-User-Installer.
5. Signierung: `--sign-feed` (oder eigenständiges `--sign-existing-installer`) erzeugt und verifiziert
   `windows-feed.json` erst NACH einer etwaigen Authenticode-Signierung des Installers.
"""
import argparse
from datetime import datetime, timezone
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import shutil
import stat
import subprocess
import sys
import tarfile
import tempfile
import zipfile

SCRIPT_DIR = Path(__file__).resolve().parent
ROOT = SCRIPT_DIR.parent.parent
STAGE_MARKER_FILE = ".tagx-stage-marker"
STAGE_MARKER_VALUE = "tag-explosion-windows-stage-v1\n"
INSTALL_MARKER_FILE = ".tagx-install-marker"
VERSION_MARKER_FILE = ".tagx-version-marker"

LICENSE_PREFIXES = ("LICENSE", "COPYING", "NOTICE", "COPYRIGHT", "README")


def _load_module(name: str, path: Path):
    spec = importlib.util.spec_from_file_location(name, path)
    if spec is None or spec.loader is None:
        raise RuntimeError(f"Modul konnte nicht geladen werden: {path}")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


verify_mod = _load_module("verify_windows_distribution", SCRIPT_DIR / "verify-windows-distribution.py")
deps_mod = _load_module("windows_build_deps", SCRIPT_DIR / "build-deps.py")


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        while chunk := stream.read(1024 * 1024):
            digest.update(chunk)
    return digest.hexdigest()


def write_package_inventory(folder: Path) -> None:
    """Nur hier erfasste Programmdateien kommen nach einem späteren Update zur Bereinigung infrage."""
    contents = {
        item.relative_to(folder).as_posix(): sha256_file(item)
        for item in folder.rglob("*") if item.is_file()
    }
    with (folder / ".tagx-files.json").open("x", encoding="utf-8", newline="\n") as output:
        json.dump(contents, output, sort_keys=True)


def zip_directory(source_dir: Path, root_name: str, destination: Path) -> Path:
    destination.parent.mkdir(parents=True, exist_ok=True)
    tmp = destination.with_suffix(destination.suffix + ".tmp")
    with zipfile.ZipFile(tmp, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        for file_path in sorted(source_dir.rglob("*")):
            if file_path.is_dir():
                continue
            rel = file_path.relative_to(source_dir).as_posix()
            zf.write(file_path, f"{root_name}/{rel}")
    tmp.replace(destination)
    return destination


def _retry_readonly_file(operation, path, error):
    # SwiftPM markiert Dateien beim Checkout als schreibgeschützt. Ältere
    # Staging-Kopien enthalten dieses Windows-Attribut auch bei Lizenzdateien.
    if (sys.platform != "win32" or operation is not os.unlink or not isinstance(error, PermissionError)
            or not os.lstat(path).st_file_attributes & stat.FILE_ATTRIBUTE_READONLY
            or os.lstat(path).st_file_attributes & stat.FILE_ATTRIBUTE_REPARSE_POINT):
        raise error
    os.chmod(path, stat.S_IWRITE)
    operation(path)


def prepare_safe_stage_dir(stage_root: Path) -> Path:
    """Bereinigt ausschließlich ein bereits markiertes Staging-Verzeichnis; fremde Ordner werden abgewiesen."""
    resolved = stage_root.resolve()
    forbidden = {ROOT.resolve(), Path.cwd().resolve(), Path(resolved.anchor).resolve()}
    if resolved in forbidden:
        raise RuntimeError(f"Ungültiges Staging-Verzeichnis (geschützter Pfad): {resolved}")
    if resolved.exists():
        if not resolved.is_dir():
            raise RuntimeError(f"Staging-Pfad ist kein Verzeichnis: {resolved}")
        marker = resolved / STAGE_MARKER_FILE
        has_contents = any(resolved.iterdir())
        if has_contents:
            if not marker.is_file() or marker.read_text(encoding="utf-8") != STAGE_MARKER_VALUE:
                raise RuntimeError(
                    f"Staging-Verzeichnis ist nicht leer und nicht als Tag-Explosion-Staging markiert: {resolved}"
                )
            # Bei abgebrochenem Aufräumen muss der Marker für den nächsten Lauf bestehen bleiben.
            for child in resolved.iterdir():
                if child == marker:
                    continue
                if child.is_symlink() or not child.is_dir():
                    child.unlink()
                elif getattr(child, "is_junction", lambda: False)():
                    child.rmdir()
                else:
                    shutil.rmtree(child, onexc=_retry_readonly_file)
    resolved.mkdir(parents=True, exist_ok=True)
    (resolved / STAGE_MARKER_FILE).write_text(STAGE_MARKER_VALUE, encoding="utf-8", newline="\n")
    return resolved


def _is_license_doc(filename: str) -> bool:
    upper = Path(filename).name.upper()
    return any(upper.startswith(prefix) for prefix in ("LICENSE", "COPYING", "NOTICE", "COPYRIGHT"))


def collect_legal_notices(
    *,
    ver_dir: Path,
    downloaded_archives: dict[str, Path],
    swift_runtime_dir: Path | None,
    swift_checkouts_dir: Path | None = None,
    include_cargo_metadata: bool = True,
) -> dict:
    """Sammelt Original-Lizenzhinweise aller Windows-Abhängigkeiten unter `versions/<ver>/legal/`."""
    legal = ver_dir / "legal"
    legal.mkdir(parents=True, exist_ok=True)
    inventory: dict = {"schemaVersion": 1, "native": [], "rust": [], "swift": []}

    # 1. Native Quellarchive (tar.gz)
    for comp in ("zlib", "utfcpp", "taglib", "xz", "curl"):
        archive = downloaded_archives[comp]
        comp_dir = legal / comp
        comp_dir.mkdir(parents=True, exist_ok=True)
        extracted = 0
        with tarfile.open(archive, "r:gz") as tf:
            for member in tf.getmembers():
                if not member.isfile():
                    continue
                parts = Path(member.name).parts
                if len(parts) <= 3 and _is_license_doc(parts[-1]):
                    dest = comp_dir / parts[-1]
                    src = tf.extractfile(member)
                    if src is not None:
                        dest.write_bytes(src.read())
                        extracted += 1
                elif comp == "zlib" and len(parts) == 2 and parts[-1].lower() == "readme":
                    src = tf.extractfile(member)
                    if src is not None:
                        (comp_dir / "README-zlib-license.txt").write_bytes(src.read())
                        extracted += 1
        if extracted == 0:
            raise RuntimeError(f"Original-Lizenzhinweis in {archive.name} nicht gefunden")
        inventory["native"].append({"component": comp, "archive": archive.name, "notices": extracted})

    # 2. QPDF-Binärarchiv (ZIP — Original-Lizenz & Danksagung unter share/doc/qpdf/)
    qpdf_archive = downloaded_archives["qpdf"]
    qpdf_dir = legal / "qpdf"
    qpdf_dir.mkdir(parents=True, exist_ok=True)
    qpdf_extracted = 0
    with zipfile.ZipFile(qpdf_archive) as zf:
        for info in zf.infolist():
            if info.is_dir():
                continue
            parts = Path(info.filename).parts
            name_lower = parts[-1].lower()
            if (
                (len(parts) <= 3 and _is_license_doc(parts[-1]))
                or name_lower in ("license.rst.txt", "acknowledgement.rst.txt")
            ):
                (qpdf_dir / parts[-1]).write_bytes(zf.read(info.filename))
                qpdf_extracted += 1
    if qpdf_extracted == 0:
        raise RuntimeError(f"Original-Lizenzhinweis in {qpdf_archive.name} nicht gefunden")
    inventory["native"].append({"component": "qpdf", "archive": qpdf_archive.name, "notices": qpdf_extracted})

    # 3. Gebündelte Schriftart Inter (SIL OFL 1.1)
    ofl = ROOT / "Windows/frontend/fonts/OFL.txt"
    if not ofl.is_file():
        raise RuntimeError("Windows/frontend/fonts/OFL.txt fehlt")
    inter_dir = legal / "inter"
    inter_dir.mkdir(parents=True, exist_ok=True)
    shutil.copy2(ofl, inter_dir / "OFL.txt")
    inventory["native"].append({"component": "inter", "license": "OFL-1.1", "notices": 1})

    # 4. Swift-Pakete & Runtime-Lizenz (verbindlich!)
    checkouts_root = swift_checkouts_dir or (ROOT / ".build/checkouts")
    for swift_pkg in ("ZIPFoundation", "swift-argument-parser"):
        pkg_dir = checkouts_root / swift_pkg
        if not pkg_dir.is_dir():
            raise RuntimeError(f"Swift-Paket-Checkout fehlt für Lizenzsammlung: {pkg_dir}")
        notices = [p for p in pkg_dir.iterdir() if p.is_file() and _is_license_doc(p.name)]
        if not notices:
            raise RuntimeError(f"Swift-Paket {swift_pkg} ohne Lizenzhinweis")
        dest_dir = legal / "swift" / swift_pkg
        dest_dir.mkdir(parents=True, exist_ok=True)
        for p in notices:
            shutil.copyfile(p, dest_dir / p.name)
        inventory["swift"].append({"package": swift_pkg, "notices": len(notices)})
    if swift_runtime_dir:
        for candidate in (
            swift_runtime_dir.parent / "LICENSE.txt",
            swift_runtime_dir.parent.parent / "LICENSE.txt",
            swift_runtime_dir.parent.parent.parent / "LICENSE.txt",
        ):
            if candidate.is_file():
                (legal / "swift").mkdir(parents=True, exist_ok=True)
                shutil.copy2(candidate, legal / "swift" / "Swift-LICENSE.txt")
                break

    # 5. Rust-Abhängigkeiten aus Windows/Cargo.lock (verbindlich, analog scripts/linux-notices.py)
    if include_cargo_metadata:
        cargo = shutil.which("cargo")
        if not cargo:
            raise RuntimeError("cargo fehlt für das vollständige Windows-Rust-Lizenzinventar")
        raw = subprocess.check_output(
            [
                cargo,
                "metadata",
                "--manifest-path",
                str(ROOT / "Windows/Cargo.toml"),
                "--locked",
                "--filter-platform",
                "x86_64-pc-windows-msvc",
                "--format-version",
                "1",
            ],
            text=True,
        )
        metadata = json.loads(raw)
        for pkg in metadata.get("packages", []):
            if pkg.get("source") is None:
                continue
            if not pkg.get("license"):
                raise RuntimeError("Rust-Abhängigkeit ohne Lizenzangabe: " + pkg["name"])
            pkg_root = Path(pkg["manifest_path"]).parent
            prefix = f"{pkg['name']}-{pkg['version']}"
            copied = 0
            for path in sorted(pkg_root.rglob("*")):
                if path.is_file() and not path.is_symlink() and _is_license_doc(path.name):
                    rel = path.relative_to(pkg_root)
                    target = legal / "rust" / prefix / rel
                    target.parent.mkdir(parents=True, exist_ok=True)
                    shutil.copy2(path, target)
                    copied += 1
            if copied == 0:
                # Falls ein Cargo-Crate keine separate LICENSE-Datei im Crate-Archiv enthält,
                # dokumentierten SPDX-Lizenz- und Herkunftsnachweis aus Cargo.toml ablegen.
                target = legal / "rust" / prefix / "SPDX-LICENSE.txt"
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_text(
                    f"Crate: {pkg['name']} {pkg['version']}\n"
                    f"SPDX-License: {pkg['license']}\n"
                    f"Repository: {pkg.get('repository') or pkg.get('homepage') or 'crates.io'}\n",
                    encoding="utf-8",
                    newline="\n",
                )
                copied = 1
            inventory["rust"].append({
                "name": pkg["name"],
                "version": pkg["version"],
                "license": pkg["license"],
                "notices": copied,
            })
        if not inventory["rust"]:
            raise RuntimeError("cargo metadata lieferte keine Rust-Drittabhängigkeiten")

    (legal / "components.json").write_text(
        json.dumps(inventory, indent=2) + "\n", encoding="utf-8", newline="\n"
    )
    return inventory


def build_native_sources_zip(
    version: str, downloaded_archives: dict[str, Path], output_dir: Path
) -> Path:
    """Erstellt `TagExplosion-<ver>-windows-native-sources.zip` mit per SHA-256 geprüften Archiven."""
    root_name = f"TagExplosion-{version}-windows-native-sources"
    archive_path = output_dir / f"{root_name}.zip"
    with tempfile.TemporaryDirectory(prefix="tagx-win-native-src-") as tmp:
        stage = Path(tmp) / root_name
        artifacts_dir = stage / "artifacts"
        artifacts_dir.mkdir(parents=True, exist_ok=True)

        manifest_entries = []
        for key in ("zlib", "utfcpp", "taglib", "xz", "curl"):
            filename, url, expected_sha = deps_mod.ARTIFACTS[key]
            shutil.copy2(downloaded_archives[key], artifacts_dir / filename)
            manifest_entries.append({
                "component": key,
                "filename": filename,
                "url": url,
                "sha256": expected_sha,
            })

        qpdf_filename, qpdf_url, qpdf_sha = deps_mod.ARTIFACTS["qpdf"]
        manifest = {
            "schemaVersion": 1,
            "version": version,
            "generatedAt": datetime.now(timezone.utc).isoformat().replace("+00:00", "Z"),
            "nativeSourceArchives": manifest_entries,
            "qpdfBinaryArchive": {
                "filename": qpdf_filename,
                "url": qpdf_url,
                "sha256": qpdf_sha,
                "license": "Apache-2.0",
            },
        }
        (stage / "windows-native-manifest.json").write_text(
            json.dumps(manifest, indent=2) + "\n", encoding="utf-8", newline="\n"
        )
        shutil.copy2(ROOT / "THIRD-PARTY-NOTICES.md", stage / "THIRD-PARTY-NOTICES.md")
        (stage / "README.txt").write_text(
            f"Passende native Bibliotheksquellen zu Tag Explosion {version} (Windows x64).\n"
            "artifacts/: unveränderte, per SHA-256 gepinnte Quellarchive für TagLib 2.3.2 (LGPL-2.1/MPL-1.1),\n"
            "UTF8-CPP 5.0.1, zlib 1.4, XZ Utils 5.8.5 und libcurl 8.24.0.\n"
            "TagLib wird ausschließlich dynamisch (tag.dll / tag_c.dll) gelinkt und kann im\n"
            "Installationsordner versions/<version>/ frei ausgetauscht werden.\n",
            encoding="utf-8",
            newline="\n",
        )
        return zip_directory(stage, root_name, archive_path)


MSVC_RUNTIME_DLLS = (
    "vcruntime140.dll",
    "vcruntime140_1.dll",
    "msvcp140.dll",
    "msvcp140_1.dll",
    "msvcp140_2.dll",
    "concrt140.dll",
)


def find_msvc_runtime_dir(explicit: Path | None, deps_bin: Path | None = None) -> Path | None:
    if explicit:
        return explicit
    candidates: list[Path] = []
    if deps_bin:
        candidates.append(deps_bin)
    if redist := os.environ.get("VCToolsRedistDir"):
        candidates.append(Path(redist) / "x64" / "Microsoft.VC143.CRT")
        candidates.append(Path(redist) / "x64" / "Microsoft.VC142.CRT")
    if sys_root := os.environ.get("SystemRoot"):
        candidates.append(Path(sys_root) / "System32")
    for cand in candidates:
        if (cand / "vcruntime140.dll").is_file() and (cand / "msvcp140.dll").is_file():
            return cand
    return None


def stage_layout(
    *,
    stage_root: Path,
    version: str,
    swift_bin: Path,
    rust_bin: Path,
    deps_bin: Path,
    swift_runtime_dir: Path | None,
    msvc_runtime_dir: Path | None = None,
    swift_checkouts_dir: Path | None = None,
    xrechnung_bundle: Path | None,
    pdf_bundle: Path | None,
    downloaded_archives: dict[str, Path],
) -> Path:
    """Stellt das versionierte Per-User-Installationslayout zusammen."""
    verify_mod.validate_version_segment(version)
    stage = prepare_safe_stage_dir(stage_root)
    ver_dir = stage / "versions" / version
    bin_dir = stage / "bin"
    ver_dir.mkdir(parents=True, exist_ok=True)
    bin_dir.mkdir(parents=True, exist_ok=True)

    # Eigentumsmarker für sichere Installation & Deinstallation
    (stage / INSTALL_MARKER_FILE).write_text("tag-explosion-install-v1\n", encoding="utf-8", newline="\n")
    (ver_dir / VERSION_MARKER_FILE).write_text(f"{version}\n", encoding="utf-8", newline="\n")

    # Einstiegspunkte
    shutil.copy2(rust_bin / "tagx-launcher.exe", stage / "launcher.exe")
    shutil.copy2(rust_bin / "tagx-cli-shim.exe", bin_dir / "tagx.exe")

    # Versionierte Kern-Binaries
    shutil.copy2(rust_bin / "tag-explosion-windows.exe", ver_dir / "TagExplosion.exe")
    shutil.copy2(swift_bin / "tagx-engine.exe", ver_dir / "tagx-engine.exe")
    shutil.copy2(swift_bin / "tagx.exe", ver_dir / "tagx.exe")

    # Gepinnte dynamische DLLs
    for dll in deps_bin.glob("*.dll"):
        shutil.copy2(dll, ver_dir / dll.name)

    # Swift-x64-Laufzeit-DLLs (verbindlich für Auslieferung ohne Dev-Toolchain)
    if swift_runtime_dir:
        if not (swift_runtime_dir / "swiftCore.dll").is_file():
            raise RuntimeError(
                f"Swift-x64-Laufzeit unvollständig (swiftCore.dll fehlt in {swift_runtime_dir})"
            )
        for dll in swift_runtime_dir.glob("*.dll"):
            target = ver_dir / dll.name
            if not target.exists():
                shutil.copy2(dll, target)

    # App-lokale MSVC-Laufzeit-DLLs (nicht auf jedem Windows-System garantiert!)
    resolved_msvc = find_msvc_runtime_dir(msvc_runtime_dir, deps_bin)
    if resolved_msvc:
        for dll_name in MSVC_RUNTIME_DLLS:
            src_dll = resolved_msvc / dll_name
            if src_dll.is_file():
                for dest_dir in (
                    (ver_dir, stage, bin_dir)
                    if dll_name.startswith("vcruntime140")
                    else (ver_dir,)
                ):
                    target = dest_dir / dll_name
                    if not target.exists():
                        shutil.copy2(src_dll, target)

    # Lizenzhinweise & Original-Notices
    shutil.copy2(ROOT / "LICENSE", ver_dir / "LICENSE")
    shutil.copy2(ROOT / "THIRD-PARTY-NOTICES.md", ver_dir / "THIRD-PARTY-NOTICES.md")
    collect_legal_notices(
        ver_dir=ver_dir,
        downloaded_archives=downloaded_archives,
        swift_runtime_dir=swift_runtime_dir,
        swift_checkouts_dir=swift_checkouts_dir,
    )

    # Validatoren (KoSIT + veraPDF)
    if xrechnung_bundle and xrechnung_bundle.is_dir():
        shutil.copytree(xrechnung_bundle, ver_dir / "validators" / "xrechnung")
    if pdf_bundle and pdf_bundle.is_dir():
        shutil.copytree(pdf_bundle, ver_dir / "validators" / "pdf")

    write_package_inventory(ver_dir)

    # Initiale current.json für Direktstarts/Tests des gestagten Layouts
    pointer = {
        "schemaVersion": 1,
        "current": version,
        "previous": None,
        "installedAt": datetime.now(timezone.utc).isoformat().replace("+00:00", "Z"),
    }
    (stage / "current.json").write_text(
        json.dumps(pointer, indent=2) + "\n", encoding="utf-8", newline="\n"
    )
    return stage


def resolve_npm_executable() -> str:
    """Löst auf Windows explizit `npm.cmd` auf, ohne Shell-Aufruf (`shell=False`)."""
    candidates = ("npm.cmd", "npm.exe", "npm") if os.name == "nt" else ("npm",)
    for name in candidates:
        found = shutil.which(name)
        if found:
            return found
    raise RuntimeError("npm-CLI für Tauri-Signierung nicht im PATH gefunden")


def sign_with_tauri(path: Path) -> str:
    """Signiert eine Datei per Tauri Minisign-Signer (benötigt TAURI_SIGNING_PRIVATE_KEY*)."""
    if not os.environ.get("TAURI_SIGNING_PRIVATE_KEY") and not os.environ.get("TAURI_SIGNING_PRIVATE_KEY_PATH"):
        raise RuntimeError(
            "Signierung erfordert TAURI_SIGNING_PRIVATE_KEY oder TAURI_SIGNING_PRIVATE_KEY_PATH"
        )
    npm = resolve_npm_executable()
    subprocess.run(
        [
            npm, "exec", "--yes", "--package", "@tauri-apps/cli@2.11.4",
            "--", "tauri", "signer", "sign", str(path),
        ],
        check=True,
        stdin=subprocess.DEVNULL,
    )
    sig_path = Path(f"{path}.sig")
    return sig_path.read_text(encoding="utf-8").strip()


def write_windows_feed(
    *,
    installer_path: Path,
    version: str,
    output_dir: Path,
    notes: str | None = None,
    signer=sign_with_tauri,
) -> Path:
    """Erzeugt eine signierte `windows-feed.json` kompatibel zu `Desktop/core/src/update_feed.rs`."""
    size = installer_path.stat().st_size
    if not 0 < size <= 512 * 1024 * 1024:
        raise RuntimeError("Windows-Installer überschreitet die Updategrenze von 512 MiB")
    digest = sha256_file(installer_path)
    pkg_sig = signer(installer_path)
    url = f"https://github.com/DanielMuellerIR/tag_explosion/releases/download/v{version}/{installer_path.name}"
    payload_obj = {
        "schema": 1,
        "product": "tag-explosion",
        "arch": "x86_64",
        "package": "nsis",
        "version": version,
        "notes": notes or f"Tag Explosion {version}",
        "url": url,
        "size": size,
        "sha256": digest,
        "signature": pkg_sig,
    }
    payload_text = json.dumps(payload_obj, sort_keys=True) + "\n"
    with tempfile.TemporaryDirectory(prefix=".win-feed-", dir=output_dir) as tmp_dir:
        payload_file = Path(tmp_dir) / "manifest.json"
        payload_file.write_text(payload_text, encoding="utf-8", newline="\n")
        env_sig = signer(payload_file)
        envelope = {"payload": payload_text, "signature": env_sig}
        feed_tmp = Path(tmp_dir) / "windows-feed.json"
        feed_tmp.write_text(json.dumps(envelope, indent=2) + "\n", encoding="utf-8", newline="\n")
        feed_dest = output_dir / "windows-feed.json"
        feed_tmp.replace(feed_dest)
    return feed_dest


def package_hashes(output: Path, version: str) -> dict[str, str]:
    """Bindet das spätere Signieren an genau die vier Artefakte des geprüften NSIS-Baus."""
    prefix = f"TagExplosion-{version}-windows-"
    return {
        prefix + suffix: sha256_file(output / (prefix + suffix))
        for suffix in ("x64-setup.exe", "native-sources.zip", "validation-sources.zip", "pdf-validation-sources.zip")
    }


def verify_build_receipt(stage: Path, output: Path, version: str, installer: Path) -> None:
    receipt = stage / ".tagx-build.json"
    if installer != output / f"TagExplosion-{version}-windows-x64-setup.exe" or not receipt.is_file():
        raise RuntimeError("Installer oder Bauprotokoll fehlt im geprüften Paketstand")
    if json.loads(receipt.read_text(encoding="utf-8")) != package_hashes(output, version):
        raise RuntimeError("Installer oder Quellen-ZIP weicht vom geprüften NSIS-Bau ab")


def validate_cli_flags(args) -> None:
    """Verhindert jede Umgehung der Compliance-Bausperre und unsichere Versionsangaben."""
    try:
        verify_mod.validate_version_segment(args.version)
    except verify_mod.WindowsComplianceError as err:
        raise ValueError(str(err)) from err
    if args.skip_validators and (
        args.build_nsis or args.sign_feed or getattr(args, "sign_existing_installer", None)
    ):
        raise ValueError(
            "--skip-validators darf niemals mit --build-nsis, --sign-feed oder --sign-existing-installer kombiniert werden."
        )
    if args.sign_feed and (not args.build_nsis or getattr(args, "sign_existing_installer", None)):
        raise ValueError("--sign-feed erfordert --build-nsis. Für fertige Installer --sign-existing-installer verwenden.")
    if getattr(args, "sign_existing_installer", None) and not getattr(args, "stage", None):
        raise ValueError(
            "--sign-existing-installer erfordert --stage für die verbindliche Compliance-Prüfung vor der Signierung."
        )


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--version", default=(ROOT / "VERSION").read_text(encoding="utf-8").strip())
    parser.add_argument("--swift-bin", type=Path)
    parser.add_argument("--rust-bin", type=Path)
    parser.add_argument("--deps-bin", type=Path)
    parser.add_argument("--swift-runtime", type=Path)
    parser.add_argument("--msvc-runtime", type=Path)
    parser.add_argument("--swift-checkouts", type=Path)
    parser.add_argument("--xrechnung-bundle", type=Path)
    parser.add_argument("--xrechnung-sources", type=Path)
    parser.add_argument("--pdf-bundle", type=Path)
    parser.add_argument("--pdf-sources", type=Path)
    parser.add_argument("--download-cache", type=Path)
    parser.add_argument("--stage", type=Path)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--build-nsis", action="store_true")
    parser.add_argument("--sign-feed", action="store_true")
    parser.add_argument(
        "--sign-existing-installer",
        type=Path,
        help="Prüft Staging + alle drei Quellen-ZIPs erneut und signiert dann den fertigen Installer für windows-feed.json",
    )
    parser.add_argument(
        "--skip-validators",
        action="store_true",
        help="Nur für lokale Layouttests (mit --build-nsis, --sign-feed und --sign-existing-installer unzulässig)",
    )
    args = parser.parse_args()

    try:
        validate_cli_flags(args)
    except ValueError as err:
        raise SystemExit(str(err))

    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)

    # Zweiter Schritt nach etwaiger Authenticode-Signierung: ERST volle Compliance-Prüfung,
    # DANN Minisign + Feed + Prüfsummen!
    if args.sign_existing_installer:
        stage_dir = args.stage.resolve()
        verify_mod.verify_staged_layout(stage_dir, args.version, require_validators=True)
        verify_mod.verify_all_source_zips(stage_dir, output, args.version)
        installer_path = args.sign_existing_installer.resolve()
        verify_build_receipt(stage_dir, output, args.version, installer_path)
        feed_path = write_windows_feed(
            installer_path=installer_path,
            version=args.version,
            output_dir=output,
        )
        verify_mod.verify_windows_feed(feed_path, installer_path, args.version)
        print(f"WINDOWS FEED OK: {feed_path}")
        return 0

    for req_name in ("swift_bin", "rust_bin", "deps_bin", "download_cache", "stage"):
        if getattr(args, req_name) is None:
            raise SystemExit(f"Pflichtparameter fehlt: --{req_name.replace('_', '-')}")

    cache_dir = args.download_cache.resolve()
    downloaded_archives = {
        key: deps_mod.download(filename, url, digest, cache_dir)
        for key, (filename, url, digest) in deps_mod.ARTIFACTS.items()
    }

    stage = stage_layout(
        stage_root=args.stage.resolve(),
        version=args.version,
        swift_bin=args.swift_bin.resolve(),
        rust_bin=args.rust_bin.resolve(),
        deps_bin=args.deps_bin.resolve(),
        swift_runtime_dir=args.swift_runtime.resolve() if args.swift_runtime else None,
        msvc_runtime_dir=args.msvc_runtime.resolve() if args.msvc_runtime else None,
        swift_checkouts_dir=args.swift_checkouts.resolve() if args.swift_checkouts else None,
        xrechnung_bundle=args.xrechnung_bundle.resolve() if args.xrechnung_bundle else None,
        pdf_bundle=args.pdf_bundle.resolve() if args.pdf_bundle else None,
        downloaded_archives=downloaded_archives,
    )

    build_native_sources_zip(args.version, downloaded_archives, output)
    if not args.skip_validators:
        if not args.xrechnung_sources or not args.pdf_sources:
            raise SystemExit("Für vollständige Windows-Distribution fehlen --xrechnung-sources und --pdf-sources")
        zip_directory(
            args.xrechnung_sources.resolve(),
            f"TagExplosion-{args.version}-windows-validation-sources",
            output / f"TagExplosion-{args.version}-windows-validation-sources.zip",
        )
        zip_directory(
            args.pdf_sources.resolve(),
            f"TagExplosion-{args.version}-windows-pdf-validation-sources",
            output / f"TagExplosion-{args.version}-windows-pdf-validation-sources.zip",
        )

    # Verbindliche Compliance-Bausperre VOR dem NSIS-Bau
    verify_mod.verify_staged_layout(stage, args.version, require_validators=not args.skip_validators)
    if args.skip_validators:
        verify_mod.verify_native_sources_zip(
            output / f"TagExplosion-{args.version}-windows-native-sources.zip", args.version
        )
    else:
        verify_mod.verify_all_source_zips(stage, output, args.version)

    installer_path = output / f"TagExplosion-{args.version}-windows-x64-setup.exe"
    if args.build_nsis:
        makensis = shutil.which("makensis")
        if not makensis:
            raise SystemExit("makensis (NSIS) nicht im PATH gefunden")
        subprocess.run(
            [
                makensis,
                "/V2",
                f"/DAPP_VERSION={args.version}",
                f"/DSTAGE_DIR={stage}",
                f"/DOUTPUT_FILE={installer_path}",
                str(SCRIPT_DIR / "installer.nsi"),
            ],
            check=True,
        )
        # Außerhalb des Installationsinhalts im vertrauenswürdigen Build-Arbeitsbereich.
        (stage / ".tagx-build.json").write_text(
            json.dumps(package_hashes(output, args.version), sort_keys=True), encoding="utf-8"
        )
        if args.sign_feed:
            feed_path = write_windows_feed(
                installer_path=installer_path,
                version=args.version,
                output_dir=output,
            )
            verify_mod.verify_windows_feed(feed_path, installer_path, args.version)

    print(f"WINDOWS PACKAGE OK: {output}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
