use crate::util::{atomic_write_bytes, run_cmd_timeout, xdg_config_home};
use serde::Serialize;
use std::collections::{BTreeMap, HashMap};
use std::fs;
use std::path::{Path, PathBuf};
use std::time::Duration;

#[derive(Serialize)]
struct AutostartEntry {
    id: String,
    name: String,
    exec: String,
    comment: String,
    enabled: bool,
    scope: String, // "user" | "system"
    path: String,
}

#[derive(Serialize)]
struct ExecOnceEntry {
    command: String,
    source: String,
}

#[derive(Serialize)]
struct UserServiceEntry {
    unit: String,
    active_state: String,
    sub_state: String,
    unit_file_state: String,
    description: String,
    active: bool,
    enabled: bool,
    failed: bool,
}

#[derive(Serialize)]
struct StartupState {
    available: bool,
    autostart: Vec<AutostartEntry>,
    exec_once: Vec<ExecOnceEntry>,
    services: Vec<UserServiceEntry>,
}

fn parse_desktop_file(path: &Path, scope: &str) -> Option<AutostartEntry> {
    let raw = fs::read_to_string(path).ok()?;
    let id = path.file_name()?.to_string_lossy().to_string();
    let mut in_entry = false;
    let mut name = String::new();
    let mut exec = String::new();
    let mut comment = String::new();
    let mut hidden = false;
    let mut autostart_enabled = true;

    for line in raw.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() || trimmed.starts_with('#') {
            continue;
        }
        if trimmed.starts_with('[') && trimmed.ends_with(']') {
            in_entry = trimmed == "[Desktop Entry]";
            continue;
        }
        if !in_entry {
            continue;
        }
        let Some((k, v)) = trimmed.split_once('=') else {
            continue;
        };
        let key = k.trim();
        let val = v.trim();
        match key {
            "Name" if name.is_empty() => name = val.to_string(),
            "Exec" if exec.is_empty() => exec = val.to_string(),
            "Comment" if comment.is_empty() => comment = val.to_string(),
            "Hidden" => hidden = val.eq_ignore_ascii_case("true"),
            "X-GNOME-Autostart-enabled" => autostart_enabled = !val.eq_ignore_ascii_case("false"),
            _ => {}
        }
    }

    if name.is_empty() {
        name = id.trim_end_matches(".desktop").to_string();
    }
    Some(AutostartEntry {
        id,
        name,
        exec,
        comment,
        enabled: !hidden && autostart_enabled,
        scope: scope.to_string(),
        path: path.to_string_lossy().to_string(),
    })
}

fn scan_autostart() -> Vec<AutostartEntry> {
    let user_dir = xdg_config_home().join("autostart");
    let sys_dir = PathBuf::from("/etc/xdg/autostart");
    let mut map: BTreeMap<String, AutostartEntry> = BTreeMap::new();

    if let Ok(entries) = fs::read_dir(&sys_dir) {
        for ent in entries.flatten() {
            let p = ent.path();
            if p.extension().and_then(|e| e.to_str()) == Some("desktop") {
                if let Some(parsed) = parse_desktop_file(&p, "system") {
                    map.insert(parsed.id.clone(), parsed);
                }
            }
        }
    }

    if let Ok(entries) = fs::read_dir(&user_dir) {
        for ent in entries.flatten() {
            let p = ent.path();
            if p.extension().and_then(|e| e.to_str()) == Some("desktop") {
                if let Some(parsed) = parse_desktop_file(&p, "user") {
                    map.insert(parsed.id.clone(), parsed);
                }
            }
        }
    }

    let mut out: Vec<AutostartEntry> = map.into_values().collect();
    out.sort_by(|a, b| a.name.to_lowercase().cmp(&b.name.to_lowercase()));
    out
}

