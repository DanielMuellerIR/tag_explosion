#!/usr/bin/env python3
"""Baut und testet Tag Explosion (Swift Core, CLI, Engine) unter Windows x64.

Erzwingt `--build-system native --triple x86_64-unknown-windows-msvc`, bettet
`scripts/windows/tagx.manifest` (`activeCodePage=UTF-8`, `longPathAware=true`)
über `mt.exe` in alle erzeugten `.exe`-Binaries ein und stellt die gepinnten
DLLs neben die Ausgaben.
"""
import argparse
import os
from pathlib import Path
import shutil
import struct
import subprocess
import xml.etree.ElementTree as ET


def find_mt() -> str:
    mt = shutil.which("mt.exe") or shutil.which("mt")
    if mt:
        return mt
    kits_root = Path(r"C:\Program Files (x86)\Windows Kits\10\bin")
    if kits_root.exists():
        candidates = sorted(kits_root.glob("10.*/x64/mt.exe"), reverse=True)
        if candidates:
            return str(candidates[0])
    raise RuntimeError("mt.exe (Windows SDK) nicht gefunden")


def swift_flags(deps: Path, configuration: str, jobs: int) -> list[str]:
    include = deps / "include"
    taglib_include = include / "taglib"
    lib = deps / "lib"
    flags = [
        "--build-system", "native",
        "-c", configuration,
        "--triple", "x86_64-unknown-windows-msvc",
        "-j", str(jobs),
        "-Xcc", f"-I{include}",
        "-Xcc", f"-I{taglib_include}",
        "-Xcxx", f"-I{include}",
        "-Xcxx", f"-I{taglib_include}",
        "-Xlinker", f"-L{lib}",
    ]

    if configuration == "release":
        # SwiftPM aktiviert auch im optimierten Build Debug-Informationen.
        # Dateinamen stecken außerdem in Diagnosen und im C++-Shim.
        flags += ["-Xswiftc", "-gnone"]
        for root, alias in ((Path.home(), "Z:/tools"), (Path(__file__).resolve().parents[2], "Z:/src"),
                            (deps, "Z:/deps")):
            mapping = f"{root}={alias}"
            flags += [
                "-Xswiftc", "-file-prefix-map", "-Xswiftc", mapping,
                "-Xswiftc", "-debug-prefix-map", "-Xswiftc", mapping,
                "-Xcc", f"-ffile-prefix-map={mapping}", "-Xcxx", f"-ffile-prefix-map={mapping}",
            ]
    return flags


def stage_dlls(deps: Path, bin_dir: Path) -> None:
    src_bin = deps / "bin"
    if not src_bin.exists():
        raise RuntimeError(f"DLL-Verzeichnis fehlt: {src_bin}")
    for dll in src_bin.glob("*.dll"):
        target = bin_dir / dll.name
        if not target.exists():
            shutil.copy2(dll, target)
            continue
        src_stat = dll.stat()
        dst_stat = target.stat()
        if src_stat.st_size != dst_stat.st_size or src_stat.st_mtime_ns != dst_stat.st_mtime_ns:
            shutil.copy2(dll, target)


def embed_manifests(mt: str, manifest: Path, bin_dir: Path, names: list[str], *, required: set[str] | None = None) -> None:
    required = required or set()
    for name in names:
        exe = bin_dir / name
        if not exe.exists():
            if name in required:
                raise RuntimeError(f"Erwartetes Windows-Binary fehlt: {exe}")
            continue
        subprocess.run(
            [mt, "-nologo", "-manifest", str(manifest), f"-outputresource:{exe};#1"],
            check=True,
        )


