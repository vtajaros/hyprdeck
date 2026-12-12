//! System theme mutation operations: GTK, icons, cursor, and Qt6ct with validation,
//! backup, atomic write, and readback verification.

use hyprdeck_core::backups::{create_backup, restore_backup_record};
use hyprdeck_core::env::EnvMap;
use hyprdeck_core::fs_safe::atomic_write_bytes;
use hyprdeck_core::live_cmd::run_live_cmd;
use regex::Regex;
use serde_json::{json, Value};
use std::collections::{BTreeSet, HashMap};
use std::fs;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::sync::OnceLock;
use std::time::Duration;

pub const MIN_CURSOR_SIZE: i64 = 16;
pub const MAX_CURSOR_SIZE: i64 = 64;

fn hostile_chars_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r#"[\x00-\x1f\x7f=/\\;|&$`<>(){}\[\]*?'"`]"#).unwrap())
}

pub fn validate_theme_name(name: &str) -> Result<String, String> {
    let cleaned = name.trim();
    if cleaned.is_empty() {
        return Err("Theme name must be a non-empty string.".to_string());
    }
    if cleaned.starts_with('-') || cleaned.contains("..") || hostile_chars_re().is_match(cleaned) {
        return Err(format!("Unsafe or invalid theme name: {name:?}."));
    }
    Ok(cleaned.to_string())
}

pub fn validate_cursor_size(size: i64) -> Result<i64, String> {
    if !(MIN_CURSOR_SIZE..=MAX_CURSOR_SIZE).contains(&size) {
        return Err(format!(
            "Cursor size must be between {MIN_CURSOR_SIZE} and {MAX_CURSOR_SIZE}, got {size}."
        ));
    }
    Ok(size)
}

pub fn parse_ini_key(raw: &str, section: &str, key: &str) -> Option<String> {
    let mut in_section = false;
    let target = section.trim();
    for line in raw.lines() {
        let s = line.trim();
        if s.is_empty() || s.starts_with('#') || s.starts_with(';') {
            continue;
        }
        if s.starts_with('[') && s.ends_with(']') {
            in_section = s[1..s.len() - 1].trim() == target;
            continue;
        }
        if !in_section {
            continue;
        }
        if let Some((k, v)) = s.split_once('=') {
            if k.trim() == key {
                return Some(v.trim().to_string());
            }
        }
    }
    None
}

/// Update or insert `key` in `[section]` while preserving all other lines, spacing, and trailing newline.
pub fn edit_ini_key(raw: &str, section: &str, key: &str, value: &str) -> String {
    let had_trailing_nl = if raw.is_empty() { true } else { raw.ends_with('\n') };
    let lines: Vec<&str> = if raw.is_empty() {
        Vec::new()
    } else {
        raw.lines().collect()
    };
    let target_sec = section.trim();
    let mut in_section = false;
    let mut sec_found = false;
    let mut replaced = false;
    let mut out_lines: Vec<String> = Vec::with_capacity(lines.len() + 2);

    for line in lines {
        let stripped = line.trim();
        if stripped.starts_with('[') && stripped.ends_with(']') {
            if in_section && !replaced {
                let mut insert_at = out_lines.len();
                while insert_at > 0 && out_lines[insert_at - 1].trim().is_empty() {
                    insert_at -= 1;
                }
                out_lines.insert(insert_at, format!("{key}={value}"));
                replaced = true;
            }
            in_section = stripped[1..stripped.len() - 1].trim() == target_sec;
            if in_section {
                sec_found = true;
            }
            out_lines.push(line.to_string());
            continue;
        }

        if in_section
            && !replaced
            && !stripped.is_empty()
            && !stripped.starts_with('#')
            && !stripped.starts_with(';')
        {
            if let Some((lhs, rhs)) = line.split_once('=') {
                if lhs.trim() == key {
                    let sep = if lhs.ends_with(' ') && rhs.starts_with(' ') {
                        " = "
                    } else {
                        "="
                    };
                    out_lines.push(format!("{}{sep}{value}", lhs.trim_end()));
                    replaced = true;
                    continue;
                }
            }
        }

        out_lines.push(line.to_string());
    }

    if !replaced {
        if sec_found {
            let mut insert_at = out_lines.len();
            while insert_at > 0 && out_lines[insert_at - 1].trim().is_empty() {
                insert_at -= 1;
            }
            out_lines.insert(insert_at, format!("{key}={value}"));
        } else {
            if out_lines.last().map(|l| !l.trim().is_empty()).unwrap_or(false) {
                out_lines.push(String::new());
            }
            out_lines.push(format!("[{target_sec}]"));
            out_lines.push(format!("{key}={value}"));
        }
    }

    let mut result = out_lines.join("\n");
    if had_trailing_nl {
        result.push('\n');
    }
    result
}

