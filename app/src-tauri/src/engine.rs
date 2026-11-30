//! Bridge between the UI and the NexoraKit engine (PowerShell on Windows, POSIX sh elsewhere).
//!
//! Security model:
//! - Only allowlisted actions run, and their arguments are validated.
//! - The engine is always the copy bundled inside the app (`<resources>/engine/`);
//!   release builds never fall back to a path relative to the working directory.
//! - On Windows the app is installed per-machine (Program Files), so the bundled
//!   engine cannot be modified by standard users.

use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::io::{BufRead, BufReader};
use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::sync::Mutex;
use tauri::{AppHandle, Emitter, Manager, State};

#[cfg(windows)]
use std::os::windows::process::CommandExt;
#[cfg(windows)]
const CREATE_NO_WINDOW: u32 = 0x0800_0000;

/// PID of the engine process that is currently running (only one task at a time).
#[derive(Default)]
pub struct EngineState {
    pub running: Mutex<Option<u32>>,
}

#[derive(Serialize, Clone, Debug)]
pub struct PlatformInfo {
    pub os: String,
    pub arch: String,
    pub version: String,
}

#[derive(Serialize, Deserialize, Clone, Debug)]
pub struct EngineEvent {
    #[serde(rename = "type")]
    pub event_type: String,
    #[serde(default)]
    pub step: String,
    #[serde(rename = "appId", default)]
    pub app_id: String,
    #[serde(default)]
    pub status: String,
    #[serde(default)]
    pub progress: u32,
    #[serde(default)]
    pub message: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub data: Option<Value>,
}

impl EngineEvent {
    fn new(event_type: &str, step: &str, status: &str, progress: u32, message: String) -> Self {
        Self {
            event_type: event_type.into(),
            step: step.into(),
            app_id: String::new(),
            status: status.into(),
            progress,
            message,
            data: None,
        }
    }
}

/// Read-only Windows tools (return data, may run while a task is running).
pub const QUERY_TOOLS: &[&str] = &[
    "health.overview", "tweaks.list", "bloat.list", "startup.list", "license.status", "usb.list", "journal.list",
    "power.current", "drivers.list", "drivers.problems", "printers.list", "profile.inspect", "isos.list",
];

/// Windows tools that change the system (streamed, one task at a time).
pub const ACTION_TOOLS: &[&str] = &[
    "tweaks.apply", "tweaks.undo", "tweaks.set", "tweaks.undoAll", "bloat.remove", "onedrive.remove",
    "power.plan", "startup.disable", "dns.set", "wu.pause", "wu.resume", "maintenance.schedule",
    "health.fixall", "repair.run", "restore.point",
    "drivers.backup", "drivers.restore", "drivers.optional", "drivers.scanUpdates", "drivers.installUpdates", "drivers.rescan",
    "printers.clearQueue", "printers.testPage", "printers.setDefault", "printers.maintenance",
    "wifi.backup", "wifi.restore",
    "migration.create", "migration.restore", "profile.export", "profile.import", "usb.create", "usb.isoPage",
    "license.setKey", "license.openActivation", "license.buy",
    "report.system", "report.battery", "report.support",
];

const MAX_TOOL_ARGS: usize = 16 * 1024;

fn validate_tool_args(args: &Value) -> Result<String, String> {
    if !args.is_object() {
        return Err("Tool arguments must be a JSON object".into());
    }
    let s = serde_json::to_string(args).map_err(|e| e.to_string())?;
    if s.len() > MAX_TOOL_ARGS {
        return Err("Tool arguments are too large".into());
    }
    Ok(s)
}

pub fn is_allowed_action(action: &str) -> bool {
    matches!(
        action,
        "detect" | "install-preset" | "install-apps" | "update-all" | "cleanup" | "report"
    )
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
        "install-apps" => arg.len() <= 4000 && ok_chars(".,"),
        _ => true,
    }
}

/// Strips Windows extended-length path prefixes (`\\?\` and `\\?\UNC\`) so Windows PowerShell 5.1
/// (`-File`, `Join-Path`, `Set-Location`) can execute bundled scripts without failing on `\\?\C:\...`.
fn strip_unc_prefix(path: PathBuf) -> PathBuf {
    #[cfg(windows)]
    {
        let s = path.to_string_lossy();
        if let Some(rest) = s.strip_prefix(r"\\?\UNC\") {
            return PathBuf::from(format!(r"\\{rest}"));
        }
        if let Some(rest) = s.strip_prefix(r"\\?\") {
            return PathBuf::from(rest);
        }
    }
    path
}

