use crate::network_ops::{sanitize_error_pub, validate_uuid};
use crate::network_state::{
    probe_network_state, run_nmcli, split_nmcli_terse_line, NetConnection, NetDevice,
};
use crate::util::{atomic_write_bytes, run_cmd_timeout, wait_child_with_timeout, xdg_state_home};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::fs;
use std::io::{self, BufRead, Read};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

fn emit(v: Value, ok: bool) -> i32 {
    println!("{v}");
    if ok { 0 } else { 1 }
}

fn state_dir() -> PathBuf {
    xdg_state_home().join("hyprdeck")
}

fn airplane_state_path() -> PathBuf {
    state_dir().join("airplane.json")
}

fn hotspot_config_path() -> PathBuf {
    state_dir().join("hotspot.json")
}

fn vpn_state_path() -> PathBuf {
    state_dir().join("vpn.json")
}

fn read_stdin_line_trimmed() -> String {
    let mut line = String::new();
    let stdin = io::stdin();
    let mut lock = stdin.lock();
    let _ = lock.read_line(&mut line);
    line.trim_end_matches(['\r', '\n']).to_string()
}

// ============================================================================
// Airplane Mode
// ============================================================================

#[derive(Serialize, Deserialize, Clone, Debug, Default)]
pub(crate) struct AirplanePersisted {
    pub active: bool,
    pub saved_wifi: bool,
    pub saved_bluetooth: bool,
}

#[derive(Serialize, Clone, Debug, Default)]
pub(crate) struct AirplaneModeState {
    pub active: bool,
    pub saved_wifi: bool,
    pub saved_bluetooth: bool,
    pub bluetooth_enabled: bool,
}

pub(crate) fn load_airplane_persisted() -> AirplanePersisted {
    let path = airplane_state_path();
    fs::read_to_string(&path)
        .ok()
        .and_then(|s| serde_json::from_str::<AirplanePersisted>(&s).ok())
        .unwrap_or(AirplanePersisted {
            active: false,
            saved_wifi: true,
            saved_bluetooth: false,
        })
}

pub(crate) fn save_airplane_persisted(st: &AirplanePersisted) {
    let path = airplane_state_path();
    if let Ok(bytes) = serde_json::to_vec_pretty(st) {
        let _ = atomic_write_bytes(&path, &bytes);
    }
}

pub(crate) fn clear_airplane_if_active() {
    let mut persisted = load_airplane_persisted();
    if persisted.active {
        persisted.active = false;
        save_airplane_persisted(&persisted);
    }
}

pub(crate) fn probe_bluetooth_powered() -> bool {
    let (ok, out, _) = run_cmd_timeout(
        "busctl",
        &[
            "--system",
            "get-property",
            "org.bluez",
            "/org/bluez/hci0",
            "org.bluez.Adapter1",
            "Powered",
        ],
        &[],
        Duration::from_secs(2),
    );
    ok && out.trim().ends_with("true")
}

pub(crate) fn probe_airplane_mode(wifi_enabled: bool, bluetooth_enabled: bool) -> AirplaneModeState {
    let mut persisted = load_airplane_persisted();
    // Auto-exit airplane mode if the user manually re-enabled Wi-Fi or Bluetooth
    if persisted.active && (wifi_enabled || bluetooth_enabled) {
        persisted.active = false;
        save_airplane_persisted(&persisted);
    }
    AirplaneModeState {
        active: persisted.active,
        saved_wifi: persisted.saved_wifi,
        saved_bluetooth: persisted.saved_bluetooth,
        bluetooth_enabled,
    }
}

fn set_bluetooth_power_best_effort(enable: bool) {
    if enable {
        let _ = run_cmd_timeout("rfkill", &["unblock", "bluetooth"], &[], Duration::from_secs(3));
        let _ = run_cmd_timeout(
            "busctl",
            &[
                "--system",
                "set-property",
                "org.bluez",
                "/org/bluez/hci0",
                "org.bluez.Adapter1",
                "Powered",
                "b",
                "true",
            ],
            &[],
            Duration::from_secs(3),
        );
    } else {
        let _ = run_cmd_timeout(
            "busctl",
            &[
                "--system",
                "set-property",
                "org.bluez",
                "/org/bluez/hci0",
                "org.bluez.Adapter1",
                "Powered",
                "b",
                "false",
            ],
            &[],
            Duration::from_secs(3),
        );
        let _ = run_cmd_timeout("rfkill", &["block", "bluetooth"], &[], Duration::from_secs(3));
    }
}

