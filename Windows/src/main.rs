#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]
mod dwm;
mod install_layout;
mod lifecycle;
mod menus;
mod updater;
mod windows_integration;

use lifecycle::WindowLifecycle;
use serde_json::{json, Value};
use std::{
    collections::HashMap,
    path::PathBuf,
    sync::{
        atomic::{AtomicU64, Ordering},
        Arc, Mutex,
    },
};
use tag_explosion_desktop_core::{
    credentials,
    engine::Engine,
    file_args,
    localization::{language, text},
};
use tauri::{Emitter, Manager, State, WebviewWindow};
use tauri_plugin_dialog::DialogExt;

struct Desktop {
    engine: Arc<Engine>,
    lifecycle: WindowLifecycle,
    windows: AtomicU64,
    initial_files: Mutex<HashMap<String, Vec<String>>>,
}

#[tauri::command]
async fn media(
    window: WebviewWindow,
    desktop: State<'_, Desktop>,
    method: String,
    mut params: Value,
) -> Result<Value, String> {
    if method == "close" || method == "shutdown" {
        return Err(text(
            "Fenster bitte regulär schließen.",
            "Use the window close action.",
        )
        .into());
    }
    if method.starts_with("lookup") {
        let authorization = desktop
            .engine
            .call(window.label(), "lookupAuthorization", params.clone())
            .await?;
        if authorization["allowed"] != true {
            return Err(text(
                "Online-Dienste und Datenschutzhinweis zuerst in den Einstellungen freigeben",
                "Enable online services and acknowledge the privacy notice in Settings first",
            )
            .into());
        }
        if let Some(account) = authorization["account"].as_str() {
            let account = account.to_string();
            let credentials_payload = tauri::async_runtime::spawn_blocking(move || {
                credentials::load_credential_payload(&account)
            })
            .await
            .map_err(|_| {
                text(
                    "Schlüsselbund-Auftrag unterbrochen",
                    "Keyring operation was interrupted",
                )
            })??;
            params
                .as_object_mut()
                .ok_or(text("Ungültige Parameter", "Invalid parameters"))?
                .insert("credentials".into(), credentials_payload);
        }
    }
    desktop.engine.call(window.label(), &method, params).await
}

#[tauri::command]
async fn choose(
    window: WebviewWindow,
    purpose: String,
    suggested: Option<String>,
) -> Result<Vec<String>, String> {
    let app = window.app_handle().clone();
    let result = tauri::async_runtime::spawn_blocking(move || {
        let mut dialog = app.dialog().file();
        if let Some(name) = suggested {
            dialog = dialog.set_file_name(name);
        }
        let values = match purpose.as_str() {
            "folder" => dialog.blocking_pick_folder().into_iter().collect(),
            "save" => dialog.blocking_save_file().into_iter().collect(),
            "cover" => dialog
                .add_filter(
                    text("Bilder", "Images"),
                    &["jpg", "jpeg", "png", "webp", "gif", "bmp"],
                )
                .blocking_pick_file()
                .into_iter()
                .collect(),
            "archive" => dialog
                .add_filter("JSON", &["json"])
                .blocking_pick_file()
                .into_iter()
                .collect(),
            "tool" => dialog
                .add_filter(text("Programme", "Programs"), &["exe", "com"])
                .blocking_pick_file()
                .into_iter()
                .collect(),
            _ => dialog.blocking_pick_files().unwrap_or_default(),
        };
        values
            .into_iter()
            .map(|value| {
                value
                    .into_path()
                    .map(|path| path.to_string_lossy().into_owned())
                    .map_err(|_| text("Ungültiger Dateipfad", "Invalid file path").into())
            })
            .collect::<Result<Vec<_>, _>>()
    })
    .await
    .map_err(|_| text("Dateidialog unterbrochen", "File dialog was interrupted"))?;
    result
}

#[tauri::command]
async fn save_credential(account: String, value: String) -> Result<(), String> {
    tauri::async_runtime::spawn_blocking(move || credentials::save_credential(&account, &value))
        .await
        .map_err(|_| {
            text(
                "Schlüsselbund-Auftrag unterbrochen",
                "Keyring operation was interrupted",
            )
        })?
}

