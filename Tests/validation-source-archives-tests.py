"""Prüft Quellen-ZIPs und Hardlink-Fallbacks ohne Release-Artefakte."""
import errno
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
from validation_source_archives import create_archive, deduplicate


class ValidationSourceArchivesTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.directory = Path(temporary.name)
        self.paths = [self.directory / f"TagExplosion-1.0.{patch}-validation-sources.zip"
                      for patch in range(3)]

    def test_create_shares_verified_archive(self):
        sources = self.directory / "sources"
        sources.mkdir()
        (sources / "NOTICE").write_text("Lizenz", encoding="utf-8")
        create_archive(sources, self.paths[0])
        create_archive(sources, self.paths[1])
        self.assertTrue(self.paths[0].samefile(self.paths[1]))
        with zipfile.ZipFile(self.paths[1]) as archive:
            self.assertEqual(archive.read("sources/NOTICE").decode(), "Lizenz")
        with patch("validation_source_archives.os.link", side_effect=OSError(errno.EMLINK, "Linklimit")):
            create_archive(sources, self.paths[2])
        self.assertFalse(self.paths[0].samefile(self.paths[2]))
        self.assertEqual(self.paths[0].read_bytes(), self.paths[2].read_bytes())

    def test_deduplicate_resumes_from_next_anchor_at_link_limit(self):
        create_link = os.link
        for path in self.paths:
            path.write_bytes(b"identical")

        def link(source, destination):
            if source == self.paths[0]:
                raise OSError(errno.EMLINK, "Linklimit")
            create_link(source, destination)

        with patch("validation_source_archives.os.link", side_effect=link):
            deduplicate(self.directory)
        self.assertFalse(self.paths[0].samefile(self.paths[1]))
        self.assertTrue(self.paths[1].samefile(self.paths[2]))
        self.assertEqual([path.read_bytes() for path in self.paths], [b"identical"] * 3)

    def test_deduplicate_leaves_paths_when_links_are_unavailable(self):
        for path in self.paths:
            path.write_bytes(b"identical")
        for code in (errno.ENOTSUP, errno.EPERM):
            with self.subTest(code=code), patch(
                "validation_source_archives.os.link", side_effect=OSError(code, "keine Hardlinks")
            ):
                deduplicate(self.directory)
                self.assertEqual(len({path.stat().st_ino for path in self.paths}), 3)


if __name__ == "__main__":
    unittest.main()
