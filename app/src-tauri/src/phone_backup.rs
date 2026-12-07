//! Receives backups from the NexoraOne Kit Android app, over Wi-Fi or a USB cable.
//!
//! The PC listens on a random TCP port only while the user has "Phone backup" open. The phone
//! learns the address and a fresh 32-byte key from a QR code on screen (Wi-Fi), or the PC hands
//! them over itself through adb (USB cable, `adb reverse`). Every request is signed with that key
//! (HMAC-SHA256, ±2 minutes, each signature accepted once). The backup file is already encrypted
//! with the user's password on the phone, so the PC only ever stores ciphertext.
//!
//! Wire format, one request per connection (must match android/.../pcbackup/PcLink.kt):
//!   request:  NXK1 <METHOD> <path?query> <unix-seconds> <hmac-hex>\n
//!   upload:   then chunks of [4-byte big-endian length][bytes], ending with a 0 length
//!   reply:    OK <json>\n   or   ERR <message>\n
//!   download: OK {"size":N}\n then N bytes

use serde::Serialize;
use sha2::{Digest, Sha256};
use std::collections::VecDeque;
use std::fs;
use std::io::{BufRead, BufReader, BufWriter, Read, Write};
use std::net::{TcpListener, TcpStream, UdpSocket};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};
use tauri::{AppHandle, Manager, State};

#[cfg(windows)]
use std::os::windows::process::CommandExt;
#[cfg(windows)]
const CREATE_NO_WINDOW: u32 = 0x0800_0000;

const MAX_LINE: u64 = 4096;
const MAX_CHUNK: usize = 1 << 20;
const TIME_WINDOW_SECS: i64 = 120;
const IDLE_STOP: Duration = Duration::from_secs(30 * 60);
const PREFERRED_PORT: u16 = 47821;
const MAX_CONNECTIONS: usize = 4;
const MAX_EVENTS: usize = 30;
const ANDROID_PACKAGE: &str = "com.nexoraonesolution.nexorakit";
const ANDROID_ACTION: &str = "com.nexoraonesolution.nexorakit.action.BACKUP_WITH_PC";

// ---------------------------------------------------------------------------------------------
// Small pure helpers (unit-tested below).

pub fn hmac_sha256(key: &[u8], msg: &[u8]) -> [u8; 32] {
    let mut k = [0u8; 64];
    if key.len() > 64 {
        k[..32].copy_from_slice(&Sha256::digest(key));
    } else {
        k[..key.len()].copy_from_slice(key);
    }
    let mut ipad = [0x36u8; 64];
    let mut opad = [0x5cu8; 64];
    for ((i, o), kb) in ipad.iter_mut().zip(opad.iter_mut()).zip(k.iter()) {
        *i ^= kb;
        *o ^= kb;
    }
    let inner = Sha256::new().chain_update(ipad).chain_update(msg).finalize();
    Sha256::new().chain_update(opad).chain_update(inner).finalize().into()
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

/// Same signature as `PcAuth.sign` on the phone.
pub fn sign(key: &[u8], method: &str, path_and_query: &str, unix_seconds: i64) -> String {
    hex(&hmac_sha256(key, format!("{method}\n{path_and_query}\n{unix_seconds}").as_bytes()))
}

fn ct_eq(a: &[u8], b: &[u8]) -> bool {
    a.len() == b.len() && a.iter().zip(b).fold(0u8, |acc, (x, y)| acc | (x ^ y)) == 0
}

fn b64url(bytes: &[u8]) -> String {
    const T: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
    let mut out = String::new();
    for c in bytes.chunks(3) {
        let n = (u32::from(c[0]) << 16) | (u32::from(*c.get(1).unwrap_or(&0)) << 8) | u32::from(*c.get(2).unwrap_or(&0));
        let take = c.len() + 1;
        for i in 0..take {
            out.push(T[((n >> (18 - 6 * i)) & 63) as usize] as char);
        }
    }
    out
}

fn url_encode(s: &str) -> String {
    let mut out = String::new();
    for b in s.bytes() {
        if b.is_ascii_alphanumeric() || b"-_.~".contains(&b) {
            out.push(b as char);
        } else {
            out.push_str(&format!("%{b:02X}"));
        }
    }
    out
}

fn url_decode(s: &str) -> String {
    let bytes = s.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        match bytes[i] {
            b'+' => out.push(b' '),
            b'%' if i + 2 < bytes.len() => {
                match std::str::from_utf8(&bytes[i + 1..i + 3]).ok().and_then(|h| u8::from_str_radix(h, 16).ok()) {
                    Some(v) => {
                        out.push(v);
                        i += 2;
                    }
                    None => out.push(b'%'),
                }
            }
            b => out.push(b),
        }
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn query_params(query: &str) -> Vec<(String, String)> {
    query
        .split('&')
        .filter_map(|p| {
            let (k, v) = p.split_once('=')?;
            if k.is_empty() {
                None
            } else {
                Some((url_decode(k), url_decode(v)))
            }
        })
        .collect()
}

fn param<'a>(params: &'a [(String, String)], name: &str) -> Option<&'a str> {
    params.iter().find(|(k, _)| k == name).map(|(_, v)| v.as_str())
}