#[tauri::command]
async fn new_window(
    app: tauri::AppHandle,
    desktop: State<'_, Desktop>,
    updates: State<'_, updater::Updates>,
    paths: Option<Vec<String>>,
) -> Result<(), String> {
    // Eine begonnene Fensteröffnung ist noch nicht in webview_windows() sichtbar.
    // Bis zur Registrierung bzw. zum Abbruch darf kein Update starten.
    let _opening = updater::reserve(&updates)?;
    if app.webview_windows().len() >= 32 {
        return Err(text(
            "Höchstens 32 Fenster können gleichzeitig geöffnet sein",
            "Up to 32 windows can be open at once",
        )
        .into());
    }
    let id = desktop.windows.fetch_add(1, Ordering::Relaxed);
    let label = format!("window-{id}");
    desktop.lifecycle.register_window(&label)?;
    let stored_ok = desktop
        .initial_files
        .lock()
        .map(|mut files| {
            files.insert(label.clone(), paths.unwrap_or_default());
        })
        .is_ok();
    if !stored_ok {
        desktop
            .lifecycle
            .cancel_window_registration(&desktop.engine, &label)
            .await;
        return Err(text(
            "Fensterzustand nicht verfügbar",
            "Window state is unavailable",
        )
        .into());
    }
    let created = tauri::WebviewWindowBuilder::new(
        &app,
        label.clone(),
        tauri::WebviewUrl::App("index.html".into()),
    )
    .title("Tag Explosion")
    .inner_size(1100.0, 760.0)
    .min_inner_size(900.0, 600.0)
    .build();
    match created {
        Ok(window) => {
            let _ = menus::hide_menu_bar(&window);
            let dark = window_prefers_dark(&window);
            dwm::apply_chrome(&window, dark);
            Ok(())
        }
        Err(_) => {
            if let Ok(mut files) = desktop.initial_files.lock() {
                files.remove(&label);
            }
            desktop
                .lifecycle
                .cancel_window_registration(&desktop.engine, &label)
                .await;
            Err(text(
                "Fenster konnte nicht geöffnet werden",
                "The window could not be opened",
            )
            .into())
        }
    }
}

#[tauri::command]
async fn close_window(
    window: WebviewWindow,
    desktop: State<'_, Desktop>,
    recovery_only: Option<bool>,
    discard: Option<bool>,
) -> Result<Value, String> {
    let outcome = desktop
        .lifecycle
        .close_window(
            &desktop.engine,
            window.label(),
            recovery_only == Some(true),
            discard == Some(true),
        )
        .await?;
    if outcome.allow_native_close {
        window.close().map_err(|_| {
            text(
                "Fenster konnte nicht geschlossen werden",
                "The window could not be closed",
            )
        })?;
    }
    Ok(outcome.payload)
}

#[tauri::command]
fn toggle_menu_bar(window: WebviewWindow) -> Result<bool, String> {
    menus::toggle_menu_bar(&window).map_err(|_| {
        text(
            "Menüleiste konnte nicht umgeschaltet werden",
            "Could not toggle the menu bar",
        )
        .into()
    })
}

#[tauri::command]
fn system_locale() -> String {
    if let Ok(override_lang) = std::env::var("TAGX_UI_LANG") {
        let lower = override_lang.trim().to_ascii_lowercase();
        if lower.starts_with("en") {
            return "en".into();
        }
        if lower.starts_with("de") {
            return "de".into();
        }
    }
    language().into()
}

fn window_prefers_dark(window: &WebviewWindow) -> bool {
    if let Ok(override_theme) = std::env::var("TAGX_UI_THEME") {
        let lower = override_theme.trim().to_ascii_lowercase();
        if lower == "dark" {
            return true;
        }
        if lower == "light" {
            return false;
        }
    }
    matches!(window.theme(), Ok(tauri::Theme::Dark))
}

