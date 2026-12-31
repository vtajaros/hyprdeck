//! Input settings: XKB evdev.lst parser, per-device probing (`hyprctl devices -j`),
//! virtual device heuristics, validation, and confirm-flow routing.

use crate::catalog::catalog_by_id;
use crate::commit::commit_settings;
use crate::preview::{build_nested_config, validate_changes};
use crate::state::{current_state, extract_overrides_map, parse_lua_literal, tokenize_lua_table};
use hyprdeck_core::confirm_flow::{
    apply_sections_with_confirm_flow, confirm_flow_changes, revert_flow_changes,
};
use hyprdeck_core::constants::{
    DEVICES_SECTION_NAME, INPUT_SECTION_NAME, OVERRIDES_FILENAME, SHA256_ABSENT,
};
use hyprdeck_core::env::EnvMap;
use hyprdeck_core::fs_safe::{pid_alive, sha256_file};
use hyprdeck_core::include_block::has_include;
use hyprdeck_core::live_cmd::run_live_cmd;
use hyprdeck_core::lua_encode::{encode_lua_string, serialize_lua_value};
use hyprdeck_core::overrides::{parse_sections, render_config_call};
use hyprdeck_core::revert_guard::load_active_handle;
use hyprdeck_core::transaction::VALID_RELOAD_MODES;
use hyprdeck_keybinds::discovery::discover_config;
use regex::Regex;
use serde::Serialize;
use serde_json::{json, Map, Value};
use std::collections::{BTreeMap, HashMap, HashSet};
use std::fs;
use std::path::Path;
use std::sync::OnceLock;
use std::time::Duration;

const DEFAULT_EVDEV_LST_PATH: &str = "/usr/share/X11/xkb/rules/evdev.lst";

const NON_LATIN_LAYOUTS: &[&str] = &[
    "af", "am", "ara", "bd", "bg", "bt", "by", "cn", "eg", "et", "ge", "gr", "il", "iq", "ir",
    "jp", "kg", "kh", "kr", "kz", "la", "lk", "mk", "mm", "mn", "np", "pk", "rs", "ru", "sy",
    "th", "ti", "tj", "tw", "ua",
];

const SUPPORTED_DEVICE_KEYS: &[&str] = &[
    "enabled",
    "sensitivity",
    "accel_profile",
    "natural_scroll",
    "scroll_factor",
    "left_handed",
    "tap_to_click",
    "disable_while_typing",
    "clickfinger_behavior",
    "middle_button_emulation",
    "drag_lock",
    "kb_layout",
    "kb_variant",
    "kb_options",
    "repeat_rate",
    "repeat_delay",
    "numlock_by_default",
];

const VIRTUAL_NAME_EXACT: &[&str] = &[
    "power-button",
    "sleep-button",
    "video-bus",
    "lid-switch",
    "lid switch",
];

const VIRTUAL_NAME_TOKENS: &[(&str, &str)] = &[
    ("power-button", "system power button"),
    ("sleep-button", "system sleep button"),
    ("video-bus", "ACPI video bus"),
    ("lid switch", "ACPI lid switch"),
    ("intel-hid", "ACPI HID event device"),
    ("wmi-hotkeys", "vendor WMI hotkey interface"),
    ("input-remapper", "virtual input-remapper device"),
    ("(avrcp)", "Bluetooth AVRCP media control"),
    ("headset", "headset/audio jack button interface"),
    ("ydotoold", "virtual ydotool device"),
    ("virtual-", "virtual device"),
];

fn device_call_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"hl\.device\s*\(\s*\{").unwrap())
}

#[derive(Debug, Clone, Default)]
pub struct XkbRules {
    pub layouts: Vec<Value>,
    pub variants: BTreeMap<String, Vec<Value>>,
    pub option_groups: Vec<Value>,
    pub layout_codes: HashSet<String>,
    pub option_codes: HashSet<String>,
}

impl XkbRules {
    pub fn to_json(&self) -> Value {
        json!({
            "layouts": self.layouts,
            "variants": self.variants,
            "option_groups": self.option_groups,
        })
    }
}

