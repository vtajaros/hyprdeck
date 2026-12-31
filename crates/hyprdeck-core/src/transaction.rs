//! Transactional file-change engine for HyprDeck managed configuration files.

use crate::backups::{create_backup, restore_backup_record, BackupRecord};
use crate::constants::{OVERRIDES_FILENAME, SHA256_ABSENT};
use crate::diff::generate_unified_diff;
use crate::env::{normalize_abspath, EnvMap};
use crate::fs_safe::{atomic_write_bytes, sha256_bytes, sha256_file, FlockGuard};
use crate::include_block::{insert_include, remove_include};
use crate::live_cmd::run_reload_and_check;
use crate::verify::{stage_candidate_config, verify_with_hyprland, VerifyResult};
use serde::Serialize;
use std::fs;
use std::path::Path;

pub const VALID_RELOAD_MODES: &[&str] = &["none", "config-only", "full"];

#[derive(Debug, Clone, Serialize)]
pub struct TransactionResult {
    pub applied: bool,
    pub rolled_back: bool,
    pub created: bool,
    pub backup: Option<BackupRecord>,
    pub diff: String,
    pub verify: Option<VerifyResult>,
    pub errors: Vec<String>,
    pub sha_before: String,
    pub sha_after: String,
    pub reload_mode: String,
    pub target_path: String,
}

impl TransactionResult {
    pub fn err(target_path: &Path, reload_mode: &str, msg: impl Into<String>) -> Self {
        Self {
            applied: false,
            rolled_back: false,
            created: false,
            backup: None,
            diff: String::new(),
            verify: None,
            errors: vec![msg.into()],
            sha_before: String::new(),
            sha_after: String::new(),
            reload_mode: reload_mode.to_string(),
            target_path: target_path.to_string_lossy().to_string(),
        }
    }
}

pub struct ManagedChangeOpts<'a> {
    pub target_path: &'a Path,
    pub new_bytes: &'a [u8],
    pub expected_sha256: &'a str,
    pub config_dir: &'a Path,
    pub entrypoint: &'a Path,
    pub reload_mode: &'a str,
    pub verify: bool,
    pub backup_dir: Option<&'a Path>,
    pub env: &'a EnvMap,
    pub dry_run: bool,
}

