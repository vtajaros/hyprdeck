use crate::network_extras::{clear_airplane_if_active, op_airplane, op_hotspot, op_vpn};
use crate::network_state::{
    cmd_network_state, probe_network_state, run_nmcli, split_nmcli_terse_line, NetConnection,
    NetDevice, NetworkState,
};
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};
use std::fs;
use std::io::{self, BufRead, Write};
use std::net::{IpAddr, Ipv4Addr, Ipv6Addr};
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::PathBuf;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

const PROFILE_SHOW_FIELDS: &str = "connection.id,connection.uuid,connection.type,connection.interface-name,connection.autoconnect,connection.metered,ipv4.method,ipv4.addresses,ipv4.gateway,ipv4.dns,ipv4.dns-search,ipv4.ignore-auto-dns,ipv6.method,ipv6.addresses,ipv6.gateway,ipv6.dns,ipv6.dns-search,ipv6.ignore-auto-dns,802-3-ethernet.mtu,802-11-wireless.mtu";

fn emit(v: Value, ok: bool) -> i32 {
    println!("{v}");
    if ok { 0 } else { 1 }
}

pub fn validate_uuid(raw: &str) -> Result<String, String> {
    let norm = raw.trim().to_lowercase();
    let bytes = norm.as_bytes();
    let valid = bytes.len() == 36
        && bytes.iter().enumerate().all(|(i, &b)| match i {
            8 | 13 | 18 | 23 => b == b'-',
            _ => matches!(b, b'0'..=b'9' | b'a'..=b'f'),
        });
    if !valid {
        return Err(format!("Invalid connection UUID: '{raw}'."));
    }
    Ok(norm)
}

pub fn validate_iface_name(raw: &str) -> Result<String, String> {
    let s = raw.trim();
    if s.is_empty()
        || s.len() > 64
        || !s
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'_' | b'.' | b'-'))
    {
        return Err(format!("Invalid network device name: '{raw}'."));
    }
    Ok(s.to_string())
}

fn split_tokens_or_list(v: Option<&Value>, skip_dashdash: bool) -> Result<Vec<String>, String> {
    match v {
        None | Some(Value::Null) => Ok(Vec::new()),
        Some(Value::String(s)) => {
            let trimmed = s.trim();
            if trimmed.is_empty() || (skip_dashdash && trimmed == "--") {
                return Ok(Vec::new());
            }
            Ok(trimmed
                .split(|c: char| c.is_whitespace() || c == ',')
                .map(|p| p.trim().to_string())
                .filter(|p| !p.is_empty() && !(skip_dashdash && p == "--"))
                .collect())
        }
        Some(Value::Array(arr)) => Ok(arr
            .iter()
            .filter_map(|x| x.as_str().map(|s| s.trim().to_string()))
            .filter(|s| !s.is_empty() && !(skip_dashdash && s == "--"))
            .collect()),
        Some(_) => Err("Expected string or array.".to_string()),
    }
}

pub fn validate_dns_list(v: Option<&Value>, version: u8) -> Result<Vec<String>, String> {
    if let Some(Value::String(s)) = v {
        if s.trim().eq_ignore_ascii_case("auto") {
            return Ok(Vec::new());
        }
    }
    let items = split_tokens_or_list(v, false)?;
    if items.len() == 1 && items[0].eq_ignore_ascii_case("auto") {
        return Ok(Vec::new());
    }
    let mut out = Vec::with_capacity(items.len());
    for item in items {
        let addr: IpAddr = item
            .parse()
            .map_err(|_| format!("Invalid DNS IP address: '{item}'."))?;
        match (version, addr) {
            (4, IpAddr::V4(ip)) => out.push(ip.to_string()),
            (6, IpAddr::V6(ip)) => out.push(ip.to_string()),
            _ => return Err(format!("Expected IPv{version} DNS address, got '{item}'.")),
        }
    }
    Ok(out)
}

pub fn validate_cidr_list(v: Option<&Value>, version: u8) -> Result<Vec<String>, String> {
    let items = split_tokens_or_list(v, true)?;
    let example = if version == 4 { "192.168.1.50/24" } else { "fd00::10/64" };
    let mut out = Vec::with_capacity(items.len());
    for item in items {
        let Some((ip_s, pfx_s)) = item.split_once('/') else {
            return Err(format!(
                "IPv{version} address '{item}' must include prefix length or mask (e.g. {example})."
            ));
        };
        if version == 4 {
            let ip: Ipv4Addr = ip_s
                .trim()
                .parse()
                .map_err(|_| format!("Invalid IPv4 CIDR address: '{item}'."))?;
            let prefix: u32 = if let Ok(n) = pfx_s.trim().parse::<u32>() {
                if n > 32 {
                    return Err(format!("Invalid IPv4 CIDR address: '{item}'."));
                }
                n
            } else if let Ok(mask) = pfx_s.trim().parse::<Ipv4Addr>() {
                let m = u32::from(mask);
                let inv = !m;
                if (inv & inv.wrapping_add(1)) != 0 {
                    return Err(format!("Invalid IPv4 CIDR address: '{item}'."));
                }
                m.leading_ones()
            } else {
                return Err(format!("Invalid IPv4 CIDR address: '{item}'."));
            };
            out.push(format!("{ip}/{prefix}"));
        } else {
            let ip: Ipv6Addr = ip_s
                .trim()
                .parse()
                .map_err(|_| format!("Invalid IPv6 CIDR address: '{item}'."))?;
            let prefix: u32 = pfx_s
                .trim()
                .parse()
                .map_err(|_| format!("Invalid IPv6 CIDR address: '{item}'."))?;
            if prefix > 128 {
                return Err(format!("Invalid IPv6 CIDR address: '{item}'."));
            }
            out.push(format!("{ip}/{prefix}"));
        }
    }
    Ok(out)
}

