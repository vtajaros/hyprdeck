//! Subprocess execution with timeouts, detached `setsid` spawning, Hyprland Unix-socket
//! `[[BATCH]]` IPC, and `hyprctl reload` verification.

use std::collections::HashMap;
use std::env;
use std::io::{Read, Write};
use std::os::unix::net::UnixStream;
use std::os::unix::process::CommandExt;
use std::path::PathBuf;
use std::process::{Child, Command, Stdio};
use std::time::{Duration, Instant};

pub const DEFAULT_LIVE_CMD_TIMEOUT_SECS: f64 = 5.0;
const MAX_CMD_STREAM_BYTES: usize = 4 * 1024 * 1024;

#[derive(Debug, Clone, serde::Serialize)]
pub struct LiveCmdResult {
    pub ok: bool,
    pub rc: i32,
    pub out: String,
    pub err: String,
    pub timed_out: bool,
}

fn read_stream_capped<R: Read + Send + 'static>(
    mut reader: R,
    cap: usize,
) -> std::thread::JoinHandle<Vec<u8>> {
    std::thread::spawn(move || {
        let mut buf = Vec::new();
        let mut chunk = [0u8; 65536];
        loop {
            match reader.read(&mut chunk) {
                Ok(0) => break,
                Ok(n) => {
                    let room = cap.saturating_sub(buf.len());
                    if room == 0 {
                        break;
                    }
                    buf.extend_from_slice(&chunk[..n.min(room)]);
                }
                Err(_) => break,
            }
        }
        buf
    })
}

pub fn wait_child_with_timeout(
    child: &mut Child,
    timeout: Duration,
) -> std::io::Result<Option<std::process::ExitStatus>> {
    let deadline = Instant::now() + timeout;
    loop {
        if let Some(status) = child.try_wait()? {
            return Ok(Some(status));
        }
        if Instant::now() >= deadline {
            let _ = child.kill();
            let _ = child.wait();
            return Ok(None);
        }
        std::thread::sleep(Duration::from_millis(10));
    }
}

pub fn run_live_cmd(
    argv: &[&str],
    timeout: Duration,
    extra_env: Option<&HashMap<String, String>>,
) -> LiveCmdResult {
    if argv.is_empty() || argv[0].is_empty() {
        return LiveCmdResult {
            ok: false,
            rc: -1,
            out: String::new(),
            err: "argv must be non-empty".to_string(),
            timed_out: false,
        };
    }

    let mut cmd = Command::new(argv[0]);
    cmd.args(&argv[1..])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    if let Some(e) = extra_env {
        cmd.envs(e);
    }

    let mut child = match cmd.spawn() {
        Ok(c) => c,
        Err(err) => {
            let rc = if err.kind() == std::io::ErrorKind::NotFound {
                127
            } else {
                -1
            };
            return LiveCmdResult {
                ok: false,
                rc,
                out: String::new(),
                err: err.to_string(),
                timed_out: false,
            };
        }
    };

    let out_h = child
        .stdout
        .take()
        .map(|s| read_stream_capped(s, MAX_CMD_STREAM_BYTES));
    let err_h = child
        .stderr
        .take()
        .map(|s| read_stream_capped(s, MAX_CMD_STREAM_BYTES));

    let status_res = wait_child_with_timeout(&mut child, timeout);
    let out_bytes = out_h.and_then(|h| h.join().ok()).unwrap_or_default();
    let err_bytes = err_h.and_then(|h| h.join().ok()).unwrap_or_default();
    let out = String::from_utf8_lossy(&out_bytes).to_string();
    let err = String::from_utf8_lossy(&err_bytes).to_string();

    match status_res {
        Ok(Some(st)) => {
            let rc = st.code().unwrap_or(-1);
            LiveCmdResult {
                ok: rc == 0,
                rc,
                out,
                err,
                timed_out: false,
            }
        }
        Ok(None) => LiveCmdResult {
            ok: false,
            rc: -1,
            out,
            err: if err.is_empty() {
                format!(
                    "Command '{}' timed out after {:.1}s.",
                    argv[0],
                    timeout.as_secs_f64()
                )
            } else {
                err
            },
            timed_out: true,
        },
        Err(e) => LiveCmdResult {
            ok: false,
            rc: -1,
            out,
            err: e.to_string(),
            timed_out: false,
        },
    }
}