pub fn parse_evdev_lst(text: &str) -> XkbRules {
    let mut rules = XkbRules::default();
    let mut section = String::new();
    let mut group_order: Vec<String> = Vec::new();
    let mut groups_map: HashMap<String, (String, Vec<Value>)> = HashMap::new();

    for raw_line in text.lines() {
        let stripped = raw_line.trim();
        if stripped.is_empty() {
            continue;
        }
        if let Some(rest) = stripped.strip_prefix('!') {
            section = rest.trim().to_lowercase();
            continue;
        }
        let mut parts = stripped.splitn(2, char::is_whitespace);
        let Some(first) = parts.next().map(|s| s.trim()).filter(|s| !s.is_empty()) else {
            continue;
        };
        let Some(second) = parts.next().map(|s| s.trim()).filter(|s| !s.is_empty()) else {
            continue;
        };

        match section.as_str() {
            "layout" => {
                if rules.layout_codes.insert(first.to_string()) {
                    rules
                        .layouts
                        .push(json!({"code": first, "description": second}));
                }
            }
            "variant" => {
                if let Some((lay_part, desc_part)) = second.split_once(':') {
                    let lay_code = lay_part.trim();
                    let desc = desc_part.trim();
                    if !lay_code.is_empty() {
                        rules
                            .variants
                            .entry(lay_code.to_string())
                            .or_default()
                            .push(json!({"code": first, "description": desc}));
                    }
                }
            }
            "option" => {
                if let Some((grp, _)) = first.split_once(':') {
                    rules.option_codes.insert(first.to_string());
                    if !groups_map.contains_key(grp) {
                        group_order.push(grp.to_string());
                        groups_map.insert(grp.to_string(), (grp.to_string(), Vec::new()));
                    }
                    groups_map
                        .get_mut(grp)
                        .unwrap()
                        .1
                        .push(json!({"code": first, "description": second}));
                } else if let Some(entry) = groups_map.get_mut(first) {
                    entry.0 = second.to_string();
                } else {
                    group_order.push(first.to_string());
                    groups_map.insert(first.to_string(), (second.to_string(), Vec::new()));
                }
            }
            _ => {}
        }
    }

    for grp in group_order {
        if let Some((desc, opts)) = groups_map.remove(&grp) {
            rules.option_groups.push(json!({
                "group": grp,
                "description": desc,
                "options": opts,
            }));
        }
    }
    rules
}

pub fn load_xkb_rules(env: &EnvMap) -> Result<XkbRules, String> {
    let path = env
        .get_hyprdeck("SETTINGS_XKB_PATH")
        .map(|p| env.expand_and_abspath(&p))
        .unwrap_or_else(|| Path::new(DEFAULT_EVDEV_LST_PATH).to_path_buf());
    let raw = fs::read_to_string(&path)
        .map_err(|e| format!("Failed reading XKB rules {}: {e}", path.display()))?;
    Ok(parse_evdev_lst(&raw))
}

pub fn validate_keyboard_layout(
    kb_layout: &str,
    kb_options: &str,
    rules: &XkbRules,
) -> (Vec<String>, Vec<String>) {
    let mut errors = Vec::new();
    let mut warnings = Vec::new();
    let raw_layouts: Vec<&str> = kb_layout.split(',').map(|s| s.trim()).collect();
    if raw_layouts.iter().all(|s| s.is_empty()) {
        errors.push("At least one keyboard layout must be specified.".to_string());
        return (errors, warnings);
    }
    if raw_layouts.iter().any(|s| s.is_empty()) {
        errors.push(format!("Empty keyboard layout segment in {kb_layout:?}."));
        return (errors, warnings);
    }
    let layouts = raw_layouts;
    if !rules.layout_codes.is_empty() {
        for lay in &layouts {
            if !rules.layout_codes.contains(*lay) {
                errors.push(format!("Unknown XKB layout code: {lay:?}."));
            }
        }
    }
    if NON_LATIN_LAYOUTS.contains(&layouts[0]) {
        warnings.push(format!(
            "Non-Latin primary layout {:?} selected; consider keeping 'us' available for Latin shortcuts.",
            layouts[0]
        ));
    }
    if !kb_options.trim().is_empty() && !rules.option_codes.is_empty() {
        for opt in kb_options.split(',').map(|s| s.trim()).filter(|s| !s.is_empty()) {
            if !rules.option_codes.contains(opt) {
                errors.push(format!("Unknown XKB option: {opt:?}."));
            }
        }
    }
    (errors, warnings)
}

