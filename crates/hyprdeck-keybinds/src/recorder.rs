//! Interactive keybind recorder submap coordinator (`hks_record`) and detached 20s watchdog.

use hyprdeck_core::fs_safe::pid_alive;
use hyprdeck_core::live_cmd::run_live_cmd;
use hyprdeck_core::lua_encode::encode_lua_string;
use serde_json::{json, Value};
use std::collections::HashSet;
use std::fs;
use std::os::unix::process::CommandExt;
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

pub const HYPRDECK_RECORD_SUBMAP: &str = "hks_record";
pub const DEFAULT_WATCHDOG_TIMEOUT: f64 = 20.0;

const DUMMY_KEY_CANDIDATES: &[&str] = &[
    "XF86Tools",
    "XF86Launch5",
    "XF86Launch6",
    "XF86Launch7",
    "XF86Launch8",
    "XF86Launch9",
    "XF86Explorer",
    "XF86Shop",
];

pub fn get_submap() -> String {
    let res = run_live_cmd(&["hyprctl", "submap"], Duration::from_secs(5), None);
    if res.ok {
        res.out.trim().to_string()
    } else {
        String::new()
    }
}

pub fn get_free_dummy_key() -> &'static str {
    let mut bound: HashSet<String> = HashSet::new();
    let res = run_live_cmd(&["hyprctl", "binds", "-j"], Duration::from_secs(5), None);
    if res.ok {
        if let Ok(Value::Array(arr)) = serde_json::from_str::<Value>(&res.out) {
            for b in arr {
                if b.get("submap").and_then(|v| v.as_str()) != Some(HYPRDECK_RECORD_SUBMAP) {
                    if let Some(k) = b.get("key").and_then(|v| v.as_str()) {
                        bound.insert(k.to_lowercase());
                    }
                }
            }
        }
    }
    for &cand in DUMMY_KEY_CANDIDATES {
        if !bound.contains(&cand.to_lowercase()) {
            return cand;
        }
    }
    "XF86Launch9"
}

/// Walk `/proc/<pid>/stat` (using `rfind(')')` for safe comm parsing) to find nearest `quickshell` ancestor.
pub fn resolve_watch_pid(explicit_pid: Option<i32>) -> i32 {
    if let Some(p) = explicit_pid {
        return p;
    }
    let ppid = unsafe { libc::getppid() };
    let mut cur = ppid;
    let mut visited = HashSet::new();
    while cur > 1 && visited.insert(cur) {
        if let Ok(bytes) = fs::read(format!("/proc/{cur}/cmdline")) {
            let cmd = String::from_utf8_lossy(&bytes)
                .replace('\0', " ")
                .to_lowercase();
            if cmd.contains("quickshell") {
                return cur;
            }
        }
        let Ok(stat) = fs::read_to_string(format!("/proc/{cur}/stat")) else {
            break;
        };
        let Some(rparen) = stat.rfind(')') else {
            break;
        };
        let rest = stat.get(rparen + 2..).unwrap_or("");
        let mut fields = rest.split_whitespace();
        let _state = fields.next();
        let next_pid = fields
            .next()
            .and_then(|s| s.parse::<i32>().ok())
            .unwrap_or(0);
        cur = next_pid;
    }
    ppid
}

