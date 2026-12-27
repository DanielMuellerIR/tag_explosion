#!/usr/bin/env python3
"""Windows-IPC-Integrationssuite gegen die echte `tagx-engine.exe`.

Prüft `_O_BINARY`-Framing, erweitertes `hello`, Unicode-Dateipfade,
Revisions- & Stale-Konfliktschutz, die Update-Sperre bei offenen Entwürfen,
Batch-Edit/Cover/Inspektor sowie das E1-Sitzungssicherungs-Aufräumen bei
regulärem `shutdown` gegenüber Absturz-Erhalt.
"""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import threading
import queue

if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
if hasattr(sys.stderr, "reconfigure"):
    sys.stderr.reconfigure(encoding="utf-8", errors="replace")


class EngineSession:
    def __init__(self, executable: Path, env: dict[str, str]):
        self.proc = subprocess.Popen(
            [str(executable)],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            env=env,
            bufsize=0,
        )
        self.sequence = 0
        self.responses: dict[int, dict] = {}
        self._queue: queue.Queue[bytes | None] = queue.Queue()
        self._raw_crlf_seen = False
        self._reader = threading.Thread(target=self._read_loop, daemon=True)
        self._reader.start()

    def _read_loop(self) -> None:
        assert self.proc.stdout is not None
        try:
            while True:
                line = self.proc.stdout.readline()
                if not line:
                    self._queue.put(None)
                    return
                if line.endswith(b"\r\n"):
                    self._raw_crlf_seen = True
                self._queue.put(line)
        except Exception:
            self._queue.put(None)

    def call(self, method: str, params: dict | None = None, session: str = "main", error: str | None = None):
        assert self.proc.stdin is not None
        self.sequence += 1
        req_id = self.sequence
        payload = json.dumps({"id": req_id, "session": session, "method": method, "params": params or {}}, ensure_ascii=False).encode("utf-8") + b"\n"
        self.proc.stdin.write(payload)
        self.proc.stdin.flush()
        while req_id not in self.responses:
            try:
                raw = self._queue.get(timeout=30)
            except queue.Empty:
                raise AssertionError(f"Engine antwortet nicht auf {method}")
            if raw is None:
                stderr_out = self.proc.stderr.read().decode("utf-8", errors="replace") if self.proc.stderr else ""
                raise AssertionError(f"Engine unerwartet beendet bei {method}: {stderr_out}")
            msg = json.loads(raw.decode("utf-8"))
            self.responses[msg["id"]] = msg
        resp = self.responses.pop(req_id)
        if error is not None:
            assert resp.get("error") and resp["error"].get("code") == error, f"Erwarteter Fehler {error}, erhalten: {resp}"
            return resp["error"]
        assert not resp.get("error"), f"Unerwarteter Fehler bei {method}: {resp}"
        return resp.get("result")

    def close(self) -> None:
        if self.proc.stdin:
            try:
                self.proc.stdin.close()
            except Exception:
                pass
        if self.proc.poll() is None:
            try:
                self.proc.wait(timeout=10)
            except subprocess.TimeoutExpired:
                self.proc.kill()
                self.proc.wait(timeout=5)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--engine", type=Path, required=True, help="Pfad zu tagx-engine.exe")
    parser.add_argument("--fixtures", type=Path, default=Path("Tests/TagExplosionCoreTests/Fixtures/generated"))
    parser.add_argument("--version-file", type=Path, default=Path("VERSION"))
    args = parser.parse_args()

    engine_exe = args.engine.resolve()
    assert engine_exe.is_file(), f"Engine fehlt: {engine_exe}"
    expected_version = args.version_file.read_text(encoding="utf-8").strip().splitlines()[0].strip()

    sample_mp3 = args.fixtures / "sample.mp3"
    cover_png = args.fixtures / "cover-alpha.png"
    assert sample_mp3.is_file(), f"Fixture fehlt: {sample_mp3}"
    assert cover_png.is_file(), f"Cover-Fixture fehlt: {cover_png}"

    with tempfile.TemporaryDirectory(prefix="tagx-win-ipc-") as tmp:
        work = Path(tmp)
        local_app_data = work / "localappdata"
        local_app_data.mkdir()
        env = dict(os.environ)
        env["LOCALAPPDATA"] = str(local_app_data)
        env["TAGX_DESKTOP_LANGUAGE"] = "de"

        # --- Lauf 1: Voller Protokoll-, Konflikt-, Dirty-Update- und E1-Shutdown-Durchlauf ---
        eng = EngineSession(engine_exe, env)
        try:
            hello = eng.call("hello")
            assert hello["protocolVersion"] == 1, hello
            assert hello["platform"] == "windows", hello
            assert hello["architecture"] in ("x86_64", "arm64"), hello
            assert hello["version"] == expected_version, hello
            assert hello["sessionBackup"] is True, hello
            assert hello["pdfExtraction"] is True, hello
            assert hello["coverConversion"] is True, hello

            uni_dir = work / "Medien_Äöüß_日本語"
            uni_dir.mkdir()
            media = uni_dir / "Lied_Äöüß_日本語_🎵.mp3"
            shutil.copyfile(sample_mp3, media)

            state = eng.call("open", {"paths": [str(media)]})
            assert state["total"] == 1, state
            media_path = state["entries"][0]["path"]

            # Die globale Prüfung schließt auch bei einem Teiltreffer alle Dateien ein.
            second = uni_dir / "Second.mp3"
            shutil.copyfile(sample_mp3, second)
            eng.call("open", {"paths": [str(media), str(second)]}, session="check")
            filtered = eng.call("filter", {"search": "Second"}, session="check")
            assert len(filtered["entries"]) == 1 and filtered["total"] == 2, filtered
            checked = eng.call("check", {"allLoaded": True}, session="check")
            assert checked["checkedFiles"] == 2, checked
            eng.call("close", {}, session="check")

            values = eng.call("entry", {"path": media_path})
            # Enthalte absichtlich Ctrl-Z (0x1A) nicht im JSON, aber Umlaute + Emoji + CJK
            values["properties"] = [
                {"key": "TITLE", "value": "IPC Titel Äöüß 日本語 🎵"},
                {"key": "ARTIST", "value": "Windows Engine"},
            ]
            eng.call("edit", {"path": media_path, "values": values, "revision": -1}, error="revision_changed")
            state = eng.call("edit", {"path": media_path, "values": values, "revision": state["revision"]})
            assert state["dirty"] is True

            # Zweites Fenster öffnet dieselbe Datei (alter Stand -> Stale-Konflikt nach Save)
            other = eng.call("open", {"paths": [str(media)]}, session="other")
            assert other["dirty"] is False

            # Ungespeicherter Entwurf in main sperrt prepareUpdate, beginUpdate und shutdown
            assert eng.call("prepareUpdate") is False
            assert eng.call("beginUpdate") is False
            assert eng.call("shutdown")["ok"] is False

            state = eng.call("saveAll", {"revision": state["revision"]})
            assert state["dirty"] is False and not state.get("alert"), state

            # E1-Sitzungssicherung muss unter LOCALAPPDATA\TagExplosion\Backups\<session>\ liegen
            backups_root = local_app_data / "TagExplosion" / "Backups"
            sessions_before = [p for p in backups_root.iterdir() if p.is_dir()] if backups_root.exists() else []
            assert len(sessions_before) == 1, f"Erwartete genau 1 Sitzungsordner: {sessions_before}"
            backup_files = list(sessions_before[0].rglob("*"))
            assert any(p.is_file() for p in backup_files), f"Keine Backup-Datei gefunden in {sessions_before[0]}"

            # Zweites Fenster bearbeitet und versucht zu speichern -> Stale-Konflikt
            old = eng.call("entry", {"path": media_path}, session="other")
            old["properties"] = [{"key": "TITLE", "value": "Veraltet"}]
            other = eng.call("edit", {"path": media_path, "values": old, "revision": other["revision"]}, session="other")
            other = eng.call("saveAll", {"revision": other["revision"]}, session="other")
            assert other.get("staleWrite"), other
            eng.call("resolve", {"overwrite": False}, session="other")

            # other ist noch dirty -> sperrt Update & Shutdown
            assert eng.call("state", session="other")["dirty"] is True
            assert eng.call("prepareUpdate") is False
            assert eng.call("beginUpdate") is False
            assert eng.call("shutdown")["ok"] is False

            # other schließen & verwerfen
            close_res = eng.call("close", session="other")
            assert close_res["closed"] is False and close_res["state"].get("conflict"), close_res
            eng.call("resolve", {"dirty": "discard"}, session="other")

            # Jetzt sind alle Entwürfe sauber -> Update-Sperre funktioniert
            assert eng.call("prepareUpdate") is True
            assert eng.call("beginUpdate") is True
            eng.call("edit", {"path": media_path, "values": values, "revision": state["revision"]}, error="busy")
            assert eng.call("endUpdate") is True

            # Inspektor & Cover-Umwandlung (WIC)
            insp = eng.call("inspectorOpen", {"path": media_path})
            assert insp["document"]["formatID"], insp
            eng.call("inspectorClose")
            state = eng.call("setCover", {"path": media_path, "source": str(cover_png), "revision": state["revision"]})
            state = eng.call("convertCover", {"path": media_path, "maxPixelSize": 32, "format": "jpeg", "stripMetadata": True, "revision": state["revision"]})
            state = eng.call("saveAll", {"revision": state["revision"]})
            assert state["dirty"] is False

            # Regulärer shutdown räumt E1-Sitzungssicherung sauber auf
            shut = eng.call("shutdown")
            assert shut["ok"] is True and shut["cleanedSessions"] >= 1, shut
            assert not sessions_before[0].exists(), f"Sitzungsordner nach regulärem shutdown nicht aufgeräumt: {sessions_before[0]}"

            # _O_BINARY-Garantie: niemals \r\n auf JSONL-stdout
            assert eng._raw_crlf_seen is False, "tagx-engine.exe schrieb CRLF statt LF auf stdout!"
        finally:
            eng.close()

        # --- Lauf 2: Simulierter Absturz (kill ohne shutdown) erhält E1-Sitzungssicherung ---
        eng_crash = EngineSession(engine_exe, env)
        try:
            crash_mp3 = work / "Absturz_Äöü.mp3"
            shutil.copyfile(sample_mp3, crash_mp3)
            st = eng_crash.call("open", {"paths": [str(crash_mp3)]})
            p = st["entries"][0]["path"]
            entry = eng_crash.call("entry", {"path": p})
            entry["properties"] = [{"key": "TITLE", "value": "Vor Absturz"}]
            st = eng_crash.call("edit", {"path": p, "values": entry, "revision": st["revision"]})
            st = eng_crash.call("saveAll", {"revision": st["revision"]})
            assert st["dirty"] is False
            backups_root = local_app_data / "TagExplosion" / "Backups"
            crash_sessions = [d for d in backups_root.iterdir() if d.is_dir()]
            assert len(crash_sessions) == 1, crash_sessions
            eng_crash.proc.kill()
            eng_crash.proc.wait(timeout=5)
            assert crash_sessions[0].exists() and any(f.is_file() for f in crash_sessions[0].rglob("*")), \
                "Absturz-Sicherung darf ohne reguläres shutdown nicht gelöscht werden"
        finally:
            eng_crash.close()

        # --- Lauf 3: Ungültiges JSON beendet Worker definiert mit Exit-Code 2 ---
        eng_bad = EngineSession(engine_exe, env)
        try:
            assert eng_bad.proc.stdin is not None
            eng_bad.proc.stdin.write(b"{not-json}\n")
            eng_bad.proc.stdin.flush()
            eng_bad.proc.stdin.close()
            rc = eng_bad.proc.wait(timeout=10)
            assert rc == 2, f"Erwarteter Exit-Code 2 bei Protokollfehler, erhalten {rc}"
        finally:
            eng_bad.close()

    print("WINDOWS_IPC_INTEGRATION_PASSED: _O_BINARY, hello, Unicode, Stale, Dirty-Update-Lock, WIC, E1-Shutdown-Cleanup & Crash-Preserve OK")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