fn scan_exec_once() -> Vec<ExecOnceEntry> {
    let hypr_dir = xdg_config_home().join("hypr");
    let candidates = [
        hypr_dir.join("hyprland.conf"),
        hypr_dir.join("hyprland.lua"),
        hypr_dir.join("autostart.conf"),
    ];
    let mut out = Vec::new();
    for path in candidates {
        let Ok(raw) = fs::read_to_string(&path) else {
            continue;
        };
        let src = path
            .file_name()
            .map(|s| s.to_string_lossy().to_string())
            .unwrap_or_default();
        for line in raw.lines() {
            let trimmed = line.trim();
            if trimmed.starts_with('#') || trimmed.starts_with("--") {
                continue;
            }
            // Hyprlang: exec-once = ...
            if let Some(rest) = trimmed.strip_prefix("exec-once") {
                let rest = rest.trim_start();
                if let Some(cmd) = rest.strip_prefix('=') {
                    let cmd = cmd.trim();
                    if !cmd.is_empty() {
                        out.push(ExecOnceEntry {
                            command: cmd.to_string(),
                            source: src.clone(),
                        });
                    }
                }
            } else if trimmed.contains("exec-once") && (trimmed.contains('"') || trimmed.contains('\'')) {
                // Lua style: hypr.exec_once("...") or "exec-once", "..."
                if let Some(start) = trimmed.find('"') {
                    if let Some(end) = trimmed[start + 1..].find('"') {
                        let candidate = trimmed[start + 1..start + 1 + end].trim();
                        if !candidate.is_empty() && candidate != "exec-once" {
                            out.push(ExecOnceEntry {
                                command: candidate.to_string(),
                                source: src.clone(),
                            });
                        }
                    }
                }
            }
        }
    }
    out
}

fn scan_user_services() -> Vec<UserServiceEntry> {
    let mut unit_file_states: HashMap<String, String> = HashMap::new();
    let (ok_uf, out_uf, _) = run_cmd_timeout(
        "systemctl",
        &["--user", "list-unit-files", "--type=service", "--no-pager", "--no-legend"],
        &[],
        Duration::from_secs(5),
    );
    if ok_uf {
        for line in out_uf.lines() {
            let parts: Vec<&str> = line.split_whitespace().collect();
            if parts.len() >= 2 && parts[0].ends_with(".service") && !parts[0].contains('@') {
                unit_file_states.insert(parts[0].to_string(), parts[1].to_string());
            }
        }
    }

    let mut active_map: HashMap<String, (String, String, String)> = HashMap::new();
    let (ok_lu, out_lu, _) = run_cmd_timeout(
        "systemctl",
        &["--user", "list-units", "--type=service", "--all", "--no-pager", "--no-legend"],
        &[],
        Duration::from_secs(5),
    );
    if ok_lu {
        for line in out_lu.lines() {
            let trimmed = line.trim_start_matches(['●', ' ']);
            let parts: Vec<&str> = trimmed.split_whitespace().collect();
            if parts.len() >= 4 && parts[0].ends_with(".service") {
                let unit = parts[0].to_string();
                let active_state = parts[2].to_string();
                let sub_state = parts[3].to_string();
                let desc = if parts.len() > 4 {
                    parts[4..].join(" ")
                } else {
                    String::new()
                };
                active_map.insert(unit, (active_state, sub_state, desc));
            }
        }
    }

    let mut all_units: BTreeMap<String, UserServiceEntry> = BTreeMap::new();
    for (unit, uf_state) in &unit_file_states {
        let (active_state, sub_state, description) = active_map
            .get(unit)
            .cloned()
            .unwrap_or_else(|| ("inactive".to_string(), "dead".to_string(), String::new()));
        let active = active_state == "active";
        let failed = active_state == "failed";
        let enabled = uf_state == "enabled";
        all_units.insert(
            unit.clone(),
            UserServiceEntry {
                unit: unit.clone(),
                active_state,
                sub_state,
                unit_file_state: uf_state.clone(),
                description,
                active,
                enabled,
                failed,
            },
        );
    }
    for (unit, (active_state, sub_state, description)) in active_map {
        all_units.entry(unit.clone()).or_insert_with(|| {
            let active = active_state == "active";
            let failed = active_state == "failed";
            UserServiceEntry {
                unit,
                active_state,
                sub_state,
                unit_file_state: "static".to_string(),
                description,
                active,
                enabled: false,
                failed,
            }
        });
    }

    let mut out: Vec<UserServiceEntry> = all_units.into_values().collect();
    out.sort_by(|a, b| {
        b.failed
            .cmp(&a.failed)
            .then_with(|| b.active.cmp(&a.active))
            .then_with(|| b.enabled.cmp(&a.enabled))
            .then_with(|| a.unit.cmp(&b.unit))
    });
    out
}