pub struct ThemesPaths {
    pub home: PathBuf,
    pub gtk3_ini: PathBuf,
    pub gtk4_ini: PathBuf,
    pub qt6ct_conf: PathBuf,
    pub qt6ct_colors_dir: PathBuf,
}

pub fn resolve_themes_paths(env: &EnvMap) -> ThemesPaths {
    let home = if let Some(h) = env.get_hyprdeck("THEMES_HOME") {
        env.expand_and_abspath(&h)
    } else {
        env.home_dir()
    };
    let cfg = home.join(".config");
    ThemesPaths {
        gtk3_ini: cfg.join("gtk-3.0").join("settings.ini"),
        gtk4_ini: cfg.join("gtk-4.0").join("settings.ini"),
        qt6ct_conf: cfg.join("qt6ct").join("qt6ct.conf"),
        qt6ct_colors_dir: cfg.join("qt6ct").join("colors"),
        home,
    }
}

fn has_non_cursor_icon_dirs(index_path: &Path) -> bool {
    let Ok(raw) = fs::read_to_string(index_path) else {
        return false;
    };
    let Some(dirs_raw) = parse_ini_key(&raw, "Icon Theme", "Directories") else {
        return false;
    };
    dirs_raw.split(',').any(|part| {
        let seg = part.trim().to_lowercase();
        !seg.is_empty() && seg != "cursors" && !seg.starts_with("cursors/")
    })
}

pub fn discover_gtk_themes(paths: &ThemesPaths) -> BTreeSet<String> {
    let mut found = BTreeSet::new();
    found.insert("Adwaita".to_string());
    found.insert("Adwaita-dark".to_string());
    for root in [
        paths.home.join(".themes"),
        paths.home.join(".local/share/themes"),
        PathBuf::from("/usr/share/themes"),
    ] {
        let Ok(rd) = fs::read_dir(&root) else { continue };
        for entry in rd.filter_map(|e| e.ok()) {
            let p = entry.path();
            if p.is_dir() && (p.join("gtk-3.0").is_dir() || p.join("gtk-4.0").is_dir() || p.join("index.theme").is_file()) {
                if let Some(name) = p.file_name().and_then(|s| s.to_str()) {
                    found.insert(name.to_string());
                }
            }
        }
    }
    found
}

pub fn discover_icon_and_cursor_themes(paths: &ThemesPaths) -> (BTreeSet<String>, BTreeSet<String>) {
    let mut icons = BTreeSet::new();
    let mut cursors = BTreeSet::new();
    for root in [
        paths.home.join(".icons"),
        paths.home.join(".local/share/icons"),
        PathBuf::from("/usr/share/icons"),
    ] {
        let Ok(rd) = fs::read_dir(&root) else { continue };
        for entry in rd.filter_map(|e| e.ok()) {
            let p = entry.path();
            if !p.is_dir() {
                continue;
            }
            let Some(name) = p.file_name().and_then(|s| s.to_str()) else {
                continue;
            };
            if p.join("cursors").is_dir() {
                cursors.insert(name.to_string());
            }
            if has_non_cursor_icon_dirs(&p.join("index.theme")) {
                icons.insert(name.to_string());
            }
        }
    }
    (icons, cursors)
}

