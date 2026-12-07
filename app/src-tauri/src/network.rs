//! Network tools add-on: LAN scanner, port check, Wake-on-LAN, DNS lookup, TCP ping, public IP
//! and an internet speed test.
//!
//! Scans only private (LAN) addresses, at most 1024 at a time, with plain TCP connects and the
//! system's ARP table: no raw packets, no admin-only tricks, nothing sent outside the local network
//! except the speed test and public-IP check (Cloudflare's public speed-test endpoints).

use serde::Serialize;
use std::collections::{BTreeMap, HashMap};
use std::io::{ErrorKind, Read};
use std::net::{IpAddr, Ipv4Addr, SocketAddr, TcpStream, ToSocketAddrs, UdpSocket};
use std::process::{Command, Stdio};
use std::sync::{mpsc, Arc, Mutex};
use std::time::{Duration, Instant};

#[cfg(windows)]
use std::os::windows::process::CommandExt;
#[cfg(windows)]
const CREATE_NO_WINDOW: u32 = 0x0800_0000;

const MAX_HOSTS: usize = 1024;
const SCAN_WORKERS: usize = 192;
const PROBE_TIMEOUT: Duration = Duration::from_millis(350);

/// Ports checked on every host during a LAN scan, with a plain-language name.
pub const PROBE_PORTS: &[(u16, &str)] = &[
    (80, "Web (HTTP)"),
    (443, "Web (HTTPS)"),
    (22, "SSH"),
    (445, "Windows file sharing"),
    (139, "NetBIOS"),
    (3389, "Remote Desktop"),
    (5900, "VNC"),
    (8080, "Web (8080)"),
    (8443, "Web (8443)"),
    (554, "Camera stream (RTSP)"),
    (9100, "Printer (raw)"),
    (631, "Printer (IPP)"),
    (53, "DNS"),
    (21, "FTP"),
    (23, "Telnet"),
    (5555, "Android debugging"),
    (62078, "Apple device sync"),
    (8008, "Chromecast / smart TV"),
    (1883, "MQTT (smart home)"),
    (3306, "MySQL"),
    (5432, "PostgreSQL"),
    (548, "Mac file sharing"),
];

/// Extra ports for a single-host port check.
const EXTRA_PORTS: &[(u16, &str)] = &[
    (25, "SMTP mail"),
    (110, "POP3 mail"),
    (143, "IMAP mail"),
    (465, "SMTP mail (TLS)"),
    (587, "Mail submission"),
    (993, "IMAP mail (TLS)"),
    (995, "POP3 mail (TLS)"),
    (135, "Windows RPC"),
    (161, "SNMP"),
    (389, "LDAP"),
    (636, "LDAP (TLS)"),
    (1433, "SQL Server"),
    (1521, "Oracle DB"),
    (2049, "NFS"),
    (3000, "Web app (3000)"),
    (5000, "Web app (5000)"),
    (5001, "Synology / web (5001)"),
    (5985, "Windows remote management"),
    (6379, "Redis"),
    (8000, "Web (8000)"),
    (8081, "Web (8081)"),
    (8888, "Web (8888)"),
    (9000, "Web / admin (9000)"),
    (10000, "Webmin"),
    (27017, "MongoDB"),
    (32400, "Plex"),
    (37777, "Dahua NVR"),
    (34567, "DVR / NVR"),
    (8291, "MikroTik Winbox"),
    (8728, "MikroTik API"),
];

fn service_name(port: u16) -> &'static str {
    PROBE_PORTS.iter().chain(EXTRA_PORTS).find(|(p, _)| *p == port).map(|(_, n)| *n).unwrap_or("Open")
}

#[derive(Serialize, Clone, Debug)]
#[serde(rename_all = "camelCase")]
pub struct PortInfo {
    pub port: u16,
    pub name: String,
}

#[derive(Serialize, Clone, Debug)]
#[serde(rename_all = "camelCase")]
pub struct Host {
    pub ip: String,
    pub mac: Option<String>,
    pub hostname: Option<String>,
    pub ports: Vec<PortInfo>,
    pub kind: String,
    pub is_gateway: bool,
    pub is_self: bool,
    /// The phone or laptop uses a private (random) MAC address, as modern phones do on Wi-Fi.
    pub private_mac: bool,
}