fn spawn_recorder_watchdog(submap: &str, timeout_secs: f64, watch_pid: i32) -> Result<i32, String> {
    let mut fds = [0i32; 2];
    if unsafe { libc::pipe(fds.as_mut_ptr()) } != 0 {
        return Err(format!("pipe() failed: {}", std::io::Error::last_os_error()));
    }
    let read_fd = fds[0];
    let write_fd = fds[1];
    unsafe {
        libc::fcntl(read_fd, libc::F_SETFD, libc::FD_CLOEXEC);
        libc::fcntl(write_fd, libc::F_SETFD, libc::FD_CLOEXEC);
    }

    let exe = std::env::current_exe().map_err(|e| e.to_string())?;
    let mut cmd = Command::new(&exe);
    cmd.args([
        "internal-recorder-watchdog",
        "--submap",
        submap,
        "--timeout",
        &timeout_secs.to_string(),
        "--watch-pid",
        &watch_pid.to_string(),
        "--ready-fd",
        &write_fd.to_string(),
    ])
    .stdin(Stdio::null())
    .stdout(Stdio::null())
    .stderr(Stdio::null());

    unsafe {
        cmd.pre_exec(move || {
            libc::setsid();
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
            return Err(format!("Failed spawning recorder watchdog: {e}"));
        }
    };
    unsafe {
        libc::close(write_fd);
    }

    let mut buf = [0u8; 64];
    let mut n_read = 0usize;
    let mut pfd = libc::pollfd {
        fd: read_fd,
        events: libc::POLLIN,
        revents: 0,
    };
    let prc = unsafe { libc::poll(&mut pfd, 1, 3000) };
    if prc > 0 && (pfd.revents & libc::POLLIN) != 0 {
        let r = unsafe { libc::read(read_fd, buf.as_mut_ptr() as *mut libc::c_void, 64) };
        if r > 0 {
            n_read = r as usize;
        }
    }
    unsafe {
        libc::close(read_fd);
    }

    if !buf[..n_read].starts_with(b"READY") {
        let _ = child.kill();
        let _ = child.wait();
        return Err("Recorder watchdog failed READY handshake".to_string());
    }
    Ok(child.id() as i32)
}

pub fn run_recorder_watchdog(
    submap: &str,
    timeout_secs: f64,
    watch_pid: i32,
    ready_fd: Option<i32>,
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
    let deadline = Instant::now() + Duration::from_secs_f64(timeout_secs.max(0.5));
    let poll = Duration::from_millis(200);
    loop {
        if watch_pid > 1 && !pid_alive(watch_pid) {
            break;
        }
        if Instant::now() >= deadline {
            break;
        }
        std::thread::sleep(poll);
    }
    if get_submap() == submap {
        let _ = run_live_cmd(&["hyprctl", "dispatch", "submap", "reset"], Duration::from_secs(3), None);
        if get_submap() == submap {
            let _ = run_live_cmd(
                &["hyprctl", "dispatch", r#"hl.dsp.submap("reset")"#],
                Duration::from_secs(3),
                None,
            );
        }
    }
    0
}

fn unbind_recorder_dummy_keys() {
    let res = run_live_cmd(&["hyprctl", "binds", "-j"], Duration::from_secs(3), None);
    if !res.ok {
        return;
    }
    let Ok(Value::Array(arr)) = serde_json::from_str::<Value>(&res.out) else {
        return;
    };
    for b in arr {
        let sm = b.get("submap").and_then(|v| v.as_str()).unwrap_or("");
        if sm != HYPRDECK_RECORD_SUBMAP {
            continue;
        }
        if let Some(key) = b.get("key").and_then(|v| v.as_str()).filter(|s| !s.is_empty()) {
            let _ = run_live_cmd(
                &["hyprctl", "keyword", "unbind", &format!(", {key}")],
                Duration::from_secs(2),
                None,
            );
        }
    }
}

pub fn recorder_enter(timeout_secs: f64) -> Value {
    let key = get_free_dummy_key();
    let submap_lit = encode_lua_string(HYPRDECK_RECORD_SUBMAP, false).unwrap();
    let key_lit = encode_lua_string(key, false).unwrap();
    let script = format!(
        "hl.define_submap({submap_lit}, function() hl.bind(\"\", {key_lit}, hl.dsp.submap(\"reset\")) end)"
    );
    let _ = run_live_cmd(&["hyprctl", "eval", &script], Duration::from_secs(5), None);

    let watch_pid = resolve_watch_pid(None);
    let wd_pid = match spawn_recorder_watchdog(HYPRDECK_RECORD_SUBMAP, timeout_secs, watch_pid) {
        Ok(p) => p,
        Err(e) => {
            return json!({
                "ok": false,
                "active": false,
                "error": e,
                "reason": e,
                "message": e,
            })
        }
    };

    let mut enter_res = run_live_cmd(
        &["hyprctl", "dispatch", "submap", HYPRDECK_RECORD_SUBMAP],
        Duration::from_secs(5),
        None,
    );
    if !enter_res.ok || get_submap() != HYPRDECK_RECORD_SUBMAP {
        let lua_dispatch = format!("hl.dsp.submap({submap_lit})");
        let lua_res = run_live_cmd(
            &["hyprctl", "dispatch", &lua_dispatch],
            Duration::from_secs(5),
            None,
        );
        if lua_res.ok && get_submap() == HYPRDECK_RECORD_SUBMAP {
            enter_res = lua_res;
        }
    }
    if !enter_res.ok {
        let msg = format!("Failed entering submap: {}", enter_res.err.trim());
        return json!({
            "ok": false,
            "active": false,
            "error": msg,
            "reason": msg,
            "message": msg,
        });
    }
    json!({
        "ok": true,
        "active": true,
        "strategy": "passthrough",
        "reason": null,
        "submap": HYPRDECK_RECORD_SUBMAP,
        "watchdog_pid": wd_pid,
        "timeout": timeout_secs,
    })
}

pub fn recorder_leave() -> Value {
    for _ in 0..3 {
        let _ = run_live_cmd(
            &["hyprctl", "dispatch", "submap", "reset"],
            Duration::from_secs(3),
            None,
        );
        if get_submap() == HYPRDECK_RECORD_SUBMAP {
            let _ = run_live_cmd(
                &["hyprctl", "dispatch", r#"hl.dsp.submap("reset")"#],
                Duration::from_secs(3),
                None,
            );
        }
        if get_submap() != HYPRDECK_RECORD_SUBMAP {
            unbind_recorder_dummy_keys();
            return json!({"ok": true, "active": false, "submap": get_submap()});
        }
    }
    let msg = "Failed to leave recorder submap.";
    json!({
        "ok": false,
        "active": true,
        "error": msg,
        "reason": msg,
        "message": msg,
    })
}

pub fn recorder_heal() -> Value {
    if get_submap() == HYPRDECK_RECORD_SUBMAP {
        let res = recorder_leave();
        return json!({"ok": res.get("ok").and_then(|v| v.as_bool()).unwrap_or(false), "healed": true});
    }
    json!({"ok": true, "healed": false, "submap": get_submap()})
}

pub fn recorder_status() -> Value {
    let sm = get_submap();
    json!({
        "ok": true,
        "active": sm == HYPRDECK_RECORD_SUBMAP,
        "submap": sm,
    })
}
