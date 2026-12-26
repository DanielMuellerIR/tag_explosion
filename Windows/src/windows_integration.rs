use serde::Serialize;
use std::path::{Path, PathBuf};

#[allow(dead_code)]
#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct WindowsIntegrationStatus {
    pub installed: bool,
    pub install_root: String,
    pub bin_dir: String,
    pub path_enabled: bool,
    pub context_menu_enabled: bool,
    pub current_version: Option<String>,
}

#[cfg_attr(not(windows), allow(dead_code))]
fn normalize_win_path_entry(entry: &str) -> String {
    entry
        .trim()
        .trim_matches('"')
        .trim_end_matches(['\\', '/'])
        .to_ascii_lowercase()
}

#[cfg_attr(not(windows), allow(dead_code))]
pub fn path_contains_dir(path_env: &str, dir: &str) -> bool {
    let needle = normalize_win_path_entry(dir);
    if needle.is_empty() {
        return false;
    }
    path_env
        .split(';')
        .any(|part| normalize_win_path_entry(part) == needle)
}

/// Fügt `bin_dir` zum Benutzer-`PATH` hinzu, ohne fremde Einträge (auch fremde `tagx`-Pfade) zu verändern.
#[cfg_attr(not(windows), allow(dead_code))]
pub fn merge_user_path(existing: &str, bin_dir: &str) -> String {
    let trimmed = bin_dir.trim().trim_end_matches(['\\', '/']);
    if trimmed.is_empty() || path_contains_dir(existing, trimmed) {
        return existing.to_owned();
    }
    if existing.is_empty() {
        trimmed.to_owned()
    } else {
        format!("{existing};{trimmed}")
    }
}

/// Entfernt ausschließlich das eigene `bin_dir` aus dem Benutzer-`PATH`.
#[cfg_attr(not(windows), allow(dead_code))]
pub fn remove_from_user_path(existing: &str, bin_dir: &str) -> String {
    let needle = normalize_win_path_entry(bin_dir);
    if needle.is_empty() {
        return existing.to_owned();
    }
    existing
        .split(';')
        .filter(|s| normalize_win_path_entry(s) != needle)
        .collect::<Vec<_>>()
        .join(";")
}

#[allow(dead_code)]
pub fn default_install_root() -> PathBuf {
    if let Ok(exe) = std::env::current_exe() {
        if let Some(inferred) = crate::install_layout::infer_install_root_from_exe(&exe) {
            return inferred;
        }
    }
    if let Some(local) = std::env::var_os("LOCALAPPDATA") {
        return PathBuf::from(local).join("Programs").join("TagExplosion");
    }
    std::env::current_exe()
        .ok()
        .and_then(|exe| exe.parent().map(Path::to_path_buf))
        .unwrap_or_else(|| PathBuf::from("."))
}

#[cfg(windows)]
mod win32_reg {
    use super::{merge_user_path, path_contains_dir, remove_from_user_path};
    use std::ffi::OsStr;
    use std::os::windows::ffi::OsStrExt;
    use std::path::Path;

    type HKEY = isize;
    const HKEY_CURRENT_USER: HKEY = -2147483647_i32 as isize; // 0x80000001
    const KEY_READ: u32 = 0x20019;
    const KEY_WRITE: u32 = 0x20006;
    const REG_SZ: u32 = 1;
    const REG_EXPAND_SZ: u32 = 2;
    const ERROR_SUCCESS: u32 = 0;
    const ERROR_FILE_NOT_FOUND: u32 = 2;

    const ENV_SUBKEY: &str = r"Environment";
    const FILE_SHELL_SUBKEY: &str = r"Software\Classes\*\shell\TagExplosion";
    const DIR_SHELL_SUBKEY: &str = r"Software\Classes\Directory\shell\TagExplosion";

