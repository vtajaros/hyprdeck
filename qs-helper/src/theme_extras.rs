//! Theme preview (icon & Xcursor PNG rendering) and dynamic single-accent icon recoloring.
//! Replaces legacy Python helpers `icons_dynamic.py` and `theme_preview.py`.

use crate::util::{atomic_write_bytes, home_dir, run_cmd_timeout, xdg_config_home, xdg_data_home};
use regex::Regex;
use serde_json::{json, Value};
use std::collections::HashSet;
use std::env;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::OnceLock;
use std::time::Duration;

const SKIP_PREFIXES: &[&str] = &["Papirus", "hicolor", "default", "locolor"];
const SAT_MIN: f64 = 0.25;
const VAL_MIN: f64 = 0.20;
const SINGLE_SHARE: f64 = 0.75;

const SAMPLE_ICONS: &[&str] = &[
    "folder",
    "user-home",
    "text-x-generic",
    "image-x-generic",
    "audio-x-generic",
    "utilities-terminal",
    "web-browser",
    "preferences-system",
];

const SAMPLE_CURSORS: &[(&str, &[&str])] = &[
    ("Default", &["left_ptr", "default", "arrow"]),
    ("Link", &["pointer", "hand2", "hand1", "pointing_hand"]),
    ("Text", &["text", "xterm", "ibeam"]),
    ("Help", &["help", "question_arrow", "whats_this"]),
    ("Busy", &["progress", "left_ptr_watch", "wait", "watch"]),
    ("Blocked", &["not-allowed", "crossed_circle", "forbidden", "circle"]),
    ("Move", &["move", "all-scroll", "fleur", "size_all"]),
    ("Resize", &["ew-resize", "sb_h_double_arrow", "h_double_arrow", "size_hor"]),
];

fn xdg_cache_home() -> PathBuf {
    env::var_os("XDG_CACHE_HOME")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home_dir().join(".cache"))
}

fn validate_theme_name(name: &str) -> Result<&str, String> {
    let trimmed = name.trim();
    if trimmed.is_empty()
        || trimmed == "."
        || trimmed == ".."
        || trimmed.contains('/')
        || trimmed.contains('\\')
        || trimmed.contains('\0')
        || trimmed.contains("..")
    {
        return Err(format!("invalid theme name: '{name}'"));
    }
    Ok(trimmed)
}

fn icon_roots() -> Vec<PathBuf> {
    let home = home_dir();
    vec![
        xdg_data_home().join("icons"),
        home.join(".icons"),
        PathBuf::from("/usr/share/icons"),
        PathBuf::from("/usr/local/share/icons"),
    ]
}

fn hex_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"#([0-9a-fA-F]{6}|[0-9a-fA-F]{3})\b").unwrap())
}

fn hex_to_rgb(raw: &str) -> Option<(f64, f64, f64)> {
    let h = raw.strip_prefix('#').unwrap_or(raw);
    let expanded = if h.len() == 3 {
        let b = h.as_bytes();
        format!(
            "{0}{0}{1}{1}{2}{2}",
            b[0] as char, b[1] as char, b[2] as char
        )
    } else if h.len() == 6 {
        h.to_string()
    } else {
        return None;
    };
    let r = u8::from_str_radix(&expanded[0..2], 16).ok()? as f64 / 255.0;
    let g = u8::from_str_radix(&expanded[2..4], 16).ok()? as f64 / 255.0;
    let b = u8::from_str_radix(&expanded[4..6], 16).ok()? as f64 / 255.0;
    Some((r, g, b))
}

fn rgb_to_hsv(r: f64, g: f64, b: f64) -> (f64, f64, f64) {
    let maxc = r.max(g).max(b);
    let minc = r.min(g).min(b);
    let v = maxc;
    if (maxc - minc).abs() < f64::EPSILON {
        return (0.0, 0.0, v);
    }
    let s = (maxc - minc) / maxc;
    let rc = (maxc - r) / (maxc - minc);
    let gc = (maxc - g) / (maxc - minc);
    let bc = (maxc - b) / (maxc - minc);
    let mut h = if (r - maxc).abs() < f64::EPSILON {
        bc - gc
    } else if (g - maxc).abs() < f64::EPSILON {
        2.0 + rc - bc
    } else {
        4.0 + gc - rc
    };
    h = (h / 6.0).rem_euclid(1.0);
    (h, s, v)
}