pub fn validate_gateway(v: Option<&Value>, version: u8) -> Result<String, String> {
    let Some(val) = v else { return Ok(String::new()) };
    if val.is_null() {
        return Ok(String::new());
    }
    let s = val.as_str().unwrap_or("").trim();
    if s.is_empty() || s == "--" {
        return Ok(String::new());
    }
    if version == 4 {
        let ip: Ipv4Addr = s
            .parse()
            .map_err(|_| format!("Invalid IPv4 gateway address: '{s}'."))?;
        Ok(ip.to_string())
    } else {
        let ip: Ipv6Addr = s
            .parse()
            .map_err(|_| format!("Invalid IPv6 gateway address: '{s}'."))?;
        Ok(ip.to_string())
    }
}

pub fn validate_dns_search_list(v: Option<&Value>) -> Result<Vec<String>, String> {
    let items = split_tokens_or_list(v, true)?;
    for item in &items {
        let ok = !item.is_empty()
            && item.len() <= 253
            && item.as_bytes()[0].is_ascii_alphanumeric()
            && item
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'_' | b'-'));
        if !ok {
            return Err(format!("Invalid DNS search domain: '{item}'."));
        }
    }
    Ok(items)
}

pub fn validate_mtu(v: Option<&Value>) -> Result<String, String> {
    let Some(val) = v else { return Ok("auto".to_string()) };
    if val.is_null() {
        return Ok("auto".to_string());
    }
    let s = match val {
        Value::String(st) => st.trim().to_lowercase(),
        Value::Number(n) => n.to_string(),
        _ => return Err("Invalid MTU value.".to_string()),
    };
    if s.is_empty() || s == "auto" || s == "0" || s == "--" {
        return Ok("auto".to_string());
    }
    let n: u32 = s
        .parse()
        .map_err(|_| format!("MTU must be 'auto' or an integer between 576 and 9000, got '{s}'."))?;
    if !(576..=9000).contains(&n) {
        return Err(format!("MTU must be between 576 and 9000 bytes, got {n}."));
    }
    Ok(n.to_string())
}

fn clean_nm_val(val: Option<&str>) -> String {
    let s = val.unwrap_or("").trim();
    if s == "--" { String::new() } else { s.to_string() }
}

fn split_nm_csv(val: Option<&str>) -> Vec<String> {
    let s = clean_nm_val(val);
    if s.is_empty() {
        return Vec::new();
    }
    s.split(',')
        .map(|p| p.trim().to_string())
        .filter(|p| !p.is_empty() && p != "--")
        .collect()
}

fn read_connection_fields(uuid: &str, fields: &str, timeout: Duration) -> Option<HashMap<String, String>> {
    let (ok, out, _) = run_nmcli(&["-t", "-f", fields, "connection", "show", "uuid", uuid], timeout);
    if !ok {
        return None;
    }
    let mut map = HashMap::new();
    for line in out.lines() {
        if line.trim().is_empty() {
            continue;
        }
        let parts = split_nmcli_terse_line(line);
        if parts.len() >= 2 {
            let key = parts[0].trim().to_string();
            let val = if parts.len() > 2 {
                parts[1..].join(":")
            } else {
                parts[1].clone()
            };
            map.insert(key, val);
        }
    }
    if map.is_empty() { None } else { Some(map) }
}

pub fn parse_connection_profile(raw: &str) -> Result<Value, String> {
    let mut fields = HashMap::new();
    for line in raw.lines() {
        if line.trim().is_empty() {
            continue;
        }
        let parts = split_nmcli_terse_line(line);
        if parts.len() >= 2 {
            let key = parts[0].trim().to_string();
            let val = if parts.len() > 2 {
                parts[1..].join(":")
            } else {
                parts[1].clone()
            };
            fields.insert(key, val);
        }
    }
    if fields.is_empty() {
        return Err("Empty connection profile output.".to_string());
    }

    let ctype = clean_nm_val(fields.get("connection.type").map(|s| s.as_str()));
    let mtu_raw = match ctype.as_str() {
        "802-3-ethernet" => clean_nm_val(fields.get("802-3-ethernet.mtu").map(|s| s.as_str())),
        "802-11-wireless" => clean_nm_val(fields.get("802-11-wireless.mtu").map(|s| s.as_str())),
        _ => String::new(),
    };
    let mtu = if mtu_raw.is_empty() || mtu_raw == "0" || mtu_raw.eq_ignore_ascii_case("auto") {
        "auto".to_string()
    } else {
        mtu_raw
    };

    let metered_raw = clean_nm_val(fields.get("connection.metered").map(|s| s.as_str())).to_lowercase();
    let metered = if matches!(metered_raw.as_str(), "yes" | "no" | "unknown") {
        metered_raw
    } else {
        "unknown".to_string()
    };

    let ip4_method = {
        let m = clean_nm_val(fields.get("ipv4.method").map(|s| s.as_str())).to_lowercase();
        if m.is_empty() { "auto".to_string() } else { m }
    };
    let ip6_method = {
        let m = clean_nm_val(fields.get("ipv6.method").map(|s| s.as_str())).to_lowercase();
        if m.is_empty() { "auto".to_string() } else { m }
    };

    Ok(json!({
        "uuid": clean_nm_val(fields.get("connection.uuid").map(|s| s.as_str())).to_lowercase(),
        "name": clean_nm_val(fields.get("connection.id").map(|s| s.as_str())),
        "type": ctype,
        "interface_name": clean_nm_val(fields.get("connection.interface-name").map(|s| s.as_str())),
        "autoconnect": clean_nm_val(fields.get("connection.autoconnect").map(|s| s.as_str())).eq_ignore_ascii_case("yes"),
        "metered": metered,
        "mtu": mtu,
        "ipv4": {
            "method": ip4_method,
            "addresses": split_nm_csv(fields.get("ipv4.addresses").map(|s| s.as_str())),
            "gateway": clean_nm_val(fields.get("ipv4.gateway").map(|s| s.as_str())),
            "dns": split_nm_csv(fields.get("ipv4.dns").map(|s| s.as_str())),
            "dns_search": split_nm_csv(fields.get("ipv4.dns-search").map(|s| s.as_str())),
            "ignore_auto_dns": clean_nm_val(fields.get("ipv4.ignore-auto-dns").map(|s| s.as_str())).eq_ignore_ascii_case("yes"),
        },
        "ipv6": {
            "method": ip6_method,
            "addresses": split_nm_csv(fields.get("ipv6.addresses").map(|s| s.as_str())),
            "gateway": clean_nm_val(fields.get("ipv6.gateway").map(|s| s.as_str())),
            "dns": split_nm_csv(fields.get("ipv6.dns").map(|s| s.as_str())),
            "dns_search": split_nm_csv(fields.get("ipv6.dns-search").map(|s| s.as_str())),
            "ignore_auto_dns": clean_nm_val(fields.get("ipv6.ignore-auto-dns").map(|s| s.as_str())).eq_ignore_ascii_case("yes"),
        }
    }))
}