    #[link(name = "advapi32")]
    extern "system" {
        fn RegOpenKeyExW(
            hKey: HKEY,
            lpSubKey: *const u16,
            ulOptions: u32,
            samDesired: u32,
            phkResult: *mut HKEY,
        ) -> u32;
        fn RegCreateKeyExW(
            hKey: HKEY,
            lpSubKey: *const u16,
            Reserved: u32,
            lpClass: *mut u16,
            dwOptions: u32,
            samDesired: u32,
            lpSecurityAttributes: *const core::ffi::c_void,
            phkResult: *mut HKEY,
            lpdwDisposition: *mut u32,
        ) -> u32;
        fn RegQueryValueExW(
            hKey: HKEY,
            lpValueName: *const u16,
            lpReserved: *mut u32,
            lpType: *mut u32,
            lpData: *mut u8,
            lpcbData: *mut u32,
        ) -> u32;
        fn RegSetValueExW(
            hKey: HKEY,
            lpValueName: *const u16,
            Reserved: u32,
            dwType: u32,
            lpData: *const u8,
            cbData: u32,
        ) -> u32;
        fn RegDeleteTreeW(hKey: HKEY, lpSubKey: *const u16) -> u32;
        fn RegCloseKey(hKey: HKEY) -> u32;
    }

    fn to_wide(text: &str) -> Vec<u16> {
        OsStr::new(text).encode_wide().chain(Some(0)).collect()
    }

    struct OwnedKey(HKEY);
    impl Drop for OwnedKey {
        fn drop(&mut self) {
            unsafe {
                RegCloseKey(self.0);
            }
        }
    }

    fn open_hkcu(subkey: &str, access: u32) -> Result<Option<OwnedKey>, String> {
        let w = to_wide(subkey);
        let mut hkey: HKEY = 0;
        let rc = unsafe { RegOpenKeyExW(HKEY_CURRENT_USER, w.as_ptr(), 0, access, &mut hkey) };
        if rc == ERROR_SUCCESS {
            Ok(Some(OwnedKey(hkey)))
        } else if rc == ERROR_FILE_NOT_FOUND {
            Ok(None)
        } else {
            Err(format!(
                "HKCU\\{subkey} konnte nicht geöffnet werden (Fehler {rc})"
            ))
        }
    }

    fn create_hkcu(subkey: &str) -> Result<OwnedKey, String> {
        let w = to_wide(subkey);
        let mut hkey: HKEY = 0;
        let rc = unsafe {
            RegCreateKeyExW(
                HKEY_CURRENT_USER,
                w.as_ptr(),
                0,
                core::ptr::null_mut(),
                0,
                KEY_WRITE,
                core::ptr::null(),
                &mut hkey,
                core::ptr::null_mut(),
            )
        };
        if rc == ERROR_SUCCESS {
            Ok(OwnedKey(hkey))
        } else {
            Err(format!(
                "HKCU\\{subkey} konnte nicht angelegt werden (Fehler {rc})"
            ))
        }
    }

    fn set_sz_value(
        key: &OwnedKey,
        name: Option<&str>,
        reg_type: u32,
        value: &str,
    ) -> Result<(), String> {
        let name_w = name.map(to_wide);
        let name_ptr = name_w
            .as_ref()
            .map_or(core::ptr::null(), |buf| buf.as_ptr());
        let val_w = to_wide(value);
        let byte_len = (val_w.len() * 2) as u32;
        let rc = unsafe {
            RegSetValueExW(
                key.0,
                name_ptr,
                0,
                reg_type,
                val_w.as_ptr() as *const u8,
                byte_len,
            )
        };
        if rc != ERROR_SUCCESS {
            return Err(format!(
                "Registry-Wert konnte nicht geschrieben werden (Fehler {rc})"
            ));
        }
        Ok(())
    }

