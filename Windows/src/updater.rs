use serde_json::{json, Value};
use std::{
    collections::HashMap,
    fs,
    path::{Path, PathBuf},
    sync::{Arc, Mutex},
};
use tag_explosion_desktop_core::{
    engine::Engine,
    localization::text,
    update_feed::{self, Offer, PlatformFeed, WINDOWS_FEED},
};
use tauri::{Emitter, Manager, State, WebviewWindow};

#[derive(Clone, Default)]
pub struct Updates {
    inner: Arc<Mutex<UpdateState>>,
}

#[derive(Default)]
struct UpdateState {
    busy: bool,
    pending: HashMap<String, Arc<Offer>>,
}

pub(super) struct Active(Updates);

impl Drop for Active {
    fn drop(&mut self) {
        if let Ok(mut state) = self.0.inner.lock() {
            state.busy = false;
        }
    }
}

fn update_state_unavailable() -> &'static str {
    text(
        "Updatezustand nicht verfügbar",
        "Update state is unavailable",
    )
}

pub(super) fn reserve(state: &Updates) -> Result<Active, String> {
    let mut inner = state.inner.lock().map_err(|_| update_state_unavailable())?;
    if inner.busy {
        return Err(text(
            "Eine Updateaktion oder Fensteröffnung läuft bereits",
            "An update or window creation is already in progress",
        )
        .into());
    }
    inner.busy = true;
    Ok(Active(state.clone()))
}

fn update_key(window: &WebviewWindow) -> Result<String, String> {
    #[cfg(debug_assertions)]
    if let Ok(test_key) = std::env::var("TAGX_TEST_UPDATE_KEY") {
        let trimmed = test_key.trim();
        if !trimmed.is_empty() {
            return Ok(trimmed.to_owned());
        }
    }
    window
        .config()
        .plugins
        .0
        .get("updater")
        .and_then(|config| config["pubkey"].as_str())
        .map(ToOwned::to_owned)
        .ok_or_else(|| text("Updateschlüssel fehlt", "Update key is missing").into())
}

fn feed_url() -> String {
    #[cfg(debug_assertions)]
    if let Ok(value) = std::env::var("TAGX_TEST_UPDATE_FEED") {
        if value.starts_with("http://127.0.0.1:") {
            return value;
        }
    }
    WINDOWS_FEED.into()
}

/// Prüft, ob die signierte Download-Nutzlast ein Windows-PE-Executable (`MZ`) ist.
pub fn validate_windows_installer_bytes(bytes: &[u8]) -> Result<(), String> {
    if bytes.len() < 64 || !bytes.starts_with(b"MZ") {
        return Err(text(
            "Der signierte Download ist kein gültiges Windows-Installationsprogramm.",
            "The signed download is not a valid Windows installer.",
        )
        .into());
    }
    Ok(())
}

/// Speichert den signierten Installer sicher unter `%LOCALAPPDATA%\TagExplosion\Updates\`.
pub fn stage_verified_installer(
    staging_root: &Path,
    version: &str,
    bytes: &[u8],
) -> Result<PathBuf, String> {
    if !crate::install_layout::is_safe_version_segment(version) {
        return Err("Ungültige Update-Version".into());
    }
    validate_windows_installer_bytes(bytes)?;
    fs::create_dir_all(staging_root)
        .map_err(|e| format!("Update-Ordner konnte nicht angelegt werden: {e}"))?;
    let path = staging_root.join(format!("TagExplosion-{version}-windows-x64-setup.exe"));
    let tmp = staging_root.join(format!(".setup-{version}-{}.tmp", std::process::id()));
    fs::write(&tmp, bytes).map_err(|e| format!("Update konnte nicht gespeichert werden: {e}"))?;
    if path.exists() {
        let _ = fs::remove_file(&path);
    }
    fs::rename(&tmp, &path).map_err(|e| {
        let _ = fs::remove_file(&tmp);
        format!("Update konnte nicht bereitgestellt werden: {e}")
    })?;
    Ok(path)
}