#[derive(Serialize, Clone, Debug)]
#[serde(rename_all = "camelCase")]
pub struct ScanResult {
    pub range: String,
    pub scanned: usize,
    pub hosts: Vec<Host>,
    pub seconds: f64,
}

#[derive(Serialize, Clone, Debug)]
#[serde(rename_all = "camelCase")]
pub struct Overview {
    pub local_ips: Vec<String>,
    pub gateway: Option<String>,
    pub suggested_ranges: Vec<String>,
}

// ---------------------------------------------------------------------------------------------
// Pure helpers (unit-tested).

fn is_scannable(ip: Ipv4Addr) -> bool {
    ip.is_private() || ip.is_link_local()
}

/// Parses "192.168.1.0/24", "192.168.1.10-200", "192.168.1.10-192.168.1.40" or one address.
/// Only private addresses, at most 1024 of them.
pub fn parse_range(text: &str) -> Result<Vec<Ipv4Addr>, String> {
    let t = text.trim();
    let bad = || format!("\"{t}\" is not a valid range. Use for example 192.168.1.0/24 or 192.168.1.10-200.");
    let (start, end): (u32, u32) = if let Some((ip, bits)) = t.split_once('/') {
        let ip: Ipv4Addr = ip.trim().parse().map_err(|_| bad())?;
        let bits: u32 = bits.trim().parse().map_err(|_| bad())?;
        if !(22..=32).contains(&bits) {
            return Err("Use a range of /22 to /32 (at most 1024 addresses).".into());
        }
        let mask = if bits == 32 { u32::MAX } else { !(u32::MAX >> bits) };
        let net = u32::from(ip) & mask;
        let last = net | !mask;
        if bits >= 31 { (net, last) } else { (net + 1, last - 1) }
    } else if let Some((a, b)) = t.split_once('-') {
        let a: Ipv4Addr = a.trim().parse().map_err(|_| bad())?;
        let b = b.trim();
        let b: Ipv4Addr = if let Ok(full) = b.parse::<Ipv4Addr>() {
            full
        } else {
            let last: u8 = b.parse().map_err(|_| bad())?;
            let o = a.octets();
            Ipv4Addr::new(o[0], o[1], o[2], last)
        };
        (u32::from(a), u32::from(b))
    } else {
        let ip: Ipv4Addr = t.parse().map_err(|_| bad())?;
        (u32::from(ip), u32::from(ip))
    };
    if end < start {
        return Err(bad());
    }
    if (end - start) as usize >= MAX_HOSTS {
        return Err("That range is too big. Scan at most 1024 addresses at a time.".into());
    }
    let ips: Vec<Ipv4Addr> = (start..=end).map(Ipv4Addr::from).collect();
    if ips.iter().any(|ip| !is_scannable(*ip)) {
        return Err("Only local network addresses (192.168.x.x, 10.x.x.x, 172.16-31.x.x) can be scanned.".into());
    }
    Ok(ips)
}

/// Normalises "aa-bb-cc-dd-ee-ff" / "aa:bb:cc:dd:ee:ff" to "AA:BB:CC:DD:EE:FF".
pub fn normalize_mac(s: &str) -> Option<String> {
    let parts: Vec<&str> = s.split(['-', ':']).collect();
    if parts.len() != 6 || parts.iter().any(|p| p.is_empty() || p.len() > 2 || !p.chars().all(|c| c.is_ascii_hexdigit())) {
        return None;
    }
    let mac = parts.iter().map(|p| format!("{:0>2}", p.to_ascii_uppercase())).collect::<Vec<_>>().join(":");
    (mac != "FF:FF:FF:FF:FF:FF" && mac != "00:00:00:00:00:00").then_some(mac)
}

