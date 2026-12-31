//! Safe line-oriented keybind editor: preview, 3-layer validation, atomic apply,
//! backup + sidecar pairing, `hyprctl reload`, and automatic rollback.

use crate::codegen::{generate_hyprlang_bind_line, generate_lua_bind_line};
use crate::describe::resolve_sidecar_path;
use crate::scan::scan_config;
use crate::sidecar_store::sidecar_set;
use hyprdeck_core::backups::{
    create_backup, list_backups, restore_backup_by_id, restore_backup_record, BackupRecord,
};
use hyprdeck_core::constants::{HYPRLANG_DISABLED_PREFIX, LUA_DISABLED_PREFIX};
use hyprdeck_core::diff::generate_unified_diff;
use hyprdeck_core::env::EnvMap;
use hyprdeck_core::fs_safe::atomic_write_bytes;
use hyprdeck_core::live_cmd::run_reload_and_check;
use hyprdeck_core::verify::{stage_candidate_config, verify_with_hyprland};
use serde_json::{json, Value};
use std::fs;
use std::path::Path;

fn split_lines_with_eol(text: &str) -> Vec<(&str, &str)> {
    let mut out = Vec::new();
    let mut start = 0usize;
    let bytes = text.as_bytes();
    let n = bytes.len();
    while start < n {
        let mut i = start;
        while i < n && bytes[i] != b'\n' && bytes[i] != b'\r' {
            i += 1;
        }
        let body = &text[start..i];
        let eol_start = i;
        if i < n && bytes[i] == b'\r' {
            i += 1;
            if i < n && bytes[i] == b'\n' {
                i += 1;
            }
        } else if i < n && bytes[i] == b'\n' {
            i += 1;
        }
        out.push((body, &text[eol_start..i]));
        start = i;
    }
    out
}

fn detect_default_eol(lines: &[(&str, &str)]) -> &'static str {
    for &(_, eol) in lines {
        if eol == "\r\n" {
            return "\r\n";
        }
        if eol == "\n" {
            return "\n";
        }
        if eol == "\r" {
            return "\r";
        }
    }
    "\n"
}

#[allow(clippy::too_many_arguments)]
fn apply_validated_file_edit(
    config_dir: &Path,
    entrypoint: &Path,
    target_file: &Path,
    before_text: &str,
    after_text: &str,
    apply: bool,
    reload: bool,
    env: &EnvMap,
) -> Value {
    let fname = target_file
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("config");
    let diff = generate_unified_diff(before_text, after_text, fname);

    // Stage & verify with Hyprland --verify-config
    let mut verify_val = Value::Null;
    if config_dir.is_dir() && entrypoint.is_file() {
        if let Ok(staged) =
            stage_candidate_config(config_dir, entrypoint, target_file, after_text.as_bytes())
        {
            let vr = verify_with_hyprland(&staged.staged_entrypoint, 20.0);
            verify_val = serde_json::to_value(&vr).unwrap_or(Value::Null);
            if vr.ok == Some(false) {
                return json!({
                    "ok": false,
                    "applied": false,
                    "diff": diff,
                    "verify": verify_val,
                    "errors": [format!("Validation failed: {}", vr.message)],
                    "warnings": [],
                });
            }
        }
    }

    let mut warnings: Vec<String> = Vec::new();
    if fname == "hyprland.lua" && config_dir.join("hyprland.conf").is_file() {
        warnings.push(
            "Companion file hyprland.conf exists in config dir; only hyprland.lua was modified."
                .to_string(),
        );
    }

    if !apply {
        return json!({
            "ok": true,
            "applied": false,
            "dry_run": true,
            "diff": diff,
            "verify": verify_val,
            "errors": [],
            "warnings": warnings,
        });
    }

    let resolved_bdir = env.resolve_backup_dir(None);
    let sidecar_path = resolve_sidecar_path(None, env);
    let backup = match create_backup(
        target_file,
        Some(&resolved_bdir),
        Some(config_dir),
        env,
        Some(&sidecar_path),
        Some("edit"),
    ) {
        Ok(b) => b,
        Err(e) => {
            return json!({
                "ok": false,
                "applied": false,
                "diff": diff,
                "errors": [format!("Backup failed: {e}")],
                "warnings": warnings,
            });
        }
    };

    if let Err(e) = atomic_write_bytes(target_file, after_text.as_bytes(), Some(target_file)) {
        return json!({
            "ok": false,
            "applied": false,
            "diff": diff,
            "errors": [format!("Write failed: {e}")],
            "warnings": warnings,
        });
    }

    if reload {
        let (r_ok, r_err) = run_reload_and_check("config-only");
        if !r_ok {
            let _ = restore_backup_record(&backup, None, true, &resolved_bdir);
            let _ = run_reload_and_check("config-only");
            return json!({
                "ok": false,
                "applied": false,
                "rolled_back": true,
                "diff": diff,
                "backup": backup,
                "errors": [format!("Post-edit reload failed ({r_err}); automatically rolled back.")],
                "warnings": warnings,
            });
        }
    }

    json!({
        "ok": true,
        "applied": true,
        "rolled_back": false,
        "diff": diff,
        "backup": backup,
        "verify": verify_val,
        "errors": [],
        "warnings": warnings,
    })
}

