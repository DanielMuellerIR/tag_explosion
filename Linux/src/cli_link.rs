// Einmalige Migration für bestehende Linux-AppImage-Installationen (<0.55.0):
// Legt `~/.local/bin/tagx` descriptor-relativ an, sofern noch keine gespeicherte
// Entscheidung (`cli-link.json`) existiert. Respektiert `--no-cli`, manuelles
// Entfernen, fremde `tagx`-Einträge und nicht-reguläre Startorte.
use std::{
    env,
    ffi::{CString, OsStr},
    fs,
    os::unix::{ffi::OsStrExt, fs::MetadataExt, io::RawFd},
    path::{Component, Path, PathBuf},
};

struct OwnedFd(RawFd);

impl Drop for OwnedFd {
    fn drop(&mut self) {
        if self.0 >= 0 {
            unsafe { libc::close(self.0) };
        }
    }
}

#[derive(Debug, PartialEq, Eq)]
enum DirOpenError {
    NotFound,
    Untrusted,
}

fn fstat_fd(fd: RawFd) -> Option<libc::stat> {
    let mut st: libc::stat = unsafe { std::mem::zeroed() };
    if unsafe { libc::fstat(fd, &mut st) } == 0 {
        Some(st)
    } else {
        None
    }
}

#[cfg(target_os = "linux")]
fn nss_uses_only_local_accounts() -> bool {
    let path = Path::new("/etc/nsswitch.conf");
    if !path.exists() {
        return true;
    }
    let Ok(content) = fs::read_to_string(path) else {
        return false;
    };
    for raw_line in content.lines() {
        let line = raw_line.split('#').next().unwrap_or("").trim();
        let Some((database, rest)) = line.split_once(':') else {
            continue;
        };
        let db = database.trim();
        if db != "passwd" && db != "group" {
            continue;
        }
        // Aktionsblöcke wie [NOTFOUND=return] ausblenden.
        let mut cleaned = String::with_capacity(rest.len());
        let mut in_bracket = false;
        for ch in rest.chars() {
            match ch {
                '[' => in_bracket = true,
                ']' => in_bracket = false,
                _ if !in_bracket => cleaned.push(ch),
                _ => {}
            }
        }
        let mut count = 0usize;
        for service in cleaned.split_whitespace() {
            count += 1;
            if service != "files" && service != "systemd" {
                return false;
            }
        }
        if count == 0 {
            return false;
        }
    }
    true
}

#[cfg(target_os = "linux")]
fn has_posix_access_acl(fd: RawFd) -> bool {
    let Ok(attr) = CString::new("system.posix_acl_access") else {
        return true;
    };
    let rc = unsafe { libc::fgetxattr(fd, attr.as_ptr(), std::ptr::null_mut(), 0) };
    if rc >= 0 {
        return true;
    }
    !matches!(
        std::io::Error::last_os_error().raw_os_error(),
        Some(libc::ENODATA) | Some(libc::EOPNOTSUPP)
    )
}