/// IP to MAC from `arp -a` (Windows, macOS) or `ip neigh` (Linux) output.
pub fn parse_neighbors(text: &str) -> HashMap<Ipv4Addr, String> {
    let mut out = HashMap::new();
    for line in text.lines() {
        let tokens: Vec<&str> = line.split(|c: char| c.is_whitespace() || c == '(' || c == ')').filter(|t| !t.is_empty()).collect();
        let ip = tokens.iter().find_map(|t| t.parse::<Ipv4Addr>().ok());
        let mac = tokens.iter().find_map(|t| normalize_mac(t));
        if let (Some(ip), Some(mac)) = (ip, mac) {
            if !ip.is_multicast() && !ip.is_broadcast() {
                out.insert(ip, mac);
            }
        }
    }
    out
}

/// Default gateway from `route print -4 0.0.0.0` (Windows), `ip route show default` (Linux) or
/// `route -n get default` (macOS).
pub fn parse_gateway(text: &str) -> Option<Ipv4Addr> {
    for line in text.lines() {
        let t: Vec<&str> = line.split_whitespace().collect();
        if t.len() >= 3 && t[0] == "0.0.0.0" && t[1] == "0.0.0.0" {
            if let Ok(ip) = t[2].parse() {
                return Some(ip);
            }
        }
        for (i, w) in t.iter().enumerate() {
            if (*w == "via" || *w == "gateway:") && i + 1 < t.len() {
                if let Ok(ip) = t[i + 1].parse() {
                    return Some(ip);
                }
            }
        }
    }
    None
}

/// The locally administered bit: set on the random MACs phones and laptops use for privacy.
pub fn is_private_mac(mac: &str) -> bool {
    u8::from_str_radix(&mac[..2.min(mac.len())], 16).map(|b| b & 0x02 != 0).unwrap_or(false)
}

pub fn guess_kind(ports: &[u16], is_gateway: bool, is_self: bool, private_mac: bool) -> String {
    let has = |p: u16| ports.contains(&p);
    let kind = if is_self {
        "This PC"
    } else if is_gateway {
        "Router / gateway"
    } else if has(9100) || has(631) {
        "Printer"
    } else if has(554) || has(37777) || has(34567) {
        "Camera / NVR"
    } else if has(62078) {
        "iPhone / iPad"
    } else if has(5555) {
        "Android device"
    } else if has(8008) {
        "Chromecast / smart TV"
    } else if has(3389) || has(445) || has(139) {
        "Windows PC / file server"
    } else if has(548) {
        "Mac"
    } else if has(22) {
        "Linux / server / NAS"
    } else if has(53) {
        "DNS server"
    } else if has(1883) {
        "Smart-home hub"
    } else if has(80) || has(443) || has(8080) {
        "Device with a web page"
    } else if private_mac {
        "Phone / laptop (private MAC)"
    } else {
        "Device"
    };
    kind.to_string()
}

pub fn magic_packet(mac: &str) -> Result<Vec<u8>, String> {
    let m = normalize_mac(mac).ok_or("Enter the MAC address like AA:BB:CC:DD:EE:FF.")?;
    let bytes: Vec<u8> = m.split(':').filter_map(|p| u8::from_str_radix(p, 16).ok()).collect();
    let mut pkt = vec![0xFF; 6];
    for _ in 0..16 {
        pkt.extend_from_slice(&bytes);
    }
    Ok(pkt)
}

fn valid_hostname(h: &str) -> bool {
    !h.is_empty() && h.len() <= 253 && h.chars().all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '-' | ':'))
}

// ---------------------------------------------------------------------------------------------
// System access.

fn run(cmd: &str, args: &[&str]) -> String {
    let mut c = Command::new(cmd);
    c.args(args).stdin(Stdio::null()).stderr(Stdio::null());
    #[cfg(windows)]
    c.creation_flags(CREATE_NO_WINDOW);
    c.output().map(|o| String::from_utf8_lossy(&o.stdout).into_owned()).unwrap_or_default()
}

fn neighbors() -> HashMap<Ipv4Addr, String> {
    if cfg!(target_os = "linux") {
        parse_neighbors(&run("ip", &["neigh"]))
    } else if cfg!(windows) {
        parse_neighbors(&run("arp", &["-a"]))
    } else {
        parse_neighbors(&run("arp", &["-an"]))
    }
}

