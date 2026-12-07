use crate::bluetooth_state::{
    cmd_bluetooth_state, mac_to_dbus_path, probe_bluetooth_state, validate_mac, BluetoothState,
    BtDevice,
};
use crate::util::{run_cmd_timeout, run_cmd_timeout_full};
use serde_json::{json, Value};
use std::time::Duration;
use tokio::signal::unix::{signal, SignalKind};

const MANUAL_PAIR_HINTS: &[&str] = &[
    "passkey",
    "confirm",
    "pin",
    "authentication",
    "authorization",
    "agent",
    "rejected",
];

fn emit(v: Value, ok: bool) -> i32 {
    println!("{v}");
    if ok { 0 } else { 1 }
}

fn find_device<'a>(state: &'a BluetoothState, mac: &str) -> Option<&'a BtDevice> {
    state.devices.iter().find(|d| d.address == mac)
}

fn busctl_set_prop(
    path: &str,
    iface: &str,
    prop: &str,
    sig: &str,
    val: &str,
    timeout: Duration,
) -> (bool, String, String) {
    run_cmd_timeout(
        "busctl",
        &["--system", "set-property", "org.bluez", path, iface, prop, sig, val],
        &[],
        timeout,
    )
}

fn busctl_call(
    path: &str,
    iface: &str,
    method: &str,
    extra: &[&str],
    timeout: Duration,
) -> (bool, String, String) {
    let mut argv = vec!["--system", "call", "org.bluez", path, iface, method];
    argv.extend_from_slice(extra);
    run_cmd_timeout("busctl", &argv, &[], timeout)
}

fn parse_bool_mode(raw: &str) -> Result<bool, String> {
    match raw.trim().to_lowercase().as_str() {
        "on" | "1" | "true" => Ok(true),
        "off" | "0" | "false" => Ok(false),
        other => Err(format!("Expected on/off, got '{other}'.")),
    }
}

fn op_power(mode_raw: &str) -> i32 {
    let enabled = match parse_bool_mode(mode_raw) {
        Ok(b) => b,
        Err(e) => return emit(json!({"ok": false, "before": null, "after": null, "error": e}), false),
    };
    let before_state = probe_bluetooth_state();
    let Some(before_ctrl) = before_state.controller.clone() else {
        return emit(json!({"ok": false, "before": null, "after": null, "error": before_state.error.unwrap_or_else(|| "Bluetooth controller unavailable.".into())}), false);
    };
    if !before_state.available {
        return emit(json!({"ok": false, "before": before_ctrl, "after": null, "error": before_state.error.unwrap_or_else(|| "Bluetooth controller unavailable.".into())}), false);
    }

    let adapter_path = if before_ctrl.path.is_empty() {
        "/org/bluez/hci0".to_string()
    } else {
        before_ctrl.path.clone()
    };

    if enabled {
        if before_state.rfkill.hard_blocked {
            return emit(json!({"ok": false, "before": before_ctrl, "after": null, "error": "Bluetooth is hardware-blocked (rfkill hard block)."}), false);
        }
        if before_state.rfkill.soft_blocked {
            let (ok_u, _, err_u) = run_cmd_timeout("rfkill", &["unblock", "bluetooth"], &[], Duration::from_secs(5));
            if !ok_u {
                let msg = if !err_u.trim().is_empty() { err_u.trim().to_string() } else { "rfkill unblock failed".to_string() };
                return emit(json!({"ok": false, "before": before_ctrl, "after": null, "error": msg}), false);
            }
        }
    }

    let val_str = if enabled { "true" } else { "false" };
    let (ok_w, _, err_w) = busctl_set_prop(&adapter_path, "org.bluez.Adapter1", "Powered", "b", val_str, Duration::from_secs(5));
    if !ok_w {
        let msg = if !err_w.trim().is_empty() { err_w.trim().to_string() } else { "Failed to set Powered".to_string() };
        return emit(json!({"ok": false, "before": before_ctrl, "after": null, "error": msg}), false);
    }

    let after_state = probe_bluetooth_state();
    let Some(after_ctrl) = after_state.controller else {
        return emit(json!({"ok": false, "before": before_ctrl, "after": null, "error": after_state.error.unwrap_or_else(|| "Controller unavailable during readback.".into())}), false);
    };
    if after_ctrl.powered != enabled {
        return emit(json!({"ok": false, "before": before_ctrl, "after": after_ctrl, "error": format!("Powered readback mismatch: expected {enabled}, got {}.", after_ctrl.powered)}), false);
    }
    if enabled && after_state.rfkill.soft_blocked {
        return emit(json!({"ok": false, "before": before_ctrl, "after": after_ctrl, "error": "Bluetooth remains rfkill soft-blocked after unblock."}), false);
    }
    emit(json!({"ok": true, "before": before_ctrl, "after": after_ctrl, "error": null}), true)
}