pub(crate) fn op_airplane(mode_raw: &str) -> i32 {
    let enable = match mode_raw.trim().to_lowercase().as_str() {
        "on" | "1" | "true" => true,
        "off" | "0" | "false" => false,
        other => {
            return emit(
                json!({"ok": false, "before": null, "after": null, "error": format!("Invalid airplane mode: {other}")}),
                false,
            );
        }
    };

    let before_state = probe_network_state();
    if !before_state.available {
        return emit(
            json!({"ok": false, "before": null, "after": null, "error": before_state.error.unwrap_or_else(|| "NetworkManager unavailable.".into())}),
            false,
        );
    }
    let before = before_state.airplane_mode.clone();

    if enable {
        let mut persisted = load_airplane_persisted();
        if !persisted.active {
            persisted.saved_wifi = before_state.general.wifi_enabled;
            persisted.saved_bluetooth = before.bluetooth_enabled;
        }
        persisted.active = true;
        save_airplane_persisted(&persisted);

        if before_state.general.wifi_hw_enabled && before_state.general.wifi_enabled {
            let (ok, _, err) = run_nmcli(&["radio", "wifi", "off"], Duration::from_secs(5));
            if !ok {
                let msg = if !err.trim().is_empty() {
                    err.trim().to_string()
                } else {
                    "Failed to disable Wi-Fi radio.".to_string()
                };
                return emit(json!({"ok": false, "before": before, "after": null, "error": msg}), false);
            }
        }
        set_bluetooth_power_best_effort(false);
    } else {
        let mut persisted = load_airplane_persisted();
        let restore_wifi = persisted.saved_wifi;
        let restore_bt = persisted.saved_bluetooth;
        persisted.active = false;
        save_airplane_persisted(&persisted);

        if restore_wifi && before_state.general.wifi_hw_enabled {
            let (ok, _, err) = run_nmcli(&["radio", "wifi", "on"], Duration::from_secs(5));
            if !ok {
                let msg = if !err.trim().is_empty() {
                    err.trim().to_string()
                } else {
                    "Failed to re-enable Wi-Fi radio.".to_string()
                };
                return emit(json!({"ok": false, "before": before, "after": null, "error": msg}), false);
            }
        }
        if restore_bt {
            set_bluetooth_power_best_effort(true);
        }
    }

    let after_state = probe_network_state();
    emit(
        json!({"ok": true, "before": before, "after": after_state.airplane_mode, "error": null}),
        true,
    )
}

// ============================================================================
// Mobile Hotspot
// ============================================================================

#[derive(Serialize, Deserialize, Clone, Debug)]
pub(crate) struct HotspotConfig {
    pub ssid: String,
    pub password: String,
    pub band: String, // "bg" (2.4 GHz) or "a" (5 GHz)
}

#[derive(Serialize, Clone, Debug, PartialEq, Eq)]
pub(crate) struct HotspotClient {
    pub ip: String,
    pub mac: String,
    pub hostname: String,
}

#[derive(Serialize, Clone, Debug, Default)]
pub(crate) struct HotspotState {
    pub active: bool,
    pub supported: bool,
    pub dnsmasq_installed: bool,
    pub wifi_device: String,
    pub uplink_mode: String, // "ethernet" | "none"
    pub ssid: String,
    pub password: String,
    pub band: String, // "bg" | "a"
    pub profile_uuid: String,
    pub ip4_address: String,
    pub clients: Vec<HotspotClient>,
}

pub(crate) fn default_hotspot_ssid() -> String {
    let host = fs::read_to_string("/etc/hostname")
        .ok()
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "HyprDeck".to_string());
    let clean: String = host
        .chars()
        .filter(|c| c.is_ascii_alphanumeric() || *c == '-' || *c == '_')
        .take(23)
        .collect();
    let base = if clean.is_empty() { "HyprDeck" } else { clean.as_str() };
    format!("{base}-Hotspot")
}

pub(crate) fn generate_hotspot_password() -> String {
    const ALPHABET: &[u8] = b"ABCDEFGHJKLMNPQRSTUVWXYZabcdefghjkmnpqrstuvwxyz23456789";
    let mut raw = [0u8; 10];
    let filled = fs::File::open("/dev/urandom")
        .and_then(|mut f| f.read_exact(&mut raw))
        .is_ok();
    if !filled {
        let mut seed = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_nanos() as u64)
            .unwrap_or(0x9e3779b97f4a7c15)
            ^ (std::process::id() as u64);
        for b in &mut raw {
            seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1);
            *b = (seed >> 33) as u8;
        }
    }
    raw.iter()
        .map(|&b| ALPHABET[(b as usize) % ALPHABET.len()] as char)
        .collect()
}

pub(crate) fn load_hotspot_config() -> HotspotConfig {
    let path = hotspot_config_path();
    if let Ok(raw) = fs::read_to_string(&path) {
        if let Ok(mut cfg) = serde_json::from_str::<HotspotConfig>(&raw) {
            if cfg.ssid.trim().is_empty() {
                cfg.ssid = default_hotspot_ssid();
            }
            if cfg.band != "a" && cfg.band != "bg" {
                cfg.band = "bg".to_string();
            }
            return cfg;
        }
    }
    HotspotConfig {
        ssid: default_hotspot_ssid(),
        password: String::new(),
        band: "bg".to_string(),
    }
}

pub(crate) fn save_hotspot_config(cfg: &HotspotConfig) -> io::Result<()> {
    use std::io::Write;
    use std::os::unix::fs::OpenOptionsExt;

    let path = hotspot_config_path();
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent)?;
    }
    let bytes = serde_json::to_vec_pretty(cfg)
        .map_err(|e| io::Error::new(io::ErrorKind::InvalidData, e))?;
    let tmp = path.with_extension(format!("json.tmp.{}", std::process::id()));
    let mut f = fs::OpenOptions::new()
        .write(true)
        .create(true)
        .truncate(true)
        .mode(0o600)
        .open(&tmp)?;
    f.write_all(&bytes)?;
    f.sync_all()?;
    drop(f);
    fs::rename(&tmp, &path)
}