#[cfg(target_os = "linux")]
fn is_local_private_user_group(fd: RawFd, gid: libc::gid_t, euid: libc::uid_t) -> bool {
    use std::{ffi::CStr, sync::Mutex};
    static PASSWD_ENUM_LOCK: Mutex<()> = Mutex::new(());

    if gid != unsafe { libc::getegid() } || !nss_uses_only_local_accounts() {
        return false;
    }

    // Eigenen passwd-Eintrag thread-sicher lesen.
    let mut pw_buf = vec![0u8; 4096];
    let mut pw: libc::passwd = unsafe { std::mem::zeroed() };
    let mut pw_ptr: *mut libc::passwd = std::ptr::null_mut();
    let pw_rc = unsafe {
        libc::getpwuid_r(
            euid,
            &mut pw,
            pw_buf.as_mut_ptr() as *mut libc::c_char,
            pw_buf.len(),
            &mut pw_ptr,
        )
    };
    if pw_rc != 0 || pw_ptr.is_null() || pw.pw_gid != gid || pw.pw_name.is_null() {
        return false;
    }
    let user_name = unsafe { CStr::from_ptr(pw.pw_name) }.to_bytes().to_vec();

    // Zugehörigen group-Eintrag thread-sicher lesen.
    let mut gr_buf = vec![0u8; 4096];
    let mut gr: libc::group = unsafe { std::mem::zeroed() };
    let mut gr_ptr: *mut libc::group = std::ptr::null_mut();
    let gr_rc = unsafe {
        libc::getgrgid_r(
            gid,
            &mut gr,
            gr_buf.as_mut_ptr() as *mut libc::c_char,
            gr_buf.len(),
            &mut gr_ptr,
        )
    };
    if gr_rc != 0 || gr_ptr.is_null() || gr.gr_name.is_null() {
        return false;
    }
    let group_name = unsafe { CStr::from_ptr(gr.gr_name) }.to_bytes();
    if group_name != user_name.as_slice() {
        return false;
    }
    if !gr.gr_mem.is_null() {
        let mut idx = 0usize;
        loop {
            let member = unsafe { *gr.gr_mem.add(idx) };
            if member.is_null() {
                break;
            }
            if unsafe { CStr::from_ptr(member) }.to_bytes() != user_name.as_slice() {
                return false;
            }
            idx += 1;
        }
    }

    // Alle lokalen Gruppeneinträge mit derselben GID sowie alle Konten prüfen.
    {
        let _guard = match PASSWD_ENUM_LOCK.lock() {
            Ok(g) => g,
            Err(_) => return false,
        };
        unsafe { libc::setgrent() };
        let mut group_ok = true;
        loop {
            let entry = unsafe { libc::getgrent() };
            if entry.is_null() {
                break;
            }
            let entry_ref = unsafe { &*entry };
            if entry_ref.gr_gid != gid {
                continue;
            }
            if entry_ref.gr_name.is_null()
                || unsafe { CStr::from_ptr(entry_ref.gr_name) }.to_bytes() != user_name.as_slice()
            {
                group_ok = false;
                break;
            }
            if !entry_ref.gr_mem.is_null() {
                let mut idx = 0usize;
                loop {
                    let member = unsafe { *entry_ref.gr_mem.add(idx) };
                    if member.is_null() {
                        break;
                    }
                    if unsafe { CStr::from_ptr(member) }.to_bytes() != user_name.as_slice() {
                        group_ok = false;
                        break;
                    }
                    idx += 1;
                }
                if !group_ok {
                    break;
                }
            }
        }
        unsafe { libc::endgrent() };
        if !group_ok {
            return false;
        }

        unsafe { libc::setpwent() };
        let mut shared_gid = false;
        loop {
            let entry = unsafe { libc::getpwent() };
            if entry.is_null() {
                break;
            }
            let entry_ref = unsafe { &*entry };
            if entry_ref.pw_gid == gid && entry_ref.pw_uid != euid {
                shared_gid = true;
                break;
            }
        }
        unsafe { libc::endpwent() };
        if shared_gid {
            return false;
        }
    }

    !has_posix_access_acl(fd)
}

#[cfg(not(target_os = "linux"))]
fn is_local_private_user_group(_fd: RawFd, _gid: libc::gid_t, _euid: libc::uid_t) -> bool {
    false
}

fn check_trusted_dir_stat(fd: RawFd, st: &libc::stat, euid: libc::uid_t, is_leaf: bool) -> bool {
    if is_leaf {
        if st.st_uid != euid {
            return false;
        }
    } else if st.st_uid != euid && st.st_uid != 0 {
        return false;
    }

    let is_sticky_root = !is_leaf && st.st_uid == 0 && (st.st_mode & 0o1000) != 0;
    if (st.st_mode & 0o002) != 0 && !is_sticky_root {
        return false;
    }
    if (st.st_mode & 0o020) != 0 && !is_sticky_root {
        if st.st_uid != euid || !is_local_private_user_group(fd, st.st_gid, euid) {
            return false;
        }
    }
    true
}