fn op_pairable(mode_raw: &str) -> i32 {
    let enabled = match parse_bool_mode(mode_raw) {
        Ok(b) => b,
        Err(e) => return emit(json!({"ok": false, "before": null, "after": null, "error": e}), false),
    };
    let before_state = probe_bluetooth_state();
    let Some(before_ctrl) = before_state.controller.clone() else {
        return emit(json!({"ok": false, "before": null, "after": null, "error": before_state.error.unwrap_or_else(|| "Bluetooth controller unavailable.".into())}), false);
    };
    if !before_state.available {
        return emit(json!({"ok": false, "before": before_ctrl, "after": null, "error": before_state.error.unwrap_or_else(|| "Bluetooth controller unavailable.".into())}), false);
    }
    let adapter_path = if before_ctrl.path.is_empty() { "/org/bluez/hci0" } else { &before_ctrl.path };
    let val_str = if enabled { "true" } else { "false" };
    let (ok_w, _, err_w) = busctl_set_prop(adapter_path, "org.bluez.Adapter1", "Pairable", "b", val_str, Duration::from_secs(5));
    if !ok_w {
        let msg = if !err_w.trim().is_empty() { err_w.trim().to_string() } else { "Failed to set Pairable".to_string() };
        return emit(json!({"ok": false, "before": before_ctrl, "after": null, "error": msg}), false);
    }

    let after_state = probe_bluetooth_state();
    let Some(after_ctrl) = after_state.controller else {
        return emit(json!({"ok": false, "before": before_ctrl, "after": null, "error": after_state.error.unwrap_or_else(|| "Controller unavailable during readback.".into())}), false);
    };
    if after_ctrl.pairable != enabled {
        return emit(json!({"ok": false, "before": before_ctrl, "after": after_ctrl, "error": format!("Pairable readback mismatch: expected {enabled}, got {}.", after_ctrl.pairable)}), false);
    }
    emit(json!({"ok": true, "before": before_ctrl, "after": after_ctrl, "error": null}), true)
}

fn op_device_bool_prop(mac_raw: &str, prop: &str, expected: bool) -> i32 {
    let norm_mac = match validate_mac(mac_raw) {
        Ok(m) => m,
        Err(e) => return emit(json!({"ok": false, "before": null, "after": null, "error": e}), false),
    };
    let before_state = probe_bluetooth_state();
    if !before_state.available || before_state.controller.is_none() {
        return emit(json!({"ok": false, "before": null, "after": null, "error": before_state.error.unwrap_or_else(|| "Bluetooth controller unavailable.".into())}), false);
    }
    let Some(before_dev) = find_device(&before_state, &norm_mac).cloned() else {
        return emit(json!({"ok": false, "before": null, "after": null, "error": format!("Unknown Bluetooth device: {norm_mac}")}), false);
    };
    let adapter_path = before_state
        .controller
        .as_ref()
        .map(|c| c.path.as_str())
        .filter(|s| !s.is_empty())
        .unwrap_or("/org/bluez/hci0");
    let dev_path = if before_dev.path.is_empty() {
        mac_to_dbus_path(&norm_mac, adapter_path)
    } else {
        before_dev.path.clone()
    };

    let val_str = if expected { "true" } else { "false" };
    let (ok_w, _, err_w) = busctl_set_prop(&dev_path, "org.bluez.Device1", prop, "b", val_str, Duration::from_secs(5));
    if !ok_w {
        let msg = if !err_w.trim().is_empty() { err_w.trim().to_string() } else { format!("Failed to set {prop}") };
        return emit(json!({"ok": false, "before": before_dev, "after": null, "error": msg}), false);
    }

    let after_state = probe_bluetooth_state();
    if !after_state.available {
        return emit(json!({"ok": false, "before": before_dev, "after": null, "error": after_state.error.unwrap_or_else(|| "Bluetooth unavailable during readback.".into())}), false);
    }
    let Some(after_dev) = find_device(&after_state, &norm_mac).cloned() else {
        return emit(json!({"ok": false, "before": before_dev, "after": null, "error": format!("Device {norm_mac} vanished during readback.")}), false);
    };
    let got = match prop {
        "Trusted" => after_dev.trusted,
        "Blocked" => after_dev.blocked,
        _ => false,
    };
    if got != expected {
        return emit(json!({"ok": false, "before": before_dev, "after": after_dev, "error": format!("{prop} readback mismatch for {norm_mac}.")}), false);
    }
    emit(json!({"ok": true, "before": before_dev, "after": after_dev, "error": null}), true)
}

