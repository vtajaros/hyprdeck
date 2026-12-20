use crate::util::run_cmd_timeout;
use serde::Serialize;
use serde_json::{json, Value};
use std::collections::HashMap;
use std::thread;
use std::time::Duration;

#[derive(Serialize, Clone)]
pub(crate) struct AudioDevice {
    pub(crate) name: String,
    pub(crate) description: String,
    pub(crate) kind: String,
    pub(crate) is_default: bool,
    pub(crate) mute: bool,
    pub(crate) volume_percent: i64,
    pub(crate) balance_diff: i64,
    pub(crate) running_state: String,
}

#[derive(Serialize, Clone)]
pub(crate) struct AudioStream {
    pub(crate) index: i64,
    pub(crate) name: String,
    pub(crate) app: String,
    pub(crate) sink: String,
    pub(crate) volume: i64,
    pub(crate) mute: bool,
    pub(crate) balance_diff: i64,
}

#[derive(Serialize)]
pub(crate) struct AudioState {
    pub(crate) available: bool,
    pub(crate) default_sink: String,
    pub(crate) default_source: String,
    pub(crate) outputs: Vec<AudioDevice>,
    pub(crate) inputs: Vec<AudioDevice>,
    pub(crate) streams: Vec<AudioStream>,
    pub(crate) error: Option<String>,
}

fn run_pactl(args: &[&str]) -> (bool, String, String) {
    run_cmd_timeout("pactl", args, &[], Duration::from_secs(5))
}

fn classify_kind(name: &str, desc: &str, props: Option<&serde_json::Map<String, Value>>) -> String {
    let n_low = name.to_lowercase();
    let d_low = desc.to_lowercase();
    let prop_str = |k: &str| -> String {
        props
            .and_then(|m| m.get(k))
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .to_lowercase()
    };
    let api = prop_str("device.api");
    let alsa_name = prop_str("alsa.name");
    let profile_name = prop_str("device.profile.name");

    if api == "bluez5" || n_low.starts_with("bluez_") {
        "bluez".to_string()
    } else if n_low.contains("hdmi")
        || d_low.contains("hdmi")
        || alsa_name.contains("hdmi")
        || profile_name.contains("hdmi")
    {
        "hdmi".to_string()
    } else if api == "alsa" || n_low.starts_with("alsa_") {
        "alsa".to_string()
    } else {
        "other".to_string()
    }
}

fn parse_channel_volumes(vol: Option<&Value>) -> (i64, i64) {
    let Some(map) = vol.and_then(|v| v.as_object()) else {
        return (0, 0);
    };
    let mut percents: Vec<i64> = Vec::new();
    for ch in map.values() {
        let Some(cm) = ch.as_object() else {
            continue;
        };
        if let Some(pct_v) = cm.get("value_percent") {
            let s = match pct_v {
                Value::String(st) => st.trim().trim_end_matches('%').trim().to_string(),
                other => other.to_string(),
            };
            if let Ok(f) = s.parse::<f64>() {
                percents.push(f.round() as i64);
                continue;
            }
        }
        if let Some(raw_v) = cm.get("value").and_then(|v| v.as_f64()) {
            percents.push(((raw_v / 65536.0) * 100.0).round() as i64);
        }
    }
    if percents.is_empty() {
        return (0, 0);
    }
    let sum: i64 = percents.iter().sum();
    let avg = ((sum as f64) / (percents.len() as f64)).round() as i64;
    let min = *percents.iter().min().unwrap_or(&0);
    let max = *percents.iter().max().unwrap_or(&0);
    (avg, max - min)
}

