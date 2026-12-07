//! Remove preinstalled apps from an Android phone over a USB cable, reversibly (#111).
//!
//! Only three command shapes ever reach the phone, all with validated package names:
//!   `pm list packages [-u]`, `pm uninstall -k --user 0 <pkg>` and `cmd package install-existing <pkg>`.
//! "Uninstall for user 0" hides the app for the phone's owner but keeps it on the system partition,
//! so `install-existing` brings it back at any time (also after a factory reset it is back by itself).
//! Removal is limited to a curated list per maker; a "never remove" list guards system parts.

use crate::phone_backup::{find_adb, parse_adb_devices, run_adb};
use serde::{Deserialize, Serialize};
use std::collections::BTreeSet;
use std::fs;
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};
use tauri::{AppHandle, Manager};

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum Tier {
    /// Ads, trackers and promo apps: nothing on the phone depends on them.
    Safe,
    /// Apps some people use (store, browser, music); fine to remove if you don't.
    Balanced,
}

/// (package, label, maker, tier). Every entry can be restored with `install-existing`.
pub const CATALOG: &[(&str, &str, &str, Tier)] = &[
    // Samsung
    ("com.samsung.android.bixby.agent", "Bixby Voice", "Samsung", Tier::Balanced),
    ("com.samsung.android.bixby.wakeup", "Bixby wake-up", "Samsung", Tier::Balanced),
    ("com.samsung.android.visionintelligence", "Bixby Vision", "Samsung", Tier::Balanced),
    ("com.samsung.android.app.tips", "Samsung Tips", "Samsung", Tier::Safe),
    ("com.samsung.android.app.spage", "Samsung Free (left home screen)", "Samsung", Tier::Safe),
    ("com.samsung.android.ardrawing", "AR Doodle", "Samsung", Tier::Safe),
    ("com.samsung.android.aremoji", "AR Emoji", "Samsung", Tier::Balanced),
    ("com.samsung.android.arzone", "AR Zone", "Samsung", Tier::Safe),
    ("com.samsung.android.game.gamehome", "Game Launcher", "Samsung", Tier::Balanced),
    ("com.samsung.android.kidsinstaller", "Samsung Kids installer", "Samsung", Tier::Safe),
    ("com.samsung.android.tvplus", "Samsung TV Plus", "Samsung", Tier::Safe),
    ("com.sec.android.app.sbrowser", "Samsung Internet", "Samsung", Tier::Balanced),
    // Xiaomi, Redmi, POCO
    ("com.miui.analytics", "MIUI Analytics", "Xiaomi", Tier::Safe),
    ("com.miui.msa.global", "MIUI System Ads (MSA)", "Xiaomi", Tier::Safe),
    ("com.miui.daemon", "MIUI usage data (daemon)", "Xiaomi", Tier::Safe),
    ("com.miui.yellowpage", "Yellow Pages", "Xiaomi", Tier::Safe),
    ("com.miui.hybrid", "Quick Apps", "Xiaomi", Tier::Safe),
    ("com.xiaomi.glgm", "Xiaomi Games", "Xiaomi", Tier::Safe),
    ("com.miui.videoplayer", "Mi Video", "Xiaomi", Tier::Balanced),
    ("com.mi.globalbrowser", "Mi Browser", "Xiaomi", Tier::Balanced),
    ("com.xiaomi.mipicks", "GetApps", "Xiaomi", Tier::Balanced),
    // OPPO, Realme, OnePlus (ColorOS / HeyTap)
    ("com.opos.ads", "OPPO ads service", "OPPO/Realme", Tier::Safe),
    ("com.heytap.pictorial", "Lock screen magazine", "OPPO/Realme", Tier::Safe),
    ("com.nearme.instant.platform", "Instant apps", "OPPO/Realme", Tier::Safe),
    ("com.heytap.browser", "HeyTap Browser", "OPPO/Realme", Tier::Balanced),
    ("com.heytap.market", "App Market", "OPPO/Realme", Tier::Balanced),
    ("com.heytap.music", "HeyTap Music", "OPPO/Realme", Tier::Balanced),
    // vivo, iQOO
    ("com.vivo.browser", "vivo Browser", "vivo", Tier::Balanced),
    ("com.bbk.appstore", "V-Appstore", "vivo", Tier::Balanced),
    ("com.vivo.hiboard", "Jovi Smart Scene", "vivo", Tier::Balanced),
    // Preloaded on many brands
    ("com.facebook.appmanager", "Facebook App Manager", "Any", Tier::Safe),
    ("com.facebook.services", "Facebook Services", "Any", Tier::Safe),
    ("com.facebook.system", "Facebook App Installer", "Any", Tier::Safe),
    ("com.facebook.katana", "Facebook", "Any", Tier::Balanced),
    ("com.netflix.partner.activation", "Netflix activation", "Any", Tier::Safe),
    ("com.netflix.mediaclient", "Netflix", "Any", Tier::Balanced),
    ("com.linkedin.android", "LinkedIn", "Any", Tier::Balanced),
    ("com.microsoft.skydrive", "OneDrive", "Any", Tier::Balanced),
    ("com.amazon.mShop.android.shopping", "Amazon Shopping", "Any", Tier::Balanced),
    ("com.spotify.music", "Spotify", "Any", Tier::Balanced),
    ("com.booking", "Booking.com", "Any", Tier::Balanced),
    ("com.google.android.videos", "Google TV", "Google", Tier::Balanced),
    ("com.google.android.apps.youtube.music", "YouTube Music", "Google", Tier::Balanced),
    ("com.google.android.apps.tachyon", "Google Meet (Duo)", "Google", Tier::Balanced),
];