fn op_connect_or_disconnect(mac_raw: &str, connect: bool) -> i32 {
    let norm_mac = match validate_mac(mac_raw) {
        Ok(m) => m,
        Err(e) => return emit(json!({"ok": false, "before": null, "after": null, "error": e}), false),
    };
    let before_state = probe_bluetooth_state();
    if !before_state.available || before_state.controller.is_none() {
        return emit(json!({"ok": false, "before": null, "after": null, "error": before_state.error.unwrap_or_else(|| "Bluetooth controller unavailable.".into())}), false);
    }
    let Some(before_dev) = find_device(&before_state, &norm_mac).cloned() else {
        return emit(json!({"ok": false, "before": null, "after": null, "error": format!("Unknown Bluetooth device: {norm_mac}")}), false);
    };
    let adapter_path = before_state
        .controller
        .as_ref()
        .map(|c| c.path.as_str())
        .filter(|s| !s.is_empty())
        .unwrap_or("/org/bluez/hci0");
    let dev_path = if before_dev.path.is_empty() {
        mac_to_dbus_path(&norm_mac, adapter_path)
    } else {
        before_dev.path.clone()
    };

    let (method, timeout) = if connect {
        ("Connect", Duration::from_secs(15))
    } else {
        ("Disconnect", Duration::from_secs(10))
    };
    let (ok_c, _, err_c) = busctl_call(&dev_path, "org.bluez.Device1", method, &[], timeout);
    if !ok_c {
        let msg = if !err_c.trim().is_empty() { err_c.trim().to_string() } else { format!("{method} failed") };
        return emit(json!({"ok": false, "before": before_dev, "after": null, "error": msg}), false);
    }

    let after_state = probe_bluetooth_state();
    if !after_state.available {
        return emit(json!({"ok": false, "before": before_dev, "after": null, "error": after_state.error.unwrap_or_else(|| "Bluetooth unavailable during readback.".into())}), false);
    }
    let Some(after_dev) = find_device(&after_state, &norm_mac).cloned() else {
        return emit(json!({"ok": false, "before": before_dev, "after": null, "error": format!("Device {norm_mac} vanished during readback.")}), false);
    };
    if after_dev.connected != connect {
        let verb = if connect { "Connect" } else { "Disconnect" };
        let state_word = if connect { "still disconnected" } else { "still connected" };
        return emit(json!({"ok": false, "before": before_dev, "after": after_dev, "error": format!("{verb} readback mismatch for {norm_mac}: {state_word}.")}), false);
    }
    emit(json!({"ok": true, "before": before_dev, "after": after_dev, "error": null}), true)
}

fn op_remove(mac_raw: &str) -> i32 {
    let norm_mac = match validate_mac(mac_raw) {
        Ok(m) => m,
        Err(e) => return emit(json!({"ok": false, "before": null, "after": null, "error": e}), false),
    };
    let before_state = probe_bluetooth_state();
    if !before_state.available || before_state.controller.is_none() {
        return emit(json!({"ok": false, "before": null, "after": null, "error": before_state.error.unwrap_or_else(|| "Bluetooth controller unavailable.".into())}), false);
    }
    let Some(before_dev) = find_device(&before_state, &norm_mac).cloned() else {
        return emit(json!({"ok": false, "before": null, "after": null, "error": format!("Unknown Bluetooth device: {norm_mac}")}), false);
    };
    let adapter_path = before_state
        .controller
        .as_ref()
        .map(|c| c.path.as_str())
        .filter(|s| !s.is_empty())
        .unwrap_or("/org/bluez/hci0");
    let dev_path = if before_dev.path.is_empty() {
        mac_to_dbus_path(&norm_mac, adapter_path)
    } else {
        before_dev.path.clone()
    };

    let (ok_r, _, err_r) = busctl_call(
        adapter_path,
        "org.bluez.Adapter1",
        "RemoveDevice",
        &["o", &dev_path],
        Duration::from_secs(10),
    );
    if !ok_r {
        let msg = if !err_r.trim().is_empty() { err_r.trim().to_string() } else { "RemoveDevice failed".to_string() };
        return emit(json!({"ok": false, "before": before_dev, "after": null, "error": msg}), false);
    }

    let after_state = probe_bluetooth_state();
    if !after_state.available {
        return emit(json!({"ok": false, "before": before_dev, "after": null, "error": after_state.error.unwrap_or_else(|| "Bluetooth unavailable during readback.".into())}), false);
    }
    if let Some(after_dev) = find_device(&after_state, &norm_mac) {
        return emit(json!({"ok": false, "before": before_dev, "after": after_dev, "error": format!("RemoveDevice readback mismatch: {norm_mac} still present.")}), false);
    }
    emit(json!({"ok": true, "before": before_dev, "after": null, "error": null}), true)
}

