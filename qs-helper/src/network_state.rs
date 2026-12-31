use crate::network_extras::{
    probe_airplane_mode, probe_bluetooth_powered, probe_hotspot_ap_supported, probe_hotspot_state,
    probe_vpn_state, AirplaneModeState, HotspotState, VpnState,
};
use crate::util::run_cmd_timeout;
use serde::Serialize;
use std::collections::{BTreeMap, HashMap, HashSet};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::thread;
use std::time::Duration;

pub(crate) fn run_nmcli(args: &[&str], timeout: Duration) -> (bool, String, String) {
    run_cmd_timeout("nmcli", args, &[("LC_ALL", "C")], timeout)
}

pub(crate) fn split_nmcli_terse_line(line: &str) -> Vec<String> {
    let mut fields = Vec::new();
    let mut buf = String::new();
    let mut escaped = false;
    for ch in line.chars() {
        if escaped {
            buf.push(ch);
            escaped = false;
        } else if ch == '\\' {
            escaped = true;
        } else if ch == ':' {
            fields.push(std::mem::take(&mut buf));
        } else {
            buf.push(ch);
        }
    }
    if escaped {
        buf.push('\\');
    }
    fields.push(buf);
    fields
}

#[derive(Serialize, Clone)]
pub(crate) struct GeneralStatus {
    pub state: String,
    pub connectivity: String,
    pub wifi_hw_enabled: bool,
    pub wifi_enabled: bool,
    pub wwan_present: bool,
    pub wwan_enabled: bool,
    pub networking_enabled: bool,
}

#[derive(Serialize, Clone)]
pub(crate) struct NetDevice {
    pub name: String,
    #[serde(rename = "type")]
    pub dev_type: String,
    pub state: String,
    pub active_connection: String,
    pub active_uuid: String,
    pub ip4_address: String,
    pub ip4_gateway: String,
    pub ip4_dns: Vec<String>,
    pub mac: String,
    pub is_active: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub mtu: Option<i64>,
    pub would_cut_current_session: bool,
}

#[derive(Serialize, Clone)]
pub(crate) struct NetConnection {
    pub uuid: String,
    pub name: String,
    #[serde(rename = "type")]
    pub conn_type: String,
    pub autoconnect: bool,
    pub metered: String,
    pub device: String,
    pub active: bool,
    pub is_active: bool,
    pub would_cut_current_session: bool,
    pub ssid: String,
    pub has_security: Option<bool>,
    pub is_hotspot: bool,
    pub duplicate_ssid: bool,
    pub stale_without_security: bool,
}

#[derive(Serialize, Clone)]
pub(crate) struct WifiNetwork {
    pub ssid: String,
    pub hidden: bool,
    pub signal: i64,
    pub security: String,
    pub in_use: bool,
    pub known: bool,
}

#[derive(Serialize, Clone)]
pub(crate) struct NetSafety {
    pub active_connection_count: usize,
    pub wifi_off_would_cut_session: bool,
}

#[derive(Serialize, Clone)]
pub(crate) struct ProfileWarning {
    pub id: String,
    pub severity: String,
    pub ssid: String,
    pub uuids: Vec<String>,
    pub message: String,
}

#[derive(Serialize, Clone)]
pub(crate) struct NetworkState {
    pub available: bool,
    pub general: GeneralStatus,
    pub has_wifi_device: bool,
    pub devices: Vec<NetDevice>,
    pub debug_devices: Vec<NetDevice>,
    pub connections: Vec<NetConnection>,
    pub wifi_networks: Vec<WifiNetwork>,
    pub safety: NetSafety,
    pub warnings: Vec<ProfileWarning>,
    pub airplane_mode: AirplaneModeState,
    pub hotspot: HotspotState,
    pub vpn: VpnState,
    pub error: Option<String>,
}

