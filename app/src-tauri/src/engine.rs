//! Bridge between the UI and the NexoraKit engine (PowerShell on Windows, POSIX sh elsewhere).
//!
//! Security model:
//! - Only allowlisted actions run, and their arguments are validated.
//! - The engine is always the copy bundled inside the app (`<resources>/engine/`);
//!   release builds never fall back to a path relative to the working directory.
//! - On Windows the app is installed per-machine (Program Files), so the bundled
//!   engine cannot be modified by standard users.
//! - Before every engine run, release builds check each bundled engine file against the
//!   SHA-256 list compiled into this binary (see integrity.rs) and refuse to run if anything changed.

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
    "power.current", "apps.installed", "apps.updates", "drivers.list", "drivers.problems", "printers.list",
    "printers.diagnostics", "profile.inspect", "isos.list", "system.inventory",
];

/// Windows tools that change the system (streamed, one task at a time).
pub const ACTION_TOOLS: &[&str] = &[
    "tweaks.apply", "tweaks.undo", "tweaks.set", "tweaks.undoAll", "bloat.remove", "onedrive.remove",
    "power.plan", "startup.disable", "dns.set", "wu.pause", "wu.resume", "maintenance.schedule",
    "health.fixall", "repair.run", "restore.point",
    "drivers.backup", "drivers.restore", "drivers.optional", "drivers.scanUpdates", "drivers.installUpdates", "drivers.rescan",
    "printers.clearQueue", "printers.testPage", "printers.setDefault", "printers.maintenance",
    "wifi.backup", "wifi.restore",
    "migration.create", "migration.restore", "profile.export", "profile.import", "usb.create", "usb.write", "usb.isoPage", "isos.download",
    "license.setKey", "license.openActivation", "license.buy",
    "report.system", "report.battery", "report.support", "system.inventoryExport", "apps.update", "apps.updateAll",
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

#[cfg(not(windows))]
fn app_catalog(app: &AppHandle) -> Result<Vec<Value>, String> {
    let path = resolve_engine_path(app, "catalog/apps.json")?;
    let text = std::fs::read_to_string(path).map_err(|e| format!("Cannot read app catalog: {e}"))?;
    serde_json::from_str(&text).map_err(|e| format!("Invalid app catalog: {e}"))
}

#[cfg(all(not(windows), target_os = "macos"))]
fn brew_path() -> Result<PathBuf, String> {
    ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
        .iter()
        .map(PathBuf::from)
        .find(|path| path.is_file())
        .ok_or_else(|| "Homebrew is not installed (https://brew.sh).".into())
}

#[cfg(all(not(windows), target_os = "macos"))]
fn native_app_query(app: &AppHandle, tool: &str) -> Result<Value, String> {
    let catalog = app_catalog(app)?;
    let brew = brew_path()?;
    let output = if tool == "apps.installed" {
        Command::new(&brew).args(["info", "--json=v2", "--installed"]).output()
    } else {
        Command::new(&brew).args(["outdated", "--json=v2"]).output()
    }.map_err(|e| format!("Could not run Homebrew: {e}"))?;
    if !output.status.success() { return Err("Homebrew could not read app inventory. Check that Homebrew is installed.".into()); }
    let data: Value = serde_json::from_slice(&output.stdout).map_err(|e| format!("Homebrew returned invalid JSON: {e}"))?;
    let mut rows = Vec::new();
    for (collection, package_field) in [("formulae", "name"), ("casks", "token")] {
        if let Some(items) = data.get(collection).and_then(Value::as_array) {
            for item in items {
                let Some(package) = item.get(package_field).and_then(Value::as_str) else { continue };
                let catalog_item = catalog.iter().find(|entry| entry.get("brew").and_then(Value::as_str) == Some(package));
                let installed = item.get("installed_versions").and_then(Value::as_array).and_then(|v| v.first()).and_then(Value::as_str)
                    .or_else(|| item.get("installed").and_then(Value::as_array).and_then(|v| v.first()).and_then(|v| v.get("version")).and_then(Value::as_str))
                    .or_else(|| if collection == "casks" { item.get("version").and_then(Value::as_str) } else { None }).unwrap_or("");
                rows.push(json!({"name": item.get("name").and_then(Value::as_str).unwrap_or(package), "version": installed, "availableVersion": item.get("current_version").and_then(Value::as_str), "source":"Homebrew", "wingetId":package, "catalogId":catalog_item.and_then(|v| v.get("id")).and_then(Value::as_str)}));
                if tool == "apps.installed" { if let Some(row) = rows.last_mut() { if let Some(object) = row.as_object_mut() { object.remove("availableVersion"); } } }
            }
        }
    }
    Ok(Value::Array(rows))
}

#[cfg(all(not(windows), target_os = "linux"))]
fn native_app_query(app: &AppHandle, tool: &str) -> Result<Value, String> {
    let catalog = app_catalog(app)?;
    let args: &[&str] = if tool == "apps.installed" { &["list", "--columns=application,name,version"] } else { &["remote-ls", "--updates", "--columns=application,name,version"] };
    let output = Command::new("flatpak").args(args).output().map_err(|e| format!("Could not run Flatpak: {e}"))?;
    if !output.status.success() { return Err("Flatpak could not read app inventory. Check that Flatpak is installed.".into()); }
    let text = String::from_utf8_lossy(&output.stdout);
    let mut rows = Vec::new();
    for line in text.lines().filter(|line| !line.trim().is_empty()) {
        let fields: Vec<_> = line.split('\t').collect();
        if fields.len() < 3 { continue; }
        let package = fields[0].trim();
        let catalog_item = catalog.iter().find(|entry| entry.get("flatpak").and_then(Value::as_str) == Some(package));
        rows.push(json!({"name":fields[1].trim(), "version":if tool == "apps.installed" {fields[2].trim()} else {""}, "availableVersion":if tool == "apps.updates" {fields[2].trim()} else {""}, "source":"Flatpak", "wingetId":package, "catalogId":catalog_item.and_then(|v| v.get("id")).and_then(Value::as_str)}));
    }
    Ok(Value::Array(rows))
}

#[cfg(all(not(windows), not(any(target_os = "macos", target_os = "linux"))))]
fn native_app_query(_app: &AppHandle, _tool: &str) -> Result<Value, String> { Err("App inventory is not supported on this platform.".into()) }

#[cfg(all(not(windows), target_os = "macos"))]
fn native_app_update_command(app: &AppHandle, tool: &str, args: &Value) -> Result<Command, String> {
    let brew = brew_path()?;
    if tool == "apps.updateAll" { let mut cmd = Command::new(brew); cmd.args(["upgrade", "--greedy"]); return Ok(cmd); }
    let ids = args.get("ids").and_then(Value::as_array).ok_or("Choose apps to update.")?;
    let catalog = app_catalog(app)?;
    let mut packages = Vec::new();
    for id in ids {
        let id = id.as_str().ok_or("App ids must be strings.")?;
        if id.len() > 120 || !id.chars().all(|c| c.is_ascii_alphanumeric() || ".-_".contains(c)) { return Err("Invalid app id.".into()); }
        let entry = catalog.iter().find(|entry| entry.get("id").and_then(Value::as_str) == Some(id)).ok_or("App is not in the approved catalog.")?;
        packages.push(entry.get("brew").and_then(Value::as_str).ok_or("App has no approved Homebrew package id.")?.to_owned());
    }
    if packages.is_empty() { return Err("Choose at least one app to update.".into()); }
    let mut cmd = Command::new(brew); cmd.args(["upgrade", "--greedy"]).args(packages); Ok(cmd)
}

#[cfg(all(not(windows), target_os = "linux"))]
fn native_app_update_command(app: &AppHandle, tool: &str, args: &Value) -> Result<Command, String> {
    let mut cmd = Command::new("flatpak");
    cmd.args(["update", "-y", "--noninteractive"]);
    if tool == "apps.updateAll" { return Ok(cmd); }
    let ids = args.get("ids").and_then(Value::as_array).ok_or("Choose apps to update.")?;
    let catalog = app_catalog(app)?;
    let mut packages = Vec::new();
    for id in ids {
        let id = id.as_str().ok_or("App ids must be strings.")?;
        if id.len() > 120 || !id.chars().all(|c| c.is_ascii_alphanumeric() || ".-_".contains(c)) { return Err("Invalid app id.".into()); }
        let entry = catalog.iter().find(|entry| entry.get("id").and_then(Value::as_str) == Some(id)).ok_or("App is not in the approved catalog.")?;
        packages.push(entry.get("flatpak").and_then(Value::as_str).ok_or("App has no approved Flatpak package id.")?.to_owned());
    }
    if packages.is_empty() { return Err("Choose at least one app to update.".into()); }
    cmd.args(packages); Ok(cmd)
}

#[cfg(all(not(windows), not(any(target_os = "macos", target_os = "linux"))))]
fn native_app_update_command(_app: &AppHandle, _tool: &str, _args: &Value) -> Result<Command, String> { Err("App updates are not supported on this platform.".into()) }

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

/// Release builds: refuse to run the engine if its files differ from the ones this app was built with.
fn ensure_engine_intact(app: &AppHandle) -> Result<(), String> {
    if cfg!(debug_assertions) {
        return Ok(()); // `tauri dev` runs the engine straight from the repository
    }
    let root = app
        .path()
        .resource_dir()
        .map(|d| strip_unc_prefix(d).join("engine"))
        .map_err(|e| format!("Cannot find the app's engine files: {e}"))?;
    let check = crate::integrity::verify_engine(&root);
    if check.ok { Ok(()) } else { Err(crate::integrity::tamper_message(&check)) }
}

/// Official-build status for the About page.
#[tauri::command]
pub async fn official_build_status(app: AppHandle) -> Result<crate::integrity::BuildStatus, String> {
    tauri::async_runtime::spawn_blocking(move || {
        let dev_build = cfg!(debug_assertions);
        let engine = match app.path().resource_dir() {
            Ok(dir) if !dev_build => crate::integrity::verify_engine(&strip_unc_prefix(dir).join("engine")),
            _ => crate::integrity::EngineCheck { ok: true, checked: 0, problems: Vec::new() },
        };
        crate::integrity::BuildStatus { engine, signature: crate::integrity::own_signature(), dev_build }
    })
    .await
    .map_err(|e| e.to_string())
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

    ensure_engine_intact(&app)?;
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
    #[cfg(not(windows))]
    if tool == "apps.update" || tool == "apps.updateAll" {
        let cmd = native_app_update_command(&app, &tool, &args)?;
        return spawn_streaming(app, &state, cmd, tool, None);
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
    let query_args = args.unwrap_or_else(|| json!({}));
    let payload = validate_tool_args(&query_args)?;
    #[cfg(not(windows))]
    if tool == "apps.installed" || tool == "apps.updates" {
        return tauri::async_runtime::spawn_blocking(move || native_app_query(&app, &tool))
            .await
            .map_err(|e| e.to_string())?;
    }
    let mut cmd = bridge_command(&app, &tool)?;
    tauri::async_runtime::spawn_blocking(move || {
        use std::io::Write;
        cmd.stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::piped());
        let mut child = cmd.spawn().map_err(|e| format!("Failed to launch engine: {e}"))?;
        if let Some(mut stdin) = child.stdin.take() {
            let _ = stdin.write_all(payload.as_bytes());
        }
        let out = child.wait_with_output().map_err(|e| e.to_string())?;
        decode_query_output(&out.stdout, &out.stderr, out.status.code())
    })
    .await
    .map_err(|e| e.to_string())?
}

fn decode_query_output(stdout: &[u8], stderr: &[u8], exit_code: Option<i32>) -> Result<Value, String> {
    let text = String::from_utf8_lossy(stdout);
    for line in text.lines() {
        if let Ok(ev) = serde_json::from_str::<EngineEvent>(line.trim_start_matches('\u{feff}').trim()) {
            match ev.event_type.as_str() {
                "data" => return Ok(ev.data.unwrap_or(Value::Null)),
                "error" => return Err(ev.message),
                _ => {}
            }
        }
    }

    let stderr = String::from_utf8_lossy(stderr);
    let detail = stderr.trim();
    let detail = if detail.len() > 1200 {
        let mut end = 1200;
        while !detail.is_char_boundary(end) { end -= 1; }
        &detail[..end]
    } else {
        detail
    };
    match (exit_code, detail.is_empty()) {
        (Some(code), false) => Err(format!("PowerShell engine failed (exit code {code}): {detail}")),
        (Some(code), true) if code != 0 => Err(format!("PowerShell engine failed (exit code {code}) without returning data.")),
        (_, false) => Err(format!("The engine returned no data. PowerShell reported: {detail}")),
        (_, true) => Err("The engine returned no data (PowerShell exited without a data event).".into()),
    }
}

fn bridge_command(app: &AppHandle, tool: &str) -> Result<Command, String> {
    if !cfg!(windows) {
        return Err("This tool is only available on Windows.".into());
    }
    ensure_engine_intact(app)?;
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
        assert!(ACTION_TOOLS.contains(&"usb.write"));
        assert!(QUERY_TOOLS.contains(&"apps.installed"));
        assert!(QUERY_TOOLS.contains(&"apps.updates"));
        assert!(ACTION_TOOLS.contains(&"apps.update"));
        assert!(ACTION_TOOLS.contains(&"apps.updateAll"));
        assert!(QUERY_TOOLS.contains(&"drivers.list"));
        assert!(QUERY_TOOLS.contains(&"drivers.problems"));
        assert!(QUERY_TOOLS.contains(&"printers.diagnostics"));
        assert!(QUERY_TOOLS.contains(&"system.inventory"));
        assert!(ACTION_TOOLS.contains(&"system.inventoryExport"));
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

    #[test]
    fn query_output_returns_data_events() {
        let stdout = br#"{"type":"data","data":{"ok":true}}"#;
        assert_eq!(decode_query_output(stdout, b"", Some(0)).unwrap(), json!({ "ok": true }));
    }

    #[test]
    fn query_output_surfaces_power_shell_errors_when_no_event_was_emitted() {
        let err = decode_query_output(b"", b"Access is denied", Some(1)).unwrap_err();
        assert!(err.contains("exit code 1"));
        assert!(err.contains("Access is denied"));
    }

    #[test]
    fn query_output_prefers_structured_engine_errors() {
        let stdout = br#"{"type":"error","message":"Catalog is missing"}"#;
        assert_eq!(decode_query_output(stdout, b"ignored", Some(1)).unwrap_err(), "Catalog is missing");
    }
}