fn hsv_to_rgb(h: f64, s: f64, v: f64) -> (f64, f64, f64) {
    if s <= 0.0 {
        return (v, v, v);
    }
    let h_mod = h.rem_euclid(1.0) * 6.0;
    let i = h_mod.floor() as i32;
    let f = h_mod - i as f64;
    let p = v * (1.0 - s);
    let q = v * (1.0 - s * f);
    let t = v * (1.0 - s * (1.0 - f));
    match i % 6 {
        0 => (v, t, p),
        1 => (q, v, p),
        2 => (p, v, t),
        3 => (p, q, v),
        4 => (t, p, v),
        _ => (v, p, q),
    }
}

fn recolor_svg_text(txt: &str, delta_hue: f64) -> String {
    hex_re()
        .replace_all(txt, |caps: &regex::Captures| {
            let full = caps.get(0).map(|m| m.as_str()).unwrap_or("");
            let Some((r, g, b)) = hex_to_rgb(full) else {
                return full.to_string();
            };
            let (h, s, v) = rgb_to_hsv(r, g, b);
            if s < SAT_MIN || v < VAL_MIN {
                return full.to_string();
            }
            let (nr, ng, nb) = hsv_to_rgb((h + delta_hue).rem_euclid(1.0), s, v);
            format!(
                "#{:02x}{:02x}{:02x}",
                (nr * 255.0).round().clamp(0.0, 255.0) as u8,
                (ng * 255.0).round().clamp(0.0, 255.0) as u8,
                (nb * 255.0).round().clamp(0.0, 255.0) as u8,
            )
        })
        .into_owned()
}

fn find_theme(name: &str) -> Option<PathBuf> {
    for r in icon_roots() {
        let cand = r.join(name);
        if cand.join("index.theme").is_file() {
            return Some(cand);
        }
    }
    None
}

fn list_candidate_themes() -> Vec<String> {
    let mut seen = HashSet::new();
    let mut out = Vec::new();
    for r in icon_roots() {
        let Ok(rd) = fs::read_dir(&r) else { continue };
        let mut entries: Vec<_> = rd.filter_map(|e| e.ok()).collect();
        entries.sort_by_key(|e| e.file_name());
        for entry in entries {
            let name = entry.file_name().to_string_lossy().to_string();
            if name.starts_with('.') || seen.contains(&name) {
                continue;
            }
            let idx = entry.path().join("index.theme");
            if !idx.is_file() {
                continue;
            }
            let Ok(raw) = fs::read_to_string(&idx) else {
                continue;
            };
            if !raw.contains("Directories=") {
                continue;
            }
            seen.insert(name.clone());
            out.push(name);
        }
    }
    out
}

fn collect_svg_files(root: &Path, out: &mut Vec<PathBuf>) {
    let Ok(rd) = fs::read_dir(root) else { return };
    for entry in rd.filter_map(|e| e.ok()) {
        let path = entry.path();
        let Ok(meta) = fs::symlink_metadata(&path) else {
            continue;
        };
        if meta.file_type().is_symlink() {
            continue;
        }
        if meta.is_dir() {
            collect_svg_files(&path, out);
        } else if meta.is_file()
            && path.extension().and_then(|e| e.to_str()) == Some("svg")
        {
            out.push(path);
        }
    }
}

struct ThemeAnalysis {
    eligible: bool,
    reason: String,
    hue: Option<f64>,
}

