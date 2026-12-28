use serde::{Deserialize, Serialize};
use std::{
    fs,
    io::Write,
    path::{Path, PathBuf},
    sync::atomic::{AtomicU64, Ordering},
};

pub const CURRENT_POINTER_FILE: &str = "current.json";
pub const VERSIONS_DIR: &str = "versions";
#[allow(dead_code)]
pub const INSTALL_MARKER_FILE: &str = ".tagx-install-marker";
#[allow(dead_code)]
pub const VERSION_MARKER_FILE: &str = ".tagx-version-marker";
#[allow(dead_code)]
pub const GUI_BINARY_NAME: &str = "TagExplosion.exe";
#[allow(dead_code)]
pub const ENGINE_BINARY_NAME: &str = "tagx-engine.exe";
#[allow(dead_code)]
pub const CLI_BINARY_NAME: &str = "tagx.exe";

static TMP_COUNTER: AtomicU64 = AtomicU64::new(0);

#[cfg(windows)]
mod win32_atomic {
    use std::os::windows::ffi::OsStrExt;
    use std::path::Path;

    const MOVEFILE_REPLACE_EXISTING: u32 = 0x1;
    const MOVEFILE_WRITE_THROUGH: u32 = 0x8;

    #[link(name = "kernel32")]
    extern "system" {
        fn MoveFileExW(
            lpExistingFileName: *const u16,
            lpNewFileName: *const u16,
            dwFlags: u32,
        ) -> i32;
    }

    pub fn replace_file(src: &Path, dst: &Path) -> Result<(), String> {
        let src_w: Vec<u16> = src.as_os_str().encode_wide().chain(Some(0)).collect();
        let dst_w: Vec<u16> = dst.as_os_str().encode_wide().chain(Some(0)).collect();
        // Einzelner atomarer Win32-Ersatz ohne Zwischenzustand mit fehlender Zieldatei.
        let ok = unsafe {
            MoveFileExW(
                src_w.as_ptr(),
                dst_w.as_ptr(),
                MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH,
            )
        };
        if ok == 0 {
            let err = std::io::Error::last_os_error();
            return Err(format!("MoveFileExW fehlgeschlagen: {err}"));
        }
        Ok(())
    }
}

/// Versionierter Zeiger im Installationsstamm `%LOCALAPPDATA%\Programs\TagExplosion\current.json`.
/// `previous` bleibt für sofortigen Rollback erhalten, falls `current` beschädigt ist.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CurrentPointer {
    pub schema_version: u32,
    pub current: String,
    #[serde(default)]
    pub previous: Option<String>,
    #[serde(default)]
    pub installed_at: Option<String>,
}

/// Akzeptiert ausschließlich saubere Semver-Segmente (`0.61.2` oder `0.62.0-rc.1`),
/// niemals Pfadtrenner, `..` oder Laufwerkspräfixe.
pub fn is_safe_version_segment(version: &str) -> bool {
    if version.is_empty() || version.len() > 48 {
        return false;
    }
    if version.contains("..")
        || version.contains('/')
        || version.contains('\\')
        || version.contains(':')
    {
        return false;
    }
    let (core, pre) = match version.split_once('-') {
        Some((c, p)) => (c, Some(p)),
        None => (version, None),
    };
    let parts: Vec<&str> = core.split('.').collect();
    if parts.len() != 3 {
        return false;
    }
    if !parts
        .iter()
        .all(|p| !p.is_empty() && p.bytes().all(|b| b.is_ascii_digit()))
    {
        return false;
    }
    if let Some(pre) = pre {
        if pre.is_empty()
            || !pre
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || b == b'.' || b == b'-')
        {
            return false;
        }
    }
    true
}

pub fn version_dir(install_root: &Path, version: &str) -> Result<PathBuf, String> {
    if !is_safe_version_segment(version) {
        return Err(format!("Ungültige Versionskennung: {version}"));
    }
    Ok(install_root.join(VERSIONS_DIR).join(version))
}

// Getrennte Sperren: Installationen dürfen neben laufenden Versionen
// stattfinden. Nur das Entfernen alter Pakete und die Deinstallation brauchen exklusiven Zugriff.
pub(crate) fn lock_file(root: &Path, name: &str) -> Result<fs::File, String> {
    fs::OpenOptions::new()
        .read(true)
        .write(true)
        .create(true)
        .truncate(false)
        .open(root.join(name))
        .map_err(|e| format!("Installationssperre {name}: {e}"))
}