fn trusted_system_symlink_prefixes() -> Vec<(PathBuf, PathBuf)> {
    #[cfg(target_os = "macos")]
    let candidates: &[(&str, &str)] = &[
        ("/var", "/private/var"),
        ("/tmp", "/private/tmp"),
        ("/etc", "/private/etc"),
    ];
    #[cfg(not(target_os = "macos"))]
    let candidates: &[(&str, &str)] = &[("/home", "/var/home"), ("/var/run", "/run")];

    let mut verified = Vec::new();
    for (link_prefix, expected_target) in candidates {
        let link_path = Path::new(link_prefix);
        let Ok(link_meta) = fs::symlink_metadata(link_path) else {
            continue;
        };
        if !link_meta.file_type().is_symlink() || link_meta.uid() != 0 {
            continue;
        }
        let Some(parent) = link_path.parent() else {
            continue;
        };
        let Ok(parent_meta) = fs::symlink_metadata(parent) else {
            continue;
        };
        if parent_meta.uid() != 0 || (parent_meta.mode() & 0o022) != 0 {
            continue;
        }
        if let Ok(resolved) = fs::canonicalize(link_path) {
            let expected = PathBuf::from(expected_target);
            if resolved == expected {
                verified.push((link_path.to_path_buf(), expected));
            }
        }
    }
    verified
}

fn clean_absolute_no_parent_dir(raw: &Path) -> Option<PathBuf> {
    if !raw.is_absolute() {
        return None;
    }
    let mut clean = PathBuf::from("/");
    for comp in raw.components() {
        match comp {
            Component::RootDir | Component::CurDir => {}
            Component::Normal(part) => clean.push(part),
            Component::ParentDir | Component::Prefix(_) => return None,
        }
    }
    Some(clean)
}

fn normalize_trusted_path(raw: &Path, raw_home: &Path, canonical_home: &Path) -> Option<PathBuf> {
    let clean = clean_absolute_no_parent_dir(raw)?;
    if let Some(clean_home) = clean_absolute_no_parent_dir(raw_home) {
        if let Ok(rel) = clean.strip_prefix(&clean_home) {
            return Some(canonical_home.join(rel));
        }
    }
    for (prefix, target) in trusted_system_symlink_prefixes() {
        if let Ok(rel) = clean.strip_prefix(&prefix) {
            return Some(target.join(rel));
        }
    }
    Some(clean)
}

fn open_trusted_dir_chain(
    path: &Path,
    create_under_owned_parent: bool,
) -> Result<OwnedFd, DirOpenError> {
    let clean = clean_absolute_no_parent_dir(path).ok_or(DirOpenError::Untrusted)?;
    let parts: Vec<&OsStr> = clean
        .components()
        .filter_map(|c| match c {
            Component::Normal(n) => Some(n),
            _ => None,
        })
        .collect();
    if parts.is_empty() {
        return Err(DirOpenError::Untrusted);
    }

    let euid = unsafe { libc::geteuid() };
    let root_c = CString::new("/").map_err(|_| DirOpenError::Untrusted)?;
    let mut fd =
        OwnedFd(unsafe { libc::open(root_c.as_ptr(), libc::O_RDONLY | libc::O_DIRECTORY) });
    if fd.0 < 0 {
        return Err(DirOpenError::Untrusted);
    }
    let mut parent_st = fstat_fd(fd.0).ok_or(DirOpenError::Untrusted)?;

    for (index, name) in parts.iter().enumerate() {
        let is_leaf = index + 1 == parts.len();
        let name_c = CString::new(name.as_bytes()).map_err(|_| DirOpenError::Untrusted)?;
        let mut next = unsafe {
            libc::openat(
                fd.0,
                name_c.as_ptr(),
                libc::O_RDONLY | libc::O_DIRECTORY | libc::O_NOFOLLOW,
            )
        };
        if next < 0 && std::io::Error::last_os_error().raw_os_error() == Some(libc::ENOENT) {
            if !create_under_owned_parent || parent_st.st_uid != euid {
                return Err(DirOpenError::NotFound);
            }
            if unsafe { libc::mkdirat(fd.0, name_c.as_ptr(), 0o755) } != 0 {
                return Err(DirOpenError::Untrusted);
            }
            next = unsafe {
                libc::openat(
                    fd.0,
                    name_c.as_ptr(),
                    libc::O_RDONLY | libc::O_DIRECTORY | libc::O_NOFOLLOW,
                )
            };
        }
        if next < 0 {
            return Err(DirOpenError::Untrusted);
        }
        let next_fd = OwnedFd(next);
        let st = fstat_fd(next_fd.0).ok_or(DirOpenError::Untrusted)?;
        if !check_trusted_dir_stat(next_fd.0, &st, euid, is_leaf) {
            return Err(DirOpenError::Untrusted);
        }
        parent_st = st;
        fd = next_fd;
    }
    Ok(fd)
}

