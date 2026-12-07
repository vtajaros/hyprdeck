//! Confirm-or-revert guard using a detached OS watchdog process (`setsid` + `READY` pipe handshake).

use crate::constants::{ACTIVE_GUARD_FILENAME, WATCHDOG_LOG_FILENAME};
use crate::env::EnvMap;
use crate::fs_safe::{pid_alive, sha256_bytes, write_private_bytes};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::fs;
use std::os::unix::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{SystemTime, UNIX_EPOCH};

static GUARD_SEQ: AtomicU64 = AtomicU64::new(0);

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct RevertPlan {
    pub backup_id: Option<String>,
    pub backup_dir: Option<String>,
    pub target_path: String,
    pub expected_current_sha256: String,
    pub created: bool,
    pub reload_mode: String,
    pub confirm_path: String,
    pub log_path: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct RevertGuardHandle {
    pub plan_path: String,
    pub confirm_path: String,
    pub log_path: String,
    pub pid: i32,
    pub plan: RevertPlan,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ActiveGuardRecord {
    pub plan_path: String,
    pub confirm_path: String,
    pub log_path: String,
    pub pid: i32,
    pub deadline_epoch: f64,
    pub timeout_seconds: f64,
    pub plan: RevertPlan,
}

fn generate_guard_id() -> String {
    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    let seq = GUARD_SEQ.fetch_add(1, Ordering::Relaxed);
    let seed = format!("{}-{}-{seq}", std::process::id(), now);
    sha256_bytes(seed.as_bytes())[..12].to_string()
}

pub fn confirm(handle: &RevertGuardHandle) -> Result<(), String> {
    write_private_bytes(Path::new(&handle.confirm_path), b"CONFIRMED\n")
        .map_err(|e| format!("Failed to write confirm file: {e}"))
}

pub fn cancel(handle: &RevertGuardHandle) {
    if handle.pid > 1 {
        unsafe {
            let _ = libc::kill(handle.pid, libc::SIGTERM);
        }
    }
}

pub fn load_active_handle(
    state_dir: Option<&Path>,
    env: &EnvMap,
) -> Option<(RevertGuardHandle, ActiveGuardRecord)> {
    let resolved = env.resolve_state_dir(state_dir);
    let active_path = resolved.join(ACTIVE_GUARD_FILENAME);
    let raw = fs::read_to_string(&active_path).ok()?;
    let rec: ActiveGuardRecord = serde_json::from_str(&raw).ok()?;
    let handle = RevertGuardHandle {
        plan_path: rec.plan_path.clone(),
        confirm_path: rec.confirm_path.clone(),
        log_path: rec.log_path.clone(),
        pid: rec.pid,
        plan: rec.plan.clone(),
    };
    Some((handle, rec))
}

pub fn save_active_handle(
    handle: &RevertGuardHandle,
    deadline_epoch: f64,
    timeout_seconds: f64,
    state_dir: Option<&Path>,
    env: &EnvMap,
) -> Result<PathBuf, String> {
    let resolved = env.resolve_state_dir(state_dir);
    fs::create_dir_all(&resolved).map_err(|e| e.to_string())?;
    let active_path = resolved.join(ACTIVE_GUARD_FILENAME);
    let payload = ActiveGuardRecord {
        plan_path: handle.plan_path.clone(),
        confirm_path: handle.confirm_path.clone(),
        log_path: handle.log_path.clone(),
        pid: handle.pid,
        deadline_epoch,
        timeout_seconds,
        plan: handle.plan.clone(),
    };
    let mut text = serde_json::to_string_pretty(&payload).map_err(|e| e.to_string())?;
    text.push('\n');
    write_private_bytes(&active_path, text.as_bytes()).map_err(|e| e.to_string())?;
    Ok(active_path)
}

pub fn clear_active_handle(state_dir: Option<&Path>, env: &EnvMap) {
    let resolved = env.resolve_state_dir(state_dir);
    let active_path = resolved.join(ACTIVE_GUARD_FILENAME);
    if active_path.is_file() {
        let _ = fs::remove_file(&active_path);
    }
}

/// Resolve watch PID spec: None/"" -> 0 (timeout-only), "ppid" -> parent PID, or integer PID.
pub fn parse_watch_pid_arg(raw: Option<&str>) -> Result<i32, String> {
    match raw.map(|s| s.trim()) {
        None | Some("") => Ok(0),
        Some(s) if s.eq_ignore_ascii_case("ppid") => Ok(unsafe { libc::getppid() }),
        Some(other) => other
            .parse::<i32>()
            .map_err(|_| format!("Invalid --watch-pid value: {other:?}")),
    }
}

/// Wait up to `timeout_ms` for `pid` to exit.
pub fn wait_pid_exit(pid: i32, timeout_ms: u64) -> bool {
    if pid <= 1 {
        return true;
    }
    let deadline = std::time::Instant::now() + std::time::Duration::from_millis(timeout_ms);
    while std::time::Instant::now() < deadline {
        if !pid_alive(pid) {
            return true;
        }
        std::thread::sleep(std::time::Duration::from_millis(25));
    }
    !pid_alive(pid)
}

fn resolve_watchdog_exe(env: &EnvMap) -> Result<PathBuf, String> {
    if let Some(p) = env.get_hyprdeck("CLI_BIN") {
        let pb = env.expand_and_abspath(&p);
        if pb.is_file() {
            return Ok(pb);
        }
    }
    let cur = std::env::current_exe()
        .map_err(|e| format!("Failed resolving current_exe for watchdog: {e}"))?;
    if cur.file_name().and_then(|s| s.to_str()) == Some("hyprdeck-cli") {
        return Ok(cur);
    }
    if let Some(dir) = cur.parent() {
        let sibling = dir.join("hyprdeck-cli");
        if sibling.is_file() {
            return Ok(sibling);
        }
        if let Some(parent_dir) = dir.parent() {
            let parent_cli = parent_dir.join("hyprdeck-cli");
            if parent_cli.is_file() {
                return Ok(parent_cli);
            }
        }
    }
    Ok(cur)
}

/// Write a private (0600) revert-plan JSON and spawn the detached revert watchdog.
/// Uses `pipe(2)` + `setsid(2)` + `FD_CLOEXEC`-cleared `write_fd` so `READY` handshake succeeds.
pub fn arm(
    mut plan: RevertPlan,
    timeout_seconds: f64,
    watch_pid: Option<i32>,
    state_dir: Option<&Path>,
    env: &EnvMap,
) -> Result<RevertGuardHandle, String> {
    let resolved_state = env.resolve_state_dir(state_dir);
    fs::create_dir_all(&resolved_state).map_err(|e| e.to_string())?;

    if let Some((prev_handle, _)) = load_active_handle(Some(&resolved_state), env) {
        let _ = confirm(&prev_handle);
        cancel(&prev_handle);
        clear_active_handle(Some(&resolved_state), env);
    }

    let guard_id = generate_guard_id();
    let plan_path = resolved_state.join(format!("plan-{guard_id}.json"));
    if plan.confirm_path.is_empty() {
        plan.confirm_path = resolved_state
            .join(format!("confirm-{guard_id}"))
            .to_string_lossy()
            .to_string();
    } else {
        plan.confirm_path = env
            .expand_and_abspath(&plan.confirm_path)
            .to_string_lossy()
            .to_string();
    }
    if plan.log_path.is_empty() {
        plan.log_path = resolved_state
            .join(WATCHDOG_LOG_FILENAME)
            .to_string_lossy()
            .to_string();
    } else {
        plan.log_path = env
            .expand_and_abspath(&plan.log_path)
            .to_string_lossy()
            .to_string();
    }
    plan.target_path = env
        .expand_and_abspath(&plan.target_path)
        .to_string_lossy()
        .to_string();

    let mut plan_json = serde_json::to_string_pretty(&plan).map_err(|e| e.to_string())?;
    plan_json.push('\n');
    write_private_bytes(&plan_path, plan_json.as_bytes()).map_err(|e| e.to_string())?;

    let target_pid = watch_pid.unwrap_or(0);

    let mut fds = [0i32; 2];
    if unsafe { libc::pipe(fds.as_mut_ptr()) } != 0 {
        return Err(format!(
            "pipe() failed: {}",
            std::io::Error::last_os_error()
        ));
    }
    let read_fd = fds[0];
    let write_fd = fds[1];
    // Mark read_fd CLOEXEC so child doesn't inherit read end.
    unsafe {
        libc::fcntl(read_fd, libc::F_SETFD, libc::FD_CLOEXEC);
        libc::fcntl(write_fd, libc::F_SETFD, libc::FD_CLOEXEC);
    }

    let exe = resolve_watchdog_exe(env)?;

    let mut cmd = Command::new(&exe);
    cmd.args([
        "internal-revert-watchdog",
        "--plan",
        &plan_path.to_string_lossy(),
        "--timeout",
        &timeout_seconds.to_string(),
        "--watch-pid",
        &target_pid.to_string(),
        "--ready-fd",
        &write_fd.to_string(),
    ])
    .stdin(Stdio::null())
    .stdout(Stdio::null())
    .stderr(Stdio::null())
    .envs(env.as_map());

    unsafe {
        cmd.pre_exec(move || {
            libc::setsid();
            // Clear FD_CLOEXEC strictly on write_fd so the watchdog inherits it.
            let flags = libc::fcntl(write_fd, libc::F_GETFD);
            if flags >= 0 {
                libc::fcntl(write_fd, libc::F_SETFD, flags & !libc::FD_CLOEXEC);
            }
            Ok(())
        });
    }

    let mut child = match cmd.spawn() {
        Ok(c) => c,
        Err(e) => {
            unsafe {
                libc::close(read_fd);
                libc::close(write_fd);
            }
            return Err(format!("Failed to spawn detached revert watchdog: {e}"));
        }
    };

    // Parent closes write end immediately.
    unsafe {
        libc::close(write_fd);
    }

    // Poll read_fd up to 3 seconds for READY, retrying on EINTR.
    let mut ready_buf = [0u8; 64];
    let mut n_read = 0usize;
    let poll_deadline = std::time::Instant::now() + std::time::Duration::from_millis(3000);
    loop {
        let rem = poll_deadline
            .saturating_duration_since(std::time::Instant::now())
            .as_millis() as i32;
        if rem <= 0 {
            break;
        }
        let mut pfd = libc::pollfd {
            fd: read_fd,
            events: libc::POLLIN,
            revents: 0,
        };
        let prc = unsafe { libc::poll(&mut pfd, 1, rem) };
        if prc < 0 {
            if std::io::Error::last_os_error().raw_os_error() == Some(libc::EINTR) {
                continue;
            }
            break;
        }
        if prc > 0 && (pfd.revents & libc::POLLIN) != 0 {
            let r = unsafe { libc::read(read_fd, ready_buf.as_mut_ptr() as *mut libc::c_void, 64) };
            if r > 0 {
                n_read = r as usize;
            }
        }
        break;
    }
    unsafe {
        libc::close(read_fd);
    }

    if !ready_buf[..n_read].starts_with(b"READY") {
        let _ = child.kill();
        let _ = child.wait();
        return Err("Detached watchdog failed READY handshake".to_string());
    }

    let pid = child.id() as i32;
    Ok(RevertGuardHandle {
        plan_path: plan_path.to_string_lossy().to_string(),
        confirm_path: plan.confirm_path.clone(),
        log_path: plan.log_path.clone(),
        pid,
        plan,
    })
}

pub fn active_guard_status_json(state_dir: Option<&Path>, env: &EnvMap) -> Value {
    match load_active_handle(state_dir, env) {
        Some((h, rec)) => json!({
            "active": true,
            "pid": h.pid,
            "plan_path": h.plan_path,
            "confirm_path": h.confirm_path,
            "deadline_epoch": rec.deadline_epoch,
            "timeout_seconds": rec.timeout_seconds,
        }),
        None => json!({"active": false}),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parse_watch_pid_defaults_to_zero_and_handles_ppid_case_insensitively() {
        assert_eq!(parse_watch_pid_arg(None).unwrap(), 0);
        assert_eq!(parse_watch_pid_arg(Some("")).unwrap(), 0);
        assert_eq!(parse_watch_pid_arg(Some("  ")).unwrap(), 0);
        assert_eq!(parse_watch_pid_arg(Some("12345")).unwrap(), 12345);
        assert!(parse_watch_pid_arg(Some("PPID")).unwrap() > 0);
        assert!(parse_watch_pid_arg(Some("ppid")).unwrap() > 0);
        assert!(parse_watch_pid_arg(Some("not-a-pid")).is_err());
    }
}
