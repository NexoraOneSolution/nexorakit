//! Live system monitoring for the dashboard and the mini monitor.
//! Read-only: nothing here changes the system.

use serde::Serialize;
use std::sync::{Arc, Mutex};
use std::time::Instant;
use sysinfo::{Components, Disks, Networks, ProcessesToUpdate, System};
use tauri::{AppHandle, Manager, State, WebviewUrl, WebviewWindowBuilder};

/// Holds the monitor state, created lazily on a background thread.
///
/// IMPORTANT (v1.3.0 startup crash): never create sysinfo objects on the main thread.
/// On Windows, `Components` talks to WMI, which initialises COM as multi-threaded (MTA) on the
/// calling thread. The main thread must stay single-threaded (STA) for WebView2, otherwise the
/// window cannot be created and the app aborts at start (0xc0000409).
#[derive(Default)]
pub struct SysMon {
    inner: Arc<Mutex<Option<SysMonInner>>>,
}

struct SysMonInner {
    sys: System,
    // sysinfo 0.40 can report a part as unsupported; the monitor then just leaves it out.
    networks: Option<Networks>,
    disks: Option<Disks>,
    components: Option<Components>,
    last_net: Instant,
}

impl SysMonInner {
    fn new() -> Result<Self, String> {
        let mut sys = System::new().map_err(|e| format!("System monitor is not available: {e}"))?;
        sys.refresh_cpu_usage();
        sys.refresh_memory();
        Ok(Self {
            sys,
            networks: Networks::new_with_refreshed_list().ok(),
            disks: Disks::new_with_refreshed_list().ok(),
            components: Components::new_with_refreshed_list().ok(),
            last_net: Instant::now(),
        })
    }
}

#[derive(Serialize, Clone, Debug, Default)]
pub struct DiskInfo {
    pub name: String,
    pub mount: String,
    pub total: u64,
    pub available: u64,
    pub kind: String,
}

#[derive(Serialize, Clone, Debug, Default)]
pub struct ProcInfo {
    pub name: String,
    pub cpu: f32,
    pub memory: u64,
}

#[derive(Serialize, Clone, Debug, Default)]
pub struct Snapshot {
    pub cpu: f32,
    pub cores: Vec<f32>,
    pub cpu_name: String,
    pub cpu_mhz: u64,
    pub mem_total: u64,
    pub mem_used: u64,
    pub swap_total: u64,
    pub swap_used: u64,
    pub net_rx_per_sec: u64,
    pub net_tx_per_sec: u64,
    pub temp_c: Option<f32>,
    pub uptime_secs: u64,
    pub disks: Vec<DiskInfo>,
    pub processes: Vec<ProcInfo>,
}

/// `light` = mini monitor: skips disks and processes to keep CPU use minimal.
/// Runs on a blocking worker thread (never the main/UI thread, see `SysMon`).
#[tauri::command]
pub async fn system_snapshot(state: State<'_, SysMon>, light: Option<bool>) -> Result<Snapshot, String> {
    let inner = state.inner.clone();
    let light = light.unwrap_or(false);
    tauri::async_runtime::spawn_blocking(move || {
        let mut guard = inner.lock().map_err(|e| e.to_string())?;
        if guard.is_none() {
            *guard = Some(SysMonInner::new()?);
        }
        let Some(m) = guard.as_mut() else {
            return Err("System monitor is not available".to_string());
        };
        Ok(take_snapshot(m, light))
    })
    .await
    .map_err(|e| format!("System monitor failed: {e}"))?
}