pub fn running_guard(root: &Path) -> Result<fs::File, String> {
    let file = lock_file(root, ".tagx-running.lock")?;
    file.try_lock_shared()
        .map_err(|_| "Deinstallation läuft".to_owned())?;
    Ok(file)
}

fn pointer_guard(root: &Path) -> Result<fs::File, String> {
    let file = lock_file(root, ".tagx-pointer.lock")?;
    file.lock().map_err(|e| format!("Versionssperre: {e}"))?;
    Ok(file)
}

pub fn read_current_pointer(install_root: &Path) -> Result<CurrentPointer, String> {
    let _guard = pointer_guard(install_root)?;
    read_pointer_locked(install_root)
}

fn read_pointer_locked(install_root: &Path) -> Result<CurrentPointer, String> {
    let path = install_root.join(CURRENT_POINTER_FILE);
    let raw = fs::read_to_string(&path)
        .map_err(|e| format!("current.json konnte nicht gelesen werden: {e}"))?;
    let pointer: CurrentPointer =
        serde_json::from_str(&raw).map_err(|e| format!("current.json ist beschädigt: {e}"))?;
    if pointer.schema_version != 1 {
        return Err(format!(
            "Unbekannte current.json-Schema-Version: {}",
            pointer.schema_version
        ));
    }
    if !is_safe_version_segment(&pointer.current) {
        return Err("current.json enthält ungültige current-Version".into());
    }
    if let Some(prev) = &pointer.previous {
        if !is_safe_version_segment(prev) {
            return Err("current.json enthält ungültige previous-Version".into());
        }
    }
    Ok(pointer)
}

/// Schreibt `current.json` atomar über Geschwisterdatei + Flush + einzelnen Austausch
/// (`MoveFileExW` mit `MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH` unter Windows).
fn write_current_pointer(install_root: &Path, pointer: &CurrentPointer) -> Result<(), String> {
    if !is_safe_version_segment(&pointer.current) {
        return Err("Ungültige current-Version".into());
    }
    if let Some(prev) = &pointer.previous {
        if !is_safe_version_segment(prev) {
            return Err("Ungültige previous-Version".into());
        }
    }
    fs::create_dir_all(install_root)
        .map_err(|e| format!("Installationsverzeichnis konnte nicht erstellt werden: {e}"))?;
    let payload = serde_json::to_string_pretty(pointer)
        .map_err(|e| format!("current.json konnte nicht serialisiert werden: {e}"))?
        + "\n";
    let target = install_root.join(CURRENT_POINTER_FILE);
    let seq = TMP_COUNTER.fetch_add(1, Ordering::Relaxed);
    let tmp = install_root.join(format!(".current.json.tmp.{}.{seq}", std::process::id()));
    {
        let mut file = fs::File::create(&tmp)
            .map_err(|e| format!("Temporäre current.json konnte nicht angelegt werden: {e}"))?;
        if let Err(err) = file
            .write_all(payload.as_bytes())
            .and_then(|_| file.sync_all())
        {
            let _ = fs::remove_file(&tmp);
            return Err(format!(
                "Temporäre current.json konnte nicht geschrieben werden: {err}"
            ));
        }
    }
    #[cfg(windows)]
    {
        if let Err(err) = win32_atomic::replace_file(&tmp, &target) {
            let _ = fs::remove_file(&tmp);
            return Err(format!(
                "current.json konnte unter Windows nicht atomar aktiviert werden: {err}"
            ));
        }
        Ok(())
    }
    #[cfg(not(windows))]
    {
        fs::rename(&tmp, &target).map_err(|e| {
            let _ = fs::remove_file(&tmp);
            format!("current.json konnte nicht atomar aktiviert werden: {e}")
        })
    }
}