pub fn edit_comment_out(
    bind_id: &str,
    apply: bool,
    reload: bool,
    env: &EnvMap,
) -> Value {
    let doc = match scan_config(None, None, true, None, env) {
        Ok(d) => d,
        Err(e) => return json!({"ok": false, "applied": false, "errors": [e]}),
    };
    let Some(bind) = doc.binds.iter().find(|b| b.id == bind_id) else {
        return json!({"ok": false, "applied": false, "errors": [format!("Bind not found: {bind_id}")]});
    };
    if bind.generated {
        return json!({
            "ok": false,
            "applied": false,
            "errors": [format!("Bind '{}' is loop-generated at {}:{} and cannot be edited individually.", bind.id, bind.source_file, bind.source_line)],
        });
    }
    let target = Path::new(&bind.source_file);
    let before = match fs::read_to_string(target) {
        Ok(s) => s,
        Err(e) => return json!({"ok": false, "applied": false, "errors": [e.to_string()]}),
    };
    let lines = split_lines_with_eol(&before);
    if bind.source_line == 0 || bind.source_line > lines.len() {
        return json!({"ok": false, "applied": false, "errors": ["Line number out of range"]});
    }
    let prefix = if bind.language == "lua" {
        LUA_DISABLED_PREFIX
    } else {
        HYPRLANG_DISABLED_PREFIX
    };
    let span = bind.original_line.lines().count().max(1);
    let end_line = (bind.source_line + span - 1).min(lines.len());
    let mut out = String::with_capacity(before.len() + 32 * span);
    for (i, &(body, eol)) in lines.iter().enumerate() {
        let ln = i + 1;
        if ln >= bind.source_line && ln <= end_line {
            let indent_len = body.len() - body.trim_start().len();
            out.push_str(&body[..indent_len]);
            out.push_str(prefix);
            out.push_str(&body[indent_len..]);
            out.push_str(eol);
        } else {
            out.push_str(body);
            out.push_str(eol);
        }
    }
    apply_validated_file_edit(
        Path::new(&doc.environment.config_dir),
        Path::new(&doc.environment.entrypoint),
        target,
        &before,
        &out,
        apply,
        reload,
        env,
    )
}

pub fn edit_uncomment(disabled_id: &str, apply: bool, reload: bool, env: &EnvMap) -> Value {
    let doc = match scan_config(None, None, true, None, env) {
        Ok(d) => d,
        Err(e) => return json!({"ok": false, "applied": false, "errors": [e]}),
    };
    let Some(db) = doc.disabled_binds.iter().find(|d| d.id == disabled_id) else {
        return json!({"ok": false, "applied": false, "errors": [format!("Disabled bind not found: {disabled_id}")]});
    };
    let target = Path::new(&db.file);
    let before = match fs::read_to_string(target) {
        Ok(s) => s,
        Err(e) => return json!({"ok": false, "applied": false, "errors": [e.to_string()]}),
    };
    let lines = split_lines_with_eol(&before);
    if db.line == 0 || db.line > lines.len() {
        return json!({"ok": false, "applied": false, "errors": ["Line number out of range"]});
    }
    let prefix = if doc.environment.language == "lua" {
        LUA_DISABLED_PREFIX
    } else {
        HYPRLANG_DISABLED_PREFIX
    };
    let mut out = String::with_capacity(before.len());
    for (i, &(body, eol)) in lines.iter().enumerate() {
        if i + 1 == db.line {
            let indent_len = body.len() - body.trim_start().len();
            let rest = &body[indent_len..];
            out.push_str(&body[..indent_len]);
            out.push_str(rest.strip_prefix(prefix).unwrap_or(rest));
            out.push_str(eol);
        } else {
            out.push_str(body);
            out.push_str(eol);
        }
    }
    apply_validated_file_edit(
        Path::new(&doc.environment.config_dir),
        Path::new(&doc.environment.entrypoint),
        target,
        &before,
        &out,
        apply,
        reload,
        env,
    )
}