fn analyze_theme(name: &str) -> ThemeAnalysis {
    let Some(src) = find_theme(name) else {
        return ThemeAnalysis {
            eligible: false,
            reason: "not found".into(),
            hue: None,
        };
    };
    let mut files = Vec::new();
    collect_svg_files(&src, &mut files);
    if files.is_empty() {
        return ThemeAnalysis {
            eligible: false,
            reason: "no SVG icons".into(),
            hue: None,
        };
    }
    let step = (files.len() / 500).max(1);
    let mut bins = [0.0f64; 36];
    let re = hex_re();
    for path in files.iter().step_by(step) {
        let Ok(txt) = fs::read_to_string(path) else {
            continue;
        };
        for m in re.find_iter(&txt) {
            if let Some((r, g, b)) = hex_to_rgb(m.as_str()) {
                let (h, s, v) = rgb_to_hsv(r, g, b);
                if s >= SAT_MIN && v >= VAL_MIN {
                    let idx = ((h * 36.0) as usize) % 36;
                    bins[idx] += s * v;
                }
            }
        }
    }
    let total: f64 = bins.iter().sum();
    if total < 5.0 {
        return ThemeAnalysis {
            eligible: false,
            reason: "monochrome (nothing to recolor)".into(),
            hue: None,
        };
    }
    let mut best = 0.0f64;
    let mut best_i = 0usize;
    for i in 0..36 {
        let mut w = 0.0;
        for k in -3i32..=3 {
            let idx = (i as i32 + k).rem_euclid(36) as usize;
            w += bins[idx];
        }
        if w > best {
            best = w;
            best_i = i;
        }
    }
    let share = best / total;
    if share < SINGLE_SHARE {
        return ThemeAnalysis {
            eligible: false,
            reason: format!("multi-colour ({}% in main hue)", (share * 100.0) as i32),
            hue: None,
        };
    }
    let mut sx = 0.0;
    let mut sy = 0.0;
    for k in -3i32..=3 {
        let idx = (best_i as i32 + k).rem_euclid(36) as usize;
        let angle = (idx as f64 + 0.5) / 36.0 * std::f64::consts::TAU;
        sx += bins[idx] * angle.cos();
        sy += bins[idx] * angle.sin();
    }
    let hue = (sy.atan2(sx) / std::f64::consts::TAU).rem_euclid(1.0);
    ThemeAnalysis {
        eligible: true,
        reason: "single accent".into(),
        hue: Some(hue),
    }
}

fn read_current_accent() -> Result<String, String> {
    let colors_path = xdg_config_home().join("quickshell/theme/colors.json");
    let raw = fs::read_to_string(&colors_path)
        .map_err(|_| format!("no accent in {}", colors_path.display()))?;
    let val: Value = serde_json::from_str(&raw)
        .map_err(|_| format!("no accent in {}", colors_path.display()))?;
    let acc = val
        .get("accent")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .trim();
    if acc.len() == 7 && acc.starts_with('#') && acc[1..].bytes().all(|b| b.is_ascii_hexdigit()) {
        Ok(acc.to_lowercase())
    } else {
        Err(format!("no accent in {}", colors_path.display()))
    }
}

fn enabled_dynamic_path() -> PathBuf {
    xdg_config_home().join("hyprdeck/dynamic-icon-themes")
}

fn dynamic_cache_dir() -> PathBuf {
    xdg_cache_home().join("icons-dynamic")
}

fn read_enabled_dynamic() -> Vec<String> {
    fs::read_to_string(enabled_dynamic_path())
        .map(|raw| {
            raw.lines()
                .map(|l| l.trim().to_string())
                .filter(|l| !l.is_empty())
                .collect()
        })
        .unwrap_or_default()
}

fn save_enabled_dynamic(list: &[String]) {
    let mut uniq: Vec<String> = list
        .iter()
        .cloned()
        .collect::<HashSet<_>>()
        .into_iter()
        .collect();
    uniq.sort();
    let content = if uniq.is_empty() {
        String::new()
    } else {
        format!("{}\n", uniq.join("\n"))
    };
    let _ = atomic_write_bytes(&enabled_dynamic_path(), content.as_bytes());
}