/// Aktiviert eine vollständig bereitgestellte neue Version und sichert die bisherige als `previous`.
#[allow(dead_code)]
pub fn activate_staged_version(
    install_root: &Path,
    new_version: &str,
    installed_at: Option<String>,
) -> Result<CurrentPointer, String> {
    let _running = running_guard(install_root)?;
    let _guard = pointer_guard(install_root)?;
    let dir = version_dir(install_root, new_version)?;
    let gui = dir.join(GUI_BINARY_NAME);
    let engine = dir.join(ENGINE_BINARY_NAME);
    let cli = dir.join(CLI_BINARY_NAME);
    if !gui.is_file() || !engine.is_file() || !cli.is_file() {
        return Err(format!(
            "Bereitgestellte Version {new_version} ist unvollständig ({GUI_BINARY_NAME}/{ENGINE_BINARY_NAME}/{CLI_BINARY_NAME} fehlt)"
        ));
    }
    let existing = if install_root
        .join(CURRENT_POINTER_FILE)
        .try_exists()
        .map_err(|e| e.to_string())?
    {
        Some(read_pointer_locked(install_root)?)
    } else {
        None
    };
    let previous = match existing {
        Some(p) if p.current == new_version => p.previous,
        Some(p) => Some(p.current),
        None => None,
    };
    let next = CurrentPointer {
        schema_version: 1,
        current: new_version.to_owned(),
        previous,
        installed_at,
    };
    write_current_pointer(install_root, &next)?;
    Ok(next)
}

/// Leitet den Installationsstamm aus `<root>\versions\<ver>\<binary>` ab, falls die
/// Anwendung aus dem versionierten Layout heraus läuft.
#[allow(dead_code)]
pub fn infer_install_root_from_exe(exe_path: &Path) -> Option<PathBuf> {
    let version_folder = exe_path.parent()?;
    let version_name = version_folder.file_name()?.to_str()?;
    if !is_safe_version_segment(version_name) {
        return None;
    }
    let versions_parent = version_folder.parent()?;
    if !versions_parent
        .file_name()?
        .to_str()?
        .eq_ignore_ascii_case(VERSIONS_DIR)
    {
        return None;
    }
    let root = versions_parent.parent()?;
    if root.join(CURRENT_POINTER_FILE).is_file() {
        Some(root.to_path_buf())
    } else {
        None
    }
}

#[allow(dead_code)]
fn version_is_launchable(dir: &Path, binary_name: &str) -> bool {
    if !dir.join(binary_name).is_file() {
        return false;
    }
    // GUI benötigt zusätzlich tagx-engine.exe im selben Versionsordner.
    if binary_name.eq_ignore_ascii_case(GUI_BINARY_NAME) {
        return dir.join(ENGINE_BINARY_NAME).is_file();
    }
    true
}

/// Erkennt Windows-NTSTATUS-Ladefehler (fehlende DLL, beschädigte EXE, fehlender Einstiegspunkt).
/// Gewöhnliche CLI-Exit-Codes (1, 2, 3 …) lösen ausdrücklich KEINEN Rollback aus.
#[allow(dead_code)]
pub fn is_windows_loader_failure_code(code: i32) -> bool {
    matches!(
        code as u32,
        0xC000_0135 // STATUS_DLL_NOT_FOUND
        | 0xC000_007B // STATUS_INVALID_IMAGE_FORMAT
        | 0xC000_012F // STATUS_INVALID_IMAGE_NOT_MZ
        | 0xC000_0139 // STATUS_ENTRYPOINT_NOT_FOUND
        | 0xC000_0142 // STATUS_DLL_INIT_FAILED
    )
}

#[allow(dead_code)]
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ResolvedLaunch {
    pub version: String,
    pub version_dir: PathBuf,
    pub binary_path: PathBuf,
    pub rolled_back_from: Option<String>,
}

/// Schaltet atomar auf `previous` zurück, falls `current` defekt ist oder beim Laden scheitert.
#[allow(dead_code)]
pub fn rollback_to_previous(
    install_root: &Path,
    binary_name: &str,
    failed_version: &str,
) -> Result<ResolvedLaunch, String> {
    let _guard = pointer_guard(install_root)?;
    let pointer = read_pointer_locked(install_root)?;
    if pointer.current != failed_version {
        // Ein neuer Installer oder ein anderer Starter war schneller.
        return resolve_locked(install_root, binary_name, pointer);
    }
    rollback_locked(install_root, binary_name, pointer)
}