fn take_snapshot(m: &mut SysMonInner, light: bool) -> Snapshot {
    m.sys.refresh_cpu_usage();
    m.sys.refresh_memory();

    let elapsed = m.last_net.elapsed().as_secs_f64().max(0.001);
    m.last_net = Instant::now();
    let (rx, tx) = match m.networks.as_mut() {
        Some(n) => {
            n.refresh(true);
            n.iter().fold((0u64, 0u64), |(r, t), (_, d)| (r + d.received(), t + d.transmitted()))
        }
        None => (0, 0),
    };

    if let Some(c) = m.components.as_mut() {
        c.refresh(true);
    }
    let temp_c = m
        .components
        .iter()
        .flat_map(|cs| cs.iter())
        .filter(|c| {
            let l = c.label().to_lowercase();
            l.contains("cpu") || l.contains("package") || l.contains("tctl") || l.contains("core")
        })
        .filter_map(|c| c.temperature())
        .filter(|t| t.is_finite() && *t > 0.0 && *t < 125.0)
        .fold(None, |acc: Option<f32>, t| Some(acc.map_or(t, |a| a.max(t))));

    let cpus = m.sys.cpus();
    let mut snap = Snapshot {
        cpu: m.sys.global_cpu_usage(),
        cores: cpus.iter().map(|c| c.usage()).collect(),
        cpu_name: cpus.first().map(|c| c.brand().trim().to_string()).unwrap_or_default(),
        cpu_mhz: cpus.first().map(|c| c.frequency()).unwrap_or(0),
        mem_total: m.sys.total_memory(),
        mem_used: m.sys.used_memory(),
        swap_total: m.sys.total_swap(),
        swap_used: m.sys.used_swap(),
        net_rx_per_sec: (rx as f64 / elapsed) as u64,
        net_tx_per_sec: (tx as f64 / elapsed) as u64,
        temp_c,
        uptime_secs: System::uptime().unwrap_or(0),
        ..Default::default()
    };

    if !light {
        if let Some(d) = m.disks.as_mut() {
            d.refresh(true);
        }
        snap.disks = m
            .disks
            .iter()
            .flat_map(|ds| ds.iter())
            .map(|d| DiskInfo {
                name: d.name().to_string_lossy().to_string(),
                mount: d.mount_point().to_string_lossy().to_string(),
                total: d.total_space(),
                available: d.available_space(),
                kind: format!("{:?}", d.kind()),
            })
            .collect();

        m.sys.refresh_processes(ProcessesToUpdate::All, true);
        let ncpu = cpus_len(&m.sys).max(1) as f32;
        let mut procs: Vec<ProcInfo> = m
            .sys
            .processes()
            .values()
            .map(|p| ProcInfo {
                name: p.name().to_string_lossy().to_string(),
                cpu: p.cpu_usage() / ncpu,
                memory: p.memory(),
            })
            .collect();
        procs.sort_by(|a, b| b.cpu.partial_cmp(&a.cpu).unwrap_or(std::cmp::Ordering::Equal).then(b.memory.cmp(&a.memory)));
        procs.truncate(6);
        snap.processes = procs;
    }
    snap
}

fn cpus_len(sys: &System) -> usize {
    sys.cpus().len()
}

#[derive(Serialize, Clone, Debug, Default)]
pub struct BatteryInfo {
    pub present: bool,
    pub percent: f32,
    pub health: Option<f32>,
    pub state: String,
    pub cycles: Option<u32>,
    pub energy_wh: f32,
    pub full_wh: f32,
    pub design_wh: f32,
    pub rate_w: f32,
    pub time_to_empty_secs: Option<u64>,
    pub time_to_full_secs: Option<u64>,
    pub vendor: Option<String>,
    pub model: Option<String>,
}

/// Battery details, read on a worker thread (keeps the UI thread free).
#[tauri::command]
pub async fn battery_info() -> Result<BatteryInfo, String> {
    tauri::async_runtime::spawn_blocking(read_battery)
        .await
        .map_err(|e| format!("Battery read failed: {e}"))
}