fn gateway() -> Option<Ipv4Addr> {
    let text = if cfg!(windows) {
        run("route", &["print", "-4", "0.0.0.0"])
    } else if cfg!(target_os = "linux") {
        run("ip", &["route", "show", "default"])
    } else {
        run("route", &["-n", "get", "default"])
    };
    parse_gateway(&text)
}

fn local_ips() -> Vec<Ipv4Addr> {
    crate::phone_backup::lan_ip()
        .map(|s| s.split(',').filter_map(|p| p.parse().ok()).collect())
        .unwrap_or_default()
}

/// Is anything at this address? Ok(true) = port open, Ok(false) = host answered "closed".
fn probe(ip: Ipv4Addr, port: u16, timeout: Duration) -> Option<bool> {
    match TcpStream::connect_timeout(&SocketAddr::new(IpAddr::V4(ip), port), timeout) {
        Ok(_) => Some(true),
        Err(e) if e.kind() == ErrorKind::ConnectionRefused => Some(false),
        Err(_) => None,
    }
}

/// Runs `jobs` on a fixed number of threads and returns their results.
fn parallel<T: Send + 'static, R: Send + 'static>(jobs: Vec<T>, workers: usize, f: fn(T) -> R) -> Vec<R> {
    let queue = Arc::new(Mutex::new(jobs));
    let (tx, rx) = mpsc::channel();
    let mut handles = Vec::new();
    for _ in 0..workers {
        let q = Arc::clone(&queue);
        let tx = tx.clone();
        handles.push(std::thread::spawn(move || loop {
            let job = match q.lock() {
                Ok(mut g) => g.pop(),
                Err(_) => None,
            };
            let Some(job) = job else { break };
            if tx.send(f(job)).is_err() {
                break;
            }
        }));
    }
    drop(tx);
    let out: Vec<R> = rx.iter().collect();
    for h in handles {
        let _ = h.join();
    }
    out
}

fn reverse_names(ips: Vec<Ipv4Addr>) -> HashMap<Ipv4Addr, String> {
    let (tx, rx) = mpsc::channel();
    for ip in ips {
        let tx = tx.clone();
        std::thread::spawn(move || {
            if let Ok(name) = dns_lookup::lookup_addr(&IpAddr::V4(ip)) {
                if name.parse::<IpAddr>().is_err() {
                    let _ = tx.send((ip, name));
                }
            }
        });
    }
    drop(tx);
    let deadline = Instant::now() + Duration::from_secs(3);
    let mut out = HashMap::new();
    while let Some(left) = deadline.checked_duration_since(Instant::now()) {
        match rx.recv_timeout(left) {
            Ok((ip, name)) => {
                out.insert(ip, name);
            }
            Err(_) => break,
        }
    }
    out
}

fn scan(range: &str) -> Result<ScanResult, String> {
    let started = Instant::now();
    let ips = parse_range(range)?;
    let jobs: Vec<(Ipv4Addr, u16)> = ips.iter().flat_map(|ip| PROBE_PORTS.iter().map(move |(p, _)| (*ip, *p))).collect();
    let results = parallel(jobs, SCAN_WORKERS, |(ip, port)| (ip, port, probe(ip, port, PROBE_TIMEOUT)));

    let mut alive: BTreeMap<u32, Vec<u16>> = BTreeMap::new();
    for (ip, port, r) in results {
        match r {
            Some(true) => alive.entry(u32::from(ip)).or_default().push(port),
            Some(false) => {
                alive.entry(u32::from(ip)).or_default();
            }
            None => {}
        }
    }
    // Probing fills the system's neighbour table, which also finds devices that ignore TCP.
    let neigh = neighbors();
    for ip in &ips {
        if neigh.contains_key(ip) {
            alive.entry(u32::from(*ip)).or_default();
        }
    }
    let gw = gateway();
    let me = local_ips();
    for ip in &me {
        if ips.contains(ip) {
            alive.entry(u32::from(*ip)).or_default();
        }
    }
    let found: Vec<Ipv4Addr> = alive.keys().map(|k| Ipv4Addr::from(*k)).collect();
    let names = reverse_names(found);

    let hosts = alive
        .into_iter()
        .map(|(k, mut ports)| {
            let ip = Ipv4Addr::from(k);
            ports.sort_unstable();
            let mac = neigh.get(&ip).cloned();
            let private_mac = mac.as_deref().is_some_and(is_private_mac);
            let is_gateway = gw == Some(ip);
            let is_self = me.contains(&ip);
            Host {
                ip: ip.to_string(),
                hostname: names.get(&ip).cloned(),
                kind: guess_kind(&ports, is_gateway, is_self, private_mac),
                ports: ports.iter().map(|p| PortInfo { port: *p, name: service_name(*p).into() }).collect(),
                mac,
                is_gateway,
                is_self,
                private_mac,
            }
        })
        .collect();
    Ok(ScanResult { range: range.trim().to_string(), scanned: ips.len(), hosts, seconds: started.elapsed().as_secs_f64() })
}

