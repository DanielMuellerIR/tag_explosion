#!/usr/bin/env python3
"""Verbindliche Compliance-Bausperre für die Windows-x64-Distribution von Tag Explosion.

Prüft vollständig ohne externe Plattform-Werkzeuge (plattformunabhängig auf Windows & macOS):
1. PE32+ (x86_64) & echte `RT_MANIFEST`-Ressource (`activeCodePage=UTF-8`, `longPathAware=true`)
   über den Parser aus `scripts/windows/build-swift.py`.
2. PE-Importtabelle: `tagx.exe` und `tagx-engine.exe` müssen `tag.dll` dynamisch importieren
   (TagLib niemals statisch gelinkt — LGPL-2.1-Compliance); alle Nicht-Windows-System-DLLs
   aus den PE-Importen (inkl. zlib, Swift-Runtime, QPDF, libcurl, liblzma) müssen im
   Versionsordner vorliegen.
3. Vollständige Abwesenheit von FFmpeg-Programmen oder FFmpeg-DLLs (Dateinamen & PE-Importe).
4. `THIRD-PARTY-NOTICES.md` + Original-Lizenzhinweise unter `versions/<ver>/legal/`.
5. Alle drei versionsgleichen Quellen-ZIPs:
   - `TagExplosion-<ver>-windows-native-sources.zip` (gepinnte SHA-256 inkl. TagLib 2.3.2)
   - `TagExplosion-<ver>-windows-validation-sources.zip` (KoSIT + Temurin via validation_compliance.py)
   - `TagExplosion-<ver>-windows-pdf-validation-sources.zip` (veraPDF via pdf_validation_compliance.py)
6. Kryptografische Ed25519/BLAKE2b-Minisign-Verifikation von `windows-feed.json` und Installer
   gegen den in `Windows/tauri.conf.json` eingebetteten öffentlichen Schlüssel.
"""
import argparse
import base64
import hashlib
import importlib.util
import json
from pathlib import Path, PurePosixPath
import re
import stat
import struct
import sys
import tempfile
import unicodedata
import xml.etree.ElementTree as ET
import zipfile

SCRIPT_DIR = Path(__file__).resolve().parent
ROOT = SCRIPT_DIR.parent.parent
SCRIPTS_DIR = ROOT / "scripts"
if str(SCRIPTS_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPTS_DIR))

import validation_compliance as kosit_compliance  # noqa: E402
import pdf_validation_compliance as pdf_compliance  # noqa: E402


def _load_build_swift():
    spec = importlib.util.spec_from_file_location("win_build_swift", SCRIPT_DIR / "build-swift.py")
    if spec is None or spec.loader is None:
        raise RuntimeError("scripts/windows/build-swift.py konnte nicht geladen werden")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


_build_swift = _load_build_swift()


class WindowsComplianceError(RuntimeError):
    """Bricht Paketbau oder Auslieferung bei verletzter Compliance-Invariante ab."""


REQUIRED_DLLS = (
    "tag.dll",
    "tag_c.dll",
    "liblzma.dll",
    "libcurl.dll",
    "qpdf30.dll",
)

# Ausschließlich garantierte Windows-OS-/UCRT-System-DLLs (Windows 10/11).
# MSVC-Redist-DLLs (vcruntime140*.dll, msvcp140*.dll, concrt140.dll) sind KEINE
# garantierten OS-Bestandteile und müssen daher app-lokal gebündelt vorliegen!
WINDOWS_SYSTEM_DLLS = {
    "advapi32.dll", "bcrypt.dll", "bcryptprimitives.dll", "cabinet.dll", "cfgmgr32.dll",
    "combase.dll", "comctl32.dll", "comdlg32.dll", "credui.dll", "crypt32.dll",
    "cryptbase.dll", "cryptnet.dll", "d2d1.dll", "d3d11.dll", "dbghelp.dll", "dcomp.dll",
    "dnsapi.dll", "dpapi.dll", "dwmapi.dll", "dwrite.dll", "dxgi.dll", "gdi32.dll",
    "gdiplus.dll", "imm32.dll", "iphlpapi.dll", "kernel32.dll", "kernelbase.dll", "mpr.dll",
    "msimg32.dll", "msvcrt.dll", "mswsock.dll", "ncrypt.dll", "netapi32.dll", "normaliz.dll",
    "ntdll.dll", "ntmarta.dll", "ole32.dll", "oleacc.dll", "oleaut32.dll", "opengl32.dll",
    "powrprof.dll", "profapi.dll", "propsys.dll", "psapi.dll", "rpcrt4.dll",
    "runtimeobject.dll", "secur32.dll", "setupapi.dll", "shcore.dll", "shell32.dll",
    "shlwapi.dll", "sspicli.dll", "ucrtbase.dll", "uiautomationcore.dll", "urlmon.dll",
    "user32.dll", "userenv.dll", "usp10.dll", "uxtheme.dll", "version.dll",
    "windowscodecs.dll", "winhttp.dll", "wininet.dll", "winmm.dll", "winspool.drv", "winsqlite3.dll",
    "wintrust.dll", "wldap32.dll", "ws2_32.dll", "wtsapi32.dll",
}

