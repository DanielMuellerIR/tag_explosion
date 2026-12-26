#!/usr/bin/env python3
"""Negative Auslieferungsfälle gegen die tatsächlich erzeugten Quellen-ZIPs."""
import argparse
import importlib.util
from pathlib import Path
import shutil
import stat
import sys
import tempfile
import unittest
from unittest import mock
import zipfile

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / 'scripts'))
spec = importlib.util.spec_from_file_location('distribution', ROOT / 'scripts/verify-validation-distribution.py')
distribution = importlib.util.module_from_spec(spec)
spec.loader.exec_module(distribution)
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--app', type=Path, required=True)
parser.add_argument('--artifacts', type=Path, required=True)
parser.add_argument('--version', required=True)
options = parser.parse_args()


class DistributionTests(unittest.TestCase):
    def test_actual_source_zips_match_app(self):
        result = distribution.verify_app(options.app, options.artifacts, options.version)
        self.assertEqual(result['sources']['xml']['classes'], 4954)
        self.assertEqual(result['sources']['pdf']['classes'], 6824)

    def test_ffmpeg_cannot_enter_release(self):
        for name in ("ffmpeg", "FFprobe", "libavcodec.62.dylib", "libswresample.a"):
            with self.subTest(name=name), tempfile.TemporaryDirectory() as temporary:
                app = Path(temporary)
                (app / name).touch()
                with self.assertRaisesRegex(distribution.core.ComplianceError, "FFmpeg-Bestandteil"):
                    distribution.verify_preview_dependencies(app)

    def test_bundle_symlinks(self):
        with tempfile.TemporaryDirectory() as temporary:
            app = Path(temporary) / "App.app"
            app.mkdir()
            (app / "helper").write_bytes(bytes.fromhex("cffaedfe00000000"))
            alias = app / "alias"
            (app.parent / "outside").touch()
            with mock.patch.object(distribution.subprocess, "check_output", return_value=""):
                alias.symlink_to("helper")
                self.assertEqual(distribution.verify_preview_dependencies(app), 1)
                (app.parent / "ffmpeg").mkdir()
                alias.unlink()
                alias.symlink_to("../ffmpeg/../App.app/helper")
                with self.assertRaisesRegex(distribution.core.ComplianceError, "FFmpeg-Verweis"):
                    distribution.verify_preview_dependencies(app)
                for target in ("../outside", "missing", "alias"):
                    with self.subTest(target=target):
                        alias.unlink()
                        alias.symlink_to(target)
                        with self.assertRaises(distribution.core.ComplianceError):
                            distribution.verify_preview_dependencies(app)

    def test_ffmpeg_link_blocks_release(self):
        with tempfile.TemporaryDirectory() as temporary:
            app = Path(temporary)
            (app / "helper").write_bytes(bytes.fromhex("cffaedfe00000000"))
            linked = "helper:\n\t@rpath/libavformat.62.dylib (compatibility version 62.0.0, current version 62.0.0)\n"
            with mock.patch.object(distribution.subprocess, "check_output", return_value=linked):
                with self.assertRaisesRegex(distribution.core.ComplianceError, "FFmpeg-Verknüpfung"):
                    distribution.verify_preview_dependencies(app)

    def test_missing_pdf_sources_blocks_distribution(self):
        with tempfile.TemporaryDirectory() as temporary:
            target = Path(temporary)
            name = f'TagExplosion-{options.version}-validation-sources.zip'
            shutil.copyfile(options.artifacts / name, target / name)
            with self.assertRaises(distribution.core.ComplianceError):
                distribution.verify_app(options.app, target, options.version)

    def test_other_app_version_is_rejected(self):
        with self.assertRaises(distribution.core.ComplianceError):
            distribution.verify_app(options.app, options.artifacts, '999.0.0')

    def test_own_mit_license_is_required(self):
        with tempfile.TemporaryDirectory() as temporary:
            app = Path(temporary) / 'App.app'
            resources = app / 'Contents/Resources'
            resources.mkdir(parents=True)
            shutil.copyfile(options.app / 'Contents/Info.plist', app / 'Contents/Info.plist')
            with self.assertRaisesRegex(distribution.core.ComplianceError, 'LICENSE'):
                distribution.verify_app(app, options.artifacts, options.version)

    def test_missing_cli_blocks_distribution(self):
        with tempfile.TemporaryDirectory() as temporary:
            app = Path(temporary) / 'App.app'
            resources = app / 'Contents/Resources'
            resources.mkdir(parents=True)
            shutil.copyfile(options.app / 'Contents/Info.plist', app / 'Contents/Info.plist')
            shutil.copyfile(options.app / 'Contents/Resources/LICENSE', resources / 'LICENSE')
            shutil.copyfile(options.app / 'Contents/Resources/Third-Party-Licenses.md',
                            resources / 'Third-Party-Licenses.md')
            with self.assertRaisesRegex(distribution.core.ComplianceError, 'tagx'):
                distribution.verify_app(app, options.artifacts, options.version)

    def test_unsafe_archive_is_rejected(self):
        for name, mode in [('source/../../outside', stat.S_IFREG), ('source/link', stat.S_IFLNK)]:
            with self.subTest(name=name), tempfile.TemporaryDirectory() as temporary:
                root = Path(temporary)
                archive = root / 'source.zip'
                with zipfile.ZipFile(archive, 'w') as output:
                    entry = zipfile.ZipInfo(name)
                    entry.external_attr = (mode | 0o644) << 16
                    output.writestr(entry, 'target')
                destination = root / 'unpacked'
                destination.mkdir()
                with self.assertRaises(distribution.core.ComplianceError):
                    distribution.unpack_sources(archive, destination)

    def test_case_collision_is_rejected(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            archive = root / 'source.zip'
            with zipfile.ZipFile(archive, 'w') as output:
                output.writestr('source/NOTICE', 'first')
                output.writestr('source/notice', 'second')
            destination = root / 'unpacked'
            destination.mkdir()
            with self.assertRaises(distribution.core.ComplianceError):
                distribution.unpack_sources(archive, destination)

    def test_taglib_source_archive_verification(self):
        archive_name, expected_sha = distribution.expected_taglib_source()
        self.assertTrue(archive_name.startswith('taglib-') and archive_name.endswith('.tar.gz'))
        self.assertEqual(len(expected_sha), 64)
        with tempfile.TemporaryDirectory() as temporary:
            artifacts = Path(temporary)
            with self.assertRaisesRegex(distribution.core.ComplianceError, 'TagLib-Quellenarchiv fehlt'):
                distribution.verify_taglib_source(artifacts)
            target = artifacts / archive_name
            target.write_bytes(b'corrupted')
            with self.assertRaisesRegex(distribution.core.ComplianceError, 'SHA-256'):
                distribution.verify_taglib_source(artifacts)
            with mock.patch.object(distribution.core, 'digest', return_value=expected_sha):
                verified = distribution.verify_taglib_source(artifacts)
                self.assertEqual(verified, {'file': archive_name, 'sha256': expected_sha})
            real_file = artifacts / 'real.tar.gz'
            real_file.write_bytes(b'dummy')
            target.unlink()
            target.symlink_to(real_file)
            with self.assertRaisesRegex(distribution.core.ComplianceError, 'TagLib-Quellenarchiv fehlt'):
                distribution.verify_taglib_source(artifacts)


unittest.main(argv=[sys.argv[0]], verbosity=2)