#[tauri::command]
pub async fn check_update(
    window: WebviewWindow,
    updates: State<'_, Updates>,
) -> Result<Value, String> {
    let _active = reserve(&updates)?;
    let feed = feed_url();
    let key = update_key(&window)?;
    let current = window.package_info().version.to_string();
    let found = update_feed::check_for(PlatformFeed::WindowsNsis, &feed, &key, &current)
        .await
        .map_err(|_| {
            text(
                "Der signierte Windows-Updatekanal ist nicht erreichbar oder konnte nicht geprüft werden.",
                "The signed Windows update channel is unavailable or could not be verified.",
            )
        })?;
    let response = found
        .as_ref()
        .map(|update| json!({"available": true, "version": update.version, "notes": update.notes}))
        .unwrap_or_else(|| json!({"available": false}));

    let mut inner = updates
        .inner
        .lock()
        .map_err(|_| update_state_unavailable())?;
    inner
        .pending
        .retain(|label, _| window.get_webview_window(label).is_some());
    if let Some(update) = found {
        inner
            .pending
            .insert(window.label().into(), Arc::new(update));
    } else {
        inner.pending.remove(window.label());
    }
    Ok(response)
}

#[tauri::command]
pub async fn install_update(
    window: WebviewWindow,
    updates: State<'_, Updates>,
    desktop: State<'_, super::Desktop>,
    version: String,
) -> Result<Value, String> {
    let active = reserve(&updates)?;

    // Invariante 2 (Update-Sicherheit): Bei mehreren offenen Fenstern können lokale
    // Stapel-Entwürfe in einem anderen Fenster noch nicht im Worker angekommen sein.
    if window.app_handle().webview_windows().len() > 1 {
        return Err(text(
            "Bitte vor dem Update alle weiteren Tag-Explosion-Fenster schließen, damit keine ungespeicherten Änderungen verloren gehen.",
            "Please close all other Tag Explosion windows before updating so no unsaved edits are lost.",
        )
        .into());
    }

    // Offene ungespeicherte Entwürfe oder laufende Schreibvorgänge blockieren das Update bereits vor dem Download.
    let permitted = desktop
        .engine
        .call(window.label(), "prepareUpdate", json!({}))
        .await?;
    if permitted != Value::Bool(true) {
        return Err(text(
            "Bitte zuerst ungespeicherte Änderungen speichern oder verwerfen und laufende Vorgänge abschließen.",
            "Please save or discard unsaved changes and finish ongoing operations before updating.",
        )
        .into());
    }

    let update = {
        let inner = updates
            .inner
            .lock()
            .map_err(|_| update_state_unavailable())?;
        let Some(pending) = inner.pending.get(window.label()) else {
            return Err(text("Update bitte erneut prüfen", "Check for updates again").into());
        };
        if pending.version != version {
            return Err(text(
                "Die bestätigte Updateversion stimmt nicht mehr mit der geprüften Version überein",
                "The confirmed version no longer matches the checked version",
            )
            .into());
        }
        Arc::clone(pending)
    };

    let key = update_key(&window)?;
    let progress = window.clone();
    let bytes = update
        .download(&key, move |downloaded, total| {
            let _ = progress.emit(
                "update-progress",
                json!({"downloaded": downloaded, "total": total}),
            );
        })
        .await
        .map_err(|_| {
            text(
                "Download oder Signaturprüfung fehlgeschlagen. Die installierte Version bleibt erhalten.",
                "The download or signature verification failed. The installed version is unchanged.",
            )
        })?;

    let staging_dir = std::env::var_os("LOCALAPPDATA")
        .map(PathBuf::from)
        .unwrap_or_else(std::env::temp_dir)
        .join("TagExplosion")
        .join("Updates");
    let version_for_stage = version.clone();
    let staged_installer = tauri::async_runtime::spawn_blocking(move || {
        stage_verified_installer(&staging_dir, &version_for_stage, &bytes)
    })
    .await
    .map_err(|_| {
        text(
            "Update-Vorbereitung unterbrochen",
            "Update staging interrupted",
        )
    })??;

    // Zweite Prüfung gegen zwischenzeitlich geöffnete Fenster oder neu entstandene
    // ungespeicherte Entwürfe (beginUpdate).
    if window.app_handle().webview_windows().len() > 1 {
        return Err(text(
            "Während des Downloads wurde ein weiteres Fenster geöffnet. Bitte zuerst alle anderen Fenster schließen.",
            "Another window was opened during download. Please close all other windows first.",
        )
        .into());
    }
    let result = launch_verified_installer(
        &active,
        desktop.engine.clone(),
        window.label().into(),
        staged_installer,
        version,
    )
    .await?;
    updates
        .inner
        .lock()
        .map_err(|_| update_state_unavailable())?
        .pending
        .clear();
    Ok(result)
}