fn read_battery() -> BatteryInfo {
    use starship_battery::units::{energy::watt_hour, power::watt, ratio::percent as pct, time::second};
    let first = starship_battery::Manager::new()
        .ok()
        .and_then(|m| m.batteries().ok())
        .and_then(|mut it| it.next())
        .and_then(|b| b.ok());
    match first {
        None => BatteryInfo::default(),
        Some(b) => {
            let design = b.energy_full_design().get::<watt_hour>();
            let full = b.energy_full().get::<watt_hour>();
            BatteryInfo {
                present: true,
                percent: b.state_of_charge().get::<pct>(),
                health: if design > 0.0 { Some((full / design * 100.0).min(100.0)) } else { None },
                state: format!("{:?}", b.state()),
                cycles: b.cycle_count(),
                energy_wh: b.energy().get::<watt_hour>(),
                full_wh: full,
                design_wh: design,
                rate_w: b.energy_rate().get::<watt>(),
                time_to_empty_secs: b.time_to_empty().map(|t| t.get::<second>() as u64),
                time_to_full_secs: b.time_to_full().map(|t| t.get::<second>() as u64),
                vendor: b.vendor().map(|s| s.to_string()),
                model: b.model().map(|s| s.to_string()),
            }
        }
    }
}

pub const MONITOR_LABEL: &str = "monitor";

/// Opens or closes the always-on-top mini monitor. Returns true when it is now open.
/// `x`/`y` (physical pixels) put it back where the user last dragged it, if that spot is on a screen.
#[tauri::command]
pub fn toggle_mini_monitor(app: AppHandle, x: Option<i32>, y: Option<i32>) -> Result<bool, String> {
    if let Some(w) = app.get_webview_window(MONITOR_LABEL) {
        w.destroy().map_err(|e| e.to_string())?;
        return Ok(false);
    }
    let (w, h) = (236.0, 178.0);
    // The window is told apart by its label (see main.ts); a query string in an app URL is not
    // reliable in installed builds.
    let mut builder = WebviewWindowBuilder::new(&app, MONITOR_LABEL, WebviewUrl::App("index.html".into()))
        .title("NexoraOne Kit monitor")
        .inner_size(w, h)
        .resizable(false)
        .decorations(false)
        .always_on_top(true)
        .skip_taskbar(true)
        .focused(false);
    if let Ok(Some(mon)) = app.primary_monitor() {
        let scale = mon.scale_factor();
        let size = mon.size();
        let x = (size.width as f64 / scale) - w - 16.0;
        builder = builder.position(x.max(0.0), 48.0);
    }
    let win = builder.build().map_err(|e| e.to_string())?;
    if let (Some(x), Some(y)) = (x, y) {
        let on_screen = app.available_monitors().unwrap_or_default().iter().any(|m| {
            let (p, s) = (m.position(), m.size());
            x >= p.x && y >= p.y && x < p.x + s.width as i32 - 40 && y < p.y + s.height as i32 - 40
        });
        if on_screen {
            let _ = win.set_position(tauri::PhysicalPosition::new(x, y));
        }
    }
    Ok(true)
}

/// Closes the mini monitor (from its own × button, Esc or right-click).
#[tauri::command]
pub fn close_mini_monitor(app: AppHandle) -> Result<(), String> {
    if let Some(w) = app.get_webview_window(MONITOR_LABEL) {
        w.destroy().map_err(|e| e.to_string())?;
    }
    Ok(())
}

#[tauri::command]
pub fn is_mini_monitor_open(app: AppHandle) -> bool {
    app.get_webview_window(MONITOR_LABEL).is_some()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn snapshot_struct_serializes() {
        let s = Snapshot { cpu: 12.5, mem_total: 8, mem_used: 4, ..Default::default() };
        let j = serde_json::to_value(&s).unwrap();
        assert_eq!(j["cpu"], 12.5);
        assert!(j["temp_c"].is_null());
    }

    #[test]
    fn battery_info_defaults_to_not_present() {
        let b = BatteryInfo::default();
        assert!(!b.present);
        assert!(b.health.is_none());
    }
}