pub fn classify_virtual_device(name: &str, category: &str) -> (bool, Option<&'static str>) {
    if category == "switch" {
        return (true, Some("hardware switch"));
    }
    let low = name.trim().to_lowercase();
    if VIRTUAL_NAME_EXACT.contains(&low.as_str()) {
        return (true, Some("ACPI/system button"));
    }
    for &(tok, reason) in VIRTUAL_NAME_TOKENS {
        if low.contains(tok) {
            return (true, Some(reason));
        }
    }
    if category == "mouse" && low.contains("keyboard") {
        return (true, Some("secondary keyboard consumer/mouse HID interface"));
    }
    (false, None)
}

#[derive(Debug, Clone, Serialize)]
pub struct InputDevice {
    pub address: String,
    pub name: String,
    pub category: String,
    pub is_virtual: bool,
    pub virtual_reason: Option<String>,
    pub main: bool,
    pub layout: String,
    pub variant: String,
    pub options: String,
    pub active_keymap: String,
    pub default_speed: f64,
    pub scroll_factor: f64,
}

fn is_touchpad_name(name: &str) -> bool {
    let low = name.to_lowercase();
    low.contains("touchpad") || low.contains("trackpad") || low.contains("synaptics")
}

pub fn parse_devices_json(raw_obj: &Map<String, Value>) -> Vec<InputDevice> {
    let mut devices = Vec::new();

    if let Some(arr) = raw_obj.get("keyboards").and_then(|v| v.as_array()) {
        for item in arr {
            let Some(obj) = item.as_object() else { continue };
            let name = obj.get("name").and_then(|v| v.as_str()).unwrap_or("").trim();
            if name.is_empty() {
                continue;
            }
            let (is_virtual, reason) = classify_virtual_device(name, "keyboard");
            devices.push(InputDevice {
                address: obj.get("address").and_then(|v| v.as_str()).unwrap_or("").to_string(),
                name: name.to_string(),
                category: "keyboard".to_string(),
                is_virtual,
                virtual_reason: reason.map(|s| s.to_string()),
                main: obj.get("main").and_then(|v| v.as_bool()).unwrap_or(false),
                layout: obj.get("layout").and_then(|v| v.as_str()).unwrap_or("").to_string(),
                variant: obj.get("variant").and_then(|v| v.as_str()).unwrap_or("").to_string(),
                options: obj.get("options").and_then(|v| v.as_str()).unwrap_or("").to_string(),
                active_keymap: obj.get("active_keymap").and_then(|v| v.as_str()).unwrap_or("").to_string(),
                default_speed: 0.0,
                scroll_factor: -1.0,
            });
        }
    }

    if let Some(arr) = raw_obj.get("mice").and_then(|v| v.as_array()) {
        for item in arr {
            let Some(obj) = item.as_object() else { continue };
            let name = obj.get("name").and_then(|v| v.as_str()).unwrap_or("").trim();
            if name.is_empty() {
                continue;
            }
            let cat = if is_touchpad_name(name) { "touchpad" } else { "mouse" };
            let (is_virtual, reason) = classify_virtual_device(name, cat);
            devices.push(InputDevice {
                address: obj.get("address").and_then(|v| v.as_str()).unwrap_or("").to_string(),
                name: name.to_string(),
                category: cat.to_string(),
                is_virtual,
                virtual_reason: reason.map(|s| s.to_string()),
                main: false,
                layout: String::new(),
                variant: String::new(),
                options: String::new(),
                active_keymap: String::new(),
                default_speed: obj.get("defaultSpeed").and_then(|v| v.as_f64()).unwrap_or(0.0),
                scroll_factor: obj.get("scrollFactor").and_then(|v| v.as_f64()).unwrap_or(-1.0),
            });
        }
    }

    for (key, cat) in [("tablets", "tablet"), ("touch", "touch"), ("switches", "switch")] {
        if let Some(arr) = raw_obj.get(key).and_then(|v| v.as_array()) {
            for item in arr {
                let Some(obj) = item.as_object() else { continue };
                let name = obj.get("name").and_then(|v| v.as_str()).unwrap_or("").trim();
                if name.is_empty() {
                    continue;
                }
                let (is_virtual, reason) = classify_virtual_device(name, cat);
                devices.push(InputDevice {
                    address: obj.get("address").and_then(|v| v.as_str()).unwrap_or("").to_string(),
                    name: name.to_string(),
                    category: cat.to_string(),
                    is_virtual,
                    virtual_reason: reason.map(|s| s.to_string()),
                    main: false,
                    layout: String::new(),
                    variant: String::new(),
                    options: String::new(),
                    active_keymap: String::new(),
                    default_speed: 0.0,
                    scroll_factor: -1.0,
                });
            }
        }
    }
    devices
}