/// The folder a phone's backups are filed under. Same rule as `PcBackupNames.deviceFolder`.
pub fn device_folder(model: &str) -> String {
    let mapped: String = model
        .chars()
        .map(|c| if c.is_ascii_alphanumeric() || " ._-".contains(c) { c } else { '_' })
        .collect();
    let trim = |s: &str| s.trim_matches(|c| c == ' ' || c == '.').to_string();
    let clean = trim(&trim(&mapped).chars().take(60).collect::<String>());
    if clean.is_empty() {
        return "Phone".into();
    }
    let stem = clean.split('.').next().unwrap_or("").to_ascii_uppercase();
    let reserved = matches!(stem.as_str(), "CON" | "PRN" | "AUX" | "NUL")
        || ((stem.starts_with("COM") || stem.starts_with("LPT")) && stem.len() == 4 && stem.as_bytes()[3].is_ascii_digit());
    if reserved {
        format!("_{clean}")
    } else {
        clean
    }
}

fn valid_stamp(s: &str) -> bool {
    let b = s.as_bytes();
    b.len() == 15 && b[8] == b'-' && b.iter().enumerate().all(|(i, c)| i == 8 || c.is_ascii_digit())
}

/// Reads [len][bytes] chunks until the 0-length end marker. `on_progress` returns false to abort.
/// Without the end marker the upload counts as failed, so a half-sent backup is never kept.
pub fn receive_chunks<R: Read, W: Write>(r: &mut R, w: &mut W, mut on_progress: impl FnMut(u64) -> bool) -> Result<u64, String> {
    let mut total = 0u64;
    let mut buf = vec![0u8; MAX_CHUNK];
    loop {
        let mut len = [0u8; 4];
        r.read_exact(&mut len).map_err(|_| "the phone stopped sending before the backup was complete".to_string())?;
        let n = u32::from_be_bytes(len) as usize;
        if n == 0 {
            return Ok(total);
        }
        if n > MAX_CHUNK {
            return Err("bad data from the phone".into());
        }
        r.read_exact(&mut buf[..n]).map_err(|_| "the phone stopped sending before the backup was complete".to_string())?;
        w.write_all(&buf[..n]).map_err(|e| format!("could not write the backup on this PC: {e}"))?;
        total += n as u64;
        if !on_progress(total) {
            return Err("stopped on this PC".into());
        }
    }
}

/// Parses `adb devices` output into (serial, state).
pub fn parse_adb_devices(text: &str) -> Vec<(String, String)> {
    text.lines()
        .skip_while(|l| !l.starts_with("List of devices"))
        .skip(1)
        .filter_map(|l| {
            let mut it = l.split_whitespace();
            Some((it.next()?.to_string(), it.next()?.to_string()))
        })
        .collect()
}

fn now_secs() -> i64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs() as i64).unwrap_or(0)
}

// ---------------------------------------------------------------------------------------------
// Session state.

#[derive(Serialize, Clone, Debug)]
#[serde(rename_all = "camelCase")]
pub struct BackupEntry {
    pub device: String,
    pub name: String,
    pub size: u64,
    pub modified: i64,
    pub path: String,
}

#[derive(Serialize, Clone, Debug)]
#[serde(rename_all = "camelCase")]
pub struct Transfer {
    pub device: String,
    pub bytes: u64,
    pub total: Option<u64>,
    pub sending: bool,
}

#[derive(Serialize, Clone, Debug)]
pub struct Event {
    pub at: i64,
    pub kind: &'static str,
    pub text: String,
}

#[derive(Serialize, Clone, Debug, Default)]
#[serde(rename_all = "camelCase")]
pub struct Status {
    pub running: bool,
    pub port: u16,
    pub pc_name: String,
    pub wifi_ip: Option<String>,
    /// nxkpc:// link for the QR code (Wi-Fi). None when the PC has no network address.
    pub link: Option<String>,
    pub folder: String,
    pub transfer: Option<Transfer>,
    pub events: Vec<Event>,
}

struct Live {
    transfer: Option<Transfer>,
    events: VecDeque<Event>,
    seen: VecDeque<(i64, String)>,
    last_activity: Instant,
}

struct Session {
    key: [u8; 32],
    port: u16,
    pc_name: String,
    wifi_ip: Option<String>,
    root: PathBuf,
    stop: AtomicBool,
    connections: AtomicUsize,
    live: Mutex<Live>,
}