fn config_dir_for(
    raw_home: &Path,
    canonical_home: &Path,
    xdg_config_home: Option<&OsStr>,
) -> Option<PathBuf> {
    if let Some(raw_xdg) = xdg_config_home.filter(|v| !v.is_empty()) {
        let candidate = Path::new(raw_xdg);
        if candidate.is_absolute() {
            if let Some(normalized) = normalize_trusted_path(candidate, raw_home, canonical_home) {
                return Some(normalized.join("tag-explosion"));
            }
            // Ein absoluter XDG-Pfad mit `..` wird nicht still auf ~/.config umgebogen.
            return None;
        }
    }
    Some(canonical_home.join(".config/tag-explosion"))
}

/// Prüft über die geprüfte Verzeichniskette, ob bereits eine `cli-link.json` existiert.
/// Gibt `None` zurück, wenn der Konfigurationspfad nicht vertrauenswürdig oder nicht prüfbar ist.
fn has_recorded_state(config_dir: &Path) -> Option<bool> {
    let dirfd = match open_trusted_dir_chain(config_dir, false) {
        Ok(fd) => fd,
        Err(DirOpenError::NotFound) => return Some(false),
        Err(DirOpenError::Untrusted) => return None,
    };
    let name_c = CString::new("cli-link.json").ok()?;
    let mut st: libc::stat = unsafe { std::mem::zeroed() };
    let rc = unsafe { libc::fstatat(dirfd.0, name_c.as_ptr(), &mut st, libc::AT_SYMLINK_NOFOLLOW) };
    if rc == 0 {
        return Some(true);
    }
    if std::io::Error::last_os_error().raw_os_error() == Some(libc::ENOENT) {
        Some(false)
    } else {
        None
    }
}

fn record_migrated_state(config_dir: &Path) {
    let Ok(dirfd) = open_trusted_dir_chain(config_dir, true) else {
        return;
    };
    let name_c = match CString::new("cli-link.json") {
        Ok(c) => c,
        Err(_) => return,
    };
    let fd = unsafe {
        libc::openat(
            dirfd.0,
            name_c.as_ptr(),
            libc::O_WRONLY | libc::O_CREAT | libc::O_EXCL | libc::O_NOFOLLOW,
            0o600,
        )
    };
    if fd >= 0 {
        let payload = b"{\"mode\":\"migrated\"}\n";
        unsafe {
            libc::write(fd, payload.as_ptr() as *const libc::c_void, payload.len());
            libc::fsync(fd);
            libc::close(fd);
        }
    }
}

