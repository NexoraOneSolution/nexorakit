use serde::{Deserialize, Serialize};
use std::io::{BufRead, BufReader};
use std::process::{Command, Stdio};
use tauri::{AppHandle, Emitter};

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

    std::thread::spawn(move || {
        let mut cmd = if cfg!(target_os = "windows") {
            let mut c = Command::new("powershell.exe");
            c.args(["-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "../src/Main.ps1", "-Json"]);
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
            c.args(["../get.sh", "-Json"]);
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

        cmd.stdout(Stdio::piped()).stderr(Stdio::piped());

        if let Ok(mut child) = cmd.spawn() {
            if let Some(stdout) = child.stdout.take() {
                let reader = BufReader::new(stdout);
                for line in reader.lines().map_while(Result::ok) {
                    if let Ok(ev) = serde_json::from_str::<EngineEvent>(&line) {
                        let _ = app.emit("engine-event", ev);
                    }
                }
            }
            let _ = child.wait();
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
}