fn unavailable(err: String) -> NetworkState {
    NetworkState {
        available: false,
        general: GeneralStatus {
            state: "unknown".into(),
            connectivity: "none".into(),
            wifi_hw_enabled: false,
            wifi_enabled: false,
            wwan_present: false,
            wwan_enabled: false,
            networking_enabled: false,
        },
        has_wifi_device: false,
        devices: vec![],
        debug_devices: vec![],
        connections: vec![],
        wifi_networks: vec![],
        safety: NetSafety {
            active_connection_count: 0,
            wifi_off_would_cut_session: false,
        },
        warnings: vec![],
        airplane_mode: AirplaneModeState::default(),
        hotspot: HotspotState::default(),
        vpn: VpnState::default(),
        error: Some(err),
    }
}

fn is_hidden_type(t: &str) -> bool {
    t == "loopback" || t == "wifi-p2p"
}

type DeviceShowDetails = (String, String, Vec<String>, String, Option<i64>);

fn parse_device_show(raw: &str) -> HashMap<String, DeviceShowDetails> {
    let mut details = HashMap::new();
    let mut cur: HashMap<String, String> = HashMap::new();
    let mut dns: Vec<String> = Vec::new();

    let flush = |cur: &mut HashMap<String, String>,
                 dns: &mut Vec<String>,
                 details: &mut HashMap<String, DeviceShowDetails>| {
        if let Some(dev_name) = cur.get("GENERAL.DEVICE").map(|s| s.trim().to_string()).filter(|s| !s.is_empty()) {
            let ip4_addr = cur
                .get("IP4.ADDRESS[1]")
                .or_else(|| cur.get("IP4.ADDRESS"))
                .cloned()
                .unwrap_or_default();
            let ip4_gw = cur.get("IP4.GATEWAY").cloned().unwrap_or_default();
            let mac = cur.get("GENERAL.HWADDR").cloned().unwrap_or_default();
            let mtu = cur.get("GENERAL.MTU").and_then(|s| s.trim().parse::<i64>().ok());
            details.insert(dev_name, (ip4_addr, ip4_gw, std::mem::take(dns), mac, mtu));
        }
        cur.clear();
        dns.clear();
    };

    for line in raw.lines() {
        if line.trim().is_empty() {
            flush(&mut cur, &mut dns, &mut details);
            continue;
        }
        let parts = split_nmcli_terse_line(line);
        if parts.len() < 2 {
            continue;
        }
        let key = parts[0].trim().to_string();
        let val = if parts.len() > 2 {
            parts[1..].join(":").trim().to_string()
        } else {
            parts[1].trim().to_string()
        };
        if key.starts_with("IP4.DNS") {
            if !val.is_empty() {
                dns.push(val);
            }
        } else {
            cur.insert(key, val);
        }
    }
    flush(&mut cur, &mut dns, &mut details);
    details
}

