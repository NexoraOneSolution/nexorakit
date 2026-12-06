//! Official-build checks.
//!
//! - Engine files: the SHA-256 of every bundled engine file is compiled into this (signed)
//!   binary by build.rs. Before the engine runs, the files on disk are compared with that list,
//!   so a changed, missing or added script stops the task instead of running.
//! - Windows code signature: the app reports whether its own executable carries a valid
//!   Authenticode signature, and who signed it.
//!
//! Updates are protected separately: the Tauri updater only installs packages signed with the
//! minisign key pinned in tauri.conf.json, over HTTPS.

use serde::Serialize;
use sha2::{Digest, Sha256};
use std::collections::HashSet;
use std::fmt::Write as _;
use std::fs;
use std::path::Path;

include!(concat!(env!("OUT_DIR"), "/engine_manifest.rs"));

/// File types that can run code. An extra one of these inside the engine folder is a red flag.
const SCRIPT_EXTENSIONS: &[&str] = &["ps1", "psm1", "psd1", "ps1xml", "sh", "cmd", "bat", "exe", "dll", "vbs", "js"];

#[derive(Serialize, Clone, Debug, Default)]
pub struct EngineCheck {
    pub ok: bool,
    pub checked: usize,
    /// Human-readable problems such as "changed: src/Main.ps1". Empty when ok.
    pub problems: Vec<String>,
}

#[derive(Serialize, Clone, Debug)]
pub struct SignatureInfo {
    /// Authenticode status: Valid, NotSigned, HashMismatch, NotTrusted, ... or Unknown.
    pub status: String,
    pub signer: String,
}

#[derive(Serialize, Clone, Debug)]
#[serde(rename_all = "camelCase")]
pub struct BuildStatus {
    pub engine: EngineCheck,
    /// Windows only; None elsewhere.
    pub signature: Option<SignatureInfo>,
    /// Development builds skip enforcement.
    pub dev_build: bool,
}

fn sha256_hex(bytes: &[u8]) -> String {
    Sha256::digest(bytes).iter().fold(String::new(), |mut s, b| {
        let _ = write!(s, "{b:02x}");
        s
    })
}

/// Compares `root` (the `<resources>/engine` folder) with `manifest`.
pub fn verify_against(root: &Path, manifest: &[(&str, &str)]) -> EngineCheck {
    let mut problems = Vec::new();
    for (rel, want) in manifest {
        match fs::read(root.join(rel)) {
            Ok(bytes) if sha256_hex(&bytes) == *want => {}
            Ok(_) => problems.push(format!("changed: {rel}")),
            Err(_) => problems.push(format!("missing: {rel}")),
        }
    }
    let known: HashSet<&str> = manifest.iter().map(|(rel, _)| *rel).collect();
    let mut extra = Vec::new();
    find_unexpected_scripts(root, root, &known, &mut extra);
    extra.sort();
    problems.extend(extra.into_iter().map(|rel| format!("unexpected: {rel}")));
    EngineCheck { ok: problems.is_empty(), checked: manifest.len(), problems }
}

fn find_unexpected_scripts(root: &Path, dir: &Path, known: &HashSet<&str>, out: &mut Vec<String>) {
    let Ok(entries) = fs::read_dir(dir) else { return };
    for entry in entries.flatten() {
        let path = entry.path();
        if path.is_dir() {
            find_unexpected_scripts(root, &path, known, out);
            continue;
        }
        let ext = path.extension().and_then(|e| e.to_str()).unwrap_or("").to_ascii_lowercase();
        if !SCRIPT_EXTENSIONS.contains(&ext.as_str()) {
            continue;
        }
        if let Ok(rel) = path.strip_prefix(root) {
            let rel = rel.to_string_lossy().replace('\\', "/");
            if !known.contains(rel.as_str()) {
                out.push(rel);
            }
        }
    }
}

/// Checks the installed engine against the list compiled into this binary.
pub fn verify_engine(root: &Path) -> EngineCheck {
    verify_against(root, ENGINE_FILES)
}

/// Error text shown when the engine was changed after installation.
pub fn tamper_message(check: &EngineCheck) -> String {
    let first: Vec<&str> = check.problems.iter().take(3).map(String::as_str).collect();
    format!(
        "NexoraOne Kit stopped this task because its own files were changed after installation ({}). \
         Reinstall the official version from https://nexorakit.nexoraonesolution.com.",
        first.join(", ")
    )
}

