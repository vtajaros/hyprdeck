//! Detached OS-level confirm-or-revert watchdog execution loop.

use crate::backups::{restore_backup_by_id, BackupError};
use crate::constants::ACTIVE_GUARD_FILENAME;
use crate::env::{normalize_abspath, EnvMap};
use crate::fs_safe::{pid_alive, sha256_file};
use crate::live_cmd::run_reload_and_check;
use crate::revert_guard::RevertPlan;
use chrono::Utc;
use serde_json::Value;
use std::fs::{self, OpenOptions};
use std::io::Write;
use std::path::Path;
use std::time::{Duration, Instant};

fn append_log(log_path: &str, msg: &str) {
    let ts = Utc::now().format("%Y-%m-%dT%H:%M:%SZ");
    let line = format!("[{ts}] {}\n", msg.trim_end());
    if !log_path.is_empty() {
        let p = Path::new(log_path);
        if let Some(parent) = p.parent() {
            let _ = fs::create_dir_all(parent);
        }
        if let Ok(mut f) = OpenOptions::new().create(true).append(true).open(p) {
            let _ = f.write_all(line.as_bytes());
            return;
        }
    }
    let _ = std::io::stderr().write_all(line.as_bytes());
}

fn clear_active_guard_for_plan(plan_path: &Path) {
    let abs_plan = normalize_abspath(plan_path);
    let Some(parent) = abs_plan.parent() else {
        return;
    };
    let active_path = parent.join(ACTIVE_GUARD_FILENAME);
    if !active_path.is_file() {
        return;
    }
    if let Ok(raw) = fs::read_to_string(&active_path) {
        if let Ok(val) = serde_json::from_str::<Value>(&raw) {
            if let Some(p) = val.get("plan_path").and_then(|v| v.as_str()) {
                if normalize_abspath(Path::new(p)) == abs_plan {
                    let _ = fs::remove_file(&active_path);
                }
            }
        }
    }
}

pub fn run_revert_watchdog(
    plan_path: &Path,
    timeout_seconds: f64,
    watch_pid: i32,
    ready_fd: Option<i32>,
    poll_interval_secs: f64,
) -> i32 {
    let code = run_watchdog_loop(
        plan_path,
        timeout_seconds,
        watch_pid,
        ready_fd,
        poll_interval_secs,
    );
    clear_active_guard_for_plan(plan_path);
    code
}

fn run_watchdog_loop(
    plan_path: &Path,
    timeout_seconds: f64,
    watch_pid: i32,
    ready_fd: Option<i32>,
    poll_interval_secs: f64,
) -> i32 {
    if let Some(fd) = ready_fd {
        if fd >= 0 {
            let msg = b"READY\n";
            unsafe {
                let _ = libc::write(fd, msg.as_ptr() as *const libc::c_void, msg.len());
                libc::close(fd);
            }
        }
    }

    let raw = match fs::read_to_string(plan_path) {
        Ok(s) => s,
        Err(e) => {
            eprintln!("revert-watchdog: failed reading plan: {e}");
            return 1;
        }
    };
    let plan: RevertPlan = match serde_json::from_str(&raw) {
        Ok(p) => p,
        Err(e) => {
            eprintln!("revert-watchdog: invalid plan JSON: {e}");
            return 1;
        }
    };

    let confirm_path = Path::new(&plan.confirm_path);
    let poll_dur = Duration::from_secs_f64(poll_interval_secs.max(0.01));
    let deadline = Instant::now() + Duration::from_secs_f64(timeout_seconds.max(0.01));
    let mut confirmed = false;

    loop {
        if confirm_path.exists() {
            confirmed = true;
            break;
        }
        if watch_pid > 1 && !pid_alive(watch_pid) {
            break;
        }
        let now = Instant::now();
        if now >= deadline {
            break;
        }
        let rem = deadline.saturating_duration_since(now);
        std::thread::sleep(rem.min(poll_dur));
    }

    if confirmed || confirm_path.exists() {
        append_log(
            &plan.log_path,
            &format!("Confirmed: keeping change on {}", plan.target_path),
        );
        return 0;
    }

    let env = EnvMap::from_system();
    let target = Path::new(&plan.target_path);

    if plan.created {
        if !target.exists() {
            append_log(
                &plan.log_path,
                &format!("Target already absent ({}); revert is a no-op.", plan.target_path),
            );
            return 0;
        }
        let cur_sha = sha256_file(target).unwrap_or_default();
        if cur_sha != plan.expected_current_sha256 {
            append_log(
                &plan.log_path,
                &format!(
                    "Concurrent modification on {} (sha {} != {}); skipping revert.",
                    plan.target_path, cur_sha, plan.expected_current_sha256
                ),
            );
            return 0;
        }
        if let Err(e) = fs::remove_file(target) {
            append_log(
                &plan.log_path,
                &format!("Failed removing created file {}: {e}", plan.target_path),
            );
            return 1;
        }
        append_log(
            &plan.log_path,
            &format!("Reverted created file {} (deleted).", plan.target_path),
        );
    } else {
        let Some(ref bid) = plan.backup_id else {
            append_log(
                &plan.log_path,
                &format!("Missing backup_id for {}; cannot revert.", plan.target_path),
            );
            return 1;
        };
        let bdir = plan.backup_dir.as_deref().map(Path::new);
        match restore_backup_by_id(
            bid,
            Some(&plan.expected_current_sha256),
            false,
            bdir,
            &env,
        ) {
            Ok(_) => {
                append_log(
                    &plan.log_path,
                    &format!("Reverted {} to backup {bid}.", plan.target_path),
                );
            }
            Err(BackupError::Conflict(msg)) => {
                append_log(
                    &plan.log_path,
                    &format!(
                        "Concurrent modification or already reverted on {}: {msg}",
                        plan.target_path
                    ),
                );
                return 0;
            }
            Err(BackupError::General(msg)) => {
                append_log(
                    &plan.log_path,
                    &format!("Revert failed for {}: {msg}", plan.target_path),
                );
                return 1;
            }
        }
    }

    if plan.reload_mode != "none" {
        let (ok, err) = run_reload_and_check(&plan.reload_mode);
        if !ok {
            append_log(
                &plan.log_path,
                &format!("Post-revert reload ({}) failed: {err}", plan.reload_mode),
            );
            return 1;
        }
        append_log(
            &plan.log_path,
            &format!("Post-revert reload ({}) succeeded.", plan.reload_mode),
        );
    }

    0
}