fn is_safe_desktop_filename(name: &str) -> bool {
    !name.is_empty()
        && name.ends_with(".desktop")
        && !name.contains('/')
        && !name.contains('\\')
        && !name.contains("..")
}

fn is_safe_unit_name(unit: &str) -> bool {
    !unit.is_empty()
        && unit.ends_with(".service")
        && unit
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '@' | '_' | '.' | '-'))
}

fn slugify_name(name: &str) -> String {
    let mut slug = String::new();
    for c in name.chars() {
        if c.is_ascii_alphanumeric() {
            slug.push(c.to_ascii_lowercase());
        } else if (c.is_whitespace() || c == '-' || c == '_') && !slug.ends_with('-') && !slug.is_empty() {
            slug.push('-');
        }
    }
    let slug = slug.trim_matches('-').to_string();
    if slug.is_empty() {
        "custom-app".to_string()
    } else {
        slug
    }
}

fn set_desktop_hidden(raw: &str, hidden: bool) -> String {
    let hidden_val = if hidden { "true" } else { "false" };
    let enabled_val = if hidden { "false" } else { "true" };
    let mut lines: Vec<String> = Vec::new();
    let mut saw_hidden = false;
    let mut saw_gnome = false;
    let mut in_entry = false;

    for line in raw.lines() {
        let trimmed = line.trim();
        if trimmed.starts_with('[') && trimmed.ends_with(']') {
            if in_entry && !saw_hidden {
                lines.push(format!("Hidden={hidden_val}"));
                saw_hidden = true;
            }
            in_entry = trimmed == "[Desktop Entry]";
            lines.push(line.to_string());
            continue;
        }
        if in_entry {
            if let Some((k, _)) = trimmed.split_once('=') {
                let key = k.trim();
                if key == "Hidden" {
                    lines.push(format!("Hidden={hidden_val}"));
                    saw_hidden = true;
                    continue;
                }
                if key == "X-GNOME-Autostart-enabled" {
                    lines.push(format!("X-GNOME-Autostart-enabled={enabled_val}"));
                    saw_gnome = true;
                    continue;
                }
            }
        }
        lines.push(line.to_string());
    }
    if !saw_hidden {
        lines.push(format!("Hidden={hidden_val}"));
    }
    if !saw_gnome && !hidden {
        lines.push("X-GNOME-Autostart-enabled=true".to_string());
    }
    lines.join("\n") + "\n"
}

pub fn cmd_startup_state() -> i32 {
    let state = StartupState {
        available: true,
        autostart: scan_autostart(),
        exec_once: scan_exec_once(),
        services: scan_user_services(),
    };
    match serde_json::to_string(&state) {
        Ok(json) => {
            println!("{json}");
            0
        }
        Err(e) => {
            eprintln!("startup-state serialize error: {e}");
            1
        }
    }
}