fn build_device(item: &serde_json::Map<String, Value>, default_name: &str) -> Option<AudioDevice> {
    let name = item.get("name").and_then(|v| v.as_str())?.trim().to_string();
    if name.is_empty() {
        return None;
    }
    let props = item.get("properties").and_then(|v| v.as_object());
    let description = item
        .get("description")
        .and_then(|v| v.as_str())
        .filter(|s| !s.is_empty())
        .or_else(|| props.and_then(|p| p.get("node.description")).and_then(|v| v.as_str()))
        .unwrap_or(&name)
        .to_string();
    let kind = classify_kind(&name, &description, props);
    let (volume_percent, balance_diff) = parse_channel_volumes(item.get("volume"));
    let running_state = item
        .get("state")
        .and_then(|v| v.as_str())
        .unwrap_or("UNKNOWN")
        .to_uppercase();
    let mute = item.get("mute").and_then(|v| v.as_bool()).unwrap_or(false);

    Some(AudioDevice {
        is_default: name == default_name,
        name,
        description,
        kind,
        mute,
        volume_percent,
        balance_diff,
        running_state,
    })
}

fn empty_unavailable(err: String) -> AudioState {
    AudioState {
        available: false,
        default_sink: String::new(),
        default_source: String::new(),
        outputs: vec![],
        inputs: vec![],
        streams: vec![],
        error: Some(err),
    }
}

fn probe_audio_internal(include_streams: bool) -> AudioState {
    let (sinks_r, sources_r, def_sink_r, def_src_r, inputs_r) = thread::scope(|s| {
        let t1 = s.spawn(|| run_pactl(&["--format=json", "list", "sinks"]));
        let t2 = s.spawn(|| run_pactl(&["--format=json", "list", "sources"]));
        let t3 = s.spawn(|| run_pactl(&["get-default-sink"]));
        let t4 = s.spawn(|| run_pactl(&["get-default-source"]));
        let t5 = include_streams.then(|| s.spawn(|| run_pactl(&["--format=json", "list", "sink-inputs"])));
        (
            t1.join().unwrap(),
            t2.join().unwrap(),
            t3.join().unwrap(),
            t4.join().unwrap(),
            t5.map(|h| h.join().unwrap())
                .unwrap_or_else(|| (false, String::new(), String::new())),
        )
    });

    if !sinks_r.0 {
        let msg = if !sinks_r.2.trim().is_empty() {
            sinks_r.2.trim().to_string()
        } else {
            "pactl list sinks failed".to_string()
        };
        return empty_unavailable(msg);
    }
    if !sources_r.0 {
        let msg = if !sources_r.2.trim().is_empty() {
            sources_r.2.trim().to_string()
        } else {
            "pactl list sources failed".to_string()
        };
        return empty_unavailable(msg);
    }

    let default_sink = if def_sink_r.0 { def_sink_r.1.trim().to_string() } else { String::new() };
    let default_source = if def_src_r.0 { def_src_r.1.trim().to_string() } else { String::new() };

    let sinks_val: Value = match serde_json::from_str(&sinks_r.1) {
        Ok(v) => v,
        Err(e) => return empty_unavailable(format!("Malformed JSON from pactl list sinks: {e}")),
    };
    let sources_val: Value = match serde_json::from_str(&sources_r.1) {
        Ok(v) => v,
        Err(e) => return empty_unavailable(format!("Malformed JSON from pactl list sources: {e}")),
    };

    let mut outputs = Vec::new();
    let mut sink_index_map: HashMap<i64, String> = HashMap::new();
    if let Some(arr) = sinks_val.as_array() {
        for item in arr {
            if let Some(obj) = item.as_object() {
                if let Some(dev) = build_device(obj, &default_sink) {
                    if let Some(idx) = obj.get("index").and_then(|v| v.as_i64()) {
                        sink_index_map.insert(idx, dev.name.clone());
                    }
                    outputs.push(dev);
                }
            }
        }
    }

    let mut inputs = Vec::new();
    if let Some(arr) = sources_val.as_array() {
        for item in arr {
            if let Some(obj) = item.as_object() {
                let name = obj.get("name").and_then(|v| v.as_str()).unwrap_or("").trim();
                if name.is_empty() || name.ends_with(".monitor") {
                    continue;
                }
                if let Some(dev) = build_device(obj, &default_source) {
                    inputs.push(dev);
                }
            }
        }
    }

    let mut streams = Vec::new();
    if include_streams && inputs_r.0 && !inputs_r.1.trim().is_empty() {
        if let Ok(Value::Array(arr)) = serde_json::from_str::<Value>(&inputs_r.1) {
            for item in arr {
                let Some(obj) = item.as_object() else { continue };
                let index = obj.get("index").and_then(|v| v.as_i64()).unwrap_or(-1);
                let props = obj.get("properties").and_then(|v| v.as_object());
                let name = props
                    .and_then(|p| p.get("media.name"))
                    .and_then(|v| v.as_str())
                    .or_else(|| obj.get("name").and_then(|v| v.as_str()))
                    .unwrap_or("")
                    .to_string();
                let app = props
                    .and_then(|p| p.get("application.name"))
                    .and_then(|v| v.as_str())
                    .or_else(|| props.and_then(|p| p.get("node.name")).and_then(|v| v.as_str()))
                    .unwrap_or("")
                    .to_string();
                let sink = match obj.get("sink") {
                    Some(Value::Number(n)) => n
                        .as_i64()
                        .map(|i| sink_index_map.get(&i).cloned().unwrap_or_else(|| i.to_string()))
                        .unwrap_or_default(),
                    Some(Value::String(s)) => s.clone(),
                    _ => String::new(),
                };
                let (volume, balance_diff) = parse_channel_volumes(obj.get("volume"));
                let mute = obj.get("mute").and_then(|v| v.as_bool()).unwrap_or(false);
                streams.push(AudioStream {
                    index,
                    name,
                    app,
                    sink,
                    volume,
                    mute,
                    balance_diff,
                });
            }
        }
    }

    AudioState {
        available: true,
        default_sink,
        default_source,
        outputs,
        inputs,
        streams,
        error: None,
    }
}

