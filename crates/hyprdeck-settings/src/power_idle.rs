//! Power idle timeout operations: `hypridle.conf` parser, validator, backup-protected rewriter,
//! and detached `hypridle` restart with rollback.

use hyprdeck_core::backups::{create_backup, restore_backup_record};
use hyprdeck_core::env::EnvMap;
use hyprdeck_core::fs_safe::atomic_write_bytes;
use hyprdeck_core::live_cmd::{run_live_cmd, spawn_detached};
use regex::Regex;
use serde::Serialize;
use serde_json::{json, Value};
use std::collections::HashMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::OnceLock;
use std::time::Duration;

pub const MIN_IDLE_TIMEOUT: i64 = 30;
pub const MAX_IDLE_TIMEOUT: i64 = 86400;
const ORDERED_ROLES: &[&str] = &["dim", "lock", "dpms"];

#[derive(Debug, Clone, Serialize)]
pub struct HypridleListener {
    pub index: usize,
    pub timeout: Option<i64>,
    pub timeout_line_index: Option<usize>,
    pub on_timeout: String,
    pub on_resume: String,
    pub role: String,
}

fn classify_listener_role(on_timeout: &str) -> &'static str {
    let lower = on_timeout.to_lowercase();
    if lower.contains("dpms off") {
        "dpms"
    } else if lower.contains("lock-session") || lower.contains("hyprlock") {
        "lock"
    } else if lower.contains("brightnessctl") || lower.contains("ddcutil") {
        "dim"
    } else if lower.contains("suspend") || lower.contains("hibernate") {
        "suspend"
    } else {
        "other"
    }
}

pub fn parse_hypridle_conf(raw: &str) -> Vec<HypridleListener> {
    let mut listeners = Vec::new();
    let mut in_listener = false;
    let mut brace_depth = 0i32;
    let mut timeout: Option<i64> = None;
    let mut timeout_line_index: Option<usize> = None;
    let mut on_timeout = String::new();
    let mut on_resume = String::new();

    for (idx, line) in raw.lines().enumerate() {
        let stripped = line.split('#').next().unwrap_or("").trim();
        if stripped.is_empty() {
            continue;
        }
        if !in_listener {
            if stripped.starts_with("listener") && stripped.contains('{') {
                in_listener = true;
                brace_depth = stripped.matches('{').count() as i32 - stripped.matches('}').count() as i32;
                timeout = None;
                timeout_line_index = None;
                on_timeout.clear();
                on_resume.clear();
                if brace_depth <= 0 {
                    in_listener = false;
                }
            }
            continue;
        }

        brace_depth += stripped.matches('{').count() as i32;
        brace_depth -= stripped.matches('}').count() as i32;

        if let Some((lhs, rhs)) = stripped.split_once('=') {
            let k = lhs.trim();
            let v = rhs.trim();
            match k {
                "timeout" => {
                    if let Ok(n) = v.parse::<i64>() {
                        timeout = Some(n);
                        timeout_line_index = Some(idx);
                    }
                }
                "on-timeout" => on_timeout = v.to_string(),
                "on-resume" => on_resume = v.to_string(),
                _ => {}
            }
        }

        if brace_depth <= 0 {
            if timeout.is_some() {
                let role = classify_listener_role(&on_timeout).to_string();
                let index = listeners.len();
                listeners.push(HypridleListener {
                    index,
                    timeout,
                    timeout_line_index,
                    on_timeout: on_timeout.clone(),
                    on_resume: on_resume.clone(),
                    role,
                });
            }
            in_listener = false;
        }
    }
    listeners
}

fn timeout_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"(\btimeout\s*=\s*)\d+").unwrap())
}

