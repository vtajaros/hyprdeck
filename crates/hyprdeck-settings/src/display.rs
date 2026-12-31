//! Display monitor probing (`hyprctl monitors all -j`), clean-scale math, brightness probing,
//! validation, Lua `hl.monitor(...)` generation, and confirm-or-revert apply flow.

use crate::state::{parse_lua_literal, tokenize_lua_table};
use hyprdeck_core::confirm_flow::{
    apply_sections_with_confirm_flow, confirm_flow_changes, revert_flow_changes,
};
use hyprdeck_core::constants::{MONITORS_SECTION_NAME, OVERRIDES_FILENAME, SHA256_ABSENT};
use hyprdeck_core::env::EnvMap;
use hyprdeck_core::fs_safe::{pid_alive, sha256_file};
use hyprdeck_core::include_block::has_include;
use hyprdeck_core::live_cmd::run_live_cmd;
use hyprdeck_core::lua_encode::{encode_lua_string, format_lua_float};
use hyprdeck_core::overrides::parse_sections;
use hyprdeck_core::revert_guard::load_active_handle;
use hyprdeck_keybinds::discovery::discover_config;
use regex::Regex;
use serde::Serialize;
use serde_json::{json, Map, Value};
use std::collections::{BTreeMap, HashMap, HashSet};
use std::fs;
use std::path::Path;
use std::sync::OnceLock;
use std::time::Duration;

const PRESET_SCALES: &[f64] = &[0.5, 0.75, 1.0, 1.25, 1.5, 1.6, 1.75, 2.0, 2.25, 2.5, 3.0];

fn mode_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"^(\d+)x(\d+)@([0-9]+(?:\.[0-9]+)?)(?:[Hh][Zz])?$").unwrap())
}

fn pos_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"^-?\d+x-?\d+$").unwrap())
}

fn monitor_call_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"hl\.monitor\s*\(\s*\{").unwrap())
}

pub fn is_clean_scale(width: i64, height: i64, scale: f64) -> bool {
    if width <= 0 || height <= 0 || scale <= 0.0 || !scale.is_finite() {
        return false;
    }
    let denom = (scale * 10000.0).round() as i64;
    if denom <= 0 {
        return false;
    }
    (width * 10000) % denom == 0 && (height * 10000) % denom == 0
}

pub fn build_scale_options(width: i64, height: i64, current_scale: f64) -> Vec<Value> {
    let mut candidates: Vec<f64> = PRESET_SCALES.to_vec();
    if current_scale > 0.0 && current_scale.is_finite() {
        let cur = (current_scale * 10000.0).round() / 10000.0;
        if !candidates.iter().any(|c| (c - cur).abs() < 1e-6) {
            candidates.push(cur);
        }
    }
    candidates.sort_by(|a, b| a.partial_cmp(b).unwrap_or(std::cmp::Ordering::Equal));
    candidates
        .into_iter()
        .map(|s| {
            let clean = is_clean_scale(width, height, s);
            let label = format!("{s}x");
            json!({
                "scale": s,
                "label": label,
                "clean": clean,
                "warning": if clean { Value::Null } else { json!("fractional: may blur") },
            })
        })
        .collect()
}

pub fn normalize_mode_str(mode: &str) -> String {
    let mut s = mode.trim().to_string();
    if s.to_lowercase().ends_with("hz") {
        s.truncate(s.len() - 2);
        s = s.trim().to_string();
    }
    s
}

pub fn mode_matches_available(candidate: &str, available_modes: &[String]) -> Option<String> {
    let norm_cand = normalize_mode_str(candidate);
    if norm_cand.is_empty() {
        return None;
    }
    for avail in available_modes {
        let norm_avail = normalize_mode_str(avail);
        if norm_cand == norm_avail {
            return Some(norm_avail);
        }
    }
    let caps = mode_re().captures(&norm_cand)?;
    let cw: i64 = caps[1].parse().ok()?;
    let ch: i64 = caps[2].parse().ok()?;
    let cr: f64 = caps[3].parse().ok()?;
    for avail in available_modes {
        let norm_avail = normalize_mode_str(avail);
        if let Some(acaps) = mode_re().captures(&norm_avail) {
            let aw: i64 = acaps[1].parse().unwrap_or(0);
            let ah: i64 = acaps[2].parse().unwrap_or(0);
            let ar: f64 = acaps[3].parse().unwrap_or(0.0);
            if cw == aw && ch == ah && (cr - ar).abs() < 0.05 {
                return Some(norm_avail);
            }
        }
    }
    None
}

