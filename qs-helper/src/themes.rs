use crate::util::run_cmd_timeout;
use regex::Regex;
use serde::Serialize;
use serde_json::json;
use std::collections::HashSet;
use std::env;
use std::fs;
use std::os::unix::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::OnceLock;
use std::thread;
use std::time::Duration;

fn read_text(path: &Path) -> Option<String> {
    if !path.is_file() {
        return None;
    }
    fs::read_to_string(path).ok()
}

fn parse_ini_key(raw: &str, section: &str, key: &str) -> Option<String> {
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

fn gsettings_get(key: &str) -> Option<String> {
    let (ok, out, _) = run_cmd_timeout(
        "gsettings",
        &["get", "org.gnome.desktop.interface", key],
        &[],
        Duration::from_secs(5),
    );
    if !ok {
        return None;
    }
    let val = out.trim().to_string();
    if val.len() >= 2 && val.starts_with('\'') && val.ends_with('\'') {
        Some(val[1..val.len() - 1].to_string())
    } else {
        Some(val)
    }
}

fn has_non_cursor_icon_dirs(index_path: &Path) -> bool {
    let Some(raw) = read_text(index_path) else { return false };
    let Some(dirs_raw) = parse_ini_key(&raw, "Icon Theme", "Directories") else { return false };
    for part in dirs_raw.split(',') {
        let seg = part.trim().to_lowercase();
        if seg.is_empty() || seg == "cursors" || seg.starts_with("cursors/") {
            continue;
        }
        return true;
    }
    false
}

fn discover_gtk_themes(home: &Path, active: &[Option<&str>]) -> Vec<String> {
    let mut found: HashSet<String> = HashSet::new();
    found.insert("Adwaita".to_string());
    if active.iter().any(|a| a.map(|s| s.trim() == "Adwaita-dark").unwrap_or(false)) {
        found.insert("Adwaita-dark".to_string());
    }
    let roots = [
        PathBuf::from("/usr/share/themes"),
        home.join(".themes"),
        home.join(".local/share/themes"),
    ];
    for root in &roots {
        let Ok(rd) = fs::read_dir(root) else { continue };
        for entry in rd.filter_map(|e| e.ok()) {
            let name = entry.file_name().to_string_lossy().to_string();
            if name.starts_with('.') || name == "Default" || name == "Emacs" {
                continue;
            }
            let full = entry.path();
            if full.is_dir() && (full.join("gtk-3.0").is_dir() || full.join("gtk-4.0").is_dir()) {
                found.insert(name);
            }
        }
    }
    let mut out: Vec<String> = found.into_iter().collect();
    out.sort_by_key(|s| s.to_lowercase());
    out
}

fn discover_icon_and_cursor_themes(home: &Path) -> (Vec<String>, Vec<String>) {
    let mut icons: HashSet<String> = HashSet::new();
    let mut cursors: HashSet<String> = HashSet::new();
    let roots = [
        PathBuf::from("/usr/share/icons"),
        home.join(".icons"),
        home.join(".local/share/icons"),
    ];
    for root in &roots {
        let Ok(rd) = fs::read_dir(root) else { continue };
        for entry in rd.filter_map(|e| e.ok()) {
            let name = entry.file_name().to_string_lossy().to_string();
            if name.starts_with('.') {
                continue;
            }
            let full = entry.path();
            if !full.is_dir() {
                continue;
            }
            let idx = full.join("index.theme");
            if name != "hicolor"
                && name != "locolor"
                && name != "default"
                && idx.is_file()
                && has_non_cursor_icon_dirs(&idx)
            {
                icons.insert(name.clone());
            }
            if full.join("cursors").is_dir() {
                cursors.insert(name);
            }
        }
    }
    let mut iv: Vec<String> = icons.into_iter().collect();
    let mut cv: Vec<String> = cursors.into_iter().collect();
    iv.sort_by_key(|s| s.to_lowercase());
    cv.sort_by_key(|s| s.to_lowercase());
    (iv, cv)
}

fn discover_qt_styles() -> Vec<String> {
    let mut styles: HashSet<String> = ["Fusion".to_string(), "Windows".to_string()].into_iter().collect();
    for d in ["/usr/lib/qt6/plugins/styles", "/usr/lib64/qt6/plugins/styles"] {
        let Ok(rd) = fs::read_dir(d) else { continue };
        for entry in rd.filter_map(|e| e.ok()) {
            let name = entry.file_name().to_string_lossy().to_string();
            if let Some(stem) = name.strip_suffix(".so") {
                let mapped = match stem {
                    "breeze6" => "Breeze",
                    "darkly6" => "Darkly",
                    "oxygen6" => "Oxygen",
                    "libqt6ct-style" => "qt6ct-style",
                    other => other,
                };
                styles.insert(mapped.to_string());
            }
        }
    }
    let mut out: Vec<String> = styles.into_iter().collect();
    out.sort_by_key(|s| s.to_lowercase());
    out
}

#[derive(Serialize)]
struct ColorSchemeItem {
    name: String,
    path: String,
}

fn discover_qt_color_schemes(colors_dir: &Path) -> Vec<ColorSchemeItem> {
    let Ok(rd) = fs::read_dir(colors_dir) else { return vec![] };
    let mut items = Vec::new();
    for entry in rd.filter_map(|e| e.ok()) {
        let name = entry.file_name().to_string_lossy().to_string();
        if let Some(stem) = name.strip_suffix(".colors") {
            let p = entry.path();
            if p.is_file() {
                items.push(ColorSchemeItem {
                    name: stem.to_string(),
                    path: p.to_string_lossy().to_string(),
                });
            }
        }
    }
    items.sort_by_key(|c| c.name.to_lowercase());
    items
}

#[derive(Serialize)]
struct WallpaperSection {
    path: String,
    exists: bool,
    source: String,
}

fn re_awww_image() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"currently displaying:\s*image:\s*(.+?)\s*$").unwrap())
}

