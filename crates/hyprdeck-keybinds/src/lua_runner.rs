//! Sandboxed Lua 5.4 bind recorder subprocess runner with `setrlimit` quotas
//! and embedded `recorder.lua`.

use crate::discovery::Diagnostic;
use crate::models::SandboxStats;
use hyprdeck_core::env::{normalize_abspath, EnvMap};
use hyprdeck_core::live_cmd::wait_child_with_timeout;
use serde_json::Value;
use std::collections::BTreeMap;
use std::fs;
use std::io::Read;
use std::os::unix::fs::PermissionsExt;
use std::os::unix::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

const RECORDER_LUA_SRC: &str = include_str!("../lua/recorder.lua");
const ALLOWED_ENV_KEYS: &[&str] = &["HOME", "XDG_CONFIG_HOME", "XDG_SESSION_TYPE", "USER", "LANG"];
pub const INSTRUCTION_LIMIT_DEFAULT: u64 = 50_000_000;
const CPU_LIMIT_SECONDS: u64 = 10;
pub const WALL_TIMEOUT_SECONDS: f64 = 15.0;
const AS_LIMIT_BYTES: u64 = 512 * 1024 * 1024;
const FSIZE_LIMIT_BYTES: u64 = 0;
const NOFILE_LIMIT: u64 = 64;
const NPROC_LIMIT: u64 = 0;

#[derive(Debug, Clone)]
pub struct RawRecorderOutput {
    pub recorder_version: u32,
    pub binds: Vec<Value>,
    pub files_loaded: Vec<String>,
    pub diagnostics: Vec<Diagnostic>,
    pub ignored_calls: BTreeMap<String, i64>,
    pub unexecuted_callbacks: Vec<Value>,
    pub sandbox: Option<SandboxStats>,
    pub complete: bool,
}

fn find_escaping_symlinks(config_dir: &Path) -> Vec<String> {
    if !config_dir.is_dir() {
        return Vec::new();
    }
    let Ok(real_root) = fs::canonicalize(config_dir) else {
        return Vec::new();
    };
    let mut blocked = Vec::new();
    fn walk(cur: &Path, real_root: &Path, blocked: &mut Vec<String>) {
        let Ok(rd) = fs::read_dir(cur) else { return };
        for entry in rd.filter_map(|e| e.ok()) {
            let full = entry.path();
            let Ok(meta) = fs::symlink_metadata(&full) else {
                continue;
            };
            if meta.file_type().is_symlink() {
                let escapes = match fs::canonicalize(&full) {
                    Ok(real_target) => real_target != real_root && !real_target.starts_with(real_root),
                    Err(_) => true,
                };
                if escapes {
                    blocked.push(normalize_abspath(&full).to_string_lossy().to_string());
                }
            } else if meta.is_dir() {
                walk(&full, real_root, blocked);
            }
        }
    }
    walk(config_dir, &real_root, &mut blocked);
    blocked
}

fn fail_output(
    abs_entry: &Path,
    msg: String,
    instruction_limit: u64,
    elapsed_ms: f64,
    timeout: f64,
) -> RawRecorderOutput {
    let files_loaded = if abs_entry.is_file() {
        vec![abs_entry.to_string_lossy().to_string()]
    } else {
        Vec::new()
    };
    RawRecorderOutput {
        recorder_version: 1,
        binds: Vec::new(),
        files_loaded,
        diagnostics: vec![Diagnostic {
            level: "error".to_string(),
            code: "recorder_failed".to_string(),
            message: msg,
            file: Some(abs_entry.to_string_lossy().to_string()),
            line: None,
        }],
        ignored_calls: BTreeMap::new(),
        unexecuted_callbacks: Vec::new(),
        sandbox: Some(SandboxStats {
            instructions_used: 0,
            instruction_limit,
            elapsed_ms: (elapsed_ms * 100.0).round() / 100.0,
            cpu_limit_s: CPU_LIMIT_SECONDS as f64,
            wall_timeout_s: timeout,
        }),
        complete: false,
    }
}