pub(crate) fn probe_audio_state() -> AudioState {
    probe_audio_internal(true)
}

fn probe_audio_devices_only() -> AudioState {
    probe_audio_internal(false)
}

fn validate_node_name(name: &str) -> Result<String, String> {
    let c = name.trim();
    if c.is_empty() {
        return Err("Device node name must be a non-empty string.".to_string());
    }
    if c.chars().all(|ch| ch.is_ascii_digit()) {
        return Err(format!("Device must be addressed by node name, not numeric index ({c})."));
    }
    Ok(c.to_string())
}

fn find_dev<'a>(state: &'a AudioState, is_sink: bool, name: &str) -> Option<&'a AudioDevice> {
    let list = if is_sink { &state.outputs } else { &state.inputs };
    list.iter().find(|d| d.name == name)
}

fn find_stream<'a>(state: &'a AudioState, index: i64) -> Option<&'a AudioStream> {
    state.streams.iter().find(|s| s.index == index)
}

fn parse_stream_index(raw: &str) -> Result<i64, String> {
    raw.trim()
        .parse::<i64>()
        .ok()
        .filter(|&n| n >= 0)
        .ok_or_else(|| format!("Invalid stream index: {raw}"))
}

fn op_stream_volume(index_raw: &str, pct_raw: &str) -> i32 {
    let index = match parse_stream_index(index_raw) {
        Ok(i) => i,
        Err(e) => return emit_json(json!({"ok": false, "before": null, "after": null, "error": e}), false),
    };
    let target_pct = match pct_raw.parse::<f64>() {
        Ok(f) if f.is_finite() => (f.round() as i64).clamp(0, 100),
        _ => return emit_json(json!({"ok": false, "before": null, "after": null, "error": format!("Invalid volume: {pct_raw}")}), false),
    };

    let before_state = probe_audio_state();
    if !before_state.available {
        return emit_json(json!({"ok": false, "before": null, "after": null, "error": before_state.error.unwrap_or_else(|| "Audio daemon unavailable.".into())}), false);
    }
    let Some(before_stream) = find_stream(&before_state, index).cloned() else {
        return emit_json(json!({"ok": false, "before": null, "after": null, "error": format!("Unknown stream index: {index}")}), false);
    };

    let idx_arg = index.to_string();
    let pct_arg = format!("{target_pct}%");
    let (ok, _, stderr) = run_pactl(&["set-sink-input-volume", &idx_arg, &pct_arg]);
    if !ok {
        return emit_json(json!({"ok": false, "before": before_stream, "after": null, "error": stderr.trim()}), false);
    }

    let after_state = probe_audio_state();
    let Some(after_stream) = find_stream(&after_state, index).cloned() else {
        return emit_json(json!({"ok": false, "before": before_stream, "after": null, "error": "Stream vanished during readback."}), false);
    };
    if (after_stream.volume - target_pct).abs() > 1 {
        return emit_json(json!({"ok": false, "before": before_stream, "after": after_stream, "error": format!("Stream volume readback mismatch: expected {target_pct}%, got {}%.", after_stream.volume)}), false);
    }
    emit_json(json!({"ok": true, "before": before_stream, "after": after_stream, "error": null}), true)
}