fn probe_wallpaper(cache_path: &Path) -> WallpaperSection {
    let (ok, stdout, _) = run_cmd_timeout("awww", &["query"], &[], Duration::from_secs(5));
    if ok {
        let re = re_awww_image();
        for line in stdout.lines() {
            if let Some(cap) = re.captures(line) {
                let wp = cap[1].trim().to_string();
                let exists = Path::new(&wp).is_file();
                return WallpaperSection {
                    path: wp,
                    exists,
                    source: "awww".to_string(),
                };
            }
        }
    }
    if cache_path.symlink_metadata().is_ok() {
        let resolved = fs::canonicalize(cache_path).unwrap_or_else(|_| cache_path.to_path_buf());
        let exists = resolved.is_file();
        return WallpaperSection {
            path: resolved.to_string_lossy().to_string(),
            exists,
            source: "cache_symlink".to_string(),
        };
    }
    WallpaperSection {
        path: String::new(),
        exists: false,
        source: "none".to_string(),
    }
}

#[derive(Serialize)]
struct GtkSection {
    gsettings_theme: Option<String>,
    gtk3_theme: Option<String>,
    gtk4_theme: Option<String>,
    env_theme: Option<String>,
    effective_theme: String,
    installed: Vec<String>,
}

#[derive(Serialize)]
struct IconsSection {
    gsettings_theme: Option<String>,
    gtk3_theme: Option<String>,
    gtk4_theme: Option<String>,
    qt6ct_theme: Option<String>,
    is_dynamic: bool,
    installed: Vec<String>,
}

#[derive(Serialize)]
struct CursorSection {
    gsettings_theme: Option<String>,
    gtk3_theme: Option<String>,
    gtk4_theme: Option<String>,
    env_theme: Option<String>,
    size: i64,
    gsettings_size: Option<i64>,
    gtk4_size: Option<i64>,
    env_xcursor_size: Option<i64>,
    env_hyprcursor_size: Option<i64>,
    installed: Vec<String>,
}

#[derive(Serialize)]
struct QtSection {
    style: Option<String>,
    icon_theme: Option<String>,
    color_scheme_path: Option<String>,
    platform_theme_env: Option<String>,
    installed_styles: Vec<String>,
    installed_color_schemes: Vec<ColorSchemeItem>,
}

#[derive(Serialize)]
struct ThemeConflict {
    id: String,
    severity: String,
    explanation: String,
    fix_hint: String,
    copy_text: String,
}