pub(crate) fn validate_hotspot_config(ssid: &str, password: &str, band: &str) -> Result<HotspotConfig, String> {
    let s = ssid.trim();
    if s.is_empty() || s.len() > 32 || s.contains(['\n', '\r', '\0']) {
        return Err("Hotspot SSID must be 1–32 characters with no control characters.".to_string());
    }
    if password.len() < 8 || password.len() > 63 || !password.bytes().all(|b| (0x20..=0x7e).contains(&b)) {
        return Err("Hotspot password must be 8–63 printable ASCII characters.".to_string());
    }
    let b = band.trim().to_lowercase();
    let norm_band = match b.as_str() {
        "bg" | "2.4" | "2.4ghz" => "bg",
        "a" | "5" | "5ghz" => "a",
        _ => return Err(format!("Unsupported hotspot band '{band}'. Use 'bg' (2.4 GHz) or 'a' (5 GHz).")),
    };
    Ok(HotspotConfig {
        ssid: s.to_string(),
        password: password.to_string(),
        band: norm_band.to_string(),
    })
}

pub(crate) fn is_dnsmasq_installed() -> bool {
    Path::new("/usr/bin/dnsmasq").exists() || Path::new("/usr/sbin/dnsmasq").exists()
}

pub(crate) fn probe_hotspot_ap_supported(wifi_dev: &str) -> bool {
    if wifi_dev.is_empty() {
        return false;
    }
    let (ok, out, _) = run_nmcli(
        &["-t", "-f", "WIFI-PROPERTIES.AP", "device", "show", wifi_dev],
        Duration::from_secs(3),
    );
    ok && out.lines().any(|l| l.trim().ends_with(":yes"))
}

pub(crate) fn parse_dnsmasq_leases(raw: &str) -> HashMap<String, String> {
    let mut map = HashMap::new();
    for line in raw.lines() {
        let cols: Vec<&str> = line.split_whitespace().collect();
        // Format: <expiry> <mac> <ip> <hostname> <client-id>
        if cols.len() >= 4 {
            let mac = cols[1].to_lowercase();
            let host = cols[3];
            if host != "*" && !host.is_empty() {
                map.insert(mac, host.to_string());
            }
        }
    }
    map
}

pub(crate) fn parse_ip_neigh_clients(raw: &str, leases: &HashMap<String, String>) -> Vec<HotspotClient> {
    let mut out = Vec::new();
    for line in raw.lines() {
        let cols: Vec<&str> = line.split_whitespace().collect();
        if cols.len() < 4 {
            continue;
        }
        let ip = cols[0];
        let state = cols.last().copied().unwrap_or("");
        if !matches!(state, "REACHABLE" | "STALE" | "DELAY" | "PROBE") {
            continue;
        }
        let mut mac = String::new();
        for w in cols.windows(2) {
            if w[0] == "lladdr" {
                mac = w[1].to_lowercase();
                break;
            }
        }
        if mac.is_empty() {
            continue;
        }
        let hostname = leases.get(&mac).cloned().unwrap_or_default();
        out.push(HotspotClient {
            ip: ip.to_string(),
            mac,
            hostname,
        });
    }
    out
}

pub(crate) fn probe_hotspot_clients(wifi_dev: &str) -> Vec<HotspotClient> {
    if wifi_dev.is_empty() {
        return Vec::new();
    }
    let lease_path = format!("/var/lib/NetworkManager/dnsmasq-{wifi_dev}.leases");
    let leases = fs::read_to_string(&lease_path)
        .map(|s| parse_dnsmasq_leases(&s))
        .unwrap_or_default();
    let (ok, out, _) = run_cmd_timeout(
        "ip",
        &["-4", "neigh", "show", "dev", wifi_dev],
        &[],
        Duration::from_secs(2),
    );
    if !ok {
        return Vec::new();
    }
    parse_ip_neigh_clients(&out, &leases)
}

pub(crate) fn probe_hotspot_state(
    devices: &[NetDevice],
    connections: &[NetConnection],
    ap_supported: bool,
) -> HotspotState {
    let wifi_dev_obj = devices.iter().find(|d| d.dev_type == "wifi");
    let wifi_device = wifi_dev_obj.map(|d| d.name.clone()).unwrap_or_default();
    let eth_active = devices
        .iter()
        .any(|d| (d.dev_type == "ethernet" || d.dev_type == "802-3-ethernet") && d.is_active);
    let uplink_mode = if eth_active { "ethernet" } else { "none" }.to_string();
    let dnsmasq_installed = is_dnsmasq_installed();

    let cfg = load_hotspot_config();

    let hotspot_conn = connections
        .iter()
        .find(|c| c.conn_type == "802-11-wireless" && (c.is_hotspot || c.name == "Hotspot"));
    let active = hotspot_conn.map(|c| c.active).unwrap_or(false);
    let profile_uuid = hotspot_conn.map(|c| c.uuid.clone()).unwrap_or_default();
    let ip4_address = if active {
        wifi_dev_obj.map(|d| d.ip4_address.clone()).unwrap_or_default()
    } else {
        String::new()
    };
    let clients = if active {
        probe_hotspot_clients(&wifi_device)
    } else {
        Vec::new()
    };

    HotspotState {
        active,
        supported: !wifi_device.is_empty() && ap_supported,
        dnsmasq_installed,
        wifi_device,
        uplink_mode,
        ssid: cfg.ssid,
        password: cfg.password,
        band: cfg.band,
        profile_uuid,
        ip4_address,
        clients,
    }
}

pub(crate) fn escape_wifi_qr_field(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for ch in s.chars() {
        if matches!(ch, '\\' | ';' | ',' | '"' | ':') {
            out.push('\\');
        }
        out.push(ch);
    }
    out
}