impl Session {
    fn link(&self, host: &str) -> String {
        format!(
            "nxkpc://pair?v=1&h={}&p={}&k={}&n={}",
            url_encode(host),
            self.port,
            b64url(&self.key),
            url_encode(&self.pc_name)
        )
    }

    fn event(&self, kind: &'static str, text: impl Into<String>) {
        if let Ok(mut l) = self.live.lock() {
            l.events.push_front(Event { at: now_secs(), kind, text: text.into() });
            l.events.truncate(MAX_EVENTS);
        }
    }

    fn touch(&self) {
        if let Ok(mut l) = self.live.lock() {
            l.last_activity = Instant::now();
        }
    }

    fn set_transfer(&self, t: Option<Transfer>) {
        if let Ok(mut l) = self.live.lock() {
            l.transfer = t;
            l.last_activity = Instant::now();
        }
    }

    fn status(&self) -> Status {
        let l = self.live.lock().ok();
        Status {
            running: !self.stop.load(Ordering::SeqCst),
            port: self.port,
            pc_name: self.pc_name.clone(),
            wifi_ip: self.wifi_ip.clone(),
            // Every local address of this PC (Wi-Fi and Ethernet); the phone tries them in order.
            link: self.wifi_ip.as_deref().map(|ips| self.link(ips)),
            folder: self.root.display().to_string(),
            transfer: l.as_ref().and_then(|l| l.transfer.clone()),
            events: l.map(|l| l.events.iter().cloned().collect()).unwrap_or_default(),
        }
    }

    /// Checks the request signature and time, and that it was not used before.
    fn authorize(&self, method: &str, path_and_query: &str, time: &str, mac: &str) -> bool {
        let Ok(t) = time.parse::<i64>() else { return false };
        let now = now_secs();
        if (now - t).abs() > TIME_WINDOW_SECS {
            return false;
        }
        let expected = sign(&self.key, method, path_and_query, t);
        if !ct_eq(expected.as_bytes(), mac.to_ascii_lowercase().as_bytes()) {
            return false;
        }
        let Ok(mut l) = self.live.lock() else { return false };
        while l.seen.back().is_some_and(|(at, _)| *at < now - 2 * TIME_WINDOW_SECS) {
            l.seen.pop_back();
        }
        if l.seen.iter().any(|(_, m)| m == &expected) {
            return false;
        }
        l.seen.push_front((now, expected));
        true
    }
}

#[derive(Default)]
pub struct PhoneBackup {
    session: Mutex<Option<Arc<Session>>>,
}

impl PhoneBackup {
    fn current(&self) -> Option<Arc<Session>> {
        self.session.lock().ok()?.as_ref().filter(|s| !s.stop.load(Ordering::SeqCst)).cloned()
    }
}

// ---------------------------------------------------------------------------------------------
// Files on the PC.

fn backups_root(app: &AppHandle) -> Result<PathBuf, String> {
    let docs = app.path().document_dir().map_err(|e| format!("Could not find your Documents folder: {e}"))?;
    Ok(docs.join("NexoraOne Kit").join("Phone backups"))
}

fn list_device(root: &Path, folder: &str) -> Vec<BackupEntry> {
    let dir = root.join(folder);
    let mut out: Vec<BackupEntry> = fs::read_dir(&dir)
        .map(|rd| {
            rd.filter_map(Result::ok)
                .filter_map(|e| {
                    let name = e.file_name().to_string_lossy().to_string();
                    let meta = e.metadata().ok()?;
                    if !meta.is_file() || name.starts_with('.') || !name.to_ascii_lowercase().ends_with(".nkbackup") {
                        return None;
                    }
                    let modified = meta
                        .modified()
                        .ok()
                        .and_then(|m| m.duration_since(UNIX_EPOCH).ok())
                        .map(|d| d.as_secs() as i64)
                        .unwrap_or(0);
                    Some(BackupEntry { device: folder.to_string(), path: e.path().display().to_string(), name, size: meta.len(), modified })
                })
                .collect()
        })
        .unwrap_or_default();
    out.sort_by_key(|b| std::cmp::Reverse(b.modified));
    out
}

/// Only names that are really in this phone's folder are accepted, so a request can never reach
/// any other file on the PC.
fn existing_backup(root: &Path, folder: &str, name: &str) -> Option<PathBuf> {
    list_device(root, folder).into_iter().find(|b| b.name == name).map(|b| PathBuf::from(b.path))
}

fn human_size(bytes: u64) -> String {
    if bytes >= 1 << 30 {
        format!("{:.1} GB", bytes as f64 / (1u64 << 30) as f64)
    } else {
        format!("{:.1} MB", bytes as f64 / (1u64 << 20) as f64)
    }
}

