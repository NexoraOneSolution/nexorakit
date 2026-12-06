//! Finds earlier NexoraOne Kit backups in a folder the user picked, so the app can ask
//! "replace it or make a new one?", and removes the old one only after the new one finished.
//!
//! Deliberately narrow: only direct sub-folders whose name starts with our own prefix, that are
//! real folders (not links), and that look like our backups can ever be removed.

use serde::Serialize;
use std::fs;
use std::path::{Path, PathBuf};
use std::time::UNIX_EPOCH;

fn prefix(kind: &str) -> Result<&'static str, String> {
    match kind {
        "migration" => Ok("NexoraOne Kit-Migration-"),
        "drivers" => Ok("NexoraOne Kit-Drivers-"),
        _ => Err("unknown backup kind".into()),
    }
}

#[derive(Serialize, Clone, Debug)]
pub struct ExistingBackup {
    pub name: String,
    pub path: String,
    pub modified: i64,
}

fn has_file_with_ext(dir: &Path, ext: &str, depth: u8) -> bool {
    let Ok(rd) = fs::read_dir(dir) else { return false };
    rd.filter_map(Result::ok).any(|e| {
        let Ok(t) = e.file_type() else { return false };
        if t.is_file() {
            e.path().extension().is_some_and(|x| x.eq_ignore_ascii_case(ext))
        } else {
            t.is_dir() && depth > 0 && has_file_with_ext(&e.path(), ext, depth - 1)
        }
    })
}

/// True when `dir` is a real folder that one of our tools wrote.
fn looks_like_ours(kind: &str, dir: &Path) -> bool {
    let Ok(meta) = fs::symlink_metadata(dir) else { return false };
    if !meta.is_dir() || meta.file_type().is_symlink() {
        return false;
    }
    match kind {
        "migration" => dir.join("migration-manifest.json").is_file(),
        "drivers" => has_file_with_ext(dir, "inf", 2),
        _ => false,
    }
}

fn valid_child_name(name: &str, prefix: &str) -> bool {
    name.starts_with(prefix) && !name.contains(['/', '\\', ':']) && !name.contains("..") && name.len() < 200
}

pub fn find(parent: &Path, kind: &str) -> Result<Vec<ExistingBackup>, String> {
    let prefix = prefix(kind)?;
    let mut out: Vec<ExistingBackup> = fs::read_dir(parent)
        .map(|rd| {
            rd.filter_map(Result::ok)
                .filter_map(|e| {
                    let name = e.file_name().to_string_lossy().to_string();
                    if !valid_child_name(&name, prefix) || !looks_like_ours(kind, &e.path()) {
                        return None;
                    }
                    let modified = e
                        .metadata()
                        .ok()
                        .and_then(|m| m.modified().ok())
                        .and_then(|m| m.duration_since(UNIX_EPOCH).ok())
                        .map(|d| d.as_secs() as i64)
                        .unwrap_or(0);
                    Some(ExistingBackup { path: e.path().display().to_string(), name, modified })
                })
                .collect()
        })
        .unwrap_or_default();
    out.sort_by_key(|b| std::cmp::Reverse(b.modified));
    Ok(out)
}

pub fn remove(parent: &Path, kind: &str, name: &str) -> Result<(), String> {
    let prefix = prefix(kind)?;
    if !valid_child_name(name, prefix) {
        return Err("That is not a NexoraOne Kit backup folder.".into());
    }
    let dir: PathBuf = parent.join(name);
    if !looks_like_ours(kind, &dir) {
        return Err("That folder does not look like a NexoraOne Kit backup, so it was left alone.".into());
    }
    fs::remove_dir_all(&dir).map_err(|e| format!("Could not remove the old backup {}: {e}", dir.display()))
}

/// Where PC backups go without asking: the folder the user chose in the app, or
/// `<user folder>/NexoraOne Kit Backups` (outside Documents, Desktop and the other folders a
/// migration pack copies, so a pack never ends up copying itself). Creates it if needed.
#[tauri::command]
pub fn backup_folder(app: tauri::AppHandle, chosen: Option<String>) -> Result<String, String> {
    use tauri::Manager;
    let dir = match chosen.map(|c| c.trim().to_string()).filter(|c| !c.is_empty()) {
        Some(c) => PathBuf::from(c),
        None => app
            .path()
            .home_dir()
            .map_err(|e| format!("Could not find your user folder: {e}"))?
            .join("NexoraOne Kit Backups"),
    };
    fs::create_dir_all(&dir).map_err(|e| format!("Could not create {}: {e}", dir.display()))?;
    Ok(dir.to_string_lossy().into_owned())
}

#[tauri::command]
pub fn find_existing_backups(parent: String, kind: String) -> Result<Vec<ExistingBackup>, String> {
    find(Path::new(&parent), &kind)
}

#[tauri::command]
pub fn remove_old_backup(parent: String, kind: String, name: String) -> Result<(), String> {
    remove(Path::new(&parent), &kind, &name)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_our_folders_are_found_or_removed() {
        let root = std::env::temp_dir().join(format!("nxk-existing-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let ours = root.join("NexoraOne Kit-Migration-2026-12-01");
        fs::create_dir_all(&ours).unwrap();
        fs::write(ours.join("migration-manifest.json"), "{}").unwrap();
        let lookalike = root.join("NexoraOne Kit-Migration-fake");
        fs::create_dir_all(&lookalike).unwrap();
        fs::create_dir_all(root.join("Holiday photos")).unwrap();

        let found = find(&root, "migration").unwrap();
        assert_eq!(found.len(), 1);
        assert_eq!(found[0].name, "NexoraOne Kit-Migration-2026-12-01");

        assert!(remove(&root, "migration", "Holiday photos").is_err());
        assert!(remove(&root, "migration", "NexoraOne Kit-Migration-fake").is_err());
        assert!(remove(&root, "migration", "NexoraOne Kit-Migration-../x").is_err());
        assert!(remove(&root, "other", "NexoraOne Kit-Migration-2026-12-01").is_err());
        assert!(lookalike.exists());
        remove(&root, "migration", "NexoraOne Kit-Migration-2026-12-01").unwrap();
        assert!(!ours.exists());
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn driver_backups_need_inf_files() {
        let root = std::env::temp_dir().join(format!("nxk-existing-drv-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let d = root.join("NexoraOne Kit-Drivers-2026-12-01").join("oem1.inf_amd64");
        fs::create_dir_all(&d).unwrap();
        fs::write(d.join("oem1.INF"), "").unwrap();
        fs::create_dir_all(root.join("NexoraOne Kit-Drivers-empty")).unwrap();
        let found = find(&root, "drivers").unwrap();
        assert_eq!(found.len(), 1);
        let _ = fs::remove_dir_all(&root);
    }
}
