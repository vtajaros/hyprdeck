use crate::util::run_cmd_timeout;
use serde::Serialize;
use serde_json::Value;
use std::thread;
use std::time::Duration;

const AUDIO_UUID_PREFIXES: &[&str] = &[
    "00001108-",
    "0000110a-",
    "0000110b-",
    "0000110d-",
    "0000111e-",
];

fn run_cmd(bin: &str, args: &[&str]) -> (bool, String, String) {
    run_cmd_timeout(bin, args, &[], Duration::from_secs(5))
}

pub fn is_valid_mac(s: &str) -> bool {
    let bytes = s.as_bytes();
    if bytes.len() != 17 {
        return false;
    }
    for (i, &b) in bytes.iter().enumerate() {
        if i % 3 == 2 {
            if b != b':' {
                return false;
            }
        } else if !b.is_ascii_hexdigit() {
            return false;
        }
    }
    true
}

pub fn validate_mac(raw: &str) -> Result<String, String> {
    let norm = raw.trim().to_uppercase();
    if !is_valid_mac(&norm) {
        return Err(format!("Invalid Bluetooth MAC address: {raw}"));
    }
    Ok(norm)
}

pub fn mac_to_dbus_path(mac: &str, adapter_path: &str) -> String {
    let base = adapter_path.trim_end_matches('/');
    format!("{base}/dev_{}", mac.trim().to_uppercase().replace(':', "_"))
}

pub fn parse_bluez_sink_mac(sink: &str) -> String {
    let Some(rest) = sink.trim().strip_prefix("bluez_output.") else {
        return String::new();
    };
    let Some((mac_part, _)) = rest.split_once('.') else {
        return String::new();
    };
    let cand = mac_part.replace('_', ":").to_uppercase();
    if is_valid_mac(&cand) {
        cand
    } else {
        String::new()
    }
}

#[derive(Serialize, Clone)]
pub(crate) struct RfkillState {
    pub available: bool,
    pub soft_blocked: bool,
    pub hard_blocked: bool,
}

#[derive(Serialize, Clone)]
pub(crate) struct BtController {
    pub path: String,
    pub address: String,
    pub alias: String,
    pub powered: bool,
    pub power_state: String,
    pub pairable: bool,
    pub discoverable: bool,
    pub discovering: bool,
}

#[derive(Serialize, Clone)]
pub(crate) struct BtDevice {
    pub path: String,
    pub address: String,
    pub name: String,
    pub alias: String,
    pub icon: String,
    pub paired: bool,
    pub bonded: bool,
    pub trusted: bool,
    pub blocked: bool,
    pub connected: bool,
    pub rssi: Option<i64>,
    pub is_audio: bool,
    pub is_default_sink: bool,
}

#[derive(Serialize, Clone)]
pub(crate) struct BtSafety {
    pub disconnecting_default_audio: bool,
    pub default_audio_mac: String,
    pub default_audio_name: String,
    pub powering_off_disconnects: bool,
    pub connected_count: usize,
    pub connected_names: Vec<String>,
}

#[derive(Serialize, Clone)]
pub(crate) struct BluetoothState {
    pub available: bool,
    pub no_controller: bool,
    pub controller: Option<BtController>,
    pub rfkill: RfkillState,
    pub devices: Vec<BtDevice>,
    pub default_sink_mac: String,
    pub safety: BtSafety,
    pub error: Option<String>,
}

fn unwrap_dbus(v: Option<&Value>) -> Option<&Value> {
    let val = v?;
    if let Some(obj) = val.as_object() {
        if obj.contains_key("type") && obj.contains_key("data") {
            return obj.get("data");
        }
    }
    Some(val)
}

fn dbus_str(map: &serde_json::Map<String, Value>, key: &str) -> String {
    unwrap_dbus(map.get(key))
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .to_string()
}

fn dbus_bool(map: &serde_json::Map<String, Value>, key: &str) -> bool {
    unwrap_dbus(map.get(key))
        .and_then(|v| v.as_bool())
        .unwrap_or(false)
}

fn parse_rfkill(raw: &str) -> RfkillState {
    let fallback = RfkillState {
        available: false,
        soft_blocked: false,
        hard_blocked: false,
    };
    let Ok(Value::Object(doc)) = serde_json::from_str::<Value>(raw) else {
        return fallback;
    };
    let Some(Value::Array(devs)) = doc.get("rfkilldevices") else {
        return fallback;
    };
    let mut soft = false;
    let mut hard = false;
    for d in devs {
        let Some(obj) = d.as_object() else { continue };
        let ty = obj.get("type").and_then(|v| v.as_str()).unwrap_or("");
        if !ty.eq_ignore_ascii_case("bluetooth") {
            continue;
        }
        if obj.get("soft").and_then(|v| v.as_str()).unwrap_or("").eq_ignore_ascii_case("blocked") {
            soft = true;
        }
        if obj.get("hard").and_then(|v| v.as_str()).unwrap_or("").eq_ignore_ascii_case("blocked") {
            hard = true;
        }
    }
    RfkillState {
        available: true,
        soft_blocked: soft,
        hard_blocked: hard,
    }
}