pub fn needs_manual_pairing_hint(combined_output: &str) -> bool {
    let low = combined_output.to_lowercase();
    MANUAL_PAIR_HINTS.iter().any(|h| low.contains(h))
}

fn op_pair(args: &[String]) -> i32 {
    let Some(mac_raw) = args.first() else {
        return emit(json!({"ok": false, "before": null, "after": null, "needs_manual": false, "error": "Missing MAC address"}), false);
    };
    let mut timeout_secs: u64 = 20;
    let mut i = 1;
    while i < args.len() {
        if args[i] == "--timeout" && i + 1 < args.len() {
            if let Ok(n) = args[i + 1].parse::<u64>() {
                timeout_secs = n;
            }
            i += 2;
        } else {
            i += 1;
        }
    }
    let capped_to = timeout_secs.clamp(5, 60);

    let norm_mac = match validate_mac(mac_raw) {
        Ok(m) => m,
        Err(e) => return emit(json!({"ok": false, "before": null, "after": null, "needs_manual": false, "error": e}), false),
    };
    let before_state = probe_bluetooth_state();
    let Some(ref ctrl) = before_state.controller else {
        return emit(json!({"ok": false, "before": null, "after": null, "needs_manual": false, "error": before_state.error.unwrap_or_else(|| "Bluetooth controller unavailable.".into())}), false);
    };
    if !before_state.available {
        return emit(json!({"ok": false, "before": null, "after": null, "needs_manual": false, "error": before_state.error.unwrap_or_else(|| "Bluetooth controller unavailable.".into())}), false);
    }
    let Some(before_dev) = find_device(&before_state, &norm_mac).cloned() else {
        return emit(json!({"ok": false, "before": null, "after": null, "needs_manual": false, "error": format!("Unknown Bluetooth device: {norm_mac}")}), false);
    };

    let orig_pairable = ctrl.pairable;
    let adapter_path = if ctrl.path.is_empty() { "/org/bluez/hci0".to_string() } else { ctrl.path.clone() };
    let to_str = capped_to.to_string();

    let (rc, out, err, timed_out) = run_cmd_timeout_full(
        "bluetoothctl",
        &["--timeout", &to_str, "--agent", "NoInputNoOutput", "pair", &norm_mac],
        &[],
        Duration::from_secs(capped_to + 5),
    );

    let mut pairable_restored = json!({
        "changed": false,
        "ok": true,
        "before": orig_pairable,
        "after": orig_pairable,
        "error": null,
    });
    let cur_state = probe_bluetooth_state();
    if cur_state.available {
        if let Some(ref cur_ctrl) = cur_state.controller {
            if cur_ctrl.pairable != orig_pairable {
                let val_str = if orig_pairable { "true" } else { "false" };
                let (ok_p, _, err_p) = busctl_set_prop(&adapter_path, "org.bluez.Adapter1", "Pairable", "b", val_str, Duration::from_secs(5));
                pairable_restored = json!({
                    "changed": true,
                    "ok": ok_p,
                    "before": cur_ctrl.pairable,
                    "after": if ok_p { orig_pairable } else { cur_ctrl.pairable },
                    "error": if ok_p { Value::Null } else { Value::String(err_p.trim().to_string()) },
                });
            }
        }
    }

    let after_state = probe_bluetooth_state();
    let after_dev = if after_state.available {
        find_device(&after_state, &norm_mac).cloned()
    } else {
        None
    };

    if rc != 0 || timed_out {
        let combined = format!("{out}\n{err}");
        let needs_manual = needs_manual_pairing_hint(&combined);
        let err_msg = if needs_manual {
            "Device requires passkey/PIN confirmation; open blueman-manager to pair.".to_string()
        } else if timed_out {
            "Pairing timed out.".to_string()
        } else if !err.trim().is_empty() {
            err.trim().to_string()
        } else if !out.trim().is_empty() {
            out.trim().to_string()
        } else {
            format!("Pairing failed (rc={rc})")
        };
        return emit(
            json!({
                "ok": false,
                "before": before_dev,
                "after": after_dev,
                "needs_manual": needs_manual,
                "pairable_restored": pairable_restored,
                "error": err_msg,
            }),
            false,
        );
    }

    if after_dev.as_ref().map(|d| d.paired) != Some(true) {
        return emit(
            json!({
                "ok": false,
                "before": before_dev,
                "after": after_dev,
                "needs_manual": false,
                "pairable_restored": pairable_restored,
                "error": format!("Pairing readback mismatch for {norm_mac}: device not marked paired."),
            }),
            false,
        );
    }

    emit(
        json!({
            "ok": true,
            "before": before_dev,
            "after": after_dev,
            "needs_manual": false,
            "pairable_restored": pairable_restored,
            "error": null,
        }),
        true,
    )
}