/// Resolves a file or folder bundled under `<resource_dir>/engine/`.
fn resolve_engine_path(app: &AppHandle, rel: &str) -> Result<PathBuf, String> {
    if let Ok(res_dir) = app.path().resource_dir() {
        let candidate = strip_unc_prefix(res_dir).join("engine").join(rel);
        if candidate.exists() {
            return Ok(candidate);
        }
    }
    if cfg!(debug_assertions) {
        // `tauri dev`: the repo root is two levels above src-tauri (compile-time path, not the CWD).
        let dev = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("..").join("..").join(rel);
        if dev.exists() {
            return dev.canonicalize().map(strip_unc_prefix).map_err(|e| e.to_string());
        }
    }
    Err(format!("Engine file not found in app resources: engine/{rel}"))
}

#[cfg(windows)]
fn powershell_exe() -> String {
    let root = std::env::var("SystemRoot").unwrap_or_else(|_| String::from(r"C:\Windows"));
    format!(r"{root}\System32\WindowsPowerShell\v1.0\powershell.exe")
}

#[tauri::command]
pub fn get_platform_info(app: AppHandle) -> PlatformInfo {
    PlatformInfo {
        os: std::env::consts::OS.to_string(),
        arch: std::env::consts::ARCH.to_string(),
        version: app.package_info().version.to_string(),
    }
}

/// Returns `{ apps: [...], presets: [...] }` from the bundled catalog.
#[tauri::command]
pub fn get_catalog(app: AppHandle) -> Result<Value, String> {
    let apps_path = resolve_engine_path(&app, "catalog/apps.json")?;
    let raw = std::fs::read_to_string(&apps_path).map_err(|e| format!("Cannot read catalog: {e}"))?;
    let raw = raw.trim_start_matches('\u{feff}');
    let apps: Value = serde_json::from_str(raw).map_err(|e| format!("Invalid catalog: {e}"))?;

    let mut presets = Vec::new();
    if let Ok(dir) = resolve_engine_path(&app, "catalog/presets") {
        if let Ok(entries) = std::fs::read_dir(dir) {
            let mut files: Vec<_> = entries.flatten().map(|e| e.path()).collect();
            files.sort();
            for path in files.into_iter().filter(|p| p.extension().is_some_and(|x| x == "json")) {
                if let Ok(text) = std::fs::read_to_string(&path) {
                    if let Ok(v) = serde_json::from_str::<Value>(text.trim_start_matches('\u{feff}')) {
                        presets.push(v);
                    }
                }
            }
        }
    }
    Ok(json!({ "apps": apps, "presets": presets }))
}

#[tauri::command]
pub fn is_engine_running(state: State<'_, EngineState>) -> bool {
    state.running.lock().map(|g| g.is_some()).unwrap_or(false)
}

#[tauri::command]
pub async fn run_engine_action(
    app: AppHandle,
    state: State<'_, EngineState>,
    action: String,
    arg: Option<String>,
) -> Result<(), String> {
    if !is_allowed_action(&action) {
        return Err(format!("Disallowed engine action: {action}"));
    }
    if let Some(a) = arg.as_deref() {
        if !is_valid_engine_arg(&action, a) {
            return Err(format!("Invalid argument for {action}"));
        }
    }
    {
        let running = state.running.lock().map_err(|e| e.to_string())?;
        if running.is_some() {
            return Err("Another task is already running. Wait for it to finish or cancel it.".into());
        }
    }

    let script_rel = if cfg!(windows) { "src/Main.ps1" } else { "get.sh" };
    let script_path = resolve_engine_path(&app, script_rel)?;
    let engine_dir = script_path.parent().map(PathBuf::from).unwrap_or_else(|| PathBuf::from("."));
    let script = script_path.to_string_lossy().to_string();

    let mut cmd = build_command(&script, &action, arg.as_deref());
    cmd.current_dir(&engine_dir);
    spawn_streaming(app, &state, cmd, action, None)
}

/// Runs a system-changing Windows tool through `src/AppBridge.ps1`, streaming its events.
#[tauri::command]
pub async fn run_tool(app: AppHandle, state: State<'_, EngineState>, tool: String, args: Value) -> Result<(), String> {
    if !ACTION_TOOLS.contains(&tool.as_str()) {
        return Err(format!("Disallowed tool: {tool}"));
    }
    let payload = validate_tool_args(&args)?;
    {
        let running = state.running.lock().map_err(|e| e.to_string())?;
        if running.is_some() {
            return Err("Another task is already running. Wait for it to finish or cancel it.".into());
        }
    }
    let cmd = bridge_command(&app, &tool)?;
    spawn_streaming(app, &state, cmd, tool, Some(payload))
}