/// Parts the phone needs. Never removed, even if someone edits the catalog by mistake.
const NEVER: &[&str] = &[
    "android",
    "com.android.systemui",
    "com.android.settings",
    "com.android.phone",
    "com.android.server.telecom",
    "com.android.vending",
    "com.google.android.gms",
    "com.google.android.gsf",
    "com.android.packageinstaller",
    "com.google.android.packageinstaller",
    "com.android.permissioncontroller",
    "com.google.android.permissioncontroller",
    "com.android.shell",
    "com.android.bluetooth",
    "com.android.nfc",
    "com.android.se",
    "com.android.keychain",
    "com.android.externalstorage",
    "com.android.mms.service",
    "com.android.launcher3",
    "com.sec.android.app.launcher",
    "com.miui.home",
    "com.samsung.android.honeyboard",
    "com.google.android.inputmethod.latin",
    "com.nexoraonesolution.nexorakit",
];
const NEVER_PREFIXES: &[&str] = &[
    "com.android.providers.",
    "com.android.networkstack",
    "com.android.inputmethod",
    "com.google.android.ext.",
    "com.qualcomm.",
    "com.qti.",
    "com.mediatek.",
    "android.",
];

pub fn valid_package(p: &str) -> bool {
    !p.is_empty()
        && p.len() <= 200
        && p.contains('.')
        && p.chars().all(|c| c.is_ascii_alphanumeric() || c == '.' || c == '_')
        && !p.starts_with('.')
        && !p.ends_with('.')
}

fn valid_serial(s: &str) -> bool {
    !s.is_empty() && s.len() <= 100 && s.chars().all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | ':' | '-'))
}

pub fn is_never(p: &str) -> bool {
    NEVER.contains(&p) || NEVER_PREFIXES.iter().any(|pre| p.starts_with(pre))
}

fn catalog_entry(p: &str) -> Option<&'static (&'static str, &'static str, &'static str, Tier)> {
    CATALOG.iter().find(|e| e.0 == p)
}

/// Parses `pm list packages` output ("package:com.example") into names.
pub fn parse_packages(text: &str) -> BTreeSet<String> {
    text.lines()
        .filter_map(|l| l.trim().strip_prefix("package:"))
        .map(|p| p.trim().to_string())
        .filter(|p| valid_package(p))
        .collect()
}

#[derive(Serialize, Clone, Debug)]
#[serde(rename_all = "camelCase")]
pub struct PhoneApp {
    pub package: String,
    pub label: String,
    pub maker: String,
    /// "safe" / "balanced", or "removed" for an app taken off earlier that is not in the catalog.
    pub tier: String,
    pub installed: bool,
}

#[derive(Serialize, Clone, Debug)]
#[serde(rename_all = "camelCase")]
pub struct PhoneScan {
    pub serial: String,
    pub phone: String,
    pub maker: String,
    pub apps: Vec<PhoneApp>,
    pub restore_file: String,
}

#[derive(Serialize, Clone, Debug)]
#[serde(rename_all = "camelCase")]
pub struct ActionResult {
    pub package: String,
    pub ok: bool,
    pub message: String,
}

/// Builds the list shown to the user from what the phone reports.
pub fn build_apps(installed: &BTreeSet<String>, all: &BTreeSet<String>) -> Vec<PhoneApp> {
    let mut apps: Vec<PhoneApp> = CATALOG
        .iter()
        .filter(|(p, ..)| all.contains(*p) && !is_never(p))
        .map(|(p, label, maker, tier)| PhoneApp {
            package: (*p).into(),
            label: (*label).into(),
            maker: (*maker).into(),
            tier: if *tier == Tier::Safe { "safe" } else { "balanced" }.into(),
            installed: installed.contains(*p),
        })
        .collect();
    // Apps removed for this user earlier (by us or another tool) can always be restored.
    for p in all.difference(installed) {
        if catalog_entry(p).is_none() && !is_never(p) {
            apps.push(PhoneApp { package: p.clone(), label: p.clone(), maker: "Other".into(), tier: "removed".into(), installed: false });
        }
    }
    apps
}

