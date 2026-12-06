use std::fs;
use std::io::{self, Read, Write};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::time::{Duration, Instant};

pub fn home_dir() -> PathBuf {
    if let Some(h) = std::env::var_os("HOME").filter(|v| !v.is_empty()) {
        return PathBuf::from(h);
    }
    if let Some(u) = std::env::var_os("USER").filter(|v| !v.is_empty()) {
        return PathBuf::from("/home").join(u);
    }
    PathBuf::from(".")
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
    if let Some(parent) = path.parent() {
        if !parent.as_os_str().is_empty() {
            fs::create_dir_all(parent)?;
        }
    }
    let parent = path.parent().filter(|p| !p.as_os_str().is_empty()).unwrap_or_else(|| Path::new("."));
    let fname = path.file_name().and_then(|n| n.to_str()).unwrap_or("file");
    let tmp_path = parent.join(format!(".{fname}.{}.tmp", std::process::id()));

    {
        let mut file = fs::File::create(&tmp_path)?;
        file.write_all(data)?;
        file.sync_all()?;
    }

    if let Err(err) = fs::rename(&tmp_path, path) {
        let _ = fs::remove_file(&tmp_path);
        return Err(err);
    }
    Ok(())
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

pub fn cmd_atomic_write(args: &[String]) -> i32 {
    let mut pretty_json = false;
    let mut target: Option<&str> = None;
    for arg in args {
        if arg == "--pretty-json" {
            pretty_json = true;
        } else if target.is_none() {
            target = Some(arg.as_str());
        }
    }
    let Some(path_str) = target else {
        eprintln!("Usage: hyprdeck-qs-helper atomic-write [--pretty-json] <path>");
        return 2;
    };

    let mut raw = Vec::new();
    if let Err(err) = io::stdin().read_to_end(&mut raw) {
        eprintln!("Failed reading stdin: {err}");
        return 1;
    }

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

    #[test]
    fn hex_lower_formats_bytes() {
        assert_eq!(hex_lower(&[0x00, 0xab, 0xff]), "00abff");
    }

    #[test]
    fn atomic_write_creates_and_replaces_file() {
        let dir = std::env::temp_dir().join(format!("qs_helper_test_aw_{}", std::process::id()));
        let path = dir.join("nested").join("out.json");
        atomic_write_bytes(&path, b"{\"ok\":true}\n").unwrap();
        assert_eq!(fs::read_to_string(&path).unwrap(), "{\"ok\":true}\n");
        let _ = fs::remove_dir_all(&dir);
    }
}