pub fn edit_delete(id: &str, apply: bool, reload: bool, env: &EnvMap) -> Value {
    let doc = match scan_config(None, None, true, None, env) {
        Ok(d) => d,
        Err(e) => return json!({"ok": false, "applied": false, "errors": [e]}),
    };
    let (target_file, target_line, span) = if let Some(b) = doc.binds.iter().find(|b| b.id == id) {
        if b.generated {
            return json!({"ok": false, "applied": false, "errors": ["Cannot delete loop-generated bind"]});
        }
        (b.source_file.clone(), b.source_line, b.original_line.lines().count().max(1))
    } else if let Some(d) = doc.disabled_binds.iter().find(|d| d.id == id) {
        (d.file.clone(), d.line, 1usize)
    } else {
        return json!({"ok": false, "applied": false, "errors": [format!("Bind not found: {id}")]});
    };

    let target = Path::new(&target_file);
    let before = match fs::read_to_string(target) {
        Ok(s) => s,
        Err(e) => return json!({"ok": false, "applied": false, "errors": [e.to_string()]}),
    };
    let lines = split_lines_with_eol(&before);
    let end_line = (target_line + span - 1).min(lines.len());
    let mut out = String::with_capacity(before.len());
    for (i, &(body, eol)) in lines.iter().enumerate() {
        let ln = i + 1;
        if ln < target_line || ln > end_line {
            out.push_str(body);
            out.push_str(eol);
        }
    }
    apply_validated_file_edit(
        Path::new(&doc.environment.config_dir),
        Path::new(&doc.environment.entrypoint),
        target,
        &before,
        &out,
        apply,
        reload,
        env,
    )
}

#[allow(clippy::too_many_arguments)]
pub fn edit_add(
    mods: &str,
    key: &str,
    dispatcher: &str,
    args: Option<&str>,
    flags: Option<&str>,
    submap: Option<&str>,
    description: Option<&str>,
    category: Option<&str>,
    apply: bool,
    reload: bool,
    env: &EnvMap,
) -> Value {
    let doc = match scan_config(None, None, true, None, env) {
        Ok(d) => d,
        Err(e) => return json!({"ok": false, "applied": false, "errors": [e]}),
    };
    let lang = &doc.environment.language;
    let raw_line = if lang == "lua" {
        generate_lua_bind_line(mods, key, dispatcher, args, flags, description)
    } else {
        generate_hyprlang_bind_line(mods, key, dispatcher, args, flags, description)
    };
    let raw_line = match raw_line {
        Ok(l) => l,
        Err(e) => return json!({"ok": false, "applied": false, "errors": [e]}),
    };

    let submap_clean = submap.map(|s| s.trim()).filter(|s| !s.is_empty());
    let new_line = if let Some(sm) = submap_clean {
        if lang == "lua" {
            let sm_lit = hyprdeck_core::lua_encode::encode_lua_string(sm, false)
                .unwrap_or_else(|_| format!("{sm:?}"));
            format!("hl.define_submap({sm_lit}, function() {raw_line} end)")
        } else {
            format!("submap = {sm}\n{raw_line}\nsubmap = reset")
        }
    } else {
        raw_line
    };

    // Insert at explicit anchor (`-- HKS: custom binds` / `# HKS: custom binds`), or after the
    // full span of the last top-level bind in entrypoint, or at EOF.
    let target = Path::new(&doc.environment.entrypoint);
    let before = match fs::read_to_string(target) {
        Ok(s) => s,
        Err(e) => return json!({"ok": false, "applied": false, "errors": [e.to_string()]}),
    };
    let lines = split_lines_with_eol(&before);
    let default_eol = detect_default_eol(&lines);
    let anchor_marker = if lang == "lua" {
        "-- HKS: custom binds"
    } else {
        "# HKS: custom binds"
    };
    let marker_line = lines
        .iter()
        .enumerate()
        .find(|(_, (body, _))| body.trim().eq_ignore_ascii_case(anchor_marker))
        .map(|(i, _)| i + 1);
    let insert_after_line = marker_line.or_else(|| {
        doc.binds
            .iter()
            .filter(|b| b.source_file == doc.environment.entrypoint && !b.generated && b.submap.is_empty())
            .map(|b| b.source_line + b.original_line.lines().count().max(1) - 1)
            .max()
    });

    let mut out = String::with_capacity(before.len() + new_line.len() + 4);
    if let Some(anchor) = insert_after_line {
        for (i, &(body, eol)) in lines.iter().enumerate() {
            out.push_str(body);
            if i + 1 == anchor {
                out.push_str(if eol.is_empty() { default_eol } else { eol });
                out.push_str(&new_line);
                out.push_str(default_eol);
            } else {
                out.push_str(eol);
            }
        }
    } else {
        out.push_str(&before);
        if !before.is_empty() && !before.ends_with('\n') {
            out.push_str(default_eol);
        }
        out.push_str(&new_line);
        out.push_str(default_eol);
    }

    let mut res = apply_validated_file_edit(
        Path::new(&doc.environment.config_dir),
        target,
        target,
        &before,
        &out,
        apply,
        reload,
        env,
    );

    if apply && res.get("applied").and_then(|v| v.as_bool()) == Some(true) {
        if let Ok(after_doc) = scan_config(None, None, true, None, env) {
            if let Some(new_b) = after_doc
                .binds
                .iter()
                .rev()
                .find(|b| b.key.eq_ignore_ascii_case(key.trim()))
            {
                if description.is_some() || category.is_some() {
                    let _ = sidecar_set(new_b, description, category, env);
                }
                if let Some(obj) = res.as_object_mut() {
                    obj.insert("expected_new_bind".into(), json!({"id": new_b.id}));
                }
            }
        }
    }
    res
}