    /// Liest `HKCU\Environment\Path` direkt über die Unicode-Win32-API.
    /// Unterscheidet sauber zwischen fehlendem Wert (`Ok((None, REG_EXPAND_SZ))`) und
    /// echten Lesefehlern (`Err(...)`), damit bestehende Einträge nie versehentlich geleert werden.
    pub fn read_user_path_strict() -> Result<(Option<String>, u32), String> {
        let Some(key) = open_hkcu(ENV_SUBKEY, KEY_READ)? else {
            return Ok((None, REG_EXPAND_SZ));
        };
        let val_name = to_wide("Path");
        let mut reg_type: u32 = 0;
        let mut cb_data: u32 = 0;
        let rc = unsafe {
            RegQueryValueExW(
                key.0,
                val_name.as_ptr(),
                core::ptr::null_mut(),
                &mut reg_type,
                core::ptr::null_mut(),
                &mut cb_data,
            )
        };
        if rc == ERROR_FILE_NOT_FOUND {
            return Ok((None, REG_EXPAND_SZ));
        }
        if rc != ERROR_SUCCESS {
            return Err(format!(
                "Benutzer-PATH konnte nicht gelesen werden (Fehler {rc})"
            ));
        }
        if reg_type != REG_SZ && reg_type != REG_EXPAND_SZ {
            return Err(format!(
                "Unerwarteter Registry-Typ für Benutzer-PATH ({reg_type}); PATH bleibt unverändert"
            ));
        }
        if cb_data == 0 {
            return Ok((Some(String::new()), reg_type));
        }
        let mut buf = vec![0u16; (cb_data as usize).div_ceil(2)];
        let mut actual_len = (buf.len() * 2) as u32;
        let rc2 = unsafe {
            RegQueryValueExW(
                key.0,
                val_name.as_ptr(),
                core::ptr::null_mut(),
                &mut reg_type,
                buf.as_mut_ptr() as *mut u8,
                &mut actual_len,
            )
        };
        if rc2 != ERROR_SUCCESS {
            return Err(format!(
                "Benutzer-PATH konnte nicht vollständig gelesen werden (Fehler {rc2})"
            ));
        }
        let units = (actual_len as usize) / 2;
        let slice = &buf[..units.min(buf.len())];
        let trimmed_len = slice.iter().position(|&c| c == 0).unwrap_or(slice.len());
        let decoded = String::from_utf16(&slice[..trimmed_len]).map_err(|_| {
            "Benutzer-PATH enthält ungültiges UTF-16 und bleibt zum Schutz unverändert".to_owned()
        })?;
        Ok((Some(decoded), reg_type))
    }

    pub fn is_path_enabled(bin_dir: &Path) -> bool {
        match read_user_path_strict() {
            Ok((Some(current), _)) => path_contains_dir(&current, &bin_dir.to_string_lossy()),
            _ => false,
        }
    }

    fn broadcast_environment_change() {
        unsafe {
            use windows_sys::Win32::UI::WindowsAndMessaging::{
                SendMessageTimeoutW, HWND_BROADCAST, SMTO_ABORTIFHUNG, WM_SETTINGCHANGE,
            };
            let env_wide = to_wide("Environment");
            let mut result: usize = 0;
            SendMessageTimeoutW(
                HWND_BROADCAST,
                WM_SETTINGCHANGE,
                0,
                env_wide.as_ptr() as isize,
                SMTO_ABORTIFHUNG,
                500,
                &mut result,
            );
        }
    }

    pub fn set_path_enabled(bin_dir: &Path, enabled: bool) -> Result<bool, String> {
        let (existing_opt, existing_type) = read_user_path_strict()?;
        let current = existing_opt.unwrap_or_default();
        let bin = bin_dir.to_string_lossy();
        let updated = if enabled {
            merge_user_path(&current, &bin)
        } else {
            remove_from_user_path(&current, &bin)
        };
        if updated == current {
            return Ok(enabled);
        }
        let write_type = if existing_type == REG_SZ {
            REG_SZ
        } else {
            REG_EXPAND_SZ
        };
        let key = create_hkcu(ENV_SUBKEY)?;
        set_sz_value(&key, Some("Path"), write_type, &updated)?;
        broadcast_environment_change();
        Ok(enabled)
    }

    pub fn is_context_menu_enabled() -> bool {
        matches!(open_hkcu(FILE_SHELL_SUBKEY, KEY_READ), Ok(Some(_)))
    }

    pub fn set_context_menu_enabled(launcher_exe: &Path, enabled: bool) -> Result<bool, String> {
        if !enabled {
            for sub in [FILE_SHELL_SUBKEY, DIR_SHELL_SUBKEY] {
                let w = to_wide(sub);
                let rc = unsafe { RegDeleteTreeW(HKEY_CURRENT_USER, w.as_ptr()) };
                if rc != ERROR_SUCCESS && rc != ERROR_FILE_NOT_FOUND {
                    return Err(format!(
                        "Explorer-Kontextmenü konnte nicht entfernt werden (Fehler {rc})"
                    ));
                }
            }
            return Ok(false);
        }
        let launcher = launcher_exe.to_string_lossy();
        let file_cmd = format!("\"{launcher}\" \"%1\"");
        let dir_cmd = format!("\"{launcher}\" \"%V\"");
        for (base_key, cmd_val) in [(FILE_SHELL_SUBKEY, &file_cmd), (DIR_SHELL_SUBKEY, &dir_cmd)] {
            let key = create_hkcu(base_key)?;
            set_sz_value(&key, None, REG_SZ, "Mit Tag Explosion öffnen")?;
            set_sz_value(&key, Some("Icon"), REG_SZ, &launcher)?;
            let cmd_key = create_hkcu(&format!(r"{base_key}\command"))?;
            set_sz_value(&cmd_key, None, REG_SZ, cmd_val)?;
        }
        Ok(true)
    }
}