fn find_connection<'a>(state: &'a NetworkState, uuid: &str) -> Option<&'a NetConnection> {
    state.connections.iter().find(|c| c.uuid == uuid)
}

fn find_device<'a>(state: &'a NetworkState, name: &str) -> Option<&'a NetDevice> {
    state.devices.iter().find(|d| d.name == name)
}

fn read_stdin_line_trimmed() -> String {
    let mut line = String::new();
    let stdin = io::stdin();
    let mut lock = stdin.lock();
    let _ = lock.read_line(&mut line);
    line.trim_end_matches(['\r', '\n']).to_string()
}

fn op_wifi(mode_raw: &str) -> i32 {
    let enabled = match mode_raw.trim().to_lowercase().as_str() {
        "on" | "1" | "true" => true,
        "off" | "0" | "false" => false,
        other => return emit(json!({"ok": false, "before": null, "after": null, "error": format!("Invalid wifi mode: {other}")}), false),
    };
    let before_state = probe_network_state();
    if !before_state.available {
        return emit(json!({"ok": false, "before": null, "after": null, "error": before_state.error.unwrap_or_else(|| "NetworkManager unavailable.".into())}), false);
    }
    let before_gen = before_state.general.clone();
    if !before_gen.wifi_hw_enabled {
        return emit(json!({"ok": false, "before": before_gen, "after": null, "error": "Wi-Fi hardware is disabled."}), false);
    }
    if enabled {
        clear_airplane_if_active();
    }
    let mode_s = if enabled { "on" } else { "off" };
    let (ok, _, err) = run_nmcli(&["radio", "wifi", mode_s], Duration::from_secs(5));
    if !ok {
        let msg = if !err.trim().is_empty() { err.trim().to_string() } else { "nmcli radio wifi failed".to_string() };
        return emit(json!({"ok": false, "before": before_gen, "after": null, "error": msg}), false);
    }
    let after_state = probe_network_state();
    if !after_state.available {
        return emit(json!({"ok": false, "before": before_gen, "after": null, "error": after_state.error.unwrap_or_else(|| "NetworkManager unavailable during readback.".into())}), false);
    }
    let after_gen = after_state.general;
    if after_gen.wifi_enabled != enabled {
        return emit(json!({"ok": false, "before": before_gen, "after": after_gen, "error": format!("Wi-Fi readback mismatch: expected {enabled}, got {}.", after_gen.wifi_enabled)}), false);
    }
    emit(json!({"ok": true, "before": before_gen, "after": after_gen, "error": null}), true)
}

fn op_rescan() -> i32 {
    let before_state = probe_network_state();
    if !before_state.available {
        return emit(json!({"ok": false, "before": null, "after": null, "error": before_state.error.unwrap_or_else(|| "NetworkManager unavailable.".into())}), false);
    }
    if !before_state.has_wifi_device {
        return emit(json!({"ok": false, "before": before_state, "after": null, "error": "No Wi-Fi device present."}), false);
    }
    if !before_state.general.wifi_enabled {
        return emit(json!({"ok": false, "before": before_state, "after": null, "error": "Wi-Fi is disabled."}), false);
    }
    let (ok, _, err) = run_nmcli(&["device", "wifi", "rescan"], Duration::from_secs(10));
    if !ok {
        let msg = if !err.trim().is_empty() { err.trim().to_string() } else { "nmcli device wifi rescan failed".to_string() };
        return emit(json!({"ok": false, "before": before_state, "after": null, "error": msg}), false);
    }
    let after_state = probe_network_state();
    if !after_state.available {
        return emit(json!({"ok": false, "before": before_state, "after": null, "error": after_state.error.unwrap_or_else(|| "NetworkManager unavailable after rescan.".into())}), false);
    }
    emit(
        json!({
            "ok": true,
            "before": {"wifi_count": before_state.wifi_networks.len()},
            "after": {"wifi_count": after_state.wifi_networks.len(), "wifi_networks": after_state.wifi_networks},
            "error": null,
        }),
        true,
    )
}

fn op_connect(uuid_raw: &str) -> i32 {
    let norm_uuid = match validate_uuid(uuid_raw) {
        Ok(u) => u,
        Err(e) => return emit(json!({"ok": false, "before": null, "after": null, "error": e}), false),
    };
    let before_state = probe_network_state();
    if !before_state.available {
        return emit(json!({"ok": false, "before": null, "after": null, "error": before_state.error.unwrap_or_else(|| "NetworkManager unavailable.".into())}), false);
    }
    let Some(before_conn) = find_connection(&before_state, &norm_uuid).cloned() else {
        return emit(json!({"ok": false, "before": null, "after": null, "error": format!("Unknown connection UUID: {norm_uuid}")}), false);
    };

    let (ok, _, err) = run_nmcli(&["connection", "up", "uuid", &norm_uuid], Duration::from_secs(15));
    if !ok {
        let msg = if !err.trim().is_empty() { err.trim().to_string() } else { "nmcli connection up failed".to_string() };
        return emit(json!({"ok": false, "before": before_conn, "after": null, "error": msg}), false);
    }

    let deadline = Instant::now() + Duration::from_secs(15);
    let mut after_conn = None;
    loop {
        let st = probe_network_state();
        if st.available {
            after_conn = find_connection(&st, &norm_uuid).cloned();
            if after_conn.as_ref().map(|c| c.active) == Some(true) {
                return emit(json!({"ok": true, "before": before_conn, "after": after_conn, "error": null}), true);
            }
        }
        if Instant::now() >= deadline {
            break;
        }
        std::thread::sleep(Duration::from_millis(500));
    }

    emit(
        json!({
            "ok": false,
            "before": before_conn,
            "after": after_conn,
            "timed_out": true,
            "error": format!("Timed out waiting for connection {norm_uuid} to become active."),
        }),
        false,
    )
}

