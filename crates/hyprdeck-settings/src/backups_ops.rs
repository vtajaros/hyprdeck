//! Settings Backups operations: enriched listing, capped unified diff, and safe atomic restore
//! with `restore.lock` `flock(2)`, pre-restore snapshot, per-file reload, and auto-rollback.

use hyprdeck_core::backups::{
    create_backup, list_backups, list_enriched_backups, resolve_backup_record_path,
    restore_backup_record, BackupRecord,
};
use hyprdeck_core::diff::{generate_unified_diff, MAX_DIFF_BYTES, MAX_DIFF_LINES};
use hyprdeck_core::env::EnvMap;
use hyprdeck_core::fs_safe::{pid_alive, sha256_bytes, sha256_file, FlockGuard};
use hyprdeck_core::live_cmd::{run_live_cmd, run_reload_and_check, spawn_detached};
use hyprdeck_core::revert_guard::{clear_active_handle, load_active_handle};
use hyprdeck_core::verify::{stage_candidate_config, verify_with_hyprland};
use serde_json::{json, Value};
use std::fs;
use std::path::Path;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

fn find_record(backup_id: &str, backup_dir: &Path, env: &EnvMap) -> Result<BackupRecord, String> {
    let records = list_backups(None, Some(backup_dir), env).map_err(|e| e.to_string())?;
    records
        .into_iter()
        .find(|r| r.id == backup_id || r.backup_path == backup_id)
        .ok_or_else(|| format!("Backup record not found: {backup_id}"))
}

pub fn list_backups_json(backup_dir: Option<&Path>, env: &EnvMap) -> Value {
    match list_enriched_backups(None, backup_dir, env) {
        Ok(backups) => json!({"ok": true, "backups": backups}),
        Err(e) => json!({"ok": false, "backups": [], "error": e.to_string()}),
    }
}

pub fn diff_backup(
    backup_id: &str,
    backup_dir: Option<&Path>,
    env: &EnvMap,
    max_lines: usize,
    max_bytes: usize,
) -> Value {
    let resolved_bdir = env.resolve_backup_dir(backup_dir);
    let rec = match find_record(backup_id, &resolved_bdir, env) {
        Ok(r) => r,
        Err(e) => return json!({"ok": false, "error": e}),
    };
    let file_name = Path::new(&rec.original_path)
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("")
        .to_string();
    let bak_path = resolve_backup_record_path(&resolved_bdir, &rec);
    if !bak_path.is_file() {
        return json!({
            "ok": false,
            "id": rec.id,
            "original_path": rec.original_path,
            "file_name": file_name,
            "error": format!("Backup file is missing on disk: {}", bak_path.display()),
        });
    }

    let bak_bytes = match fs::read(&bak_path) {
        Ok(b) => b,
        Err(e) => return json!({"ok": false, "id": rec.id, "error": e.to_string()}),
    };
    let bak_sha = sha256_bytes(&bak_bytes);
    if bak_sha != rec.sha256 {
        return json!({
            "ok": false,
            "id": rec.id,
            "original_path": rec.original_path,
            "file_name": file_name,
            "error": format!("Backup integrity mismatch for {} (expected {}, got {}).", rec.id, rec.sha256, bak_sha),
        });
    }

    let orig_path = Path::new(&rec.original_path);
    let curr_bytes = if orig_path.is_file() {
        fs::read(orig_path).unwrap_or_default()
    } else {
        Vec::new()
    };
    let bak_size = bak_bytes.len();
    let orig_size = curr_bytes.len();
    let identical = curr_bytes == bak_bytes;

    let curr_text = String::from_utf8_lossy(&curr_bytes);
    let bak_text = String::from_utf8_lossy(&bak_bytes);
    let full_diff = generate_unified_diff(&curr_text, &bak_text, &file_name);
    let diff_lines: Vec<&str> = full_diff.lines().collect();
    let added_lines = diff_lines
        .iter()
        .filter(|l| l.starts_with('+') && !l.starts_with("+++"))
        .count();
    let removed_lines = diff_lines
        .iter()
        .filter(|l| l.starts_with('-') && !l.starts_with("---"))
        .count();

    if bak_size > max_bytes || orig_size > max_bytes {
        return json!({
            "ok": true,
            "id": rec.id,
            "original_path": rec.original_path,
            "file_name": file_name,
            "identical": identical,
            "stats_only": true,
            "truncated": true,
            "total_diff_lines": diff_lines.len(),
            "added_lines": added_lines,
            "removed_lines": removed_lines,
            "backup_size": bak_size,
            "current_size": orig_size,
            "diff": "",
            "note": "File exceeds 1 MiB; showing diff stats only.",
        });
    }

    let truncated = diff_lines.len() > max_lines;
    let shown_slice = if truncated {
        &diff_lines[..max_lines]
    } else {
        &diff_lines[..]
    };
    let shown_diff = if shown_slice.is_empty() {
        String::new()
    } else {
        format!("{}\n", shown_slice.join("\n"))
    };
    let note = if truncated {
        format!(
            "Diff truncated to first {} of {} lines.",
            max_lines,
            diff_lines.len()
        )
    } else {
        String::new()
    };

    json!({
        "ok": true,
        "id": rec.id,
        "original_path": rec.original_path,
        "file_name": file_name,
        "identical": identical,
        "stats_only": false,
        "truncated": truncated,
        "total_diff_lines": diff_lines.len(),
        "added_lines": added_lines,
        "removed_lines": removed_lines,
        "backup_size": bak_size,
        "current_size": orig_size,
        "diff": shown_diff,
        "note": note,
    })
}

