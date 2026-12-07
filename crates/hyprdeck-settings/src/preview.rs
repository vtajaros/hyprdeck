//! Validation and live `hyprctl eval` preview for Hyprland settings.

use crate::catalog::{catalog_by_id, OptionSpec};
use hyprdeck_core::live_cmd::run_live_cmd;
use hyprdeck_core::overrides::render_config_call;
use regex::Regex;
use serde_json::{json, Map, Value};
use std::collections::HashMap;
use std::sync::OnceLock;
use std::time::Duration;

fn color_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"^(?:0x[0-9a-fA-F]{6,8}|#[0-9a-fA-F]{6,8})$").unwrap())
}

pub fn validate_option_value(spec: &OptionSpec, value: &Value) -> Result<Value, String> {
    if value.is_null() {
        return Err(format!("Option {:?} value cannot be null", spec.id));
    }
    match spec.opt_type.as_str() {
        "bool" => {
            let b = value
                .as_bool()
                .ok_or_else(|| format!("Option {:?} requires a bool", spec.id))?;
            Ok(Value::Bool(b))
        }
        "int" => {
            if value.is_boolean() {
                return Err(format!("Option {:?} requires an int, got bool", spec.id));
            }
            let i = value
                .as_i64()
                .ok_or_else(|| format!("Option {:?} requires an int", spec.id))?;
            if let Some(min) = spec.min {
                if (i as f64) < min {
                    return Err(format!("Option {:?} value {i} < min {min}", spec.id));
                }
            }
            if let Some(max) = spec.max {
                if (i as f64) > max {
                    return Err(format!("Option {:?} value {i} > max {max}", spec.id));
                }
            }
            Ok(json!(i))
        }
        "float" => {
            if value.is_boolean() {
                return Err(format!("Option {:?} requires a float, got bool", spec.id));
            }
            let f = value
                .as_f64()
                .ok_or_else(|| format!("Option {:?} requires a float", spec.id))?;
            if !f.is_finite() {
                return Err(format!("Option {:?} cannot be NaN or inf", spec.id));
            }
            if let Some(min) = spec.min {
                if f < min {
                    return Err(format!("Option {:?} value {f} < min {min}", spec.id));
                }
            }
            if let Some(max) = spec.max {
                if f > max {
                    return Err(format!("Option {:?} value {f} > max {max}", spec.id));
                }
            }
            Ok(json!(f))
        }
        "enum" => {
            let s = value
                .as_str()
                .ok_or_else(|| format!("Option {:?} requires a string enum", spec.id))?;
            if !spec.enum_values.iter().any(|v| v == s) {
                return Err(format!(
                    "Option {:?} must be one of {:?}, got {s:?}",
                    spec.id, spec.enum_values
                ));
            }
            Ok(Value::String(s.to_string()))
        }
        "color" => {
            let s = value
                .as_str()
                .ok_or_else(|| format!("Option {:?} requires a color string", spec.id))?;
            if !color_re().is_match(s) {
                return Err(format!(
                    "Option {:?} requires a color (#RRGGBB or 0xAARRGGBB), got {s:?}",
                    spec.id
                ));
            }
            Ok(Value::String(s.to_string()))
        }
        "string" => {
            let s = value
                .as_str()
                .ok_or_else(|| format!("Option {:?} requires a string", spec.id))?;
            if s.contains('\0') || s.contains('\n') || s.contains('\r') {
                return Err(format!(
                    "Option {:?} string contains forbidden control chars",
                    spec.id
                ));
            }
            Ok(Value::String(s.to_string()))
        }
        other => Err(format!("Unsupported option type {other:?}")),
    }
}

pub fn validate_changes(changes: &Map<String, Value>) -> Result<HashMap<String, Value>, String> {
    let by_id = catalog_by_id();
    let mut out = HashMap::with_capacity(changes.len());
    for (opt_id, raw_val) in changes {
        let Some(spec) = by_id.get(opt_id) else {
            return Err(format!("Unknown option id: {opt_id:?}"));
        };
        out.insert(opt_id.clone(), validate_option_value(spec, raw_val)?);
    }
    Ok(out)
}

pub fn build_nested_config(validated: &HashMap<String, Value>) -> Value {
    let by_id = catalog_by_id();
    let mut root = Map::new();
    for (opt_id, val) in validated {
        let Some(spec) = by_id.get(opt_id) else {
            continue;
        };
        let parts: Vec<&str> = spec.hyprland_path.split('.').collect();
        let mut cur = &mut root;
        for &part in &parts[..parts.len().saturating_sub(1)] {
            if !cur.get(part).map(|v| v.is_object()).unwrap_or(false) {
                cur.insert(part.to_string(), Value::Object(Map::new()));
            }
            cur = cur.get_mut(part).unwrap().as_object_mut().unwrap();
        }
        if let Some(&leaf) = parts.last() {
            cur.insert(leaf.to_string(), val.clone());
        }
    }
    Value::Object(root)
}

pub fn preview_settings(changes: &Map<String, Value>) -> Value {
    let validated = match validate_changes(changes) {
        Ok(v) => v,
        Err(e) => return json!({"ok": false, "rendered": "", "error": e}),
    };
    if validated.is_empty() {
        return json!({"ok": true, "rendered": "", "message": "No changes to preview."});
    }
    let nested = build_nested_config(&validated);
    let rendered = match render_config_call(&nested) {
        Ok(r) => r,
        Err(e) => return json!({"ok": false, "rendered": "", "error": e}),
    };
    let res = run_live_cmd(&["hyprctl", "eval", &rendered], Duration::from_secs(5), None);
    if !res.ok {
        let detail = if !res.err.trim().is_empty() {
            res.err.trim()
        } else {
            res.out.trim()
        };
        return json!({
            "ok": false,
            "rendered": rendered,
            "error": format!("hyprctl eval failed ({}): {detail}", res.rc),
        });
    }
    json!({"ok": true, "rendered": rendered, "output": res.out.trim()})
}

pub fn revert_preview() -> Value {
    let res = run_live_cmd(
        &["hyprctl", "reload", "config-only"],
        Duration::from_secs(10),
        None,
    );
    if !res.ok {
        let detail = if !res.err.trim().is_empty() {
            res.err.trim()
        } else {
            res.out.trim()
        };
        return json!({
            "ok": false,
            "error": format!("hyprctl reload config-only failed ({}): {detail}", res.rc),
        });
    }
    json!({"ok": true, "output": res.out.trim()})
}
