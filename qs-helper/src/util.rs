use std::env;
use std::io::{self, Read};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::time::{Duration, Instant};

pub fn home_dir() -> PathBuf {
    if let Some(h) = env::var_os("HOME").filter(|v| !v.is_empty()) {
        return PathBuf::from(h);
    }
    if let Some(u) = env::var_os("USER").filter(|v| !v.is_empty()) {
        return PathBuf::from("/home").join(u);
    }
    PathBuf::from(".")
}

pub fn xdg_config_home() -> PathBuf {
    env::var_os("XDG_CONFIG_HOME")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home_dir().join(".config"))
}

pub fn xdg_data_home() -> PathBuf {
    env::var_os("XDG_DATA_HOME")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home_dir().join(".local/share"))
}

pub fn xdg_state_home() -> PathBuf {
    env::var_os("XDG_STATE_HOME")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home_dir().join(".local/state"))
}

pub fn env_hyprdeck(suffix: &str) -> Option<String> {
    let primary = format!("HYPRDECK_{suffix}");
    if let Ok(v) = env::var(&primary) {
        let t = v.trim();
        if !t.is_empty() {
            return Some(t.to_string());
        }
    }
    let legacy = format!("HKS_{suffix}");
    if let Ok(v) = env::var(&legacy) {
        let t = v.trim();
        if !t.is_empty() {
            return Some(t.to_string());
        }
    }
    None
}

pub fn expand_tilde(raw: &str) -> PathBuf {
    let trimmed = raw.trim();
    if trimmed == "~" {
        return home_dir();
    }
    if let Some(rest) = trimmed.strip_prefix("~/") {
        return home_dir().join(rest);
    }
    PathBuf::from(trimmed)
}

pub fn hex_lower(bytes: &[u8]) -> String {
    const HEX: &[u8; 16] = b"0123456789abcdef";
    let mut out = String::with_capacity(bytes.len() * 2);
    for &b in bytes {
        out.push(HEX[(b >> 4) as usize] as char);
        out.push(HEX[(b & 0x0f) as usize] as char);
    }
    out
}

pub fn atomic_write_bytes(path: &Path, data: &[u8]) -> io::Result<()> {
    hyprdeck_core::fs_safe::atomic_write_bytes(path, data, None)
}

pub fn wait_child_with_timeout(child: &mut Child, timeout: Duration) -> io::Result<Option<std::process::ExitStatus>> {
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

pub fn run_capture_capped(
    program: &str,
    args: &[&str],
    max_bytes: usize,
    timeout: Duration,
) -> Option<(i32, Vec<u8>)> {
    let mut child = Command::new(program)
        .args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .ok()?;

    let mut stdout = child.stdout.take()?;
    let (tx, rx) = std::sync::mpsc::channel::<Vec<u8>>();
    let reader_handle = std::thread::spawn(move || {
        let mut buf = Vec::new();
        let mut chunk = [0u8; 65536];
        loop {
            match stdout.read(&mut chunk) {
                Ok(0) => break,
                Ok(n) => {
                    if buf.len() + n > max_bytes {
                        let _ = tx.send(Vec::new());
                        return false;
                    }
                    buf.extend_from_slice(&chunk[..n]);
                }
                Err(_) => break,
            }
        }
        let _ = tx.send(buf);
        true
    });

    let deadline = Instant::now() + timeout;
    let status = loop {
        match child.try_wait() {
            Ok(Some(st)) => break Some(st),
            Ok(None) => {
                if Instant::now() >= deadline {
                    let _ = child.kill();
                    let _ = child.wait();
                    break None;
                }
                std::thread::sleep(Duration::from_millis(8));
            }
            Err(_) => {
                let _ = child.kill();
                let _ = child.wait();
                break None;
            }
        }
    };

    let Some(st) = status else {
        let _ = reader_handle.join();
        return None;
    };

    let ok_read = reader_handle.join().unwrap_or(false);
    if !ok_read {
        return None;
    }
    let data = rx.recv().ok()?;
    Some((st.code().unwrap_or(-1), data))
}

const MAX_CMD_STREAM_BYTES: usize = 4 * 1024 * 1024;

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
                    let take = n.min(room);
                    buf.extend_from_slice(&chunk[..take]);
                }
                Err(_) => break,
            }
        }
        buf
    })
}