#[allow(dead_code)]
pub fn integration_status() -> WindowsIntegrationStatus {
    let root = default_install_root();
    let bin_dir = root.join("bin");
    let current = crate::install_layout::read_current_pointer(&root)
        .ok()
        .map(|p| p.current);
    let installed = current.is_some() && root.join("launcher.exe").is_file();

    #[cfg(windows)]
    let (path_enabled, context_menu_enabled) = (
        win32_reg::is_path_enabled(&bin_dir),
        win32_reg::is_context_menu_enabled(),
    );
    #[cfg(not(windows))]
    let (path_enabled, context_menu_enabled) = (false, false);

    WindowsIntegrationStatus {
        installed,
        install_root: root.to_string_lossy().into_owned(),
        bin_dir: bin_dir.to_string_lossy().into_owned(),
        path_enabled,
        context_menu_enabled,
        current_version: current,
    }
}

#[allow(dead_code)]
pub fn set_path_enabled_for(bin_dir: &Path, enabled: bool) -> Result<bool, String> {
    #[cfg(windows)]
    {
        win32_reg::set_path_enabled(bin_dir, enabled)
    }
    #[cfg(not(windows))]
    {
        let _ = (bin_dir, enabled);
        Err("Benutzer-PATH-Integration ist nur unter Windows verfügbar.".into())
    }
}

#[allow(dead_code)]
pub fn set_path_enabled(enabled: bool) -> Result<bool, String> {
    let bin_dir = default_install_root().join("bin");
    set_path_enabled_for(&bin_dir, enabled)
}

#[allow(dead_code)]
pub fn set_context_menu_enabled_for(launcher: &Path, enabled: bool) -> Result<bool, String> {
    #[cfg(windows)]
    {
        if enabled && !launcher.is_file() {
            return Err(
                "Das Explorer-Kontextmenü erfordert eine installierte Version (launcher.exe fehlt)."
                    .into(),
            );
        }
        win32_reg::set_context_menu_enabled(launcher, enabled)
    }
    #[cfg(not(windows))]
    {
        let _ = (launcher, enabled);
        Err("Explorer-Kontextmenü ist nur unter Windows verfügbar.".into())
    }
}

#[allow(dead_code)]
pub fn set_context_menu_enabled(enabled: bool) -> Result<bool, String> {
    let launcher = default_install_root().join("launcher.exe");
    set_context_menu_enabled_for(&launcher, enabled)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn path_merge_and_remove_preserves_foreign_entries_and_unicode() {
        let foreign = r"C:\Tools\tagx-other;C:\Users\Alex Müller\O'Brien\Tools";
        let bin = r"C:\Users\Alex Müller\AppData\Local\Programs\TagExplosion\bin";

        assert!(!path_contains_dir(foreign, bin));
        let added = merge_user_path(foreign, bin);
        assert!(path_contains_dir(&added, bin));
        assert!(added.contains(r"C:\Tools\tagx-other"));
        assert!(added.contains(r"O'Brien"));
        // Idempotent (auch mit abschließendem Backslash / anderer Groß-Kleinschreibung)
        let again = merge_user_path(
            &added,
            r"c:\users\alex müller\appdata\local\programs\tagexplosion\bin\",
        );
        assert_eq!(again, added);

        // Ein einzelner bestehender PATH-Eintrag muss sauber per Semikolon getrennt werden!
        let single_added = merge_user_path(r"C:\Tools\One", bin);
        assert_eq!(single_added, format!(r"C:\Tools\One;{bin}"));

        // Entfernen lässt fremde Einträge unberührt!
        let removed = remove_from_user_path(&added, bin);
        assert!(!path_contains_dir(&removed, bin));
        assert_eq!(removed, foreign);
        let spaced = r" C:\Tools ;;;%LOCALAPPDATA%\Other;";
        assert_eq!(
            remove_from_user_path(&merge_user_path(spaced, bin), bin),
            spaced
        );
        assert_eq!(remove_from_user_path(spaced, bin), spaced);
    }
}