fn copy_tree_with_symlinks(src: &Path, dst: &Path) -> std::io::Result<()> {
    fs::create_dir_all(dst)?;
    for entry in fs::read_dir(src)? {
        let entry = entry?;
        let sp = entry.path();
        let dp = dst.join(entry.file_name());
        let meta = fs::symlink_metadata(&sp)?;
        if meta.file_type().is_symlink() {
            let target = fs::read_link(&sp)?;
            let _ = fs::remove_file(&dp);
            std::os::unix::fs::symlink(target, &dp)?;
        } else if meta.is_dir() {
            copy_tree_with_symlinks(&sp, &dp)?;
        } else if meta.is_file() {
            fs::copy(&sp, &dp)?;
        }
    }
    Ok(())
}

fn build_dynamic_theme(name: &str, accent: &str, force: bool) -> bool {
    let info = analyze_theme(name);
    if !info.eligible {
        eprintln!("skip {name}: {}", info.reason);
        return false;
    }
    let Some(base_hue) = info.hue else {
        return false;
    };
    let cache = dynamic_cache_dir();
    let _ = fs::create_dir_all(&cache);
    let stamp = cache.join(format!("{name}.accent"));
    let dest = xdg_data_home().join("icons").join(format!("{name}-Dynamic"));
    if !force && dest.is_dir() {
        if let Ok(prev) = fs::read_to_string(&stamp) {
            if prev.trim() == accent {
                return true;
            }
        }
    }
    let Some(src) = find_theme(name) else {
        return false;
    };
    let Some((ar, ag, ab)) = hex_to_rgb(accent) else {
        return false;
    };
    let (ah, _, _) = rgb_to_hsv(ar, ag, ab);
    let delta = (ah - base_hue).rem_euclid(1.0);

    if !dest.is_dir() {
        if let Err(e) = copy_tree_with_symlinks(&src, &dest) {
            eprintln!("copy failed for {name}: {e}");
            return false;
        }
        let idx_path = dest.join("index.theme");
        if let Ok(raw) = fs::read_to_string(&idx_path) {
            let mut replaced_name = false;
            let mut replaced_inherits = false;
            let mut lines: Vec<String> = Vec::new();
            for line in raw.lines() {
                if !replaced_name && line.starts_with("Name=") {
                    lines.push(format!("Name={name}-Dynamic"));
                    replaced_name = true;
                } else if !replaced_inherits && line.starts_with("Inherits=") {
                    let rest = line.strip_prefix("Inherits=").unwrap_or("");
                    lines.push(format!("Inherits={name},{rest}"));
                    replaced_inherits = true;
                } else {
                    lines.push(line.to_string());
                }
            }
            if !replaced_inherits {
                if let Some(pos) = lines.iter().position(|l| l.starts_with("Name=")) {
                    lines.insert(pos + 1, format!("Inherits={name}"));
                }
            }
            let _ = atomic_write_bytes(&idx_path, format!("{}\n", lines.join("\n")).as_bytes());
        }
    }

    let mut svgs = Vec::new();
    collect_svg_files(&src, &mut svgs);
    for sp in svgs {
        let Ok(rel) = sp.strip_prefix(&src) else {
            continue;
        };
        let dp = dest.join(rel);
        let Ok(txt) = fs::read_to_string(&sp) else {
            continue;
        };
        let new_txt = recolor_svg_text(&txt, delta);
        let needs_write = match fs::symlink_metadata(&dp) {
            Ok(m) if m.file_type().is_symlink() => {
                let _ = fs::remove_file(&dp);
                true
            }
            Ok(_) => fs::read_to_string(&dp).map(|old| old != new_txt).unwrap_or(true),
            Err(_) => true,
        };
        if needs_write {
            let _ = atomic_write_bytes(&dp, new_txt.as_bytes());
        }
    }

    let dest_s = dest.to_string_lossy().to_string();
    let _ = run_cmd_timeout(
        "gtk-update-icon-cache",
        &["-f", "-t", &dest_s],
        &[],
        Duration::from_secs(10),
    );
    let _ = atomic_write_bytes(&stamp, accent.as_bytes());
    println!("{name}-Dynamic: accent {accent}");
    true
}