fn rollback_locked(
    install_root: &Path,
    binary_name: &str,
    pointer: CurrentPointer,
) -> Result<ResolvedLaunch, String> {
    let Some(prev) = pointer.previous.clone() else {
        return Err(format!(
            "Kein Rollback-Ziel (previous) für defekte Version {} vorhanden",
            pointer.current
        ));
    };
    let prev_dir = version_dir(install_root, &prev)?;
    let prev_bin = prev_dir.join(binary_name);
    if !version_is_launchable(&prev_dir, binary_name) {
        return Err(format!(
            "Vorgängerversion {prev} ist ebenfalls unvollständig ({binary_name} fehlt)"
        ));
    }
    let rolled = CurrentPointer {
        schema_version: 1,
        current: prev.clone(),
        previous: None,
        installed_at: pointer.installed_at,
    };
    write_current_pointer(install_root, &rolled)?;
    Ok(ResolvedLaunch {
        version: prev,
        version_dir: prev_dir,
        binary_path: prev_bin,
        rolled_back_from: Some(pointer.current),
    })
}

/// Ermittelt die ausführbare Zielbinary für `launcher.exe` / `bin\tagx.exe`.
/// Fehlt die aktive Version (oder bei GUI die Engine), schaltet die Funktion automatisch
/// und atomar auf `previous` zurück.
#[allow(dead_code)]
pub fn resolve_launch_target(
    install_root: &Path,
    binary_name: &str,
) -> Result<ResolvedLaunch, String> {
    let _guard = pointer_guard(install_root)?;
    resolve_locked(
        install_root,
        binary_name,
        read_pointer_locked(install_root)?,
    )
}

fn resolve_locked(
    install_root: &Path,
    binary_name: &str,
    pointer: CurrentPointer,
) -> Result<ResolvedLaunch, String> {
    let primary_dir = version_dir(install_root, &pointer.current)?;
    let primary_bin = primary_dir.join(binary_name);
    if version_is_launchable(&primary_dir, binary_name) {
        return Ok(ResolvedLaunch {
            version: pointer.current,
            version_dir: primary_dir,
            binary_path: primary_bin,
            rolled_back_from: None,
        });
    }

    // Automatischer Rollback auf `previous`, falls die aktive Version unvollständig/defekt ist.
    if pointer.previous.is_some() {
        return rollback_locked(install_root, binary_name, pointer);
    }

    Err(format!(
        "Keine startfähige Version unter {} gefunden (current={}, binary={})",
        install_root.display(),
        pointer.current,
        binary_name
    ))
}

#[cfg(windows)]
#[path = "package_files.rs"]
pub(crate) mod package_files;

/// Alle Versionen einschließlich Unterordnern und DLLs vor dem ersten
/// Löschversuch reservieren. Keine Verknüpfungen verfolgen.
#[cfg(windows)]
fn reserve_uninstall_files(
    path: &Path,
    package: &mut package_files::Package,
    depth: u8,
) -> Result<(), String> {
    use package_files::reserve;
    if depth > 48 {
        return Err("Paket zu tief verschachtelt".into());
    }
    package.folders.push(
        reserve(path, true, true)
            .ok_or_else(|| format!("{} ist nicht freigegeben", path.display()))?,
    );
    let mut found_marker = false;
    for child in fs::read_dir(path).map_err(|e| e.to_string())? {
        let child = child.map_err(|e| e.to_string())?;
        let file = child.path();
        if child.file_type().map_err(|e| e.to_string())?.is_dir() {
            reserve_uninstall_files(&file, package, depth + 1)?;
        } else {
            let mut handle = reserve(&file, false, true)
                .ok_or_else(|| format!("{} ist nicht freigegeben", file.display()))?;
            if depth == 0 && child.file_name() == VERSION_MARKER_FILE {
                use std::io::Read;
                let mut owner = String::new();
                handle
                    .read_to_string(&mut owner)
                    .map_err(|e| e.to_string())?;
                if path.file_name() != Some(std::ffi::OsStr::new(owner.trim_end())) {
                    return Err("Versionsmarker hat sich geändert".into());
                }
                found_marker = true;
            }
            package.files.push(handle);
        }
    }
    if depth == 0 && !found_marker {
        return Err("Versionsmarker fehlt".into());
    }
    Ok(())
}

#[cfg(windows)]
fn reserve_optional(
    path: &Path,
    directory: bool,
    remove: bool,
) -> Result<Option<fs::File>, String> {
    match fs::symlink_metadata(path) {
        Ok(_) => package_files::reserve(path, directory, remove)
            .map(Some)
            .ok_or_else(|| format!("{} ist nicht freigegeben", path.display())),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(None),
        Err(error) => Err(format!("{}: {error}", path.display())),
    }
}