REQUIRED_LEGAL_COMPONENTS = ("taglib", "curl", "zlib", "utfcpp", "xz", "qpdf", "inter")
REQUIRED_SWIFT_LEGAL_PACKAGES = ("ZIPFoundation", "swift-argument-parser")
SAFE_VERSION_RE = re.compile(r"(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)")


def validate_version_segment(version: str) -> str:
    if (
        not isinstance(version, str)
        or not version
        or len(version) > 48
        or ".." in version
        or "/" in version
        or "\\" in version
        or ":" in version
        or not SAFE_VERSION_RE.fullmatch(version)
        or any(int(part) >= 2**64 for part in version.split("."))
    ):
        raise WindowsComplianceError(f"Ungültige Versionskennung: {version!r}")
    return version

# Gepinnte Quellarchive aus scripts/windows/build-deps.py (müssen im native-sources-ZIP liegen).
PINNED_NATIVE_SOURCES = {
    "zlib-1.4.tar.gz": "02dd159783677a749c04adbdd02b55b8a2bcc7e054f51b76b549199a916ad584",
    "utfcpp-5.0.1.tar.gz": "e9f2bf7fa5f6a0729cbdb9084658951a05016962c223924b956b1f0f1f607942",
    "taglib-2.3.2.tar.gz": "3ca2d8afaa7f1cf7f6ed10e511ebc368bfacd6dcaa3dbfa690b89e502e8963dc",
    "xz-5.8.5.tar.gz": "7393bd41ebac79c9817547f27b599a55db5574978f5902453f5a9e6665fec789",
    "curl-8.24.0.tar.gz": "879678355aba249bff88332d297dae28c606dbd435720faa52d166c2abf15ef4",
}

FORBIDDEN_DECODER_RE = re.compile(
    r"^(?:ffmpeg|ffprobe|ffplay|(?:lib)?(?:avcodec|avdevice|avfilter|avformat|avutil|postproc|swresample|swscale))"
    r"(?:[.\-_0-9].*)?(?:\.exe|\.dll)?$",
    re.IGNORECASE,
)


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        while chunk := stream.read(1024 * 1024):
            digest.update(chunk)
    return digest.hexdigest()


def is_windows_system_dll(dll_name: str) -> bool:
    lower = dll_name.lower()
    return (
        lower in WINDOWS_SYSTEM_DLLS
        or lower.startswith("api-ms-win-")
        or lower.startswith("ext-ms-win-")
    )


def verify_host_version(path: Path, version: str) -> None:
    """Tauri bettet die Updateversion als VS_FIXEDFILEINFO in RT_VERSION ein."""
    raw = path.read_bytes()
    sections, dirs = _build_swift._parse_pe32_plus(raw, path.name)
    info = _build_swift._pe_resource(raw, sections, dirs, 16)  # RT_VERSION
    key = "VS_VERSION_INFO\0".encode("utf-16le")
    offset = (6 + len(key) + 3) & ~3
    if not info or len(info) < offset + 52 or info[6:6 + len(key)] != key:
        raise WindowsComplianceError("Windows-Host ohne gültige Versionsressource")
    signature, _, _, _, high, low = struct.unpack_from("<6I", info, offset)
    actual = f"{high >> 16}.{high & 0xffff}.{low >> 16}"
    if signature != 0xFEEF04BD or low & 0xffff or actual != version:
        raise WindowsComplianceError(f"Windows-Hostversion {actual} passt nicht zur Paketversion {version}")


def parse_pe_info(path: Path) -> tuple[int, list[str], bytes | None]:
    """Liest PE32+-Maschinentyp, importierte DLLs und echte RT_MANIFEST-Ressource."""
    raw = path.read_bytes()
    if len(raw) < 0x40 or raw[:2] != b"MZ":
        raise WindowsComplianceError(f"Keine gültige PE-Datei (MZ fehlt): {path}")
    pe_offset = struct.unpack_from("<I", raw, 0x3C)[0]
    if pe_offset + 24 > len(raw) or raw[pe_offset : pe_offset + 4] != b"PE\x00\x00":
        raise WindowsComplianceError(f"Ungültige PE-Signatur: {path}")
    machine = struct.unpack_from("<H", raw, pe_offset + 4)[0]
    try:
        sections, data_dirs = _build_swift._parse_pe32_plus(raw, path.name)
    except RuntimeError as err:
        raise WindowsComplianceError(str(err)) from err
    imports = sorted(_build_swift._pe_imported_dlls(raw, sections, data_dirs))
    manifest_bytes = _build_swift._pe_manifest_xml(raw, sections, data_dirs)
    return machine, imports, manifest_bytes


