use crate::util::{env_hyprdeck, expand_tilde, home_dir, run_cmd_timeout, run_cmd_timeout_full};
use serde_json::{json, Value};
use std::fs;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::thread;
use std::time::Duration;

const HYPRDECK_WINDOW_TITLE: &str = "HyprDeck Keybind Studio";
const HYPRDECK_WINDOW_CLASS: &str = "org.quickshell";

fn parse_root_arg(args: &[String]) -> Option<String> {
    let mut i = 0;
    while i < args.len() {
        if args[i] == "--root" && i + 1 < args.len() {
            return Some(args[i + 1].clone());
        }
        i += 1;
    }
    None
}

fn absolutize(p: PathBuf) -> PathBuf {
    fs::canonicalize(&p).unwrap_or_else(|_| {
        if p.is_absolute() {
            p
        } else {
            std::env::current_dir()
                .map(|cwd| cwd.join(&p))
                .unwrap_or(p)
        }
    })
}

pub fn resolve_keyboard_paths(root_override: Option<&str>) -> (PathBuf, PathBuf, PathBuf) {
    let repo_root = root_override
        .map(expand_tilde)
        .or_else(|| env_hyprdeck("ROOT").map(|s| expand_tilde(&s)))
        .unwrap_or_else(|| home_dir().join("Shared/Projects/hyprdeck"));
    let repo_root = absolutize(repo_root);
    let frontend_dir = repo_root.join("frontend");
    let raw_script = env_hyprdeck("WINDOW_SCRIPT")
        .map(|s| expand_tilde(&s))
        .unwrap_or_else(|| repo_root.join("scripts/hyprdeck-window"));
    let script_path = absolutize(raw_script);
    (repo_root, frontend_dir, script_path)
}

pub fn is_executable_file(path: &Path) -> bool {
    fs::metadata(path)
        .map(|m| m.is_file() && (m.permissions().mode() & 0o111) != 0)
        .unwrap_or(false)
}

pub fn parse_hyprctl_clients_for_window(raw: &str) -> Option<bool> {
    if raw.trim().is_empty() {
        return None;
    }
    let Value::Array(clients) = serde_json::from_str::<Value>(raw).ok()? else {
        return None;
    };
    for c in clients {
        let Some(obj) = c.as_object() else { continue };
        let title = obj.get("title").and_then(|v| v.as_str()).unwrap_or("");
        let cls = obj.get("class").and_then(|v| v.as_str()).unwrap_or("");
        let mapped = obj.get("mapped").and_then(|v| v.as_bool()).unwrap_or(true);
        if title == HYPRDECK_WINDOW_TITLE && cls == HYPRDECK_WINDOW_CLASS && mapped {
            return Some(true);
        }
    }
    Some(false)
}

fn cmd_keyboard_state(args: &[String]) -> i32 {
    let root_arg = parse_root_arg(args);
    let (repo_root, frontend_dir, script_path) = resolve_keyboard_paths(root_arg.as_deref());
    let available = is_executable_file(&script_path);
    let pgrep_pat = format!("[q]uickshell -p {}", frontend_dir.to_string_lossy());
    let t = Duration::from_secs(5);

    let (clients_r, pgrep_r) = thread::scope(|s| {
        let t1 = s.spawn(|| run_cmd_timeout("hyprctl", &["clients", "-j"], &[], t));
        let t2 = s.spawn(|| run_cmd_timeout("pgrep", &["-f", &pgrep_pat], &[], t));
        (t1.join().unwrap(), t2.join().unwrap())
    });

    let hks_window_open = if clients_r.0 {
        parse_hyprctl_clients_for_window(&clients_r.1)
    } else {
        None
    };
    let hks_running = pgrep_r.0;
    let script_str = script_path.to_string_lossy().to_string();
    let error = if available {
        Value::Null
    } else {
        Value::String(format!("Launcher script not available: {script_str}"))
    };

    println!(
        "{}",
        json!({
            "available": available,
            "script_path": script_str,
            "hks_window_open": hks_window_open,
            "hks_running": hks_running,
            "repo_root": repo_root.to_string_lossy(),
            "error": error,
        })
    );
    0
}

fn cmd_keyboard_open(args: &[String]) -> i32 {
    let root_arg = parse_root_arg(args);
    let (_, _, script_path) = resolve_keyboard_paths(root_arg.as_deref());
    let script_str = script_path.to_string_lossy().to_string();
    if !is_executable_file(&script_path) {
        println!(
            "{}",
            json!({
                "ok": false,
                "error": format!("Launcher script missing or not executable: {script_str}"),
                "window_open_after": null,
            })
        );
        return 1;
    }

    let (rc, out, err, timed_out) =
        run_cmd_timeout_full(&script_str, &["--open"], &[], Duration::from_secs(8));
    if timed_out {
        println!(
            "{}",
            json!({
                "ok": false,
                "error": "Keybind Studio window did not appear",
                "window_open_after": false,
            })
        );
        return 1;
    }
    if rc != 0 {
        let detail = if !err.trim().is_empty() {
            err.trim().to_string()
        } else if !out.trim().is_empty() {
            out.trim().to_string()
        } else {
            format!("Command exited with status {rc}")
        };
        println!(
            "{}",
            json!({
                "ok": false,
                "error": detail,
                "window_open_after": false,
            })
        );
        return 1;
    }

    println!(
        "{}",
        json!({
            "ok": true,
            "error": null,
            "window_open_after": true,
        })
    );
    0
}

pub fn cmd_keyboard(args: &[String]) -> i32 {
    let sub = args.first().map(|s| s.as_str()).unwrap_or("state");
    match sub {
        "state" => cmd_keyboard_state(&args[1..]),
        "open" => cmd_keyboard_open(&args[1..]),
        _ => {
            eprintln!("Usage: hyprdeck-qs-helper keyboard <state|open> [--root <path>]");
            2
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_hyprctl_clients_json_for_window() {
        assert_eq!(parse_hyprctl_clients_for_window(""), None);
        assert_eq!(parse_hyprctl_clients_for_window("{}"), None);
        assert_eq!(parse_hyprctl_clients_for_window("not json"), None);
        assert_eq!(
            parse_hyprctl_clients_for_window(
                r#"[{"title":"HyprDeck Keybind Studio","class":"org.quickshell","mapped":true}]"#
            ),
            Some(true)
        );
        assert_eq!(
            parse_hyprctl_clients_for_window(
                r#"[{"title":"HyprDeck Keybind Studio","class":"org.quickshell","mapped":false}]"#
            ),
            Some(false)
        );
        assert_eq!(
            parse_hyprctl_clients_for_window(r#"[{"title":"Other","class":"kitty","mapped":true}]"#),
            Some(false)
        );
    }
}
