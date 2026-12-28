#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

#[path = "../install_layout.rs"]
mod install_layout;
#[cfg(windows)]
#[path = "../retire.rs"]
mod retire;
#[path = "../windows_integration.rs"]
mod windows_integration;

use std::{
    path::{Path, PathBuf},
    process::{Child, Command},
    thread,
    time::Duration,
};

fn handle_nsis_op(install_root: &Path, args: &[String]) -> Option<Result<(), String>> {
    let op = args.first()?.as_str();
    let install_root = if matches!(
        op,
        "--nsis-uninstall-owned"
            | "--nsis-uninstall-finalize"
            | "--nsis-path-remove"
            | "--nsis-context-menu-remove"
    ) {
        args.get(1).map_or(install_root, Path::new)
    } else {
        install_root
    };
    match op {
        "--nsis-activate" => {
            let version = args.get(1).map(String::as_str).unwrap_or("");
            let ts = args.get(2).cloned();
            #[cfg(windows)]
            let activated = retire::publish_and_activate(
                install_root,
                version,
                args.get(3).map_or("", String::as_str),
                ts,
            );
            #[cfg(not(windows))]
            let activated = install_layout::activate_staged_version(install_root, version, ts);
            #[cfg(windows)]
            if activated.is_ok() {
                let _ = retire::old_packages(install_root);
            }
            Some(activated.map(|_| ()))
        }
        "--nsis-path-add" => Some(
            windows_integration::set_path_enabled_for(&install_root.join("bin"), true).map(|_| ()),
        ),
        "--nsis-path-remove" => Some(
            windows_integration::set_path_enabled_for(&install_root.join("bin"), false).map(|_| ()),
        ),
        "--nsis-context-menu-add" => Some(
            windows_integration::set_context_menu_enabled_for(
                &install_root.join("launcher.exe"),
                true,
            )
            .map(|_| ()),
        ),
        "--nsis-context-menu-remove" => Some(
            windows_integration::set_context_menu_enabled_for(
                &install_root.join("launcher.exe"),
                false,
            )
            .map(|_| ()),
        ),
        "--nsis-uninstall-owned" => {
            Some(install_layout::remove_owned_version_dirs(install_root).map(|_| ()))
        }
        #[cfg(windows)]
        "--nsis-uninstall-finalize" => Some(install_layout::remove_install_metadata(install_root)),
        _ => None,
    }
}

fn spawn_gui(target: &install_layout::ResolvedLaunch) -> Result<Child, String> {
    let mut cmd = Command::new(&target.binary_path);
    // Erst- und Zweitstart müssen dieselben Dateien aus dem Aufrufordner öffnen.
    let args = tag_explosion_desktop_core::file_args::existing_file_arguments(
        std::env::args().collect(),
        &std::env::current_dir()
            .map_err(|e| e.to_string())?
            .to_string_lossy(),
    );
    cmd.args(args);
    cmd.current_dir(&target.version_dir);
    for (key, value) in install_layout::launch_environment(&target.version_dir) {
        cmd.env(key, value);
    }
    cmd.spawn().map_err(|err| {
        format!(
            "{} konnte nicht gestartet werden: {err}",
            target.binary_path.display()
        )
    })
}

/// Prüft kurz nach dem Start, ob Windows das Programm sofort mit einem Loader-Fehler
/// (fehlende DLL / beschädigte PE) abgebrochen hat.
fn failed_immediately_with_loader_error(child: &mut Child) -> Option<i32> {
    for _ in 0..8 {
        match child.try_wait() {
            Ok(Some(status)) => {
                if let Some(code) = status.code() {
                    if install_layout::is_windows_loader_failure_code(code) {
                        return Some(code);
                    }
                }
                return None;
            }
            Ok(None) => thread::sleep(Duration::from_millis(50)),
            Err(_) => return None,
        }
    }
    None
}

fn main() {
    let exe = match std::env::current_exe() {
        Ok(path) => path,
        Err(err) => {
            eprintln!("Tag Explosion Launcher: Pfad nicht ermittelbar: {err}");
            std::process::exit(1);
        }
    };
    let install_root = exe
        .parent()
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("."));

    // Interne NSIS-Installations-/Deinstallationsaktionen ohne PowerShell-Quoting.
    let string_args: Vec<String> = std::env::args().skip(1).collect();
    if let Some(result) = handle_nsis_op(&install_root, &string_args) {
        if let Err(err) = result {
            eprintln!("Tag Explosion Launcher (NSIS): {err}");
            if string_args[0] == "--nsis-activate" {
                std::process::exit(42);
            }
            std::process::exit(1);
        }
        return;
    }

    // Während eines In-App-Updates ist die alte GUI noch aktiv. Der nächste
    // Start holt die Altversionsbereinigung vor der gemeinsamen Sperre nach.
    #[cfg(windows)]
    let _ = retire::old_packages(&install_root);
    let _running = install_layout::running_guard(&install_root).unwrap_or_else(|err| {
        eprintln!("{err}");
        std::process::exit(1);
    });
    let target =
        match install_layout::resolve_launch_target(&install_root, install_layout::GUI_BINARY_NAME)
        {
            Ok(resolved) => resolved,
            Err(err) => {
                eprintln!("Tag Explosion Launcher: {err}");
                std::process::exit(1);
            }
        };

    let launch_err = match spawn_gui(&target) {
        Ok(mut child) => {
            if let Some(loader_code) = failed_immediately_with_loader_error(&mut child) {
                Some(format!("Windows-Ladefehler 0x{:08X}", loader_code as u32))
            } else {
                None
            }
        }
        Err(err) => Some(err),
    };

    if let Some(primary_err) = launch_err {
        // Einmaliger automatischer Rollback auf `previous` bei eindeutigem Start-/Ladefehler.
        if target.rolled_back_from.is_none() {
            match install_layout::rollback_to_previous(
                &install_root,
                install_layout::GUI_BINARY_NAME,
                &target.version,
            ) {
                Ok(fallback) => match spawn_gui(&fallback) {
                    Ok(_) => return,
                    Err(fb_err) => {
                        eprintln!(
                            "Tag Explosion Launcher: Start fehlgeschlagen ({primary_err}); Rollback auf {} ebenfalls fehlgeschlagen ({fb_err})",
                            fallback.version
                        );
                        std::process::exit(1);
                    }
                },
                Err(rb_err) => {
                    eprintln!(
                        "Tag Explosion Launcher: Start fehlgeschlagen ({primary_err}); Rollback nicht möglich ({rb_err})"
                    );
                    std::process::exit(1);
                }
            }
        }
        eprintln!("Tag Explosion Launcher: {primary_err}");
        std::process::exit(1);
    }
}