def _parse_pe32_plus(raw: bytes, name: str) -> tuple[list[tuple[int, int, int]], list[tuple[int, int]]]:
    if len(raw) < 0x40 or raw[:2] != b"MZ":
        raise RuntimeError(f"{name}: ungültige DOS-Signatur (kein PE-Binary)")
    pe_offset = struct.unpack_from("<I", raw, 0x3C)[0]
    if pe_offset + 24 > len(raw) or raw[pe_offset:pe_offset + 4] != b"PE\x00\x00":
        raise RuntimeError(f"{name}: ungültige PE-Signatur")
    machine, num_sections = struct.unpack_from("<HH", raw, pe_offset + 4)
    if machine != 0x8664:
        raise RuntimeError(f"{name}: erwartete x64-PE-Architektur (0x8664), erhalten {hex(machine)}")
    opt_size = struct.unpack_from("<H", raw, pe_offset + 20)[0]
    opt_offset = pe_offset + 24
    if opt_offset + opt_size > len(raw) or opt_size < 112:
        raise RuntimeError(f"{name}: OptionalHeader unvollständig")
    magic = struct.unpack_from("<H", raw, opt_offset)[0]
    if magic != 0x20B:
        raise RuntimeError(f"{name}: erwartetes PE32+-Format (0x20B), erhalten {hex(magic)}")
    num_rva = struct.unpack_from("<I", raw, opt_offset + 108)[0]
    dd_offset = opt_offset + 112
    data_dirs: list[tuple[int, int]] = []
    for i in range(min(num_rva, 16)):
        if dd_offset + (i + 1) * 8 > opt_offset + opt_size:
            break
        data_dirs.append(struct.unpack_from("<II", raw, dd_offset + i * 8))
    sec_offset = opt_offset + opt_size
    sections: list[tuple[int, int, int]] = []
    for i in range(num_sections):
        off = sec_offset + i * 40
        if off + 40 > len(raw):
            raise RuntimeError(f"{name}: Section-Tabelle abgeschnitten")
        virt_size, virt_addr, raw_size, raw_ptr = struct.unpack_from("<IIII", raw, off + 8)
        sections.append((virt_addr, max(virt_size, raw_size), raw_ptr))
    return sections, data_dirs


def _rva_to_offset(sections: list[tuple[int, int, int]], rva: int) -> int | None:
    for virt_addr, span, raw_ptr in sections:
        if virt_addr <= rva < virt_addr + span:
            return raw_ptr + (rva - virt_addr)
    return None


def _pe_imported_dlls(raw: bytes, sections: list[tuple[int, int, int]], data_dirs: list[tuple[int, int]]) -> set[str]:
    if len(data_dirs) <= 1 or data_dirs[1][0] == 0:
        return set()
    imp_off = _rva_to_offset(sections, data_dirs[1][0])
    if imp_off is None:
        return set()
    dlls: set[str] = set()
    pos = imp_off
    while pos + 20 <= len(raw):
        orig_first_thunk, _, _, name_rva, first_thunk = struct.unpack_from("<IIIII", raw, pos)
        if orig_first_thunk == 0 and name_rva == 0 and first_thunk == 0:
            break
        name_off = _rva_to_offset(sections, name_rva)
        if name_off is not None and name_off < len(raw):
            end = raw.find(b"\x00", name_off)
            if end != -1:
                dlls.add(raw[name_off:end].decode("ascii", errors="ignore").lower())
        pos += 20
    return dlls


def _pe_manifest_xml(raw: bytes, sections: list[tuple[int, int, int]], data_dirs: list[tuple[int, int]]) -> bytes | None:
    return _pe_resource(raw, sections, data_dirs, 24)  # RT_MANIFEST


def _pe_resource(raw: bytes, sections: list[tuple[int, int, int]], data_dirs: list[tuple[int, int]],
                 resource_type: int) -> bytes | None:
    if len(data_dirs) <= 2 or data_dirs[2][0] == 0:
        return None
    res_base = _rva_to_offset(sections, data_dirs[2][0])
    if res_base is None:
        return None

    def iter_dir(dir_off: int) -> list[tuple[int, bool, int]]:
        if dir_off + 16 > len(raw):
            return []
        num_named, num_id = struct.unpack_from("<HH", raw, dir_off + 12)
        entries: list[tuple[int, bool, int]] = []
        pos = dir_off + 16
        for _ in range(num_named + num_id):
            if pos + 8 > len(raw):
                break
            entry_id, offset_to_data = struct.unpack_from("<II", raw, pos)
            is_dir = bool(offset_to_data & 0x80000000)
            entries.append((entry_id, is_dir, offset_to_data & 0x7FFFFFFF))
            pos += 8
        return entries

    for type_id, is_dir, sub_off in iter_dir(res_base):
        if type_id != resource_type or not is_dir:
            continue
        for _, name_is_dir, name_sub in iter_dir(res_base + sub_off):
            if not name_is_dir:
                continue
            for _, lang_is_dir, data_entry_off in iter_dir(res_base + name_sub):
                if lang_is_dir:
                    continue
                de_pos = res_base + data_entry_off
                if de_pos + 16 > len(raw):
                    continue
                data_rva, data_size = struct.unpack_from("<II", raw, de_pos)
                data_off = _rva_to_offset(sections, data_rva)
                if data_off is not None and data_off + data_size <= len(raw):
                    return raw[data_off:data_off + data_size]
    return None