pub(crate) fn probe_network_state() -> NetworkState {
    let t = Duration::from_secs(5);
    let (gen_r, dev_r, show_r, conn_r, wifi_r, bt_powered) = thread::scope(|s| {
        let t1 = s.spawn(|| {
            run_nmcli(
                &[
                    "-t",
                    "-f",
                    "STATE,CONNECTIVITY,WIFI-HW,WIFI,WWAN-HW,WWAN,NETWORKING",
                    "general",
                    "status",
                ],
                t,
            )
        });
        let t2 = s.spawn(|| {
            run_nmcli(&["-t", "-f", "DEVICE,TYPE,STATE,CONNECTION,CON-UUID", "device"], t)
        });
        let t3 = s.spawn(|| {
            run_nmcli(
                &[
                    "-t",
                    "-f",
                    "GENERAL.DEVICE,GENERAL.TYPE,GENERAL.STATE,GENERAL.HWADDR,GENERAL.MTU,GENERAL.CONNECTION,GENERAL.CON-UUID,IP4.ADDRESS,IP4.GATEWAY,IP4.DNS",
                    "device",
                    "show",
                ],
                t,
            )
        });
        let t4 = s.spawn(|| {
            run_nmcli(
                &[
                    "-t",
                    "-f",
                    "UUID,NAME,TYPE,AUTOCONNECT,DEVICE,ACTIVE",
                    "connection",
                    "show",
                ],
                t,
            )
        });
        let t5 = s.spawn(|| {
            run_nmcli(
                &[
                    "-t",
                    "-f",
                    "SSID,SIGNAL,SECURITY,IN-USE",
                    "device",
                    "wifi",
                    "list",
                    "--rescan",
                    "no",
                ],
                t,
            )
        });
        let t6 = s.spawn(probe_bluetooth_powered);
        (
            t1.join().unwrap(),
            t2.join().unwrap(),
            t3.join().unwrap(),
            t4.join().unwrap(),
            t5.join().unwrap(),
            t6.join().unwrap(),
        )
    });

    if !gen_r.0 {
        return unavailable(
            if !gen_r.2.trim().is_empty() { gen_r.2.trim().to_string() } else { "nmcli general status failed".into() },
        );
    }
    let Some(first_gen) = gen_r.1.lines().find(|l| !l.trim().is_empty()) else {
        return unavailable("Empty output from nmcli general status.".into());
    };
    let gparts = split_nmcli_terse_line(first_gen);
    if gparts.len() < 7 {
        return unavailable("Malformed nmcli general status line.".into());
    }
    let general = GeneralStatus {
        state: gparts[0].clone(),
        connectivity: gparts[1].clone(),
        wifi_hw_enabled: gparts[2] == "enabled",
        wifi_enabled: gparts[3] == "enabled",
        wwan_present: gparts[4] != "missing",
        wwan_enabled: gparts[5] == "enabled",
        networking_enabled: gparts[6] == "enabled",
    };

    if !dev_r.0 {
        return unavailable(
            if !dev_r.2.trim().is_empty() { dev_r.2.trim().to_string() } else { "nmcli device failed".into() },
        );
    }

    let mut all_devices: Vec<NetDevice> = Vec::new();
    for line in dev_r.1.lines() {
        if line.trim().is_empty() {
            continue;
        }
        let parts = split_nmcli_terse_line(line);
        if parts.len() < 5 {
            continue;
        }
        let is_active = parts[2].starts_with("connected");
        all_devices.push(NetDevice {
            name: parts[0].clone(),
            dev_type: parts[1].clone(),
            state: parts[2].clone(),
            active_connection: parts[3].clone(),
            active_uuid: parts[4].to_lowercase(),
            ip4_address: String::new(),
            ip4_gateway: String::new(),
            ip4_dns: vec![],
            mac: String::new(),
            is_active,
            mtu: None,
            would_cut_current_session: false,
        });
    }

    if show_r.0 && !show_r.1.trim().is_empty() {
        let details = parse_device_show(&show_r.1);
        for d in &mut all_devices {
            if let Some((ip4, gw, dns, mac, mtu)) = details.get(&d.name) {
                d.ip4_address = ip4.clone();
                d.ip4_gateway = gw.clone();
                d.ip4_dns = dns.clone();
                d.mac = mac.clone();
                d.mtu = *mtu;
            }
        }
    }

    if !conn_r.0 {
        return unavailable(
            if !conn_r.2.trim().is_empty() { conn_r.2.trim().to_string() } else { "nmcli connection show failed".into() },
        );
    }

    let mut connections: Vec<NetConnection> = Vec::new();
    for line in conn_r.1.lines() {
        if line.trim().is_empty() {
            continue;
        }
        let parts = split_nmcli_terse_line(line);
        if parts.len() < 6 {
            continue;
        }
        let active = parts[5].trim().eq_ignore_ascii_case("yes");
        connections.push(NetConnection {
            uuid: parts[0].trim().to_lowercase(),
            name: parts[1].clone(),
            conn_type: parts[2].clone(),
            autoconnect: parts[3].trim().eq_ignore_ascii_case("yes"),
            metered: "unknown".to_string(),
            device: parts[4].clone(),
            active,
            is_active: active,
            would_cut_current_session: false,
            ssid: String::new(),
            has_security: None,
            is_hotspot: false,
            duplicate_ssid: false,
            stale_without_security: false,
        });
    }

    // Enrich Wi-Fi profiles using a bounded worker pool
    let wifi_indices: Vec<usize> = connections
        .iter()
        .enumerate()
        .filter(|(_, c)| c.conn_type == "802-11-wireless")
        .map(|(i, _)| i)
        .collect();
    if !wifi_indices.is_empty() {
        let uuids: Vec<(usize, String)> = wifi_indices
            .iter()
            .map(|&i| (i, connections[i].uuid.clone()))
            .collect();
        let next_idx = AtomicUsize::new(0);
        let workers = uuids.len().clamp(1, 6);
        let enriched: Vec<(usize, String, Option<bool>, bool)> = thread::scope(|s| {
            let mut handles = Vec::with_capacity(workers);
            for _ in 0..workers {
                handles.push(s.spawn(|| {
                    let mut local = Vec::new();
                    loop {
                        let k = next_idx.fetch_add(1, Ordering::Relaxed);
                        if k >= uuids.len() {
                            break;
                        }
                        let (idx, ref u) = uuids[k];
                        let (ok, out, _) = run_nmcli(
                            &[
                                "-t",
                                "-f",
                                "connection.uuid,802-11-wireless.ssid,802-11-wireless.mode,802-11-wireless-security.key-mgmt",
                                "connection",
                                "show",
                                "uuid",
                                u,
                            ],
                            t,
                        );
                        if !ok {
                            local.push((idx, String::new(), None, false));
                            continue;
                        }
                        let mut ssid = String::new();
                        let mut mode = String::new();
                        let mut key_mgmt = String::new();
                        for ln in out.lines() {
                            let p = split_nmcli_terse_line(ln);
                            if p.len() >= 2 {
                                let key = p[0].trim();
                                let v = if p.len() > 2 { p[1..].join(":") } else { p[1].clone() };
                                if key == "802-11-wireless.ssid" {
                                    ssid = v;
                                } else if key == "802-11-wireless.mode" {
                                    mode = v;
                                } else if key == "802-11-wireless-security.key-mgmt" {
                                    key_mgmt = v;
                                }
                            }
                        }
                        local.push((idx, ssid, Some(!key_mgmt.trim().is_empty()), mode.trim() == "ap"));
                    }
                    local
                }));
            }
            let mut all = Vec::with_capacity(uuids.len());
            for h in handles {
                if let Ok(items) = h.join() {
                    all.extend(items);
                }
            }
            all
        });
        for (idx, ssid, has_sec, is_ap) in enriched {
            connections[idx].ssid = ssid;
            connections[idx].has_security = has_sec;
            connections[idx].is_hotspot = is_ap;
        }
    }

    let warnings = compute_profile_warnings(&mut connections);
    let safety = compute_network_safety(&mut all_devices, &mut connections, &general);

    let mut main_devices = Vec::new();
    let mut debug_devices = Vec::new();
    for d in all_devices {
        if is_hidden_type(&d.dev_type) || d.name == "lo" || d.name.starts_with("p2p-dev-") {
            debug_devices.push(d);
        } else {
            main_devices.push(d);
        }
    }

    let has_wifi_device = main_devices.iter().any(|d| d.dev_type == "wifi");
    let mut wifi_networks = Vec::new();
    if has_wifi_device && general.wifi_enabled && general.wifi_hw_enabled && wifi_r.0 {
        let mut known_names: HashSet<String> = HashSet::new();
        for c in &connections {
            if c.conn_type == "802-11-wireless" {
                known_names.insert(c.name.clone());
                if !c.ssid.is_empty() {
                    known_names.insert(c.ssid.clone());
                }
            }
        }
        let mut by_ssid: HashMap<String, WifiNetwork> = HashMap::new();
        let mut hidden_count = 0usize;
        for line in wifi_r.1.lines() {
            if line.trim().is_empty() {
                continue;
            }
            let parts = split_nmcli_terse_line(line);
            if parts.len() < 4 {
                continue;
            }
            let signal = parts[1].trim().parse::<i64>().unwrap_or(0).clamp(0, 100);
            let in_use = parts[3].trim() == "*";
            let is_hidden = parts[0].is_empty() || parts[0] == "--";
            let (key, ssid) = if is_hidden {
                hidden_count += 1;
                (format!("__hidden_{hidden_count}"), String::new())
            } else {
                (parts[0].clone(), parts[0].clone())
            };
            let security = parts[2].trim().to_string();
            let known = !is_hidden && known_names.contains(&ssid);
            match by_ssid.get_mut(&key) {
                None => {
                    by_ssid.insert(
                        key,
                        WifiNetwork {
                            ssid,
                            hidden: is_hidden,
                            signal,
                            security,
                            in_use,
                            known,
                        },
                    );
                }
                Some(existing) => {
                    if signal > existing.signal {
                        existing.signal = signal;
                        existing.security = security;
                    }
                    if in_use {
                        existing.in_use = true;
                    }
                }
            }
        }
        wifi_networks = by_ssid.into_values().collect();
        wifi_networks.sort_by(|a, b| {
            b.in_use
                .cmp(&a.in_use)
                .then_with(|| b.signal.cmp(&a.signal))
                .then_with(|| a.ssid.cmp(&b.ssid))
        });
    }

    let wifi_dev_name = main_devices
        .iter()
        .find(|d| d.dev_type == "wifi")
        .map(|d| d.name.clone())
        .unwrap_or_default();
    let (ap_supported, vpn) = thread::scope(|s| {
        let t_ap = s.spawn(|| probe_hotspot_ap_supported(&wifi_dev_name));
        let t_vpn = s.spawn(|| probe_vpn_state(&connections, &main_devices));
        (t_ap.join().unwrap_or(false), t_vpn.join().unwrap_or_default())
    });
    let airplane_mode = probe_airplane_mode(general.wifi_enabled, bt_powered);
    let hotspot = probe_hotspot_state(&main_devices, &connections, ap_supported);

    NetworkState {
        available: true,
        general,
        has_wifi_device,
        devices: main_devices,
        debug_devices,
        connections,
        wifi_networks,
        safety,
        warnings,
        airplane_mode,
        hotspot,
        vpn,
        error: None,
    }
}