fn op_disconnect(args: &[String]) -> i32 {
    let Some(dev_raw) = args.first() else {
        return emit(json!({"ok": false, "before": null, "after": null, "error": "Missing device name"}), false);
    };
    let confirm = args.iter().any(|a| a == "--confirm");
    let dev_name = match validate_iface_name(dev_raw) {
        Ok(d) => d,
        Err(e) => return emit(json!({"ok": false, "before": null, "after": null, "error": e}), false),
    };
    if dev_name.starts_with('-') {
        return emit(json!({"ok": false, "before": null, "after": null, "error": format!("Invalid device name: '{dev_name}'")}), false);
    }

    let before_state = probe_network_state();
    if !before_state.available {
        return emit(json!({"ok": false, "before": null, "after": null, "error": before_state.error.unwrap_or_else(|| "NetworkManager unavailable.".into())}), false);
    }
    let Some(before_dev) = find_device(&before_state, &dev_name).cloned() else {
        return emit(json!({"ok": false, "before": null, "after": null, "error": format!("Unknown network device: {dev_name}")}), false);
    };
    if before_dev.would_cut_current_session && !confirm {
        return emit(json!({
            "ok": false,
            "before": before_dev,
            "after": null,
            "requires_confirm": true,
            "error": format!("Disconnecting {dev_name} would cut your current active session; confirmation required."),
        }), false);
    }

    let (ok, _, err) = run_nmcli(&["device", "disconnect", &dev_name], Duration::from_secs(10));
    if !ok {
        let msg = if !err.trim().is_empty() { err.trim().to_string() } else { "nmcli device disconnect failed".to_string() };
        return emit(json!({"ok": false, "before": before_dev, "after": null, "error": msg}), false);
    }

    let after_state = probe_network_state();
    if !after_state.available {
        return emit(json!({"ok": false, "before": before_dev, "after": null, "error": after_state.error.unwrap_or_else(|| "NetworkManager unavailable during readback.".into())}), false);
    }
    let after_dev = find_device(&after_state, &dev_name).cloned();
    if after_dev.as_ref().map(|d| d.is_active) == Some(true) {
        return emit(json!({"ok": false, "before": before_dev, "after": after_dev, "error": format!("Disconnect readback mismatch for {dev_name}: still connected.")}), false);
    }
    emit(json!({"ok": true, "before": before_dev, "after": after_dev, "error": null}), true)
}

fn op_forget(args: &[String]) -> i32 {
    let Some(uuid_raw) = args.first() else {
        return emit(json!({"ok": false, "before": null, "after": null, "error": "Missing UUID"}), false);
    };
    let confirm = args.iter().any(|a| a == "--confirm");
    let norm_uuid = match validate_uuid(uuid_raw) {
        Ok(u) => u,
        Err(e) => return emit(json!({"ok": false, "before": null, "after": null, "error": e}), false),
    };

    let before_state = probe_network_state();
    if !before_state.available {
        return emit(json!({"ok": false, "before": null, "after": null, "error": before_state.error.unwrap_or_else(|| "NetworkManager unavailable.".into())}), false);
    }
    let Some(before_conn) = find_connection(&before_state, &norm_uuid).cloned() else {
        return emit(json!({"ok": false, "before": null, "after": null, "error": format!("Unknown connection UUID: {norm_uuid}")}), false);
    };
    if before_conn.would_cut_current_session && !confirm {
        return emit(json!({
            "ok": false,
            "before": before_conn,
            "after": null,
            "requires_confirm": true,
            "error": format!("Forgetting {} would cut your current active session; confirmation required.", before_conn.name),
        }), false);
    }

    let (ok, _, err) = run_nmcli(&["connection", "delete", "uuid", &norm_uuid], Duration::from_secs(10));
    if !ok {
        let msg = if !err.trim().is_empty() { err.trim().to_string() } else { "nmcli connection delete failed".to_string() };
        return emit(json!({"ok": false, "before": before_conn, "after": null, "error": msg}), false);
    }

    let after_state = probe_network_state();
    if !after_state.available {
        return emit(json!({"ok": false, "before": before_conn, "after": null, "error": after_state.error.unwrap_or_else(|| "NetworkManager unavailable during readback.".into())}), false);
    }
    if let Some(after_conn) = find_connection(&after_state, &norm_uuid) {
        return emit(json!({"ok": false, "before": before_conn, "after": after_conn, "error": format!("Delete readback mismatch: {norm_uuid} still present.")}), false);
    }
    emit(json!({"ok": true, "before": before_conn, "after": null, "error": null}), true)
}

