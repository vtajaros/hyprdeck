//! Shared confirm-or-revert flow used by Display and Input risky changes.

use crate::backups::{create_backup, list_backups, restore_backup_by_id, BackupError};
use crate::constants::{OVERRIDES_FILENAME, SHA256_ABSENT};
use crate::env::{normalize_abspath, EnvMap};
use crate::fs_safe::{sha256_bytes, sha256_file};
use crate::include_block::has_include;
use crate::live_cmd::run_reload_and_check;
use crate::overrides::replace_section;
use crate::revert_guard::{
    arm, cancel, clear_active_handle, confirm, load_active_handle, save_active_handle,
    wait_pid_exit, RevertGuardHandle, RevertPlan,
};
use crate::transaction::{apply_managed_change, ManagedChangeOpts, TransactionResult, VALID_RELOAD_MODES};
use serde_json::{json, Value};
use std::fs;
use std::path::Path;
use std::time::{SystemTime, UNIX_EPOCH};

pub const DEFAULT_CONFIRM_TIMEOUT_SECS: f64 = 15.0;

#[derive(Debug, Clone)]
pub struct ConfirmFlowResult {
    pub applied: bool,
    pub errors: Vec<String>,
    pub diff: String,
    pub deadline_epoch: f64,
    pub timeout_seconds: f64,
    pub handle: Option<RevertGuardHandle>,
    pub transaction: Option<TransactionResult>,
}

#[allow(clippy::too_many_arguments)]
pub fn apply_sections_with_confirm_flow(
    section_updates: &[(&str, &str)],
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
) -> ConfirmFlowResult {
    let err_res = |msg: String| ConfirmFlowResult {
        applied: false,
        errors: vec![msg],
        diff: String::new(),
        deadline_epoch: 0.0,
        timeout_seconds,
        handle: None,
        transaction: None,
    };

    if !VALID_RELOAD_MODES.contains(&reload_mode) {
        return err_res(format!("Invalid reload_mode: {reload_mode:?}"));
    }

    let abs_cfg = normalize_abspath(config_dir);
    let abs_entry = normalize_abspath(entrypoint);
    if !abs_entry.to_string_lossy().to_lowercase().ends_with(".lua") {
        return err_res(format!(
            "Managed overrides require a Lua (.lua) entrypoint, got: {}",
            abs_entry.display()
        ));
    }
    let entry_text = match fs::read_to_string(&abs_entry) {
        Ok(s) => s,
        Err(e) => return err_res(format!("Failed reading entrypoint: {e}")),
    };
    match has_include(&entry_text) {
        Ok(true) => {}
        Ok(false) => {
            return err_res(
                "Overrides include block is not installed in hyprland.lua. Run `hyprdeck-cli overrides install-include --apply --scan-sha256 <sha>` first."
                    .to_string(),
            );
        }
        Err(e) => return err_res(format!("Malformed include block: {e}")),
    }

    let ov_path = abs_cfg.join(OVERRIDES_FILENAME);
    let existing = if ov_path.is_file() {
        fs::read_to_string(&ov_path).ok()
    } else {
        None
    };

    let mut doc = existing;
    for &(sec_name, body) in section_updates {
        match replace_section(doc.as_deref(), sec_name, body) {
            Ok(updated) => doc = Some(updated),
            Err(e) => return err_res(e),
        }
    }
    let final_text = doc.unwrap_or_default();

    if dry_run {
        let tx = apply_managed_change(&ManagedChangeOpts {
            target_path: &ov_path,
            new_bytes: final_text.as_bytes(),
            expected_sha256,
            config_dir: &abs_cfg,
            entrypoint: &abs_entry,
            reload_mode,
            verify: true,
            backup_dir,
            env,
            dry_run: true,
        });
        return ConfirmFlowResult {
            applied: false,
            errors: tx.errors.clone(),
            diff: tx.diff.clone(),
            deadline_epoch: 0.0,
            timeout_seconds,
            handle: None,
            transaction: Some(tx),
        };
    }

    // Arm-before-apply: verify expected_sha256, create pre-backup, and arm watchdog BEFORE
    // writing the file or reloading Hyprland so a crash/SIGKILL mid-apply still auto-reverts.
    let existed = ov_path.is_file();
    let sha_before = if existed {
        match sha256_file(&ov_path) {
            Ok(s) => s,
            Err(e) => return err_res(format!("Failed hashing target {}: {e}", ov_path.display())),
        }
    } else {
        SHA256_ABSENT.to_string()
    };
    if sha_before != expected_sha256 {
        return err_res(format!(
            "Concurrent modification on {}: expected sha256 {}, found {}.",
            ov_path.display(),
            expected_sha256,
            sha_before
        ));
    }

    let resolved_bdir = env.resolve_backup_dir(backup_dir);
    let pre_backup = if existed {
        match create_backup(
            &ov_path,
            Some(&resolved_bdir),
            Some(&abs_cfg),
            env,
            None,
            Some("confirm_flow"),
        ) {
            Ok(rec) => Some(rec),
            Err(e) => return err_res(format!("Pre-apply backup failed: {e}")),
        }
    } else {
        None
    };

    let candidate_sha = sha256_bytes(final_text.as_bytes());
    let plan = RevertPlan {
        backup_id: pre_backup.as_ref().map(|b| b.id.clone()),
        backup_dir: Some(resolved_bdir.to_string_lossy().to_string()),
        target_path: ov_path.to_string_lossy().to_string(),
        expected_current_sha256: candidate_sha,
        created: !existed,
        reload_mode: reload_mode.to_string(),
        confirm_path: String::new(),
        log_path: String::new(),
    };

    let handle = match arm(plan, timeout_seconds, watch_pid, state_dir, env) {
        Ok(h) => h,
        Err(e) => {
            return err_res(format!("Failed to arm revert watchdog before apply: {e}"));
        }
    };

    let now_epoch = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs_f64())
        .unwrap_or(0.0);
    let deadline_epoch = now_epoch + timeout_seconds;
    let _ = save_active_handle(&handle, deadline_epoch, timeout_seconds, state_dir, env);

    let tx = apply_managed_change(&ManagedChangeOpts {
        target_path: &ov_path,
        new_bytes: final_text.as_bytes(),
        expected_sha256,
        config_dir: &abs_cfg,
        entrypoint: &abs_entry,
        reload_mode,
        verify: true,
        backup_dir,
        env,
        dry_run: false,
    });

    if !tx.applied {
        let _ = confirm(&handle);
        cancel(&handle);
        let _ = wait_pid_exit(handle.pid, 2000);
        clear_active_handle(state_dir, env);
        return ConfirmFlowResult {
            applied: false,
            errors: tx.errors.clone(),
            diff: tx.diff.clone(),
            deadline_epoch: 0.0,
            timeout_seconds,
            handle: None,
            transaction: Some(tx),
        };
    }

    ConfirmFlowResult {
        applied: true,
        errors: Vec::new(),
        diff: tx.diff.clone(),
        deadline_epoch,
        timeout_seconds,
        handle: Some(handle),
        transaction: Some(tx),
    }
}

