// Einmalige Migration für bestehende Linux-AppImage-Installationen (<0.55.0):
// Legt `~/.local/bin/tagx` descriptor-relativ an, sofern noch keine gespeicherte
// Entscheidung (`cli-link.json`) existiert. Respektiert `--no-cli`, manuelles
// Entfernen, fremde `tagx`-Einträge und nicht-reguläre Startorte.
use std::{
    env,
    ffi::CString,
    fs,
    os::unix::{
        ffi::OsStrExt,
        fs::MetadataExt,
        io::RawFd,
    },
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

fn fstat_fd(fd: RawFd) -> Option<libc::stat> {
    let mut st: libc::stat = unsafe { std::mem::zeroed() };
    if unsafe { libc::fstat(fd, &mut st) } == 0 {
        Some(st)
    } else {
        None
    }
}

fn open_trusted_dir_chain(path: &Path, create_under: Option<&Path>) -> Option<OwnedFd> {
    if !path.is_absolute() {
        return None;
    }
    let euid = unsafe { libc::geteuid() };
    let root_c = CString::new("/").ok()?;
    let mut fd = OwnedFd(unsafe { libc::open(root_c.as_ptr(), libc::O_RDONLY | libc::O_DIRECTORY) });
    if fd.0 < 0 {
        return None;
    }
    let mut current = PathBuf::from("/");
    for comp in path.components() {
        let name = match comp {
            Component::RootDir => continue,
            Component::Normal(n) => n,
            _ => return None,
        };
        current.push(name);
        let name_c = CString::new(name.as_bytes()).ok()?;
        let mut next = unsafe {
            libc::openat(
                fd.0,
                name_c.as_ptr(),
                libc::O_RDONLY | libc::O_DIRECTORY | libc::O_NOFOLLOW,
            )
        };
        if next < 0 && std::io::Error::last_os_error().raw_os_error() == Some(libc::ENOENT) {
            let can_create = create_under.is_some_and(|base| current.starts_with(base));
            if !can_create {
                return None;
            }
            if unsafe { libc::mkdirat(fd.0, name_c.as_ptr(), 0o755) } != 0 {
                return None;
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
            return None;
        }
        let next_fd = OwnedFd(next);
        let st = fstat_fd(next_fd.0)?;
        if st.st_uid != euid && st.st_uid != 0 {
            return None;
        }
        if (st.st_mode & 0o002) != 0 && (st.st_mode & 0o1000) == 0 {
            return None;
        }
        fd = next_fd;
    }
    Some(fd)
}

fn state_dir_and_file(home: &Path) -> (PathBuf, PathBuf) {
    let config_root = env::var_os("XDG_CONFIG_HOME")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home.join(".config"));
    let dir = config_root.join("tag-explosion");
    let file = dir.join("cli-link.json");
    (dir, file)
}

fn record_migrated_state(home: &Path) {
    let (config_dir, _) = state_dir_and_file(home);
    let create_base = config_dir.parent().unwrap_or(home);
    let Some(dirfd) = open_trusted_dir_chain(&config_dir, Some(create_base)) else {
        return;
    };
    let Some(st) = fstat_fd(dirfd.0) else { return };
    if st.st_uid != unsafe { libc::geteuid() } {
        return;
    }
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

pub fn ensure_standard_cli_link() {
    let Some(appimage_raw) = env::var_os("APPIMAGE") else {
        return;
    };
    let Some(home_raw) = env::var_os("HOME") else {
        return;
    };
    let Ok(home) = fs::canonicalize(PathBuf::from(home_raw)) else {
        return;
    };
    // Bestehende Entscheidung (--no-cli oder bereits erfolgte Migration) respektieren.
    let (_, state_file) = state_dir_and_file(&home);
    if fs::symlink_metadata(&state_file).is_ok() {
        return;
    }

    let expected = home.join(".local/opt/tag-explosion/TagExplosion.AppImage");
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
    // Zielverzeichnis der AppImage-Datei darf nicht gruppen-/weltbeschreibbar sein.
    let Some(opt_dir) = expected.parent() else { return };
    let Some(opt_fd) = open_trusted_dir_chain(opt_dir, None) else { return };
    let Some(opt_st) = fstat_fd(opt_fd.0) else { return };
    if opt_st.st_uid != euid || (opt_st.st_mode & 0o022) != 0 {
        return;
    }

    let bin_dir = home.join(".local/bin");
    let Some(bin_fd) = open_trusted_dir_chain(&bin_dir, Some(&home)) else {
        return;
    };
    let Some(bin_st) = fstat_fd(bin_fd.0) else { return };
    if bin_st.st_uid != euid || (bin_st.st_mode & 0o022) != 0 {
        return;
    }

    let Ok(target_c) = CString::new(expected.as_os_str().as_bytes()) else {
        return;
    };
    let Ok(link_c) = CString::new("tagx") else {
        return;
    };
    // Exklusives Anlegen: EEXIST lässt jeden vorhandenen Eintrag unangetastet.
    let _ = unsafe { libc::symlinkat(target_c.as_ptr(), bin_fd.0, link_c.as_ptr()) };
    record_migrated_state(&home);
}