pub(crate) fn base64_encode(input: &[u8]) -> String {
    const TABLE: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(input.len().div_ceil(3) * 4);
    for chunk in input.chunks(3) {
        let b0 = chunk[0] as u32;
        let b1 = if chunk.len() > 1 { chunk[1] as u32 } else { 0 };
        let b2 = if chunk.len() > 2 { chunk[2] as u32 } else { 0 };
        let n = (b0 << 16) | (b1 << 8) | b2;
        out.push(TABLE[((n >> 18) & 0x3f) as usize] as char);
        out.push(TABLE[((n >> 12) & 0x3f) as usize] as char);
        if chunk.len() > 1 {
            out.push(TABLE[((n >> 6) & 0x3f) as usize] as char);
        } else {
            out.push('=');
        }
        if chunk.len() > 2 {
            out.push(TABLE[(n & 0x3f) as usize] as char);
        } else {
            out.push('=');
        }
    }
    out
}

fn build_hotspot_psk_edit_script(password: &str) -> String {
    format!("set wifi-sec.key-mgmt wpa-psk\nset wifi-sec.psk {password}\nsave persistent\nquit\n")
}

fn nmcli_edit_output_has_error(stdout: &str, stderr: &str) -> Option<String> {
    for src in [stderr, stdout] {
        for line in src.lines() {
            let trimmed = line.trim();
            if trimmed.starts_with("Error:") || trimmed.starts_with("Error ") {
                return Some(trimmed.to_string());
            }
        }
    }
    None
}

fn set_hotspot_psk_via_stdin(uuid: &str, password: &str) -> Result<(), String> {
    use std::io::Write;

    let mut child = Command::new("nmcli")
        .args(["connection", "edit", "uuid", uuid])
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|e| format!("Failed to launch nmcli connection editor: {e}"))?;

    if let Some(mut stdin) = child.stdin.take() {
        let mut script = build_hotspot_psk_edit_script(password).into_bytes();
        let write_res = stdin.write_all(&script);
        script.fill(0);
        write_res.map_err(|e| {
            sanitize_error_pub(&format!("Failed writing hotspot PSK to nmcli: {e}"), password)
        })?;
    }

    let out_handle = child.stdout.take().map(|mut s| {
        std::thread::spawn(move || {
            let mut buf = Vec::new();
            let _ = s.read_to_end(&mut buf);
            buf
        })
    });
    let err_handle = child.stderr.take().map(|mut s| {
        std::thread::spawn(move || {
            let mut buf = Vec::new();
            let _ = s.read_to_end(&mut buf);
            buf
        })
    });

    let status = wait_child_with_timeout(&mut child, Duration::from_secs(10))
        .map_err(|e| sanitize_error_pub(&format!("Failed waiting for nmcli: {e}"), password))?;
    let out_bytes = out_handle.and_then(|h| h.join().ok()).unwrap_or_default();
    let err_bytes = err_handle.and_then(|h| h.join().ok()).unwrap_or_default();
    let stdout = String::from_utf8_lossy(&out_bytes);
    let stderr = String::from_utf8_lossy(&err_bytes);

    let Some(st) = status else {
        return Err("Timed out configuring Hotspot WPA password.".to_string());
    };

    if !st.success() {
        let raw = if !stderr.trim().is_empty() { stderr.trim() } else { stdout.trim() };
        let msg = if !raw.is_empty() {
            sanitize_error_pub(raw, password)
        } else {
            "Failed to configure Hotspot WPA password.".to_string()
        };
        return Err(msg);
    }

    if let Some(err_line) = nmcli_edit_output_has_error(&stdout, &stderr) {
        return Err(sanitize_error_pub(&err_line, password));
    }
    Ok(())
}

fn ensure_hotspot_profile(wifi_dev: &str, cfg: &HotspotConfig, existing_uuid: &str) -> Result<String, String> {
    let uuid = if !existing_uuid.is_empty() {
        let (ok, _, err) = run_nmcli(
            &[
                "connection",
                "modify",
                "uuid",
                existing_uuid,
                "connection.interface-name",
                wifi_dev,
                "connection.autoconnect",
                "no",
                "802-11-wireless.ssid",
                &cfg.ssid,
                "802-11-wireless.mode",
                "ap",
                "802-11-wireless.band",
                &cfg.band,
                "ipv4.method",
                "shared",
                "ipv6.method",
                "ignore",
            ],
            Duration::from_secs(10),
        );
        if !ok {
            let msg = if !err.trim().is_empty() {
                sanitize_error_pub(err.trim(), &cfg.password)
            } else {
                "Failed to update Hotspot profile.".to_string()
            };
            return Err(msg);
        }
        existing_uuid.to_string()
    } else {
        let (ok, _, err) = run_nmcli(
            &[
                "connection",
                "add",
                "type",
                "wifi",
                "ifname",
                wifi_dev,
                "con-name",
                "Hotspot",
                "autoconnect",
                "no",
                "ssid",
                &cfg.ssid,
                "--",
                "802-11-wireless.mode",
                "ap",
                "802-11-wireless.band",
                &cfg.band,
                "ipv4.method",
                "shared",
                "ipv6.method",
                "ignore",
            ],
            Duration::from_secs(10),
        );
        if !ok {
            let msg = if !err.trim().is_empty() {
                sanitize_error_pub(err.trim(), &cfg.password)
            } else {
                "Failed to create Hotspot profile.".to_string()
            };
            return Err(msg);
        }

        let st = probe_network_state();
        st.connections
            .iter()
            .find(|c| c.conn_type == "802-11-wireless" && (c.is_hotspot || c.name == "Hotspot"))
            .map(|c| c.uuid.clone())
            .ok_or_else(|| "Hotspot profile created but UUID not found.".to_string())?
    };

    // Set WPA PSK via stdin so the secret never appears in /proc/<pid>/cmdline.
    set_hotspot_psk_via_stdin(&uuid, &cfg.password)?;
    Ok(uuid)
}