/// Runs a read-only Windows tool and returns its `data` payload.
#[tauri::command]
pub async fn tool_query(app: AppHandle, tool: String, args: Option<Value>) -> Result<Value, String> {
    if !QUERY_TOOLS.contains(&tool.as_str()) {
        return Err(format!("Disallowed query: {tool}"));
    }
    let payload = validate_tool_args(&args.unwrap_or_else(|| json!({})))?;
    let mut cmd = bridge_command(&app, &tool)?;
    tauri::async_runtime::spawn_blocking(move || {
        use std::io::Write;
        cmd.stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::piped());
        let mut child = cmd.spawn().map_err(|e| format!("Failed to launch engine: {e}"))?;
        if let Some(mut stdin) = child.stdin.take() {
            let _ = stdin.write_all(payload.as_bytes());
        }
        let out = child.wait_with_output().map_err(|e| e.to_string())?;
        let text = String::from_utf8_lossy(&out.stdout);
        let mut error: Option<String> = None;
        for line in text.lines() {
            if let Ok(ev) = serde_json::from_str::<EngineEvent>(line.trim_start_matches('\u{feff}').trim()) {
                match ev.event_type.as_str() {
                    "data" => return Ok(ev.data.unwrap_or(Value::Null)),
                    "error" => error = Some(ev.message),
                    _ => {}
                }
            }
        }
        if let Some(msg) = error {
            return Err(msg);
        }
        let err_text = String::from_utf8_lossy(&out.stderr).trim().to_string();
        if err_text.is_empty() {
            Err("The engine returned no data".into())
        } else {
            Err(format!("Engine error: {err_text}"))
        }
    })
    .await
    .map_err(|e| e.to_string())?
}

fn bridge_command(app: &AppHandle, tool: &str) -> Result<Command, String> {
    if !cfg!(windows) {
        return Err("This tool is only available on Windows.".into());
    }
    let script_path = resolve_engine_path(app, "src/AppBridge.ps1")?;
    let engine_dir = script_path.parent().map(PathBuf::from).unwrap_or_else(|| PathBuf::from("."));
    #[cfg(windows)]
    let mut c = {
        let mut c = Command::new(powershell_exe());
        c.args(["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File"])
            .arg(&script_path)
            .args(["-Tool", tool]);
        c.creation_flags(CREATE_NO_WINDOW);
        c
    };
    #[cfg(not(windows))]
    let mut c = {
        let _ = tool;
        Command::new("false")
    };
    c.current_dir(engine_dir);
    Ok(c)
}

/// Spawns an engine process, streams its JSON events to the UI and emits `engine-done`.
fn spawn_streaming(
    app: AppHandle,
    state: &State<'_, EngineState>,
    mut cmd: Command,
    step: String,
    stdin_payload: Option<String>,
) -> Result<(), String> {
    cmd.stdout(Stdio::piped()).stderr(Stdio::null());
    cmd.stdin(if stdin_payload.is_some() { Stdio::piped() } else { Stdio::null() });
    #[cfg(windows)]
    cmd.creation_flags(CREATE_NO_WINDOW);

    let mut child = cmd.spawn().map_err(|e| format!("Failed to launch engine: {e}"))?;
    if let (Some(payload), Some(mut stdin)) = (stdin_payload, child.stdin.take()) {
        use std::io::Write;
        let _ = stdin.write_all(payload.as_bytes());
        // stdin is dropped here, closing the pipe so the engine can read to EOF.
    }
    if let Ok(mut running) = state.running.lock() {
        *running = Some(child.id());
    }

    let action = step;
    let app_for_thread = app.clone();
    std::thread::spawn(move || {
        if let Some(stdout) = child.stdout.take() {
            for line in BufReader::new(stdout).lines().map_while(Result::ok) {
                let line = line.trim_start_matches('\u{feff}').trim();
                if let Ok(ev) = serde_json::from_str::<EngineEvent>(line) {
                    let _ = app_for_thread.emit("engine-event", ev);
                }
            }
        }
        let (status, message) = match child.wait() {
            Ok(s) if s.success() => ("OK", String::from("Finished")),
            Ok(s) => ("Failed", format!("Engine exited with {s}")),
            Err(e) => ("Failed", format!("Engine error: {e}")),
        };
        let state = app_for_thread.state::<EngineState>();
        if let Ok(mut running) = state.running.lock() {
            *running = None;
        }
        let _ = app_for_thread.emit("engine-done", EngineEvent::new("done", &action, status, 100, message));
    });

    Ok(())
}