fn reload_for_file(file_path: &Path) -> (bool, String, String) {
    let base = file_path.file_name().and_then(|s| s.to_str()).unwrap_or("");
    match base {
        "hyprland.lua" | "hks-overrides.lua" => {
            let (ok, err) = run_reload_and_check("config-only");
            if !ok {
                (false, format!("hyprctl reload failed: {err}"), String::new())
            } else {
                (true, "hyprctl reload config-only ok".to_string(), String::new())
            }
        }
        "hypridle.conf" => {
            let _ = run_live_cmd(&["pkill", "-x", "hypridle"], Duration::from_secs(5), None);
            std::thread::sleep(Duration::from_millis(200));
            if let Err(e) = spawn_detached(&["hypridle"]) {
                return (false, format!("Failed to restart hypridle: {e}"), String::new());
            }
            std::thread::sleep(Duration::from_millis(300));
            let pg = run_live_cmd(&["pgrep", "-x", "hypridle"], Duration::from_secs(5), None);
            if !pg.ok || pg.out.trim().is_empty() {
                (false, "hypridle did not stay running after restart.".to_string(), String::new())
            } else {
                (true, "hypridle restarted".to_string(), String::new())
            }
        }
        "qt6ct.conf" | "settings.ini" => (
            true,
            "no-reload".to_string(),
            "Apps may need restart to pick up GTK/Qt changes.".to_string(),
        ),
        _ => (true, "no-reload".to_string(), String::new()),
    }
}

fn collect_companion_warnings(rec: &BackupRecord) -> Vec<String> {
    let mut warnings = Vec::new();
    let orig = Path::new(&rec.original_path);
    let base = orig.file_name().and_then(|s| s.to_str()).unwrap_or("");
    if base == "hyprland.lua" {
        if let Some(parent) = orig.parent() {
            if parent.join("hks-overrides.lua").is_file() {
                warnings.push(
                    "Companion file hks-overrides.lua was not modified; verify it remains compatible if needed."
                        .to_string(),
                );
            }
        }
    }
    if let (Some(ref sb), Some(_)) = (&rec.sidecar_backup_path, &rec.sidecar_original_path) {
        if sb == "none" {
            warnings.push(
                "Snapshot predates sidecar descriptions; sidecar file was removed to match."
                    .to_string(),
            );
        }
    } else if base == "hyprland.lua" {
        warnings.push(
            "Snapshot has no paired sidecar record; descriptions.json was left unchanged."
                .to_string(),
        );
    }
    warnings
}