// ---------------------------------------------------------------------------------------------
// Network.

fn reply_ok(w: &mut impl Write, json: &serde_json::Value) -> std::io::Result<()> {
    w.write_all(format!("OK {json}\n").as_bytes())?;
    w.flush()
}

fn reply_err(w: &mut impl Write, msg: &str) {
    let _ = w.write_all(format!("ERR {}\n", msg.replace('\n', " ")).as_bytes());
    let _ = w.flush();
}

fn handle(session: &Session, stream: TcpStream) {
    let _ = stream.set_nonblocking(false);
    let _ = stream.set_read_timeout(Some(Duration::from_secs(60)));
    let _ = stream.set_write_timeout(Some(Duration::from_secs(60)));
    let Ok(read_half) = stream.try_clone() else { return };
    let mut reader = BufReader::with_capacity(256 * 1024, read_half);
    let mut writer = BufWriter::with_capacity(256 * 1024, stream);

    let mut line = String::new();
    if (&mut reader).take(MAX_LINE).read_line(&mut line).is_err() || !line.ends_with('\n') {
        return;
    }
    let parts: Vec<&str> = line.trim_end().split(' ').collect();
    if parts.len() != 5 || parts[0] != "NXK1" {
        reply_err(&mut writer, "not a NexoraOne Kit request");
        return;
    }
    let (method, pq, time, mac) = (parts[1], parts[2], parts[3], parts[4]);
    if !session.authorize(method, pq, time, mac) {
        session.event("error", "A phone tried to connect with an old or wrong QR code.");
        reply_err(&mut writer, "auth: scan the QR code again");
        return;
    }
    session.touch();
    let (path, query) = pq.split_once('?').unwrap_or((pq, ""));
    let params = query_params(query);
    let device = param(&params, "device").unwrap_or("Phone").to_string();
    let folder = device_folder(&device);

    let result = match (method, path) {
        ("GET", "/v1/hello") => hello(session, &folder, &mut writer),
        ("PUT", "/v1/backup") => upload(session, &device, &folder, &params, &mut reader, &mut writer),
        ("GET", "/v1/file") => download(session, &device, &folder, &params, &mut writer),
        _ => Err("unknown request".into()),
    };
    if let Err(e) = result {
        reply_err(&mut writer, &e);
    }
}

fn hello(session: &Session, folder: &str, w: &mut impl Write) -> Result<(), String> {
    let backups: Vec<serde_json::Value> = list_device(&session.root, folder)
        .into_iter()
        .map(|b| serde_json::json!({ "name": b.name, "size": b.size, "modified": b.modified }))
        .collect();
    reply_ok(w, &serde_json::json!({ "pc": session.pc_name, "backups": backups })).map_err(|e| e.to_string())
}

fn upload(
    session: &Session,
    device: &str,
    folder: &str,
    params: &[(String, String)],
    r: &mut impl Read,
    w: &mut impl Write,
) -> Result<(), String> {
    let stamp = param(params, "stamp").unwrap_or("");
    if !valid_stamp(stamp) {
        return Err("bad backup time".into());
    }
    let replace = match param(params, "mode") {
        Some("new") => None,
        Some("replace") => {
            let name = param(params, "replace").ok_or("no backup to replace was named")?;
            Some(existing_backup(&session.root, folder, name).ok_or("the backup to replace is no longer on the PC")?)
        }
        _ => return Err("bad save mode".into()),
    };
    let dir = session.root.join(folder);
    fs::create_dir_all(&dir).map_err(|e| format!("could not create the backup folder on the PC: {e}"))?;

    let base = format!("NexoraOneKit-Backup-{stamp}");
    let mut name = format!("{base}.nkbackup");
    let mut n = 2;
    while dir.join(&name).exists() && replace.as_deref() != Some(dir.join(&name).as_path()) {
        name = format!("{base}-{n}.nkbackup");
        n += 1;
    }
    let final_path = dir.join(&name);
    let part_path = dir.join(format!(".{name}.part"));

    session.event("info", format!("Receiving a backup from {device}..."));
    session.set_transfer(Some(Transfer { device: device.to_string(), bytes: 0, total: None, sending: false }));
    let received = receive_to_file(session, r, &part_path, &final_path);
    session.set_transfer(None);

    match received {
        Ok(total) => {
            // The old backup goes only now, after the new one is completely saved.
            let mut note = String::new();
            if let Some(old) = replace.filter(|p| p != &final_path) {
                if fs::remove_file(&old).is_err() {
                    note = " (the older backup could not be removed)".into();
                }
            }
            session.event("ok", format!("Saved a backup of {device}: {name}, {}{note}.", human_size(total)));
            reply_ok(w, &serde_json::json!({ "saved": name })).map_err(|e| e.to_string())
        }
        Err(e) => {
            let _ = fs::remove_file(&part_path);
            session.event("error", format!("The backup from {device} did not finish ({e}). Nothing was saved and older backups were kept."));
            Err(e)
        }
    }
}