#[derive(Debug, Clone, Serialize)]
pub struct MonitorOutput {
    pub id: i64,
    pub name: String,
    pub description: String,
    pub make: String,
    pub model: String,
    pub serial: String,
    pub width: i64,
    pub height: i64,
    pub refresh_rate: f64,
    pub current_mode: String,
    pub available_modes: Vec<String>,
    pub x: i64,
    pub y: i64,
    pub position: String,
    pub scale: f64,
    pub scale_clean: bool,
    pub scale_warning: Option<String>,
    pub scale_options: Vec<Value>,
    pub transform: i64,
    pub vrr: i64,
    pub disabled: bool,
    pub mirror_of: String,
    pub color_management_preset: String,
    pub vrr_capable: bool,
    pub hdr_capable: bool,
    pub focused: bool,
    pub reserved: Vec<i64>,
}

fn normalize_vrr(v: Option<&Value>) -> i64 {
    match v {
        Some(Value::Bool(b)) => i64::from(*b),
        Some(Value::Number(n)) => n.as_i64().unwrap_or(0).clamp(0, 3),
        _ => 0,
    }
}

pub fn parse_monitors_json(raw_list: &[Value]) -> Vec<MonitorOutput> {
    let mut id_to_name: HashMap<String, String> = HashMap::new();
    for item in raw_list {
        if let Some(obj) = item.as_object() {
            let name = obj
                .get("name")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .trim();
            if !name.is_empty() {
                if let Some(id) = obj.get("id").and_then(|v| v.as_i64()) {
                    id_to_name.insert(id.to_string(), name.to_string());
                }
            }
        }
    }

    let mut out = Vec::new();
    for item in raw_list {
        let Some(obj) = item.as_object() else { continue };
        let name = obj
            .get("name")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .trim()
            .to_string();
        if name.is_empty() {
            continue;
        }
        let width = obj.get("width").and_then(|v| v.as_i64()).unwrap_or(0);
        let height = obj.get("height").and_then(|v| v.as_i64()).unwrap_or(0);
        let refresh = ((obj
            .get("refreshRate")
            .and_then(|v| v.as_f64())
            .unwrap_or(0.0))
            * 1000.0)
            .round()
            / 1000.0;
        let avail: Vec<String> = obj
            .get("availableModes")
            .and_then(|v| v.as_array())
            .map(|arr| {
                arr.iter()
                    .filter_map(|v| v.as_str())
                    .map(|s| s.trim().to_string())
                    .filter(|s| !s.is_empty())
                    .collect()
            })
            .unwrap_or_default();
        let x = obj.get("x").and_then(|v| v.as_i64()).unwrap_or(0);
        let y = obj.get("y").and_then(|v| v.as_i64()).unwrap_or(0);
        let scale = ((obj.get("scale").and_then(|v| v.as_f64()).unwrap_or(1.0)) * 10000.0).round()
            / 10000.0;
        let (current_mode, scale_clean, eff_w, eff_h) = if width > 0 && height > 0 {
            let raw_mode = format!("{width}x{height}@{refresh:.2}");
            let cm = if !avail.is_empty() {
                mode_matches_available(&raw_mode, &avail).unwrap_or(raw_mode)
            } else {
                raw_mode
            };
            (cm, is_clean_scale(width, height, scale), width, height)
        } else {
            let cm = avail
                .first()
                .cloned()
                .unwrap_or_else(|| "preferred".to_string());
            (cm, true, 1920, 1080)
        };
        let mirror_raw = obj.get("mirrorOf").and_then(|v| v.as_str()).unwrap_or("none");
        let mirror_of = if mirror_raw.is_empty() || mirror_raw == "none" {
            String::new()
        } else {
            id_to_name
                .get(mirror_raw)
                .cloned()
                .unwrap_or_else(|| mirror_raw.to_string())
        };
        let vrr = normalize_vrr(obj.get("vrr"));
        let color_preset = obj
            .get("colorManagementPreset")
            .and_then(|v| v.as_str())
            .unwrap_or("srgb")
            .to_string();
        let hw = obj.get("hardwareDetails").and_then(|v| v.as_object());
        let vrr_capable = vrr > 0
            || hw
                .and_then(|h| h.get("vrrCapable").and_then(|v| v.as_bool()))
                .or_else(|| obj.get("vrrCapable").and_then(|v| v.as_bool()))
                .unwrap_or(false);
        let hdr_capable = color_preset.to_lowercase().contains("hdr")
            || hw
                .and_then(|h| h.get("hdr").and_then(|v| v.as_bool()))
                .or_else(|| obj.get("hdrCapable").and_then(|v| v.as_bool()))
                .unwrap_or(false);
        let reserved: Vec<i64> = obj
            .get("reserved")
            .and_then(|v| v.as_array())
            .map(|a| a.iter().filter_map(|x| x.as_i64()).collect())
            .unwrap_or_default();

        out.push(MonitorOutput {
            id: obj.get("id").and_then(|v| v.as_i64()).unwrap_or(0),
            name,
            description: obj
                .get("description")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .to_string(),
            make: obj
                .get("make")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .to_string(),
            model: obj
                .get("model")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .to_string(),
            serial: obj
                .get("serial")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .to_string(),
            width,
            height,
            refresh_rate: refresh,
            current_mode,
            available_modes: avail,
            x,
            y,
            position: format!("{x}x{y}"),
            scale,
            scale_clean,
            scale_warning: if scale_clean {
                None
            } else {
                Some("fractional: may blur".to_string())
            },
            scale_options: build_scale_options(eff_w, eff_h, scale),
            transform: obj.get("transform").and_then(|v| v.as_i64()).unwrap_or(0),
            vrr,
            disabled: obj
                .get("disabled")
                .and_then(|v| v.as_bool())
                .unwrap_or(false),
            mirror_of,
            color_management_preset: color_preset,
            vrr_capable,
            hdr_capable,
            focused: obj
                .get("focused")
                .and_then(|v| v.as_bool())
                .unwrap_or(false),
            reserved,
        });
    }
    out
}