pub fn apply_managed_change(opts: &ManagedChangeOpts<'_>) -> TransactionResult {
    let abs_target = normalize_abspath(opts.target_path);
    let abs_cfg = normalize_abspath(opts.config_dir);
    let abs_entry = normalize_abspath(opts.entrypoint);

    if !VALID_RELOAD_MODES.contains(&opts.reload_mode) {
        return TransactionResult::err(
            &abs_target,
            opts.reload_mode,
            format!("Invalid reload_mode: {:?}", opts.reload_mode),
        );
    }

    // Serialize concurrent writers to the same managed target so SHA256 check + write is atomic.
    let _target_lock = if !opts.dry_run {
        let key = sha256_bytes(abs_target.to_string_lossy().as_bytes());
        let lock_path = opts
            .env
            .resolve_data_app_dir()
            .join("locks")
            .join(format!("tx-{}.lock", &key[..16]));
        FlockGuard::lock_exclusive(&lock_path, false).ok()
    } else {
        None
    };

    if abs_target.exists() && !abs_target.is_file() {
        return TransactionResult::err(
            &abs_target,
            opts.reload_mode,
            format!("Target path is not a regular file: {}", abs_target.display()),
        );
    }
    let existed = abs_target.is_file();
    let (old_bytes, sha_before) = if existed {
        match fs::read(&abs_target) {
            Ok(b) => {
                let s = sha256_bytes(&b);
                (b, s)
            }
            Err(e) => {
                return TransactionResult::err(
                    &abs_target,
                    opts.reload_mode,
                    format!("Failed reading target {}: {e}", abs_target.display()),
                );
            }
        }
    } else {
        (Vec::new(), SHA256_ABSENT.to_string())
    };

    if sha_before != opts.expected_sha256 {
        return TransactionResult {
            applied: false,
            rolled_back: false,
            created: !existed,
            backup: None,
            diff: String::new(),
            verify: None,
            errors: vec![format!(
                "Concurrent modification on {}: expected sha256 {}, found {}.",
                abs_target.display(),
                opts.expected_sha256,
                sha_before
            )],
            sha_before,
            sha_after: String::new(),
            reload_mode: opts.reload_mode.to_string(),
            target_path: abs_target.to_string_lossy().to_string(),
        };
    }

    let sha_after = sha256_bytes(opts.new_bytes);
    let old_text = String::from_utf8_lossy(&old_bytes);
    let new_text = String::from_utf8_lossy(opts.new_bytes);
    let fname = abs_target
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("config");
    let diff = generate_unified_diff(&old_text, &new_text, fname);

    let mut verify_res: Option<VerifyResult> = None;
    if opts.verify && abs_cfg.is_dir() && abs_entry.is_file() {
        match stage_candidate_config(&abs_cfg, &abs_entry, &abs_target, opts.new_bytes) {
            Ok(staged) => {
                let vr = verify_with_hyprland(&staged.staged_entrypoint, 20.0);
                let failed = vr.ok == Some(false);
                let msg = vr.message.clone();
                verify_res = Some(vr);
                if failed {
                    return TransactionResult {
                        applied: false,
                        rolled_back: false,
                        created: !existed,
                        backup: None,
                        diff,
                        verify: verify_res,
                        errors: vec![format!("Configuration verification failed: {msg}")],
                        sha_before,
                        sha_after,
                        reload_mode: opts.reload_mode.to_string(),
                        target_path: abs_target.to_string_lossy().to_string(),
                    };
                }
            }
            Err(e) => {
                return TransactionResult {
                    applied: false,
                    rolled_back: false,
                    created: !existed,
                    backup: None,
                    diff,
                    verify: None,
                    errors: vec![format!("Failed staging candidate config: {e}")],
                    sha_before,
                    sha_after,
                    reload_mode: opts.reload_mode.to_string(),
                    target_path: abs_target.to_string_lossy().to_string(),
                };
            }
        }
    }

    if opts.dry_run {
        return TransactionResult {
            applied: false,
            rolled_back: false,
            created: !existed,
            backup: None,
            diff,
            verify: verify_res,
            errors: Vec::new(),
            sha_before,
            sha_after,
            reload_mode: opts.reload_mode.to_string(),
            target_path: abs_target.to_string_lossy().to_string(),
        };
    }

    let resolved_bdir = opts.env.resolve_backup_dir(opts.backup_dir);
    let backup = if existed {
        match create_backup(
            &abs_target,
            Some(&resolved_bdir),
            Some(&abs_cfg),
            opts.env,
            None,
            Some("edit"),
        ) {
            Ok(rec) => Some(rec),
            Err(e) => {
                return TransactionResult {
                    applied: false,
                    rolled_back: false,
                    created: false,
                    backup: None,
                    diff,
                    verify: verify_res,
                    errors: vec![format!("Backup creation failed: {e}")],
                    sha_before,
                    sha_after,
                    reload_mode: opts.reload_mode.to_string(),
                    target_path: abs_target.to_string_lossy().to_string(),
                };
            }
        }
    } else {
        None
    };

    if let Err(e) = atomic_write_bytes(
        &abs_target,
        opts.new_bytes,
        if existed { Some(&abs_target) } else { None },
    ) {
        return TransactionResult {
            applied: false,
            rolled_back: false,
            created: !existed,
            backup,
            diff,
            verify: verify_res,
            errors: vec![format!("Atomic write failed: {e}")],
            sha_before,
            sha_after,
            reload_mode: opts.reload_mode.to_string(),
            target_path: abs_target.to_string_lossy().to_string(),
        };
    }

    if opts.reload_mode != "none" {
        let (ok, err) = run_reload_and_check(opts.reload_mode);
        if !ok {
            let mut rolled_back = false;
            if let Some(ref bak) = backup {
                if restore_backup_record(bak, None, true, &resolved_bdir).is_ok() {
                    rolled_back = true;
                    let _ = run_reload_and_check(opts.reload_mode);
                }
            } else if !existed && fs::remove_file(&abs_target).is_ok() {
                rolled_back = true;
                let _ = run_reload_and_check(opts.reload_mode);
            }
            return TransactionResult {
                applied: false,
                rolled_back,
                created: !existed,
                backup,
                diff,
                verify: verify_res,
                errors: vec![format!(
                    "Post-write reload ({}) failed: {err}{}",
                    opts.reload_mode,
                    if rolled_back { " (rolled back)" } else { "" }
                )],
                sha_before,
                sha_after,
                reload_mode: opts.reload_mode.to_string(),
                target_path: abs_target.to_string_lossy().to_string(),
            };
        }
    }

    let final_sha = sha256_file(&abs_target).unwrap_or(sha_after);
    TransactionResult {
        applied: true,
        rolled_back: false,
        created: !existed,
        backup,
        diff,
        verify: verify_res,
        errors: Vec::new(),
        sha_before,
        sha_after: final_sha,
        reload_mode: opts.reload_mode.to_string(),
        target_path: abs_target.to_string_lossy().to_string(),
    }
}