struct TempDirGuard(PathBuf);
impl Drop for TempDirGuard {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

pub(crate) fn sanitize_error_pub(msg: &str, secret: &str) -> String {
    sanitize_error(msg, secret)
}

fn sanitize_error(msg: &str, secret: &str) -> String {
    if secret.is_empty() {
        msg.to_string()
    } else {
        msg.replace(secret, "***")
    }
}

fn op_join(args: &[String]) -> i32 {
    let mut security = String::new();
    let mut ssid_opt: Option<String> = None;
    let mut i = 0;
    let mut after_sep = false;
    while i < args.len() {
        let a = &args[i];
        if !after_sep && a == "--" {
            after_sep = true;
            i += 1;
        } else if !after_sep && a == "--security" && i + 1 < args.len() {
            security = args[i + 1].clone();
            i += 2;
        } else if ssid_opt.is_none() {
            ssid_opt = Some(a.clone());
            i += 1;
        } else {
            i += 1;
        }
    }

    let password = read_stdin_line_trimmed();
    let Some(ssid) = ssid_opt.filter(|s| !s.is_empty()) else {
        return emit(json!({"ok": false, "before": null, "after": null, "error": "SSID must be a non-empty string."}), false);
    };
    if ssid.starts_with('-') || ssid.contains(['\n', '\r', '\0']) {
        return emit(json!({"ok": false, "before": null, "after": null, "error": "SSID contains invalid characters."}), false);
    }
    if password.contains(['\n', '\r', '\0']) {
        return emit(json!({"ok": false, "before": null, "after": null, "error": "Password contains invalid control characters."}), false);
    }

    let before_state = probe_network_state();
    if !before_state.available {
        return emit(json!({"ok": false, "before": null, "after": null, "error": before_state.error.unwrap_or_else(|| "NetworkManager unavailable.".into())}), false);
    }
    if !before_state.has_wifi_device {
        return emit(json!({"ok": false, "before": null, "after": null, "error": "No Wi-Fi device present."}), false);
    }
    if !before_state.general.wifi_enabled {
        return emit(json!({"ok": false, "before": null, "after": null, "error": "Wi-Fi is disabled."}), false);
    }

    let known_ssids: HashSet<&str> = before_state
        .wifi_networks
        .iter()
        .filter(|w| !w.ssid.is_empty())
        .map(|w| w.ssid.as_str())
        .collect();
    if !known_ssids.is_empty() && !known_ssids.contains(ssid.as_str()) {
        return emit(json!({"ok": false, "before": null, "after": null, "error": format!("Unknown SSID: {ssid}")}), false);
    }
    let before_wifi = before_state.wifi_networks.iter().find(|w| w.ssid == ssid).cloned();

    let mut argv = vec!["device".to_string(), "wifi".to_string(), "connect".to_string(), ssid.clone()];
    let mut _guard: Option<TempDirGuard> = None;
    if !password.is_empty() {
        let nanos = SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_nanos()).unwrap_or(0);
        let tmp_dir = std::env::temp_dir().join(format!("qs_nm_{}_{}", std::process::id(), nanos));
        if let Err(err) = fs::create_dir_all(&tmp_dir) {
            return emit(json!({"ok": false, "before": before_wifi, "after": null, "error": format!("Failed creating temp dir: {err}")}), false);
        }
        let _ = fs::set_permissions(&tmp_dir, fs::Permissions::from_mode(0o700));
        let guard = TempDirGuard(tmp_dir.clone());
        let pw_path = tmp_dir.join("passwd");
        let key_name = if security.to_lowercase().contains("wep") {
            "802-11-wireless-security.wep-key0"
        } else {
            "802-11-wireless-security.psk"
        };
        match fs::OpenOptions::new().write(true).create(true).truncate(true).mode(0o600).open(&pw_path) {
            Ok(mut f) => {
                if let Err(err) = f.write_all(format!("{key_name}:{password}\n").as_bytes()) {
                    return emit(json!({"ok": false, "before": before_wifi, "after": null, "error": format!("Failed writing passwd-file: {err}")}), false);
                }
            }
            Err(err) => {
                return emit(json!({"ok": false, "before": before_wifi, "after": null, "error": format!("Failed opening passwd-file: {err}")}), false);
            }
        }
        argv.push("passwd-file".to_string());
        argv.push(pw_path.to_string_lossy().to_string());
        _guard = Some(guard);
    }

    let refs: Vec<&str> = argv.iter().map(|s| s.as_str()).collect();
    let (ok, out, err) = run_nmcli(&refs, Duration::from_secs(15));
    drop(_guard);

    if !ok {
        let raw_msg = if !err.trim().is_empty() {
            err.trim().to_string()
        } else if !out.trim().is_empty() {
            out.trim().to_string()
        } else {
            "Wi-Fi connect failed".to_string()
        };
        return emit(json!({"ok": false, "before": before_wifi, "after": null, "error": sanitize_error(&raw_msg, &password)}), false);
    }

    let deadline = Instant::now() + Duration::from_secs(15);
    let mut after_wifi = None;
    loop {
        let st = probe_network_state();
        if st.available {
            after_wifi = st.wifi_networks.iter().find(|w| w.ssid == ssid).cloned();
            if after_wifi.as_ref().map(|w| w.in_use) == Some(true)
                || st.connections.iter().any(|c| c.name == ssid && c.active)
            {
                return emit(json!({"ok": true, "before": before_wifi, "after": after_wifi, "error": null}), true);
            }
        }
        if Instant::now() >= deadline {
            break;
        }
        std::thread::sleep(Duration::from_millis(500));
    }

    emit(
        json!({
            "ok": false,
            "before": before_wifi,
            "after": after_wifi,
            "timed_out": true,
            "error": format!("Timed out waiting for Wi-Fi connection to {ssid}."),
        }),
        false,
    )
}

fn op_autoconnect(uuid_raw: &str, mode_raw: &str) -> i32 {
    let norm_uuid = match validate_uuid(uuid_raw) {
        Ok(u) => u,
        Err(e) => return emit(json!({"ok": false, "before": null, "after": null, "error": e}), false),
    };
    let target = match mode_raw.trim().to_lowercase().as_str() {
        "on" | "yes" | "1" | "true" => "yes",
        "off" | "no" | "0" | "false" => "no",
        other => return emit(json!({"ok": false, "before": null, "after": null, "error": format!("Invalid autoconnect mode: {other}")}), false),
    };
    let Some(before) = read_connection_fields(&norm_uuid, "connection.uuid,connection.autoconnect", Duration::from_secs(5)) else {
        return emit(json!({"ok": false, "before": null, "after": null, "error": format!("Unknown connection UUID: {norm_uuid}")}), false);
    };
    let (ok, _, err) = run_nmcli(&["connection", "modify", "uuid", &norm_uuid, "connection.autoconnect", target], Duration::from_secs(5));
    if !ok {
        let msg = if !err.trim().is_empty() { err.trim().to_string() } else { "nmcli connection modify failed".to_string() };
        return emit(json!({"ok": false, "before": before, "after": null, "error": msg}), false);
    }
    let Some(after) = read_connection_fields(&norm_uuid, "connection.uuid,connection.autoconnect", Duration::from_secs(5)) else {
        return emit(json!({"ok": false, "before": before, "after": null, "error": format!("Connection {norm_uuid} vanished during readback.")}), false);
    };
    if after.get("connection.autoconnect").map(|s| s.trim().to_lowercase()).as_deref() != Some(target) {
        return emit(json!({"ok": false, "before": before, "after": after, "error": "Autoconnect readback mismatch."}), false);
    }
    emit(json!({"ok": true, "before": before, "after": after, "error": null}), true)
}

