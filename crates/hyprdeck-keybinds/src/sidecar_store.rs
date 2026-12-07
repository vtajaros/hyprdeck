//! Persistent sidecar storage (`descriptions.json`): `flock(2)` locking, atomic writes,
//! validation, orphan listing, and sidecar backup snapshots.

use crate::describe::{match_override_to_bind, resolve_sidecar_path};
use crate::models::{BindRecord, VALID_CATEGORIES};
use crate::modifiers::resolve_modifier_tokens;
use hyprdeck_core::backups::backup_sidecar_file;
use hyprdeck_core::env::EnvMap;
use hyprdeck_core::fs_safe::{atomic_write_bytes, FlockGuard};
use serde_json::{json, Map, Value};
use std::collections::HashSet;
use std::fs;
use std::path::Path;

pub fn validate_desc_and_cat(
    description: Option<&str>,
    category: Option<&str>,
) -> Result<(Option<String>, Option<String>), String> {
    let clean_desc = if let Some(d) = description {
        if d.chars().count() > 200 {
            return Err(format!(
                "Description exceeds maximum length of 200 characters ({} chars)",
                d.chars().count()
            ));
        }
        if d.chars().any(|c| (c as u32) < 32) {
            return Err("Description must not contain control characters or newlines".to_string());
        }
        Some(d.trim().to_string())
    } else {
        None
    };

    let clean_cat = if let Some(c) = category {
        let trimmed = c.trim();
        if !VALID_CATEGORIES.contains(&trimmed) {
            return Err(format!(
                "Invalid category '{trimmed}'. Must be one of: {}",
                VALID_CATEGORIES.join(", ")
            ));
        }
        Some(trimmed.to_string())
    } else {
        None
    };

    Ok((clean_desc, clean_cat))
}

fn read_sidecar_doc(path: &Path) -> Result<Value, String> {
    if !path.is_file() {
        return Ok(json!({"version": 1, "overrides": []}));
    }
    let raw = fs::read_to_string(path)
        .map_err(|e| format!("Failed reading sidecar {}: {e}", path.display()))?;
    let val: Value = serde_json::from_str(&raw)
        .map_err(|e| format!("Corrupt sidecar JSON at {}: {e}", path.display()))?;
    if !val.is_object() {
        return Err(format!("Corrupt sidecar at {}: expected JSON object", path.display()));
    }
    Ok(val)
}

fn build_match_from_bind(bind: &BindRecord) -> Value {
    let mut m = Map::new();
    m.insert("modifiers".into(), json!(bind.modifiers));
    m.insert("key".into(), json!(bind.key));
    m.insert("submap".into(), json!(bind.submap));
    if !bind.dispatcher.path.is_empty() {
        m.insert("dispatcher".into(), json!(bind.dispatcher.path));
    }
    Value::Object(m)
}

fn matches_equal(m1: &Value, m2: &Value) -> bool {
    let mods1: HashSet<String> = m1
        .get("modifiers")
        .and_then(|v| v.as_array())
        .map(|a| a.iter().filter_map(|x| x.as_str().map(|s| s.to_string())).collect())
        .unwrap_or_default();
    let mods2: HashSet<String> = m2
        .get("modifiers")
        .and_then(|v| v.as_array())
        .map(|a| a.iter().filter_map(|x| x.as_str().map(|s| s.to_string())).collect())
        .unwrap_or_default();
    if mods1 != mods2 {
        return false;
    }
    let k1 = m1.get("key").and_then(|v| v.as_str()).unwrap_or("").trim().to_lowercase();
    let k2 = m2.get("key").and_then(|v| v.as_str()).unwrap_or("").trim().to_lowercase();
    if k1 != k2 {
        return false;
    }
    let s1 = m1.get("submap").and_then(|v| v.as_str()).unwrap_or("");
    let s2 = m2.get("submap").and_then(|v| v.as_str()).unwrap_or("");
    if s1 != s2 {
        return false;
    }
    let d1 = m1.get("dispatcher").and_then(|v| v.as_str()).unwrap_or("").trim();
    let d2 = m2.get("dispatcher").and_then(|v| v.as_str()).unwrap_or("").trim();
    d1 == d2
}

pub fn sidecar_get(bind: &BindRecord, env: &EnvMap) -> Value {
    let path = resolve_sidecar_path(None, env);
    let doc = match read_sidecar_doc(&path) {
        Ok(d) => d,
        Err(e) => return json!({"ok": false, "found": false, "error": e, "path": path.to_string_lossy()}),
    };
    let found = doc
        .get("overrides")
        .and_then(|v| v.as_array())
        .and_then(|arr| {
            arr.iter()
                .find(|ov| ov.get("match").map(|m| match_override_to_bind(m, bind)).unwrap_or(false))
        })
        .cloned();
    json!({
        "ok": true,
        "found": found.is_some(),
        "override": found,
        "path": path.to_string_lossy(),
    })
}

