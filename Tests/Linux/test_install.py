#!/usr/bin/env python3
"""Unit-Tests für Pfadprüfung, UPG-Berechtigungen und XDG-Handling in Linux/install.py."""
import errno
import importlib.util
import json
import os
from pathlib import Path
import tempfile
from types import SimpleNamespace
import unittest
from unittest import mock

REPO_ROOT = Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location('linux_install', REPO_ROOT / 'Linux/install.py')
INSTALL = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(INSTALL)


class InstallUnitTests(unittest.TestCase):
    def test_resolve_xdg_config_root_ignores_empty_and_relative(self):
        with tempfile.TemporaryDirectory(prefix='tagx-install-xdg-') as tmp:
            real_tmp = Path(os.path.realpath(tmp))
            home = real_tmp / 'home'
            home.mkdir()
            with mock.patch.dict(os.environ, {'HOME': str(home), 'XDG_CONFIG_HOME': ''}, clear=False):
                self.assertEqual(INSTALL.resolve_xdg_config_root(), home / '.config')
            with mock.patch.dict(os.environ, {'HOME': str(home), 'XDG_CONFIG_HOME': 'rel/cfg'}, clear=False):
                self.assertEqual(INSTALL.resolve_xdg_config_root(), home / '.config')
            custom = real_tmp / 'custom-cfg'
            with mock.patch.dict(os.environ, {'HOME': str(home), 'XDG_CONFIG_HOME': str(custom)}, clear=False):
                self.assertEqual(INSTALL.resolve_xdg_config_root(), custom)
            with mock.patch.dict(os.environ, {'HOME': str(home), 'XDG_CONFIG_HOME': '/tmp/../etc'}, clear=False):
                with self.assertRaisesRegex(ValueError, r'\.\.'):
                    INSTALL.resolve_xdg_config_root()

    def test_normalize_and_open_creates_multilevel_dest_outside_home(self):
        with tempfile.TemporaryDirectory(prefix='tagx-install-dest-') as tmp:
            work = Path(tmp)
            home = work / 'home'
            home.mkdir()
            nested = work / 'custom-root' / 'sub' / 'tag-explosion'
            with mock.patch.dict(os.environ, {'HOME': str(home)}, clear=False):
                normalized = INSTALL.normalize_trusted_path(nested)
                fd = INSTALL.open_trusted_dir_chain(normalized, create_under_owned_parent=True)
                try:
                    self.assertTrue(normalized.is_dir())
                finally:
                    os.close(fd)

    def test_symlinked_home_accepted_but_symlinked_local_bin_rejected(self):
        with tempfile.TemporaryDirectory(prefix='tagx-install-sym-') as tmp:
            real_tmp = Path(os.path.realpath(tmp))
            real_home = real_tmp / 'real-home'
            real_home.mkdir()
            link_home = real_tmp / 'link-home'
            link_home.symlink_to(real_home)
            appimage = real_home / 'TagExplosion.AppImage'
            appimage.write_bytes(b'\x7fELF0000AI\x02')

            with mock.patch.dict(os.environ, {'HOME': str(link_home)}, clear=False):
                link_path, state = INSTALL.install_cli_link(appimage)
                self.assertEqual(state, 'installed')
                self.assertEqual(link_path, real_home / '.local/bin/tagx')

            # Symlink innerhalb von ~/.local/bin muss weiterhin mit ELOOP/ValueError scheitern.
            bad_home = real_tmp / 'bad-home'
            (bad_home / '.local').mkdir(parents=True)
            decoy = real_tmp / 'decoy'
            decoy.mkdir()
            (bad_home / '.local/bin').symlink_to(decoy)
            with mock.patch.dict(os.environ, {'HOME': str(bad_home)}, clear=False):
                with self.assertRaisesRegex(ValueError, 'Symlink'):
                    INSTALL.install_cli_link(appimage)

    def test_parent_traversal_rejected(self):
        with self.assertRaisesRegex(ValueError, r'\.\.'):
            INSTALL.normalize_trusted_path('/tmp/a/../b')

    def test_group_writable_rejected_with_chmod_hint_when_not_local_upg(self):
        with tempfile.TemporaryDirectory(prefix='tagx-install-mode-') as tmp:
            real_tmp = Path(os.path.realpath(tmp))
            target = real_tmp / 'dir'
            target.mkdir()
            os.chmod(target, 0o775)
            with mock.patch.object(INSTALL, 'is_local_private_user_group', return_value=False):
                with self.assertRaisesRegex(ValueError, r'chmod go-w --'):
                    INSTALL.open_trusted_dir_chain(target)

    def test_linux_upg_allows_0775_only_without_acl_or_shared_gid_or_remote_nss(self):
        fake_user = SimpleNamespace(pw_name='alice', pw_uid=1000, pw_gid=1000)
        fake_group = SimpleNamespace(gr_name='alice', gr_gid=1000, gr_mem=[])
        with mock.patch.object(INSTALL.sys, 'platform', 'linux'), \
             mock.patch.object(INSTALL.os, 'getegid', return_value=1000), \
             mock.patch.object(INSTALL.pwd, 'getpwuid', return_value=fake_user), \
             mock.patch.object(INSTALL.grp, 'getgrgid', return_value=fake_group), \
             mock.patch.object(INSTALL.grp, 'getgrall', return_value=[fake_group]), \
             mock.patch.object(INSTALL.pwd, 'getpwall', return_value=[fake_user]), \
             mock.patch.object(INSTALL, '_nss_uses_only_local_accounts', return_value=True), \
             mock.patch.object(INSTALL, '_has_posix_access_acl', return_value=False):
            self.assertTrue(INSTALL.is_local_private_user_group(0, 1000, 1000))

        # Zweiter Gruppeneintrag mit gleicher GID und fremdem Mitglied -> ablehnen.
        alias_group = SimpleNamespace(gr_name='shared', gr_gid=1000, gr_mem=['bob'])
        with mock.patch.object(INSTALL.sys, 'platform', 'linux'), \
             mock.patch.object(INSTALL.os, 'getegid', return_value=1000), \
             mock.patch.object(INSTALL.pwd, 'getpwuid', return_value=fake_user), \
             mock.patch.object(INSTALL.grp, 'getgrgid', return_value=fake_group), \
             mock.patch.object(INSTALL.grp, 'getgrall', return_value=[fake_group, alias_group]), \
             mock.patch.object(INSTALL.pwd, 'getpwall', return_value=[fake_user]), \
             mock.patch.object(INSTALL, '_nss_uses_only_local_accounts', return_value=True), \
             mock.patch.object(INSTALL, '_has_posix_access_acl', return_value=False):
            self.assertFalse(INSTALL.is_local_private_user_group(0, 1000, 1000))

        # POSIX-Access-ACL vorhanden -> ablehnen.
        with mock.patch.object(INSTALL.sys, 'platform', 'linux'), \
             mock.patch.object(INSTALL.os, 'getegid', return_value=1000), \
             mock.patch.object(INSTALL.pwd, 'getpwuid', return_value=fake_user), \
             mock.patch.object(INSTALL.grp, 'getgrgid', return_value=fake_group), \
             mock.patch.object(INSTALL.grp, 'getgrall', return_value=[fake_group]), \
             mock.patch.object(INSTALL.pwd, 'getpwall', return_value=[fake_user]), \
             mock.patch.object(INSTALL, '_nss_uses_only_local_accounts', return_value=True), \
             mock.patch.object(INSTALL, '_has_posix_access_acl', return_value=True):
            self.assertFalse(INSTALL.is_local_private_user_group(0, 1000, 1000))

        # Zweites Konto mit gleicher primärer GID -> ablehnen.
        other_user = SimpleNamespace(pw_name='bob', pw_uid=1001, pw_gid=1000)
        with mock.patch.object(INSTALL.sys, 'platform', 'linux'), \
             mock.patch.object(INSTALL.os, 'getegid', return_value=1000), \
             mock.patch.object(INSTALL.pwd, 'getpwuid', return_value=fake_user), \
             mock.patch.object(INSTALL.grp, 'getgrgid', return_value=fake_group), \
             mock.patch.object(INSTALL.grp, 'getgrall', return_value=[fake_group]), \
             mock.patch.object(INSTALL.pwd, 'getpwall', return_value=[fake_user, other_user]), \
             mock.patch.object(INSTALL, '_nss_uses_only_local_accounts', return_value=True), \
             mock.patch.object(INSTALL, '_has_posix_access_acl', return_value=False):
            self.assertFalse(INSTALL.is_local_private_user_group(0, 1000, 1000))

        # Nicht-lokales NSS (z. B. ldap) -> ablehnen.
        with mock.patch.object(INSTALL.sys, 'platform', 'linux'), \
             mock.patch.object(INSTALL.os, 'getegid', return_value=1000), \
             mock.patch.object(INSTALL.pwd, 'getpwuid', return_value=fake_user), \
             mock.patch.object(INSTALL.grp, 'getgrgid', return_value=fake_group), \
             mock.patch.object(INSTALL.grp, 'getgrall', return_value=[fake_group]), \
             mock.patch.object(INSTALL.pwd, 'getpwall', return_value=[fake_user]), \
             mock.patch.object(INSTALL, '_nss_uses_only_local_accounts', return_value=False), \
             mock.patch.object(INSTALL, '_has_posix_access_acl', return_value=False):
            self.assertFalse(INSTALL.is_local_private_user_group(0, 1000, 1000))

    def test_save_cli_link_preference_writes_valid_json(self):
        with tempfile.TemporaryDirectory(prefix='tagx-install-pref-') as tmp:
            real_tmp = Path(os.path.realpath(tmp))
            home = real_tmp / 'home'
            home.mkdir()
            with mock.patch.dict(os.environ, {'HOME': str(home), 'XDG_CONFIG_HOME': ''}, clear=False):
                INSTALL.save_cli_link_preference('disabled')
            state = home / '.config/tag-explosion/cli-link.json'
            self.assertEqual(json.loads(state.read_text(encoding='utf-8')), {'mode': 'disabled'})


if __name__ == '__main__':
    unittest.main()