pub fn discover_qt_styles() -> BTreeSet<String> {
    let mut styles = BTreeSet::new();
    for builtin in ["Fusion", "Windows"] {
        styles.insert(builtin.to_string());
    }
    for dir in [
        "/usr/lib/qt6/plugins/styles",
        "/usr/lib64/qt6/plugins/styles",
        "/usr/lib/x86_64-linux-gnu/qt6/plugins/styles",
    ] {
        let Ok(rd) = fs::read_dir(dir) else { continue };
        for entry in rd.filter_map(|e| e.ok()) {
            let fname = entry.file_name().to_string_lossy().to_string();
            if let Some(stem) = fname.strip_suffix(".so") {
                let mapped = match stem {
                    "breeze6" | "breeze" | "libbreeze" => Some("Breeze"),
                    "darkly6" | "darkly" => Some("Darkly"),
                    "oxygen6" | "oxygen" => Some("Oxygen"),
                    "libqt6ct-style" | "qt6ct-style" => Some("qt6ct-style"),
                    _ => None,
                };
                if let Some(m) = mapped {
                    styles.insert(m.to_string());
                } else {
                    let name = stem.strip_prefix("lib").unwrap_or(stem);
                    if name.eq_ignore_ascii_case("kvantum") {
                        styles.insert("kvantum".to_string());
                        styles.insert("kvantum-dark".to_string());
                    } else if !name.is_empty() {
                        styles.insert(name.to_string());
                    }
                }
            }
        }
    }
    styles
}

pub fn discover_qt_color_schemes(colors_dir: &Path) -> Vec<(String, String)> {
    let mut out = Vec::new();
    for dir in [colors_dir.to_path_buf(), PathBuf::from("/usr/share/qt6ct/colors")] {
        let Ok(rd) = fs::read_dir(&dir) else { continue };
        for entry in rd.filter_map(|e| e.ok()) {
            let p = entry.path();
            let ext = p.extension().and_then(|s| s.to_str());
            if ext == Some("colors") || ext == Some("conf") {
                if let Some(stem) = p.file_stem().and_then(|s| s.to_str()) {
                    out.push((stem.to_string(), p.to_string_lossy().to_string()));
                }
            }
        }
    }
    out
}

fn write_ini_with_backup(
    path: &Path,
    section: &str,
    updates: &[(String, String)],
    default_mode: u32,
    backup_dir: Option<&Path>,
    env: &EnvMap,
) -> Result<(), String> {
    let resolved_bdir = env.resolve_backup_dir(backup_dir);
    let existed = path.is_file();
    let mut record = None;
    let raw = if existed {
        record = Some(
            create_backup(path, Some(&resolved_bdir), None, env, None, Some("edit"))
                .map_err(|e| format!("Backup failed for {}: {e}", path.display()))?,
        );
        fs::read_to_string(path).unwrap_or_default()
    } else {
        String::new()
    };

    let mut updated = raw;
    for (k, v) in updates {
        updated = edit_ini_key(&updated, section, k, v);
    }

    if let Err(e) = atomic_write_bytes(
        path,
        updated.as_bytes(),
        if existed { Some(path) } else { None },
    ) {
        if let Some(ref rec) = record {
            let _ = restore_backup_record(rec, None, true, &resolved_bdir);
        }
        return Err(format!("Write failed for {}: {e}", path.display()));
    }
    if !existed {
        let _ = fs::set_permissions(path, fs::Permissions::from_mode(default_mode));
    }

    let verify_raw = fs::read_to_string(path).unwrap_or_default();
    for (k, v) in updates {
        let got = parse_ini_key(&verify_raw, section, k);
        if got.as_deref() != Some(v.as_str()) {
            if let Some(ref rec) = record {
                let _ = restore_backup_record(rec, None, true, &resolved_bdir);
            }
            return Err(format!(
                "INI readback mismatch for [{section}] {k}: expected {v:?}, got {got:?}"
            ));
        }
    }
    Ok(())
}

fn gsettings_set(key: &str, value: &str) -> Result<(), String> {
    let res = run_live_cmd(
        &["gsettings", "set", "org.gnome.desktop.interface", key, value],
        Duration::from_secs(5),
        None,
    );
    if !res.ok {
        let msg = if !res.err.trim().is_empty() {
            res.err.trim().to_string()
        } else {
            format!("gsettings set {key} failed (rc={})", res.rc)
        };
        return Err(msg);
    }
    Ok(())
}

fn gsettings_get(key: &str) -> Option<String> {
    let res = run_live_cmd(
        &["gsettings", "get", "org.gnome.desktop.interface", key],
        Duration::from_secs(5),
        None,
    );
    if !res.ok {
        return None;
    }
    let val = res.out.trim();
    if val.len() >= 2 && val.starts_with('\'') && val.ends_with('\'') {
        Some(val[1..val.len() - 1].to_string())
    } else {
        Some(val.to_string())
    }
}