pub fn cmd_dynamic_icons(args: &[String]) -> i32 {
    let sub = args.first().map(|s| s.as_str()).unwrap_or("");
    match sub {
        "list" => {
            let as_json = args.iter().any(|a| a == "--json");
            let en: HashSet<String> = read_enabled_dynamic().into_iter().collect();
            let mut rows = Vec::new();
            for n in list_candidate_themes() {
                if n.ends_with("-Dynamic") || SKIP_PREFIXES.iter().any(|p| n.starts_with(p)) {
                    continue;
                }
                let a = analyze_theme(&n);
                rows.push(json!({
                    "name": n,
                    "eligible": a.eligible,
                    "reason": a.reason,
                    "enabled": en.contains(&n),
                }));
            }
            if as_json {
                println!("{}", Value::Array(rows));
            } else {
                for r in rows {
                    let name = r["name"].as_str().unwrap_or("");
                    let st = if r["enabled"].as_bool().unwrap_or(false) {
                        "ON"
                    } else if r["eligible"].as_bool().unwrap_or(false) {
                        "eligible"
                    } else {
                        "-"
                    };
                    println!("{name:<24} {st:<8} {}", r["reason"].as_str().unwrap_or(""));
                }
            }
            0
        }
        "add" => {
            let Some(raw_name) = args.get(1) else {
                eprintln!("Usage: themes dynamic-icons add <theme>");
                return 2;
            };
            let raw_clean = raw_name.strip_suffix("-Dynamic").unwrap_or(raw_name);
            let name = match validate_theme_name(raw_clean) {
                Ok(n) => n,
                Err(e) => {
                    eprintln!("{e}");
                    return 2;
                }
            };
            let accent = match read_current_accent() {
                Ok(a) => a,
                Err(e) => {
                    eprintln!("{e}");
                    return 1;
                }
            };
            if !build_dynamic_theme(name, &accent, true) {
                return 1;
            }
            let mut en = read_enabled_dynamic();
            en.push(name.to_string());
            save_enabled_dynamic(&en);
            0
        }
        "remove" => {
            let Some(raw_name) = args.get(1) else {
                eprintln!("Usage: themes dynamic-icons remove <theme>");
                return 2;
            };
            let raw_clean = raw_name.strip_suffix("-Dynamic").unwrap_or(raw_name);
            let name = match validate_theme_name(raw_clean) {
                Ok(n) => n,
                Err(e) => {
                    eprintln!("{e}");
                    return 2;
                }
            };
            let en: Vec<String> = read_enabled_dynamic()
                .into_iter()
                .filter(|x| x != name)
                .collect();
            save_enabled_dynamic(&en);
            let _ = fs::remove_dir_all(xdg_data_home().join("icons").join(format!("{name}-Dynamic")));
            let _ = fs::remove_file(dynamic_cache_dir().join(format!("{name}.accent")));
            0
        }
        "sync" => {
            let force = args.iter().any(|a| a == "--force");
            let accent = match read_current_accent() {
                Ok(a) => a,
                Err(e) => {
                    eprintln!("{e}");
                    return 1;
                }
            };
            for n in read_enabled_dynamic() {
                if validate_theme_name(&n).is_ok() {
                    build_dynamic_theme(&n, &accent, force);
                }
            }
            0
        }
        _ => {
            eprintln!("Usage: themes dynamic-icons <list [--json]|add <theme>|remove <theme>|sync [--force]>");
            2
        }
    }
}

// ============================================================================
// Icon & Cursor Theme Previews
// ============================================================================

fn theme_dirs(theme: &str) -> Vec<PathBuf> {
    let Ok(clean) = validate_theme_name(theme) else {
        return Vec::new();
    };
    icon_roots()
        .into_iter()
        .map(|r| r.join(clean))
        .filter(|p| p.is_dir())
        .collect()
}