fn op_hotspot_start() -> i32 {
    let before_state = probe_network_state();
    if !before_state.available {
        return emit(
            json!({"ok": false, "before": null, "after": null, "error": before_state.error.unwrap_or_else(|| "NetworkManager unavailable.".into())}),
            false,
        );
    }
    let before = before_state.hotspot.clone();
    if before.wifi_device.is_empty() {
        return emit(json!({"ok": false, "before": before, "after": null, "error": "No Wi-Fi device found."}), false);
    }
    if !before.supported {
        return emit(json!({"ok": false, "before": before, "after": null, "error": "Wi-Fi adapter does not support AP/Hotspot mode."}), false);
    }
    if !before_state.general.wifi_hw_enabled {
        return emit(json!({"ok": false, "before": before, "after": null, "error": "Wi-Fi hardware is disabled."}), false);
    }

    // Ensure Wi-Fi radio is enabled and airplane mode is cleared
    clear_airplane_if_active();
    if !before_state.general.wifi_enabled {
        let (ok, _, err) = run_nmcli(&["radio", "wifi", "on"], Duration::from_secs(5));
        if !ok {
            let msg = if !err.trim().is_empty() { err.trim().to_string() } else { "Failed to enable Wi-Fi radio.".into() };
            return emit(json!({"ok": false, "before": before, "after": null, "error": msg}), false);
        }
    }

    let mut cfg = load_hotspot_config();
    if cfg.password.len() < 8 {
        cfg.password = generate_hotspot_password();
        let _ = save_hotspot_config(&cfg);
    }

    let uuid = match ensure_hotspot_profile(&before.wifi_device, &cfg, &before.profile_uuid) {
        Ok(u) => u,
        Err(e) => return emit(json!({"ok": false, "before": before, "after": null, "error": e}), false),
    };

    let (ok, _, err) = run_nmcli(&["connection", "up", "uuid", &uuid], Duration::from_secs(15));
    if !ok {
        let raw_err = sanitize_error_pub(err.trim(), &cfg.password);
        let msg = if !is_dnsmasq_installed() && (raw_err.to_lowercase().contains("dnsmasq") || raw_err.to_lowercase().contains("shared")) {
            "dnsmasq is not installed (required by NetworkManager for Hotspot DHCP/DNS). Install it with: sudo pacman -S dnsmasq".to_string()
        } else if !raw_err.is_empty() {
            raw_err
        } else {
            "Failed to start Mobile Hotspot.".to_string()
        };
        return emit(json!({"ok": false, "before": before, "after": null, "error": msg}), false);
    }

    let after_state = probe_network_state();
    emit(json!({"ok": true, "before": before, "after": after_state.hotspot, "error": null}), true)
}

fn op_hotspot_stop() -> i32 {
    let before_state = probe_network_state();
    if !before_state.available {
        return emit(
            json!({"ok": false, "before": null, "after": null, "error": before_state.error.unwrap_or_else(|| "NetworkManager unavailable.".into())}),
            false,
        );
    }
    let before = before_state.hotspot.clone();
    if !before.active || before.profile_uuid.is_empty() {
        return emit(json!({"ok": true, "before": before, "after": before, "error": null}), true);
    }

    let (ok, _, err) = run_nmcli(&["connection", "down", "uuid", &before.profile_uuid], Duration::from_secs(10));
    if !ok {
        let msg = if !err.trim().is_empty() { err.trim().to_string() } else { "Failed to stop Hotspot.".into() };
        return emit(json!({"ok": false, "before": before, "after": null, "error": msg}), false);
    }
    let after_state = probe_network_state();
    emit(json!({"ok": true, "before": before, "after": after_state.hotspot, "error": null}), true)
}

fn op_hotspot_config() -> i32 {
    let raw = read_stdin_line_trimmed();
    let val: Value = match serde_json::from_str(&raw) {
        Ok(Value::Object(m)) => Value::Object(m),
        _ => return emit(json!({"ok": false, "before": null, "after": null, "error": "Hotspot config payload must be a JSON object."}), false),
    };
    let ssid = val.get("ssid").and_then(|v| v.as_str()).unwrap_or("");
    let password = val.get("password").and_then(|v| v.as_str()).unwrap_or("");
    let band = val.get("band").and_then(|v| v.as_str()).unwrap_or("bg");

    let cfg = match validate_hotspot_config(ssid, password, band) {
        Ok(c) => c,
        Err(e) => return emit(json!({"ok": false, "before": null, "after": null, "error": e}), false),
    };

    let before_state = probe_network_state();
    let before = before_state.hotspot.clone();
    if let Err(e) = save_hotspot_config(&cfg) {
        return emit(json!({"ok": false, "before": before, "after": null, "error": format!("Failed to save hotspot config: {e}")}), false);
    }

    if before_state.available && !before.profile_uuid.is_empty() && !before.wifi_device.is_empty() {
        if let Err(e) = ensure_hotspot_profile(&before.wifi_device, &cfg, &before.profile_uuid) {
            return emit(json!({"ok": false, "before": before, "after": null, "error": e}), false);
        }
        if before.active {
            let _ = run_nmcli(&["connection", "up", "uuid", &before.profile_uuid], Duration::from_secs(15));
        }
    }

    let after_state = probe_network_state();
    emit(json!({"ok": true, "before": before, "after": after_state.hotspot, "error": null}), true)
}