pub fn rewrite_hypridle_timeouts(
    raw: &str,
    changes: &HashMap<String, i64>,
) -> Result<String, String> {
    if changes.is_empty() {
        return Ok(raw.to_string());
    }
    let listeners = parse_hypridle_conf(raw);
    if listeners.is_empty() {
        return Err("No listener blocks found in hypridle.conf.".to_string());
    }

    let mut by_role: HashMap<String, usize> = HashMap::new();
    let mut new_timeouts: HashMap<usize, Option<i64>> = HashMap::new();
    for l in &listeners {
        new_timeouts.insert(l.index, l.timeout);
        if ORDERED_ROLES.contains(&l.role.as_str()) && !by_role.contains_key(&l.role) {
            by_role.insert(l.role.clone(), l.index);
        }
    }

    for (k, &sec) in changes {
        if !(MIN_IDLE_TIMEOUT..=MAX_IDLE_TIMEOUT).contains(&sec) {
            return Err(format!(
                "Timeout for {k:?} must be between {MIN_IDLE_TIMEOUT} and {MAX_IDLE_TIMEOUT}s, got {sec}."
            ));
        }
        if let Ok(idx) = k.parse::<usize>() {
            if !new_timeouts.contains_key(&idx) {
                return Err(format!("Unknown listener index: {idx}"));
            }
            new_timeouts.insert(idx, Some(sec));
        } else {
            let role = k.trim().to_lowercase();
            let Some(&idx) = by_role.get(&role) else {
                return Err(format!(
                    "No recognized {role:?} listener found in hypridle.conf."
                ));
            };
            new_timeouts.insert(idx, Some(sec));
        }
    }

    // Strictly increasing order across primary (dim, lock, dpms) listeners
    let mut ordered_present: Vec<(&str, i64)> = Vec::new();
    for &role in ORDERED_ROLES {
        if let Some(&idx) = by_role.get(role) {
            if let Some(Some(t)) = new_timeouts.get(&idx) {
                ordered_present.push((role, *t));
            }
        }
    }
    for win in ordered_present.windows(2) {
        let (r1, t1) = win[0];
        let (r2, t2) = win[1];
        if t1 >= t2 {
            return Err(format!(
                "Idle timeouts must be strictly increasing ({r1}={t1}s must be < {r2}={t2}s)."
            ));
        }
    }

    let had_trailing_nl = raw.ends_with('\n');
    let mut lines: Vec<String> = raw.lines().map(|s| s.to_string()).collect();
    let mut changed_any = false;
    for l in &listeners {
        let Some(Some(target_t)) = new_timeouts.get(&l.index) else {
            continue;
        };
        if Some(*target_t) == l.timeout {
            continue;
        }
        let Some(line_idx) = l.timeout_line_index else {
            continue;
        };
        if line_idx < lines.len() {
            let old_line = &lines[line_idx];
            let repl = format!("${{1}}{target_t}");
            let new_line = timeout_re().replace(old_line, repl.as_str()).to_string();
            if new_line != *old_line {
                lines[line_idx] = new_line;
                changed_any = true;
            }
        }
    }

    if !changed_any {
        return Ok(raw.to_string());
    }
    let mut out = lines.join("\n");
    if had_trailing_nl {
        out.push('\n');
    }
    Ok(out)
}

pub fn resolve_hypridle_conf_path(env: &EnvMap) -> PathBuf {
    if let Some(p) = env.get_hyprdeck("HYPRIDLE_PATH") {
        return env.expand_and_abspath(&p);
    }
    env.config_base().join("hypr").join("hypridle.conf")
}