fn read_inherits(path: &Path) -> Vec<String> {
    let Ok(raw) = fs::read_to_string(path) else {
        return Vec::new();
    };
    let mut in_section = false;
    for line in raw.lines() {
        let t = line.trim();
        if t.starts_with('[') && t.ends_with(']') {
            in_section = t == "[Icon Theme]";
            continue;
        }
        if in_section {
            if let Some(rest) = t.strip_prefix("Inherits=") {
                return rest
                    .split(',')
                    .map(|s| s.trim().to_string())
                    .filter(|s| !s.is_empty())
                    .collect();
            }
        }
    }
    Vec::new()
}

fn theme_chain(theme: &str, seen: &mut Vec<String>) {
    if seen.iter().any(|s| s == theme) {
        return;
    }
    seen.push(theme.to_string());
    for d in theme_dirs(theme) {
        for fname in ["index.theme", "cursor.theme"] {
            let p = d.join(fname);
            if p.is_file() {
                for parent in read_inherits(&p) {
                    theme_chain(&parent, seen);
                }
            }
        }
    }
}

fn size_sort_key(s: &str) -> i32 {
    if s == "scalable" {
        return 1;
    }
    let digits: String = s.chars().take_while(|c| c.is_ascii_digit()).collect();
    let n = digits.parse::<i32>().unwrap_or(9999);
    (n - 48).abs() + 2
}

fn find_sample_icon(chain: &[String], name: &str) -> Option<String> {
    let mut search_chain: Vec<&str> = chain.iter().map(|s| s.as_str()).collect();
    search_chain.push("hicolor");
    for t in search_chain {
        for d in theme_dirs(t) {
            let Ok(rd_a) = fs::read_dir(&d) else { continue };
            let mut subs_a: Vec<String> = rd_a
                .filter_map(|e| e.ok())
                .filter(|e| e.path().is_dir())
                .map(|e| e.file_name().to_string_lossy().to_string())
                .collect();
            subs_a.sort_by_key(|s| (size_sort_key(s), s.clone()));
            for a in subs_a {
                if a.contains("symbolic") {
                    continue;
                }
                let ad = d.join(&a);
                let Ok(rd_b) = fs::read_dir(&ad) else { continue };
                let mut subs_b: Vec<String> = rd_b
                    .filter_map(|e| e.ok())
                    .map(|e| e.file_name().to_string_lossy().to_string())
                    .collect();
                subs_b.sort_by_key(|s| (size_sort_key(s), s.clone()));
                for b in subs_b {
                    if b.contains("symbolic") {
                        continue;
                    }
                    for ext in ["svg", "png"] {
                        let cand = ad.join(&b).join(format!("{name}.{ext}"));
                        if cand.exists() {
                            let resolved = fs::canonicalize(&cand).unwrap_or(cand);
                            return Some(resolved.to_string_lossy().to_string());
                        }
                    }
                }
            }
        }
    }
    None
}

fn find_cursor_file(chain: &[String], names: &[&str]) -> Option<PathBuf> {
    for t in chain {
        for d in theme_dirs(t) {
            for n in names {
                let p = d.join("cursors").join(n);
                if p.exists() {
                    return Some(fs::canonicalize(&p).unwrap_or(p));
                }
            }
        }
    }
    None
}

fn read_u32_le(data: &[u8], off: usize) -> Option<u32> {
    let slice = data.get(off..off + 4)?;
    Some(u32::from_le_bytes([slice[0], slice[1], slice[2], slice[3]]))
}