fn op_hotspot_qr() -> i32 {
    use std::io::Write;

    let mut cfg = load_hotspot_config();
    if cfg.password.len() < 8 {
        cfg.password = generate_hotspot_password();
        let _ = save_hotspot_config(&cfg);
    }
    let payload = format!(
        "WIFI:T:WPA;S:{};P:{};;",
        escape_wifi_qr_field(&cfg.ssid),
        escape_wifi_qr_field(&cfg.password)
    );
    let mut child = match Command::new("qrencode")
        .args(["-t", "SVG", "-m", "2", "-o", "-"])
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
    {
        Ok(c) => c,
        Err(e) => {
            return emit(
                json!({"ok": false, "data_uri": "", "error": format!("qrencode unavailable: {e}")}),
                false,
            );
        }
    };

    if let Some(mut stdin) = child.stdin.take() {
        let mut bytes = payload.into_bytes();
        let _ = stdin.write_all(&bytes);
        bytes.fill(0);
    }

    let output = child.wait_with_output();
    match output {
        Ok(out) if out.status.success() && !out.stdout.is_empty() => {
            let b64 = base64_encode(&out.stdout);
            let data_uri = format!("data:image/svg+xml;base64,{b64}");
            emit(
                json!({"ok": true, "data_uri": data_uri, "ssid": cfg.ssid, "error": null}),
                true,
            )
        }
        Ok(out) => {
            let err = sanitize_error_pub(String::from_utf8_lossy(&out.stderr).trim(), &cfg.password);
            emit(
                json!({"ok": false, "data_uri": "", "error": if err.is_empty() { "qrencode failed".into() } else { err }}),
                false,
            )
        }
        Err(e) => emit(
            json!({"ok": false, "data_uri": "", "error": format!("qrencode unavailable: {e}")}),
            false,
        ),
    }
}

pub(crate) fn op_hotspot(args: &[String]) -> i32 {
    let sub = args.first().map(|s| s.as_str()).unwrap_or("");
    match sub {
        "start" => op_hotspot_start(),
        "stop" => op_hotspot_stop(),
        "config" => op_hotspot_config(),
        "qr" => op_hotspot_qr(),
        _ => {
            eprintln!("Usage: hyprdeck-qs-helper network hotspot <start|stop|config|qr>");
            2
        }
    }
}

// ============================================================================
// VPN
// ============================================================================

#[derive(Serialize, Clone, Debug, Default)]
pub(crate) struct VpnPlugins {
    pub wireguard: bool,
    pub openvpn: bool,
    pub l2tp: bool,
    pub strongswan: bool,
}

#[derive(Serialize, Clone, Debug)]
pub(crate) struct VpnProfile {
    pub uuid: String,
    pub name: String,
    pub vpn_type: String,
    pub active: bool,
    pub autoconnect: bool,
    pub never_default: bool,
    pub device: String,
    pub ip4_address: String,
}

#[derive(Serialize, Clone, Debug, Default)]
pub(crate) struct VpnState {
    pub plugins: VpnPlugins,
    pub profiles: Vec<VpnProfile>,
    pub last_used_uuid: String,
}

#[derive(Serialize, Deserialize, Clone, Debug, Default)]
struct VpnPersisted {
    last_used_uuid: String,
}

fn load_vpn_last_used() -> String {
    fs::read_to_string(vpn_state_path())
        .ok()
        .and_then(|s| serde_json::from_str::<VpnPersisted>(&s).ok())
        .map(|v| v.last_used_uuid)
        .unwrap_or_default()
}

fn save_vpn_last_used(uuid: &str) {
    let p = VpnPersisted {
        last_used_uuid: uuid.to_string(),
    };
    if let Ok(bytes) = serde_json::to_vec_pretty(&p) {
        let _ = atomic_write_bytes(&vpn_state_path(), &bytes);
    }
}

fn has_nm_vpn_plugin(filename: &str) -> bool {
    Path::new("/usr/lib/NetworkManager/VPN").join(filename).exists()
        || Path::new("/etc/NetworkManager/VPN").join(filename).exists()
}

pub(crate) fn probe_vpn_plugins() -> VpnPlugins {
    VpnPlugins {
        wireguard: true,
        openvpn: has_nm_vpn_plugin("nm-openvpn-service.name"),
        l2tp: has_nm_vpn_plugin("nm-l2tp-service.name"),
        strongswan: has_nm_vpn_plugin("nm-strongswan-service.name"),
    }
}

pub(crate) fn probe_vpn_state(connections: &[NetConnection], devices: &[NetDevice]) -> VpnState {
    let plugins = probe_vpn_plugins();
    let last_used_uuid = load_vpn_last_used();
    let mut profiles = Vec::new();

    for c in connections {
        if c.conn_type != "vpn" && c.conn_type != "wireguard" {
            continue;
        }
        let mut never_default = false;
        let mut vpn_type = if c.conn_type == "wireguard" {
            "wireguard".to_string()
        } else {
            "vpn".to_string()
        };

        let (ok, out, _) = run_nmcli(
            &[
                "-t",
                "-f",
                "ipv4.never-default,vpn.service-type",
                "connection",
                "show",
                "uuid",
                &c.uuid,
            ],
            Duration::from_secs(3),
        );
        if ok {
            for ln in out.lines() {
                let parts = split_nmcli_terse_line(ln);
                if parts.len() >= 2 {
                    let k = parts[0].trim();
                    let v = parts[1].trim().to_lowercase();
                    if k == "ipv4.never-default" {
                        never_default = v == "yes" || v == "true";
                    } else if k == "vpn.service-type" && !v.is_empty() {
                        if v.contains("openvpn") {
                            vpn_type = "openvpn".to_string();
                        } else if v.contains("l2tp") {
                            vpn_type = "l2tp".to_string();
                        } else if v.contains("strongswan") {
                            vpn_type = "strongswan".to_string();
                        }
                    }
                }
            }
        }

        let ip4_address = devices
            .iter()
            .find(|d| {
                (!c.device.is_empty() && d.name == c.device)
                    || (!d.active_uuid.is_empty() && d.active_uuid == c.uuid)
            })
            .map(|d| d.ip4_address.clone())
            .unwrap_or_default();

        profiles.push(VpnProfile {
            uuid: c.uuid.clone(),
            name: c.name.clone(),
            vpn_type,
            active: c.active,
            autoconnect: c.autoconnect,
            never_default,
            device: c.device.clone(),
            ip4_address,
        });
    }

    VpnState {
        plugins,
        profiles,
        last_used_uuid,
    }
}