pub fn probe_monitors(env: &EnvMap) -> Result<Vec<MonitorOutput>, String> {
    if let Some(fixture) = env.get_hyprdeck("SETTINGS_MONITORS_FIXTURE") {
        let p = env.expand_and_abspath(&fixture);
        let raw = fs::read_to_string(&p).map_err(|e| format!("Fixture read failed: {e}"))?;
        let val: Value = serde_json::from_str(&raw).map_err(|e| e.to_string())?;
        let arr = val
            .as_array()
            .ok_or_else(|| "Monitors fixture must be a JSON array".to_string())?;
        return Ok(parse_monitors_json(arr));
    }
    let res = run_live_cmd(&["hyprctl", "monitors", "all", "-j"], Duration::from_secs(5), None);
    if !res.ok {
        return Err(if !res.err.trim().is_empty() {
            res.err.trim().to_string()
        } else {
            format!("hyprctl monitors all -j failed (rc={})", res.rc)
        });
    }
    let val: Value = serde_json::from_str(&res.out).map_err(|e| e.to_string())?;
    let arr = val
        .as_array()
        .ok_or_else(|| "hyprctl monitors output is not a JSON array".to_string())?;
    Ok(parse_monitors_json(arr))
}

pub fn extract_monitors_overrides(overrides_text: &str) -> Result<BTreeMap<String, Value>, String> {
    let mut out = BTreeMap::new();
    let sections = parse_sections(overrides_text)?;
    let Some(body) = sections.get(MONITORS_SECTION_NAME) else {
        return Ok(out);
    };
    let mut search_start = 0usize;
    while let Some(m) = monitor_call_re().find_at(body, search_start) {
        let brace_pos = m.end() - 1;
        let tokens = tokenize_lua_table(&body[brace_pos..]);
        if let Ok((Value::Object(map), _)) = parse_lua_literal(&tokens, 0) {
            if let Some(name) = map.get("output").and_then(|v| v.as_str()) {
                out.insert(name.to_string(), Value::Object(map));
            }
        }
        search_start = m.end();
    }
    Ok(out)
}