fn get_default_bluez_sink_mac() -> String {
    let (ok, out, _) = run_cmd("pactl", &["get-default-sink"]);
    if !ok {
        return String::new();
    }
    parse_bluez_sink_mac(&out)
}

fn compute_safety(ctrl: Option<&BtController>, devices: &[BtDevice]) -> BtSafety {
    let connected: Vec<&BtDevice> = devices.iter().filter(|d| d.connected).collect();
    let default_audio = connected.iter().copied().find(|d| d.is_default_sink);
    BtSafety {
        disconnecting_default_audio: default_audio.is_some(),
        default_audio_mac: default_audio.map(|d| d.address.clone()).unwrap_or_default(),
        default_audio_name: default_audio.map(|d| d.alias.clone()).unwrap_or_default(),
        powering_off_disconnects: ctrl.map(|c| c.powered).unwrap_or(false) && !connected.is_empty(),
        connected_count: connected.len(),
        connected_names: connected.iter().map(|d| d.alias.clone()).collect(),
    }
}

pub(crate) fn probe_bluetooth_state() -> BluetoothState {
    let (rf_r, dbus_r, default_sink_mac) = thread::scope(|s| {
        let t1 = s.spawn(|| run_cmd("rfkill", &["--json"]));
        let t2 = s.spawn(|| {
            run_cmd(
                "busctl",
                &[
                    "--system",
                    "--json=short",
                    "call",
                    "org.bluez",
                    "/",
                    "org.freedesktop.DBus.ObjectManager",
                    "GetManagedObjects",
                ],
            )
        });
        let t3 = s.spawn(get_default_bluez_sink_mac);
        (t1.join().unwrap(), t2.join().unwrap(), t3.join().unwrap())
    });

    let rfkill = if rf_r.0 {
        parse_rfkill(&rf_r.1)
    } else {
        RfkillState {
            available: false,
            soft_blocked: false,
            hard_blocked: false,
        }
    };

    if !dbus_r.0 {
        let err = if !dbus_r.2.trim().is_empty() {
            dbus_r.2.trim().to_string()
        } else {
            "busctl GetManagedObjects failed".to_string()
        };
        return BluetoothState {
            available: false,
            no_controller: false,
            controller: None,
            rfkill,
            devices: vec![],
            default_sink_mac: String::new(),
            safety: compute_safety(None, &[]),
            error: Some(err),
        };
    }

    let doc: Value = match serde_json::from_str(&dbus_r.1) {
        Ok(v) => v,
        Err(e) => {
            return BluetoothState {
                available: false,
                no_controller: false,
                controller: None,
                rfkill,
                devices: vec![],
                default_sink_mac,
                safety: compute_safety(None, &[]),
                error: Some(format!("Malformed JSON from busctl GetManagedObjects: {e}")),
            };
        }
    };

    let Some(objects) = doc
        .get("data")
        .and_then(|v| v.as_array())
        .and_then(|a| a.first())
        .and_then(|v| v.as_object())
    else {
        return BluetoothState {
            available: false,
            no_controller: false,
            controller: None,
            rfkill,
            devices: vec![],
            default_sink_mac,
            safety: compute_safety(None, &[]),
            error: Some("Unexpected GetManagedObjects JSON shape.".to_string()),
        };
    };

    let mut keys: Vec<&String> = objects.keys().collect();
    keys.sort();

    let mut controller: Option<BtController> = None;
    let mut devices: Vec<BtDevice> = Vec::new();
    let norm_def_mac = default_sink_mac.trim().to_uppercase();

    for path in keys {
        let Some(ifaces) = objects.get(path).and_then(|v| v.as_object()) else { continue };

        if let Some(ad) = ifaces.get("org.bluez.Adapter1").and_then(|v| v.as_object()) {
            let alias = {
                let a = dbus_str(ad, "Alias");
                if !a.is_empty() { a } else { dbus_str(ad, "Name") }
            };
            let power_state = {
                let ps = dbus_str(ad, "PowerState");
                if !ps.is_empty() { ps } else { "off".to_string() }
            };
            let ctrl = BtController {
                path: path.clone(),
                address: dbus_str(ad, "Address").to_uppercase(),
                alias,
                powered: dbus_bool(ad, "Powered"),
                power_state,
                pairable: dbus_bool(ad, "Pairable"),
                discoverable: dbus_bool(ad, "Discoverable"),
                discovering: dbus_bool(ad, "Discovering"),
            };
            if controller.is_none() || path == "/org/bluez/hci0" {
                controller = Some(ctrl);
            }
        }

        if let Some(dv) = ifaces.get("org.bluez.Device1").and_then(|v| v.as_object()) {
            let addr = dbus_str(dv, "Address").trim().to_uppercase();
            if !is_valid_mac(&addr) {
                continue;
            }
            let name_raw = dbus_str(dv, "Name");
            let alias = {
                let a = dbus_str(dv, "Alias");
                if !a.is_empty() {
                    a
                } else if !name_raw.is_empty() {
                    name_raw.clone()
                } else {
                    addr.clone()
                }
            };
            let name = if !name_raw.is_empty() { name_raw } else { alias.clone() };
            let icon = dbus_str(dv, "Icon");
            let uuids: Vec<String> = unwrap_dbus(dv.get("UUIDs"))
                .and_then(|v| v.as_array())
                .map(|arr| {
                    arr.iter()
                        .filter_map(|u| u.as_str().map(|s| s.to_lowercase()))
                        .collect()
                })
                .unwrap_or_default();
            let rssi = unwrap_dbus(dv.get("RSSI")).and_then(|v| v.as_i64());
            let is_audio = icon.to_lowercase().starts_with("audio-")
                || uuids.iter().any(|u| AUDIO_UUID_PREFIXES.iter().any(|p| u.starts_with(p)));

            devices.push(BtDevice {
                path: path.clone(),
                is_default_sink: !norm_def_mac.is_empty() && addr == norm_def_mac,
                address: addr,
                name,
                alias,
                icon,
                paired: dbus_bool(dv, "Paired"),
                bonded: dbus_bool(dv, "Bonded"),
                trusted: dbus_bool(dv, "Trusted"),
                blocked: dbus_bool(dv, "Blocked"),
                connected: dbus_bool(dv, "Connected"),
                rssi,
                is_audio,
            });
        }
    }

    if controller.is_none() {
        let safety = compute_safety(None, &devices);
        return BluetoothState {
            available: false,
            no_controller: true,
            controller: None,
            rfkill,
            devices,
            default_sink_mac,
            safety,
            error: Some("No Bluetooth controller found.".to_string()),
        };
    }

    let safety = compute_safety(controller.as_ref(), &devices);
    BluetoothState {
        available: true,
        no_controller: false,
        controller,
        rfkill,
        devices,
        default_sink_mac,
        safety,
        error: None,
    }
}