fn adb() -> Result<PathBuf, String> {
    find_adb().ok_or_else(|| {
        "Android Platform-Tools (adb) is not installed on this PC. Install \"Android SDK Platform-Tools\" from Google \
         (winget id Google.PlatformTools), then try again."
            .to_string()
    })
}

fn phone_serial(adb: &Path) -> Result<String, String> {
    let devices = parse_adb_devices(&run_adb(adb, &["devices"])?);
    match devices.iter().find(|(_, state)| state == "device") {
        Some((s, _)) if valid_serial(s) => Ok(s.clone()),
        Some(_) => Err("The phone reported an unexpected serial number.".into()),
        None if devices.iter().any(|(_, st)| st == "unauthorized") => {
            Err("Your phone is asking whether to allow USB debugging. Tap Allow on the phone, then try again.".into())
        }
        None => Err("No phone found on the cable. Plug the phone in, turn on USB debugging (Settings › Developer options), then try again.".into()),
    }
}

fn prop(adb: &Path, serial: &str, name: &str) -> String {
    run_adb(adb, &["-s", serial, "shell", "getprop", name]).map(|s| s.trim().to_string()).unwrap_or_default()
}

fn restore_dir(app: &AppHandle) -> Result<PathBuf, String> {
    let docs = app.path().document_dir().map_err(|e| format!("Could not find your Documents folder: {e}"))?;
    Ok(docs.join("NexoraOne Kit").join("Phone debloat"))
}

fn restore_file(app: &AppHandle, serial: &str) -> Result<PathBuf, String> {
    Ok(restore_dir(app)?.join(format!("{serial}.json")))
}

#[derive(Serialize, Deserialize, Default)]
struct RestoreList {
    phone: String,
    removed: Vec<RestoreEntry>,
}

#[derive(Serialize, Deserialize, Clone)]
struct RestoreEntry {
    package: String,
    label: String,
    removed_at: u64,
}

fn scan(app: &AppHandle) -> Result<PhoneScan, String> {
    let adb = adb()?;
    let serial = phone_serial(&adb)?;
    let maker = prop(&adb, &serial, "ro.product.manufacturer");
    let model = prop(&adb, &serial, "ro.product.model");
    let installed = parse_packages(&run_adb(&adb, &["-s", &serial, "shell", "pm", "list", "packages"])?);
    let all = parse_packages(&run_adb(&adb, &["-s", &serial, "shell", "pm", "list", "packages", "-u"])?);
    Ok(PhoneScan {
        phone: format!("{maker} {model}").trim().to_string(),
        maker,
        apps: build_apps(&installed, &all),
        restore_file: restore_file(app, &serial)?.to_string_lossy().into_owned(),
        serial,
    })
}

fn remove(app: &AppHandle, serial: &str, packages: &[String]) -> Result<Vec<ActionResult>, String> {
    if !valid_serial(serial) {
        return Err("Unknown phone.".into());
    }
    let adb = adb()?;
    let mut results = Vec::new();
    let mut removed = Vec::new();
    for p in packages {
        let entry = match catalog_entry(p) {
            Some(e) if valid_package(p) && !is_never(p) => e,
            _ => {
                results.push(ActionResult { package: p.clone(), ok: false, message: "Not on the list of apps that are safe to remove.".into() });
                continue;
            }
        };
        let out = run_adb(&adb, &["-s", serial, "shell", "pm", "uninstall", "-k", "--user", "0", p]);
        let ok = matches!(&out, Ok(t) if t.contains("Success"));
        if ok {
            removed.push(RestoreEntry { package: p.clone(), label: entry.1.into(), removed_at: now() });
        }
        results.push(ActionResult {
            package: p.clone(),
            ok,
            message: if ok {
                "Removed".into()
            } else {
                match out {
                    Ok(t) | Err(t) => t.trim().chars().take(200).collect(),
                }
            },
        });
    }
    if !removed.is_empty() {
        save_restore_list(app, serial, &adb, removed)?;
    }
    Ok(results)
}