fn read_xcursor(path: &Path, want: u32) -> Option<(u32, u32, Vec<u32>)> {
    let data = fs::read(path).ok()?;
    if data.len() < 16 || &data[0..4] != b"Xcur" {
        return None;
    }
    let ntoc = read_u32_le(&data, 12)? as usize;
    let mut best: Option<(u32, usize)> = None;
    for i in 0..ntoc {
        let base = 16 + i * 12;
        let typ = read_u32_le(&data, base)?;
        if typ != 0xFFFD_0002 {
            continue;
        }
        let sub = read_u32_le(&data, base + 4)?;
        let pos = read_u32_le(&data, base + 8)? as usize;
        let score = sub.abs_diff(want);
        if best.map(|(bs, _)| score < bs).unwrap_or(true) {
            best = Some((score, pos));
        }
    }
    let (_, pos) = best?;
    let w = read_u32_le(&data, pos + 16)?;
    let h = read_u32_le(&data, pos + 20)?;
    if w == 0 || h == 0 || w > 512 || h > 512 {
        return None;
    }
    let count = (w as usize).checked_mul(h as usize)?;
    let px_start = pos + 36;
    if px_start + count * 4 > data.len() {
        return None;
    }
    let mut px = Vec::with_capacity(count);
    for i in 0..count {
        px.push(read_u32_le(&data, px_start + i * 4)?);
    }
    Some((w, h, px))
}

fn crc32(bytes: &[u8]) -> u32 {
    let mut crc: u32 = 0xFFFF_FFFF;
    for &b in bytes {
        crc ^= b as u32;
        for _ in 0..8 {
            if (crc & 1) != 0 {
                crc = (crc >> 1) ^ 0xEDB8_8320;
            } else {
                crc >>= 1;
            }
        }
    }
    !crc
}

fn adler32(bytes: &[u8]) -> u32 {
    const MOD: u32 = 65521;
    let mut s1: u32 = 1;
    let mut s2: u32 = 0;
    for &b in bytes {
        s1 = (s1 + b as u32) % MOD;
        s2 = (s2 + s1) % MOD;
    }
    (s2 << 16) | s1
}

/// Encodes raw bytes as a standards-compliant uncompressed zlib stream (RFC 1950 + stored DEFLATE blocks).
fn zlib_store(raw: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(raw.len() + 64);
    out.push(0x78);
    out.push(0x01);
    let mut offset = 0usize;
    while offset < raw.len() || offset == 0 {
        let end = (offset + 65535).min(raw.len());
        let is_final = end == raw.len();
        let block = &raw[offset..end];
        let len = block.len() as u16;
        let nlen = !len;
        out.push(if is_final { 1 } else { 0 });
        out.extend_from_slice(&len.to_le_bytes());
        out.extend_from_slice(&nlen.to_le_bytes());
        out.extend_from_slice(block);
        offset = end;
        if is_final {
            break;
        }
    }
    out.extend_from_slice(&adler32(raw).to_be_bytes());
    out
}

fn png_chunk(chunk_type: &[u8; 4], data: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(12 + data.len());
    out.extend_from_slice(&(data.len() as u32).to_be_bytes());
    out.extend_from_slice(chunk_type);
    out.extend_from_slice(data);
    let c = crc32(&out[4..]);
    out.extend_from_slice(&c.to_be_bytes());
    out
}

fn encode_rgba_png(w: u32, h: u32, px: &[u32]) -> Vec<u8> {
    let mut raw = Vec::with_capacity((w as usize * 4 + 1) * h as usize);
    for y in 0..h as usize {
        raw.push(0);
        for x in 0..w as usize {
            let v = px[y * w as usize + x];
            let a = (v >> 24) & 0xff;
            let mut r = (v >> 16) & 0xff;
            let mut g = (v >> 8) & 0xff;
            let mut b = v & 0xff;
            if a > 0 && a < 255 {
                r = (r * 255 / a).min(255);
                g = (g * 255 / a).min(255);
                b = (b * 255 / a).min(255);
            }
            raw.extend_from_slice(&[r as u8, g as u8, b as u8, a as u8]);
        }
    }

    let mut ihdr = Vec::with_capacity(13);
    ihdr.extend_from_slice(&w.to_be_bytes());
    ihdr.extend_from_slice(&h.to_be_bytes());
    ihdr.extend_from_slice(&[8, 6, 0, 0, 0]);

    let mut png = Vec::new();
    png.extend_from_slice(b"\x89PNG\r\n\x1a\n");
    png.extend_from_slice(&png_chunk(b"IHDR", &ihdr));
    png.extend_from_slice(&png_chunk(b"IDAT", &zlib_store(&raw)));
    png.extend_from_slice(&png_chunk(b"IEND", &[]));
    png
}