#[allow(clippy::too_many_arguments)]
pub fn edit_replace(
    bind_id: &str,
    mods: &str,
    key: &str,
    dispatcher: Option<&str>,
    args: Option<&str>,
    preserve_dispatcher: bool,
    description: Option<&str>,
    category: Option<&str>,
    apply: bool,
    reload: bool,
    env: &EnvMap,
) -> Value {
    let doc = match scan_config(None, None, true, None, env) {
        Ok(d) => d,
        Err(e) => return json!({"ok": false, "applied": false, "errors": [e]}),
    };
    let Some(bind) = doc.binds.iter().find(|b| b.id == bind_id) else {
        return json!({"ok": false, "applied": false, "errors": [format!("Bind not found: {bind_id}")]});
    };
    if bind.generated {
        return json!({"ok": false, "applied": false, "errors": ["Cannot replace loop-generated bind"]});
    }

    let active_flags: Vec<&str> = bind
        .flags
        .iter()
        .filter_map(|(k, &v)| if v { Some(k.as_str()) } else { None })
        .collect();
    let preserved_flags_owned = active_flags.join(",");
    let preserved_flags = if preserved_flags_owned.is_empty() {
        None
    } else {
        Some(preserved_flags_owned.as_str())
    };

    let eff_dsp = if preserve_dispatcher {
        bind.dispatcher.path.as_str()
    } else {
        dispatcher.unwrap_or(&bind.dispatcher.path)
    };
    let eff_args_owned = if preserve_dispatcher {
        bind.dispatcher.arg_summary.clone()
    } else {
        args.unwrap_or("").to_string()
    };
    let eff_args = if eff_args_owned.is_empty() {
        None
    } else {
        Some(eff_args_owned.as_str())
    };

    // When preserve_dispatcher is true on a Lua bind, surgically replace only the first
    // string literal (the key combo) in the original statement so callbacks, tables, flags,
    // and trailing comments are preserved verbatim.
    let mut preserved_lua_replacement: Option<String> = None;
    if preserve_dispatcher && bind.language == "lua" {
        if let Ok(ordered) = crate::codegen::normalize_mods_ordered(mods) {
            let keys_str = if ordered.is_empty() {
                key.trim().to_string()
            } else {
                format!("{} + {}", ordered.join(" + "), key.trim())
            };
            if let Ok(new_lit) = hyprdeck_core::lua_encode::encode_lua_string(&keys_str, false) {
                if let Some(open_paren) = bind.original_line.find('(') {
                    let after_paren = &bind.original_line[open_paren + 1..];
                    let ws_len = after_paren.len() - after_paren.trim_start().len();
                    let arg_start = open_paren + 1 + ws_len;
                    let bytes = bind.original_line.as_bytes();
                    if arg_start < bytes.len() && (bytes[arg_start] == b'"' || bytes[arg_start] == b'\'') {
                        let q = bytes[arg_start];
                        let mut j = arg_start + 1;
                        let mut esc = false;
                        while j < bytes.len() {
                            if esc {
                                esc = false;
                            } else if bytes[j] == b'\\' {
                                esc = true;
                            } else if bytes[j] == q {
                                let mut replaced = String::new();
                                replaced.push_str(bind.original_line[..arg_start].trim_start());
                                replaced.push_str(&new_lit);
                                replaced.push_str(&bind.original_line[j + 1..]);
                                preserved_lua_replacement = Some(replaced);
                                break;
                            }
                            j += 1;
                        }
                    }
                }
            }
        }
    }

    let new_line = if let Some(rep) = preserved_lua_replacement {
        rep
    } else {
        let gen = if bind.language == "lua" {
            generate_lua_bind_line(mods, key, eff_dsp, eff_args, preserved_flags, description)
        } else {
            generate_hyprlang_bind_line(mods, key, eff_dsp, eff_args, preserved_flags, description)
        };
        match gen {
            Ok(l) => l,
            Err(e) => return json!({"ok": false, "applied": false, "errors": [e]}),
        }
    };

    let target = Path::new(&bind.source_file);
    let before = match fs::read_to_string(target) {
        Ok(s) => s,
        Err(e) => return json!({"ok": false, "applied": false, "errors": [e.to_string()]}),
    };
    let lines = split_lines_with_eol(&before);
    let span = bind.original_line.lines().count().max(1);
    let end_line = (bind.source_line + span - 1).min(lines.len());
    let mut out = String::with_capacity(before.len() + 64);
    for (i, &(body, eol)) in lines.iter().enumerate() {
        let ln = i + 1;
        if ln == bind.source_line {
            let indent_len = body.len() - body.trim_start().len();
            out.push_str(&body[..indent_len]);
            out.push_str(&new_line);
            out.push_str(eol);
        } else if ln > bind.source_line && ln <= end_line {
            // Skip remaining lines of the replaced multi-line bind.
        } else {
            out.push_str(body);
            out.push_str(eol);
        }
    }

    let res = apply_validated_file_edit(
        Path::new(&doc.environment.config_dir),
        Path::new(&doc.environment.entrypoint),
        target,
        &before,
        &out,
        apply,
        reload,
        env,
    );

    if apply
        && res.get("applied").and_then(|v| v.as_bool()) == Some(true)
        && (description.is_some() || category.is_some())
    {
        if let Ok(after_doc) = scan_config(None, None, true, None, env) {
            if let Some(nb) = after_doc
                .binds
                .iter()
                .find(|b| b.source_file == bind.source_file && b.source_line == bind.source_line)
            {
                let _ = sidecar_set(nb, description, category, env);
            }
        }
    }
    res
}