def verify_product_binaries(bin_dir: Path, names: list[str]) -> None:
    required_dlls = {"tag.dll", "qpdf30.dll", "libcurl.dll", "liblzma.dll"}
    for name in names:
        exe = bin_dir / name
        raw = exe.read_bytes()
        sections, data_dirs = _parse_pe32_plus(raw, name)
        imported = _pe_imported_dlls(raw, sections, data_dirs)
        missing_dlls = sorted(required_dlls - imported)
        if missing_dlls:
            raise RuntimeError(
                f"{name}: dynamische PE-Importtabellen-Bindung fehlt: {', '.join(missing_dlls)}"
            )
        manifest_bytes = _pe_manifest_xml(raw, sections, data_dirs)
        if not manifest_bytes:
            raise RuntimeError(f"{name}: eingebettete RT_MANIFEST-Ressource fehlt")
        root = ET.fromstring(manifest_bytes.decode("utf-8-sig").lstrip())
        active_code_page = None
        long_path_aware = None
        for elem in root.iter():
            local = elem.tag.rsplit("}", 1)[-1]
            text = (elem.text or "").strip()
            if local == "activeCodePage":
                active_code_page = text
            elif local == "longPathAware":
                long_path_aware = text.lower()
        if active_code_page != "UTF-8" or long_path_aware != "true":
            raise RuntimeError(
                f"{name}: Manifest-Werte fehlerhaft (activeCodePage={active_code_page!r}, longPathAware={long_path_aware!r})"
            )


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--deps", type=Path, required=True, help="Präfix mit include/, lib/, bin/")
    parser.add_argument("--runtime-dir", type=Path, help="Optionales Verzeichnis mit Swift-x64-Runtime-DLLs (z. B. unter ARM64-Prism)")
    parser.add_argument("--config", choices=["debug", "release"], default="debug")
    parser.add_argument("--jobs", type=int, default=2)
    parser.add_argument("--test", action="store_true", help="Core- und CLI-Testsuite bauen und ausführen")
    parser.add_argument("--filter", help="Optionaler swift-test-Filter")
    args = parser.parse_args()

    repo_root = Path(__file__).resolve().parent.parent.parent
    deps = args.deps.resolve()
    manifest = repo_root / "scripts/windows/tagx.manifest"
    mt = find_mt()
    common = swift_flags(deps, args.config, args.jobs)

    bin_path_out = subprocess.check_output(
        ["swift", "build", *common, "--show-bin-path"],
        cwd=repo_root,
        text=True,
    ).strip()
    bin_dir = Path(bin_path_out)

    # SwiftPM berücksichtigt bei mehrfacher Angabe von --product nur das letzte
    # Produkt. Sonst kann ein inkrementeller Build eine veraltete CLI verpacken.
    products = ["tagx", "tagx-engine"]
    for product in products:
        subprocess.run(["swift", "build", *common, "--product", product], cwd=repo_root, check=True)
    executables = [f"{product}.exe" for product in products]
    tests = []
    if args.test:
        subprocess.run(["swift", "build", *common, "--build-tests"], cwd=repo_root, check=True)
        tests = [p.name for p in bin_dir.glob("*.xctest")] + [p.name for p in bin_dir.glob("*Tests*.exe")]
    stage_dlls(deps, bin_dir)
    embed_manifests(mt, manifest, bin_dir, [*executables, *tests], required=set(executables))
    verify_product_binaries(bin_dir, executables)
    if args.test:
        env = os.environ.copy()
        path_parts = [str(deps / "bin"), str(bin_dir)]
        if args.runtime_dir:
            path_parts.insert(0, str(args.runtime_dir.resolve()))
        env["PATH"] = ";".join(path_parts) + ";" + env.get("PATH", "")
        # Kanonisches Temp-Verzeichnis mit exakter NTFS-Schreibweise (vermeidet
        # C:\WINDOWS\TEMP vs. C:\Windows\Temp-Abweichungen unter SYSTEM-Konto
        # und hält das System-Temp sauber).
        test_tmp = (repo_root / ".build" / "test-tmp").resolve()
        test_tmp.mkdir(parents=True, exist_ok=True)
        env["TEMP"] = str(test_tmp)
        env["TMP"] = str(test_tmp)
        test_cmd = ["swift", "test", *common, "--skip-build", "--no-parallel"]
        if args.filter:
            test_cmd += ["--filter", args.filter]
        subprocess.run(test_cmd, cwd=repo_root, env=env, check=True)
    else:
        print(f"Windows-x64-Binaries bereit unter: {bin_dir}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