/// Spawn a detached background process (`setsid`, stdin/stdout/stderr -> /dev/null).
pub fn spawn_detached(argv: &[&str]) -> std::io::Result<u32> {
    if argv.is_empty() {
        return Err(std::io::Error::new(
            std::io::ErrorKind::InvalidInput,
            "empty argv",
        ));
    }
    let mut cmd = Command::new(argv[0]);
    cmd.args(&argv[1..])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    unsafe {
        cmd.pre_exec(|| {
            libc::setsid();
            Ok(())
        });
    }
    let child = cmd.spawn()?;
    Ok(child.id())
}

/// Query multiple Hyprland options in a single Unix-socket `[[BATCH]]` request.
/// Returns `None` if socket is unavailable or framing doesn't match (caller falls back to `hyprctl`).
pub fn batch_getoptions_via_socket(
    option_names: &[&str],
    timeout: Duration,
) -> Option<HashMap<String, String>> {
    if option_names.is_empty() {
        return Some(HashMap::new());
    }
    let sig = env::var("HYPRLAND_INSTANCE_SIGNATURE").ok()?;
    let sig = sig.trim();
    if sig.is_empty() {
        return None;
    }
    let xdg = env::var("XDG_RUNTIME_DIR")
        .ok()
        .filter(|s| !s.trim().is_empty())
        .unwrap_or_else(|| "/tmp".to_string());
    let sock_path = PathBuf::from(xdg)
        .join("hypr")
        .join(sig)
        .join(".socket.sock");
    if !sock_path.exists() {
        return None;
    }

    let joined = option_names
        .iter()
        .map(|n| format!("j/getoption {n}"))
        .collect::<Vec<_>>()
        .join(" ; ");
    let payload = format!("[[BATCH]]{joined}");

    let mut stream = UnixStream::connect(&sock_path).ok()?;
    let _ = stream.set_read_timeout(Some(timeout));
    let _ = stream.set_write_timeout(Some(timeout));
    stream.write_all(payload.as_bytes()).ok()?;

    let mut raw = Vec::new();
    stream.read_to_end(&mut raw).ok()?;
    let text = String::from_utf8_lossy(&raw).trim().to_string();
    if text.is_empty() {
        return None;
    }
    let parts: Vec<&str> = text.split("\n\n\n").collect();
    if parts.len() != option_names.len() {
        return None;
    }
    let mut out = HashMap::with_capacity(option_names.len());
    for (name, part) in option_names.iter().zip(parts.into_iter()) {
        out.insert((*name).to_string(), part.to_string());
    }
    Some(out)
}

/// Run `hyprctl reload [config-only]` and verify `hyprctl configerrors` is empty.
pub fn run_reload_and_check(reload_mode: &str) -> (bool, String) {
    match reload_mode {
        "none" => return (true, String::new()),
        "config-only" | "full" => {}
        other => return (false, format!("Invalid reload_mode: {other:?}")),
    }

    let argv: &[&str] = if reload_mode == "config-only" {
        &["hyprctl", "reload", "config-only"]
    } else {
        &["hyprctl", "reload"]
    };
    let res = run_live_cmd(argv, Duration::from_secs(10), None);
    if !res.ok {
        let msg = if !res.err.trim().is_empty() {
            res.err.trim().to_string()
        } else if !res.out.trim().is_empty() {
            res.out.trim().to_string()
        } else {
            format!("{} exited with code {}", argv.join(" "), res.rc)
        };
        return (false, msg);
    }

    std::thread::sleep(Duration::from_secs(1));

    let err_res = run_live_cmd(&["hyprctl", "configerrors"], Duration::from_secs(5), None);
    if !err_res.ok {
        let msg = if err_res.timed_out {
            "hyprctl configerrors timed out".to_string()
        } else if !err_res.err.trim().is_empty() {
            format!("hyprctl configerrors failed: {}", err_res.err.trim())
        } else {
            format!("hyprctl configerrors exited with code {}", err_res.rc)
        };
        return (false, msg);
    }
    let trimmed = err_res.out.trim();
    if !trimmed.is_empty() {
        return (false, format!("hyprctl configerrors reported: {trimmed}"));
    }
    (true, String::new())
}