/// Löscht nur eigene Versionen. Unter Windows müssen vor dem ersten Löschen
/// alle Dateien einschließlich der Versionsmarker freigegeben sein.
#[allow(dead_code)]
pub fn remove_owned_version_dirs(install_root: &Path) -> Result<usize, String> {
    if is_redirected_dir(install_root)? {
        return Err("Umgeleiteter Installationsordner".into());
    }
    let owner = fs::read_to_string(install_root.join(INSTALL_MARKER_FILE))
        .map_err(|e| format!("Installationsmarker nicht lesbar: {e}"))?;
    if owner.trim_end() != "tag-explosion-install-v1" {
        return Err("Fremder Installationsordner".into());
    }
    let exclusive = lock_file(install_root, ".tagx-running.lock")?;
    exclusive
        .try_lock()
        .map_err(|_| "Tag Explosion ist noch in Verwendung".to_owned())?;
    let _guard = pointer_guard(install_root)?;
    #[cfg(windows)]
    let _root = package_files::reserve(install_root, true, false)
        .ok_or("Installationsordner nicht freigegeben")?;
    #[cfg(windows)]
    let mut reserved = package_files::Package::default();
    #[cfg(windows)]
    let _bin = reserve_optional(&install_root.join("bin"), true, false)?;
    #[cfg(windows)]
    let _uninstaller = reserve_optional(&install_root.join("Uninstall.exe"), false, true)?;
    #[cfg(windows)]
    for name in [
        "launcher.exe",
        "vcruntime140.dll",
        "vcruntime140_1.dll",
        "bin/tagx.exe",
        "bin/vcruntime140.dll",
        "bin/vcruntime140_1.dll",
    ] {
        if let Some(handle) = reserve_optional(&install_root.join(name), false, true)? {
            reserved.files.push(handle);
        }
    }

    let versions_root = install_root.join(VERSIONS_DIR);
    match fs::symlink_metadata(&versions_root) {
        Ok(_) => {
            if is_redirected_dir(&versions_root)? {
                return Err("Umgeleitetes Versionsverzeichnis".into());
            }
        }
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => {}
        Err(error) => return Err(format!("Versionsverzeichnis nicht lesbar: {error}")),
    }
    let entries = match fs::read_dir(&versions_root) {
        Ok(entries) => Some(entries),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => None,
        Err(error) => return Err(format!("Versionsverzeichnis nicht lesbar: {error}")),
    };
    let mut owned = Vec::new();
    #[cfg(windows)]
    let _versions = reserve_optional(&versions_root, true, false)?;
    for entry in entries.into_iter().flatten() {
        let path = entry.map_err(|e| e.to_string())?.path();
        let Some(name) = path.file_name().and_then(|n| n.to_str()) else {
            continue;
        };
        if !is_safe_version_segment(name) || !path.is_dir() || is_redirected_dir(&path)? {
            continue;
        }
        let marker = path.join(VERSION_MARKER_FILE);
        match fs::read_to_string(&marker) {
            Ok(value) if value.trim_end() == name => {}
            Ok(_) => continue,
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => continue,
            Err(e) => return Err(format!("Versionsmarker nicht lesbar: {e}")),
        }
        #[cfg(windows)]
        reserve_uninstall_files(&path, &mut reserved, 0)?;
        owned.push((path.clone(), marker, name.to_owned()));
    }
    #[cfg(windows)]
    {
        reserved
            .remove()
            .ok_or_else(|| "Paketdateien nicht freigegeben".to_owned())?;
        Ok(owned.len())
    }
    #[cfg(not(windows))]
    {
        let mut removed = 0;
        for (path, marker, name) in owned {
            // Den Marker bis zum Schluss behalten, insbesondere bei einer noch geladenen DLL.
            for child in fs::read_dir(&path).map_err(|e| e.to_string())? {
                let child = child.map_err(|e| e.to_string())?;
                if child.path() == marker {
                    continue;
                }
                if child.file_type().map_err(|e| e.to_string())?.is_dir() {
                    fs::remove_dir_all(child.path())
                } else {
                    fs::remove_file(child.path())
                }
                .map_err(|e| format!("Fehler beim Entfernen von Version {name}: {e}"))?;
            }
            fs::remove_file(&marker).map_err(|e| e.to_string())?;
            fs::remove_dir(&path).map_err(|e| e.to_string())?;
            removed += 1;
        }
        Ok(removed)
    }
}