pub fn safe_restore_backup(
    backup_id: &str,
    apply: bool,
    reload: bool,
    force: bool,
    expected_sha256: Option<&str>,
    backup_dir: Option<&Path>,
    env: &EnvMap,
) -> Value {
    let resolved_bdir = env.resolve_backup_dir(backup_dir);

    // Block restore if an active revert guard is pending.
    if let Some((handle, rec)) = load_active_handle(None, env) {
        let now_epoch = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_secs_f64())
            .unwrap_or(0.0);
        if handle.pid > 1
            && !pid_alive(handle.pid)
            && (rec.deadline_epoch <= 0.0 || now_epoch > rec.deadline_epoch + 5.0)
        {
            clear_active_handle(None, env);
        } else {
            return json!({
                "ok": false,
                "applied": false,
                "rolled_back": false,
                "blocked_by": "revert_guard",
                "error": "An active display revert-guard is pending. Confirm or revert it before restoring a backup.",
            });
        }
    }

    let _lock = if apply {
        let lock_path = resolved_bdir.join("restore.lock");
        match FlockGuard::lock_exclusive(&lock_path, true) {
            Ok(g) => Some(g),
            Err(_) => {
                return json!({
                    "ok": false,
                    "applied": false,
                    "rolled_back": false,
                    "error": "Another backup restore is already in progress.",
                });
            }
        }
    } else {
        None
    };

    let rec = match find_record(backup_id, &resolved_bdir, env) {
        Ok(r) => r,
        Err(e) => return json!({"ok": false, "applied": false, "rolled_back": false, "error": e}),
    };
    let bak_path = resolve_backup_record_path(&resolved_bdir, &rec);
    if !bak_path.is_file() {
        return json!({
            "ok": false,
            "applied": false,
            "rolled_back": false,
            "error": format!("Backup file is missing on disk: {}", bak_path.display()),
        });
    }
    let bak_bytes = match fs::read(&bak_path) {
        Ok(b) => b,
        Err(e) => return json!({"ok": false, "applied": false, "rolled_back": false, "error": e.to_string()}),
    };
    let actual_bak_sha = sha256_bytes(&bak_bytes);
    if actual_bak_sha != rec.sha256 {
        return json!({
            "ok": false,
            "applied": false,
            "rolled_back": false,
            "error": format!("Backup file integrity check failed for {}: expected {}, got {}.", rec.id, rec.sha256, actual_bak_sha),
        });
    }

    let orig_path = Path::new(&rec.original_path);
    if !force {
        if let Some(exp) = expected_sha256 {
            if !orig_path.is_file() {
                return json!({
                    "ok": false,
                    "applied": false,
                    "rolled_back": false,
                    "error": format!("Target file does not exist: {}", rec.original_path),
                });
            }
            let curr_sha = sha256_file(orig_path).unwrap_or_default();
            if curr_sha != exp {
                return json!({
                    "ok": false,
                    "applied": false,
                    "rolled_back": false,
                    "error": format!("Concurrent modification detected on {} (current {curr_sha} != expected {exp}).", rec.original_path),
                });
            }
        }
    }

    let base_name = orig_path
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("")
        .to_string();

    let mut verify_json = Value::Null;
    if base_name == "hyprland.lua" || base_name == "hks-overrides.lua" {
        if let Some(cfg_dir) = orig_path.parent() {
            let entry = cfg_dir.join("hyprland.lua");
            if cfg_dir.is_dir() && entry.is_file() {
                match stage_candidate_config(cfg_dir, &entry, orig_path, &bak_bytes) {
                    Ok(staged) => {
                        let vres = verify_with_hyprland(&staged.staged_entrypoint, 20.0);
                        verify_json = serde_json::to_value(&vres).unwrap_or(Value::Null);
                        if vres.ok == Some(false) {
                            return json!({
                                "ok": false,
                                "applied": false,
                                "rolled_back": false,
                                "verify": verify_json,
                                "error": format!("Candidate validation failed: {}", vres.message),
                            });
                        }
                    }
                    Err(e) => {
                        return json!({
                            "ok": false,
                            "applied": false,
                            "rolled_back": false,
                            "verify": Value::Null,
                            "error": format!("Failed staging candidate config for validation: {e}"),
                        });
                    }
                }
            }
        }
    }

    if !apply {
        let diff_info = diff_backup(&rec.id, Some(&resolved_bdir), env, MAX_DIFF_LINES, MAX_DIFF_BYTES);
        return json!({
            "ok": true,
            "applied": false,
            "dry_run": true,
            "rolled_back": false,
            "id": rec.id,
            "original_path": rec.original_path,
            "file_name": base_name,
            "verify": verify_json,
            "diff": diff_info.get("diff").cloned().unwrap_or_else(|| json!("")),
            "identical": diff_info.get("identical").and_then(|v| v.as_bool()).unwrap_or(false),
            "warnings": collect_companion_warnings(&rec),
        });
    }

    let pre_snap = if orig_path.is_file() {
        match create_backup(
            orig_path,
            Some(&resolved_bdir),
            orig_path.parent(),
            env,
            rec.sidecar_original_path.as_deref().map(Path::new),
            Some("pre-restore"),
        ) {
            Ok(s) => Some(s),
            Err(e) => {
                return json!({
                    "ok": false,
                    "applied": false,
                    "rolled_back": false,
                    "error": e.to_string(),
                });
            }
        }
    } else {
        None
    };

    if let Err(e) = restore_backup_record(&rec, expected_sha256, force, &resolved_bdir) {
        return json!({
            "ok": false,
            "applied": false,
            "rolled_back": false,
            "error": e.to_string(),
        });
    }

    let mut reload_status = "skipped".to_string();
    let mut note = String::new();
    if reload {
        let (r_ok, r_status, r_note) = reload_for_file(orig_path);
        reload_status = r_status;
        note = r_note;
        if !r_ok {
            if let Some(ref ps) = pre_snap {
                let _ = restore_backup_record(ps, None, true, &resolved_bdir);
                let _ = reload_for_file(orig_path);
            }
            return json!({
                "ok": false,
                "applied": false,
                "rolled_back": pre_snap.is_some(),
                "restored_id": rec.id,
                "snapshot_id": pre_snap.as_ref().map(|s| s.id.as_str()),
                "original_path": rec.original_path,
                "file_name": base_name,
                "reload_status": reload_status,
                "error": format!("Post-restore reload failed ({reload_status}); rolled back automatically."),
            });
        }
    }

    json!({
        "ok": true,
        "applied": true,
        "rolled_back": false,
        "restored_id": rec.id,
        "snapshot_id": pre_snap.as_ref().map(|s| s.id.as_str()),
        "original_path": rec.original_path,
        "file_name": base_name,
        "reload_status": reload_status,
        "note": note,
        "verify": verify_json,
        "warnings": collect_companion_warnings(&rec),
    })
}