fn op_metered(uuid_raw: &str, value_raw: &str) -> i32 {
    let norm_uuid = match validate_uuid(uuid_raw) {
        Ok(u) => u,
        Err(e) => return emit(json!({"ok": false, "before": null, "after": null, "error": e}), false),
    };
    let val = value_raw.trim().to_lowercase();
    if !matches!(val.as_str(), "yes" | "no" | "unknown") {
        return emit(json!({"ok": false, "before": null, "after": null, "error": format!("Metered value must be yes, no, or unknown, got '{value_raw}'.")}), false);
    }
    let Some(before) = read_connection_fields(&norm_uuid, "connection.uuid,connection.metered", Duration::from_secs(5)) else {
        return emit(json!({"ok": false, "before": null, "after": null, "error": format!("Unknown connection UUID: {norm_uuid}")}), false);
    };
    let (ok, _, err) = run_nmcli(&["connection", "modify", "uuid", &norm_uuid, "connection.metered", &val], Duration::from_secs(5));
    if !ok {
        let msg = if !err.trim().is_empty() { err.trim().to_string() } else { "nmcli connection modify failed".to_string() };
        return emit(json!({"ok": false, "before": before, "after": null, "error": msg}), false);
    }
    let Some(after) = read_connection_fields(&norm_uuid, "connection.uuid,connection.metered", Duration::from_secs(5)) else {
        return emit(json!({"ok": false, "before": before, "after": null, "error": format!("Connection {norm_uuid} vanished during readback.")}), false);
    };
    if after.get("connection.metered").map(|s| s.trim().to_lowercase()).as_deref() != Some(val.as_str()) {
        return emit(json!({"ok": false, "before": before, "after": after, "error": "Metered readback mismatch."}), false);
    }
    emit(json!({"ok": true, "before": before, "after": after, "error": null}), true)
}

fn fetch_connection_profile(uuid: &str) -> Result<Value, String> {
    let (ok, out, err) = run_nmcli(
        &["-t", "-f", PROFILE_SHOW_FIELDS, "connection", "show", "uuid", uuid],
        Duration::from_secs(5),
    );
    if !ok {
        let msg = if !err.trim().is_empty() { err.trim().to_string() } else { format!("Connection {uuid} not found.") };
        return Err(msg);
    }
    let mut prof = parse_connection_profile(&out)?;
    if let Some(obj) = prof.as_object_mut() {
        if obj.get("uuid").and_then(|v| v.as_str()).unwrap_or("").is_empty() {
            obj.insert("uuid".to_string(), json!(uuid));
        }
    }
    Ok(prof)
}

fn op_profile(uuid_raw: &str) -> i32 {
    let norm_uuid = match validate_uuid(uuid_raw) {
        Ok(u) => u,
        Err(e) => return emit(json!({"ok": false, "profile": null, "error": e}), false),
    };
    match fetch_connection_profile(&norm_uuid) {
        Ok(prof) => emit(json!({"ok": true, "profile": prof, "error": null}), true),
        Err(e) => emit(json!({"ok": false, "profile": null, "error": e}), false),
    }
}

pub fn build_ip_modify_args(
    prefix: &str,
    cfg: &serde_json::Map<String, Value>,
    version: u8,
) -> Result<(Vec<String>, String), String> {
    let method = cfg
        .get("method")
        .and_then(|v| v.as_str())
        .unwrap_or("auto")
        .trim()
        .to_lowercase();
    let valid = if version == 4 {
        matches!(method.as_str(), "auto" | "manual" | "disabled" | "link-local" | "shared")
    } else {
        matches!(method.as_str(), "auto" | "dhcp" | "manual" | "ignore" | "disabled" | "link-local" | "shared")
    };
    if !valid {
        return Err(format!("Unsupported IPv{version} method: '{method}'."));
    }

    let mut args = Vec::new();
    if method == "manual" {
        let addrs = validate_cidr_list(cfg.get("addresses"), version)?;
        if addrs.is_empty() {
            let ex = if version == 4 { "192.168.1.50/24" } else { "fd00::10/64" };
            return Err(format!("Manual IPv{version} requires at least one address with prefix (e.g. {ex})."));
        }
        let gw = validate_gateway(cfg.get("gateway"), version)?;
        let dns = validate_dns_list(cfg.get("dns"), version)?;
        let search = validate_dns_search_list(cfg.get("dns_search"))?;
        let ignore_auto = cfg
            .get("ignore_auto_dns")
            .and_then(|v| v.as_bool())
            .unwrap_or(!dns.is_empty());
        args.extend([
            format!("{prefix}.method"), "manual".to_string(),
            format!("{prefix}.addresses"), addrs.join(","),
            format!("{prefix}.gateway"), gw,
            format!("{prefix}.dns"), dns.join(","),
            format!("{prefix}.dns-search"), search.join(","),
            format!("{prefix}.ignore-auto-dns"), if ignore_auto { "yes" } else { "no" }.to_string(),
        ]);
    } else if matches!(method.as_str(), "disabled" | "ignore" | "link-local") {
        args.extend([
            format!("{prefix}.gateway"), String::new(),
            format!("{prefix}.addresses"), String::new(),
            format!("{prefix}.dns"), String::new(),
            format!("{prefix}.dns-search"), String::new(),
            format!("{prefix}.ignore-auto-dns"), "no".to_string(),
            format!("{prefix}.method"), method.clone(),
        ]);
    } else {
        let dns = validate_dns_list(cfg.get("dns"), version)?;
        let search = validate_dns_search_list(cfg.get("dns_search"))?;
        let ignore_auto = cfg
            .get("ignore_auto_dns")
            .and_then(|v| v.as_bool())
            .unwrap_or(!dns.is_empty());
        args.extend([
            format!("{prefix}.gateway"), String::new(),
            format!("{prefix}.addresses"), String::new(),
            format!("{prefix}.method"), method.clone(),
            format!("{prefix}.dns"), dns.join(","),
            format!("{prefix}.dns-search"), search.join(","),
            format!("{prefix}.ignore-auto-dns"), if ignore_auto { "yes" } else { "no" }.to_string(),
        ]);
    }
    Ok((args, method))
}