/// Nach erfolgreicher Bereinigung auch Zeiger, Marker und Uninstaller
/// zusammen vormerken. Ein gesperrter Rest lässt den Uninstaller registriert.
#[cfg(windows)]
pub fn remove_install_metadata(root: &Path) -> Result<(), String> {
    use std::io::Read;
    let _root =
        package_files::reserve(root, true, false).ok_or("Unsicherer Installationsordner")?;
    let mut marker = package_files::reserve(&root.join(INSTALL_MARKER_FILE), false, true)
        .ok_or("Installationsmarker nicht freigegeben")?;
    let mut owner = String::new();
    marker
        .read_to_string(&mut owner)
        .map_err(|error| error.to_string())?;
    if owner.trim_end() != "tag-explosion-install-v1" {
        return Err("Fremder Installationsordner".into());
    }
    let mut package = package_files::Package::default();
    for name in [
        CURRENT_POINTER_FILE,
        ".tagx-pointer.lock",
        ".tagx-running.lock",
        "Uninstall.exe",
    ] {
        if let Some(handle) = reserve_optional(&root.join(name), false, true)? {
            package.files.push(handle);
        }
    }
    package.files.push(marker);
    package
        .remove()
        .ok_or_else(|| "Installationsdaten nicht freigegeben".to_owned())
}

#[allow(dead_code)]
fn is_redirected_dir(path: &Path) -> Result<bool, String> {
    let info = fs::symlink_metadata(path).map_err(|e| e.to_string())?;
    #[cfg(windows)]
    {
        use std::os::windows::fs::MetadataExt;
        // Auch NTFS-Junctions tragen FILE_ATTRIBUTE_REPARSE_POINT.
        Ok(info.file_attributes() & 0x400 != 0)
    }
    #[cfg(not(windows))]
    Ok(info.is_symlink())
}

/// Erzeugt die Prozess-Umgebung für eine aufgelöste Version (DLL-PATH + Validator-Bundles).
#[allow(dead_code)]
pub fn launch_environment(version_dir: &Path) -> Vec<(String, String)> {
    let mut vars = Vec::new();
    let mut path_entries = vec![version_dir.to_string_lossy().into_owned()];
    if let Ok(existing) = std::env::var("PATH") {
        if !existing.is_empty() {
            path_entries.push(existing);
        }
    }
    let sep = if cfg!(windows) { ";" } else { ":" };
    vars.push(("PATH".into(), path_entries.join(sep)));

    let xrechnung = version_dir.join("validators").join("xrechnung");
    if xrechnung.is_dir() {
        let value = xrechnung.to_string_lossy().into_owned();
        // DesktopService/Engine erwartet TAGX_VALIDATION_BUNDLE, CLI tagx erwartet TAGX_VALIDATOR_BUNDLE.
        for key in ["TAGX_VALIDATION_BUNDLE", "TAGX_VALIDATOR_BUNDLE"] {
            if std::env::var_os(key).is_none() {
                vars.push((key.into(), value.clone()));
            }
        }
    }
    let pdf = version_dir.join("validators").join("pdf");
    if pdf.is_dir() {
        let value = pdf.to_string_lossy().into_owned();
        for key in ["TAGX_PDF_VALIDATION_BUNDLE", "TAGX_PDF_VALIDATOR_BUNDLE"] {
            if std::env::var_os(key).is_none() {
                vars.push((key.into(), value.clone()));
            }
        }
    }
    vars
}

#[cfg(test)]
mod tests {
    use super::*;

    fn seed_version(root: &Path, ver: &str) {
        let dir = root.join(VERSIONS_DIR).join(ver);
        fs::create_dir_all(&dir).unwrap();
        fs::write(dir.join(GUI_BINARY_NAME), b"MZ-gui").unwrap();
        fs::write(dir.join(ENGINE_BINARY_NAME), b"MZ-engine").unwrap();
        fs::write(dir.join(CLI_BINARY_NAME), b"MZ-cli").unwrap();
        fs::write(dir.join(VERSION_MARKER_FILE), ver).unwrap();
    }

    #[test]
    fn rejects_path_traversal_and_malformed_versions() {
        assert!(is_safe_version_segment("0.61.2"));
        assert!(is_safe_version_segment("1.0.0-rc.1"));
        assert!(!is_safe_version_segment("../evil"));
        assert!(!is_safe_version_segment("0.61.2\\..\\x"));
        assert!(!is_safe_version_segment("C:\\Temp"));
        assert!(!is_safe_version_segment("0.61"));
        assert!(!is_safe_version_segment(""));
    }