/// Baut das unquotierte NSIS-Zielverzeichnis-Argument (`/D=<root>`).
/// NSIS verlangt `/D=...` als letztes Argument ohne Anführungszeichen (auch bei Leerzeichen).
pub fn build_nsis_dir_arg(install_root: &Path) -> Result<String, String> {
    let raw = install_root.to_string_lossy();
    let trimmed = raw.trim().trim_end_matches(['\\', '/']);
    if trimmed.is_empty()
        || trimmed.contains('"')
        || trimmed.contains('\r')
        || trimmed.contains('\n')
        || trimmed.contains('\0')
    {
        return Err("Installationspfad enthält unzulässige Zeichen für das Update.".into());
    }
    Ok(format!("/D={trimmed}"))
}

async fn launch_verified_installer(
    _active: &Active,
    engine: Arc<Engine>,
    session: String,
    installer_path: PathBuf,
    version: String,
) -> Result<Value, String> {
    if !engine.set_updating(&session, true).await? {
        return Err(text(
            "Inzwischen liegen ungespeicherte Änderungen oder laufende Dateioperationen vor. Update abgebrochen.",
            "Unsaved changes or file operations started in the meantime. Update cancelled.",
        )
        .into());
    }

    let install_root = crate::windows_integration::default_install_root();
    let dir_arg = match build_nsis_dir_arg(&install_root) {
        Ok(arg) => arg,
        Err(err) => {
            let _ = engine.set_updating(&session, false).await;
            return Err(err);
        }
    };
    let install_result = tauri::async_runtime::spawn_blocking(move || {
        #[cfg(windows)]
        {
            use std::os::windows::process::CommandExt;
            use std::process::Command;
            // Die neue Version wird parallel nach `versions\<neu>\` entpackt und erst am Ende
            // über `current.json` aktiviert; die laufende App bleibt dabei unbeschädigt.
            let status = Command::new(&installer_path)
                .arg("/S")
                .raw_arg(&dir_arg)
                .status()
                .map_err(|e| format!("Installer konnte nicht gestartet werden: {e}"))?;
            if !status.success() {
                return Err(format!(
                    "Update-Installation fehlgeschlagen (Exit-Code {:?}). Die bisherige Version bleibt erhalten.",
                    status.code()
                ));
            }
            Ok::<_, String>(installer_path)
        }
        #[cfg(not(windows))]
        {
            let _ = (installer_path, dir_arg);
            Err::<PathBuf, String>(
                "Windows-Update-Installation ist nur unter Windows verfügbar.".into(),
            )
        }
    })
    .await;

    let _ = engine.set_updating(&session, false).await;
    match install_result {
        Ok(Ok(path)) => Ok(json!({
            "installed": true,
            "restartRequired": true,
            "version": version,
            "installer": path.to_string_lossy(),
        })),
        Ok(Err(err)) => Err(err),
        Err(_) => Err(text("Installation unterbrochen", "Installation interrupted").into()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn window_creation_and_update_are_mutually_exclusive() {
        let state = Updates::default();
        let opening = reserve(&state).unwrap();
        assert!(reserve(&state.clone()).is_err());
        drop(opening);
        let updating = reserve(&state).unwrap();
        assert!(reserve(&state).is_err());
        drop(updating);
        assert!(reserve(&state).is_ok());
    }

    #[test]
    fn rejects_non_pe_installer_payload() {
        assert!(validate_windows_installer_bytes(b"not-a-pe").is_err());
        assert!(validate_windows_installer_bytes(b"\x7fELF...").is_err());
        let mut fake_pe = vec![0u8; 128];
        fake_pe[0] = b'M';
        fake_pe[1] = b'Z';
        assert!(validate_windows_installer_bytes(&fake_pe).is_ok());
    }

    #[test]
    fn stages_verified_installer_and_rejects_unsafe_version() {
        let tmp = tempfile::tempdir().unwrap();
        let mut fake_pe = vec![0u8; 128];
        fake_pe[0] = b'M';
        fake_pe[1] = b'Z';
        assert!(stage_verified_installer(tmp.path(), "../evil", &fake_pe).is_err());
        let staged = stage_verified_installer(tmp.path(), "0.62.0", &fake_pe).unwrap();
        assert!(staged.is_file());
        assert_eq!(fs::read(&staged).unwrap(), fake_pe);
    }

    #[test]
    fn builds_unquoted_nsis_dir_arg_and_rejects_injection() {
        let ok = build_nsis_dir_arg(Path::new(
            r"C:\Users\Max Mustermann\AppData\Local\Programs\TagExplosion\",
        ))
        .unwrap();
        assert_eq!(
            ok,
            r"/D=C:\Users\Max Mustermann\AppData\Local\Programs\TagExplosion"
        );
        assert!(build_nsis_dir_arg(Path::new("C:\\Bad\"Path")).is_err());
        assert!(build_nsis_dir_arg(Path::new("C:\\Bad\nPath")).is_err());
    }
}