fn progress(session: &Session, bytes: u64) -> bool {
    if let Ok(mut l) = session.live.lock() {
        l.last_activity = Instant::now();
        if let Some(t) = l.transfer.as_mut() {
            t.bytes = bytes;
        }
    }
    !session.stop.load(Ordering::SeqCst)
}

fn receive_to_file(session: &Session, r: &mut impl Read, part_path: &Path, final_path: &Path) -> Result<u64, String> {
    let fail = |e: std::io::Error| format!("could not save on the PC: {e}");
    let mut file = BufWriter::with_capacity(1 << 20, fs::File::create(part_path).map_err(fail)?);
    let total = receive_chunks(r, &mut file, |bytes| progress(session, bytes))?;
    let file = file.into_inner().map_err(|e| fail(e.into_error()))?;
    file.sync_all().map_err(fail)?;
    drop(file);
    fs::rename(part_path, final_path).map_err(fail)?;
    Ok(total)
}

fn send_file(session: &Session, file: &mut fs::File, size: u64, w: &mut impl Write) -> Result<(), String> {
    reply_ok(w, &serde_json::json!({ "size": size })).map_err(|e| e.to_string())?;
    let mut buf = vec![0u8; 256 * 1024];
    let mut done = 0u64;
    loop {
        let n = file.read(&mut buf).map_err(|e| e.to_string())?;
        if n == 0 {
            break;
        }
        w.write_all(&buf[..n]).map_err(|e| e.to_string())?;
        done += n as u64;
        if !progress(session, done) {
            return Err("stopped on this PC".to_string());
        }
    }
    w.flush().map_err(|e| e.to_string())
}

fn download(session: &Session, device: &str, folder: &str, params: &[(String, String)], w: &mut impl Write) -> Result<(), String> {
    let name = param(params, "name").unwrap_or("");
    let path = existing_backup(&session.root, folder, name).ok_or("that backup is not on the PC")?;
    let mut file = fs::File::open(&path).map_err(|e| format!("could not open the backup: {e}"))?;
    let size = file.metadata().map_err(|e| e.to_string())?.len();
    session.event("info", format!("Sending {name} to {device}..."));
    session.set_transfer(Some(Transfer { device: device.to_string(), bytes: 0, total: Some(size), sending: true }));
    let sent = send_file(session, &mut file, size, w);
    session.set_transfer(None);
    match &sent {
        Ok(()) => session.event("ok", format!("Sent {name} to {device}.")),
        Err(e) => session.event("error", format!("Sending {name} to {device} stopped ({e}).")),
    }
    // The reply line is already out; a failure here just ends the connection.
    Ok(())
}

fn serve(session: Arc<Session>, listener: TcpListener) {
    loop {
        if session.stop.load(Ordering::SeqCst) {
            break;
        }
        let idle = session.live.lock().map(|l| l.last_activity.elapsed()).unwrap_or_default();
        if idle > IDLE_STOP && session.connections.load(Ordering::SeqCst) == 0 {
            session.event("info", "Stopped after 30 minutes without a phone. Press Connect a phone and scan the new QR code.");
            session.stop.store(true, Ordering::SeqCst);
            break;
        }
        match listener.accept() {
            Ok((stream, _)) => {
                if session.connections.load(Ordering::SeqCst) >= MAX_CONNECTIONS {
                    continue;
                }
                session.connections.fetch_add(1, Ordering::SeqCst);
                let s = Arc::clone(&session);
                std::thread::spawn(move || {
                    handle(&s, stream);
                    s.connections.fetch_sub(1, Ordering::SeqCst);
                });
            }
            Err(_) => std::thread::sleep(Duration::from_millis(200)),
        }
    }
}

/// The PC's address on the local network (no packet is sent; this only asks the OS for a route).
/// This PC's local IPv4 addresses, comma-separated, home-network ranges first (192.168, 172.16-31,
/// then 10.x). Tailscale/CGNAT (100.64/10), loopback and link-local addresses are left out.
pub(crate) fn lan_ip() -> Option<String> {
    let mut ips: Vec<std::net::Ipv4Addr> = Vec::new();
    for target in ["192.168.255.255:1", "172.31.255.255:1", "10.255.255.255:1", "8.8.8.8:80"] {
        let found = UdpSocket::bind("0.0.0.0:0")
            .ok()
            .and_then(|s| s.connect(target).ok().and_then(|_| s.local_addr().ok()));
        if let Some(std::net::SocketAddr::V4(a)) = found {
            let ip = *a.ip();
            if is_lan_v4(ip) && !ips.contains(&ip) {
                ips.push(ip);
            }
        }
    }
    ips.sort_by_key(|ip| lan_rank(*ip));
    (!ips.is_empty()).then(|| ips.iter().map(|ip| ip.to_string()).collect::<Vec<_>>().join(","))
}