fn compute_profile_warnings(connections: &mut [NetConnection]) -> Vec<ProfileWarning> {
    let mut groups: BTreeMap<String, Vec<usize>> = BTreeMap::new();
    for (i, c) in connections.iter().enumerate() {
        if c.conn_type == "802-11-wireless" && !c.ssid.is_empty() {
            groups.entry(c.ssid.clone()).or_default().push(i);
        }
    }
    let mut warnings = Vec::new();
    for (ssid, idxs) in groups {
        if idxs.len() < 2 {
            continue;
        }
        let mut uuids = Vec::new();
        for &i in &idxs {
            connections[i].duplicate_ssid = true;
            uuids.push(connections[i].uuid.clone());
        }
        warnings.push(ProfileWarning {
            id: "duplicate_ssid".to_string(),
            severity: "warning".to_string(),
            ssid: ssid.clone(),
            uuids,
            message: format!(
                "{} saved Wi-Fi profiles share the SSID '{ssid}'; connecting may pick the wrong one.",
                idxs.len()
            ),
        });
        if idxs.iter().any(|&i| connections[i].has_security == Some(true)) {
            let mut stale_uuids = Vec::new();
            for &i in &idxs {
                if connections[i].has_security == Some(false) {
                    connections[i].stale_without_security = true;
                    stale_uuids.push(connections[i].uuid.clone());
                }
            }
            if !stale_uuids.is_empty() {
                warnings.push(ProfileWarning {
                    id: "stale_without_security".to_string(),
                    severity: "warning".to_string(),
                    ssid: ssid.clone(),
                    uuids: stale_uuids,
                    message: format!(
                        "Saved profile for '{ssid}' has no security section while another profile with the same SSID does; activating it can time out. Consider forgetting the stale profile."
                    ),
                });
            }
        }
    }
    warnings
}