pub fn set_gtk_theme(name: &str, env: &EnvMap, backup_dir: Option<&Path>) -> Value {
    let clean = match validate_theme_name(name) {
        Ok(c) => c,
        Err(e) => return json!({"ok": false, "error": e}),
    };
    let paths = resolve_themes_paths(env);
    let installed = discover_gtk_themes(&paths);
    if !installed.contains(&clean) {
        return json!({"ok": false, "error": format!("Unknown GTK theme: {clean:?}.")});
    }
    if let Err(e) = gsettings_set("gtk-theme", &clean) {
        return json!({"ok": false, "error": e});
    }
    let updates = vec![("gtk-theme-name".to_string(), clean.clone())];
    for ini_path in [&paths.gtk3_ini, &paths.gtk4_ini] {
        if let Err(e) = write_ini_with_backup(ini_path, "Settings", &updates, 0o600, backup_dir, env) {
            return json!({"ok": false, "error": e});
        }
    }
    let after_gs = gsettings_get("gtk-theme");
    if after_gs.as_deref() != Some(clean.as_str()) {
        return json!({
            "ok": false,
            "error": format!("gsettings readback mismatch: expected {clean:?}, got {after_gs:?}.")
        });
    }
    let scope = if env.get_raw("GTK_THEME").filter(|s| !s.is_empty()).is_some() {
        "next_login"
    } else {
        "new_apps"
    };
    json!({"ok": true, "apply_scope": scope, "error": null})
}

pub fn set_icon_theme(name: &str, env: &EnvMap, backup_dir: Option<&Path>) -> Value {
    let clean = match validate_theme_name(name) {
        Ok(c) => c,
        Err(e) => return json!({"ok": false, "error": e}),
    };
    let paths = resolve_themes_paths(env);
    let (installed_icons, _) = discover_icon_and_cursor_themes(&paths);
    if !installed_icons.contains(&clean) {
        return json!({"ok": false, "error": format!("Unknown icon theme: {clean:?}.")});
    }
    if let Err(e) = gsettings_set("icon-theme", &clean) {
        return json!({"ok": false, "error": e});
    }
    let updates = vec![("gtk-icon-theme-name".to_string(), clean.clone())];
    for ini_path in [&paths.gtk3_ini, &paths.gtk4_ini] {
        if let Err(e) = write_ini_with_backup(ini_path, "Settings", &updates, 0o600, backup_dir, env) {
            return json!({"ok": false, "error": e});
        }
    }
    let after_gs = gsettings_get("icon-theme");
    if after_gs.as_deref() != Some(clean.as_str()) {
        return json!({
            "ok": false,
            "error": format!("Icon readback mismatch: expected {clean:?}, got {after_gs:?}.")
        });
    }
    let warning = if clean.ends_with("-Dynamic") {
        Value::Null
    } else {
        json!("matugen-icons-sync will revert icon theme to 'Papirus-Dynamic' on the next wallpaper change.")
    };
    json!({"ok": true, "apply_scope": "new_apps", "warning": warning, "error": null})
}

pub fn set_cursor(name: &str, size: Option<i64>, env: &EnvMap, backup_dir: Option<&Path>) -> Value {
    let clean = match validate_theme_name(name) {
        Ok(c) => c,
        Err(e) => return json!({"ok": false, "error": e}),
    };
    let target_size = match size {
        Some(s) => match validate_cursor_size(s) {
            Ok(v) => v,
            Err(e) => return json!({"ok": false, "error": e}),
        },
        None => gsettings_get("cursor-size")
            .and_then(|s| s.parse::<i64>().ok())
            .unwrap_or(24),
    };
    let paths = resolve_themes_paths(env);
    let (_, installed_cursors) = discover_icon_and_cursor_themes(&paths);
    if !installed_cursors.contains(&clean) {
        return json!({"ok": false, "error": format!("Unknown or non-cursor theme: {clean:?}.")});
    }

    let size_str = target_size.to_string();
    let hypr = run_live_cmd(
        &["hyprctl", "setcursor", &clean, &size_str],
        Duration::from_secs(5),
        None,
    );
    if !hypr.ok {
        return json!({
            "ok": false,
            "error": if !hypr.err.trim().is_empty() { hypr.err.trim().to_string() } else { format!("hyprctl setcursor failed (rc={})", hypr.rc) }
        });
    }
    if let Err(e) = gsettings_set("cursor-theme", &clean) {
        return json!({"ok": false, "error": e});
    }
    if let Err(e) = gsettings_set("cursor-size", &size_str) {
        return json!({"ok": false, "error": e});
    }
    let updates = vec![
        ("gtk-cursor-theme-name".to_string(), clean.clone()),
        ("gtk-cursor-theme-size".to_string(), size_str),
    ];
    for ini_path in [&paths.gtk3_ini, &paths.gtk4_ini] {
        if let Err(e) = write_ini_with_backup(ini_path, "Settings", &updates, 0o600, backup_dir, env) {
            return json!({"ok": false, "error": e});
        }
    }
    json!({"ok": true, "apply_scope": "live", "error": null})
}