pub fn run_cmd_timeout_full(
    program: &str,
    args: &[&str],
    extra_env: &[(&str, &str)],
    timeout: Duration,
) -> (i32, String, String, bool) {
    let mut cmd = Command::new(program);
    cmd.args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    for &(k, v) in extra_env {
        cmd.env(k, v);
    }

    let mut child = match cmd.spawn() {
        Ok(c) => c,
        Err(err) => return (127, String::new(), err.to_string(), false),
    };

    let out_handle = child
        .stdout
        .take()
        .map(|s| read_stream_capped(s, MAX_CMD_STREAM_BYTES));
    let err_handle = child
        .stderr
        .take()
        .map(|s| read_stream_capped(s, MAX_CMD_STREAM_BYTES));

    let status_res = wait_child_with_timeout(&mut child, timeout);
    let out_bytes = out_handle
        .and_then(|h| h.join().ok())
        .unwrap_or_default();
    let err_bytes = err_handle
        .and_then(|h| h.join().ok())
        .unwrap_or_default();

    let stdout = String::from_utf8_lossy(&out_bytes).to_string();
    let stderr = String::from_utf8_lossy(&err_bytes).to_string();

    match status_res {
        Ok(Some(st)) => (st.code().unwrap_or(-1), stdout, stderr, false),
        Ok(None) => (-1, stdout, stderr, true),
        Err(e) => (-1, stdout, e.to_string(), false),
    }
}

pub fn run_cmd_timeout(
    program: &str,
    args: &[&str],
    extra_env: &[(&str, &str)],
    timeout: Duration,
) -> (bool, String, String) {
    let (rc, out, err, timed_out) = run_cmd_timeout_full(program, args, extra_env, timeout);
    if timed_out {
        let msg = if err.trim().is_empty() {
            format!("{program} timed out")
        } else {
            err
        };
        return (false, out, msg);
    }
    (rc == 0, out, err)
}

pub fn cmd_atomic_write(args: &[String]) -> i32 {
    let mut pretty_json = false;
    let mut content_arg: Option<String> = None;
    let mut target: Option<&str> = None;
    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--pretty-json" => {
                pretty_json = true;
                i += 1;
            }
            "--content" if i + 1 < args.len() => {
                content_arg = Some(args[i + 1].clone());
                i += 2;
            }
            arg if target.is_none() => {
                target = Some(arg);
                i += 1;
            }
            _ => {
                i += 1;
            }
        }
    }
    let Some(path_str) = target else {
        eprintln!("Usage: hyprdeck-qs-helper atomic-write [--pretty-json] [--content <text>] <path>");
        return 2;
    };

    let raw = if let Some(text) = content_arg {
        text.into_bytes()
    } else {
        let mut buf = Vec::new();
        if let Err(err) = io::stdin().read_to_end(&mut buf) {
            eprintln!("Failed reading stdin: {err}");
            return 1;
        }
        buf
    };

    let bytes = if pretty_json {
        match serde_json::from_slice::<serde_json::Value>(&raw) {
            Ok(val) => match serde_json::to_vec_pretty(&val) {
                Ok(mut v) => {
                    v.push(b'\n');
                    v
                }
                Err(err) => {
                    eprintln!("Failed serializing JSON: {err}");
                    return 1;
                }
            },
            Err(err) => {
                eprintln!("Invalid JSON on stdin: {err}");
                return 1;
            }
        }
    } else {
        raw
    };

    if let Err(err) = atomic_write_bytes(Path::new(path_str), &bytes) {
        eprintln!("Failed atomic write to {path_str}: {err}");
        return 1;
    }
    0
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;

    #[test]
    fn hex_lower_formats_bytes() {
        assert_eq!(hex_lower(&[0x00, 0xab, 0xff]), "00abff");
    }

    #[test]
    fn atomic_write_creates_and_replaces_file() {
        let dir = std::env::temp_dir().join(format!("qs_helper_test_aw_{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        let path = dir.join("nested").join("out.json");
        atomic_write_bytes(&path, b"{\"ok\":true}\n").unwrap();
        assert_eq!(fs::read_to_string(&path).unwrap(), "{\"ok\":true}\n");
        let rc = cmd_atomic_write(&[
            "--content".to_string(),
            "{\"v\":2}\n".to_string(),
            path.to_string_lossy().to_string(),
        ]);
        assert_eq!(rc, 0);
        assert_eq!(fs::read_to_string(&path).unwrap(), "{\"v\":2}\n");
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn run_cmd_timeout_full_handles_success_missing_and_timeout() {
        let (rc, out, _err, to) =
            run_cmd_timeout_full("sh", &["-c", "printf hello"], &[], Duration::from_secs(2));
        assert_eq!(rc, 0);
        assert_eq!(out, "hello");
        assert!(!to);

        let (rc_nz, _, _, to_nz) =
            run_cmd_timeout_full("sh", &["-c", "exit 7"], &[], Duration::from_secs(2));
        assert_eq!(rc_nz, 7);
        assert!(!to_nz);

        let (rc_miss, _, _, to_miss) = run_cmd_timeout_full(
            "__nonexistent_qs_helper_bin__",
            &[],
            &[],
            Duration::from_secs(1),
        );
        assert_eq!(rc_miss, 127);
        assert!(!to_miss);

        let (_rc_to, _, _, timed_out) =
            run_cmd_timeout_full("sh", &["-c", "sleep 2"], &[], Duration::from_millis(60));
        assert!(timed_out);
    }
}