pub fn cmd_theme_preview(args: &[String]) -> i32 {
    let Some(kind) = args.first().map(|s| s.as_str()) else {
        println!("[]");
        return 0;
    };
    let Some(raw_theme) = args.get(1).map(|s| s.as_str()).filter(|s| !s.is_empty()) else {
        println!("[]");
        return 0;
    };
    let Ok(theme) = validate_theme_name(raw_theme) else {
        println!("[]");
        return 0;
    };

    let mut ch = Vec::new();
    theme_chain(theme, &mut ch);

    match kind {
        "icons" => {
            let mut out = Vec::new();
            for n in SAMPLE_ICONS {
                if let Some(p) = find_sample_icon(&ch, n) {
                    out.push(json!({"name": n, "path": p}));
                }
            }
            println!("{}", Value::Array(out));
            0
        }
        "cursor" => {
            let size: u32 = args
                .get(2)
                .and_then(|s| s.parse().ok())
                .unwrap_or(24)
                .clamp(8, 128);
            let cache = xdg_cache_home()
                .join("hyprdeck/cursor-preview")
                .join(theme)
                .join(size.to_string());
            let _ = fs::create_dir_all(&cache);
            let mut out = Vec::new();
            for (label, names) in SAMPLE_CURSORS {
                let Some(src) = find_cursor_file(&ch, names) else {
                    continue;
                };
                let Some((w, h, px)) = read_xcursor(&src, size) else {
                    continue;
                };
                let dst = cache.join(format!("{}.png", label.to_lowercase()));
                let png = encode_rgba_png(w, h, &px);
                if atomic_write_bytes(&dst, &png).is_ok() {
                    out.push(json!({"name": label, "path": dst.to_string_lossy()}));
                }
            }
            println!("{}", Value::Array(out));
            0
        }
        _ => {
            println!("[]");
            0
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn recolors_saturated_svg_hex_and_preserves_neutral_grays() {
        // Pure red (#ff0000, hue=0) shifted +1/3 -> pure green (#00ff00)
        // Neutral gray (#808080, sat=0) stays untouched
        let svg = r##"<svg><path fill="#ff0000" stroke="#808080"/></svg>"##;
        let out = recolor_svg_text(svg, 1.0 / 3.0);
        assert!(out.contains("#00ff00"), "got: {out}");
        assert!(out.contains("#808080"), "got: {out}");
    }

    #[test]
    fn encodes_valid_png_with_magic_ihdr_and_iend() {
        let px = vec![0xFFFF_0000u32, 0xFF00_FF00u32, 0xFF00_00FFu32, 0x80FF_FFFFu32];
        let png = encode_rgba_png(2, 2, &px);
        assert_eq!(&png[0..8], b"\x89PNG\r\n\x1a\n");
        assert_eq!(&png[12..16], b"IHDR");
        assert_eq!(u32::from_be_bytes([png[16], png[17], png[18], png[19]]), 2);
        assert_eq!(u32::from_be_bytes([png[20], png[21], png[22], png[23]]), 2);
        assert_eq!(&png[png.len() - 8..png.len() - 4], b"IEND");
    }

    #[test]
    fn sorts_icon_sizes_preferring_scalable_and_48px() {
        assert!(size_sort_key("scalable") < size_sort_key("48x48"));
        assert!(size_sort_key("48x48") < size_sort_key("16x16"));
        assert!(size_sort_key("48x48") < size_sort_key("256x256"));
    }

    #[test]
    fn rejects_path_traversal_theme_names() {
        assert!(validate_theme_name("Papirus-Dark").is_ok());
        assert!(validate_theme_name("Breeze_Snow").is_ok());
        assert!(validate_theme_name("").is_err());
        assert!(validate_theme_name(".").is_err());
        assert!(validate_theme_name("..").is_err());
        assert!(validate_theme_name("../foo").is_err());
        assert!(validate_theme_name("a/b").is_err());
        assert!(validate_theme_name("foo..bar").is_err());
    }
}