pub fn probe_devices(env: &EnvMap) -> Result<Vec<InputDevice>, String> {
    if let Some(fixture) = env.get_hyprdeck("SETTINGS_DEVICES_FIXTURE") {
        let p = env.expand_and_abspath(&fixture);
        let raw = fs::read_to_string(&p).map_err(|e| e.to_string())?;
        let val: Value = serde_json::from_str(&raw).map_err(|e| e.to_string())?;
        let obj = val
            .as_object()
            .ok_or_else(|| "Devices fixture must be a JSON object".to_string())?;
        return Ok(parse_devices_json(obj));
    }
    let res = run_live_cmd(&["hyprctl", "devices", "-j"], Duration::from_secs(5), None);
    if !res.ok {
        return Err(if !res.err.trim().is_empty() {
            res.err.trim().to_string()
        } else {
            format!("hyprctl devices -j failed (rc={})", res.rc)
        });
    }
    let val: Value = serde_json::from_str(&res.out).map_err(|e| e.to_string())?;
    let obj = val
        .as_object()
        .ok_or_else(|| "hyprctl devices output is not a JSON object".to_string())?;
    Ok(parse_devices_json(obj))
}

pub fn extract_devices_overrides(overrides_text: &str) -> Result<BTreeMap<String, Value>, String> {
    let mut out = BTreeMap::new();
    let sections = parse_sections(overrides_text)?;
    let Some(body) = sections.get(DEVICES_SECTION_NAME) else {
        return Ok(out);
    };
    let mut search_start = 0usize;
    while let Some(m) = device_call_re().find_at(body, search_start) {
        let brace_pos = m.end() - 1;
        let tokens = tokenize_lua_table(&body[brace_pos..]);
        if let Ok((Value::Object(mut map), _)) = parse_lua_literal(&tokens, 0) {
            if let Some(name) = map.remove("name").and_then(|v| v.as_str().map(|s| s.to_string())) {
                out.insert(name, Value::Object(map));
            }
        }
        search_start = m.end();
    }
    Ok(out)
}