fn op_scan(args: &[String]) -> i32 {
    let adapter_path = args.first().map(|s| s.as_str()).unwrap_or("/org/bluez/hci0");
    if !adapter_path.starts_with("/org/bluez/") || adapter_path.contains('\0') {
        eprintln!("Invalid adapter path: {adapter_path}");
        return 2;
    }
    let secs = args
        .get(1)
        .and_then(|s| s.parse::<u64>().ok())
        .unwrap_or(20)
        .clamp(1, 60);

    let Ok(rt) = tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
    else {
        return 1;
    };

    rt.block_on(async move {
        let (ok, _, err) = busctl_call(
            adapter_path,
            "org.bluez.Adapter1",
            "StartDiscovery",
            &[],
            Duration::from_secs(5),
        );
        if !ok {
            if !err.trim().is_empty() {
                eprintln!("{}", err.trim());
            }
            return 1;
        }

        let mut sigterm = signal(SignalKind::terminate()).ok();
        let mut sigint = signal(SignalKind::interrupt()).ok();

        tokio::select! {
            _ = tokio::time::sleep(Duration::from_secs(secs)) => {}
            _ = async {
                if let Some(ref mut s) = sigterm {
                    let _ = s.recv().await;
                } else {
                    std::future::pending::<()>().await;
                }
            } => {}
            _ = async {
                if let Some(ref mut s) = sigint {
                    let _ = s.recv().await;
                } else {
                    std::future::pending::<()>().await;
                }
            } => {}
        }

        let _ = busctl_call(
            adapter_path,
            "org.bluez.Adapter1",
            "StopDiscovery",
            &[],
            Duration::from_secs(3),
        );
        0
    })
}

pub fn cmd_bluetooth(args: &[String]) -> i32 {
    let sub = args.first().map(|s| s.as_str()).unwrap_or("state");
    match sub {
        "state" => cmd_bluetooth_state(),
        "power" if args.len() >= 2 => op_power(&args[1]),
        "pairable" if args.len() >= 2 => op_pairable(&args[1]),
        "connect" if args.len() >= 2 => op_connect_or_disconnect(&args[1], true),
        "disconnect" if args.len() >= 2 => op_connect_or_disconnect(&args[1], false),
        "trust" if args.len() >= 2 => op_device_bool_prop(&args[1], "Trusted", true),
        "untrust" if args.len() >= 2 => op_device_bool_prop(&args[1], "Trusted", false),
        "block" if args.len() >= 2 => op_device_bool_prop(&args[1], "Blocked", true),
        "unblock" if args.len() >= 2 => op_device_bool_prop(&args[1], "Blocked", false),
        "remove" if args.len() >= 2 => op_remove(&args[1]),
        "pair" => op_pair(&args[1..]),
        "scan" => op_scan(&args[1..]),
        _ => {
            eprintln!("Usage: hyprdeck-qs-helper bluetooth <state|power|pairable|connect|disconnect|trust|untrust|remove|pair|scan> ...");
            2
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_modes_and_manual_pair_hints() {
        assert_eq!(parse_bool_mode("on").unwrap(), true);
        assert_eq!(parse_bool_mode("OFF").unwrap(), false);
        assert!(parse_bool_mode("maybe").is_err());

        assert!(needs_manual_pairing_hint("RequestConfirmation: Confirm passkey 123456"));
        assert!(needs_manual_pairing_hint("Authentication rejected"));
        assert!(!needs_manual_pairing_hint("Device successfully paired"));
    }
}