pub fn set_idle_timeouts(
    changes: &HashMap<String, i64>,
    env: &EnvMap,
    backup_dir: Option<&Path>,
    skip_restart: bool,
) -> Value {
    let conf_path = resolve_hypridle_conf_path(env);
    if !conf_path.is_file() {
        return json!({
            "ok": false,
            "before": null,
            "after": null,
            "error": format!("hypridle config not found: {}", conf_path.display()),
        });
    }

    let before_raw = fs::read_to_string(&conf_path).unwrap_or_default();
    let before_listeners = parse_hypridle_conf(&before_raw);

    let after_raw = match rewrite_hypridle_timeouts(&before_raw, changes) {
        Ok(s) => s,
        Err(e) => {
            return json!({
                "ok": false,
                "before": before_listeners,
                "after": null,
                "error": e,
            });
        }
    };

    if after_raw == before_raw {
        return json!({
            "ok": true,
            "changed": false,
            "before": before_listeners,
            "after": before_listeners,
            "backup_path": null,
            "rolled_back": false,
            "error": null,
        });
    }

    let resolved_bdir = env.resolve_backup_dir(backup_dir);
    let record = match create_backup(&conf_path, Some(&resolved_bdir), None, env, None, Some("edit")) {
        Ok(r) => r,
        Err(e) => {
            return json!({
                "ok": false,
                "before": before_listeners,
                "after": null,
                "error": format!("Backup failed: {e}"),
            });
        }
    };

    if let Err(e) = atomic_write_bytes(&conf_path, after_raw.as_bytes(), Some(&conf_path)) {
        let _ = restore_backup_record(&record, None, true, &resolved_bdir);
        return json!({
            "ok": false,
            "before": before_listeners,
            "after": null,
            "backup_path": record.backup_path,
            "rolled_back": true,
            "error": format!("Write failed: {e}"),
        });
    }

    let verify_raw = fs::read_to_string(&conf_path).unwrap_or_default();
    let after_listeners = parse_hypridle_conf(&verify_raw);
    if verify_raw != after_raw || after_listeners.is_empty() {
        let _ = restore_backup_record(&record, None, true, &resolved_bdir);
        return json!({
            "ok": false,
            "before": before_listeners,
            "after": null,
            "backup_path": record.backup_path,
            "rolled_back": true,
            "error": "hypridle.conf readback verification failed; backup restored.",
        });
    }

    if !skip_restart {
        let _ = run_live_cmd(&["pkill", "-x", "hypridle"], Duration::from_secs(5), None);
        let spawn_res = spawn_detached(&["hypridle"]);
        let mut pg_ok = false;
        let mut spawn_err = String::new();
        match spawn_res {
            Ok(_) => {
                for attempt in 0..5 {
                    let pg = run_live_cmd(&["pgrep", "-x", "hypridle"], Duration::from_secs(5), None);
                    if pg.ok {
                        pg_ok = true;
                        break;
                    }
                    if attempt < 4 {
                        std::thread::sleep(Duration::from_millis(50));
                    }
                }
            }
            Err(e) => {
                spawn_err = e.to_string();
            }
        }
        if !pg_ok {
            if restore_backup_record(&record, None, true, &resolved_bdir).is_ok() {
                let _ = spawn_detached(&["hypridle"]);
            }
            return json!({
                "ok": false,
                "before": before_listeners,
                "after": null,
                "backup_path": record.backup_path,
                "rolled_back": true,
                "error": format!(
                    "hypridle restart verification failed ({}); backup restored.",
                    if spawn_err.is_empty() { "not running" } else { &spawn_err }
                ),
            });
        }
    }

    json!({
        "ok": true,
        "changed": true,
        "before": before_listeners,
        "after": after_listeners,
        "backup_path": record.backup_path,
        "rolled_back": false,
        "message": "Idle timeouts updated.",
        "error": null,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rewrites_timeouts_and_enforces_ordering() {
        let sample = "\
listener {
    timeout = 150
    on-timeout = brightnessctl -s set 10
}
listener {
    timeout = 300
    on-timeout = loginctl lock-session
}
listener {
    timeout = 330
    on-timeout = hyprctl dispatch dpms off
}
";
        let mut ch = HashMap::new();
        ch.insert("dim".into(), 120);
        ch.insert("lock".into(), 240);
        ch.insert("dpms".into(), 360);
        let updated = rewrite_hypridle_timeouts(sample, &ch).unwrap();
        assert!(updated.contains("timeout = 120"));
        assert!(updated.contains("timeout = 240"));
        assert!(updated.contains("timeout = 360"));

        let mut bad = HashMap::new();
        bad.insert("dim".into(), 400);
        assert!(rewrite_hypridle_timeouts(sample, &bad).is_err());
    }
}