fn port_check(ip: &str) -> Result<Vec<PortInfo>, String> {
    let ip: Ipv4Addr = ip.trim().parse().map_err(|_| "Enter an IPv4 address such as 192.168.1.20.".to_string())?;
    if !is_scannable(ip) {
        return Err("Port checks are limited to devices on your local network.".into());
    }
    let jobs: Vec<(Ipv4Addr, u16)> = PROBE_PORTS.iter().chain(EXTRA_PORTS).map(|(p, _)| (ip, *p)).collect();
    let mut open: Vec<u16> = parallel(jobs, 64, |(ip, port)| (port, probe(ip, port, Duration::from_millis(600))))
        .into_iter()
        .filter_map(|(p, r)| (r == Some(true)).then_some(p))
        .collect();
    open.sort_unstable();
    Ok(open.into_iter().map(|p| PortInfo { port: p, name: service_name(p).into() }).collect())
}

fn wake(mac: &str) -> Result<(), String> {
    let pkt = magic_packet(mac)?;
    let s = UdpSocket::bind("0.0.0.0:0").map_err(|e| e.to_string())?;
    s.set_broadcast(true).map_err(|e| e.to_string())?;
    let mut sent = false;
    let mut targets = vec![Ipv4Addr::BROADCAST];
    for ip in local_ips() {
        let o = ip.octets();
        targets.push(Ipv4Addr::new(o[0], o[1], o[2], 255));
    }
    for t in targets {
        for port in [9u16, 7] {
            sent |= s.send_to(&pkt, SocketAddr::new(IpAddr::V4(t), port)).is_ok();
        }
    }
    if sent { Ok(()) } else { Err("Could not send the wake-up packet on this network.".into()) }
}

#[derive(Serialize, Clone, Debug)]
#[serde(rename_all = "camelCase")]
pub struct Lookup {
    pub host: String,
    pub addresses: Vec<String>,
    pub ms: f64,
}

fn lookup(host: &str) -> Result<Lookup, String> {
    let h = host.trim();
    if !valid_hostname(h) {
        return Err("Enter a name such as example.com.".into());
    }
    let t = Instant::now();
    let mut addrs: Vec<String> = (h, 0u16).to_socket_addrs().map_err(|e| format!("Could not resolve {h}: {e}"))?.map(|a| a.ip().to_string()).collect();
    addrs.dedup();
    Ok(Lookup { host: h.into(), addresses: addrs, ms: t.elapsed().as_secs_f64() * 1000.0 })
}

#[derive(Serialize, Clone, Debug)]
#[serde(rename_all = "camelCase")]
pub struct PingResult {
    pub target: String,
    pub times_ms: Vec<Option<f64>>,
}