def verify_pe_manifest(path: Path, manifest_bytes: bytes | None) -> None:
    if not manifest_bytes:
        raise WindowsComplianceError(f"Eingebettete RT_MANIFEST-Ressource fehlt in {path.name}")
    try:
        root = ET.fromstring(manifest_bytes.decode("utf-8-sig").lstrip())
    except (UnicodeDecodeError, ET.ParseError) as err:
        raise WindowsComplianceError(f"Ungültiges RT_MANIFEST-XML in {path.name}: {err}") from err
    active_code_page = None
    long_path_aware = None
    for elem in root.iter():
        local = elem.tag.rsplit("}", 1)[-1]
        text = (elem.text or "").strip()
        if local == "activeCodePage":
            active_code_page = text
        elif local == "longPathAware":
            long_path_aware = text.lower()
    if active_code_page != "UTF-8":
        raise WindowsComplianceError(
            f"UTF-8 activeCodePage-Manifest fehlt in {path.name} (gefunden: {active_code_page!r})"
        )
    if long_path_aware != "true":
        raise WindowsComplianceError(
            f"longPathAware-Manifest fehlt in {path.name} (gefunden: {long_path_aware!r})"
        )


def verify_legal_directory(ver_dir: Path) -> dict:
    """Prüft Projektlizenz, Drittanbieterhinweise und Original-Lizenztexte im Paket."""
    license_file = ver_dir / "LICENSE"
    expected_license = (ROOT / "LICENSE").read_bytes().replace(b"\r\n", b"\n")
    if (
        license_file.is_symlink()
        or not license_file.is_file()
        or not expected_license
        or license_file.read_bytes().replace(b"\r\n", b"\n") != expected_license
    ):
        raise WindowsComplianceError("Mitgelieferte Projektlizenz LICENSE fehlt oder weicht vom Repo-Stand ab")

    notices = ver_dir / "THIRD-PARTY-NOTICES.md"
    repo_notices = ROOT / "THIRD-PARTY-NOTICES.md"
    if not notices.is_file():
        raise WindowsComplianceError("THIRD-PARTY-NOTICES.md fehlt im Versionsordner")
    notices_text = notices.read_text(encoding="utf-8")
    if "## Windows-Distribution" not in notices_text or PINNED_NATIVE_SOURCES["taglib-2.3.2.tar.gz"] not in notices_text:
        raise WindowsComplianceError("THIRD-PARTY-NOTICES.md enthält keinen aktuellen Windows-Distribution-Abschnitt")
    if "### libcurl" not in notices_text:
        raise WindowsComplianceError("THIRD-PARTY-NOTICES.md enthält keinen vollständigen libcurl-Lizenztext")
    if repo_notices.is_file() and notices.read_bytes().replace(b"\r\n", b"\n") != repo_notices.read_bytes().replace(b"\r\n", b"\n"):
        raise WindowsComplianceError("Mitgelieferte THIRD-PARTY-NOTICES.md weicht vom Repo-Stand ab")

    legal_dir = ver_dir / "legal"
    comp_file = legal_dir / "components.json"
    if not comp_file.is_file():
        raise WindowsComplianceError("Original-Lizenzinventar versions/<ver>/legal/components.json fehlt")
    inventory = json.loads(comp_file.read_text(encoding="utf-8"))
    if inventory.get("schemaVersion") != 1:
        raise WindowsComplianceError("Ungültige components.json-Schema-Version unter legal/")
    for comp in REQUIRED_LEGAL_COMPONENTS:
        comp_dir = legal_dir / comp
        files = [p for p in comp_dir.rglob("*") if p.is_file()] if comp_dir.is_dir() else []
        if not files:
            raise WindowsComplianceError(f"Original-Lizenzhinweis für Komponente '{comp}' fehlt unter legal/{comp}/")
    inter_license = legal_dir / "inter/OFL.txt"
    expected_inter_license = ROOT / "Windows/frontend/fonts/OFL.txt"
    if not inter_license.is_file() or inter_license.read_bytes().replace(b"\r\n", b"\n") != (
        expected_inter_license.read_bytes().replace(b"\r\n", b"\n")
    ):
        raise WindowsComplianceError("Mitgelieferter Inter-Lizenztext weicht vom Original im Repo ab")

    # Swift- und Rust-Lizenzinventar verbindlich erzwingen
    swift_entries = inventory.get("swift", [])
    swift_names = {entry.get("package") for entry in swift_entries if isinstance(entry, dict)}
    for pkg in REQUIRED_SWIFT_LEGAL_PACKAGES:
        pkg_dir = legal_dir / "swift" / pkg
        pkg_files = [p for p in pkg_dir.rglob("*") if p.is_file()] if pkg_dir.is_dir() else []
        if pkg not in swift_names or not pkg_files:
            raise WindowsComplianceError(f"Swift-Lizenzhinweis für '{pkg}' fehlt unter legal/swift/{pkg}/")

    rust_entries = inventory.get("rust", [])
    if not isinstance(rust_entries, list) or len(rust_entries) == 0:
        raise WindowsComplianceError("Rust-Lizenzinventar unter legal/components.json ist leer")
    for pkg in rust_entries:
        if not isinstance(pkg, dict) or not pkg.get("license") or int(pkg.get("notices", 0)) < 1:
            raise WindowsComplianceError(
                f"Rust-Paket ohne Lizenzhinweis im Inventar: {pkg.get('name') if isinstance(pkg, dict) else pkg}"
            )
        crate = f"{pkg.get('name')}-{pkg.get('version')}"
        crate_dir = legal_dir / "rust" / crate
        if "/" in crate or "\\" in crate or sum(p.is_file() for p in crate_dir.rglob("*")) < int(pkg["notices"]):
            raise WindowsComplianceError(f"Unvollständige Rust-Lizenzhinweise für {crate}")

    return {
        "components": len(REQUIRED_LEGAL_COMPONENTS),
        "swiftPackages": len(REQUIRED_SWIFT_LEGAL_PACKAGES),
        "rustPackages": len(rust_entries),
    }