    #[test]
    fn activates_version_and_rolls_back_automatically_when_broken() {
        let tmp = tempfile::tempdir().unwrap();
        let root = tmp.path();
        seed_version(root, "0.61.2");
        let p1 =
            activate_staged_version(root, "0.61.2", Some("2026-12-26T10:00:00Z".into())).unwrap();
        assert_eq!(p1.current, "0.61.2");
        assert_eq!(p1.previous, None);

        seed_version(root, "0.62.0");
        let p2 =
            activate_staged_version(root, "0.62.0", Some("2026-12-26T11:00:00Z".into())).unwrap();
        assert_eq!(p2.current, "0.62.0");
        assert_eq!(p2.previous.as_deref(), Some("0.61.2"));

        let normal = resolve_launch_target(root, GUI_BINARY_NAME).unwrap();
        assert_eq!(normal.version, "0.62.0");
        assert_eq!(normal.rolled_back_from, None);

        // Defekte neue Version simulieren (TagExplosion.exe fehlt) -> automatischer Rollback!
        fs::remove_file(root.join(VERSIONS_DIR).join("0.62.0").join(GUI_BINARY_NAME)).unwrap();
        let rolled = resolve_launch_target(root, GUI_BINARY_NAME).unwrap();
        assert_eq!(rolled.version, "0.61.2");
        assert_eq!(rolled.rolled_back_from.as_deref(), Some("0.62.0"));

        let after = read_current_pointer(root).unwrap();
        assert_eq!(after.current, "0.61.2");
        assert_eq!(after.previous, None);
    }

    #[test]
    fn reinstalling_same_version_preserves_previous_rollback_target() {
        let tmp = tempfile::tempdir().unwrap();
        let root = tmp.path();
        seed_version(root, "0.61.2");
        activate_staged_version(root, "0.61.2", None).unwrap();
        seed_version(root, "0.62.0");
        activate_staged_version(root, "0.62.0", None).unwrap();
        // Erneute Aktivierung derselben Version 0.62.0 darf previous=0.61.2 NICHT löschen!
        let reinstalled = activate_staged_version(root, "0.62.0", None).unwrap();
        assert_eq!(reinstalled.current, "0.62.0");
        assert_eq!(reinstalled.previous.as_deref(), Some("0.61.2"));
    }

    #[test]
    fn refuses_incomplete_staged_version_without_touching_current() {
        let tmp = tempfile::tempdir().unwrap();
        let root = tmp.path();
        seed_version(root, "0.61.2");
        activate_staged_version(root, "0.61.2", None).unwrap();

        let broken_dir = root.join(VERSIONS_DIR).join("0.62.0");
        fs::create_dir_all(&broken_dir).unwrap();
        fs::write(broken_dir.join(GUI_BINARY_NAME), b"MZ").unwrap(); // tagx.exe fehlt!

        assert!(activate_staged_version(root, "0.62.0", None).is_err());
        assert_eq!(read_current_pointer(root).unwrap().current, "0.61.2");
    }

    #[test]
    fn detects_only_windows_loader_failure_codes_not_cli_exit_codes() {
        assert!(is_windows_loader_failure_code(0xC000_0135_u32 as i32));
        assert!(is_windows_loader_failure_code(0xC000_007B_u32 as i32));
        assert!(is_windows_loader_failure_code(0xC000_012F_u32 as i32));
        assert!(is_windows_loader_failure_code(0xC000_0139_u32 as i32));
        assert!(!is_windows_loader_failure_code(0));
        assert!(!is_windows_loader_failure_code(1));
        assert!(!is_windows_loader_failure_code(3));
    }

    #[test]
    fn late_rollback_preserves_newer_activation() {
        let tmp = tempfile::tempdir().unwrap();
        let root = tmp.path();
        for version in ["1.0.0", "1.1.0", "1.2.0"] {
            seed_version(root, version);
            activate_staged_version(root, version, None).unwrap();
        }
        let before = read_current_pointer(root).unwrap();
        let next = rollback_to_previous(root, GUI_BINARY_NAME, "1.1.0").unwrap();
        assert_eq!(next.version, "1.2.0");
        assert_eq!(read_current_pointer(root).unwrap(), before);
    }