pub(crate) fn detect_vpn_import_type(path: &Path) -> Result<&'static str, String> {
    let ext = path
        .extension()
        .and_then(|e| e.to_str())
        .unwrap_or("")
        .to_lowercase();
    match ext.as_str() {
        "ovpn" => Ok("openvpn"),
        "conf" => Ok("wireguard"),
        _ => Err("Unsupported VPN file type. Choose an OpenVPN (.ovpn) or WireGuard (.conf) file.".to_string()),
    }
}

fn op_vpn_import(path_raw: &str) -> i32 {
    let path = Path::new(path_raw);
    if !path.is_file() {
        return emit(json!({"ok": false, "before": null, "after": null, "error": format!("VPN config file not found: {path_raw}")}), false);
    }
    let vpn_type = match detect_vpn_import_type(path) {
        Ok(t) => t,
        Err(e) => return emit(json!({"ok": false, "before": null, "after": null, "error": e}), false),
    };
    let plugins = probe_vpn_plugins();
    if vpn_type == "openvpn" && !plugins.openvpn {
        return emit(
            json!({"ok": false, "before": null, "after": null, "error": "OpenVPN plugin is not installed. Install it with: sudo pacman -S networkmanager-openvpn"}),
            false,
        );
    }

    let (ok, out, err) = run_nmcli(
        &["connection", "import", "type", vpn_type, "file", path_raw],
        Duration::from_secs(10),
    );
    if !ok {
        let msg = if !err.trim().is_empty() {
            err.trim().to_string()
        } else if !out.trim().is_empty() {
            out.trim().to_string()
        } else {
            "Failed to import VPN profile.".to_string()
        };
        return emit(json!({"ok": false, "before": null, "after": null, "error": msg}), false);
    }

    let after_state = probe_network_state();
    emit(json!({"ok": true, "before": null, "after": after_state.vpn, "error": null}), true)
}

fn op_vpn_up(uuid_raw: &str) -> i32 {
    let norm_uuid = match validate_uuid(uuid_raw) {
        Ok(u) => u,
        Err(e) => return emit(json!({"ok": false, "before": null, "after": null, "error": e}), false),
    };
    let before_state = probe_network_state();
    let (ok, _, err) = run_nmcli(&["connection", "up", "uuid", &norm_uuid], Duration::from_secs(20));
    if !ok {
        let msg = if !err.trim().is_empty() { err.trim().to_string() } else { "Failed to connect VPN.".into() };
        return emit(json!({"ok": false, "before": before_state.vpn, "after": null, "error": msg}), false);
    }
    save_vpn_last_used(&norm_uuid);
    let after_state = probe_network_state();
    emit(json!({"ok": true, "before": before_state.vpn, "after": after_state.vpn, "error": null}), true)
}

fn op_vpn_down(uuid_raw: &str) -> i32 {
    let norm_uuid = match validate_uuid(uuid_raw) {
        Ok(u) => u,
        Err(e) => return emit(json!({"ok": false, "before": null, "after": null, "error": e}), false),
    };
    let before_state = probe_network_state();
    let (ok, _, err) = run_nmcli(&["connection", "down", "uuid", &norm_uuid], Duration::from_secs(10));
    if !ok {
        let msg = if !err.trim().is_empty() { err.trim().to_string() } else { "Failed to disconnect VPN.".into() };
        return emit(json!({"ok": false, "before": before_state.vpn, "after": null, "error": msg}), false);
    }
    let after_state = probe_network_state();
    emit(json!({"ok": true, "before": before_state.vpn, "after": after_state.vpn, "error": null}), true)
}

fn op_vpn_update(uuid_raw: &str) -> i32 {
    let norm_uuid = match validate_uuid(uuid_raw) {
        Ok(u) => u,
        Err(e) => return emit(json!({"ok": false, "before": null, "after": null, "error": e}), false),
    };
    let raw = read_stdin_line_trimmed();
    let val: Value = match serde_json::from_str(&raw) {
        Ok(Value::Object(m)) => Value::Object(m),
        _ => return emit(json!({"ok": false, "before": null, "after": null, "error": "VPN update payload must be a JSON object."}), false),
    };
    let mut mod_args = vec![
        "connection".to_string(),
        "modify".to_string(),
        "uuid".to_string(),
        norm_uuid.clone(),
    ];
    let mut changed = false;
    if let Some(ac) = val.get("autoconnect").and_then(|v| v.as_bool()) {
        mod_args.push("connection.autoconnect".to_string());
        mod_args.push(if ac { "yes" } else { "no" }.to_string());
        changed = true;
    }
    if let Some(nd) = val.get("never_default").and_then(|v| v.as_bool()) {
        mod_args.push("ipv4.never-default".to_string());
        mod_args.push(if nd { "yes" } else { "no" }.to_string());
        changed = true;
    }
    if !changed {
        return emit(json!({"ok": false, "before": null, "after": null, "error": "No VPN settings provided."}), false);
    }
    let refs: Vec<&str> = mod_args.iter().map(|s| s.as_str()).collect();
    let (ok, _, err) = run_nmcli(&refs, Duration::from_secs(5));
    if !ok {
        let msg = if !err.trim().is_empty() { err.trim().to_string() } else { "Failed to update VPN profile.".into() };
        return emit(json!({"ok": false, "before": null, "after": null, "error": msg}), false);
    }
    let after_state = probe_network_state();
    emit(json!({"ok": true, "before": null, "after": after_state.vpn, "error": null}), true)
}