fn op_stream_mute(index_raw: &str, mode_raw: &str) -> i32 {
    let index = match parse_stream_index(index_raw) {
        Ok(i) => i,
        Err(e) => return emit_json(json!({"ok": false, "before": null, "after": null, "error": e}), false),
    };
    let mute_arg = match mode_raw.trim().to_lowercase().as_str() {
        "1" | "true" | "mute" | "on" => "1",
        "0" | "false" | "unmute" | "off" => "0",
        "toggle" => "toggle",
        other => return emit_json(json!({"ok": false, "before": null, "after": null, "error": format!("Invalid mute mode: {other}")}), false),
    };

    let before_state = probe_audio_state();
    if !before_state.available {
        return emit_json(json!({"ok": false, "before": null, "after": null, "error": before_state.error.unwrap_or_else(|| "Audio daemon unavailable.".into())}), false);
    }
    let Some(before_stream) = find_stream(&before_state, index).cloned() else {
        return emit_json(json!({"ok": false, "before": null, "after": null, "error": format!("Unknown stream index: {index}")}), false);
    };
    let expected_mute = if mute_arg == "toggle" { !before_stream.mute } else { mute_arg == "1" };

    let idx_arg = index.to_string();
    let (ok, _, stderr) = run_pactl(&["set-sink-input-mute", &idx_arg, mute_arg]);
    if !ok {
        return emit_json(json!({"ok": false, "before": before_stream, "after": null, "error": stderr.trim()}), false);
    }

    let after_state = probe_audio_state();
    let Some(after_stream) = find_stream(&after_state, index).cloned() else {
        return emit_json(json!({"ok": false, "before": before_stream, "after": null, "error": "Stream vanished during readback."}), false);
    };
    if after_stream.mute != expected_mute {
        return emit_json(json!({"ok": false, "before": before_stream, "after": after_stream, "error": "Stream mute readback mismatch."}), false);
    }
    emit_json(json!({"ok": true, "before": before_stream, "after": after_stream, "error": null}), true)
}

fn emit_json(v: Value, ok: bool) -> i32 {
    println!("{v}");
    if ok { 0 } else { 1 }
}

fn op_volume(is_sink: bool, name_raw: &str, pct_raw: &str) -> i32 {
    let node_name = match validate_node_name(name_raw) {
        Ok(n) => n,
        Err(e) => return emit_json(json!({"ok": false, "before": null, "after": null, "error": e}), false),
    };
    let target_pct = match pct_raw.parse::<f64>() {
        Ok(f) if f.is_finite() => (f.round() as i64).clamp(0, 100),
        _ => return emit_json(json!({"ok": false, "before": null, "after": null, "error": format!("Invalid volume: {pct_raw}")}), false),
    };

    let before_state = probe_audio_devices_only();
    if !before_state.available {
        return emit_json(json!({"ok": false, "before": null, "after": null, "error": before_state.error.unwrap_or_else(|| "Audio daemon unavailable.".into())}), false);
    }
    let Some(before_dev) = find_dev(&before_state, is_sink, &node_name).cloned() else {
        let kind = if is_sink { "sink" } else { "source" };
        return emit_json(json!({"ok": false, "before": null, "after": null, "error": format!("Unknown {kind}: {node_name}")}), false);
    };

    let cmd = if is_sink { "set-sink-volume" } else { "set-source-volume" };
    let pct_arg = format!("{target_pct}%");
    let (ok, _, stderr) = run_pactl(&[cmd, &node_name, &pct_arg]);
    if !ok {
        return emit_json(json!({"ok": false, "before": before_dev, "after": null, "error": stderr.trim()}), false);
    }

    let after_state = probe_audio_devices_only();
    let Some(after_dev) = find_dev(&after_state, is_sink, &node_name).cloned() else {
        return emit_json(json!({"ok": false, "before": before_dev, "after": null, "error": "Device vanished during readback."}), false);
    };
    if after_dev.volume_percent != target_pct {
        return emit_json(json!({"ok": false, "before": before_dev, "after": after_dev, "error": format!("Volume readback mismatch: expected {target_pct}%, got {}%.", after_dev.volume_percent)}), false);
    }
    emit_json(json!({"ok": true, "before": before_dev, "after": after_dev, "error": null}), true)
}

