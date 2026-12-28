//! Vollständige Windows-Pakete prüfen und unveränderte Altversionen entfernen.
use crate::install_layout::package_files::{reserve, Package};
use crate::install_layout::*;
use sha2::{Digest, Sha256};
use std::collections::BTreeMap;
use std::fs;
#[cfg(test)]
use std::fs::File;
use std::io::{self, Read};
use std::path::Path;

const INVENTORY: &str = ".tagx-files.json";

fn version(name: &str) -> Option<[u32; 3]> {
    if !is_safe_version_segment(name) {
        return None;
    }
    let mut parts = name.split('.');
    let result = [
        parts.next()?.parse().ok()?,
        parts.next()?.parse().ok()?,
        parts.next()?.parse().ok()?,
    ];
    (parts.next().is_none()).then_some(result)
}

impl Package {
    fn check(
        &mut self,
        root: &Path,
        folder: &Path,
        hashes: &mut BTreeMap<String, String>,
        depth: u8,
        remove: bool,
    ) -> Option<()> {
        if depth > 48 {
            return None;
        }
        for item in fs::read_dir(folder).ok()? {
            let item = item.ok()?;
            let path = item.path();
            let relative = path.strip_prefix(root).ok()?.to_str()?.replace('\\', "/");
            if relative == INVENTORY {
                continue;
            }
            if item.file_type().ok()?.is_dir() {
                let prefix = format!("{relative}/");
                if !hashes.keys().any(|key| key.starts_with(&prefix)) {
                    return None;
                }
                self.folders.push(reserve(&path, true, remove)?);
                self.check(root, &path, hashes, depth + 1, remove)?;
            } else {
                let expected = hashes.remove(&relative)?;
                let mut file = reserve(&path, false, remove)?;
                let mut digest = Sha256::new();
                io::copy(&mut file, &mut digest).ok()?;
                if format!("{:x}", digest.finalize()) != expected {
                    return None;
                }
                self.files.push(file);
            }
        }
        Some(())
    }
}

fn checked_package(folder: &Path, name: &str, remove: bool) -> Option<(Package, Vec<u8>)> {
    let mut package = Package::default();
    package.folders.push(reserve(folder, true, remove)?);
    let mut receipt = reserve(&folder.join(INVENTORY), false, remove)?;
    if receipt.metadata().ok()?.len() > 4 * 1024 * 1024 {
        return None;
    }
    let mut contents = Vec::new();
    receipt.read_to_end(&mut contents).ok()?;
    let mut hashes: BTreeMap<String, String> = serde_json::from_slice(&contents).ok()?;
    let marker = format!("{:x}", Sha256::digest(format!("{name}\n")));
    if hashes.get(VERSION_MARKER_FILE) != Some(&marker)
        || ![GUI_BINARY_NAME, CLI_BINARY_NAME, ENGINE_BINARY_NAME]
            .iter()
            .all(|key| hashes.contains_key(*key))
    {
        return None;
    }
    package.check(folder, folder, &mut hashes, 0, remove)?;
    if !hashes.is_empty() {
        return None;
    }
    package.files.push(receipt);

    Some((package, contents))
}

fn retire(folder: &Path, name: &str) -> Option<()> {
    checked_package(folder, name, true)?.0.remove()
}

/// Setup hält die Wartungssperre. Nach einem Abbruch kann es einen bereits
/// veröffentlichten Baum erneut verwenden, wenn er exakt zum neuen Payload gehört.
pub(super) fn publish_and_activate(
    root: &Path,
    name: &str,
    staged_name: &str,
    timestamp: Option<String>,
) -> Result<CurrentPointer, String> {
    if staged_name.is_empty()
        || !staged_name
            .bytes()
            .all(|byte| byte.is_ascii_alphanumeric() || matches!(byte, b'-' | b'.'))
        || staged_name.contains("..")
        || staged_name.starts_with('.')
        || staged_name.ends_with('.')
        || is_safe_version_segment(staged_name)
    {
        return Err("Ungültiger temporärer Versionsordner".into());
    }
    let destination = version_dir(root, name)?;
    let versions = root.join(VERSIONS_DIR);
    let staged = versions.join(staged_name);
    let _root = reserve(root, true, false).ok_or("Unsicherer Installationsordner")?;
    let _versions = reserve(&versions, true, false).ok_or("Unsicherer Versionsordner")?;
    if root
        .join(CURRENT_POINTER_FILE)
        .try_exists()
        .map_err(|error| error.to_string())?
    {
        read_current_pointer(root)?;
    }
    let (incoming, inventory) = checked_package(&staged, name, false)
        .ok_or("Das bereitgestellte Paket ist unvollständig")?;
    if !destination
        .try_exists()
        .map_err(|error| error.to_string())?
    {
        // Windows lässt den Ordnerwechsel mit geöffneten Paketdateien nicht zu.
        drop(incoming);
        fs::rename(&staged, &destination).map_err(|error| error.to_string())?;
    }
    let (published, published_inventory) = checked_package(&destination, name, false)
        .ok_or("Vorhandener Versionsordner ist unvollständig oder wurde verändert")?;
    if inventory != published_inventory {
        return Err("Vorhandene Version enthält andere Paketdateien".into());
    }
    let pointer = activate_staged_version(root, name, timestamp)?;
    drop(published);
    Ok(pointer)
}

