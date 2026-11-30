fn main() {
    // NexoraKit changes system settings and installs software, so on Windows it asks for
    // administrator rights once at launch (UAC) instead of failing halfway through a task.
    let windows = tauri_build::WindowsAttributes::new().app_manifest(include_str!("nexorakit.exe.manifest"));
    tauri_build::try_build(tauri_build::Attributes::new().windows_attributes(windows))
        .expect("failed to run tauri-build");
}
// proof run: trigger app CI on unchanged v1.3.0 code