fn op_update_profile(args: &[String]) -> i32 {
    let Some(uuid_raw) = args.first() else {
        return emit(json!({"ok": false, "before": null, "after": null, "error": "Missing UUID"}), false);
    };
    let apply_now = !args.iter().any(|a| a == "--no-apply");
    let raw_payload = read_stdin_line_trimmed();
    let settings_val: Value = match serde_json::from_str(&raw_payload) {
        Ok(Value::Object(m)) => Value::Object(m),
        _ => return emit(json!({"ok": false, "before": null, "after": null, "error": "Settings payload must be a JSON object."}), false),
    };
    let settings = settings_val.as_object().unwrap();

    let norm_uuid = match validate_uuid(uuid_raw) {
        Ok(u) => u,
        Err(e) => return emit(json!({"ok": false, "before": null, "after": null, "error": e}), false),
    };
    let before_prof = match fetch_connection_profile(&norm_uuid) {
        Ok(p) => p,
        Err(e) => return emit(json!({"ok": false, "before": null, "after": null, "error": e}), false),
    };

    let mut mod_args: Vec<String> = Vec::new();
    let mut expected_autoconnect: Option<bool> = None;
    let mut expected_metered: Option<String> = None;
    let mut expected_ip4_method: Option<String> = None;
    let mut expected_ip6_method: Option<String> = None;

    if let Some(v) = settings.get("name").filter(|x| !x.is_null()) {
        let new_name = v.as_str().unwrap_or("").trim();
        if new_name.is_empty() {
            return emit(json!({"ok": false, "before": before_prof, "after": null, "error": "Connection name cannot be empty."}), false);
        }
        mod_args.push("connection.id".to_string());
        mod_args.push(new_name.to_string());
    }

    if let Some(v) = settings.get("autoconnect").filter(|x| !x.is_null()) {
        let b = v.as_bool().unwrap_or(false);
        expected_autoconnect = Some(b);
        mod_args.push("connection.autoconnect".to_string());
        mod_args.push(if b { "yes" } else { "no" }.to_string());
    }

    if let Some(v) = settings.get("metered").filter(|x| !x.is_null()) {
        let mval = v.as_str().unwrap_or("").trim().to_lowercase();
        if !matches!(mval.as_str(), "yes" | "no" | "unknown") {
            return emit(json!({"ok": false, "before": before_prof, "after": null, "error": format!("Metered value must be yes, no, or unknown, got '{mval}'.")}), false);
        }
        expected_metered = Some(mval.clone());
        mod_args.push("connection.metered".to_string());
        mod_args.push(mval);
    }

    if let Some(v) = settings.get("mtu") {
        match validate_mtu(Some(v)) {
            Ok(mtu_val) => {
                let ctype = before_prof.get("type").and_then(|x| x.as_str()).unwrap_or("");
                if ctype == "802-3-ethernet" {
                    mod_args.push("802-3-ethernet.mtu".to_string());
                    mod_args.push(mtu_val);
                } else if ctype == "802-11-wireless" {
                    mod_args.push("802-11-wireless.mtu".to_string());
                    mod_args.push(mtu_val);
                }
            }
            Err(e) => return emit(json!({"ok": false, "before": before_prof, "after": null, "error": e}), false),
        }
    }

    if let Some(Value::Object(ip4)) = settings.get("ipv4") {
        match build_ip_modify_args("ipv4", ip4, 4) {
            Ok((a, m)) => {
                mod_args.extend(a);
                expected_ip4_method = Some(m);
            }
            Err(e) => return emit(json!({"ok": false, "before": before_prof, "after": null, "error": e}), false),
        }
    }

    if let Some(Value::Object(ip6)) = settings.get("ipv6") {
        match build_ip_modify_args("ipv6", ip6, 6) {
            Ok((a, m)) => {
                mod_args.extend(a);
                expected_ip6_method = Some(m);
            }
            Err(e) => return emit(json!({"ok": false, "before": before_prof, "after": null, "error": e}), false),
        }
    }

    if mod_args.is_empty() {
        return emit(json!({"ok": false, "before": before_prof, "after": null, "error": "No connection settings fields provided."}), false);
    }

    let mut full_argv = vec!["connection".to_string(), "modify".to_string(), "uuid".to_string(), norm_uuid.clone()];
    full_argv.extend(mod_args);
    let refs: Vec<&str> = full_argv.iter().map(|s| s.as_str()).collect();
    let (ok, _, err) = run_nmcli(&refs, Duration::from_secs(10));
    if !ok {
        let msg = if !err.trim().is_empty() { err.trim().to_string() } else { "nmcli connection modify failed".to_string() };
        return emit(json!({"ok": false, "before": before_prof, "after": null, "error": msg}), false);
    }

    let after_prof = match fetch_connection_profile(&norm_uuid) {
        Ok(p) => p,
        Err(e) => return emit(json!({"ok": false, "before": before_prof, "after": null, "error": e}), false),
    };

    if let Some(exp) = expected_autoconnect {
        if after_prof.get("autoconnect").and_then(|v| v.as_bool()) != Some(exp) {
            return emit(json!({"ok": false, "before": before_prof, "after": after_prof, "error": "Autoconnect readback mismatch."}), false);
        }
    }
    if let Some(ref exp) = expected_metered {
        if after_prof.get("metered").and_then(|v| v.as_str()) != Some(exp.as_str()) {
            return emit(json!({"ok": false, "before": before_prof, "after": after_prof, "error": "Metered readback mismatch."}), false);
        }
    }
    if let Some(ref exp) = expected_ip4_method {
        if after_prof.pointer("/ipv4/method").and_then(|v| v.as_str()) != Some(exp.as_str()) {
            return emit(json!({"ok": false, "before": before_prof, "after": after_prof, "error": "IPv4 method readback mismatch."}), false);
        }
    }
    if let Some(ref exp) = expected_ip6_method {
        if after_prof.pointer("/ipv6/method").and_then(|v| v.as_str()) != Some(exp.as_str()) {
            return emit(json!({"ok": false, "before": before_prof, "after": after_prof, "error": "IPv6 method readback mismatch."}), false);
        }
    }

    let mut reapplied = false;
    if apply_now {
        let st = probe_network_state();
        if st.available && find_connection(&st, &norm_uuid).map(|c| c.active) == Some(true) {
            let (ok_up, _, err_up) = run_nmcli(&["connection", "up", "uuid", &norm_uuid], Duration::from_secs(10));
            if !ok_up {
                let msg = if !err_up.trim().is_empty() { err_up.trim().to_string() } else { "connection up failed".to_string() };
                return emit(json!({"ok": false, "before": before_prof, "after": after_prof, "error": format!("Settings saved, but failed to re-apply live connection: {msg}")}), false);
            }
            reapplied = true;
        }
    }

    emit(json!({"ok": true, "before": before_prof, "after": after_prof, "reapplied": reapplied, "error": null}), true)
}