fn tcp_ping(host: &str, port: u16) -> Result<PingResult, String> {
    let h = host.trim();
    if !valid_hostname(h) {
        return Err("Enter a name or address such as 1.1.1.1 or example.com.".into());
    }
    let addr = (h, port).to_socket_addrs().map_err(|e| format!("Could not resolve {h}: {e}"))?.next().ok_or("No address found.")?;
    let mut times = Vec::new();
    for i in 0..5 {
        if i > 0 {
            std::thread::sleep(Duration::from_millis(200));
        }
        let t = Instant::now();
        let ok = match TcpStream::connect_timeout(&addr, Duration::from_secs(2)) {
            Ok(_) => true,
            Err(e) => e.kind() == ErrorKind::ConnectionRefused,
        };
        times.push(ok.then(|| t.elapsed().as_secs_f64() * 1000.0));
    }
    Ok(PingResult { target: format!("{addr}"), times_ms: times })
}

// ---------------------------------------------------------------------------------------------
// Internet: public IP and speed test (Cloudflare's public speed-test service).

const SPEED_HOST: &str = "https://speed.cloudflare.com";

fn agent() -> ureq::Agent {
    ureq::AgentBuilder::new()
        .timeout_connect(Duration::from_secs(8))
        .timeout(Duration::from_secs(40))
        .user_agent(concat!("NexoraOneKit/", env!("CARGO_PKG_VERSION")))
        .build()
}

#[derive(Serialize, Clone, Debug, Default)]
#[serde(rename_all = "camelCase")]
pub struct PublicInfo {
    pub ip: String,
    pub country: String,
    pub server: String,
}

pub fn parse_trace(text: &str) -> PublicInfo {
    let mut p = PublicInfo::default();
    for line in text.lines() {
        if let Some((k, v)) = line.split_once('=') {
            match k {
                "ip" => p.ip = v.into(),
                "loc" => p.country = v.into(),
                "colo" => p.server = v.into(),
                _ => {}
            }
        }
    }
    p
}

fn public_info() -> Result<PublicInfo, String> {
    let text = agent()
        .get(&format!("{SPEED_HOST}/cdn-cgi/trace"))
        .call()
        .map_err(|e| format!("No internet connection ({e})."))?
        .into_string()
        .map_err(|e| e.to_string())?;
    Ok(parse_trace(&text))
}

#[derive(Serialize, Clone, Debug, Default)]
#[serde(rename_all = "camelCase")]
pub struct SpeedResult {
    pub latency_ms: f64,
    pub jitter_ms: f64,
    pub mbps: f64,
}

fn latency() -> Result<SpeedResult, String> {
    let a = agent();
    let mut times = Vec::new();
    for i in 0..9 {
        let t = Instant::now();
        let r = a.get(&format!("{SPEED_HOST}/__down?bytes=0")).call().map_err(|e| format!("Speed test server not reachable ({e})."))?;
        let _ = r.into_string();
        if i > 0 {
            // The first request also sets up the secure connection; leave it out.
            times.push(t.elapsed().as_secs_f64() * 1000.0);
        }
    }
    // Jitter: average change between back-to-back requests (before sorting).
    let jitter = times.windows(2).map(|w| (w[1] - w[0]).abs()).sum::<f64>() / (times.len().max(2) - 1) as f64;
    times.sort_by(f64::total_cmp);
    Ok(SpeedResult { latency_ms: times[times.len() / 2], jitter_ms: jitter, mbps: 0.0 })
}

fn download() -> Result<SpeedResult, String> {
    let a = agent();
    let started = Instant::now();
    let mut best = 0.0f64;
    for bytes in [1_000_000u64, 10_000_000, 25_000_000, 50_000_000, 100_000_000] {
        let t = Instant::now();
        let r = a.get(&format!("{SPEED_HOST}/__down?bytes={bytes}")).call().map_err(|e| format!("Download test failed ({e})."))?;
        let mut reader = r.into_reader();
        let mut buf = vec![0u8; 256 * 1024];
        let mut got = 0u64;
        loop {
            let n = reader.read(&mut buf).map_err(|e| e.to_string())?;
            if n == 0 {
                break;
            }
            got += n as u64;
        }
        let secs = t.elapsed().as_secs_f64().max(0.001);
        best = best.max(got as f64 * 8.0 / secs / 1_000_000.0);
        if started.elapsed() > Duration::from_secs(8) || secs > 4.0 {
            break;
        }
    }
    Ok(SpeedResult { latency_ms: 0.0, jitter_ms: 0.0, mbps: best })
}