pub fn confirm_flow_changes(state_dir: Option<&Path>, env: &EnvMap) -> Value {
    let Some((handle, _)) = load_active_handle(state_dir, env) else {
        return json!({
            "ok": false,
            "confirmed": false,
            "error": "No active revert guard to confirm.",
        });
    };
    if let Err(e) = confirm(&handle) {
        return json!({
            "ok": false,
            "confirmed": false,
            "error": e,
        });
    }
    let _ = wait_pid_exit(handle.pid, 2000);
    clear_active_handle(state_dir, env);
    json!({
        "ok": true,
        "confirmed": true,
        "plan_path": handle.plan_path,
        "error": null,
    })
}

pub fn revert_flow_changes(state_dir: Option<&Path>, no_live: bool, env: &EnvMap) -> Value {
    let Some((handle, _)) = load_active_handle(state_dir, env) else {
        return json!({
            "ok": false,
            "reverted": false,
            "error": "No active revert guard to revert.",
        });
    };
    // Stop watchdog first and wait for it to exit so it doesn't race with our explicit revert.
    let _ = confirm(&handle);
    cancel(&handle);
    let _ = wait_pid_exit(handle.pid, 2000);

    let plan = &handle.plan;
    let target = Path::new(&plan.target_path);
    let mut already_reverted = false;

    if plan.created {
        if target.exists() {
            let cur_sha = sha256_file(target).unwrap_or_default();
            if cur_sha != plan.expected_current_sha256 {
                clear_active_handle(state_dir, env);
                return json!({
                    "ok": false,
                    "reverted": false,
                    "error": format!(
                        "Concurrent modification on {}: expected sha256 {}, found {}.",
                        target.display(),
                        plan.expected_current_sha256,
                        cur_sha
                    ),
                });
            }
            if let Err(e) = fs::remove_file(target) {
                clear_active_handle(state_dir, env);
                return json!({
                    "ok": false,
                    "reverted": false,
                    "error": format!("Failed removing created file {}: {e}", target.display()),
                });
            }
        } else {
            already_reverted = true;
        }
    } else if let Some(ref bid) = plan.backup_id {
        let bdir = plan.backup_dir.as_deref().map(Path::new);
        match restore_backup_by_id(bid, Some(&plan.expected_current_sha256), false, bdir, env) {
            Ok(_) => {}
            Err(BackupError::Conflict(e)) => {
                // Check if the watchdog already reverted the file to the backup's sha256.
                let cur_sha = sha256_file(target).unwrap_or_default();
                let bak_sha = list_backups(bdir, None, env)
                    .unwrap_or_default()
                    .into_iter()
                    .find(|r| r.id == *bid)
                    .map(|r| r.sha256)
                    .unwrap_or_default();
                if !bak_sha.is_empty() && cur_sha == bak_sha {
                    already_reverted = true;
                } else {
                    clear_active_handle(state_dir, env);
                    return json!({
                        "ok": false,
                        "reverted": false,
                        "error": e,
                    });
                }
            }
            Err(BackupError::General(e)) => {
                clear_active_handle(state_dir, env);
                return json!({
                    "ok": false,
                    "reverted": false,
                    "error": e,
                });
            }
        }
    }

    if !already_reverted && !no_live && plan.reload_mode != "none" {
        let (ok, err) = run_reload_and_check(&plan.reload_mode);
        if !ok {
            clear_active_handle(state_dir, env);
            return json!({
                "ok": false,
                "reverted": true,
                "error": format!("Reverted file, but reload failed: {err}"),
            });
        }
    }

    clear_active_handle(state_dir, env);
    json!({
        "ok": true,
        "reverted": true,
        "already_reverted": already_reverted,
        "plan_path": handle.plan_path,
        "error": null,
    })
}
