#!/usr/bin/env python3
"""Baut GUI, Launcher und CLI-Starter für Windows x64 ohne lokale Quellpfade."""
import os
from pathlib import Path
import subprocess


def main() -> None:
    root = Path(__file__).resolve().parents[2]
    env = os.environ.copy()
    # Auch ein gestripptes Programm enthält Pfade aus Rust-Fehlermeldungen.
    # Cargo trennt codierte Optionen unabhängig von Leerzeichen im Pfad.
    flags = env.get("CARGO_ENCODED_RUSTFLAGS")
    options = flags.split("\x1f") if flags is not None else env.get("RUSTFLAGS", "").split()
    paths = [(Path.home(), "tools"), (root, "src")]
    for key in ("CARGO_HOME", "RUSTUP_HOME", "CARGO_TARGET_DIR"):
        if env.get(key):
            paths.append((Path(env[key]).resolve(), key.lower()))
    for path, alias in paths:
        options.append(f"--remap-path-prefix={path}=Z:/{alias}")
    env["CARGO_ENCODED_RUSTFLAGS"] = "\x1f".join(options)
    # Ohne das Produktionsprotokoll erzeugt generate_context! auch bei
    # --release einen Entwicklungskontext samt absolutem Konfigurationspfad.
    subprocess.run([
        "cargo", "build", "--manifest-path", "Windows/Cargo.toml", "--release",
        "--features", "tauri/custom-protocol", "--locked", "--target", "x86_64-pc-windows-msvc", "--bins",
    ], cwd=root, env=env, check=True)


if __name__ == "__main__":
    main()