fn upload() -> Result<SpeedResult, String> {
    let a = agent();
    let started = Instant::now();
    let mut best = 0.0f64;
    for bytes in [500_000usize, 2_000_000, 5_000_000, 15_000_000, 30_000_000] {
        let body = vec![0u8; bytes];
        let t = Instant::now();
        a.post(&format!("{SPEED_HOST}/__up")).send_bytes(&body).map_err(|e| format!("Upload test failed ({e})."))?;
        let secs = t.elapsed().as_secs_f64().max(0.001);
        best = best.max(bytes as f64 * 8.0 / secs / 1_000_000.0);
        if started.elapsed() > Duration::from_secs(8) || secs > 4.0 {
            break;
        }
    }
    Ok(SpeedResult { latency_ms: 0.0, jitter_ms: 0.0, mbps: best })
}

// ---------------------------------------------------------------------------------------------
// Tauri commands (all run on worker threads).

async fn blocking<T: Send + 'static>(f: impl FnOnce() -> Result<T, String> + Send + 'static) -> Result<T, String> {
    tauri::async_runtime::spawn_blocking(f).await.map_err(|e| e.to_string())?
}

#[tauri::command]
pub async fn net_overview() -> Result<Overview, String> {
    blocking(|| {
        let ips = local_ips();
        Ok(Overview {
            suggested_ranges: ips.iter().map(|ip| { let o = ip.octets(); format!("{}.{}.{}.0/24", o[0], o[1], o[2]) }).collect(),
            local_ips: ips.iter().map(|ip| ip.to_string()).collect(),
            gateway: gateway().map(|g| g.to_string()),
        })
    })
    .await
}

#[tauri::command]
pub async fn net_scan(range: String) -> Result<ScanResult, String> {
    blocking(move || scan(&range)).await
}

#[tauri::command]
pub async fn net_ports(ip: String) -> Result<Vec<PortInfo>, String> {
    blocking(move || port_check(&ip)).await
}

#[tauri::command]
pub async fn net_wake(mac: String) -> Result<(), String> {
    blocking(move || wake(&mac)).await
}

#[tauri::command]
pub async fn net_lookup(host: String) -> Result<Lookup, String> {
    blocking(move || lookup(&host)).await
}

#[tauri::command]
pub async fn net_ping(host: String, port: Option<u16>) -> Result<PingResult, String> {
    blocking(move || tcp_ping(&host, port.unwrap_or(443))).await
}

#[tauri::command]
pub async fn net_public() -> Result<PublicInfo, String> {
    blocking(public_info).await
}

/// `phase`: "latency", "download" or "upload"; the page runs them one after another.
#[tauri::command]
pub async fn net_speed(phase: String) -> Result<SpeedResult, String> {
    blocking(move || match phase.as_str() {
        "latency" => latency(),
        "download" => download(),
        "upload" => upload(),
        _ => Err("Unknown speed test step.".into()),
    })
    .await
}

