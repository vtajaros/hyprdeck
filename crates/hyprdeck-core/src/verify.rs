//! Candidate config staging and `Hyprland --verify-config` validation.

use crate::env::normalize_abspath;
use crate::live_cmd::run_live_cmd;
use regex::Regex;
use serde::Serialize;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::OnceLock;
use std::time::Duration;

const NOISE_SUBSTRINGS: &[&str] = &[
    "Socket2::UnixImpl",
    "Couldn't bind the Hyprland Socket",
    "DEBUG ]:",
    "Disabling stdout logs",
    "User-specified config location:",
    "Config is either explicit or special",
];

#[derive(Debug, Clone, Serialize)]
pub struct VerifyResult {
    pub exit_code: Option<i32>,
    pub line: Option<usize>,
    pub message: String,
    pub ok: Option<bool>,
    pub reason: Option<String>,
    #[serde(skip)]
    pub raw_output: String,
}

fn file_line_msg_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"^(.+?):(\d+):\s*(.+)$").unwrap())
}

fn hyprconf_err_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| {
        Regex::new(r"(?i)^Config error in file\s+(.+?)\s+at line\s+(\d+):\s*(.+)$").unwrap()
    })
}

fn is_noise_line(line: &str) -> bool {
    let s = line.trim();
    if s.is_empty() {
        return true;
    }
    NOISE_SUBSTRINGS.iter().any(|sub| s.contains(sub))
}

fn parse_verify_error(lines: &[&str], candidate_path: &str) -> (String, Option<usize>) {
    let clean: Vec<&str> = lines
        .iter()
        .map(|l| l.trim())
        .filter(|l| !is_noise_line(l))
        .collect();
    if clean.is_empty() {
        return (
            format!("{candidate_path}:1: unknown configuration verification failure"),
            None,
        );
    }

    let mut c_detail: Option<String> = None;
    for ln in &clean {
        if ln.starts_with("=[C]:") {
            let parts: Vec<&str> = ln.splitn(3, ':').collect();
            if parts.len() == 3 && !parts[2].trim().is_empty() {
                c_detail = Some(parts[2].trim().to_string());
            }
            continue;
        }
        if let Some(caps) = hyprconf_err_re().captures(ln) {
            let f_path = &caps[1];
            let line_no: usize = caps[2].parse().unwrap_or(1);
            let msg = &caps[3];
            return (format!("{f_path}:{line_no}: {msg}"), Some(line_no));
        }
        if let Some(caps) = file_line_msg_re().captures(ln) {
            let mut f_path = caps[1].to_string();
            if let Some((_, rhs)) = f_path.split_once(": /") {
                f_path = format!("/{rhs}");
            }
            let line_no: usize = caps[2].parse().unwrap_or(1);
            let mut msg = caps[3].to_string();
            if let Some(ref cd) = c_detail {
                if !msg.contains(cd) {
                    msg = format!("{cd} ({msg})");
                }
            }
            return (format!("{f_path}:{line_no}: {msg}"), Some(line_no));
        }
    }

    (format!("{candidate_path}:1: {}", clean[0]), None)
}

pub fn verify_with_hyprland(candidate_path: &Path, timeout_secs: f64) -> VerifyResult {
    let abs_cand = normalize_abspath(candidate_path);
    let abs_str = abs_cand.to_string_lossy().to_string();
    let res = run_live_cmd(
        &["Hyprland", "--verify-config", "--config", &abs_str],
        Duration::from_secs_f64(timeout_secs.max(1.0)),
        None,
    );

    if !res.timed_out && (res.rc == 127 || res.rc == -1) {
        return VerifyResult {
            ok: None,
            exit_code: None,
            message: "hyprland_unavailable".to_string(),
            line: None,
            reason: Some("hyprland_unavailable".to_string()),
            raw_output: String::new(),
        };
    }
    if res.timed_out {
        return VerifyResult {
            ok: Some(false),
            exit_code: None,
            message: format!("{abs_str}:1: Hyprland --verify-config timed out after {timeout_secs}s"),
            line: None,
            reason: Some("timeout".to_string()),
            raw_output: String::new(),
        };
    }

    let combined = if res.err.is_empty() {
        res.out.clone()
    } else {
        format!("{}\n{}", res.out, res.err)
    };
    let after_marker = match combined.split_once("Config parsing result:") {
        Some((_, rhs)) => rhs,
        None => combined.as_str(),
    };
    let after_stripped = after_marker.trim();
    if after_stripped.eq_ignore_ascii_case("config ok") && res.rc == 0 {
        return VerifyResult {
            ok: Some(true),
            exit_code: Some(res.rc),
            message: "config ok".to_string(),
            line: None,
            reason: Some("ok".to_string()),
            raw_output: after_stripped.to_string(),
        };
    }

    let lines: Vec<&str> = after_marker.lines().collect();
    let (msg, line_no) = parse_verify_error(&lines, &abs_str);
    VerifyResult {
        ok: Some(false),
        exit_code: Some(res.rc),
        message: msg,
        line: line_no,
        reason: Some("config_error".to_string()),
        raw_output: after_stripped.to_string(),
    }
}