fn compute_network_safety(
    all_devices: &mut [NetDevice],
    connections: &mut [NetConnection],
    general: &GeneralStatus,
) -> NetSafety {
    let hidden_names: HashSet<String> = all_devices
        .iter()
        .filter(|d| is_hidden_type(&d.dev_type))
        .map(|d| d.name.clone())
        .collect();
    let active_non_lo: Vec<&NetConnection> = connections
        .iter()
        .filter(|c| c.active && c.conn_type != "loopback" && !hidden_names.contains(&c.device))
        .collect();
    let active_count = active_non_lo.len();
    let has_conn = matches!(general.connectivity.as_str(), "full" | "limited" | "portal") || active_count > 0;
    let non_wifi_active = active_non_lo.iter().filter(|c| c.conn_type != "802-11-wireless").count();
    let wifi_off_cuts = general.wifi_enabled && active_count > 0 && non_wifi_active == 0;

    for c in connections.iter_mut() {
        c.would_cut_current_session = c.active && has_conn && active_count <= 1;
    }
    for d in all_devices.iter_mut() {
        d.would_cut_current_session = d.is_active && !is_hidden_type(&d.dev_type) && has_conn && active_count <= 1;
    }

    NetSafety {
        active_connection_count: active_count,
        wifi_off_would_cut_session: wifi_off_cuts,
    }
}