def verify_embedded_inventories(ver_dir: Path) -> None:
    """Erkennt alte Swift-Produkte trotz korrekter Inventare im Staging."""
    for bundle in ("xrechnung", "pdf"):
        policy = ver_dir / "validators" / bundle / "legal" / "components.lock.json"
        if not policy.is_file():
            raise WindowsComplianceError(f"Validatorinventar fehlt: {policy}")
        fingerprint = sha256_file(policy).encode("ascii")
        for name in ("tagx.exe", "tagx-engine.exe"):
            if fingerprint not in (ver_dir / name).read_bytes():
                raise WindowsComplianceError(f"{name} enthält nicht den aktuellen Prüfwert für {bundle}")


def verify_build_paths(binary: Path, *, own_program: bool) -> None:
    """Prüft alle PE-Dateien auf lokale Pfade, eigene EXEs auch auf fremde Benutzerpfade."""
    data = binary.read_bytes().lower()
    # Windows-Ressourcen verwenden UTF-16LE, Rust- und Swift-Diagnosen UTF-8.
    # Keinen gefundenen Pfad in die Ausgabe des Release-Jobs übernehmen.
    # Fremde Laufzeiten können legitime Pfade der Hersteller-CI enthalten.
    prefixes = [p.as_posix().rstrip("/") + "/" for p in (ROOT, Path.home()) if p.parent != p]
    if own_program:
        prefixes.extend(("/users/", "/home/"))
    for prefix in prefixes:
        for spelling in (prefix, prefix.replace("/", "\\")):
            for encoding in ("utf-8", "utf-16le"):
                if spelling.encode(encoding).lower() in data:
                    raise WindowsComplianceError(f"{binary.name} enthält einen lokalen Build-Pfad")


def verify_package_inventory(folder: Path, version: str) -> None:
    inventory = folder / ".tagx-files.json"
    if inventory.is_symlink() or not inventory.is_file() or inventory.stat().st_size > 4 * 1024 * 1024:
        raise WindowsComplianceError(f"Paketinventar fehlt oder ist ungültig: {inventory}")

    def mapping(pairs):
        result = dict(pairs)
        if len(result) != len(pairs):
            raise WindowsComplianceError("Paketinventar enthält doppelte Pfade")
        return result

    try:
        recorded = json.loads(inventory.read_text(encoding="utf-8"), object_pairs_hook=mapping)
    except (ValueError, UnicodeError) as error:
        raise WindowsComplianceError(f"Paketinventar nicht lesbar: {inventory}") from error

    files = {}
    folders = set()
    for entry in folder.rglob("*"):
        if entry.is_symlink() or getattr(entry, "is_junction", lambda: False)():
            raise WindowsComplianceError(f"Verweis im Versionspaket: {entry}")
        if entry.is_dir():
            folders.add(entry)
        elif entry != inventory:
            if not entry.is_file():
                raise WindowsComplianceError(f"Unzulässiger Dateityp im Versionspaket: {entry}")
            files[entry.relative_to(folder).as_posix()] = sha256_file(entry)
    parents = {parent for name in files for parent in (folder / name).parents if folder in parent.parents}
    marker = hashlib.sha256(f"{version}\n".encode()).hexdigest()
    if recorded != files or folders != parents or files.get(".tagx-version-marker") != marker:
        raise WindowsComplianceError(f"Paketinventar stimmt nicht mit dem Versionsbaum überein: {inventory}")