pub fn run_lua_recorder(
    entrypoint: &Path,
    config_dir: &Path,
    instruction_limit: Option<u64>,
    timeout_secs: f64,
    env: &EnvMap,
) -> RawRecorderOutput {
    let abs_entry = normalize_abspath(entrypoint);
    let abs_cfg = normalize_abspath(config_dir);

    let eff_limit = instruction_limit.unwrap_or_else(|| {
        env.get_hyprdeck("INSTRUCTION_LIMIT")
            .and_then(|s| s.parse::<u64>().ok())
            .unwrap_or(INSTRUCTION_LIMIT_DEFAULT)
    });

    let mut clean_env: Vec<(String, String)> = Vec::new();
    for &k in ALLOWED_ENV_KEYS {
        if let Some(v) = env.get_raw(k) {
            clean_env.push((k.to_string(), v.to_string()));
        }
    }
    let blocked_symlinks = find_escaping_symlinks(&abs_cfg);
    if !blocked_symlinks.is_empty() {
        clean_env.push((
            "HYPRDECK_BLOCKED_SYMLINKS".to_string(),
            blocked_symlinks.join("\n"),
        ));
    }

    let tmp_dir = match tempfile::Builder::new()
        .prefix("hks_sandbox_cwd_")
        .tempdir()
    {
        Ok(d) => d,
        Err(e) => {
            return fail_output(
                &abs_entry,
                format!("Failed creating sandbox temp dir: {e}"),
                eff_limit,
                0.0,
                timeout_secs,
            );
        }
    };

    // Materialize embedded recorder.lua so `debug.getinfo(1, "S").source` has `@<path>` for frame stripping.
    let recorder_path: PathBuf = tmp_dir.path().join("recorder.lua");
    if let Err(e) = fs::write(&recorder_path, RECORDER_LUA_SRC.as_bytes()) {
        return fail_output(
            &abs_entry,
            format!("Failed materializing recorder.lua: {e}"),
            eff_limit,
            0.0,
            timeout_secs,
        );
    }
    let _ = fs::set_permissions(&recorder_path, fs::Permissions::from_mode(0o400));

    let t0 = Instant::now();
    let mut cmd = Command::new("lua5.4");
    cmd.args([
        recorder_path.to_string_lossy().as_ref(),
        abs_entry.to_string_lossy().as_ref(),
        abs_cfg.to_string_lossy().as_ref(),
        &eff_limit.to_string(),
    ])
    .current_dir(tmp_dir.path())
    .env_clear()
    .envs(clean_env)
    .stdin(Stdio::null())
    .stdout(Stdio::piped())
    .stderr(Stdio::piped());

    unsafe {
        cmd.pre_exec(|| {
            let apply = |res: libc::__rlimit_resource_t, lim: u64| {
                let rl = libc::rlimit {
                    rlim_cur: lim,
                    rlim_max: lim,
                };
                let _ = libc::setrlimit(res, &rl);
            };
            apply(libc::RLIMIT_CPU, CPU_LIMIT_SECONDS);
            apply(libc::RLIMIT_AS, AS_LIMIT_BYTES);
            apply(libc::RLIMIT_FSIZE, FSIZE_LIMIT_BYTES);
            apply(libc::RLIMIT_NOFILE, NOFILE_LIMIT);
            apply(libc::RLIMIT_NPROC, NPROC_LIMIT);
            Ok(())
        });
    }

    let mut child = match cmd.spawn() {
        Ok(c) => c,
        Err(e) => {
            let elapsed_ms = t0.elapsed().as_secs_f64() * 1000.0;
            return fail_output(
                &abs_entry,
                format!("Failed to execute lua5.4: {e}"),
                eff_limit,
                elapsed_ms,
                timeout_secs,
            );
        }
    };

    let mut out_pipe = child.stdout.take();
    let mut err_pipe = child.stderr.take();
    let out_h = std::thread::spawn(move || {
        let mut buf = Vec::new();
        if let Some(ref mut p) = out_pipe {
            let _ = p.read_to_end(&mut buf);
        }
        buf
    });
    let err_h = std::thread::spawn(move || {
        let mut buf = Vec::new();
        if let Some(ref mut p) = err_pipe {
            let _ = p.read_to_end(&mut buf);
        }
        buf
    });

    let status_opt = wait_child_with_timeout(&mut child, Duration::from_secs_f64(timeout_secs));
    let elapsed_ms = t0.elapsed().as_secs_f64() * 1000.0;
    let out_bytes = out_h.join().unwrap_or_default();
    let err_bytes = err_h.join().unwrap_or_default();

    let status = match status_opt {
        Ok(Some(st)) => st,
        Ok(None) => {
            return fail_output(
                &abs_entry,
                format!("Lua recorder timed out after {timeout_secs}s"),
                eff_limit,
                elapsed_ms,
                timeout_secs,
            );
        }
        Err(e) => {
            return fail_output(
                &abs_entry,
                format!("Lua recorder wait failed: {e}"),
                eff_limit,
                elapsed_ms,
                timeout_secs,
            );
        }
    };

    if !status.success() {
        let rc = status.code().unwrap_or(-1);
        let stderr_str = String::from_utf8_lossy(&err_bytes).trim().to_string();
        let mut msg = format!("Lua recorder exited with status {rc}");
        if !stderr_str.is_empty() {
            let snip: String = stderr_str.chars().take(300).collect();
            msg = format!("{msg}: {snip}");
        }
        return fail_output(&abs_entry, msg, eff_limit, elapsed_ms, timeout_secs);
    }

    let raw_stdout = String::from_utf8_lossy(&out_bytes).trim().to_string();
    if raw_stdout.is_empty() {
        return fail_output(
            &abs_entry,
            "Lua recorder produced empty output".to_string(),
            eff_limit,
            elapsed_ms,
            timeout_secs,
        );
    }

    let parsed: Value = match serde_json::from_str::<Value>(&raw_stdout) {
        Ok(v) if v.is_object() => v,
        Ok(_) => {
            return fail_output(
                &abs_entry,
                "Lua recorder emitted invalid JSON: root is not an object".to_string(),
                eff_limit,
                elapsed_ms,
                timeout_secs,
            );
        }
        Err(e) => {
            return fail_output(
                &abs_entry,
                format!("Lua recorder emitted invalid JSON: {e}"),
                eff_limit,
                elapsed_ms,
                timeout_secs,
            );
        }
    };

    let mut diags = Vec::new();
    if let Some(arr) = parsed.get("diagnostics").and_then(|v| v.as_array()) {
        for d in arr {
            if let Some(obj) = d.as_object() {
                diags.push(Diagnostic {
                    level: obj
                        .get("level")
                        .and_then(|v| v.as_str())
                        .unwrap_or("warning")
                        .to_string(),
                    code: obj
                        .get("code")
                        .and_then(|v| v.as_str())
                        .unwrap_or("unknown")
                        .to_string(),
                    message: obj
                        .get("message")
                        .and_then(|v| v.as_str())
                        .unwrap_or("")
                        .to_string(),
                    file: obj.get("file").and_then(|v| v.as_str()).map(|s| s.to_string()),
                    line: obj.get("line").and_then(|v| v.as_u64()).map(|n| n as usize),
                });
            }
        }
    }

    let binds = parsed
        .get("binds")
        .and_then(|v| v.as_array())
        .cloned()
        .unwrap_or_default();
    let files_loaded = parsed
        .get("files_loaded")
        .and_then(|v| v.as_array())
        .map(|a| {
            a.iter()
                .filter_map(|v| v.as_str().map(|s| s.to_string()))
                .collect()
        })
        .unwrap_or_default();

    let mut ignored_calls = BTreeMap::new();
    if let Some(obj) = parsed.get("ignored_calls").and_then(|v| v.as_object()) {
        for (k, v) in obj {
            if let Some(n) = v.as_i64() {
                ignored_calls.insert(k.clone(), n);
            }
        }
    }

    let unexecuted_callbacks = parsed
        .get("unexecuted_callbacks")
        .and_then(|v| v.as_array())
        .cloned()
        .unwrap_or_default();

    let instructions_used = parsed
        .get("instructions_used")
        .and_then(|v| v.as_u64())
        .unwrap_or(0);
    let instruction_limit_val = parsed
        .get("instruction_limit")
        .and_then(|v| v.as_u64())
        .unwrap_or(eff_limit);

    RawRecorderOutput {
        recorder_version: parsed
            .get("recorder_version")
            .and_then(|v| v.as_u64())
            .unwrap_or(1) as u32,
        binds,
        files_loaded,
        diagnostics: diags,
        ignored_calls,
        unexecuted_callbacks,
        sandbox: Some(SandboxStats {
            instructions_used,
            instruction_limit: instruction_limit_val,
            elapsed_ms: (elapsed_ms * 100.0).round() / 100.0,
            cpu_limit_s: CPU_LIMIT_SECONDS as f64,
            wall_timeout_s: timeout_secs,
        }),
        complete: parsed
            .get("complete")
            .and_then(|v| v.as_bool())
            .unwrap_or(false),
    }
}