fn op_mute(is_sink: bool, name_raw: &str, mode_raw: &str) -> i32 {
    let node_name = match validate_node_name(name_raw) {
        Ok(n) => n,
        Err(e) => return emit_json(json!({"ok": false, "before": null, "after": null, "error": e}), false),
    };
    let mute_arg = match mode_raw.trim().to_lowercase().as_str() {
        "1" | "true" | "mute" | "on" => "1",
        "0" | "false" | "unmute" | "off" => "0",
        "toggle" => "toggle",
        other => return emit_json(json!({"ok": false, "before": null, "after": null, "error": format!("Invalid mute mode: {other}")}), false),
    };

    let before_state = probe_audio_devices_only();
    if !before_state.available {
        return emit_json(json!({"ok": false, "before": null, "after": null, "error": before_state.error.unwrap_or_else(|| "Audio daemon unavailable.".into())}), false);
    }
    let Some(before_dev) = find_dev(&before_state, is_sink, &node_name).cloned() else {
        return emit_json(json!({"ok": false, "before": null, "after": null, "error": format!("Unknown device: {node_name}")}), false);
    };
    let expected_mute = if mute_arg == "toggle" { !before_dev.mute } else { mute_arg == "1" };

    let cmd = if is_sink { "set-sink-mute" } else { "set-source-mute" };
    let (ok, _, stderr) = run_pactl(&[cmd, &node_name, mute_arg]);
    if !ok {
        return emit_json(json!({"ok": false, "before": before_dev, "after": null, "error": stderr.trim()}), false);
    }

    let after_state = probe_audio_devices_only();
    let Some(after_dev) = find_dev(&after_state, is_sink, &node_name).cloned() else {
        return emit_json(json!({"ok": false, "before": before_dev, "after": null, "error": "Device vanished during readback."}), false);
    };
    if after_dev.mute != expected_mute {
        return emit_json(json!({"ok": false, "before": before_dev, "after": after_dev, "error": "Mute readback mismatch."}), false);
    }
    emit_json(json!({"ok": true, "before": before_dev, "after": after_dev, "error": null}), true)
}

fn op_default(is_sink: bool, name_raw: &str) -> i32 {
    let node_name = match validate_node_name(name_raw) {
        Ok(n) => n,
        Err(e) => return emit_json(json!({"ok": false, "before": null, "after": null, "error": e}), false),
    };
    let before_state = probe_audio_devices_only();
    if !before_state.available {
        return emit_json(json!({"ok": false, "before": null, "after": null, "error": before_state.error.unwrap_or_else(|| "Audio daemon unavailable.".into())}), false);
    }
    let Some(before_dev) = find_dev(&before_state, is_sink, &node_name).cloned() else {
        return emit_json(json!({"ok": false, "before": null, "after": null, "error": format!("Unknown device: {node_name}")}), false);
    };
    let def_key = if is_sink { "default_sink" } else { "default_source" };
    let before_def = if is_sink { &before_state.default_sink } else { &before_state.default_source };
    let before_info = json!({ def_key: before_def, "device": before_dev });

    let cmd = if is_sink { "set-default-sink" } else { "set-default-source" };
    let (ok, _, stderr) = run_pactl(&[cmd, &node_name]);
    if !ok {
        return emit_json(json!({"ok": false, "before": before_info, "after": null, "error": stderr.trim()}), false);
    }

    let after_state = probe_audio_devices_only();
    let Some(after_dev) = find_dev(&after_state, is_sink, &node_name).cloned() else {
        return emit_json(json!({"ok": false, "before": before_info, "after": null, "error": "Device vanished during readback."}), false);
    };
    let after_def = if is_sink { &after_state.default_sink } else { &after_state.default_source };
    let after_info = json!({ def_key: after_def, "device": after_dev });
    if after_def != &node_name || !after_dev.is_default {
        return emit_json(json!({"ok": false, "before": before_info, "after": after_info, "error": "Default device readback mismatch."}), false);
    }
    emit_json(json!({"ok": true, "before": before_info, "after": after_info, "error": null}), true)
}