pub(crate) fn is_lan_v4(ip: std::net::Ipv4Addr) -> bool {
    let o = ip.octets();
    ip.is_private() && !ip.is_loopback() && !ip.is_link_local() && !(o[0] == 100 && (64..128).contains(&o[1]))
}

fn lan_rank(ip: std::net::Ipv4Addr) -> u8 {
    match ip.octets() {
        [192, 168, ..] => 0,
        [172, ..] => 1,
        _ => 2,
    }
}

// ---------------------------------------------------------------------------------------------
// USB cable (adb).

pub(crate) fn find_adb() -> Option<PathBuf> {
    let exe = format!("adb{}", std::env::consts::EXE_SUFFIX);
    let mut candidates: Vec<PathBuf> = Vec::new();
    for var in ["ANDROID_HOME", "ANDROID_SDK_ROOT"] {
        if let Some(v) = std::env::var_os(var) {
            candidates.push(PathBuf::from(v).join("platform-tools").join(&exe));
        }
    }
    if let Some(l) = std::env::var_os("LOCALAPPDATA").map(PathBuf::from) {
        candidates.push(l.join("Android").join("Sdk").join("platform-tools").join(&exe));
        candidates.push(l.join("Microsoft").join("WinGet").join("Links").join(&exe));
    }
    if let Some(path) = std::env::var_os("PATH") {
        candidates.extend(std::env::split_paths(&path).map(|d| d.join(&exe)));
    }
    candidates.into_iter().find(|p| p.is_file())
}

pub(crate) fn run_adb(adb: &Path, args: &[&str]) -> Result<String, String> {
    let mut cmd = Command::new(adb);
    cmd.args(args).stdin(Stdio::null()).stdout(Stdio::piped()).stderr(Stdio::piped());
    #[cfg(windows)]
    cmd.creation_flags(CREATE_NO_WINDOW);
    let mut child = cmd.spawn().map_err(|e| format!("Could not start adb: {e}"))?;
    let started = Instant::now();
    loop {
        match child.try_wait() {
            Ok(Some(_)) => break,
            Ok(None) if started.elapsed() > Duration::from_secs(25) => {
                let _ = child.kill();
                return Err("adb did not answer. Unplug the cable, plug it in again and retry.".into());
            }
            Ok(None) => std::thread::sleep(Duration::from_millis(100)),
            Err(e) => return Err(e.to_string()),
        }
    }
    let out = child.wait_with_output().map_err(|e| e.to_string())?;
    let text = format!("{}{}", String::from_utf8_lossy(&out.stdout), String::from_utf8_lossy(&out.stderr));
    if out.status.success() {
        Ok(text)
    } else {
        Err(text.trim().to_string())
    }
}

#[derive(Serialize)]
pub struct CableResult {
    pub phone: String,
}

fn connect_cable(port: u16, link: String) -> Result<CableResult, String> {
    let adb = find_adb().ok_or(
        "Android Platform-Tools (adb) is not installed on this PC. Install \"Android SDK Platform-Tools\" from Google \
         (winget id Google.PlatformTools), or use the QR code instead.",
    )?;
    let devices = parse_adb_devices(&run_adb(&adb, &["devices"])?);
    let serial = match devices.iter().find(|(_, state)| state == "device") {
        Some((s, _)) => s.clone(),
        None if devices.iter().any(|(_, state)| state == "unauthorized") => {
            return Err("Your phone is asking whether to allow USB debugging. Tap Allow on the phone, then try again.".into())
        }
        None => {
            return Err(
                "No phone found on the cable. Plug the phone in, turn on USB debugging (Settings › Developer options), \
                 then try again."
                    .into(),
            )
        }
    };
    let model = run_adb(&adb, &["-s", &serial, "shell", "getprop", "ro.product.model"])
        .map(|m| m.trim().to_string())
        .unwrap_or_default();
    let spec = format!("tcp:{port}");
    run_adb(&adb, &["-s", &serial, "reverse", &spec, &spec]).map_err(|e| format!("Could not set up the cable link: {e}"))?;
    // The link holds only [A-Za-z0-9%&=?:/._-], so single quotes are enough for the phone's shell.
    let quoted = format!("'{link}'");
    let out = run_adb(&adb, &["-s", &serial, "shell", "am", "start", "-a", ANDROID_ACTION, "-d", &quoted, ANDROID_PACKAGE])
        .map_err(|e| format!("Could not open NexoraOne Kit on the phone: {e}"))?;
    if out.contains("Error") || out.contains("does not exist") {
        return Err("NexoraOne Kit is not installed on the phone, or it is an old version. Install the latest app, then try again.".into());
    }
    Ok(CableResult { phone: if model.is_empty() { "your phone".into() } else { model } })
}