fn restore(serial: &str, packages: &[String]) -> Result<Vec<ActionResult>, String> {
    if !valid_serial(serial) {
        return Err("Unknown phone.".into());
    }
    let adb = adb()?;
    Ok(packages
        .iter()
        .map(|p| {
            if !valid_package(p) {
                return ActionResult { package: p.clone(), ok: false, message: "Not a valid app name.".into() };
            }
            let out = run_adb(&adb, &["-s", serial, "shell", "cmd", "package", "install-existing", p]);
            let ok = matches!(&out, Ok(t) if t.contains("installed for user") || t.contains("Success"));
            ActionResult {
                package: p.clone(),
                ok,
                message: if ok { "Restored".into() } else { out.unwrap_or_else(|e| e).trim().chars().take(200).collect() },
            }
        })
        .collect())
}

fn save_restore_list(app: &AppHandle, serial: &str, adb: &Path, entries: Vec<RestoreEntry>) -> Result<(), String> {
    let path = restore_file(app, serial)?;
    if let Some(dir) = path.parent() {
        fs::create_dir_all(dir).map_err(|e| format!("Could not create {}: {e}", dir.display()))?;
    }
    let mut list: RestoreList = fs::read_to_string(&path).ok().and_then(|t| serde_json::from_str(&t).ok()).unwrap_or_default();
    if list.phone.is_empty() {
        list.phone = format!("{} {}", prop(adb, serial, "ro.product.manufacturer"), prop(adb, serial, "ro.product.model")).trim().to_string();
    }
    for e in entries {
        list.removed.retain(|x| x.package != e.package);
        list.removed.push(e);
    }
    let text = serde_json::to_string_pretty(&list).map_err(|e| e.to_string())?;
    fs::write(&path, text).map_err(|e| format!("Could not save the restore list: {e}"))
}

fn now() -> u64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0)
}

#[tauri::command]
pub async fn phone_debloat_scan(app: AppHandle) -> Result<PhoneScan, String> {
    tauri::async_runtime::spawn_blocking(move || scan(&app)).await.map_err(|e| e.to_string())?
}

#[tauri::command]
pub async fn phone_debloat_remove(app: AppHandle, serial: String, packages: Vec<String>) -> Result<Vec<ActionResult>, String> {
    tauri::async_runtime::spawn_blocking(move || remove(&app, &serial, &packages)).await.map_err(|e| e.to_string())?
}

#[tauri::command]
pub async fn phone_debloat_restore(serial: String, packages: Vec<String>) -> Result<Vec<ActionResult>, String> {
    tauri::async_runtime::spawn_blocking(move || restore(&serial, &packages)).await.map_err(|e| e.to_string())?
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn package_names_are_validated() {
        assert!(valid_package("com.miui.analytics"));
        assert!(valid_package("com.facebook.app_manager"));
        assert!(!valid_package("com.x;reboot"));
        assert!(!valid_package("com.x pm"));
        assert!(!valid_package("noDot"));
        assert!(!valid_package(".com.x"));
        assert!(!valid_package("com.x'$(id)"));
    }

    #[test]
    fn catalog_never_contains_protected_or_duplicate_apps() {
        let mut seen = BTreeSet::new();
        for (p, label, ..) in CATALOG {
            assert!(valid_package(p), "{p}");
            assert!(!is_never(p), "{p} is protected");
            assert!(!label.is_empty());
            assert!(seen.insert(*p), "{p} listed twice");
        }
    }

    #[test]
    fn system_parts_are_protected() {
        for p in ["com.android.systemui", "com.google.android.gms", "com.android.providers.media", "com.qualcomm.qti.telephony", "android"] {
            assert!(is_never(p), "{p}");
        }
        assert!(!is_never("com.miui.analytics"));
    }

    #[test]
    fn lists_catalog_apps_and_earlier_removals() {
        let installed = parse_packages("package:com.miui.analytics\npackage:com.android.systemui\npackage:com.whatsapp\n");
        let all = parse_packages(
            "package:com.miui.analytics\npackage:com.android.systemui\npackage:com.whatsapp\npackage:com.miui.msa.global\npackage:com.vendor.thing\npackage:com.android.providers.media\n",
        );
        let apps = build_apps(&installed, &all);
        let get = |p: &str| apps.iter().find(|a| a.package == p);
        assert!(get("com.miui.analytics").is_some_and(|a| a.installed && a.tier == "safe"));
        assert!(get("com.miui.msa.global").is_some_and(|a| !a.installed));
        assert!(get("com.vendor.thing").is_some_and(|a| a.tier == "removed"));
        assert!(get("com.whatsapp").is_none(), "user apps are not offered");
        assert!(get("com.android.systemui").is_none());
        assert!(get("com.android.providers.media").is_none(), "protected even when removed");
    }
}