pub fn sidecar_set(
    bind: &BindRecord,
    description: Option<&str>,
    category: Option<&str>,
    env: &EnvMap,
) -> Value {
    let (clean_desc, clean_cat) = match validate_desc_and_cat(description, category) {
        Ok(v) => v,
        Err(e) => return json!({"ok": false, "error": e}),
    };
    let path = resolve_sidecar_path(None, env);
    let lock_path = path.with_extension("json.lock");
    let _guard = match FlockGuard::lock_exclusive(&lock_path, false) {
        Ok(g) => g,
        Err(e) => return json!({"ok": false, "error": format!("Lock failed: {e}")}),
    };

    let bdir = env.resolve_backup_dir(None);
    let _ = backup_sidecar_file(&path, &bdir);

    let mut doc = match read_sidecar_doc(&path) {
        Ok(d) => d,
        Err(e) => return json!({"ok": false, "error": e}),
    };
    let target_match = build_match_from_bind(bind);

    let overrides = doc
        .as_object_mut()
        .unwrap()
        .entry("overrides")
        .or_insert_with(|| json!([]))
        .as_array_mut()
        .unwrap();

    let mut entry = Map::new();
    entry.insert("match".into(), target_match.clone());
    if let Some(ref d) = clean_desc {
        if !d.is_empty() {
            entry.insert("description".into(), json!(d));
        }
    }
    if let Some(ref c) = clean_cat {
        entry.insert("category".into(), json!(c));
    }

    if let Some(existing) = overrides
        .iter_mut()
        .find(|ov| ov.get("match").map(|m| matches_equal(m, &target_match)).unwrap_or(false))
    {
        *existing = Value::Object(entry.clone());
    } else {
        overrides.push(Value::Object(entry.clone()));
    }

    let mut raw = serde_json::to_string_pretty(&doc).unwrap_or_default();
    raw.push('\n');
    if let Err(e) = atomic_write_bytes(&path, raw.as_bytes(), None) {
        return json!({"ok": false, "error": e.to_string()});
    }

    json!({
        "ok": true,
        "path": path.to_string_lossy(),
        "override": Value::Object(entry),
    })
}

pub fn sidecar_clear(
    bind: Option<&BindRecord>,
    match_key: Option<&str>,
    match_mods: Option<&str>,
    match_submap: Option<&str>,
    match_dispatcher: Option<&str>,
    env: &EnvMap,
) -> Value {
    let path = resolve_sidecar_path(None, env);
    let lock_path = path.with_extension("json.lock");
    let _guard = match FlockGuard::lock_exclusive(&lock_path, false) {
        Ok(g) => g,
        Err(e) => return json!({"ok": false, "error": format!("Lock failed: {e}")}),
    };

    let mut doc = match read_sidecar_doc(&path) {
        Ok(d) => d,
        Err(e) => return json!({"ok": false, "error": e}),
    };
    let target_match = if let Some(b) = bind {
        build_match_from_bind(b)
    } else if let Some(k) = match_key {
        let toks: Vec<&str> = match_mods
            .unwrap_or("")
            .split(|c: char| c == ',' || c == '+' || c.is_whitespace())
            .filter(|s| !s.is_empty())
            .collect();
        let pm = resolve_modifier_tokens(&toks);
        let mut obj = Map::new();
        obj.insert("modifiers".into(), json!(pm.modifiers));
        obj.insert("key".into(), json!(k.trim()));
        obj.insert("submap".into(), json!(match_submap.unwrap_or("")));
        if let Some(dsp) = match_dispatcher.map(|s| s.trim()).filter(|s| !s.is_empty()) {
            obj.insert("dispatcher".into(), json!(dsp));
        }
        Value::Object(obj)
    } else {
        return json!({"ok": false, "error": "Either --id or --key must be specified."});
    };

    let bdir = env.resolve_backup_dir(None);
    let _ = backup_sidecar_file(&path, &bdir);

    let overrides = doc
        .as_object_mut()
        .unwrap()
        .entry("overrides")
        .or_insert_with(|| json!([]))
        .as_array_mut()
        .unwrap();
    let before = overrides.len();
    overrides.retain(|ov| {
        !ov.get("match")
            .map(|m| matches_equal(m, &target_match))
            .unwrap_or(false)
    });
    let removed = before - overrides.len();

    let mut raw = serde_json::to_string_pretty(&doc).unwrap_or_default();
    raw.push('\n');
    if let Err(e) = atomic_write_bytes(&path, raw.as_bytes(), None) {
        return json!({"ok": false, "error": e.to_string()});
    }

    json!({
        "ok": true,
        "removed": removed,
        "path": path.to_string_lossy(),
    })
}

pub fn sidecar_list(binds: &[BindRecord], orphans_only: bool, env: &EnvMap) -> Value {
    let path = resolve_sidecar_path(None, env);
    let doc = match read_sidecar_doc(&path) {
        Ok(d) => d,
        Err(e) => return json!({"ok": false, "error": e, "path": path.to_string_lossy()}),
    };
    let overrides = doc
        .get("overrides")
        .and_then(|v| v.as_array())
        .cloned()
        .unwrap_or_default();

    let mut out = Vec::new();
    for ov in overrides {
        let is_matched = ov
            .get("match")
            .map(|m| binds.iter().any(|b| match_override_to_bind(m, b)))
            .unwrap_or(false);
        if orphans_only && is_matched {
            continue;
        }
        out.push(ov);
    }

    json!({
        "ok": true,
        "path": path.to_string_lossy(),
        "count": out.len(),
        "overrides": out,
        "orphans": if orphans_only { json!(out) } else { json!([]) },
    })
}