/// Saves a scan export to Documents\NexoraOne Kit\Network scans\<name> and returns the path.
#[tauri::command]
pub fn net_save_report(app: tauri::AppHandle, name: String, text: String) -> Result<String, String> {
    use tauri::Manager;
    let safe = name.chars().all(|c| c.is_ascii_alphanumeric() || matches!(c, '-' | '_' | '.'))
        && name.ends_with(".csv")
        && !name.starts_with('.')
        && name.len() <= 80;
    if !safe {
        return Err("Invalid file name.".into());
    }
    let dir = app
        .path()
        .document_dir()
        .map_err(|e| format!("Could not find your Documents folder: {e}"))?
        .join("NexoraOne Kit")
        .join("Network scans");
    std::fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    let path = dir.join(name);
    std::fs::write(&path, text).map_err(|e| e.to_string())?;
    Ok(path.to_string_lossy().into_owned())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ranges_are_parsed_and_limited_to_the_lan() {
        assert_eq!(parse_range("192.168.1.0/24").unwrap().len(), 254);
        assert_eq!(parse_range("192.168.1.10-20").unwrap().len(), 11);
        assert_eq!(parse_range("10.0.0.5").unwrap(), vec![Ipv4Addr::new(10, 0, 0, 5)]);
        assert_eq!(parse_range("172.16.0.0/22").unwrap().len(), 1022);
        assert!(parse_range("10.0.0.0/16").is_err(), "too big");
        assert!(parse_range("8.8.8.0/24").is_err(), "public addresses are refused");
        assert!(parse_range("192.168.1.50-10").is_err());
        assert!(parse_range("hello").is_err());
    }

    #[test]
    fn neighbour_tables_of_all_systems_are_read() {
        let win = "Interface: 192.168.1.18 --- 0x5\n  Internet Address      Physical Address      Type\n  192.168.1.1           a4-2b-b0-11-22-33     dynamic\n  192.168.1.255         ff-ff-ff-ff-ff-ff     static\n";
        let linux = "192.168.1.20 dev wlan0 lladdr 3c:22:fb:aa:bb:cc REACHABLE\n192.168.1.21 dev wlan0 FAILED\n";
        let mac = "? (192.168.1.30) at 0:1b:63:a:b:c on en0 ifscope [ethernet]\n";
        assert_eq!(parse_neighbors(win).get(&Ipv4Addr::new(192, 168, 1, 1)).map(String::as_str), Some("A4:2B:B0:11:22:33"));
        assert!(!parse_neighbors(win).contains_key(&Ipv4Addr::new(192, 168, 1, 255)));
        assert_eq!(parse_neighbors(linux).len(), 1);
        assert_eq!(parse_neighbors(mac).get(&Ipv4Addr::new(192, 168, 1, 30)).map(String::as_str), Some("00:1B:63:0A:0B:0C"));
    }

    #[test]
    fn gateways_are_found() {
        let win = "Network Destination        Netmask          Gateway       Interface  Metric\n          0.0.0.0          0.0.0.0      192.168.1.1     192.168.1.18     35\n";
        assert_eq!(parse_gateway(win), Some(Ipv4Addr::new(192, 168, 1, 1)));
        assert_eq!(parse_gateway("default via 10.0.0.1 dev eth0 proto dhcp"), Some(Ipv4Addr::new(10, 0, 0, 1)));
        assert_eq!(parse_gateway("   route to: default\n    gateway: 172.16.0.1\n"), Some(Ipv4Addr::new(172, 16, 0, 1)));
        assert_eq!(parse_gateway("nothing here"), None);
    }

    #[test]
    fn devices_are_named_by_what_they_offer() {
        assert_eq!(guess_kind(&[9100], false, false, false), "Printer");
        assert_eq!(guess_kind(&[80, 554], false, false, false), "Camera / NVR");
        assert_eq!(guess_kind(&[445, 3389], false, false, false), "Windows PC / file server");
        assert_eq!(guess_kind(&[], true, false, false), "Router / gateway");
        assert_eq!(guess_kind(&[], false, false, true), "Phone / laptop (private MAC)");
        assert!(is_private_mac("DA:A1:19:00:00:01"));
        assert!(!is_private_mac("A4:2B:B0:11:22:33"));
    }

    #[test]
    fn wake_packet_has_the_right_shape() {
        let p = magic_packet("a4-2b-b0-11-22-33").unwrap();
        assert_eq!(p.len(), 102);
        assert!(p[..6].iter().all(|b| *b == 0xFF));
        assert_eq!(&p[6..12], &[0xA4, 0x2B, 0xB0, 0x11, 0x22, 0x33]);
        assert!(magic_packet("not a mac").is_err());
    }

    #[test]
    fn trace_is_parsed() {
        let p = parse_trace("fl=1\nip=203.0.113.9\nloc=IN\ncolo=BOM\n");
        assert_eq!((p.ip.as_str(), p.country.as_str(), p.server.as_str()), ("203.0.113.9", "IN", "BOM"));
    }

    #[test]
    fn hostnames_are_validated() {
        assert!(valid_hostname("example.com"));
        assert!(valid_hostname("1.1.1.1"));
        assert!(!valid_hostname("a b"));
        assert!(!valid_hostname("x;rm"));
    }
}