#[derive(Serialize)]
struct ThemesState {
    available: bool,
    wallpaper: WallpaperSection,
    gtk: GtkSection,
    icons: IconsSection,
    cursor: CursorSection,
    qt: QtSection,
    color_scheme: String,
    conflicts: Vec<ThemeConflict>,
    error: Option<String>,
}

fn re_gtk_env_line() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r#"hl\.env\(\s*["']GTK_THEME["']\s*,\s*["']([^"']*)["']\s*\)"#).unwrap())
}

fn read_hyprland_gtk_env_line(path: &Path) -> String {
    let Some(raw) = read_text(path) else { return String::new() };
    let re = re_gtk_env_line();
    for line in raw.lines() {
        if re.is_match(line) && !line.trim_start().starts_with("--") {
            return line.trim().to_string();
        }
    }
    String::new()
}

fn compute_theme_conflicts(
    hyprland_lua: &Path,
    gtk_section: &GtkSection,
    icons_section: &IconsSection,
    cursor_section: &CursorSection,
    qt_section: &QtSection,
) -> Vec<ThemeConflict> {
    let mut conflicts = Vec::new();
    if let Some(ref env_gtk) = gtk_section.env_theme {
        let exact = read_hyprland_gtk_env_line(hyprland_lua);
        let hint_line = if !exact.is_empty() {
            exact
        } else {
            format!(r#"hl.env("GTK_THEME", "{env_gtk}")"#)
        };
        conflicts.push(ThemeConflict {
            id: "gtk_theme_env_override".to_string(),
            severity: "warning".to_string(),
            explanation: format!(
                "Environment variable GTK_THEME='{env_gtk}' overrides gsettings and GTK settings.ini for all apps."
            ),
            fix_hint: format!(
                "Remove or comment out `{hint_line}` in hyprland.lua, then log out and log back in."
            ),
            copy_text: hint_line,
        });
    }

    let gtk_vals: HashSet<&str> = [
        gtk_section.gsettings_theme.as_deref(),
        gtk_section.gtk3_theme.as_deref(),
        gtk_section.gtk4_theme.as_deref(),
    ]
    .into_iter()
    .flatten()
    .filter(|s| !s.is_empty())
    .collect();
    if gtk_vals.len() > 1 {
        conflicts.push(ThemeConflict {
            id: "gtk_theme_mismatch".to_string(),
            severity: "warning".to_string(),
            explanation: format!(
                "GTK theme differs across gsettings ({}), GTK3 ({}), and GTK4 ({}).",
                gtk_section.gsettings_theme.as_deref().unwrap_or("None"),
                gtk_section.gtk3_theme.as_deref().unwrap_or("None"),
                gtk_section.gtk4_theme.as_deref().unwrap_or("None"),
            ),
            fix_hint: "Apply a GTK theme from this page to sync gsettings, gtk-3.0, and gtk-4.0."
                .to_string(),
            copy_text: String::new(),
        });
    }

    let cur_themes: HashSet<&str> = [
        cursor_section.gsettings_theme.as_deref(),
        cursor_section.gtk4_theme.as_deref(),
        cursor_section.gtk3_theme.as_deref(),
        cursor_section.env_theme.as_deref(),
    ]
    .into_iter()
    .flatten()
    .filter(|s| !s.is_empty())
    .collect();
    let cur_sizes: HashSet<i64> = [
        cursor_section.gsettings_size,
        cursor_section.gtk4_size,
        cursor_section.env_xcursor_size,
        cursor_section.env_hyprcursor_size,
    ]
    .into_iter()
    .flatten()
    .collect();
    if cur_themes.len() > 1 || cur_sizes.len() > 1 {
        conflicts.push(ThemeConflict {
            id: "cursor_mismatch".to_string(),
            severity: "warning".to_string(),
            explanation:
                "Cursor theme or size differs across gsettings, GTK ini, and XCURSOR/HYPRCURSOR env."
                    .to_string(),
            fix_hint:
                "Apply cursor theme/size from this page and ensure hyprland.lua XCURSOR_* env matches."
                    .to_string(),
            copy_text: String::new(),
        });
    }

    let active_icon = icons_section
        .gsettings_theme
        .as_deref()
        .or(icons_section.gtk3_theme.as_deref())
        .or(icons_section.gtk4_theme.as_deref())
        .unwrap_or("");
    if !active_icon.is_empty() && !active_icon.ends_with("-Dynamic") {
        conflicts.push(ThemeConflict {
            id: "icon_theme_non_dynamic".to_string(),
            severity: "warning".to_string(),
            explanation: format!(
                "Icon theme is '{active_icon}'; matugen-icons-sync will reset it to 'Papirus-Dynamic' on the next wallpaper change."
            ),
            fix_hint: "Select 'Papirus-Dynamic' (recommended) to keep icons synced with wallpaper."
                .to_string(),
            copy_text: String::new(),
        });
    }

    let qt_icon_s = qt_section.icon_theme.as_deref().unwrap_or("").trim();
    if !active_icon.is_empty() && !qt_icon_s.is_empty() && qt_icon_s != active_icon {
        conflicts.push(ThemeConflict {
            id: "qt_gtk_icon_mismatch".to_string(),
            severity: "info".to_string(),
            explanation: format!(
                "Qt6ct icon theme ('{qt_icon_s}') differs from GTK icon theme ('{active_icon}')."
            ),
            fix_hint: "Update Qt6ct icon theme below if you want Qt and GTK apps to share icons."
                .to_string(),
            copy_text: String::new(),
        });
    }
    conflicts
}

pub fn cmd_themes_state() -> i32 {
    let home = PathBuf::from(
        env::var("HYPRDECK_THEMES_HOME")
            .ok()
            .filter(|s| !s.is_empty())
            .or_else(|| env::var("HOME").ok())
            .unwrap_or_else(|| "/root".to_string()),
    );

    let gtk3_ini = home.join(".config/gtk-3.0/settings.ini");
    let gtk4_ini = home.join(".config/gtk-4.0/settings.ini");
    let qt6ct_conf = home.join(".config/qt6ct/qt6ct.conf");
    let qt6ct_colors = home.join(".config/qt6ct/colors");
    let cache_wp = home.join(".cache/current_wallpaper");
    let hyprland_lua = home.join(".config/hypr/hyprland.lua");

    let ini3_raw = read_text(&gtk3_ini).unwrap_or_default();
    let ini4_raw = read_text(&gtk4_ini).unwrap_or_default();
    let qt_raw = read_text(&qt6ct_conf).unwrap_or_default();

    // Run all 5 gsettings queries + awww query in parallel
    let (gs_gtk, gs_icon, gs_cursor, gs_cursor_size_raw, gs_color_scheme, wallpaper) =
        thread::scope(|s| {
            let t1 = s.spawn(|| gsettings_get("gtk-theme"));
            let t2 = s.spawn(|| gsettings_get("icon-theme"));
            let t3 = s.spawn(|| gsettings_get("cursor-theme"));
            let t4 = s.spawn(|| gsettings_get("cursor-size"));
            let t5 = s.spawn(|| gsettings_get("color-scheme"));
            let t6 = s.spawn(|| probe_wallpaper(&cache_wp));
            (
                t1.join().unwrap(),
                t2.join().unwrap(),
                t3.join().unwrap(),
                t4.join().unwrap(),
                t5.join().unwrap(),
                t6.join().unwrap(),
            )
        });

    let gs_cursor_size = gs_cursor_size_raw.as_deref().and_then(|s| s.parse::<i64>().ok());
    let gtk3_theme = parse_ini_key(&ini3_raw, "Settings", "gtk-theme-name");
    let gtk4_theme = parse_ini_key(&ini4_raw, "Settings", "gtk-theme-name");
    let gtk3_icon = parse_ini_key(&ini3_raw, "Settings", "gtk-icon-theme-name");
    let gtk4_icon = parse_ini_key(&ini4_raw, "Settings", "gtk-icon-theme-name");
    let gtk3_cursor = parse_ini_key(&ini3_raw, "Settings", "gtk-cursor-theme-name");
    let gtk4_cursor = parse_ini_key(&ini4_raw, "Settings", "gtk-cursor-theme-name");
    let gtk4_cursor_size =
        parse_ini_key(&ini4_raw, "Settings", "gtk-cursor-theme-size").and_then(|s| s.parse::<i64>().ok());

    let env_opt = |k: &str| env::var(k).ok().map(|s| s.trim().to_string()).filter(|s| !s.is_empty());
    let env_gtk_theme = env_opt("GTK_THEME");
    let env_xcursor_theme = env_opt("XCURSOR_THEME");
    let env_xcursor_size = env_opt("XCURSOR_SIZE").and_then(|s| s.parse::<i64>().ok());
    let env_hyprcursor_size = env_opt("HYPRCURSOR_SIZE").and_then(|s| s.parse::<i64>().ok());
    let platform_theme_env = env_opt("QT_QPA_PLATFORMTHEME");

    let installed_gtk = discover_gtk_themes(
        &home,
        &[gs_gtk.as_deref(), gtk3_theme.as_deref(), gtk4_theme.as_deref()],
    );
    let (installed_icons, installed_cursors) = discover_icon_and_cursor_themes(&home);
    let installed_qt_styles = discover_qt_styles();
    let installed_qt_schemes = discover_qt_color_schemes(&qt6ct_colors);

    let qt_style = parse_ini_key(&qt_raw, "Appearance", "style");
    let qt_icon = parse_ini_key(&qt_raw, "Appearance", "icon_theme");
    let qt_scheme = parse_ini_key(&qt_raw, "Appearance", "color_scheme_path");

    let effective_theme = env_gtk_theme
        .clone()
        .or_else(|| gs_gtk.clone())
        .or_else(|| gtk3_theme.clone())
        .or_else(|| gtk4_theme.clone())
        .unwrap_or_default();

    let gtk_section = GtkSection {
        gsettings_theme: gs_gtk,
        gtk3_theme,
        gtk4_theme,
        env_theme: env_gtk_theme,
        effective_theme,
        installed: installed_gtk,
    };
    let icons_section = IconsSection {
        is_dynamic: gs_icon.as_deref().is_some_and(|t| t.ends_with("-Dynamic")),
        gsettings_theme: gs_icon,
        gtk3_theme: gtk3_icon,
        gtk4_theme: gtk4_icon,
        qt6ct_theme: qt_icon.clone(),
        installed: installed_icons,
    };
    let cursor_section = CursorSection {
        size: gs_cursor_size.or(gtk4_cursor_size).or(env_xcursor_size).unwrap_or(24),
        gsettings_theme: gs_cursor,
        gtk3_theme: gtk3_cursor,
        gtk4_theme: gtk4_cursor,
        env_theme: env_xcursor_theme,
        gsettings_size: gs_cursor_size,
        gtk4_size: gtk4_cursor_size,
        env_xcursor_size,
        env_hyprcursor_size,
        installed: installed_cursors,
    };
    let qt_section = QtSection {
        style: qt_style,
        icon_theme: qt_icon,
        color_scheme_path: qt_scheme,
        platform_theme_env,
        installed_styles: installed_qt_styles,
        installed_color_schemes: installed_qt_schemes,
    };

    let conflicts = compute_theme_conflicts(
        &hyprland_lua,
        &gtk_section,
        &icons_section,
        &cursor_section,
        &qt_section,
    );

    let state = ThemesState {
        available: true,
        wallpaper,
        gtk: gtk_section,
        icons: icons_section,
        cursor: cursor_section,
        qt: qt_section,
        color_scheme: gs_color_scheme.unwrap_or_else(|| "prefer-dark".to_string()),
        conflicts,
        error: None,
    };
    match serde_json::to_string(&state) {
        Ok(j) => {
            println!("{j}");
            0
        }
        Err(e) => {
            eprintln!("Failed to serialize themes state: {e}");
            1
        }
    }
}

fn cmd_wallpaper_open() -> i32 {
    let home = PathBuf::from(
        env::var("HYPRDECK_THEMES_HOME")
            .ok()
            .filter(|s| !s.is_empty())
            .or_else(|| env::var("HOME").ok())
            .unwrap_or_else(|| "/root".to_string()),
    );
    let carousel = home.join(".local/bin/wallpaper-carousel");
    if !carousel.is_file() {
        println!(
            "{}",
            json!({"ok": false, "before": null, "after": null, "error": format!("Wallpaper picker not found: {}", carousel.to_string_lossy())})
        );
        return 1;
    }

    let mut cmd = Command::new(&carousel);
    cmd.stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .process_group(0);
    match cmd.spawn() {
        Ok(_) => {
            println!(
                "{}",
                json!({"ok": true, "launched": carousel.to_string_lossy(), "error": null})
            );
            0
        }
        Err(e) => {
            println!(
                "{}",
                json!({"ok": false, "before": null, "after": null, "error": format!("Failed to launch wallpaper picker: {e}")})
            );
            1
        }
    }
}

pub fn cmd_themes(args: &[String]) -> i32 {
    let sub = args.first().map(|s| s.as_str()).unwrap_or("state");
    match sub {
        "state" => cmd_themes_state(),
        "wallpaper-open" => cmd_wallpaper_open(),
        "dynamic-icons" => crate::theme_extras::cmd_dynamic_icons(&args[1..]),
        "preview" => crate::theme_extras::cmd_theme_preview(&args[1..]),
        _ => {
            eprintln!("Usage: hyprdeck-qs-helper themes <state|wallpaper-open|dynamic-icons|preview>");
            2
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_ini_keys_and_icon_dirs() {
        let ini = "[Other]\nfoo=bar\n[Settings]\n# comment\ngtk-theme-name = Adwaita-dark\n";
        assert_eq!(parse_ini_key(ini, "Settings", "gtk-theme-name").as_deref(), Some("Adwaita-dark"));
        assert_eq!(parse_ini_key(ini, "Settings", "missing"), None);

        let dir = std::env::temp_dir().join(format!("qs_helper_themes_{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let idx_cursor_only = dir.join("c.theme");
        fs::write(&idx_cursor_only, "[Icon Theme]\nDirectories=cursors\n").unwrap();
        assert!(!has_non_cursor_icon_dirs(&idx_cursor_only));

        let idx_real = dir.join("r.theme");
        fs::write(&idx_real, "[Icon Theme]\nDirectories=cursors,16x16/apps\n").unwrap();
        assert!(has_non_cursor_icon_dirs(&idx_real));

        let lua = dir.join("hyprland.lua");
        fs::write(&lua, "-- hl.env(\"GTK_THEME\", \"Old\")\nhl.env(\"GTK_THEME\", \"Adwaita:dark\")\n").unwrap();
        assert_eq!(read_hyprland_gtk_env_line(&lua), "hl.env(\"GTK_THEME\", \"Adwaita:dark\")");
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn detects_theme_conflicts() {
        let gtk = GtkSection {
            gsettings_theme: Some("Adwaita".into()),
            gtk3_theme: Some("Breeze".into()),
            gtk4_theme: Some("Adwaita".into()),
            env_theme: Some("Adwaita".into()),
            effective_theme: "Adwaita".into(),
            installed: vec![],
        };
        let icons = IconsSection {
            gsettings_theme: Some("Papirus".into()),
            gtk3_theme: None,
            gtk4_theme: None,
            qt6ct_theme: Some("Breeze".into()),
            is_dynamic: false,
            installed: vec![],
        };
        let cursor = CursorSection {
            gsettings_theme: Some("Bibata".into()),
            gtk3_theme: Some("Adwaita".into()),
            gtk4_theme: None,
            env_theme: None,
            size: 24,
            gsettings_size: Some(24),
            gtk4_size: None,
            env_xcursor_size: None,
            env_hyprcursor_size: None,
            installed: vec![],
        };
        let qt = QtSection {
            style: None,
            icon_theme: Some("Breeze".into()),
            color_scheme_path: None,
            platform_theme_env: None,
            installed_styles: vec![],
            installed_color_schemes: vec![],
        };
        let conflicts = compute_theme_conflicts(Path::new("/nonexistent"), &gtk, &icons, &cursor, &qt);
        let ids: Vec<&str> = conflicts.iter().map(|c| c.id.as_str()).collect();
        assert!(ids.contains(&"gtk_theme_env_override"));
        assert!(ids.contains(&"gtk_theme_mismatch"));
        assert!(ids.contains(&"cursor_mismatch"));
        assert!(ids.contains(&"icon_theme_non_dynamic"));
        assert!(ids.contains(&"qt_gtk_icon_mismatch"));
    }
}