pub fn install_include_block(
    config_dir: &Path,
    entrypoint: &Path,
    expected_sha256: &str,
    reload_mode: &str,
    backup_dir: Option<&Path>,
    env: &EnvMap,
    dry_run: bool,
) -> TransactionResult {
    let abs_entry = normalize_abspath(entrypoint);
    if !abs_entry.to_string_lossy().to_lowercase().ends_with(".lua") {
        return TransactionResult::err(
            &abs_entry,
            reload_mode,
            format!("Overrides include block requires a Lua (.lua) entrypoint, got: {}", abs_entry.display()),
        );
    }
    let raw = match fs::read_to_string(&abs_entry) {
        Ok(s) => s,
        Err(e) => {
            return TransactionResult::err(
                &abs_entry,
                reload_mode,
                format!("Failed reading entrypoint {}: {e}", abs_entry.display()),
            );
        }
    };
    let updated = match insert_include(&raw) {
        Ok(s) => s,
        Err(e) => return TransactionResult::err(&abs_entry, reload_mode, e),
    };
    if !dry_run {
        let ov_path = normalize_abspath(config_dir).join(crate::constants::OVERRIDES_FILENAME);
        if !ov_path.exists() {
            let empty_doc = crate::overrides::create_overrides_text();
            let _ = atomic_write_bytes(&ov_path, empty_doc.as_bytes(), None);
        }
    }
    apply_managed_change(&ManagedChangeOpts {
        target_path: &abs_entry,
        new_bytes: updated.as_bytes(),
        expected_sha256,
        config_dir,
        entrypoint: &abs_entry,
        reload_mode,
        verify: true,
        backup_dir,
        env,
        dry_run,
    })
}

pub fn uninstall_include_block(
    config_dir: &Path,
    entrypoint: &Path,
    expected_sha256: &str,
    reload_mode: &str,
    backup_dir: Option<&Path>,
    env: &EnvMap,
    dry_run: bool,
) -> TransactionResult {
    let abs_entry = normalize_abspath(entrypoint);
    let raw = match fs::read_to_string(&abs_entry) {
        Ok(s) => s,
        Err(e) => {
            return TransactionResult::err(
                &abs_entry,
                reload_mode,
                format!("Failed reading entrypoint {}: {e}", abs_entry.display()),
            );
        }
    };
    let updated = match remove_include(&raw) {
        Ok(s) => s,
        Err(e) => return TransactionResult::err(&abs_entry, reload_mode, e),
    };
    apply_managed_change(&ManagedChangeOpts {
        target_path: &abs_entry,
        new_bytes: updated.as_bytes(),
        expected_sha256,
        config_dir,
        entrypoint: &abs_entry,
        reload_mode,
        verify: true,
        backup_dir,
        env,
        dry_run,
    })
}

pub fn overrides_path_for(config_dir: &Path) -> std::path::PathBuf {
    normalize_abspath(config_dir).join(OVERRIDES_FILENAME)
}