    #[cfg(windows)]
    #[test]
    fn locked_payload_preserves_every_version() {
        use std::os::windows::fs::OpenOptionsExt;
        let tmp = tempfile::tempdir().unwrap();
        let root = tmp.path();
        fs::write(root.join(INSTALL_MARKER_FILE), "tag-explosion-install-v1").unwrap();
        let payload = [
            GUI_BINARY_NAME,
            CLI_BINARY_NAME,
            ENGINE_BINARY_NAME,
            "tag.dll",
            "validators/tool.dll",
        ];
        for v in ["1.0.0", "1.1.0"] {
            seed_version(root, v);
            let dir = root.join(VERSIONS_DIR).join(v);
            fs::create_dir(dir.join("validators")).unwrap();
            fs::write(dir.join("validators/tool.dll"), b"validator").unwrap();
            fs::write(dir.join("tag.dll"), b"tag").unwrap();
        }
        for file in payload.into_iter().chain([VERSION_MARKER_FILE]) {
            let _locked = fs::OpenOptions::new()
                .read(true)
                .share_mode(1)
                .open(root.join("versions/1.1.0").join(file))
                .unwrap();
            assert!(remove_owned_version_dirs(root).is_err());
            for v in ["1.0.0", "1.1.0"] {
                for name in payload {
                    assert!(root.join(VERSIONS_DIR).join(v).join(name).is_file());
                }
            }
        }
        assert_eq!(remove_owned_version_dirs(root).unwrap(), 2);
    }

    #[cfg(windows)]
    #[test]
    fn locked_stable_entry_preserves_the_installed_version() {
        let tmp = tempfile::tempdir().unwrap();
        let root = tmp.path();
        fs::write(root.join(INSTALL_MARKER_FILE), b"tag-explosion-install-v1").unwrap();
        seed_version(root, "1.0.0");
        fs::create_dir(root.join("bin")).unwrap();
        let shim = root.join("bin/tagx.exe");
        fs::write(&shim, b"shim").unwrap();
        let locked = fs::File::open(&shim).unwrap();
        assert!(remove_owned_version_dirs(root).is_err());
        assert!(root.join("versions/1.0.0/tagx-engine.exe").is_file());
        assert!(root.join(INSTALL_MARKER_FILE).is_file());
        drop(locked);
        assert_eq!(remove_owned_version_dirs(root).unwrap(), 1);
        assert!(!shim.exists());
    }

    #[test]
    fn uninstall_refuses_active_session_before_removing_any_file() {
        let tmp = tempfile::tempdir().unwrap();
        let root = tmp.path();
        fs::write(root.join(INSTALL_MARKER_FILE), "tag-explosion-install-v1").unwrap();
        seed_version(root, "1.0.0");
        let active = running_guard(root).unwrap();
        assert!(remove_owned_version_dirs(root).is_err());
        assert!(root
            .join("versions/1.0.0")
            .join(ENGINE_BINARY_NAME)
            .exists());
        drop(active);
        assert_eq!(remove_owned_version_dirs(root).unwrap(), 1);
    }

    #[test]
    fn uninstall_cleanup_removes_only_owned_version_dirs_and_preserves_foreign_files() {
        let tmp = tempfile::tempdir().unwrap();
        let root = tmp.path();
        seed_version(root, "0.61.2");
        let foreign_dir = root.join(VERSIONS_DIR).join("foreign-data");
        fs::create_dir_all(&foreign_dir).unwrap();
        fs::write(foreign_dir.join("keep.txt"), b"important").unwrap();
        let foreign_semver = root.join(VERSIONS_DIR).join("9.9.9");
        fs::create_dir_all(&foreign_semver).unwrap();
        fs::write(foreign_semver.join("other-app.exe"), b"other").unwrap();

        fs::write(foreign_semver.join(VERSION_MARKER_FILE), "0.61.2").unwrap();
        fs::write(foreign_semver.join(GUI_BINARY_NAME), b"other").unwrap();
        fs::write(foreign_semver.join("THIRD-PARTY-NOTICES.md"), b"other").unwrap();
        assert!(remove_owned_version_dirs(root).is_err());
        fs::write(root.join(INSTALL_MARKER_FILE), "tag-explosion-install-v1").unwrap();
        let removed = remove_owned_version_dirs(root).unwrap();
        assert_eq!(removed, 1);
        assert!(!root.join(VERSIONS_DIR).join("0.61.2").exists());
        assert!(foreign_dir.join("keep.txt").is_file());
        assert!(foreign_semver.join("other-app.exe").is_file());
    }
}