#[tauri::command]
fn ui_startup_options(window: WebviewWindow) -> Value {
    let theme_override = std::env::var("TAGX_UI_THEME").ok().and_then(|v| {
        let lower = v.trim().to_ascii_lowercase();
        (lower == "dark" || lower == "light").then_some(lower)
    });
    let dark = window_prefers_dark(&window);
    json!({
        "locale": system_locale(),
        "theme": if dark { "dark" } else { "light" },
        "themeOverride": theme_override,
        "maximized": window.is_maximized().unwrap_or(false),
    })
}

#[tauri::command]
fn set_window_theme(window: WebviewWindow, dark: bool) {
    dwm::set_dark_mode(&window, dark);
}

#[tauri::command]
fn window_minimize(window: WebviewWindow) -> Result<(), String> {
    window.minimize().map_err(|e| e.to_string())
}

#[tauri::command]
fn window_toggle_maximize(window: WebviewWindow) -> Result<bool, String> {
    if window.is_maximized().unwrap_or(false) {
        window.unmaximize().map_err(|e| e.to_string())?;
        Ok(false)
    } else {
        window.maximize().map_err(|e| e.to_string())?;
        Ok(true)
    }
}

#[tauri::command]
fn window_start_dragging(window: WebviewWindow) -> Result<(), String> {
    window.start_dragging().map_err(|e| e.to_string())
}

#[tauri::command]
fn reveal_in_explorer(path: String) -> Result<(), String> {
    #[cfg(windows)]
    {
        let target = PathBuf::from(&path);
        if !target.exists() {
            return Err(text("Datei nicht gefunden.", "File not found.").into());
        }
        std::process::Command::new("explorer.exe")
            .arg(format!("/select,{}", target.display()))
            .spawn()
            .map_err(|e| e.to_string())?;
        Ok(())
    }
    #[cfg(not(windows))]
    {
        let _ = path;
        Ok(())
    }
}

#[tauri::command]
fn startup_files(window: WebviewWindow, desktop: State<'_, Desktop>) -> Vec<String> {
    desktop
        .initial_files
        .lock()
        .map(|mut values| values.remove(window.label()).unwrap_or_default())
        .unwrap_or_default()
}

#[tauri::command]
async fn windows_integration_status(
) -> Result<windows_integration::WindowsIntegrationStatus, String> {
    tauri::async_runtime::spawn_blocking(windows_integration::integration_status)
        .await
        .map_err(|_| {
            text(
                "Windows-Integrationsstatus konnte nicht gelesen werden",
                "Could not read Windows integration status",
            )
            .into()
        })
}

#[tauri::command]
async fn set_windows_path_enabled(enabled: bool) -> Result<bool, String> {
    tauri::async_runtime::spawn_blocking(move || windows_integration::set_path_enabled(enabled))
        .await
        .map_err(|_| {
            text(
                "Benutzer-PATH-Aktualisierung unterbrochen",
                "User PATH update interrupted",
            )
        })?
}

#[tauri::command]
async fn set_windows_context_menu_enabled(enabled: bool) -> Result<bool, String> {
    tauri::async_runtime::spawn_blocking(move || {
        windows_integration::set_context_menu_enabled(enabled)
    })
    .await
    .map_err(|_| {
        text(
            "Kontextmenü-Aktualisierung unterbrochen",
            "Context menu update interrupted",
        )
    })?
}

fn engine_executable_name() -> &'static str {
    if cfg!(windows) {
        "tagx-engine.exe"
    } else {
        "tagx-engine"
    }
}

fn engine_path(app: &tauri::App) -> PathBuf {
    if let Some(path) = std::env::var_os("TAGX_ENGINE") {
        return path.into();
    }
    let name = engine_executable_name();
    if let Ok(executable) = std::env::current_exe() {
        if let Some(parent) = executable.parent() {
            let sibling = parent.join(name);
            if sibling.is_file() {
                return sibling;
            }
            let bin_sibling = parent.join("bin").join(name);
            if bin_sibling.is_file() {
                return bin_sibling;
            }
        }
    }
    app.path().resource_dir().unwrap_or_default().join(name)
}