pub fn cmd_network(args: &[String]) -> i32 {
    let sub = args.first().map(|s| s.as_str()).unwrap_or("state");
    match sub {
        "state" => cmd_network_state(),
        "wifi" if args.len() >= 2 => op_wifi(&args[1]),
        "rescan" => op_rescan(),
        "connect" if args.len() >= 2 => op_connect(&args[1]),
        "disconnect" => op_disconnect(&args[1..]),
        "forget" => op_forget(&args[1..]),
        "join" => op_join(&args[1..]),
        "autoconnect" if args.len() >= 3 => op_autoconnect(&args[1], &args[2]),
        "metered" if args.len() >= 3 => op_metered(&args[1], &args[2]),
        "profile" if args.len() >= 2 => op_profile(&args[1]),
        "update-profile" => op_update_profile(&args[1..]),
        "airplane" if args.len() >= 2 => op_airplane(&args[1]),
        "hotspot" => op_hotspot(&args[1..]),
        "vpn" => op_vpn(&args[1..]),
        _ => {
            eprintln!("Usage: hyprdeck-qs-helper network <state|wifi|rescan|connect|disconnect|forget|join|autoconnect|metered|profile|update-profile|airplane|hotspot|vpn> ...");
            2
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn validates_uuid_iface_mtu_and_ips() {
        assert_eq!(
            validate_uuid("550E8400-E29B-41D4-A716-446655440000").unwrap(),
            "550e8400-e29b-41d4-a716-446655440000"
        );
        assert!(validate_uuid("not-a-uuid").is_err());

        assert_eq!(validate_iface_name("wlan0").unwrap(), "wlan0");
        assert!(validate_iface_name("bad iface").is_err());

        assert_eq!(validate_mtu(Some(&json!("0"))).unwrap(), "auto");
        assert_eq!(validate_mtu(Some(&json!(1500))).unwrap(), "1500");
        assert!(validate_mtu(Some(&json!(100))).is_err());

        assert_eq!(
            validate_cidr_list(Some(&json!("192.168.1.10/255.255.255.0")), 4).unwrap(),
            vec!["192.168.1.10/24"]
        );
        assert!(validate_cidr_list(Some(&json!("192.168.1.10")), 4).is_err());
        assert_eq!(
            validate_dns_list(Some(&json!("1.1.1.1, 8.8.8.8")), 4).unwrap(),
            vec!["1.1.1.1", "8.8.8.8"]
        );
        assert!(validate_dns_list(Some(&json!("::1")), 4).is_err());
        assert_eq!(validate_gateway(Some(&json!("192.168.1.1")), 4).unwrap(), "192.168.1.1");
        assert_eq!(
            validate_dns_search_list(Some(&json!("home.arpa, corp.local"))).unwrap(),
            vec!["home.arpa", "corp.local"]
        );
    }

    #[test]
    fn parses_connection_profile_and_builds_modify_args() {
        let raw = "\
connection.id:Home WiFi
connection.uuid:550E8400-E29B-41D4-A716-446655440000
connection.type:802-11-wireless
connection.autoconnect:yes
connection.metered:no
802-11-wireless.mtu:1420
ipv4.method:manual
ipv4.addresses:192.168.1.50/24
ipv4.gateway:192.168.1.1
ipv4.dns:1.1.1.1,8.8.8.8
ipv4.ignore-auto-dns:yes
ipv6.method:auto
";
        let prof = parse_connection_profile(raw).unwrap();
        assert_eq!(prof["name"], "Home WiFi");
        assert_eq!(prof["mtu"], "1420");
        assert_eq!(prof["metered"], "no");
        assert_eq!(prof["ipv4"]["method"], "manual");
        assert_eq!(prof["ipv4"]["dns"][0], "1.1.1.1");

        let cfg = json!({
            "method": "manual",
            "addresses": ["192.168.1.50/24"],
            "gateway": "192.168.1.1",
            "dns": ["1.1.1.1"],
            "dns_search": ["lan"],
            "ignore_auto_dns": true
        });
        let (args, method) = build_ip_modify_args("ipv4", cfg.as_object().unwrap(), 4).unwrap();
        assert_eq!(method, "manual");
        assert!(args.contains(&"ipv4.addresses".to_string()));
        assert!(args.contains(&"192.168.1.50/24".to_string()));
    }
}