fn ensure_standard_cli_link_with(
    appimage_raw: &OsStr,
    home_raw: &OsStr,
    xdg_config_home: Option<&OsStr>,
) {
    let raw_home = PathBuf::from(home_raw);
    let Ok(canonical_home) = fs::canonicalize(&raw_home) else {
        return;
    };
    let Some(config_dir) = config_dir_for(&raw_home, &canonical_home, xdg_config_home) else {
        return;
    };
    // Bestehende Entscheidung (--no-cli oder bereits erfolgte Migration) respektieren;
    // bei nicht prüfbarem/unsicherem Konfigurationspfad abbrechen.
    match has_recorded_state(&config_dir) {
        Some(false) => {}
        Some(true) | None => return,
    }

    let expected = canonical_home.join(".local/opt/tag-explosion/TagExplosion.AppImage");
    let current = PathBuf::from(appimage_raw);
    let Ok(canonical_expected) = fs::canonicalize(&expected) else {
        return;
    };
    let Ok(canonical_current) = fs::canonicalize(&current) else {
        return;
    };
    if canonical_current != canonical_expected {
        return;
    }
    let euid = unsafe { libc::geteuid() };
    let Ok(app_meta) = fs::symlink_metadata(&expected) else {
        return;
    };
    if !app_meta.is_file() || app_meta.uid() != euid {
        return;
    }
    let Some(opt_dir) = expected.parent() else {
        return;
    };
    if open_trusted_dir_chain(opt_dir, false).is_err() {
        return;
    }

    let bin_dir = canonical_home.join(".local/bin");
    let Ok(bin_fd) = open_trusted_dir_chain(&bin_dir, true) else {
        return;
    };

    let Ok(target_c) = CString::new(expected.as_os_str().as_bytes()) else {
        return;
    };
    let Ok(link_c) = CString::new("tagx") else {
        return;
    };
    // Exklusives Anlegen: EEXIST lässt jeden vorhandenen Eintrag unangetastet.
    // Nur bei Erfolg oder EEXIST als migriert markieren, nicht bei echten IO-/Rechtefehlern.
    let rc = unsafe { libc::symlinkat(target_c.as_ptr(), bin_fd.0, link_c.as_ptr()) };
    if rc == 0 || std::io::Error::last_os_error().raw_os_error() == Some(libc::EEXIST) {
        record_migrated_state(&config_dir);
    }
}

