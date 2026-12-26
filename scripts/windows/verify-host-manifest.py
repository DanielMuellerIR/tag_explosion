#!/usr/bin/env python3
"""Prüft PE32+-Architektur und eingebettetes UTF-8-/Long-Path-Manifest eines Windows-Executables."""
import importlib.util
from pathlib import Path
import sys
import xml.etree.ElementTree as ET


def main() -> int:
    if len(sys.argv) != 2:
        print("Verwendung: verify-host-manifest.py <pfad-zur-exe>", file=sys.stderr)
        return 2
    exe = Path(sys.argv[1])
    if not exe.is_file():
        print(f"Executable fehlt: {exe}", file=sys.stderr)
        return 1
    build_swift = Path(__file__).resolve().parent / "build-swift.py"
    spec = importlib.util.spec_from_file_location("build_swift", build_swift)
    assert spec and spec.loader
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)

    raw = exe.read_bytes()
    sections, data_dirs = mod._parse_pe32_plus(raw, exe.name)
    manifest = mod._pe_manifest_xml(raw, sections, data_dirs)
    if not manifest:
        raise RuntimeError(f"{exe.name}: eingebettete RT_MANIFEST-Ressource fehlt")
    root = ET.fromstring(manifest.decode("utf-8-sig").lstrip())
    values = {elem.tag.rsplit("}", 1)[-1]: (elem.text or "").strip() for elem in root.iter()}
    if values.get("activeCodePage") != "UTF-8" or values.get("longPathAware", "").lower() != "true":
        raise RuntimeError(
            f"{exe.name}: Manifest fehlerhaft (activeCodePage={values.get('activeCodePage')!r}, "
            f"longPathAware={values.get('longPathAware')!r})"
        )
    print(
        f"PE32+_MANIFEST_OK {exe.name} activeCodePage={values.get('activeCodePage')} "
        f"longPathAware={values.get('longPathAware')} dpiAwareness={values.get('dpiAwareness')}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