fn read_brightness_state() -> Value {
    let bl_root = Path::new("/sys/class/backlight");
    if let Ok(rd) = fs::read_dir(bl_root) {
        let mut entries: Vec<_> = rd.filter_map(|e| e.ok()).collect();
        entries.sort_by_key(|e| e.file_name());
        for entry in entries {
            let p = entry.path();
            let cur = fs::read_to_string(p.join("brightness"))
                .ok()
                .and_then(|s| s.trim().parse::<f64>().ok());
            let max = fs::read_to_string(p.join("max_brightness"))
                .ok()
                .and_then(|s| s.trim().parse::<f64>().ok());
            if let (Some(c), Some(m)) = (cur, max) {
                if m > 0.0 {
                    let pct = ((c / m) * 100.0).round() as i64;
                    return json!({
                        "available": true,
                        "backend": "backlight",
                        "device": entry.file_name().to_string_lossy(),
                        "percent": pct.clamp(0, 100),
                        "min_percent": 5,
                    });
                }
            }
        }
    }
    json!({"available": false, "backend": null, "percent": null, "min_percent": 5})
}

pub fn get_display_state(
    config_dir: Option<&Path>,
    entrypoint: Option<&Path>,
    no_live: bool,
    state_dir: Option<&Path>,
    env: &EnvMap,
) -> Result<Value, String> {
    let disc = discover_config(config_dir, entrypoint, no_live, env)?;
    let abs_cfg = Path::new(&disc.environment.config_dir);
    let abs_entry = Path::new(&disc.environment.entrypoint);
    let ov_path = abs_cfg.join(OVERRIDES_FILENAME);

    let include_installed = if abs_entry.is_file()
        && abs_entry.to_string_lossy().to_lowercase().ends_with(".lua")
    {
        fs::read_to_string(abs_entry)
            .ok()
            .and_then(|s| has_include(&s).ok())
            .unwrap_or(false)
    } else {
        false
    };

    let ov_present = ov_path.is_file();
    let ov_sha = if ov_present {
        sha256_file(&ov_path).unwrap_or_else(|_| SHA256_ABSENT.to_string())
    } else {
        SHA256_ABSENT.to_string()
    };
    let monitor_overrides = if ov_present {
        fs::read_to_string(&ov_path)
            .ok()
            .and_then(|s| extract_monitors_overrides(&s).ok())
            .unwrap_or_default()
    } else {
        BTreeMap::new()
    };

    let (outputs, outputs_error) = if no_live && env.get_hyprdeck("MONITORS_JSON").is_none() {
        (Vec::new(), Value::Null)
    } else {
        match probe_monitors(env) {
            Ok(o) => (o, Value::Null),
            Err(e) => (Vec::new(), json!(e)),
        }
    };

    let mut active_guard = Value::Null;
    if let Some((handle, rec)) = load_active_handle(state_dir, env) {
        if handle.pid > 0 && pid_alive(handle.pid) && !Path::new(&handle.confirm_path).exists() {
            active_guard = json!({
                "plan_path": handle.plan_path,
                "pid": handle.pid,
                "watchdog_pid": handle.pid,
                "deadline_epoch": rec.deadline_epoch,
                "timeout_seconds": rec.timeout_seconds,
            });
        }
    }

    Ok(json!({
        "config_dir": disc.environment.config_dir,
        "entrypoint": disc.environment.entrypoint,
        "include_installed": include_installed,
        "overrides_path": ov_path.to_string_lossy(),
        "overrides_present": ov_present,
        "overrides_sha256": ov_sha,
        "outputs": outputs,
        "outputs_error": outputs_error,
        "monitor_overrides": monitor_overrides,
        "brightness": read_brightness_state(),
        "active_guard": active_guard,
    }))
}

#[derive(Debug, Clone, Serialize)]
pub struct MonitorRuleSpec {
    pub output: String,
    pub disabled: bool,
    pub mode: String,
    pub position: String,
    pub scale: f64,
    pub transform: i64,
    pub vrr: i64,
    pub mirror_of: String,
}

fn coerce_changes_list(changes: &Value) -> Vec<Map<String, Value>> {
    match changes {
        Value::Array(arr) => arr.iter().filter_map(|v| v.as_object().cloned()).collect(),
        Value::Object(map) => {
            if let Some(arr) = map.get("monitors").and_then(|v| v.as_array()) {
                return arr.iter().filter_map(|v| v.as_object().cloned()).collect();
            }
            if map.contains_key("output") {
                return vec![map.clone()];
            }
            let mut out = Vec::new();
            for (k, v) in map {
                if let Some(obj) = v.as_object() {
                    let mut item = obj.clone();
                    item.entry("output").or_insert_with(|| json!(k));
                    out.push(item);
                }
            }
            out
        }
        _ => Vec::new(),
    }
}

