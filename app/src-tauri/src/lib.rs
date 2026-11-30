mod engine;
mod sysmon;

pub use engine::{is_allowed_action, is_valid_engine_arg};

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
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
        .invoke_handler(tauri::generate_handler![
            engine::get_platform_info,
            engine::get_catalog,
            engine::is_engine_running,
            engine::run_engine_action,
            engine::cancel_engine,
            engine::run_tool,
            engine::tool_query,
            sysmon::system_snapshot,
            sysmon::battery_info,
            sysmon::toggle_mini_monitor,
            sysmon::is_mini_monitor_open
        ])
        .run(tauri::generate_context!())
        .expect("error while running NexoraKit");
}