def verify_staged_layout(stage_root: Path, version: str, *, require_validators: bool = True) -> dict:
    """Prüft das gestagte Installationslayout vor NSIS-Bau oder Auslieferung."""
    validate_version_segment(version)
    ver_dir = stage_root / "versions" / version
    if not ver_dir.is_dir():
        raise WindowsComplianceError(f"Versionsverzeichnis fehlt: {ver_dir}")

    launcher = stage_root / "launcher.exe"
    cli_shim = stage_root / "bin" / "tagx.exe"
    gui_exe = ver_dir / "TagExplosion.exe"
    engine_exe = ver_dir / "tagx-engine.exe"
    cli_exe = ver_dir / "tagx.exe"

    own_programs = (launcher, cli_shim, gui_exe, engine_exe, cli_exe)
    for exe in own_programs:
        if not exe.is_file():
            raise WindowsComplianceError(f"Erforderliche Windows-Binary fehlt: {exe}")
        machine, imports, manifest_bytes = parse_pe_info(exe)
        if machine != 0x8664:
            raise WindowsComplianceError(f"{exe.name} ist kein Windows-x64-PE (machine={hex(machine)})")
        verify_pe_manifest(exe, manifest_bytes)
        for dll in imports:
            if FORBIDDEN_DECODER_RE.fullmatch(dll):
                raise WindowsComplianceError(f"Verbotener FFmpeg-Import ({dll}) in {exe.name}")

    verify_host_version(gui_exe, version)

    # Verbindliche LGPL-2.1-Invariante: tagx.exe & tagx-engine.exe MÜSSEN tag.dll dynamisch importieren!
    for core_exe in (cli_exe, engine_exe):
        _, imports, _ = parse_pe_info(core_exe)
        if "tag.dll" not in imports:
            raise WindowsComplianceError(
                f"{core_exe.name} importiert tag.dll nicht dynamisch (Imports: {', '.join(imports)})"
            )

    # Erforderliche gepinnte DLLs
    missing_dlls = [dll for dll in REQUIRED_DLLS if not (ver_dir / dll).is_file()]
    if missing_dlls:
        raise WindowsComplianceError(f"Fehlende dynamische DLLs in {ver_dir}: {', '.join(missing_dlls)}")

    # Vollständiger FFmpeg-Scan + Prüfung, dass ALLE importierten Nicht-System-DLLs
    # (inkl. MSVC-Runtime, zlib, Swift-Runtime, QPDF, libcurl, liblzma) im jeweiligen
    # Zielverzeichnis (versions/<ver>/, Stammordner für launcher.exe, bin/ für tagx.exe) vorliegen.
    validators_dir = (ver_dir / "validators").resolve()
    dlls_by_dir: dict[Path, set[str]] = {}
    scanned_pe = 0
    for item in stage_root.rglob("*"):
        if FORBIDDEN_DECODER_RE.fullmatch(item.name):
            raise WindowsComplianceError(
                f"FFmpeg-Bestandteil im Windows-Paket verboten: {item.relative_to(stage_root)}"
            )
        if item.is_file() and item.suffix.lower() in (".exe", ".dll"):
            verify_build_paths(item, own_program=item in own_programs)
            _, imports, _ = parse_pe_info(item)
            scanned_pe += 1
            for dll in imports:
                if FORBIDDEN_DECODER_RE.fullmatch(dll):
                    raise WindowsComplianceError(
                        f"Verbotener FFmpeg-Import ({dll}) in {item.relative_to(stage_root)}"
                    )
            resolved = item.resolve()
            if validators_dir not in resolved.parents:
                parent = resolved.parent
                if parent not in dlls_by_dir:
                    dlls_by_dir[parent] = {
                        p.name.lower() for p in parent.iterdir() if p.is_file() and p.suffix.lower() == ".dll"
                    }
                sibling_dlls = dlls_by_dir[parent]
                missing_runtime = [
                    dll for dll in imports if not is_windows_system_dll(dll) and dll not in sibling_dlls
                ]
                if missing_runtime:
                    raise WindowsComplianceError(
                        f"Fehlende dynamische Laufzeit-/Bibliotheks-DLL(s) für {item.relative_to(stage_root)}: {', '.join(missing_runtime)}"
                    )

    legal_res = verify_legal_directory(ver_dir)

    if require_validators:
        verify_embedded_inventories(ver_dir)
        for rel in (
            "validators/xrechnung/validator.jar",
            "validators/xrechnung/runtime/bin/java.exe",
            "validators/pdf/validator.jar",
        ):
            if not (ver_dir / rel).is_file():
                raise WindowsComplianceError(f"Gebündelter Validator-Bestandteil fehlt: {rel}")

    verify_package_inventory(ver_dir, version)

    return {"version": version, "scannedPEFiles": scanned_pe, "dynamicTagLib": True, "legal": legal_res}