pub fn get_input_state(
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

    let full_state = current_state(Some(abs_cfg), Some(abs_entry), no_live, env)?;
    let input_options: Vec<Value> = full_state
        .get("options")
        .and_then(|v| v.as_array())
        .map(|arr| {
            arr.iter()
                .filter(|o| o.get("section").and_then(|s| s.as_str()) == Some(INPUT_SECTION_NAME))
                .cloned()
                .collect()
        })
        .unwrap_or_default();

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
    let device_overrides = if ov_present {
        fs::read_to_string(&ov_path)
            .ok()
            .and_then(|s| extract_devices_overrides(&s).ok())
            .unwrap_or_default()
    } else {
        BTreeMap::new()
    };

    let (devices, devices_error) = match probe_devices(env) {
        Ok(d) => (d, Value::Null),
        Err(e) => (Vec::new(), json!(e)),
    };

    let (xkb, xkb_error) = match load_xkb_rules(env) {
        Ok(r) => (r.to_json(), Value::Null),
        Err(e) => (json!({"layouts": [], "variants": {}, "option_groups": []}), json!(e)),
    };

    let mut active_guard = Value::Null;
    if let Some((handle, rec)) = load_active_handle(state_dir, env) {
        if handle.pid > 0 && pid_alive(handle.pid) && !Path::new(&handle.confirm_path).exists() {
            active_guard = json!({
                "plan_path": handle.plan_path,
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
        "options": input_options,
        "devices": devices,
        "devices_error": devices_error,
        "device_overrides": device_overrides,
        "xkb": xkb,
        "xkb_error": xkb_error,
        "active_guard": active_guard,
    }))
}

fn render_devices_section(rules: &BTreeMap<String, Map<String, Value>>) -> Result<String, String> {
    let mut lines = Vec::new();
    for (name, props) in rules {
        if props.is_empty() {
            continue;
        }
        let mut fields = vec![format!("name = {}", encode_lua_string(name, false)?)];
        let sorted: BTreeMap<&String, &Value> = props.iter().collect();
        for (k, v) in sorted {
            fields.push(format!("{k} = {}", serialize_lua_value(v)?));
        }
        lines.push(format!("hl.device({{ {} }})", fields.join(", ")));
    }
    Ok(lines.join("\n"))
}

#[allow(clippy::too_many_arguments)]
pub fn apply_input_changes(
    payload: &Value,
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
    if !VALID_RELOAD_MODES.contains(&reload_mode) {
        return json!({
            "applied": false,
            "requires_confirm": false,
            "errors": [format!("Invalid reload_mode: {reload_mode:?}")],
            "warnings": [],
            "timeout_seconds": timeout_seconds,
        });
    }

    let opts_map = payload
        .get("options")
        .and_then(|v| v.as_object())
        .cloned()
        .unwrap_or_default();
    let devs_val = payload.get("devices");
    let has_devs = match devs_val {
        Some(Value::Object(m)) => !m.is_empty(),
        Some(Value::Array(a)) => !a.is_empty(),
        _ => false,
    };

    if opts_map.is_empty() && !has_devs {
        return json!({
            "applied": false,
            "requires_confirm": false,
            "errors": ["At least one input option or device rule change is required."],
            "warnings": [],
            "timeout_seconds": timeout_seconds,
        });
    }

    let validated_opts = match validate_changes(&opts_map) {
        Ok(v) => v,
        Err(e) => {
            return json!({
                "applied": false,
                "requires_confirm": false,
                "errors": [e],
                "warnings": [],
                "timeout_seconds": timeout_seconds,
            });
        }
    };

    let by_id = catalog_by_id();
    for k in validated_opts.keys() {
        if let Some(spec) = by_id.get(k) {
            if spec.section != INPUT_SECTION_NAME {
                return json!({
                    "applied": false,
                    "requires_confirm": false,
                    "errors": [format!("Option {k:?} is not an input setting (section={:?}).", spec.section)],
                    "warnings": [],
                    "timeout_seconds": timeout_seconds,
                });
            }
        }
    }

    let mut warnings = Vec::new();
    let has_kb_change = validated_opts.contains_key("input.kb_layout")
        || validated_opts.contains_key("input.kb_variant")
        || validated_opts.contains_key("input.kb_options");
    if has_kb_change {
        let kb_lay = validated_opts
            .get("input.kb_layout")
            .and_then(|v| v.as_str())
            .unwrap_or("");
        let kb_opt = validated_opts
            .get("input.kb_options")
            .and_then(|v| v.as_str())
            .unwrap_or("");
        if let Ok(rules) = load_xkb_rules(env) {
            if !kb_lay.is_empty() {
                let (errs, warns) = validate_keyboard_layout(kb_lay, kb_opt, &rules);
                warnings.extend(warns);
                if !errs.is_empty() {
                    return json!({
                        "applied": false,
                        "requires_confirm": false,
                        "errors": errs,
                        "warnings": warnings,
                        "timeout_seconds": timeout_seconds,
                    });
                }
            } else if !kb_opt.is_empty() {
                let (errs, warns) = validate_keyboard_layout("us", kb_opt, &rules);
                warnings.extend(warns);
                if !errs.is_empty() {
                    return json!({
                        "applied": false,
                        "requires_confirm": false,
                        "errors": errs,
                        "warnings": warnings,
                        "timeout_seconds": timeout_seconds,
                    });
                }
            }
        }
    }

    let has_risky_opt = validated_opts
        .keys()
        .any(|k| by_id.get(k).map(|s| s.risky).unwrap_or(false));

    // Non-risky option-only changes route directly through commit_settings.
    if !has_risky_opt && !has_devs {
        let tx = commit_settings(
            &opts_map,
            &[],
            config_dir,
            entrypoint,
            expected_sha256,
            reload_mode,
            backup_dir,
            env,
            dry_run,
        );
        return json!({
            "applied": tx.applied,
            "requires_confirm": false,
            "errors": tx.errors,
            "warnings": warnings,
            "diff": tx.diff,
            "deadline_epoch": 0.0,
            "timeout_seconds": timeout_seconds,
            "plan_path": null,
            "watchdog_pid": null,
            "transaction": tx,
            "device_rules": [],
        });
    }

    // Build merged overrides sections for confirm flow.
    let ov_path = config_dir.join(OVERRIDES_FILENAME);
    let existing_text = fs::read_to_string(&ov_path).unwrap_or_default();
    let mut merged_input_opts = extract_overrides_map(&existing_text).unwrap_or_default();
    for (k, v) in &validated_opts {
        merged_input_opts.insert(k.clone(), v.clone());
    }
    let input_only: HashMap<String, Value> = merged_input_opts
        .into_iter()
        .filter(|(k, _)| by_id.get(k).map(|s| s.section == INPUT_SECTION_NAME).unwrap_or(false))
        .collect();

    let mut merged_devs: BTreeMap<String, Map<String, Value>> = BTreeMap::new();
    if let Ok(existing_devs) = extract_devices_overrides(&existing_text) {
        for (name, val) in existing_devs {
            if let Some(obj) = val.as_object() {
                merged_devs.insert(name, obj.clone());
            }
        }
    }

    // Normalize both Object ({name: {props}}) and Array ([{name, ...props}]) device payloads.
    let mut incoming_devs: Vec<(String, Map<String, Value>)> = Vec::new();
    match devs_val {
        Some(Value::Object(dev_map)) => {
            for (dev_name, props_val) in dev_map {
                if let Some(props_obj) = props_val.as_object() {
                    incoming_devs.push((dev_name.clone(), props_obj.clone()));
                }
            }
        }
        Some(Value::Array(arr)) => {
            for item in arr {
                let Some(obj) = item.as_object() else { continue };
                let Some(name) = obj.get("name").and_then(|v| v.as_str()) else {
                    return json!({
                        "applied": false,
                        "requires_confirm": true,
                        "errors": ["Each device entry in 'devices' array must include a string 'name'."],
                        "warnings": warnings,
                        "timeout_seconds": timeout_seconds,
                    });
                };
                let mut props = obj.clone();
                props.remove("name");
                incoming_devs.push((name.to_string(), props));
            }
        }
        _ => {}
    }

    for (dev_name, props_obj) in incoming_devs {
        let trimmed_name = dev_name.trim();
        if trimmed_name.is_empty() || trimmed_name.starts_with('-') {
            return json!({
                "applied": false,
                "requires_confirm": true,
                "errors": [format!("Invalid device name: {dev_name:?}.")],
                "warnings": warnings,
                "timeout_seconds": timeout_seconds,
            });
        }
        let entry = merged_devs.entry(trimmed_name.to_string()).or_default();
        for (k, v) in props_obj {
            if !SUPPORTED_DEVICE_KEYS.contains(&k.as_str()) {
                return json!({
                    "applied": false,
                    "requires_confirm": true,
                    "errors": [format!("Unsupported device property {k:?} for {dev_name:?}.")],
                    "warnings": warnings,
                    "timeout_seconds": timeout_seconds,
                });
            }
            if v.is_null() {
                entry.remove(&k);
                continue;
            }
            let valid = match k.as_str() {
                "enabled" | "natural_scroll" | "tap-to-click" | "disable_while_typing"
                | "middle_button_emulation" | "left_handed" => v.is_boolean(),
                "sensitivity" => v
                    .as_f64()
                    .map(|f| f.is_finite() && (-1.0..=1.0).contains(&f))
                    .unwrap_or(false),
                "scroll_factor" => v
                    .as_f64()
                    .map(|f| f.is_finite() && (0.1..=10.0).contains(&f))
                    .unwrap_or(false),
                "repeat_rate" => v.as_i64().map(|n| (1..=200).contains(&n)).unwrap_or(false),
                "repeat_delay" => v.as_i64().map(|n| (50..=5000).contains(&n)).unwrap_or(false),
                "drag_lock" => v.is_boolean() || v.as_i64().map(|n| (0..=2).contains(&n)).unwrap_or(false),
                "accel_profile" => v
                    .as_str()
                    .map(|s| matches!(s, "" | "flat" | "adaptive"))
                    .unwrap_or(false),
                _ => v
                    .as_str()
                    .map(|s| !s.chars().any(|c| c.is_control()))
                    .unwrap_or(false),
            };
            if !valid {
                return json!({
                    "applied": false,
                    "requires_confirm": true,
                    "errors": [format!("Invalid value {v} for device property {k:?} on {dev_name:?}.")],
                    "warnings": warnings,
                    "timeout_seconds": timeout_seconds,
                });
            }
            entry.insert(k, v);
        }
        if entry.is_empty() {
            merged_devs.remove(trimmed_name);
        }
    }

    // Lockout safety guard: refuse disabling the last enabled keyboard or pointing device.
    if has_devs {
        if let Ok(live_devs) = probe_devices(env) {
            let mut enabled_kbs = 0usize;
            let mut total_kbs = 0usize;
            let mut enabled_pts = 0usize;
            let mut total_pts = 0usize;
            for d in &live_devs {
                if d.is_virtual {
                    continue;
                }
                let is_en = merged_devs
                    .get(&d.name)
                    .and_then(|m| m.get("enabled"))
                    .and_then(|v| v.as_bool())
                    .unwrap_or(true);
                match d.category.as_str() {
                    "keyboard" | "keyboards" => {
                        total_kbs += 1;
                        if is_en {
                            enabled_kbs += 1;
                        }
                    }
                    "mouse" | "mice" | "touchpad" => {
                        total_pts += 1;
                        if is_en {
                            enabled_pts += 1;
                        }
                    }
                    _ => {}
                }
            }
            if total_kbs > 0 && enabled_kbs == 0 {
                return json!({
                    "applied": false,
                    "requires_confirm": true,
                    "errors": ["Refusing to disable the last enabled keyboard (lockout protection)."],
                    "warnings": warnings,
                    "timeout_seconds": timeout_seconds,
                });
            }
            if total_pts > 0 && enabled_pts == 0 {
                return json!({
                    "applied": false,
                    "requires_confirm": true,
                    "errors": ["Refusing to disable the last enabled pointing device (lockout protection)."],
                    "warnings": warnings,
                    "timeout_seconds": timeout_seconds,
                });
            }
        }
    }

    let mut sec_owned: Vec<(String, String)> = Vec::new();
    if !input_only.is_empty() {
        match render_config_call(&build_nested_config(&input_only)) {
            Ok(body) => sec_owned.push((INPUT_SECTION_NAME.to_string(), body)),
            Err(e) => {
                return json!({
                    "applied": false,
                    "requires_confirm": true,
                    "errors": [e],
                    "warnings": warnings,
                    "timeout_seconds": timeout_seconds,
                });
            }
        }
    }
    if has_devs {
        match render_devices_section(&merged_devs) {
            Ok(body) => sec_owned.push((DEVICES_SECTION_NAME.to_string(), body)),
            Err(e) => {
                return json!({
                    "applied": false,
                    "requires_confirm": true,
                    "errors": [e],
                    "warnings": warnings,
                    "timeout_seconds": timeout_seconds,
                });
            }
        }
    }

    let sec_refs: Vec<(&str, &str)> = sec_owned
        .iter()
        .map(|(k, v)| (k.as_str(), v.as_str()))
        .collect();
    let cf = apply_sections_with_confirm_flow(
        &sec_refs,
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

    let device_rules_list: Vec<Value> = merged_devs
        .iter()
        .map(|(name, props)| {
            let mut obj = props.clone();
            obj.insert("name".into(), json!(name));
            Value::Object(obj)
        })
        .collect();

    json!({
        "applied": cf.applied,
        "requires_confirm": true,
        "errors": cf.errors,
        "warnings": warnings,
        "diff": cf.diff,
        "deadline_epoch": cf.deadline_epoch,
        "timeout_seconds": cf.timeout_seconds,
        "plan_path": cf.handle.as_ref().map(|h| h.plan_path.as_str()),
        "watchdog_pid": cf.handle.as_ref().map(|h| h.pid),
        "transaction": cf.transaction,
        "device_rules": device_rules_list,
    })
}

pub fn confirm_input(state_dir: Option<&Path>, env: &EnvMap) -> Value {
    confirm_flow_changes(state_dir, env)
}

pub fn revert_input(state_dir: Option<&Path>, no_live: bool, env: &EnvMap) -> Value {
    revert_flow_changes(state_dir, no_live, env)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_evdev_lst_layouts_variants_options() {
        let sample = "\
! layout
  us              English (US)
  de              German

! variant
  dvorak          us: English (Dvorak)

! option
  caps            Caps Lock behavior
  caps:escape     Make Caps Lock an additional Escape
";
        let rules = parse_evdev_lst(sample);
        assert!(rules.layout_codes.contains("us"));
        assert!(rules.layout_codes.contains("de"));
        assert!(rules.variants.contains_key("us"));
        assert!(rules.option_codes.contains("caps:escape"));
    }
}
