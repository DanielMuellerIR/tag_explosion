#!/usr/bin/env python3
"""Baut die gepinnten dynamischen Windows-x64-Bibliotheken für Tag Explosion.

Alle Bibliotheken werden per SHA-256 geprüft und dynamisch (DLL) gegen die
MSVC-Laufzeit gebaut. TagLib bleibt strikt dynamisch (`tag.dll`, `tag_c.dll`),
`qpdf_static.lib` wird entfernt, damit kein statisches QPDF gelinkt wird.
"""
import argparse
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import tarfile
import urllib.request
import zipfile


ARTIFACTS = {
    "zlib": (
        "zlib-1.4.tar.gz",
        "https://zlib.net/zlib-1.4.tar.gz",
        "02dd159783677a749c04adbdd02b55b8a2bcc7e054f51b76b549199a916ad584",
    ),
    "utfcpp": (
        "utfcpp-5.0.1.tar.gz",
        "https://github.com/nemtrif/utfcpp/archive/refs/tags/v5.0.1.tar.gz",
        "e9f2bf7fa5f6a0729cbdb9084658951a05016962c223924b956b1f0f1f607942",
    ),
    "taglib": (
        "taglib-2.3.2.tar.gz",
        "https://taglib.org/releases/taglib-2.3.2.tar.gz",
        "3ca2d8afaa7f1cf7f6ed10e511ebc368bfacd6dcaa3dbfa690b89e502e8963dc",
    ),
    "xz": (
        "xz-5.8.5.tar.gz",
        "https://github.com/tukaani-project/xz/releases/download/v5.8.5/xz-5.8.5.tar.gz",
        "7393bd41ebac79c9817547f27b599a55db5574978f5902453f5a9e6665fec789",
    ),
    "curl": (
        "curl-8.24.0.tar.gz",
        "https://curl.se/download/curl-8.24.0.tar.gz",
        "879678355aba249bff88332d297dae28c606dbd435720faa52d166c2abf15ef4",
    ),
    "qpdf": (
        "qpdf-12.4.4-msvc64.zip",
        "https://github.com/qpdf/qpdf/releases/download/v12.4.4/qpdf-12.4.4-msvc64.zip",
        "1923ff288877af3ed67dcf3cfa2ef17eebb7e7b230f6775beeb2aa85dbd6cdad",
    ),
}


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        while chunk := stream.read(1024 * 1024):
            digest.update(chunk)
    return digest.hexdigest()


def download(name: str, url: str, expected_sha: str, cache_dir: Path) -> Path:
    cache_dir.mkdir(parents=True, exist_ok=True)
    destination = cache_dir / name
    if destination.exists() and sha256_file(destination) == expected_sha:
        return destination
    print(f"Lade {name} ...", flush=True)
    tmp = destination.with_suffix(destination.suffix + ".part")
    req = urllib.request.Request(url, headers={"User-Agent": "TagExplosion-Windows-Build"})
    with urllib.request.urlopen(req, timeout=120) as response, tmp.open("wb") as out:
        shutil.copyfileobj(response, out)
    actual = sha256_file(tmp)
    if actual != expected_sha:
        tmp.unlink(missing_ok=True)
        raise RuntimeError(f"SHA-256 stimmt nicht für {name}: erwartet {expected_sha}, erhalten {actual}")
    tmp.replace(destination)
    return destination


def extract_tar(archive: Path, destination: Path) -> Path:
    destination.mkdir(parents=True, exist_ok=True)
    with tarfile.open(archive, "r:gz") as tar:
        tar.extractall(destination)
    roots = [entry for entry in destination.iterdir() if entry.is_dir()]
    if len(roots) != 1:
        raise RuntimeError(f"Unerwartete Archivstruktur in {archive.name}")
    return roots[0]


def run_cmake(source: Path, build: Path, prefix: Path, extra_args: list[str], jobs: int) -> None:
    generator = "Ninja" if shutil.which("ninja") else "NMake Makefiles"
    configure = [
        "cmake",
        "-S", str(source),
        "-B", str(build),
        "-G", generator,
        "-DCMAKE_BUILD_TYPE=Release",
        f"-DCMAKE_INSTALL_PREFIX={prefix}",
        f"-DCMAKE_PREFIX_PATH={prefix}",
        "-DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreadedDLL",
        *extra_args,
    ]
    subprocess.run(configure, check=True)
    build_cmd = ["cmake", "--build", str(build), "--config", "Release"]
    if generator == "Ninja":
        build_cmd += ["--parallel", str(jobs)]
    subprocess.run(build_cmd, check=True)
    subprocess.run(["cmake", "--install", str(build), "--config", "Release"], check=True)