pub(super) fn old_packages(root: &Path) -> Option<()> {
    let _root = reserve(root, true, false)?;
    let exclusive = lock_file(root, ".tagx-running.lock").ok()?;
    exclusive.try_lock().ok()?;
    let expected = read_current_pointer(root).ok()?;
    let current = version(&expected.current)?;
    let previous = expected.previous.as_deref()?;
    let cutoff = version(previous)?;
    if cutoff >= current {
        return None;
    }
    if fs::read_to_string(root.join(INSTALL_MARKER_FILE))
        .ok()?
        .trim_end()
        != "tag-explosion-install-v1"
    {
        return None;
    }
    let versions = root.join(VERSIONS_DIR);
    let _versions = reserve(&versions, true, false)?;
    for keep in [&expected.current[..], previous] {
        let folder = versions.join(keep);
        let _dir = reserve(&folder, true, false)?;
        if ![GUI_BINARY_NAME, CLI_BINARY_NAME, ENGINE_BINARY_NAME]
            .iter()
            .all(|name| folder.join(name).is_file())
        {
            return None;
        }
    }
    for entry in fs::read_dir(&versions).ok()? {
        let entry = entry.ok()?;
        let name = entry.file_name();
        let Some(name) = name.to_str() else {
            continue;
        };
        if version(name).is_some_and(|v| v < cutoff) {
            let _ = retire(&entry.path(), name);
        }
    }
    Some(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;
    use std::process::{Command, Stdio};

    fn seed(root: &Path, name: &str) -> std::path::PathBuf {
        let dir = version_dir(root, name).unwrap();
        fs::create_dir_all(dir.join("legal")).unwrap();
        let mut hashes = BTreeMap::new();
        for file in [
            GUI_BINARY_NAME,
            CLI_BINARY_NAME,
            ENGINE_BINARY_NAME,
            VERSION_MARKER_FILE,
            "legal/OFL.txt",
        ] {
            let path = dir.join(file);
            if file == CLI_BINARY_NAME && name == "1.0.0" {
                fs::copy(std::env::current_exe().unwrap(), &path).unwrap();
            } else {
                fs::write(&path, format!("{name}\n")).unwrap();
            }
            hashes.insert(
                file,
                format!("{:x}", Sha256::digest(fs::read(path).unwrap())),
            );
        }
        fs::write(dir.join(INVENTORY), serde_json::to_vec(&hashes).unwrap()).unwrap();
        dir
    }

    fn install(root: &Path) -> CurrentPointer {
        fs::write(root.join(INSTALL_MARKER_FILE), "tag-explosion-install-v1\n").unwrap();
        seed(root, "1.1.0");
        activate_staged_version(root, "1.1.0", None).unwrap();
        seed(root, "1.2.0");
        activate_staged_version(root, "1.2.0", None).unwrap()
    }

    #[test]
    fn resumes_after_publish_and_rejects_missing_inventory_members() {
        let tmp = tempfile::tempdir().unwrap();
        let root = tmp.path();
        fs::write(root.join(INSTALL_MARKER_FILE), "tag-explosion-install-v1\n").unwrap();
        let published = seed(root, "1.1.0");
        let stage = root.join(VERSIONS_DIR).join("ns1.tmp");
        fs::rename(&published, &stage).unwrap();
        fs::remove_file(stage.join("legal/OFL.txt")).unwrap();
        assert!(publish_and_activate(root, "1.1.0", "ns1.tmp", None).is_err());
        assert!(!published.exists() && !root.join(CURRENT_POINTER_FILE).exists());
        fs::write(stage.join("legal/OFL.txt"), b"1.1.0\n").unwrap();
        // Abbruch nach Veröffentlichung: Der zweite Entpackbaum ist vollständig.
        fs::rename(stage, &published).unwrap();
        let receipt = fs::read(published.join(INVENTORY)).unwrap();
        let stage = root.join(VERSIONS_DIR).join("ns2.tmp");
        fs::create_dir_all(stage.join("legal")).unwrap();
        for file in [
            GUI_BINARY_NAME,
            CLI_BINARY_NAME,
            ENGINE_BINARY_NAME,
            VERSION_MARKER_FILE,
            "legal/OFL.txt",
        ] {
            fs::copy(published.join(file), stage.join(file)).unwrap();
        }
        fs::write(stage.join(INVENTORY), receipt).unwrap();
        assert_eq!(
            publish_and_activate(root, "1.1.0", "ns2.tmp", None)
                .unwrap()
                .current,
            "1.1.0"
        );
        assert!(published.join("legal/OFL.txt").is_file());
    }

    #[test]
    fn only_removes_verified_older_packages_with_no_active_sessions() {
        let tmp = tempfile::tempdir().unwrap();
        let root = tmp.path();
        let pointer = install(root);
        let old = seed(root, "1.0.0");
        let later = seed(root, "1.3.0");
        let legacy = seed(root, "0.9.9");
        fs::remove_file(legacy.join(INVENTORY)).unwrap();
        let changed = seed(root, "0.9.8");
        fs::write(changed.join("legal/OFL.txt"), b"0.9.7\n").unwrap();
        let extra = seed(root, "0.9.7");
        fs::write(extra.join("local.ini"), b"private").unwrap();
        let stream = seed(root, "0.9.6");
        fs::write(stream.join("legal/OFL.txt:private"), b"extra").unwrap();
        let linked = seed(root, "0.9.5");
        fs::hard_link(linked.join(GUI_BINARY_NAME), root.join("extra.exe")).unwrap();

        let redirected = seed(root, "0.9.4");
        let external = root.join("external");
        fs::rename(redirected.join("legal"), &external).unwrap();
        assert!(Command::new("cmd.exe")
            .args(["/d", "/c", "mklink", "/J"])
            .arg(redirected.join("legal"))
            .arg(&external)
            .stdout(Stdio::null())
            .status()
            .unwrap()
            .success());

        let session = running_guard(root).unwrap();
        assert!(old_packages(root).is_none());
        assert!(old.join(GUI_BINARY_NAME).exists());
        drop(session);
        let busy = File::open(old.join("legal/OFL.txt")).unwrap();
        old_packages(root).unwrap();
        assert!(old.join(GUI_BINARY_NAME).exists());
        drop(busy);
        old_packages(root).unwrap();
        assert!(!old.exists());
        for keep in [later, legacy, changed, extra, stream, linked] {
            assert!(keep.join(GUI_BINARY_NAME).exists(), "{}", keep.display());
        }
        assert!(redirected.join(GUI_BINARY_NAME).exists());
        assert!(external.join("OFL.txt").is_file());
        assert_eq!(read_current_pointer(root).unwrap(), pointer);
        fs::remove_file(version_dir(root, "1.2.0").unwrap().join(GUI_BINARY_NAME)).unwrap();
        resolve_launch_target(root, GUI_BINARY_NAME).unwrap();
        assert_eq!(read_current_pointer(root).unwrap().current, "1.1.0");
        assert!(old_packages(root).is_none());
    }

    #[test]
    fn mapped_executable_preserves_the_whole_package() {
        // Im Testprozess unter dem Namen der alten CLI auf die Freigabe warten.
        if std::env::var_os("TAGX_TEST_WAIT_FOR_PARENT").is_some() {
            std::io::stdin().read_exact(&mut [0]).unwrap();
            return;
        }
        let tmp = tempfile::tempdir().unwrap();
        let root = tmp.path();
        install(root);
        let old = seed(root, "1.0.0");
        let mut child = Command::new(old.join(CLI_BINARY_NAME))
            .args([
                "--exact",
                "retire::tests::mapped_executable_preserves_the_whole_package",
            ])
            .env("TAGX_TEST_WAIT_FOR_PARENT", "1")
            .stdin(Stdio::piped())
            .stdout(Stdio::null())
            .spawn()
            .unwrap();
        let result = old_packages(root);
        assert!(child.try_wait().unwrap().is_none());
        child.stdin.take().unwrap().write_all(b"x").unwrap();
        assert!(child.wait().unwrap().success());
        result.unwrap();
        assert!(old.join("legal/OFL.txt").is_file());
        assert!(old.join(GUI_BINARY_NAME).is_file());
        // Die x64-Emulation unter Windows ARM64 kann die Abbildung nach
        // Prozessende noch kurz halten. Erst die Freigabe der EXE abwarten.
        let deadline = std::time::Instant::now() + std::time::Duration::from_secs(20);
        while reserve(&old.join(CLI_BINARY_NAME), false, true).is_none() {
            assert!(std::time::Instant::now() < deadline, "CLI bleibt gesperrt");
            std::thread::sleep(std::time::Duration::from_millis(100));
        }
        old_packages(root).unwrap();
        assert!(!old.exists());
    }
}