def safe_unpack_zip(archive: Path, destination: Path) -> Path:
    with zipfile.ZipFile(archive) as zf:
        entries = zf.infolist()
        if len(entries) > 12_000 or sum(item.file_size for item in entries) > 640 * 1024 * 1024:
            raise WindowsComplianceError(f"Quellen-ZIP überschreitet Verpackungsgrenzen: {archive.name}")
        seen = set()
        for item in entries:
            path = PurePosixPath(item.filename)
            norm = unicodedata.normalize("NFC", item.filename.rstrip("/")).casefold()
            mode = item.external_attr >> 16
            if (
                path.is_absolute()
                or ".." in path.parts
                or "\\" in item.filename
                or not path.parts
                or "__MACOSX" in path.parts
                or norm in seen
                or stat.S_ISLNK(mode)
                or stat.S_IFMT(mode) not in (0, stat.S_IFREG, stat.S_IFDIR)
            ):
                raise WindowsComplianceError(
                    f"Unsicherer oder doppelter ZIP-Eintrag in {archive.name}: {item.filename}"
                )
            seen.add(norm)
        zf.extractall(destination)
    roots = list(destination.iterdir())
    if len(roots) != 1 or not roots[0].is_dir():
        raise WindowsComplianceError(f"Quellen-ZIP benötigt genau ein Stammverzeichnis: {archive.name}")
    return roots[0]


def verify_native_sources_zip(archive: Path, version: str) -> dict:
    if not archive.is_file():
        raise WindowsComplianceError(f"Verpflichtendes natives Quellen-ZIP fehlt: {archive.name}")
    with tempfile.TemporaryDirectory(prefix="tagx-win-src-") as tmp:
        root = safe_unpack_zip(archive, Path(tmp))
        manifest_path = root / "windows-native-manifest.json"
        if not manifest_path.is_file():
            raise WindowsComplianceError("windows-native-manifest.json fehlt im nativen Quellen-ZIP")
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        if manifest.get("schemaVersion") != 1 or manifest.get("version") != version:
            raise WindowsComplianceError("windows-native-manifest.json passt nicht zur Release-Version")
        artifacts_dir = root / "artifacts"
        verified = {}
        for filename, expected_sha in PINNED_NATIVE_SOURCES.items():
            candidate = artifacts_dir / filename
            if not candidate.is_file():
                raise WindowsComplianceError(f"Gepinntes Quellarchiv fehlt in {archive.name}: {filename}")
            actual = sha256_file(candidate)
            if actual != expected_sha:
                raise WindowsComplianceError(
                    f"SHA-256-Abweichung für {filename}: erwartet {expected_sha}, erhalten {actual}"
                )
            verified[filename] = actual
        if not (root / "THIRD-PARTY-NOTICES.md").is_file():
            raise WindowsComplianceError("THIRD-PARTY-NOTICES.md fehlt im nativen Quellen-ZIP")
        return {"archive": archive.name, "verifiedSources": len(verified)}


def verify_all_source_zips(stage_root: Path, artifacts_dir: Path, version: str) -> dict:
    """Prüft alle drei verpflichtenden versionsgleichen Windows-Quellen-ZIPs."""
    ver_dir = stage_root / "versions" / version
    native_zip = artifacts_dir / f"TagExplosion-{version}-windows-native-sources.zip"
    kosit_zip = artifacts_dir / f"TagExplosion-{version}-windows-validation-sources.zip"
    pdf_zip = artifacts_dir / f"TagExplosion-{version}-windows-pdf-validation-sources.zip"

    native_res = verify_native_sources_zip(native_zip, version)

    if not kosit_zip.is_file():
        raise WindowsComplianceError(f"Verpflichtendes KoSIT-Quellen-ZIP fehlt: {kosit_zip.name}")
    if not pdf_zip.is_file():
        raise WindowsComplianceError(f"Verpflichtendes veraPDF-Quellen-ZIP fehlt: {pdf_zip.name}")

    with tempfile.TemporaryDirectory(prefix="tagx-win-val-") as tmp_kosit:
        kosit_sources = safe_unpack_zip(kosit_zip, Path(tmp_kosit))
        try:
            kosit_res = kosit_compliance.verify(ver_dir / "validators" / "xrechnung", kosit_sources)
        except kosit_compliance.ComplianceError as err:
            raise WindowsComplianceError(f"KoSIT-Compliance fehlgeschlagen: {err}") from err

    with tempfile.TemporaryDirectory(prefix="tagx-win-pdf-") as tmp_pdf:
        pdf_sources = safe_unpack_zip(pdf_zip, Path(tmp_pdf))
        try:
            pdf_res = pdf_compliance.verify(ver_dir / "validators" / "pdf", pdf_sources)
        except kosit_compliance.ComplianceError as err:
            raise WindowsComplianceError(f"veraPDF-Compliance fehlgeschlagen: {err}") from err

    return {"native": native_res, "xrechnung": kosit_res, "pdf": pdf_res}


# ===== Reine Python-Ed25519/Minisign-Verifikation (RFC 8032, plattformunabhängig) =====