fn should_skip_copy(name: &str) -> bool {
    matches!(name, ".git" | "backups" | "__pycache__")
        || name.contains(".bak")
        || (name.starts_with('.') && name.contains(".hks-tmp-"))
}

fn copy_dir_recursive(src: &Path, dst: &Path) -> std::io::Result<()> {
    fs::create_dir_all(dst)?;
    for entry in fs::read_dir(src)? {
        let entry = entry?;
        let fname = entry.file_name();
        if let Some(name_str) = fname.to_str() {
            if should_skip_copy(name_str) {
                continue;
            }
        }
        let src_p = entry.path();
        let dst_p = dst.join(fname);
        let meta = fs::symlink_metadata(&src_p)?;
        if meta.file_type().is_symlink() {
            if let Ok(real) = fs::canonicalize(&src_p) {
                if real.is_file() {
                    let _ = fs::copy(&real, &dst_p);
                }
            }
        } else if meta.is_dir() {
            copy_dir_recursive(&src_p, &dst_p)?;
        } else if meta.is_file() {
            let _ = fs::copy(&src_p, &dst_p);
        }
    }
    Ok(())
}

/// Stage a temporary copy of `config_dir` with `target_file` replaced by `new_bytes`.
/// Uses a `0700` `tempfile::TempDir` that cleans up automatically on drop.
pub struct StagedConfig {
    pub staged_dir: PathBuf,
    pub staged_entrypoint: PathBuf,
    pub staged_target: PathBuf,
    _temp_dir: tempfile::TempDir,
}

pub fn stage_candidate_config(
    config_dir: &Path,
    entrypoint: &Path,
    target_file: &Path,
    new_bytes: &[u8],
) -> Result<StagedConfig, String> {
    let abs_cfg = normalize_abspath(config_dir);
    let abs_entry = normalize_abspath(entrypoint);
    let abs_target = normalize_abspath(target_file);

    let temp_dir = tempfile::Builder::new()
        .prefix("hyprdeck-stage-")
        .tempdir()
        .map_err(|e| format!("Failed creating staging tempdir: {e}"))?;
    let staged_dir = temp_dir.path().join("hypr");
    copy_dir_recursive(&abs_cfg, &staged_dir).map_err(|e| e.to_string())?;

    let rel_entry = abs_entry
        .strip_prefix(&abs_cfg)
        .map_err(|_| format!("Entrypoint {} is outside config_dir {}", abs_entry.display(), abs_cfg.display()))?;
    let rel_target = abs_target
        .strip_prefix(&abs_cfg)
        .map_err(|_| format!("Target {} is outside config_dir {}", abs_target.display(), abs_cfg.display()))?;

    let staged_entrypoint = staged_dir.join(rel_entry);
    let staged_target = staged_dir.join(rel_target);
    if let Some(p) = staged_target.parent() {
        fs::create_dir_all(p).map_err(|e| e.to_string())?;
    }
    fs::write(&staged_target, new_bytes).map_err(|e| e.to_string())?;

    Ok(StagedConfig {
        staged_dir,
        staged_entrypoint,
        staged_target,
        _temp_dir: temp_dir,
    })
}