fn build_command(script: &str, action: &str, arg: Option<&str>) -> Command {
    #[cfg(windows)]
    let mut c = {
        let mut c = Command::new(powershell_exe());
        c.args(["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", script, "-Json"]);
        c
    };
    #[cfg(not(windows))]
    let mut c = {
        let mut c = Command::new("sh");
        c.args([script, "-Json"]);
        c
    };
    match (action, arg) {
        ("install-preset", Some(p)) => {
            c.args(["-Preset", p]);
        }
        ("install-apps", Some(a)) => {
            c.args(["-Apps", a]);
        }
        (other, _) => {
            c.args(["-Action", other]);
        }
    }
    c
}

/// Stops the running engine task (and its child installers).
#[tauri::command]
pub fn cancel_engine(state: State<'_, EngineState>) -> Result<bool, String> {
    let pid = match state.running.lock().map_err(|e| e.to_string())?.as_ref() {
        Some(pid) => *pid,
        None => return Ok(false),
    };
    #[cfg(windows)]
    let result = Command::new("taskkill")
        .args(["/PID", &pid.to_string(), "/T", "/F"])
        .creation_flags(CREATE_NO_WINDOW)
        .status();
    #[cfg(not(windows))]
    let result = Command::new("kill").args(["-TERM", &pid.to_string()]).status();
    result.map(|s| s.success()).map_err(|e| e.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn allowlist_blocks_arbitrary_commands() {
        assert!(is_allowed_action("detect"));
        assert!(is_allowed_action("install-apps"));
        assert!(!is_allowed_action("rm -rf /"));
        assert!(!is_allowed_action("arbitrary-shell"));
    }

    #[cfg(windows)]
    #[test]
    fn strip_unc_prefix_removes_windows_verbatim_prefix() {
        assert_eq!(
            strip_unc_prefix(PathBuf::from(r"\\?\C:\Program Files\NexoraKit")),
            PathBuf::from(r"C:\Program Files\NexoraKit")
        );
        assert_eq!(
            strip_unc_prefix(PathBuf::from(r"\\?\UNC\server\share\NexoraKit")),
            PathBuf::from(r"\\server\share\NexoraKit")
        );
        assert_eq!(
            strip_unc_prefix(PathBuf::from(r"D:\AI\nexorakit")),
            PathBuf::from(r"D:\AI\nexorakit")
        );
    }

    #[test]
    fn engine_args_are_validated() {
        assert!(is_valid_engine_arg("install-preset", "office"));
        assert!(!is_valid_engine_arg("install-preset", "office; calc"));
        assert!(!is_valid_engine_arg("install-preset", "-Command x"));
        assert!(is_valid_engine_arg("install-apps", "7zip,vlc,google.chrome"));
        assert!(!is_valid_engine_arg("install-apps", "vlc\" -Command calc"));
        assert!(!is_valid_engine_arg("install-apps", ""));
    }

    #[test]
    fn tool_allowlists_are_disjoint_and_args_validated() {
        for q in QUERY_TOOLS {
            assert!(!ACTION_TOOLS.contains(q), "{q} is in both lists");
        }
        assert!(ACTION_TOOLS.contains(&"usb.create"));
        assert!(QUERY_TOOLS.contains(&"drivers.list"));
        assert!(QUERY_TOOLS.contains(&"drivers.problems"));
        assert!(ACTION_TOOLS.contains(&"drivers.scanUpdates"));
        assert!(ACTION_TOOLS.contains(&"drivers.installUpdates"));
        assert!(ACTION_TOOLS.contains(&"drivers.rescan"));
        assert!(!ACTION_TOOLS.contains(&"Invoke-Expression"));
        assert!(validate_tool_args(&json!({ "ids": ["a"] })).is_ok());
        assert!(validate_tool_args(&json!(["not", "an", "object"])).is_err());
        let big = "x".repeat(MAX_TOOL_ARGS + 1);
        assert!(validate_tool_args(&json!({ "s": big })).is_err());
    }

    #[test]
    fn engine_events_parse_with_missing_fields() {
        let ev: EngineEvent = serde_json::from_str(r#"{"type":"detect","status":"OK","progress":10}"#).unwrap();
        assert_eq!(ev.event_type, "detect");
        assert_eq!(ev.app_id, "");
    }
}