pub fn cmd_network_state() -> i32 {
    let st = probe_network_state();
    match serde_json::to_string(&st) {
        Ok(j) => {
            println!("{j}");
            0
        }
        Err(e) => {
            eprintln!("Failed to serialize network state: {e}");
            1
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn splits_nmcli_terse_lines_with_escapes() {
        assert_eq!(
            split_nmcli_terse_line(r"My\:WiFi\\Home:85:WPA2:*"),
            vec!["My:WiFi\\Home", "85", "WPA2", "*"]
        );
    }

    #[test]
    fn parses_device_show_blocks() {
        let raw = "\
GENERAL.DEVICE:wlan0
GENERAL.MTU:1500
GENERAL.HWADDR:AA\\:BB\\:CC\\:DD\\:EE\\:FF
IP4.ADDRESS[1]:192.168.1.50/24
IP4.GATEWAY:192.168.1.1
IP4.DNS[1]:1.1.1.1
IP4.DNS[2]:8.8.8.8

";
        let map = parse_device_show(raw);
        let (ip, gw, dns, mac, mtu) = map.get("wlan0").unwrap();
        assert_eq!(ip, "192.168.1.50/24");
        assert_eq!(gw, "192.168.1.1");
        assert_eq!(dns, &vec!["1.1.1.1".to_string(), "8.8.8.8".to_string()]);
        assert_eq!(mac, "AA:BB:CC:DD:EE:FF");
        assert_eq!(*mtu, Some(1500));
    }

    #[test]
    fn computes_warnings_and_safety_flags() {
        let mk_conn = |uuid: &str, ssid: &str, sec: Option<bool>, active: bool| NetConnection {
            uuid: uuid.into(),
            name: ssid.into(),
            conn_type: "802-11-wireless".into(),
            autoconnect: true,
            metered: "unknown".into(),
            device: "wlan0".into(),
            active,
            is_active: active,
            would_cut_current_session: false,
            ssid: ssid.into(),
            has_security: sec,
            is_hotspot: false,
            duplicate_ssid: false,
            stale_without_security: false,
        };
        let mut conns = vec![
            mk_conn("11111111-1111-1111-1111-111111111111", "Home", Some(true), true),
            mk_conn("22222222-2222-2222-2222-222222222222", "Home", Some(false), false),
        ];
        let warnings = compute_profile_warnings(&mut conns);
        assert_eq!(warnings.len(), 2);
        assert!(conns[0].duplicate_ssid);
        assert!(conns[1].stale_without_security);

        let mut devs = vec![NetDevice {
            name: "wlan0".into(),
            dev_type: "wifi".into(),
            state: "connected".into(),
            active_connection: "Home".into(),
            active_uuid: "11111111-1111-1111-1111-111111111111".into(),
            ip4_address: String::new(),
            ip4_gateway: String::new(),
            ip4_dns: vec![],
            mac: String::new(),
            is_active: true,
            mtu: None,
            would_cut_current_session: false,
        }];
        let gen = GeneralStatus {
            state: "connected".into(),
            connectivity: "full".into(),
            wifi_hw_enabled: true,
            wifi_enabled: true,
            wwan_present: false,
            wwan_enabled: false,
            networking_enabled: true,
        };
        let safety = compute_network_safety(&mut devs, &mut conns, &gen);
        assert_eq!(safety.active_connection_count, 1);
        assert!(safety.wifi_off_would_cut_session);
        assert!(conns[0].would_cut_current_session);
        assert!(devs[0].would_cut_current_session);
    }
}