fn main() {
    let _running = std::env::current_exe()
        .ok()
        .and_then(|exe| install_layout::infer_install_root_from_exe(&exe))
        .map(|root| install_layout::running_guard(&root))
        .transpose()
        .unwrap_or_else(|err| {
            eprintln!("{err}");
            std::process::exit(1);
        });
    tauri::Builder::default()
        .plugin(tauri_plugin_single_instance::init(|app, args, cwd| {
            let windows = app.webview_windows();
            if let Some(window) = windows
                .get("main")
                .or_else(|| {
                    windows
                        .values()
                        .find(|window| window.is_focused().unwrap_or(false))
                })
                .or_else(|| windows.values().next())
            {
                let paths = file_args::existing_file_arguments(args, &cwd);
                let queued = app
                    .state::<Desktop>()
                    .initial_files
                    .lock()
                    .map(|mut pending| {
                        if let Some(waiting) = pending.get_mut(window.label()) {
                            waiting.extend(paths.clone());
                            true
                        } else {
                            false
                        }
                    })
                    .unwrap_or(false);
                if !queued && !paths.is_empty() {
                    let _ = app.emit_to(window.label(), "open-files", paths);
                }
                let _ = window.unminimize();
                let _ = window.show();
                let _ = window.set_focus();
            }
        }))
        .plugin(tauri_plugin_dialog::init())
        .setup(|app| {
            menus::install(app)?;
            if let Some(main_window) = app.get_webview_window("main") {
                let dark = window_prefers_dark(&main_window);
                dwm::apply_chrome(&main_window, dark);
            }
            app.manage(updater::Updates::default());
            app.manage(Desktop {
                engine: Engine::new(engine_path(app)),
                lifecycle: WindowLifecycle::new("main"),
                windows: AtomicU64::new(1),
                initial_files: Mutex::new(HashMap::from([(
                    "main".into(),
                    std::env::args_os()
                        .skip(1)
                        .map(PathBuf::from)
                        .filter(|path| path.exists())
                        .map(|path| path.to_string_lossy().into_owned())
                        .collect(),
                )])),
            });
            Ok(())
        })
        .on_window_event(|window, event| match event {
            tauri::WindowEvent::CloseRequested { api, .. } => {
                let desktop = window.state::<Desktop>();
                if !desktop.lifecycle.allow_close_request(window.label()) {
                    api.prevent_close();
                    let _ = window
                        .app_handle()
                        .emit_to(window.label(), "request-close", ());
                }
            }
            tauri::WindowEvent::Resized(_) => {
                let maximized = window.is_maximized().unwrap_or(false);
                let _ = window
                    .app_handle()
                    .emit_to(window.label(), "window-maximized", maximized);
            }
            tauri::WindowEvent::DragDrop(drop_event) => match drop_event {
                tauri::DragDropEvent::Enter { .. } => {
                    let _ = window
                        .app_handle()
                        .emit_to(window.label(), "drop-hover", true);
                }
                tauri::DragDropEvent::Leave => {
                    let _ = window
                        .app_handle()
                        .emit_to(window.label(), "drop-hover", false);
                }
                tauri::DragDropEvent::Drop { paths, .. } => {
                    let _ = window
                        .app_handle()
                        .emit_to(window.label(), "drop-hover", false);
                    let list: Vec<String> = paths
                        .iter()
                        .map(|p| p.to_string_lossy().into_owned())
                        .collect();
                    if !list.is_empty() {
                        let _ = window
                            .app_handle()
                            .emit_to(window.label(), "drop-files", list);
                    }
                }
                _ => {}
            },
            tauri::WindowEvent::Destroyed => {
                let desktop = window.state::<Desktop>();
                desktop.lifecycle.unregister_window(window.label());
            }
            _ => {}
        })
        .invoke_handler(tauri::generate_handler![
            media,
            choose,
            save_credential,
            new_window,
            close_window,
            toggle_menu_bar,
            startup_files,
            system_locale,
            ui_startup_options,
            set_window_theme,
            window_minimize,
            window_toggle_maximize,
            window_start_dragging,
            reveal_in_explorer,
            updater::check_update,
            updater::install_update,
            windows_integration_status,
            set_windows_path_enabled,
            set_windows_context_menu_enabled
        ])
        .run(tauri::generate_context!())
        .expect("Tag Explosion konnte nicht gestartet werden");
}
