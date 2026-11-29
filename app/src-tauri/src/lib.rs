use serde::{Deserialize, Serialize};
use std::io::{BufRead, BufReader};
use std::path::PathBuf;
use std::process::{Command, Stdio};
use tauri::{AppHandle, Emitter, Manager};

#[derive(Serialize, Deserialize, Clone, Debug)]
pub struct PlatformInfo {
    pub os: String,
    pub arch: String,
}

#[derive(Serialize, Deserialize, Clone, Debug)]
pub struct EngineEvent {
    #[serde(rename = "type")]
    pub event_type: String,
    pub step: String,
    #[serde(rename = "appId")]
    pub app_id: String,
    pub status: String,
    pub progress: u8,
    pub message: String,
}

pub fn is_allowed_action(action: &str) -> bool {
    matches!(
        action,
        "detect" | "install-preset" | "install-apps" | "update-all" | "cleanup" | "report"
    )
}

/// Resolves an engine file bundled under `<resource_dir>/engine/`.
/// Release builds ONLY use the bundled copy, never a path relative to the
/// working directory (which could point at a planted script).
fn resolve_engine_script(app: &AppHandle, rel: &str) -> Result<PathBuf, String> {
    if let Ok(res_dir) = app.path().resource_dir() {
        let candidate = res_dir.join("engine").join(rel);
        if candidate.is_file() {
            return Ok(candidate);
        }
    }
    if cfg!(debug_assertions) {
        // `tauri dev`: the repo root is two levels above src-tauri (compile-time path, not the CWD).
        let dev_candidate = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("..").join("..").join(rel);
        if dev_candidate.is_file() {
            return dev_candidate.canonicalize().map_err(|e| e.to_string());
        }
    }
    Err(format!("Engine file not found in app resources: engine/{rel}"))
}

/// Allowlisted argument formats for engine actions.
pub fn is_valid_engine_arg(action: &str, arg: &str) -> bool {
    let ok_chars = |extra: &str| {
        !arg.is_empty()
            && arg
                .chars()
                .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '-' || extra.contains(c))
    };
    match action {
        "install-preset" => arg.len() <= 40 && ok_chars(""),
        "install-apps" => arg.len() <= 2000 && ok_chars(".,"),
        _ => true,
    }
}

fn powershell_exe() -> String {
    let root = std::env::var("SystemRoot").unwrap_or_else(|_| String::from(r"C:\Windows"));
    format!(r"{root}\System32\WindowsPowerShell\v1.0\powershell.exe")
}

#[tauri::command]
pub fn get_platform_info() -> PlatformInfo {
    PlatformInfo {
        os: std::env::consts::OS.to_string(),
        arch: std::env::consts::ARCH.to_string(),
    }
}

#[tauri::command]
pub async fn run_engine_action(
    app: AppHandle,
    action: String,
    arg: Option<String>,
) -> Result<(), String> {
    if !is_allowed_action(&action) {
        return Err(format!("Disallowed engine action: {action}"));
    }

    let script_rel = if cfg!(target_os = "windows") {
        "src/Main.ps1"
    } else {
        "get.sh"
    };
    if let Some(a) = arg.as_deref() {
        if !is_valid_engine_arg(&action, a) {
            return Err(format!("Invalid argument for {action}"));
        }
    }
    let script_path = resolve_engine_script(&app, script_rel)?;
    let script_str = script_path.to_string_lossy().to_string();
    let engine_dir = script_path
        .parent()
        .map(|p| p.to_path_buf())
        .unwrap_or_else(|| PathBuf::from("."));

    std::thread::spawn(move || {
        let mut cmd = if cfg!(target_os = "windows") {
            let mut c = Command::new(powershell_exe());
            c.args(["-NoProfile", "-ExecutionPolicy", "Bypass", "-File", &script_str, "-Json"]);
            match action.as_str() {
                "install-preset" => {
                    if let Some(p) = arg.as_deref() { c.args(["-Preset", p]); }
                }
                "install-apps" => {
                    if let Some(a) = arg.as_deref() { c.args(["-Apps", a]); }
                }
                other => { c.args(["-Action", other]); }
            }
            c
        } else {
            let mut c = Command::new("sh");
            c.args([&script_str, "-Json"]);
            match action.as_str() {
                "install-preset" => {
                    if let Some(p) = arg.as_deref() { c.args(["-Preset", p]); }
                }
                "install-apps" => {
                    if let Some(a) = arg.as_deref() { c.args(["-Apps", a]); }
                }
                other => { c.args(["-Action", other]); }
            }
            c
        };

        cmd.current_dir(&engine_dir);
        cmd.stdout(Stdio::piped()).stderr(Stdio::null());

        match cmd.spawn() {
            Ok(mut child) => {
                if let Some(stdout) = child.stdout.take() {
                    let reader = BufReader::new(stdout);
                    for line in reader.lines().map_while(Result::ok) {
                        if let Ok(ev) = serde_json::from_str::<EngineEvent>(&line) {
                            let _ = app.emit("engine-event", ev);
                        }
                    }
                }
                if let Ok(status) = child.wait() {
                    if !status.success() {
                        let _ = app.emit("engine-event", EngineEvent {
                            event_type: "error".into(),
                            step: action.clone(),
                            app_id: String::new(),
                            status: "Failed".into(),
                            progress: 100,
                            message: format!("Engine exited with status: {status}"),
                        });
                    }
                }
            }
            Err(e) => {
                let _ = app.emit("engine-event", EngineEvent {
                    event_type: "error".into(),
                    step: action,
                    app_id: String::new(),
                    status: "Failed".into(),
                    progress: 100,
                    message: format!("Failed to launch engine: {e}"),
                });
            }
        }
    });

    Ok(())
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .plugin(tauri_plugin_updater::Builder::new().build())
        .invoke_handler(tauri::generate_handler![get_platform_info, run_engine_action])
        .run(tauri::generate_context!())
        .expect("error while running NexoraKit Tauri application");
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_allowlist_blocks_arbitrary_commands() {
        assert!(is_allowed_action("detect"));
        assert!(is_allowed_action("install-preset"));
        assert!(!is_allowed_action("rm -rf /"));
        assert!(!is_allowed_action("arbitrary-shell"));
    }

    #[test]
    fn test_engine_args_are_validated() {
        assert!(is_valid_engine_arg("install-preset", "office"));
        assert!(!is_valid_engine_arg("install-preset", "office; calc"));
        assert!(!is_valid_engine_arg("install-preset", "-Command x"));
        assert!(is_valid_engine_arg("install-apps", "7zip,vlc,google.chrome"));
        assert!(!is_valid_engine_arg("install-apps", "vlc\" -Command calc"));
        assert!(!is_valid_engine_arg("install-apps", ""));
    }
}