pub fn cmd_startup(args: &[String]) -> i32 {
    let Some(action) = args.first().map(|s| s.as_str()) else {
        eprintln!("Usage: hyprdeck-qs-helper startup <toggle-autostart|add-autostart|remove-autostart|service> ...");
        return 2;
    };

    match action {
        "toggle-autostart" => {
            if args.len() < 3 {
                eprintln!("Usage: startup toggle-autostart <filename.desktop> <true|false>");
                return 2;
            }
            let filename = &args[1];
            let enable = args[2].eq_ignore_ascii_case("true") || args[2] == "1";
            if !is_safe_desktop_filename(filename) {
                eprintln!("Invalid desktop filename: {filename}");
                return 2;
            }
            let user_dir = xdg_config_home().join("autostart");
            if let Err(e) = fs::create_dir_all(&user_dir) {
                eprintln!("Failed to create autostart dir: {e}");
                return 1;
            }
            let user_path = user_dir.join(filename);
            let sys_path = PathBuf::from("/etc/xdg/autostart").join(filename);
            let source_raw = fs::read_to_string(&user_path)
                .or_else(|_| fs::read_to_string(&sys_path))
                .unwrap_or_else(|_| "[Desktop Entry]\nType=Application\n".to_string());
            let updated = set_desktop_hidden(&source_raw, !enable);
            if let Err(e) = atomic_write_bytes(&user_path, updated.as_bytes()) {
                eprintln!("Failed to write autostart entry: {e}");
                return 1;
            }
            0
        }
        "add-autostart" => {
            if args.len() < 3 {
                eprintln!("Usage: startup add-autostart <name> <exec> [comment]");
                return 2;
            }
            let name = args[1].trim();
            let exec = args[2].trim();
            let comment = args.get(3).map(|s| s.trim()).unwrap_or("");
            if name.is_empty() || exec.is_empty() {
                eprintln!("Name and command are required.");
                return 2;
            }
            let user_dir = xdg_config_home().join("autostart");
            if let Err(e) = fs::create_dir_all(&user_dir) {
                eprintln!("Failed to create autostart dir: {e}");
                return 1;
            }
            let filename = format!("{}.desktop", slugify_name(name));
            let user_path = user_dir.join(&filename);
            let mut body = format!(
                "[Desktop Entry]\nType=Application\nName={name}\nExec={exec}\nHidden=false\nX-GNOME-Autostart-enabled=true\n"
            );
            if !comment.is_empty() {
                body.push_str(&format!("Comment={comment}\n"));
            }
            if let Err(e) = atomic_write_bytes(&user_path, body.as_bytes()) {
                eprintln!("Failed to write autostart entry: {e}");
                return 1;
            }
            0
        }
        "remove-autostart" => {
            if args.len() < 2 {
                eprintln!("Usage: startup remove-autostart <filename.desktop>");
                return 2;
            }
            let filename = &args[1];
            if !is_safe_desktop_filename(filename) {
                eprintln!("Invalid desktop filename: {filename}");
                return 2;
            }
            let user_path = xdg_config_home().join("autostart").join(filename);
            if user_path.exists() {
                if let Err(e) = fs::remove_file(&user_path) {
                    eprintln!("Failed to remove autostart entry: {e}");
                    return 1;
                }
            }
            0
        }
        "service" => {
            if args.len() < 3 {
                eprintln!("Usage: startup service <unit.service> <start|stop|restart|enable|disable>");
                return 2;
            }
            let unit = &args[1];
            let verb = args[2].as_str();
            if !is_safe_unit_name(unit) {
                eprintln!("Invalid systemd unit name: {unit}");
                return 2;
            }
            if !matches!(verb, "start" | "stop" | "restart" | "enable" | "disable") {
                eprintln!("Unsupported service action: {verb}");
                return 2;
            }
            let (ok, _, err) = run_cmd_timeout(
                "systemctl",
                &["--user", verb, unit],
                &[],
                Duration::from_secs(10),
            );
            if !ok {
                eprintln!("{}", if err.trim().is_empty() { format!("systemctl --user {verb} {unit} failed") } else { err.trim().to_string() });
                return 1;
            }
            0
        }
        _ => {
            eprintln!("Unknown startup action: {action}");
            2
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn desktop_hidden_toggle_roundtrip() {
        let base = "[Desktop Entry]\nType=Application\nName=Demo\nExec=/usr/bin/demo\n";
        let disabled = set_desktop_hidden(base, true);
        assert!(disabled.contains("Hidden=true"));
        let enabled = set_desktop_hidden(&disabled, false);
        assert!(enabled.contains("Hidden=false"));
        assert!(!enabled.contains("Hidden=true"));
    }

    #[test]
    fn validates_unit_and_desktop_names() {
        assert!(is_safe_unit_name("hypridle.service"));
        assert!(!is_safe_unit_name("../evil.service"));
        assert!(!is_safe_unit_name("hypridle.timer"));
        assert!(is_safe_desktop_filename("discord.desktop"));
        assert!(!is_safe_desktop_filename("../discord.desktop"));
        assert!(!is_safe_desktop_filename("discord.sh"));
    }
}