pub fn ensure_standard_cli_link() {
    let Some(appimage_raw) = env::var_os("APPIMAGE") else {
        return;
    };
    let Some(home_raw) = env::var_os("HOME") else {
        return;
    };
    let xdg = env::var_os("XDG_CONFIG_HOME");
    ensure_standard_cli_link_with(&appimage_raw, &home_raw, xdg.as_deref());
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::{symlink, PermissionsExt};
    use std::sync::atomic::{AtomicUsize, Ordering};

    struct TempDir(PathBuf);

    impl TempDir {
        fn new(prefix: &str) -> Self {
            static COUNTER: AtomicUsize = AtomicUsize::new(0);
            let id = COUNTER.fetch_add(1, Ordering::Relaxed);
            let base = fs::canonicalize(env::temp_dir()).expect("temp dir");
            let dir = base.join(format!(
                "tagx-cli-link-{}-{}-{}",
                prefix,
                std::process::id(),
                id
            ));
            fs::create_dir_all(&dir).expect("create temp dir");
            fs::set_permissions(&dir, fs::Permissions::from_mode(0o755)).expect("chmod temp dir");
            Self(dir)
        }
        fn path(&self) -> &Path {
            &self.0
        }
    }

    impl Drop for TempDir {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    fn create_standard_appimage(home: &Path) -> PathBuf {
        let opt_dir = home.join(".local/opt/tag-explosion");
        fs::create_dir_all(&opt_dir).unwrap();
        let appimage = opt_dir.join("TagExplosion.AppImage");
        fs::write(&appimage, b"\x7fELF0000AI\x02").unwrap();
        fs::set_permissions(&appimage, fs::Permissions::from_mode(0o755)).unwrap();
        appimage
    }

    #[test]
    fn xdg_config_home_empty_or_relative_falls_back_to_home() {
        let temp = TempDir::new("xdg");
        let home = temp.path();
        let expected = home.join(".config/tag-explosion");
        assert_eq!(config_dir_for(home, home, None), Some(expected.clone()));
        assert_eq!(
            config_dir_for(home, home, Some(OsStr::new(""))),
            Some(expected.clone())
        );
        assert_eq!(
            config_dir_for(home, home, Some(OsStr::new("relative/config"))),
            Some(expected)
        );
        let custom = home.join("custom-xdg");
        assert_eq!(
            config_dir_for(home, home, Some(custom.as_os_str())),
            Some(custom.join("tag-explosion"))
        );
        assert_eq!(
            config_dir_for(home, home, Some(OsStr::new("/tmp/../etc"))),
            None
        );
    }

    #[test]
    fn migration_creates_link_and_records_state_for_symlinked_home() {
        let temp = TempDir::new("symlink-home");
        let real_home = temp.path().join("real-home");
        fs::create_dir_all(&real_home).unwrap();
        let link_home = temp.path().join("link-home");
        symlink(&real_home, &link_home).unwrap();
        let appimage = create_standard_appimage(&real_home);

        ensure_standard_cli_link_with(
            appimage.as_os_str(),
            link_home.as_os_str(),
            Some(OsStr::new("")),
        );

        let cli_link = real_home.join(".local/bin/tagx");
        assert_eq!(fs::read_link(&cli_link).unwrap(), appimage);
        let state_file = real_home.join(".config/tag-explosion/cli-link.json");
        assert!(state_file.is_file());
        assert!(fs::read_to_string(state_file).unwrap().contains("migrated"));
    }

    #[test]
    fn respects_disabled_state_file() {
        let temp = TempDir::new("disabled");
        let home = temp.path();
        let appimage = create_standard_appimage(home);
        let config_dir = home.join(".config/tag-explosion");
        fs::create_dir_all(&config_dir).unwrap();
        fs::write(
            config_dir.join("cli-link.json"),
            "{\"mode\":\"disabled\"}\n",
        )
        .unwrap();

        ensure_standard_cli_link_with(appimage.as_os_str(), home.as_os_str(), None);

        assert!(fs::symlink_metadata(home.join(".local/bin/tagx")).is_err());
    }

    #[test]
    fn preserves_foreign_tagx_on_eexist_and_records_state() {
        let temp = TempDir::new("conflict");
        let home = temp.path();
        let appimage = create_standard_appimage(home);
        let bin_dir = home.join(".local/bin");
        fs::create_dir_all(&bin_dir).unwrap();
        let foreign = bin_dir.join("tagx");
        fs::write(&foreign, b"foreign-binary").unwrap();

        ensure_standard_cli_link_with(appimage.as_os_str(), home.as_os_str(), None);

        assert_eq!(fs::read(&foreign).unwrap(), b"foreign-binary");
        assert!(!fs::symlink_metadata(&foreign)
            .unwrap()
            .file_type()
            .is_symlink());
        assert!(home.join(".config/tag-explosion/cli-link.json").is_file());
    }

    #[test]
    fn rejects_symlinked_local_bin_without_recording_state() {
        let temp = TempDir::new("symlink-bin");
        let home = temp.path();
        let appimage = create_standard_appimage(home);
        let decoy = temp.path().join("decoy-bin");
        fs::create_dir_all(&decoy).unwrap();
        symlink(&decoy, home.join(".local/bin")).unwrap();

        ensure_standard_cli_link_with(appimage.as_os_str(), home.as_os_str(), None);

        assert!(fs::symlink_metadata(decoy.join("tagx")).is_err());
        assert!(fs::symlink_metadata(home.join(".config/tag-explosion/cli-link.json")).is_err());
    }

    #[test]
    fn rejects_world_writable_bin_dir_without_recording_state() {
        let temp = TempDir::new("world-writable");
        let home = temp.path();
        let appimage = create_standard_appimage(home);
        let bin_dir = home.join(".local/bin");
        fs::create_dir_all(&bin_dir).unwrap();
        fs::set_permissions(&bin_dir, fs::Permissions::from_mode(0o777)).unwrap();

        ensure_standard_cli_link_with(appimage.as_os_str(), home.as_os_str(), None);

        assert!(fs::symlink_metadata(bin_dir.join("tagx")).is_err());
        assert!(fs::symlink_metadata(home.join(".config/tag-explosion/cli-link.json")).is_err());
    }

    #[test]
    fn rejects_symlinked_xdg_config_home() {
        let temp = TempDir::new("symlink-xdg");
        let home = temp.path();
        let appimage = create_standard_appimage(home);
        let real_cfg = temp.path().join("real-cfg");
        fs::create_dir_all(&real_cfg).unwrap();
        let link_cfg = temp.path().join("link-cfg");
        symlink(&real_cfg, &link_cfg).unwrap();

        ensure_standard_cli_link_with(
            appimage.as_os_str(),
            home.as_os_str(),
            Some(link_cfg.as_os_str()),
        );

        assert!(fs::symlink_metadata(home.join(".local/bin/tagx")).is_err());
        assert!(fs::symlink_metadata(real_cfg.join("tag-explosion/cli-link.json")).is_err());
    }
}