pub fn cmd_bluetooth_state() -> i32 {
    let st = probe_bluetooth_state();
    match serde_json::to_string(&st) {
        Ok(j) => {
            println!("{j}");
            0
        }
        Err(e) => {
            eprintln!("Failed to serialize bluetooth state: {e}");
            1
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn validates_mac_and_parses_bluez_sink() {
        assert!(is_valid_mac("D4:50:8A:CA:53:FF"));
        assert!(!is_valid_mac("D4:50:8A:CA:53"));
        assert!(!is_valid_mac("ZZ:50:8A:CA:53:FF"));
        assert_eq!(validate_mac(" d4:50:8a:ca:53:ff ").unwrap(), "D4:50:8A:CA:53:FF");
        assert_eq!(
            mac_to_dbus_path("d4:50:8a:ca:53:ff", "/org/bluez/hci0"),
            "/org/bluez/hci0/dev_D4_50_8A_CA_53_FF"
        );
        assert_eq!(
            parse_bluez_sink_mac("bluez_output.D4_50_8A_CA_53_FF.1"),
            "D4:50:8A:CA:53:FF"
        );
        assert_eq!(parse_bluez_sink_mac("alsa_output.pci-0"), "");
    }

    #[test]
    fn parses_rfkill_and_dbus_and_safety() {
        let rf = parse_rfkill(r#"{"rfkilldevices":[{"type":"bluetooth","soft":"blocked","hard":"unblocked"}]}"#);
        assert!(rf.available);
        assert!(rf.soft_blocked);
        assert!(!rf.hard_blocked);

        let wrapped = json!({"Alias": {"type": "s", "data": "Sony WH"}});
        assert_eq!(dbus_str(wrapped.as_object().unwrap(), "Alias"), "Sony WH");

        let ctrl = BtController {
            path: "/org/bluez/hci0".into(),
            address: "00:11:22:33:44:55".into(),
            alias: "hci0".into(),
            powered: true,
            power_state: "on".into(),
            pairable: true,
            discoverable: false,
            discovering: false,
        };
        let devs = vec![BtDevice {
            path: "/org/bluez/hci0/dev_AA_BB_CC_DD_EE_FF".into(),
            address: "AA:BB:CC:DD:EE:FF".into(),
            name: "Headset".into(),
            alias: "Headset".into(),
            icon: "audio-headset".into(),
            paired: true,
            bonded: true,
            trusted: true,
            blocked: false,
            connected: true,
            rssi: None,
            is_audio: true,
            is_default_sink: true,
        }];
        let safety = compute_safety(Some(&ctrl), &devs);
        assert!(safety.disconnecting_default_audio);
        assert!(safety.powering_off_disconnects);
        assert_eq!(safety.connected_count, 1);
    }
}
