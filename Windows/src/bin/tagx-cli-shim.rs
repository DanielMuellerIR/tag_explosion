#[path = "../install_layout.rs"]
mod install_layout;

use std::{path::PathBuf, process::Command};

fn run_cli(target: &install_layout::ResolvedLaunch) -> Result<std::process::ExitStatus, String> {
    let mut cmd = Command::new(&target.binary_path);
    cmd.args(std::env::args_os().skip(1));
    for (key, value) in install_layout::launch_environment(&target.version_dir) {
        cmd.env(key, value);
    }
    cmd.status().map_err(|err| {
        format!(
            "{} konnte nicht gestartet werden: {err}",
            target.binary_path.display()
        )
    })
}

fn main() {
    let exe = match std::env::current_exe() {
        Ok(path) => path,
        Err(err) => {
            eprintln!("tagx: Pfad nicht ermittelbar: {err}");
            std::process::exit(1);
        }
    };
    // Liegt unter `<install_root>\bin\tagx.exe` -> Stammordner ist die Eltern-Ebene.
    let install_root = exe
        .parent()
        .and_then(|bin| bin.parent())
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("."));

    let _running = install_layout::running_guard(&install_root).unwrap_or_else(|err| {
        eprintln!("{err}");
        std::process::exit(1);
    });
    let target =
        match install_layout::resolve_launch_target(&install_root, install_layout::CLI_BINARY_NAME)
        {
            Ok(resolved) => resolved,
            Err(err) => {
                eprintln!("tagx: {err}");
                std::process::exit(1);
            }
        };

    let primary_err = match run_cli(&target) {
        Ok(status) => {
            let code = status.code().unwrap_or(1);
            if install_layout::is_windows_loader_failure_code(code) {
                Some(format!("Windows-Ladefehler 0x{:08X}", code as u32))
            } else {
                // Gewöhnliche CLI-Exit-Codes unverändert durchreichen (kein Rollback!).
                std::process::exit(code);
            }
        }
        Err(err) => Some(err),
    };

    if let Some(err) = primary_err {
        if target.rolled_back_from.is_none() {
            match install_layout::rollback_to_previous(
                &install_root,
                install_layout::CLI_BINARY_NAME,
                &target.version,
            ) {
                Ok(fallback) => match run_cli(&fallback) {
                    Ok(status) => std::process::exit(status.code().unwrap_or(1)),
                    Err(fb_err) => {
                        eprintln!(
                            "tagx: Start fehlgeschlagen ({err}); Rollback auf {} ebenfalls fehlgeschlagen ({fb_err})",
                            fallback.version
                        );
                        std::process::exit(1);
                    }
                },
                Err(rb_err) => {
                    eprintln!(
                        "tagx: Start fehlgeschlagen ({err}); Rollback nicht möglich ({rb_err})"
                    );
                    std::process::exit(1);
                }
            }
        }
        eprintln!("tagx: {err}");
        std::process::exit(1);
    }
}
