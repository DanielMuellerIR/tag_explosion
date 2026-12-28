#!/usr/bin/env python3
"""Positiv- und Negativtests für die Windows-Packaging-, Compliance- und Feed-Bausperre (P8)."""
import base64
import hashlib
import importlib.util
import json
from pathlib import Path
import struct
import tempfile
import unittest
import zipfile

ROOT = Path(__file__).resolve().parent.parent.parent
VERIFY_PATH = ROOT / "scripts/windows/verify-windows-distribution.py"
PACKAGE_PATH = ROOT / "scripts/windows/package-windows.py"


def load_mod(name: str, path: Path):
    spec = importlib.util.spec_from_file_location(name, path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


verify_mod = load_mod("verify_win_dist", VERIFY_PATH)
package_mod = load_mod("package_win_dist", PACKAGE_PATH)

# Echter synthetischer Minisign-Testvektor aus Desktop/core/src/update_feed.rs
TEST_PUBKEY = (
    "dW50cnVzdGVkIGNvbW1lbnQ6IHN5bnRoZXRpYyB0ZXN0IGtleQpSV1RYUlF1cUtoM1FBZlB1cDZGQ09sUkFlcXV1OENRT0hNUGsrdHowN01hN2xJWEluWmlEWmpCSAo="
)
TEST_ENV_SIGNATURE = (
    "dW50cnVzdGVkIGNvbW1lbnQ6IHNpZ25lZCB0ZXN0IGZpeHR1cmUKUlVUWFJRdXFLaDNRQWRxR3VwcEpYUTZ0T1Q2YVErVmJBckpCa3JFMHNTR1JUd0Jja21CKzZmTU9ySWVQa3I1VlZhTi9xM2gyOFhlWFN2eEhzRW43dXpteElGWUhOdlJpRmdzPQp0cnVzdGVkIGNvbW1lbnQ6IHN5bnRoZXRpYyBmZWVkIGZpeHR1cmUKT2tJejNkZE1EVUxpc0FtWkZvYkF4Q290NG9MeHZiNDdaaVdCcWtPZzNLWnM4bDJ1eFYzNTdidmV2UVVyU1pyRWpxNU9DNlJYalM4VVgyZjNxb3dmQkE9PQo="
)
TEST_PAYLOAD = (
    r'{"arch":"x86_64","notes":"Fixture","package":"appimage","product":"tag-explosion","schema":1,'
    r'"sha256":"ab87282bca35205c3c102076e513a7cc5ca475c0923f2e4a21b7f25987e7a1bf",'
    r'"signature":"dW50cnVzdGVkIGNvbW1lbnQ6IHNpZ25lZCB0ZXN0IGZpeHR1cmUKUlVUWFJRdXFLaDNRQWU1R3pkYVJtaEJObE5XWW5VOGt5WnZtSDVXNERlVWl6dkNscHYyZDd6eVdTY25BWEhRTjRFdS95aWdSc0xJY1N0QzQ4M2FmalFiN25OdEJtam5GV0FjPQp0cnVzdGVkIGNvbW1lbnQ6IHN5bnRoZXRpYyBmZWVkIGZpeHR1cmUKQ0tpSytPenNWLzhuRnZDQjBrUi94OG9BL2h4V3BuVFRPWGZrdEdUNW1oL0hGWlRzcG5VL3luWjVYM0gzUDlzNS8vQ2QyckVmcWhlUlRFVlEyMG5xQWc9PQo=",'
    r'"size":18,"url":"https://github.com/DanielMuellerIR/tag_explosion/releases/download/v2.0.0/TagExplosion-2.0.0-x86_64.AppImage","version":"2.0.0"}'
)
TEST_PKG_BYTES = b"Test package bytes"


def _build_rt_manifest_rsrc(rsrc_vaddr: int, manifest_xml: bytes, version: str | None) -> bytes:
    resources = [(24, manifest_xml)]
    if version:
        major, minor, patch = map(int, version.split("."))
        fixed = struct.pack("<13I", 0xFEEF04BD, 0x10000, 0, 0, major << 16 | minor, patch << 16, *([0] * 7))
        info = struct.pack("<HHH", 92, 52, 0) + "VS_VERSION_INFO\0".encode("utf-16le") + b"\0\0" + fixed
        resources.insert(0, (16, info))
    # Je Typ eine Namens- und Sprachebene mit genau einem Datenblock.
    root_size = 16 + 8 * len(resources)
    buf = bytearray(root_size)
    struct.pack_into("<H", buf, 14, len(resources))
    for index, (kind, data) in enumerate(resources):
        pos = len(buf)
        struct.pack_into("<II", buf, 16 + 8 * index, kind, 0x80000000 | pos)
        buf += struct.pack("<IIHHHHII", 0, 0, 0, 0, 0, 1, 1, 0x80000000 | (pos + 24))
        buf += struct.pack("<IIHHHHII", 0, 0, 0, 0, 0, 1, 1033, pos + 48)
        buf += struct.pack("<IIII", rsrc_vaddr + pos + 64, len(data), 0, 0) + data
    return bytes(buf)


def build_synthetic_pe64(
    imported_dlls: list[str],
    *,
    include_rt_manifest: bool = True,
    fake_rdata_manifest: bool = False,
    machine: int = 0x8664,
    version: str | None = None,
) -> bytes:
    """Erzeugt eine gültige PE32+-Datei mit Importtabelle und optional echter RT_MANIFEST-Ressource."""
    pe_offset = 0x80
    opt_size = 0xF0
    num_sections = 2 if include_rt_manifest else 1
    rdata_vaddr = 0x1000
    rsrc_vaddr = 0x2000
    rdata_raw_ptr = 0x200

    # .rdata: Import-Descriptors + DLL-Namen (+ optional gefälschter XML-String ohne RT_MANIFEST!)
    num_desc = len(imported_dlls) + 1
    names_rel_start = num_desc * 20
    name_offsets = []
    names_blob = bytearray()
    for dll in imported_dlls:
        name_offsets.append(names_rel_start + len(names_blob))
        names_blob.extend(dll.encode("ascii") + b"\x00")
    desc_blob = bytearray()
    for off in name_offsets:
        desc_blob.extend(struct.pack("<IIIII", 1, 0, 0, rdata_vaddr + off, 1))
    desc_blob.extend(b"\x00" * 20)

    manifest_xml = (
        b'<?xml version="1.0" encoding="UTF-8"?>'
        b'<assembly xmlns="urn:schemas-microsoft-com:asm.v1">'
        b'<application><windowsSettings>'
        b'<activeCodePage xmlns="http://schemas.microsoft.com/SMI/2019/WindowsSettings">UTF-8</activeCodePage>'
        b'<longPathAware xmlns="http://schemas.microsoft.com/SMI/2016/WindowsSettings">true</longPathAware>'
        b"</windowsSettings></application></assembly>"
    )
    rdata_data = bytes(desc_blob) + bytes(names_blob) + (manifest_xml if fake_rdata_manifest else b"")
    rdata_raw_size = max(0x200, ((len(rdata_data) + 0x1FF) // 0x200) * 0x200)
    rdata_padded = rdata_data.ljust(rdata_raw_size, b"\x00")

    rsrc_raw_ptr = rdata_raw_ptr + rdata_raw_size
    if include_rt_manifest:
        rsrc_data = _build_rt_manifest_rsrc(rsrc_vaddr, manifest_xml, version)
        rsrc_raw_size = max(0x200, ((len(rsrc_data) + 0x1FF) // 0x200) * 0x200)
        rsrc_padded = rsrc_data.ljust(rsrc_raw_size, b"\x00")
    else:
        rsrc_data = b""
        rsrc_raw_size = 0
        rsrc_padded = b""

    buf = bytearray(rsrc_raw_ptr + rsrc_raw_size)
    buf[0:2] = b"MZ"
    struct.pack_into("<I", buf, 0x3C, pe_offset)
    buf[pe_offset : pe_offset + 4] = b"PE\x00\x00"
    struct.pack_into("<HH", buf, pe_offset + 4, machine, num_sections)
    struct.pack_into("<H", buf, pe_offset + 20, opt_size)
    opt_off = pe_offset + 24
    struct.pack_into("<H", buf, opt_off, 0x20B)  # PE32+
    struct.pack_into("<I", buf, opt_off + 108, 16)  # NumberOfRvaAndSizes
    if imported_dlls:
        struct.pack_into("<II", buf, opt_off + 112 + 8, rdata_vaddr, len(desc_blob))
    if include_rt_manifest:
        struct.pack_into("<II", buf, opt_off + 112 + 16, rsrc_vaddr, len(rsrc_data))

    sec_off = opt_off + opt_size
    buf[sec_off : sec_off + 8] = b".rdata\x00\x00"
    struct.pack_into("<IIII", buf, sec_off + 8, len(rdata_data), rdata_vaddr, rdata_raw_size, rdata_raw_ptr)
    if include_rt_manifest:
        sec2 = sec_off + 40
        buf[sec2 : sec2 + 8] = b".rsrc\x00\x00\x00"
        struct.pack_into("<IIII", buf, sec2 + 8, len(rsrc_data), rsrc_vaddr, rsrc_raw_size, rsrc_raw_ptr)

    buf[rdata_raw_ptr : rdata_raw_ptr + rdata_raw_size] = rdata_padded
    if include_rt_manifest:
        buf[rsrc_raw_ptr : rsrc_raw_ptr + rsrc_raw_size] = rsrc_padded
    return bytes(buf)


def create_valid_stage(root: Path, version: str = "0.61.2") -> Path:
    ver_dir = root / "versions" / version
    (root / "bin").mkdir(parents=True, exist_ok=True)
    ver_dir.mkdir(parents=True, exist_ok=True)

    (root / "launcher.exe").write_bytes(build_synthetic_pe64(["kernel32.dll", "vcruntime140.dll"]))
    (root / "vcruntime140.dll").write_bytes(build_synthetic_pe64(["kernel32.dll"], include_rt_manifest=False))
    (root / "bin" / "tagx.exe").write_bytes(build_synthetic_pe64(["kernel32.dll", "vcruntime140.dll"]))
    (root / "bin" / "vcruntime140.dll").write_bytes(build_synthetic_pe64(["kernel32.dll"], include_rt_manifest=False))
    (ver_dir / "TagExplosion.exe").write_bytes(build_synthetic_pe64(["kernel32.dll", "user32.dll", "vcruntime140.dll"], version=version))
    (ver_dir / "tagx-engine.exe").write_bytes(
        build_synthetic_pe64(["kernel32.dll", "tag.dll", "libcurl.dll", "qpdf30.dll", "swiftCore.dll", "msvcp140.dll"])
    )
    (ver_dir / "tagx.exe").write_bytes(
        build_synthetic_pe64(["kernel32.dll", "tag.dll", "liblzma.dll", "zlib1.dll", "swiftCore.dll", "vcruntime140.dll"])
    )

    for dll in (*verify_mod.REQUIRED_DLLS, "zlib1.dll", "swiftCore.dll", "vcruntime140.dll", "msvcp140.dll"):
        (ver_dir / dll).write_bytes(build_synthetic_pe64(["kernel32.dll"], include_rt_manifest=False))

    notices = (ROOT / "THIRD-PARTY-NOTICES.md").read_bytes()
    (ver_dir / "THIRD-PARTY-NOTICES.md").write_bytes(notices)
    (ver_dir / "LICENSE").write_bytes((ROOT / "LICENSE").read_bytes())

    legal_dir = ver_dir / "legal"
    legal_dir.mkdir(parents=True, exist_ok=True)
    (legal_dir / "components.json").write_text(
        json.dumps({
            "schemaVersion": 1,
            "swift": [
                {"package": "ZIPFoundation", "notices": 1},
                {"package": "swift-argument-parser", "notices": 1},
            ],
            "rust": [{"name": "tauri", "version": "2.0.0", "license": "MIT OR Apache-2.0", "notices": 1}],
        }),
        encoding="utf-8",
    )
    for comp in verify_mod.REQUIRED_LEGAL_COMPONENTS:
        comp_dir = legal_dir / comp
        comp_dir.mkdir(parents=True, exist_ok=True)
        (comp_dir / "LICENSE.txt").write_text(f"Original notice for {comp}\n", encoding="utf-8")
    (legal_dir / "inter/OFL.txt").write_bytes((ROOT / "Windows/frontend/fonts/OFL.txt").read_bytes())
    for pkg in verify_mod.REQUIRED_SWIFT_LEGAL_PACKAGES:
        pkg_dir = legal_dir / "swift" / pkg
        pkg_dir.mkdir(parents=True, exist_ok=True)
        (pkg_dir / "LICENSE").write_text(f"Original Swift notice for {pkg}\n", encoding="utf-8")
    rust_dir = legal_dir / "rust" / "tauri-2.0.0"
    rust_dir.mkdir(parents=True, exist_ok=True)
    (rust_dir / "LICENSE-MIT").write_text("MIT\n", encoding="utf-8")
    (ver_dir / ".tagx-version-marker").write_bytes(f"{version}\n".encode())
    package_mod.write_package_inventory(ver_dir)
    return root


class WindowsPackagingComplianceTests(unittest.TestCase):
    def test_inventory_covers_exact_version_tree_and_is_created_only_once(self):
        with tempfile.TemporaryDirectory() as tmp:
            stage = create_valid_stage(Path(tmp))
            folder = stage / "versions" / "0.61.2"
            expected = {
                path.relative_to(folder).as_posix(): hashlib.sha256(path.read_bytes()).hexdigest()
                for path in folder.rglob("*") if path.is_file() and path.name != ".tagx-files.json"
            }
            inventory = json.loads((folder / ".tagx-files.json").read_text(encoding="utf-8"))
            self.assertEqual(inventory, expected)
            with self.assertRaises(FileExistsError):
                package_mod.write_package_inventory(folder)
            verify_mod.verify_staged_layout(stage, "0.61.2", require_validators=False)

    def test_rejects_missing_stale_and_incomplete_inventories(self):
        for fault in ("missing", "stale", "extra"):
            with self.subTest(fault=fault), tempfile.TemporaryDirectory() as tmp:
                stage = create_valid_stage(Path(tmp))
                folder = stage / "versions/0.61.2"
                receipt = folder / ".tagx-files.json"
                if fault == "missing":
                    receipt.unlink()
                elif fault == "stale":
                    inventory = json.loads(receipt.read_text(encoding="utf-8"))
                    inventory["TagExplosion.exe"] = "0" * 64
                    receipt.write_text(json.dumps(inventory), encoding="utf-8")
                else:
                    (folder / "extra.ini").write_bytes(b"unexpected")
                with self.assertRaisesRegex(verify_mod.WindowsComplianceError, "Paketinventar"):
                    verify_mod.verify_staged_layout(stage, "0.61.2", require_validators=False)

    def test_valid_stage_passes_all_pe_manifest_runtime_legal_and_taglib_checks(self):
        with tempfile.TemporaryDirectory() as tmp:
            stage = create_valid_stage(Path(tmp))
            result = verify_mod.verify_staged_layout(stage, "0.61.2", require_validators=False)
            self.assertTrue(result["dynamicTagLib"])
            self.assertGreaterEqual(result["scannedPEFiles"], 12)

    def test_rejects_missing_or_modified_project_license(self):
        with tempfile.TemporaryDirectory() as tmp:
            stage = create_valid_stage(Path(tmp))
            license_file = stage / "versions/0.61.2/LICENSE"
            for content in (None, b"abweichender Text"):
                with self.subTest(content=content):
                    if content is None:
                        license_file.unlink()
                    else:
                        license_file.write_bytes(content)
                    with self.assertRaisesRegex(verify_mod.WindowsComplianceError, "Projektlizenz LICENSE"):
                        verify_mod.verify_staged_layout(stage, "0.61.2", require_validators=False)

    def test_rejects_local_paths_in_release_binaries(self):
        for name, path, encoding in (
            ("bin/tagx.exe", r"C:\Users\Alex Example\.cargo\src\lib.rs", "utf-8"),
            ("versions/0.61.2/tagx.exe", "D:/USERS/Example/Toolchain", "utf-16le"),
            ("launcher.exe", str(ROOT / "Windows" / "src"), "utf-8"),
            ("versions/0.61.2/tag.dll", str(Path.home() / "Workspace" / "lib.cpp"), "utf-16le"),
        ):
            with self.subTest(name=name), tempfile.TemporaryDirectory() as tmp:
                stage = create_valid_stage(Path(tmp))
                with (stage / name).open("ab") as stream:
                    stream.write(path.encode(encoding))
                with self.assertRaisesRegex(verify_mod.WindowsComplianceError, "lokalen Build-Pfad"):
                    verify_mod.verify_staged_layout(stage, "0.61.2", require_validators=False)

    def test_rejects_static_taglib_when_tag_dll_import_missing(self):
        with tempfile.TemporaryDirectory() as tmp:
            stage = create_valid_stage(Path(tmp))
            (stage / "versions/0.61.2/tagx.exe").write_bytes(build_synthetic_pe64(["kernel32.dll"]))
            with self.assertRaises(verify_mod.WindowsComplianceError) as ctx:
                verify_mod.verify_staged_layout(stage, "0.61.2", require_validators=False)
            self.assertIn("tag.dll", str(ctx.exception))

    def test_rejects_modified_inter_license(self):
        with tempfile.TemporaryDirectory() as tmp:
            stage = create_valid_stage(Path(tmp))
            (stage / "versions/0.61.2/legal/inter/OFL.txt").write_text("abweichender Text")
            with self.assertRaisesRegex(verify_mod.WindowsComplianceError, "Inter-Lizenztext"):
                verify_mod.verify_staged_layout(stage, "0.61.2", require_validators=False)

    def test_rejects_missing_non_system_runtime_dll_including_msvc_and_launcher(self):
        with tempfile.TemporaryDirectory() as tmp:
            stage = create_valid_stage(Path(tmp))
            (stage / "versions/0.61.2/swiftCore.dll").unlink()
            with self.assertRaises(verify_mod.WindowsComplianceError) as ctx:
                verify_mod.verify_staged_layout(stage, "0.61.2", require_validators=False)
            self.assertIn("swiftcore.dll", str(ctx.exception).lower())

        # Auch MSVC-Runtime und launcher.exe müssen geprüft werden!
        with tempfile.TemporaryDirectory() as tmp:
            stage = create_valid_stage(Path(tmp))
            (stage / "vcruntime140.dll").unlink()
            with self.assertRaises(verify_mod.WindowsComplianceError) as ctx:
                verify_mod.verify_staged_layout(stage, "0.61.2", require_validators=False)
            self.assertIn("vcruntime140.dll", str(ctx.exception).lower())

    def test_rejects_missing_rust_or_swift_legal_notices(self):
        with tempfile.TemporaryDirectory() as tmp:
            stage = create_valid_stage(Path(tmp))
            rust = stage / "versions/0.61.2/legal/rust"
            (rust / "tauri-2.0.0/LICENSE-MIT").rename(rust / "unrelated.txt")
            with self.assertRaisesRegex(verify_mod.WindowsComplianceError, "tauri-2.0.0"):
                verify_mod.verify_staged_layout(stage, "0.61.2", require_validators=False)

        with tempfile.TemporaryDirectory() as tmp:
            stage = create_valid_stage(Path(tmp))
            (stage / "versions/0.61.2/legal/swift/ZIPFoundation/LICENSE").unlink()
            with self.assertRaises(verify_mod.WindowsComplianceError) as ctx:
                verify_mod.verify_staged_layout(stage, "0.61.2", require_validators=False)
            self.assertIn("ZIPFoundation", str(ctx.exception))

        with tempfile.TemporaryDirectory() as tmp:
            stage = create_valid_stage(Path(tmp))
            (stage / "versions/0.61.2/legal/components.json").write_text(
                json.dumps({
                    "schemaVersion": 1,
                    "swift": [
                        {"package": "ZIPFoundation", "notices": 1},
                        {"package": "swift-argument-parser", "notices": 1},
                    ],
                    "rust": [],
                }),
                encoding="utf-8",
            )
            with self.assertRaises(verify_mod.WindowsComplianceError) as ctx:
                verify_mod.verify_staged_layout(stage, "0.61.2", require_validators=False)
            self.assertIn("Rust-Lizenzinventar", str(ctx.exception))

    def test_rejects_fake_manifest_text_in_rdata_without_real_rt_manifest_resource(self):
        with tempfile.TemporaryDirectory() as tmp:
            stage = create_valid_stage(Path(tmp))
            (stage / "launcher.exe").write_bytes(
                build_synthetic_pe64(["kernel32.dll"], include_rt_manifest=False, fake_rdata_manifest=True)
            )
            with self.assertRaises(verify_mod.WindowsComplianceError) as ctx:
                verify_mod.verify_staged_layout(stage, "0.61.2", require_validators=False)
            self.assertIn("RT_MANIFEST", str(ctx.exception))

    def test_rejects_missing_legal_notice(self):
        with tempfile.TemporaryDirectory() as tmp:
            stage = create_valid_stage(Path(tmp))
            (stage / "versions/0.61.2/legal/curl/LICENSE.txt").unlink()
            with self.assertRaises(verify_mod.WindowsComplianceError) as ctx:
                verify_mod.verify_staged_layout(stage, "0.61.2", require_validators=False)
            self.assertIn("curl", str(ctx.exception))

    def test_rejects_ffmpeg_binary_and_ffmpeg_dll_import(self):
        with tempfile.TemporaryDirectory() as tmp:
            stage = create_valid_stage(Path(tmp))
            (stage / "versions/0.61.2/ffmpeg.exe").write_bytes(b"fake")
            with self.assertRaises(verify_mod.WindowsComplianceError) as ctx:
                verify_mod.verify_staged_layout(stage, "0.61.2", require_validators=False)
            self.assertIn("FFmpeg", str(ctx.exception))

        with tempfile.TemporaryDirectory() as tmp:
            stage = create_valid_stage(Path(tmp))
            (stage / "versions/0.61.2/TagExplosion.exe").write_bytes(
                build_synthetic_pe64(["kernel32.dll", "avcodec-61.dll"])
            )
            with self.assertRaises(verify_mod.WindowsComplianceError) as ctx:
                verify_mod.verify_staged_layout(stage, "0.61.2", require_validators=False)
            self.assertIn("avcodec-61.dll", str(ctx.exception))

    def test_rejects_missing_or_tampered_native_sources_zip(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            missing = root / "TagExplosion-0.61.2-windows-native-sources.zip"
            with self.assertRaises(verify_mod.WindowsComplianceError):
                verify_mod.verify_native_sources_zip(missing, "0.61.2")

            tampered = root / "tampered.zip"
            with zipfile.ZipFile(tampered, "w") as zf:
                zf.writestr(
                    "TagExplosion-0.61.2-windows-native-sources/windows-native-manifest.json",
                    json.dumps({"schemaVersion": 1, "version": "0.61.2"}),
                )
                zf.writestr(
                    "TagExplosion-0.61.2-windows-native-sources/THIRD-PARTY-NOTICES.md",
                    (ROOT / "THIRD-PARTY-NOTICES.md").read_text(encoding="utf-8"),
                )
                for name in verify_mod.PINNED_NATIVE_SOURCES:
                    zf.writestr(f"TagExplosion-0.61.2-windows-native-sources/artifacts/{name}", b"tampered")
            with self.assertRaises(verify_mod.WindowsComplianceError) as ctx:
                verify_mod.verify_native_sources_zip(tampered, "0.61.2")
            self.assertIn("SHA-256", str(ctx.exception))

    def test_cryptographic_minisign_verification_accepts_valid_and_rejects_invalid_or_wrong_key(self):
        # Echter Minisign-Testvektor aus Desktop/core/src/update_feed.rs
        verify_mod.verify_minisign_bytes(TEST_PAYLOAD.encode("utf-8"), TEST_ENV_SIGNATURE, TEST_PUBKEY)
        pkg_sig = json.loads(TEST_PAYLOAD)["signature"]
        verify_mod.verify_minisign_bytes(TEST_PKG_BYTES, pkg_sig, TEST_PUBKEY)

        # Manipulierte Nutzlast muss scheitern
        with self.assertRaises(verify_mod.WindowsComplianceError):
            verify_mod.verify_minisign_bytes(b"Tampered bytes", pkg_sig, TEST_PUBKEY)

        # Falscher Schlüssel (Produktiv-Pubkey statt Test-Pubkey) muss scheitern
        with self.assertRaises(verify_mod.WindowsComplianceError):
            verify_mod.verify_minisign_bytes(TEST_PKG_BYTES, pkg_sig, verify_mod.default_windows_pubkey())

        # Ungültiger Signaturtext ("invalid") muss in verify_windows_feed scheitern!
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp)
            installer = out / "TagExplosion-0.62.0-windows-x64-setup.exe"
            installer.write_bytes(b"MZ" + b"\x00" * 1024)
            feed = package_mod.write_windows_feed(
                installer_path=installer,
                version="0.62.0",
                output_dir=out,
                notes="Bad sig test",
                signer=lambda _p: "invalid",
            )
            with self.assertRaises(verify_mod.WindowsComplianceError):
                verify_mod.verify_windows_feed(feed, installer, "0.62.0")

    def test_host_version_and_feed_syntax(self):
        with tempfile.TemporaryDirectory() as tmp:
            host = create_valid_stage(Path(tmp)) / "versions/0.61.2/TagExplosion.exe"
            verify_mod.verify_host_version(host, "0.61.2")
            with self.assertRaisesRegex(verify_mod.WindowsComplianceError, "Hostversion"):
                verify_mod.verify_host_version(host, "0.62.0")
        for version in ("0.62.0-rc1", "01.2.3", "1.2.18446744073709551616"):
            with self.assertRaisesRegex(verify_mod.WindowsComplianceError, "Versionskennung"):
                verify_mod.verify_windows_feed(Path("missing"), Path("missing"), version)

    def test_package_rejects_skip_validators_bad_version_sign_bypass_and_foreign_stage_dir(self):
        class Args:
            version = "0.61.2"
            skip_validators = True
            build_nsis = True
            sign_feed = False
            sign_existing_installer = None
            stage = Path("stage")

        with self.assertRaises(ValueError):
            package_mod.validate_cli_flags(Args())

        Args.build_nsis = False
        Args.sign_feed = True
        with self.assertRaises(ValueError):
            package_mod.validate_cli_flags(Args())

        # Auch --skip-validators --sign-existing-installer sowie --sign-existing-installer ohne --stage ablehnen!
        Args.sign_feed = False
        Args.sign_existing_installer = Path("setup.exe")
        with self.assertRaises(ValueError):
            package_mod.validate_cli_flags(Args())

        Args.skip_validators = False
        Args.sign_existing_installer = None
        Args.sign_feed = True
        with self.assertRaisesRegex(ValueError, "--build-nsis"):
            package_mod.validate_cli_flags(Args())
        Args.sign_feed = False
        Args.sign_existing_installer = Path("setup.exe")
        Args.stage = None
        with self.assertRaises(ValueError):
            package_mod.validate_cli_flags(Args())

        # Path-Traversal-Version muss vor jeder Dateiverarbeitung abgelehnt werden!
        Args.sign_existing_installer = None
        Args.stage = Path("stage")
        Args.version = "../../foreign"
        with self.assertRaises(ValueError):
            package_mod.validate_cli_flags(Args())

        with tempfile.TemporaryDirectory() as tmp:
            foreign = Path(tmp) / "existing-user-dir"
            foreign.mkdir()
            (foreign / "important.txt").write_text("do not delete", encoding="utf-8")
            with self.assertRaises(RuntimeError):
                package_mod.prepare_safe_stage_dir(foreign)
            self.assertTrue((foreign / "important.txt").is_file())

    def test_rejects_stale_cli_even_when_engine_is_current(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            hashes = []
            for bundle in ("xrechnung", "pdf"):
                policy = root / "validators" / bundle / "legal" / "components.lock.json"
                policy.parent.mkdir(parents=True)
                policy.write_bytes(bundle.encode())
                hashes.append(hashlib.sha256(policy.read_bytes()).hexdigest().encode())
            (root / "tagx-engine.exe").write_bytes(b"".join(hashes))
            (root / "tagx.exe").write_bytes(hashes[1])
            with self.assertRaisesRegex(verify_mod.WindowsComplianceError, "tagx.exe.*xrechnung"):
                verify_mod.verify_embedded_inventories(root)
            (root / "tagx.exe").write_bytes(b"".join(hashes))
            verify_mod.verify_embedded_inventories(root)

    def test_rebuild_clears_readonly_checkout_license_in_owned_stage(self):
        with tempfile.TemporaryDirectory() as tmp:
            stage = package_mod.prepare_safe_stage_dir(Path(tmp) / "stage")
            notice = stage / "versions/0.61.2/legal/swift/pkg/LICENSE"
            notice.parent.mkdir(parents=True)
            notice.write_bytes(b"license")
            notice.chmod(0o444)
            package_mod.prepare_safe_stage_dir(stage)
            self.assertFalse(notice.exists())
            self.assertTrue((stage / package_mod.STAGE_MARKER_FILE).is_file())

    def test_rejects_replaced_installer_and_sources_before_signing(self):
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp)
            stage = out / "stage"
            stage.mkdir()
            files = [out / f"TagExplosion-0.61.2-windows-{suffix}" for suffix in
                     ("x64-setup.exe", "native-sources.zip", "validation-sources.zip", "pdf-validation-sources.zip")]
            for file in files:
                file.write_bytes(b"original")
            args = (stage, out, "0.61.2", files[0])
            with self.assertRaises(RuntimeError):
                package_mod.verify_build_receipt(*args)
            (stage / ".tagx-build.json").write_text(json.dumps(package_mod.package_hashes(out, "0.61.2")))
            package_mod.verify_build_receipt(*args)
            for file in files:
                file.write_bytes(b"replaced")
                with self.assertRaises(RuntimeError):
                    package_mod.verify_build_receipt(*args)
                file.write_bytes(b"original")

    def test_gitattributes_protects_validator_and_license_trees_from_crlf(self):
        attrs = (ROOT / ".gitattributes").read_text(encoding="utf-8")
        self.assertIn("licenses/** -text -whitespace", attrs)
        self.assertIn("scripts/resources/** -text -whitespace", attrs)

    def test_nsis_script_is_per_user_uses_marker_and_aborts_on_uninstall_error(self):
        nsi = (ROOT / "scripts/windows/installer.nsi").read_text(encoding="utf-8")
        self.assertIn("RequestExecutionLevel user", nsi)
        self.assertIn("$LOCALAPPDATA\\Programs\\TagExplosion", nsi)
        self.assertIn("CheckOwnedInstallMarker", nsi)
        self.assertIn("tag-explosion-install-v1", nsi)
        self.assertNotIn('IfFileExists "$INSTDIR\\current.json" dir_ok', nsi)
        self.assertIn("--nsis-activate", nsi)
        self.assertIn("--nsis-path-add", nsi)
        self.assertIn("--nsis-uninstall-owned", nsi)
        self.assertIn("VerifyInstallDirOwnership", nsi)
        self.assertIn("Deinstallation abgebrochen:", nsi)
        self.assertNotIn("HKLM", nsi)
        self.assertNotIn("powershell.exe", nsi)
        self.assertNotIn('RMDir /r "$INSTDIR\\versions"', nsi)
        self.assertNotIn('RMDir /r "$INSTDIR\\bin"', nsi)


if __name__ == "__main__":
    unittest.main(verbosity=2)