pub fn cmd_audio(args: &[String]) -> i32 {
    let sub = args.first().map(|s| s.as_str()).unwrap_or("state");
    match sub {
        "state" => {
            let state = probe_audio_state();
            match serde_json::to_string(&state) {
                Ok(j) => {
                    println!("{j}");
                    0 // AudioService parses JSON even when available=false
                }
                Err(e) => {
                    eprintln!("Failed to serialize audio state: {e}");
                    1
                }
            }
        }
        "meter" => crate::audio_meter::cmd_audio_meter(&args[1..]),
        "sink-volume" if args.len() >= 3 => op_volume(true, &args[1], &args[2]),
        "source-volume" if args.len() >= 3 => op_volume(false, &args[1], &args[2]),
        "sink-mute" if args.len() >= 3 => op_mute(true, &args[1], &args[2]),
        "source-mute" if args.len() >= 3 => op_mute(false, &args[1], &args[2]),
        "stream-volume" if args.len() >= 3 => op_stream_volume(&args[1], &args[2]),
        "stream-mute" if args.len() >= 3 => op_stream_mute(&args[1], &args[2]),
        "default-sink" if args.len() >= 2 => op_default(true, &args[1]),
        "default-source" if args.len() >= 2 => op_default(false, &args[1]),
        _ => {
            eprintln!("Usage: hyprdeck-qs-helper audio <state|meter|sink-volume|source-volume|sink-mute|source-mute|stream-volume|stream-mute|default-sink|default-source> ...");
            2
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn classifies_device_kinds_and_channels() {
        assert_eq!(classify_kind("bluez_output.AA_BB", "Headphones", None), "bluez");
        assert_eq!(classify_kind("alsa_output.pci-0.hdmi-stereo", "HDMI Audio", None), "hdmi");
        assert_eq!(classify_kind("alsa_output.pci-0.analog-stereo", "Speakers", None), "alsa");
        assert_eq!(classify_kind("virtual_sink", "Null", None), "other");

        let vol = json!({
            "front-left": { "value": 32768, "value_percent": "50%" },
            "front-right": { "value": 39321, "value_percent": "60%" }
        });
        assert_eq!(parse_channel_volumes(Some(&vol)), (55, 10));
    }

    #[test]
    fn builds_device_and_validates_node_name() {
        let item = json!({
            "name": "alsa_output.test",
            "description": "Test Speakers",
            "mute": false,
            "state": "running",
            "volume": { "mono": { "value_percent": "75%" } }
        });
        let dev = build_device(item.as_object().unwrap(), "alsa_output.test").unwrap();
        assert!(dev.is_default);
        assert_eq!(dev.volume_percent, 75);
        assert_eq!(dev.running_state, "RUNNING");

        assert!(validate_node_name("42").is_err());
        assert!(validate_node_name("  ").is_err());
        assert_eq!(validate_node_name(" alsa_output.test ").unwrap(), "alsa_output.test");

        assert_eq!(parse_stream_index("42").unwrap(), 42);
        assert!(parse_stream_index("-1").is_err());
        assert!(parse_stream_index("abc").is_err());
    }
}