pub fn keybind_restore(
    backup_id: Option<&str>,
    latest: bool,
    apply: bool,
    reload: bool,
    env: &EnvMap,
) -> Value {
    let records: Vec<BackupRecord> = match list_backups(None, None, env) {
        Ok(r) => r,
        Err(e) => return json!({"ok": false, "applied": false, "errors": [e.to_string()]}),
    };
    let target = if latest {
        records.last().cloned()
    } else if let Some(bid) = backup_id {
        records
            .into_iter()
            .find(|r| r.id == bid || r.backup_path == bid)
    } else {
        None
    };
    let Some(rec) = target else {
        return json!({"ok": false, "applied": false, "errors": ["No matching backup found."]});
    };

    let orig = Path::new(&rec.original_path);
    let curr_text = fs::read_to_string(orig).unwrap_or_default();
    let bak_text = fs::read_to_string(&rec.backup_path).unwrap_or_default();
    let fname = orig.file_name().and_then(|s| s.to_str()).unwrap_or("config");
    let diff = generate_unified_diff(&curr_text, &bak_text, fname);

    if !apply {
        return json!({
            "ok": true,
            "applied": false,
            "dry_run": true,
            "backup": rec,
            "diff": diff,
            "errors": [],
            "warnings": [],
        });
    }

    if let Err(e) = restore_backup_by_id(&rec.id, None, true, None, env) {
        return json!({"ok": false, "applied": false, "errors": [e.to_string()]});
    }
    if reload {
        let (r_ok, r_err) = run_reload_and_check("full");
        if !r_ok {
            return json!({
                "ok": false,
                "applied": false,
                "errors": [format!("Restore reload failed: {r_err}")],
            });
        }
    }
    json!({
        "ok": true,
        "applied": true,
        "backup": rec,
        "diff": diff,
        "errors": [],
        "warnings": [],
    })
}