pub fn set_qt(
    style: Option<&str>,
    icon_theme: Option<&str>,
    color_scheme_path: Option<&str>,
    env: &EnvMap,
    backup_dir: Option<&Path>,
) -> Value {
    if style.is_none() && icon_theme.is_none() && color_scheme_path.is_none() {
        return json!({"ok": false, "error": "At least one of style, icon_theme, or color_scheme_path must be specified."});
    }
    let paths = resolve_themes_paths(env);
    let mut updates: Vec<(String, String)> = Vec::new();

    if let Some(st) = style {
        let clean = match validate_theme_name(st) {
            Ok(c) => c,
            Err(e) => return json!({"ok": false, "error": e}),
        };
        let installed = discover_qt_styles();
        if !installed.contains(&clean) {
            return json!({"ok": false, "error": format!("Unknown Qt style: {clean:?}.")});
        }
        updates.push(("style".to_string(), clean));
    }

    if let Some(ic) = icon_theme {
        let clean = match validate_theme_name(ic) {
            Ok(c) => c,
            Err(e) => return json!({"ok": false, "error": e}),
        };
        let (installed_icons, _) = discover_icon_and_cursor_themes(&paths);
        if !installed_icons.contains(&clean) {
            return json!({"ok": false, "error": format!("Unknown icon theme: {clean:?}.")});
        }
        updates.push(("icon_theme".to_string(), clean));
    }

    if let Some(cs) = color_scheme_path {
        let schemes = discover_qt_color_schemes(&paths.qt6ct_colors_dir);
        let cand = cs.trim();
        let mut lookup: HashMap<String, String> = HashMap::new();
        for (name, full) in &schemes {
            lookup.insert(full.clone(), full.clone());
            lookup.insert(name.clone(), full.clone());
            if let Some(base) = Path::new(full).file_name().and_then(|s| s.to_str()) {
                lookup.insert(base.to_string(), full.clone());
            }
        }
        let Some(resolved) = lookup.get(cand) else {
            return json!({"ok": false, "error": format!("Unknown Qt6ct color scheme: {cs:?}.")});
        };
        updates.push(("color_scheme_path".to_string(), resolved.clone()));
    }

    if let Err(e) = write_ini_with_backup(
        &paths.qt6ct_conf,
        "Appearance",
        &updates,
        0o644,
        backup_dir,
        env,
    ) {
        return json!({"ok": false, "error": e});
    }
    json!({"ok": true, "apply_scope": "new_apps", "error": null})
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn edit_ini_preserves_order_and_spacing() {
        let raw = "[Settings]\ngtk-theme-name = Adwaita\ngtk-font-name=Sans 10\n";
        let out = edit_ini_key(raw, "Settings", "gtk-theme-name", "Breeze");
        assert_eq!(out, "[Settings]\ngtk-theme-name = Breeze\ngtk-font-name=Sans 10\n");
        let added = edit_ini_key(&out, "Settings", "gtk-icon-theme-name", "Papirus");
        assert!(added.contains("gtk-icon-theme-name=Papirus"));
    }

    #[test]
    fn rejects_hostile_theme_names() {
        assert!(validate_theme_name("../evil").is_err());
        assert!(validate_theme_name("-rf").is_err());
        assert!(validate_theme_name("foo;bar").is_err());
        assert_eq!(validate_theme_name("Adwaita-dark").unwrap(), "Adwaita-dark");
    }
}