// ---------------------------------------------------------------------------------------------
// Tauri commands.

#[tauri::command]
pub fn phone_backup_start(app: AppHandle, state: State<'_, PhoneBackup>) -> Result<Status, String> {
    if let Some(s) = state.current() {
        return Ok(s.status());
    }
    let root = backups_root(&app)?;
    fs::create_dir_all(&root).map_err(|e| format!("Could not create {}: {e}", root.display()))?;
    let mut key = [0u8; 32];
    getrandom::getrandom(&mut key).map_err(|e| format!("Could not create a key: {e}"))?;
    // A fixed port first, so the address in the QR code stays the same between sessions and a
    // firewall rule for it keeps working; any free port if something else already uses it.
    let listener = TcpListener::bind(("0.0.0.0", PREFERRED_PORT))
        .or_else(|_| TcpListener::bind("0.0.0.0:0"))
        .map_err(|e| format!("Could not open a port for phones: {e}"))?;
    listener.set_nonblocking(true).map_err(|e| e.to_string())?;
    let port = listener.local_addr().map_err(|e| e.to_string())?.port();
    let pc_name = std::env::var("COMPUTERNAME").ok().filter(|n| !n.trim().is_empty()).unwrap_or_else(|| "PC".into());
    let session = Arc::new(Session {
        key,
        port,
        pc_name,
        wifi_ip: lan_ip(),
        root,
        stop: AtomicBool::new(false),
        connections: AtomicUsize::new(0),
        live: Mutex::new(Live { transfer: None, events: VecDeque::new(), seen: VecDeque::new(), last_activity: Instant::now() }),
    });
    session.event("info", "Ready. Scan the QR code with the NexoraOne Kit app, or connect by USB cable.");
    let s = Arc::clone(&session);
    std::thread::spawn(move || serve(s, listener));
    let status = session.status();
    if let Ok(mut slot) = state.session.lock() {
        if let Some(old) = slot.replace(session) {
            old.stop.store(true, Ordering::SeqCst);
        }
    }
    Ok(status)
}

#[tauri::command]
pub fn phone_backup_status(state: State<'_, PhoneBackup>) -> Status {
    state.session.lock().ok().and_then(|s| s.as_ref().map(|s| s.status())).unwrap_or_default()
}

#[tauri::command]
pub fn phone_backup_stop(state: State<'_, PhoneBackup>) {
    if let Ok(mut slot) = state.session.lock() {
        if let Some(s) = slot.take() {
            s.stop.store(true, Ordering::SeqCst);
        }
    }
}

#[tauri::command]
pub async fn phone_backup_cable(state: State<'_, PhoneBackup>) -> Result<CableResult, String> {
    let session = state.current().ok_or("Phone backup is not running. Click \"Connect a phone\" first.")?;
    let (port, link) = (session.port, session.link("127.0.0.1"));
    let result = tauri::async_runtime::spawn_blocking(move || connect_cable(port, link))
        .await
        .map_err(|e| e.to_string())?;
    match &result {
        Ok(r) => session.event("info", format!("Opened NexoraOne Kit on {} over the USB cable.", r.phone)),
        Err(e) => session.event("error", e.clone()),
    }
    result
}

#[derive(Serialize)]
pub struct BackupList {
    pub folder: String,
    pub backups: Vec<BackupEntry>,
}

