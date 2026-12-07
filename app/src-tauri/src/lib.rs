mod engine;
mod existing_backups;
mod integrity;
mod network;
mod phone_backup;
mod phone_debloat;
mod sysmon;

pub use engine::{is_allowed_action, is_valid_engine_arg};

/// Writes panics to %LOCALAPPDATA%\NexoraKit\crash.log (or the temp folder) so a crash at start-up
/// can be diagnosed from a file instead of a silent exit. Nothing is sent anywhere.
fn install_crash_log() {
    std::panic::set_hook(Box::new(|info| {
        let dir = std::env::var_os("LOCALAPPDATA")
            .map(std::path::PathBuf::from)
            .unwrap_or_else(std::env::temp_dir)
            .join("NexoraKit");
        let _ = std::fs::create_dir_all(&dir);
        let when = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|d| d.as_secs())
            .unwrap_or(0);
        let entry = format!(
            "[unix {when}] NexoraOne Kit {} panic: {info}\n{}\n\n",
            env!("CARGO_PKG_VERSION"),
            std::backtrace::Backtrace::force_capture()
        );
        if let Ok(mut f) = std::fs::OpenOptions::new().create(true).append(true).open(dir.join("crash.log")) {
            use std::io::Write;
            let _ = f.write_all(entry.as_bytes());
        }
        eprintln!("{entry}");
    }));
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    install_crash_log();
    tauri::Builder::default()
        .plugin(tauri_plugin_single_instance::init(|app, _args, _cwd| {
            use tauri::Manager;
            if let Some(w) = app.get_webview_window("main") {
                let _ = w.unminimize();
                let _ = w.set_focus();
            }
        }))
        .plugin(tauri_plugin_updater::Builder::new().build())
        .plugin(tauri_plugin_process::init())
        .plugin(tauri_plugin_opener::init())
        .plugin(tauri_plugin_dialog::init())
        .manage(engine::EngineState::default())
        .manage(sysmon::SysMon::default())
        .manage(phone_backup::PhoneBackup::default())
        .invoke_handler(tauri::generate_handler![
            engine::get_platform_info,
            engine::official_build_status,
            engine::get_catalog,
            engine::is_engine_running,
            engine::run_engine_action,
            engine::cancel_engine,
            engine::run_tool,
            engine::tool_query,
            sysmon::system_snapshot,
            sysmon::battery_info,
            sysmon::toggle_mini_monitor,
            sysmon::close_mini_monitor,
            sysmon::is_mini_monitor_open,
            phone_backup::phone_backup_start,
            phone_backup::phone_backup_status,
            phone_backup::phone_backup_stop,
            phone_backup::phone_backup_cable,
            phone_backup::phone_backup_list,
            existing_backups::backup_folder,
            phone_debloat::phone_debloat_scan,
            phone_debloat::phone_debloat_remove,
            phone_debloat::phone_debloat_restore,
            existing_backups::find_existing_backups,
            existing_backups::remove_old_backup,
            network::net_overview,
            network::net_scan,
            network::net_ports,
            network::net_wake,
            network::net_lookup,
            network::net_ping,
            network::net_public,
            network::net_speed,
            network::net_save_report
        ])
        .run(tauri::generate_context!())
        .expect("error while running NexoraKit");
}