/// Reads the Authenticode signature of this executable (Windows only).
#[cfg(windows)]
pub fn own_signature() -> Option<SignatureInfo> {
    use std::os::windows::process::CommandExt;
    use std::process::Command;
    const CREATE_NO_WINDOW: u32 = 0x0800_0000;

    let exe = std::env::current_exe().ok()?;
    let root = std::env::var("SystemRoot").unwrap_or_else(|_| String::from(r"C:\Windows"));
    // The path is passed through an environment variable, never pasted into the script.
    let script = "$s = Get-AuthenticodeSignature -LiteralPath $env:NXK_SELF_EXE; \
                  $n = ''; if ($s.SignerCertificate) { $n = $s.SignerCertificate.GetNameInfo('SimpleName', $false) }; \
                  Write-Output (\"{0}|{1}\" -f $s.Status, $n)";
    let out = Command::new(format!(r"{root}\System32\WindowsPowerShell\v1.0\powershell.exe"))
        .args(["-NoProfile", "-NonInteractive", "-Command", script])
        .env("NXK_SELF_EXE", exe)
        .creation_flags(CREATE_NO_WINDOW)
        .output()
        .ok()?;
    let text = String::from_utf8_lossy(&out.stdout);
    let line = text.lines().map(str::trim).find(|l| l.contains('|'))?;
    let (status, signer) = line.split_once('|')?;
    Some(SignatureInfo { status: status.trim().to_string(), signer: signer.trim().to_string() })
}

#[cfg(not(windows))]
pub fn own_signature() -> Option<SignatureInfo> {
    None
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::PathBuf;

    fn temp_engine(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("nxk-integrity-{name}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(dir.join("src")).unwrap();
        fs::write(dir.join("src/Main.ps1"), b"Write-Output 'hi'").unwrap();
        fs::write(dir.join("VERSION"), b"1.0.0").unwrap();
        dir
    }

    fn manifest_for(dir: &Path) -> Vec<(String, String)> {
        ["src/Main.ps1", "VERSION"]
            .iter()
            .map(|rel| (rel.to_string(), sha256_hex(&fs::read(dir.join(rel)).unwrap())))
            .collect()
    }

    fn check(dir: &Path, m: &[(String, String)]) -> EngineCheck {
        let refs: Vec<(&str, &str)> = m.iter().map(|(a, b)| (a.as_str(), b.as_str())).collect();
        verify_against(dir, &refs)
    }

    #[test]
    fn untouched_engine_passes() {
        let dir = temp_engine("ok");
        let m = manifest_for(&dir);
        let c = check(&dir, &m);
        assert!(c.ok, "{:?}", c.problems);
        assert_eq!(c.checked, 2);
        let _ = fs::remove_dir_all(dir);
    }

    #[test]
    fn changed_missing_and_added_scripts_fail() {
        let dir = temp_engine("bad");
        let m = manifest_for(&dir);
        fs::write(dir.join("src/Main.ps1"), b"Invoke-Evil").unwrap();
        fs::remove_file(dir.join("VERSION")).unwrap();
        fs::write(dir.join("src/Extra.psm1"), b"x").unwrap();
        fs::write(dir.join("src/notes.txt"), b"data files are not code").unwrap();
        let c = check(&dir, &m);
        assert!(!c.ok);
        assert_eq!(c.problems, vec!["changed: src/Main.ps1", "missing: VERSION", "unexpected: src/Extra.psm1"]);
        assert!(tamper_message(&c).contains("changed: src/Main.ps1"));
        let _ = fs::remove_dir_all(dir);
    }

    #[test]
    fn compiled_manifest_covers_the_engine_entry_points() {
        let names: Vec<&str> = ENGINE_FILES.iter().map(|(rel, _)| *rel).collect();
        for required in ["src/Main.ps1", "src/AppBridge.ps1", "get.sh", "VERSION", "catalog/apps.json"] {
            assert!(names.contains(&required), "{required} missing from the engine manifest");
        }
        assert!(ENGINE_FILES.iter().all(|(_, h)| h.len() == 64));
    }
}