_ED_P = 2**255 - 19
_ED_L = 2**252 + 27742317777372353535851937790883648493
_ED_D = (-121665 * pow(121666, _ED_P - 2, _ED_P)) % _ED_P
_ED_I = pow(2, (_ED_P - 1) // 4, _ED_P)


def _ed_xrecover(y: int) -> int:
    xx = (y * y - 1) * pow(_ED_D * y * y + 1, _ED_P - 2, _ED_P) % _ED_P
    x = pow(xx, (_ED_P + 3) // 8, _ED_P)
    if (x * x - xx) % _ED_P != 0:
        x = (x * _ED_I) % _ED_P
    if (x * x - xx) % _ED_P != 0:
        raise ValueError("Kein gültiger Ed25519-Kurvenpunkt")
    return x


def _ed_decode_point(enc: bytes) -> tuple[int, int, int, int]:
    if len(enc) != 32:
        raise ValueError("Ungültige Ed25519-Punktlänge")
    y = int.from_bytes(enc, "little") & ((1 << 255) - 1)
    if y >= _ED_P:
        raise ValueError("Ed25519 y >= p")
    sign = (enc[31] >> 7) & 1
    x = _ed_xrecover(y)
    if x == 0 and sign:
        raise ValueError("Ungültige Ed25519-Punktcodierung")
    if (x & 1) != sign:
        x = _ED_P - x
    return (x, y, 1, (x * y) % _ED_P)


def _ed_add(p1: tuple[int, int, int, int], p2: tuple[int, int, int, int]) -> tuple[int, int, int, int]:
    x1, y1, z1, t1 = p1
    x2, y2, z2, t2 = p2
    a = ((y1 - x1) * (y2 - x2)) % _ED_P
    b = ((y1 + x1) * (y2 + x2)) % _ED_P
    c = (2 * _ED_D * t1 * t2) % _ED_P
    d = (2 * z1 * z2) % _ED_P
    e = (b - a) % _ED_P
    f = (d - c) % _ED_P
    g = (d + c) % _ED_P
    h = (b + a) % _ED_P
    return ((e * f) % _ED_P, (g * h) % _ED_P, (f * g) % _ED_P, (e * h) % _ED_P)


def _ed_scalarmult(pt: tuple[int, int, int, int], n: int) -> tuple[int, int, int, int]:
    acc = (0, 1, 1, 0)
    cur = pt
    while n > 0:
        if n & 1:
            acc = _ed_add(acc, cur)
        cur = _ed_add(cur, cur)
        n >>= 1
    return acc


_ED_BY = (4 * pow(5, _ED_P - 2, _ED_P)) % _ED_P
_ED_BX = _ed_xrecover(_ED_BY)
if _ED_BX & 1:
    _ED_BX = _ED_P - _ED_BX
_ED_BASE = (_ED_BX, _ED_BY, 1, (_ED_BX * _ED_BY) % _ED_P)


def _ed25519_verify(public_key: bytes, message: bytes, signature: bytes) -> bool:
    if len(public_key) != 32 or len(signature) != 64:
        return False
    s = int.from_bytes(signature[32:], "little")
    if s >= _ED_L:
        return False
    try:
        a_pt = _ed_decode_point(public_key)
        r_pt = _ed_decode_point(signature[:32])
    except ValueError:
        return False
    h = int.from_bytes(hashlib.sha512(signature[:32] + public_key + message).digest(), "little") % _ED_L
    lhs = _ed_scalarmult(_ED_BASE, s)
    rhs = _ed_add(r_pt, _ed_scalarmult(a_pt, h))
    return (lhs[0] * rhs[2] - rhs[0] * lhs[2]) % _ED_P == 0 and (lhs[1] * rhs[2] - rhs[1] * lhs[2]) % _ED_P == 0


def default_windows_pubkey() -> str:
    conf = json.loads((ROOT / "Windows/tauri.conf.json").read_text(encoding="utf-8"))
    key = conf.get("plugins", {}).get("updater", {}).get("pubkey", "")
    if not isinstance(key, str) or not key.strip():
        raise WindowsComplianceError("Öffentlicher Minisign-Schlüssel fehlt in Windows/tauri.conf.json")
    return key.strip()


def verify_minisign_bytes(data: bytes, signature_b64: str, pubkey_b64: str) -> None:
    """Verifiziert eine Base64-kodierte Minisign-Signatur (Prehashed ED oder Legacy Ed) kryptografisch."""
    try:
        key_lines = base64.b64decode(pubkey_b64.strip(), validate=True).decode("utf-8").splitlines()
        key_raw = base64.b64decode(key_lines[1], validate=True)
        sig_lines = base64.b64decode(signature_b64.strip(), validate=True).decode("utf-8").splitlines()
        sig_raw = base64.b64decode(sig_lines[1], validate=True)
        global_sig = base64.b64decode(sig_lines[3], validate=True)
    except Exception as err:
        raise WindowsComplianceError(f"Ungültiges Minisign-Format: {err}") from err

    if (
        len(key_raw) != 42
        or key_raw[:2] != b"Ed"
        or len(sig_raw) != 74
        or sig_raw[:2] not in (b"ED", b"Ed")
        or key_raw[2:10] != sig_raw[2:10]
        or len(sig_lines) < 4
        or not sig_lines[2].startswith("trusted comment: ")
    ):
        raise WindowsComplianceError("Minisign-Schlüsselkennung oder Kopfzeile stimmt nicht überein")

    pub_ed = key_raw[10:]
    raw_sig = sig_raw[10:]
    trusted_comment = sig_lines[2][len("trusted comment: ") :].encode("utf-8")
    payload_to_verify = hashlib.blake2b(data).digest() if sig_raw[:2] == b"ED" else data

    if not _ed25519_verify(pub_ed, payload_to_verify, raw_sig):
        raise WindowsComplianceError("Kryptografische Minisign-Nutzlastsignatur ungültig")
    if not _ed25519_verify(pub_ed, raw_sig + trusted_comment, global_sig):
        raise WindowsComplianceError("Kryptografische Minisign-Kommentarsignatur ungültig")


def verify_windows_feed(
    feed_path: Path, installer_path: Path, version: str, *, pubkey: str | None = None
) -> dict:
    """Prüft Struktur, URL-Bindung, Größe, SHA-256 UND beide Minisign-Signaturen von `windows-feed.json`."""
    validate_version_segment(version)
    if not feed_path.is_file():
        raise WindowsComplianceError(f"windows-feed.json fehlt: {feed_path}")
    if not installer_path.is_file():
        raise WindowsComplianceError(f"Windows-Installer fehlt: {installer_path}")
    key = pubkey or default_windows_pubkey()
    envelope = json.loads(feed_path.read_text(encoding="utf-8"))
    if not isinstance(envelope.get("payload"), str) or not isinstance(envelope.get("signature"), str):
        raise WindowsComplianceError("windows-feed.json benötigt signierten payload/signature-Umschlag")
    # 1. Signatur des Feed-Umschlags kryptografisch gegen den Pubkey prüfen
    verify_minisign_bytes(envelope["payload"].encode("utf-8"), envelope["signature"], key)

    data = json.loads(envelope["payload"])
    expected_url = (
        f"https://github.com/DanielMuellerIR/tag_explosion/releases/download/v{version}/"
        f"TagExplosion-{version}-windows-x64-setup.exe"
    )
    installer_bytes = installer_path.read_bytes()
    actual_sha = hashlib.sha256(installer_bytes).hexdigest()
    actual_size = len(installer_bytes)
    if (
        data.get("schema") != 1
        or data.get("product") != "tag-explosion"
        or data.get("arch") != "x86_64"
        or data.get("package") != "nsis"
        or data.get("version") != version
        or data.get("url") != expected_url
        or data.get("size") != actual_size
        or data.get("sha256") != actual_sha
        or not isinstance(data.get("signature"), str)
    ):
        raise WindowsComplianceError("windows-feed.json Metadaten passen nicht zum Installer")

    # 2. Signatur des Installers selbst kryptografisch gegen denselben Pubkey prüfen
    verify_minisign_bytes(installer_bytes, data["signature"], key)
    return {"version": version, "size": actual_size, "sha256": actual_sha, "signatureVerified": True}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--stage", type=Path, required=True, help="Gestagtes Installationsverzeichnis")
    parser.add_argument("--version", default=(ROOT / "VERSION").read_text(encoding="utf-8").strip())
    parser.add_argument("--artifacts", type=Path, help="Verzeichnis mit den drei Quellen-ZIPs")
    parser.add_argument(
        "--skip-validators",
        action="store_true",
        help="Nur lokale Layout-/PE-/TagLib-Prüfung ohne Validator-Bundles (nie für Releases)",
    )
    parser.add_argument("--feed", type=Path, help="Optional: windows-feed.json gegen Installer prüfen")
    parser.add_argument("--installer", type=Path, help="Optional: Installer-EXE für Feed-Prüfung")
    args = parser.parse_args()

    try:
        report = {
            "layout": verify_staged_layout(
                args.stage.resolve(),
                args.version,
                require_validators=not args.skip_validators,
            )
        }
        if args.artifacts:
            if args.skip_validators:
                report["sources"] = verify_native_sources_zip(
                    args.artifacts.resolve() / f"TagExplosion-{args.version}-windows-native-sources.zip",
                    args.version,
                )
            else:
                report["sources"] = verify_all_source_zips(
                    args.stage.resolve(),
                    args.artifacts.resolve(),
                    args.version,
                )
        if args.feed and args.installer:
            report["feed"] = verify_windows_feed(
                args.feed.resolve(),
                args.installer.resolve(),
                args.version,
            )
        print(json.dumps(report, indent=2))
        return 0
    except (WindowsComplianceError, OSError, ValueError, KeyError) as err:
        print(f"Windows-Compliance-Prüfung fehlgeschlagen: {err}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