#[tauri::command]
pub fn phone_backup_list(app: AppHandle) -> Result<BackupList, String> {
    let root = backups_root(&app)?;
    let mut backups: Vec<BackupEntry> = fs::read_dir(&root)
        .map(|rd| {
            rd.filter_map(Result::ok)
                .filter(|e| e.file_type().map(|t| t.is_dir()).unwrap_or(false))
                .flat_map(|e| list_device(&root, &e.file_name().to_string_lossy()))
                .collect()
        })
        .unwrap_or_default();
    backups.sort_by_key(|b| std::cmp::Reverse(b.modified));
    Ok(BackupList { folder: root.display().to_string(), backups })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn lan_addresses_skip_tailscale_and_prefer_home_ranges() {
        use std::net::Ipv4Addr;
        assert!(is_lan_v4(Ipv4Addr::new(192, 168, 1, 18)));
        assert!(is_lan_v4(Ipv4Addr::new(10, 10, 8, 5)));
        assert!(!is_lan_v4(Ipv4Addr::new(100, 89, 176, 113)), "Tailscale address");
        assert!(!is_lan_v4(Ipv4Addr::new(127, 0, 0, 1)));
        assert!(!is_lan_v4(Ipv4Addr::new(169, 254, 3, 4)));
        assert!(!is_lan_v4(Ipv4Addr::new(8, 8, 8, 8)));
        let mut v = [Ipv4Addr::new(10, 10, 8, 5), Ipv4Addr::new(192, 168, 1, 18)];
        v.sort_by_key(|ip| lan_rank(*ip));
        assert_eq!(v[0], Ipv4Addr::new(192, 168, 1, 18));
    }

    #[test]
    fn hmac_matches_rfc4231_and_the_phone() {
        assert_eq!(
            hex(&hmac_sha256(b"Jefe", b"what do ya want for nothing?")),
            "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843"
        );
        // Same vector as PcLinkTest.signatureMatchesTheSharedTestVector on Android.
        let key: Vec<u8> = (0u8..32).collect();
        assert_eq!(
            sign(&key, "PUT", "/v1/backup?device=Pixel%208&mode=new&stamp=20261206-120000", 1_765_000_000),
            "498e3fd8e4dbe2773c157f5584b4bf3477a0cb45803f4864dbf95101074b69f8"
        );
        assert_eq!(b64url(&key), "AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8");
    }

    #[test]
    fn device_folder_matches_the_phone_rule() {
        assert_eq!(device_folder("Samsung SM-S918B"), "Samsung SM-S918B");
        assert_eq!(device_folder("a/b\\c"), "a_b_c");
        assert_eq!(device_folder("  "), "Phone");
        assert_eq!(device_folder(".."), "Phone");
        assert_eq!(device_folder("CON"), "_CON");
        assert_eq!(device_folder("nul.txt"), "_nul.txt");
        assert_eq!(device_folder("Galaxy é."), "Galaxy _");
    }

    #[test]
    fn url_and_query_round_trip() {
        assert_eq!(url_decode("Pixel%208+Pro"), "Pixel 8 Pro");
        assert_eq!(url_decode("100%"), "100%");
        assert_eq!(url_decode("a%Zé%"), "a%Zé%");
        assert_eq!(url_decode("%C3%A9"), "é");
        assert_eq!(url_encode("Office PC/1"), "Office%20PC%2F1");
        let p = query_params("device=Pixel%208&mode=new&stamp=20261206-120000");
        assert_eq!(param(&p, "device"), Some("Pixel 8"));
        assert_eq!(param(&p, "mode"), Some("new"));
        assert!(valid_stamp("20261206-120000"));
        assert!(!valid_stamp("2026120-1200000"));
        assert!(!valid_stamp("../../evil-0000"));
    }

    #[test]
    fn chunks_need_the_end_marker() {
        let mut out = Vec::new();
        let complete = [0, 0, 0, 3, 1, 2, 3, 0, 0, 0, 0];
        assert_eq!(receive_chunks(&mut &complete[..], &mut out, |_| true), Ok(3));
        assert_eq!(out, vec![1, 2, 3]);
        let cut_off = [0, 0, 0, 3, 1, 2, 3];
        assert!(receive_chunks(&mut &cut_off[..], &mut Vec::new(), |_| true).is_err());
        let too_big = [0x7f, 0, 0, 0];
        assert!(receive_chunks(&mut &too_big[..], &mut Vec::new(), |_| true).is_err());
    }

    #[test]
    fn signatures_are_single_use_and_time_bound() {
        let s = Session {
            key: [7u8; 32],
            port: 1,
            pc_name: "PC".into(),
            wifi_ip: None,
            root: PathBuf::new(),
            stop: AtomicBool::new(false),
            connections: AtomicUsize::new(0),
            live: Mutex::new(Live { transfer: None, events: VecDeque::new(), seen: VecDeque::new(), last_activity: Instant::now() }),
        };
        let t = now_secs();
        let mac = sign(&s.key, "GET", "/v1/hello?device=X", t);
        assert!(s.authorize("GET", "/v1/hello?device=X", &t.to_string(), &mac));
        assert!(!s.authorize("GET", "/v1/hello?device=X", &t.to_string(), &mac), "replay must fail");
        let old = t - 600;
        assert!(!s.authorize("GET", "/v1/hello?device=X", &old.to_string(), &sign(&s.key, "GET", "/v1/hello?device=X", old)));
        assert!(!s.authorize("GET", "/v1/hello?device=Y", &t.to_string(), &mac), "signature covers the query");
    }

    #[test]
    fn parses_adb_devices() {
        let text = "* daemon started successfully\nList of devices attached\nR5CT123\tdevice\nemulator-5554\tunauthorized\n\n";
        assert_eq!(
            parse_adb_devices(text),
            vec![("R5CT123".to_string(), "device".to_string()), ("emulator-5554".to_string(), "unauthorized".to_string())]
        );
    }
}