pub fn validate_display_changes(
    changes: &Value,
    current_outputs: &[MonitorOutput],
) -> (Vec<MonitorRuleSpec>, Vec<String>) {
    let items = coerce_changes_list(changes);
    if items.is_empty() {
        return (
            Vec::new(),
            vec!["At least one monitor configuration entry is required.".to_string()],
        );
    }

    let current_by_name: HashMap<&str, &MonitorOutput> = current_outputs
        .iter()
        .map(|o| (o.name.as_str(), o))
        .collect();
    let mut errors = Vec::new();
    let mut seen = HashSet::new();
    let mut changed_specs: BTreeMap<String, MonitorRuleSpec> = BTreeMap::new();

    for item in items {
        let Some(name) = item
            .get("output")
            .and_then(|v| v.as_str())
            .map(|s| s.trim())
            .filter(|s| !s.is_empty())
        else {
            errors.push("Each monitor rule must specify a non-empty 'output' name.".to_string());
            continue;
        };
        if !seen.insert(name.to_string()) {
            errors.push(format!("Duplicate monitor rule for output {name:?}."));
            continue;
        }
        let Some(&info) = current_by_name.get(name) else {
            errors.push(format!("Unknown output {name:?}."));
            continue;
        };

        let disabled = match item.get("disabled") {
            None => info.disabled,
            Some(Value::Bool(b)) => *b,
            Some(_) => {
                errors.push(format!("Output {name:?}: 'disabled' must be a boolean."));
                continue;
            }
        };

        let mut mode_raw = match item.get("mode") {
            None => {
                if !info.disabled && !info.current_mode.is_empty() {
                    info.current_mode.clone()
                } else if let Some(first) = info.available_modes.first() {
                    normalize_mode_str(first)
                } else {
                    "preferred".to_string()
                }
            }
            Some(Value::String(s)) => normalize_mode_str(s),
            Some(_) => {
                errors.push(format!("Output {name:?}: 'mode' must be a string."));
                continue;
            }
        };
        if !disabled
            && mode_raw != "preferred"
            && mode_raw != "highres"
            && mode_raw != "highrr"
            && !info.available_modes.is_empty()
        {
            if let Some(canon) = mode_matches_available(&mode_raw, &info.available_modes) {
                mode_raw = canon;
            } else {
                errors.push(format!(
                    "Output {name:?}: mode {mode_raw:?} is not in available modes."
                ));
                continue;
            }
        }

        let pos = match item.get("position") {
            None => {
                if info.position.is_empty() {
                    "0x0".to_string()
                } else {
                    info.position.clone()
                }
            }
            Some(Value::String(s)) if pos_re().is_match(s.trim()) => s.trim().to_string(),
            Some(other) => {
                errors.push(format!(
                    "Output {name:?}: invalid position {other} (expected '<x>x<y>')."
                ));
                continue;
            }
        };

        let scale_val = match item.get("scale") {
            None => info.scale,
            Some(v) if !v.is_boolean() => match v.as_f64() {
                Some(f) if f.is_finite() && (0.25..=4.0).contains(&f) => {
                    (f * 10000.0).round() / 10000.0
                }
                _ => {
                    errors.push(format!(
                        "Output {name:?}: scale out of supported range [0.25, 4.0]."
                    ));
                    continue;
                }
            },
            Some(_) => {
                errors.push(format!("Output {name:?}: 'scale' must be a number."));
                continue;
            }
        };

        let transform = match item.get("transform") {
            None => info.transform,
            Some(v) if !v.is_boolean() => match v.as_i64() {
                Some(t) if (0..=7).contains(&t) => t,
                _ => {
                    errors.push(format!(
                        "Output {name:?}: transform must be an integer in 0..7."
                    ));
                    continue;
                }
            },
            Some(_) => {
                errors.push(format!("Output {name:?}: transform must be an integer."));
                continue;
            }
        };

        let vrr = match item.get("vrr") {
            None => info.vrr,
            Some(Value::Bool(b)) => i64::from(*b),
            Some(v) => match v.as_i64() {
                Some(n) if (0..=3).contains(&n) => n,
                _ => {
                    errors.push(format!("Output {name:?}: vrr must be 0..3."));
                    continue;
                }
            },
        };
        if !disabled && vrr > 0 && !info.vrr_capable {
            errors.push(format!("Output {name:?}: monitor does not report VRR capability."));
            continue;
        }

        let mirror_field = item.get("mirror_of").or_else(|| item.get("mirror"));
        let mirror_of = if disabled {
            String::new()
        } else {
            match mirror_field {
                None => info.mirror_of.clone(),
                Some(Value::Null) => String::new(),
                Some(Value::String(s)) => {
                    let t = s.trim();
                    if t.is_empty() || t.eq_ignore_ascii_case("none") {
                        String::new()
                    } else {
                        t.to_string()
                    }
                }
                Some(_) => {
                    errors.push(format!("Output {name:?}: 'mirror_of' must be a string or null."));
                    continue;
                }
            }
        };
        if !mirror_of.is_empty() && mirror_of == name {
            errors.push(format!("Output {name:?}: cannot mirror itself."));
            continue;
        }
        if !mirror_of.is_empty() && !current_by_name.contains_key(mirror_of.as_str()) {
            errors.push(format!(
                "Output {name:?}: unknown mirror target {mirror_of:?}."
            ));
            continue;
        }

        changed_specs.insert(
            name.to_string(),
            MonitorRuleSpec {
                output: name.to_string(),
                disabled,
                mode: mode_raw,
                position: pos,
                scale: scale_val,
                transform,
                vrr,
                mirror_of,
            },
        );
    }

    if !errors.is_empty() {
        return (Vec::new(), errors);
    }

    // Refuse disabling ALL connected monitors, mirroring disabled outputs, or mirror cycles.
    let mut eff_disabled: HashMap<&str, bool> = HashMap::new();
    let mut eff_mirror: HashMap<&str, &str> = HashMap::new();
    let mut active_count = 0usize;
    for o in current_outputs {
        let is_disabled = changed_specs
            .get(&o.name)
            .map(|s| s.disabled)
            .unwrap_or(o.disabled);
        let mir = changed_specs
            .get(&o.name)
            .map(|s| s.mirror_of.as_str())
            .unwrap_or(o.mirror_of.as_str());
        eff_disabled.insert(o.name.as_str(), is_disabled);
        eff_mirror.insert(o.name.as_str(), mir);
        if !is_disabled {
            active_count += 1;
        }
    }
    if active_count == 0 {
        return (
            Vec::new(),
            vec!["Cannot disable all monitors; at least one output must remain enabled.".to_string()],
        );
    }
    for (out_name, &target_name) in &eff_mirror {
        if target_name.is_empty() || *eff_disabled.get(out_name).unwrap_or(&false) {
            continue;
        }
        if *eff_disabled.get(target_name).unwrap_or(&false) {
            errors.push(format!(
                "Output {out_name:?}: cannot mirror disabled output {target_name:?}."
            ));
            continue;
        }
        if let Some(&target_mirror) = eff_mirror.get(target_name) {
            if !target_mirror.is_empty() {
                errors.push(format!(
                    "Output {out_name:?}: mirror chain/cycle detected ({out_name} -> {target_name} -> {target_mirror})."
                ));
            }
        }
    }
    if !errors.is_empty() {
        return (Vec::new(), errors);
    }

    (changed_specs.into_values().collect(), Vec::new())
}