fn op_vpn_delete(uuid_raw: &str) -> i32 {
    let norm_uuid = match validate_uuid(uuid_raw) {
        Ok(u) => u,
        Err(e) => return emit(json!({"ok": false, "before": null, "after": null, "error": e}), false),
    };
    let before_state = probe_network_state();
    let (ok, _, err) = run_nmcli(&["connection", "delete", "uuid", &norm_uuid], Duration::from_secs(10));
    if !ok {
        let msg = if !err.trim().is_empty() { err.trim().to_string() } else { "Failed to delete VPN profile.".into() };
        return emit(json!({"ok": false, "before": before_state.vpn, "after": null, "error": msg}), false);
    }
    let after_state = probe_network_state();
    emit(json!({"ok": true, "before": before_state.vpn, "after": after_state.vpn, "error": null}), true)
}

pub(crate) fn op_vpn(args: &[String]) -> i32 {
    let sub = args.first().map(|s| s.as_str()).unwrap_or("");
    match sub {
        "import" if args.len() >= 2 => op_vpn_import(&args[1]),
        "up" if args.len() >= 2 => op_vpn_up(&args[1]),
        "down" if args.len() >= 2 => op_vpn_down(&args[1]),
        "update" if args.len() >= 2 => op_vpn_update(&args[1]),
        "delete" if args.len() >= 2 => op_vpn_delete(&args[1]),
        _ => {
            eprintln!("Usage: hyprdeck-qs-helper network vpn <import|up|down|update|delete> ...");
            2
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn escapes_wifi_qr_fields_and_encodes_base64() {
        assert_eq!(escape_wifi_qr_field(r#"My;Wi:Fi,"Net"\1"#), r#"My\;Wi\:Fi\,\"Net\"\\1"#);
        assert_eq!(base64_encode(b""), "");
        assert_eq!(base64_encode(b"f"), "Zg==");
        assert_eq!(base64_encode(b"fo"), "Zm8=");
        assert_eq!(base64_encode(b"foo"), "Zm9v");
        assert_eq!(base64_encode(b"<svg/>"), "PHN2Zy8+");
    }

    #[test]
    fn parses_dnsmasq_leases_and_ip_neigh_clients() {
        let lease_raw = "1798099999 aa:bb:cc:dd:ee:ff 10.42.0.50 Pixel-9 01:aa:bb\n1798099999 11:22:33:44:55:66 10.42.0.51 * *\n";
        let leases = parse_dnsmasq_leases(lease_raw);
        assert_eq!(leases.get("aa:bb:cc:dd:ee:ff").map(|s| s.as_str()), Some("Pixel-9"));
        assert!(!leases.contains_key("11:22:33:44:55:66"));

        let neigh_raw = "\
10.42.0.50 lladdr AA:BB:CC:DD:EE:FF REACHABLE
10.42.0.51 lladdr 11:22:33:44:55:66 STALE
10.42.0.52 FAILED
10.42.0.53 lladdr 77:88:99:aa:bb:cc INCOMPLETE
";
        let clients = parse_ip_neigh_clients(neigh_raw, &leases);
        assert_eq!(clients.len(), 2);
        assert_eq!(clients[0], HotspotClient {
            ip: "10.42.0.50".into(),
            mac: "aa:bb:cc:dd:ee:ff".into(),
            hostname: "Pixel-9".into(),
        });
        assert_eq!(clients[1].hostname, "");
    }

    #[test]
    fn validates_hotspot_config_and_vpn_import_type() {
        let cfg = validate_hotspot_config("MyHotspot", "secret123", "5GHz").unwrap();
        assert_eq!(cfg.band, "a");
        assert!(validate_hotspot_config("", "secret123", "bg").is_err());
        assert!(validate_hotspot_config("MyHotspot", "short", "bg").is_err());
        assert!(validate_hotspot_config("MyHotspot", "secret123", "6ghz").is_err());

        assert_eq!(detect_vpn_import_type(Path::new("/tmp/work.ovpn")).unwrap(), "openvpn");
        assert_eq!(detect_vpn_import_type(Path::new("/tmp/wg0.conf")).unwrap(), "wireguard");
        assert!(detect_vpn_import_type(Path::new("/tmp/foo.txt")).is_err());
    }

    #[test]
    fn builds_hotspot_psk_stdin_script() {
        let script = build_hotspot_psk_edit_script("Pass 123!@#");
        assert_eq!(
            script,
            "set wifi-sec.key-mgmt wpa-psk\nset wifi-sec.psk Pass 123!@#\nsave persistent\nquit\n"
        );
        assert!(nmcli_edit_output_has_error("Connection saved.", "").is_none());
        assert!(nmcli_edit_output_has_error("Error: failed to set 'psk' property.", "").is_some());
    }
}