def install_qpdf(archive: Path, work_dir: Path, prefix: Path) -> None:
    qpdf_dir = work_dir / "qpdf"
    with zipfile.ZipFile(archive) as zf:
        zf.extractall(qpdf_dir)
    roots = [entry for entry in qpdf_dir.iterdir() if entry.is_dir()]
    root = roots[0] if len(roots) == 1 else qpdf_dir
    for sub in ("include", "lib", "bin"):
        src = root / sub
        if src.exists():
            shutil.copytree(src, prefix / sub, dirs_exist_ok=True)
    # Statisches QPDF entfernen, damit ausschließlich gegen qpdf30.dll gelinkt wird.
    for static_lib in (prefix / "lib").glob("qpdf_static*.lib"):
        static_lib.unlink()


def ensure_zlib_aliases(prefix: Path) -> None:
    lib_dir = prefix / "lib"
    candidates = [lib_dir / "zlib.lib", lib_dir / "libz.lib", lib_dir / "zdll.lib"]
    source = next((p for p in candidates if p.exists()), None)
    if not source:
        raise RuntimeError("Kein zlib-Import-Library unter lib/ gefunden")
    for alias in ("zlib.lib", "z.lib", "libz.lib"):
        target = lib_dir / alias
        if not target.exists():
            shutil.copyfile(source, target)


def verify_prefix(prefix: Path) -> None:
    required_bins = ["tag.dll", "tag_c.dll", "liblzma.dll", "libcurl.dll", "qpdf30.dll"]
    missing = [name for name in required_bins if not (prefix / "bin" / name).exists()]
    if missing:
        raise RuntimeError(f"Fehlende dynamische DLLs unter {prefix / 'bin'}: {', '.join(missing)}")
    if list((prefix / "lib").glob("qpdf_static*.lib")):
        raise RuntimeError("qpdf_static.lib darf nicht im Installationspräfix liegen")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--prefix", type=Path, required=True, help="Zielpräfix mit include/, lib/, bin/")
    parser.add_argument("--work", type=Path, required=True, help="Temporäres Bauverzeichnis")
    parser.add_argument("--cache", type=Path, help="Download-Cache (Standard: <work>/downloads)")
    parser.add_argument("--jobs", type=int, default=max(1, min(4, os.cpu_count() or 2)))
    args = parser.parse_args()

    prefix = args.prefix.resolve()
    work = args.work.resolve()
    cache = (args.cache or (work / "downloads")).resolve()
    prefix.mkdir(parents=True, exist_ok=True)
    work.mkdir(parents=True, exist_ok=True)

    downloaded = {
        key: download(filename, url, digest, cache)
        for key, (filename, url, digest) in ARTIFACTS.items()
    }

    zlib_src = extract_tar(downloaded["zlib"], work / "src-zlib")
    run_cmake(zlib_src, work / "build-zlib", prefix, [
        "-DZLIB_BUILD_TESTING=OFF",
        "-DZLIB_BUILD_SHARED=ON",
        "-DZLIB_BUILD_STATIC=OFF",
    ], args.jobs)
    ensure_zlib_aliases(prefix)

    utfcpp_src = extract_tar(downloaded["utfcpp"], work / "src-utfcpp")
    run_cmake(utfcpp_src, work / "build-utfcpp", prefix, [
        "-DUTF8_TESTS=OFF",
        "-DUTF8_SAMPLES=OFF",
    ], args.jobs)

    taglib_src = extract_tar(downloaded["taglib"], work / "src-taglib")
    run_cmake(taglib_src, work / "build-taglib", prefix, [
        "-DBUILD_SHARED_LIBS=ON",
        "-DBUILD_TESTING=OFF",
        "-DBUILD_EXAMPLES=OFF",
        "-DWITH_ZLIB=ON",
    ], args.jobs)

    xz_src = extract_tar(downloaded["xz"], work / "src-xz")
    run_cmake(xz_src, work / "build-xz", prefix, [
        "-DBUILD_SHARED_LIBS=ON",
        "-DBUILD_TESTING=OFF",
        "-DXZ_TOOL_XZ=OFF",
        "-DXZ_TOOL_XZDEC=OFF",
        "-DXZ_TOOL_LZMADEC=OFF",
        "-DXZ_TOOL_LZMAINFO=OFF",
        "-DXZ_TOOL_SCRIPTS=OFF",
        "-DXZ_DOC=OFF",
    ], args.jobs)

    curl_src = extract_tar(downloaded["curl"], work / "src-curl")
    run_cmake(curl_src, work / "build-curl", prefix, [
        "-DBUILD_SHARED_LIBS=ON",
        "-DBUILD_CURL_EXE=OFF",
        "-DBUILD_TESTING=OFF",
        "-DCURL_USE_SCHANNEL=ON",
        "-DCURL_USE_LIBPSL=OFF",
        "-DUSE_LIBIDN2=OFF",
        "-DCURL_ZLIB=ON",
        "-DCURL_BROTLI=OFF",
        "-DCURL_ZSTD=OFF",
        "-DHTTP_ONLY=ON",
        "-DENABLE_CURL_MANUAL=OFF",
    ], args.jobs)

    install_qpdf(downloaded["qpdf"], work, prefix)
    verify_prefix(prefix)
    print(f"Windows-Abhängigkeiten bereit unter: {prefix}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