pub fn render_monitors_section(rules: &[MonitorRuleSpec]) -> Result<String, String> {
    let mut lines = Vec::with_capacity(rules.len());
    for r in rules {
        let out_lit = encode_lua_string(&r.output, false)?;
        if r.disabled {
            lines.push(format!("hl.monitor({{ output = {out_lit}, disabled = true }})"));
        } else {
            let mode_lit = encode_lua_string(&r.mode, false)?;
            let pos_lit = encode_lua_string(&r.position, false)?;
            let scale_lit = format_lua_float(r.scale)?;
            let mut fields = vec![
                format!("output = {out_lit}"),
                format!("mode = {mode_lit}"),
                format!("position = {pos_lit}"),
                format!("scale = {scale_lit}"),
            ];
            if r.transform != 0 {
                fields.push(format!("transform = {}", r.transform));
            }
            if r.vrr != 0 {
                fields.push(format!("vrr = {}", r.vrr));
            }
            if !r.mirror_of.is_empty() {
                fields.push(format!(
                    "mirror = {}",
                    encode_lua_string(&r.mirror_of, false)?
                ));
            }
            lines.push(format!("hl.monitor({{ {} }})", fields.join(", ")));
        }
    }
    Ok(lines.join("\n"))
}

#[allow(clippy::too_many_arguments)]
pub fn apply_display_changes(
    changes: &Value,
    config_dir: &Path,
    entrypoint: &Path,
    expected_sha256: &str,
    timeout_seconds: f64,
    watch_pid: Option<i32>,
    reload_mode: &str,
    backup_dir: Option<&Path>,
    state_dir: Option<&Path>,
    env: &EnvMap,
    dry_run: bool,
) -> Value {
    let current_outputs = match probe_monitors(env) {
        Ok(o) => o,
        Err(e) => {
            return json!({
                "applied": false,
                "errors": [format!("Failed probing monitors: {e}")],
                "timeout_seconds": timeout_seconds,
            });
        }
    };
    let (rules, errs) = validate_display_changes(changes, &current_outputs);
    if !errs.is_empty() {
        return json!({
            "applied": false,
            "errors": errs,
            "timeout_seconds": timeout_seconds,
        });
    }

    // Merge validated rules with existing monitor overrides in hks-overrides.lua so
    // untouched monitors are preserved instead of clobbered.
    let ov_path = config_dir.join(OVERRIDES_FILENAME);
    let existing_overrides = fs::read_to_string(&ov_path)
        .ok()
        .and_then(|s| extract_monitors_overrides(&s).ok())
        .unwrap_or_default();
    let mut merged_by_output: BTreeMap<String, MonitorRuleSpec> = BTreeMap::new();
    for (out_name, val) in &existing_overrides {
        let Some(obj) = val.as_object() else { continue };
        merged_by_output.insert(
            out_name.clone(),
            MonitorRuleSpec {
                output: out_name.clone(),
                disabled: obj.get("disabled").and_then(|v| v.as_bool()).unwrap_or(false),
                mode: obj
                    .get("mode")
                    .and_then(|v| v.as_str())
                    .unwrap_or("preferred")
                    .to_string(),
                position: obj
                    .get("position")
                    .and_then(|v| v.as_str())
                    .unwrap_or("0x0")
                    .to_string(),
                scale: obj.get("scale").and_then(|v| v.as_f64()).unwrap_or(1.0),
                transform: obj.get("transform").and_then(|v| v.as_i64()).unwrap_or(0),
                vrr: obj.get("vrr").and_then(|v| v.as_i64()).unwrap_or(0),
                mirror_of: obj
                    .get("mirror")
                    .or_else(|| obj.get("mirror_of"))
                    .and_then(|v| v.as_str())
                    .unwrap_or("")
                    .to_string(),
            },
        );
    }
    for r in &rules {
        merged_by_output.insert(r.output.clone(), r.clone());
    }
    let merged_rules: Vec<MonitorRuleSpec> = merged_by_output.into_values().collect();

    let body = match render_monitors_section(&merged_rules) {
        Ok(b) => b,
        Err(e) => {
            return json!({
                "applied": false,
                "errors": [e],
                "timeout_seconds": timeout_seconds,
            });
        }
    };

    let cf = apply_sections_with_confirm_flow(
        &[(MONITORS_SECTION_NAME, &body)],
        config_dir,
        entrypoint,
        expected_sha256,
        timeout_seconds,
        watch_pid,
        reload_mode,
        backup_dir,
        state_dir,
        env,
        dry_run,
    );

    json!({
        "applied": cf.applied,
        "errors": cf.errors,
        "diff": cf.diff,
        "deadline_epoch": cf.deadline_epoch,
        "timeout_seconds": cf.timeout_seconds,
        "plan_path": cf.handle.as_ref().map(|h| h.plan_path.as_str()),
        "watchdog_pid": cf.handle.as_ref().map(|h| h.pid),
        "transaction": cf.transaction,
        "rules": rules,
    })
}

pub fn confirm_display(state_dir: Option<&Path>, env: &EnvMap) -> Value {
    confirm_flow_changes(state_dir, env)
}

pub fn revert_display(state_dir: Option<&Path>, no_live: bool, env: &EnvMap) -> Value {
    revert_flow_changes(state_dir, no_live, env)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn clean_scale_math_matches_python() {
        assert!(is_clean_scale(1920, 1080, 1.0));
        assert!(is_clean_scale(1920, 1080, 1.5));
        assert!(is_clean_scale(1920, 1080, 2.0));
        assert!(is_clean_scale(1920, 1080, 1.25));
        assert!(!is_clean_scale(1920, 1080, 1.75));
    }
}
