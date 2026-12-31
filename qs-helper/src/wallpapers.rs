use crate::util::{atomic_write_bytes, expand_tilde, hex_lower, home_dir, wait_child_with_timeout};
use md5::{Digest, Md5};
use serde::Serialize;
use serde_json::{json, Map, Value};
use std::collections::HashSet;
use std::fs;
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::time::Duration;

const EXTENSIONS: &[&str] = &["jpg", "jpeg", "png", "webp"];
const DEFAULT_ACCENT: &str = "#c4bca6";
const PALETTE_SIZE: usize = 6;

#[derive(Debug, Serialize)]
pub struct WallpaperEntry {
    pub name: String,
    pub title: String,
    pub path: String,
    pub thumb: String,
    pub accent: String,
    pub palette: Vec<String>,
}

fn configured_dirs() -> Vec<PathBuf> {
    let cfg_file = home_dir().join(".config/hyprdeck/wallpaper-dir");
    if cfg_file.is_file() {
        if let Ok(raw) = fs::read_to_string(&cfg_file) {
            if let Some(first_line) = raw.lines().next() {
                let trimmed = first_line.trim();
                if !trimmed.is_empty() {
                    return vec![expand_tilde(trimmed)];
                }
            }
        }
    }
    vec![
        home_dir().join("Pictures/Wallpapers"),
        home_dir().join("Pictures"),
    ]
}

fn generate_thumb(full_path: &Path, thumb_path: &Path) {
    let pid = std::process::id();
    let tid = format!("{:?}", std::thread::current().id());
    let tmp_thumb = thumb_path.with_file_name(format!(
        "{}.tmp.{pid}.{}.jpg",
        thumb_path.file_name().and_then(|n| n.to_str()).unwrap_or("thumb"),
        tid.replace(|c: char| !c.is_ascii_alphanumeric(), "")
    ));

    let Ok(mut child) = Command::new("ffmpeg")
        .args([
            "-loglevel",
            "error",
            "-y",
            "-i",
            &full_path.to_string_lossy(),
            "-frames:v",
            "1",
            "-vf",
            "scale=750:470:force_original_aspect_ratio=increase,crop=750:470",
            "-q:v",
            "2",
            &tmp_thumb.to_string_lossy(),
        ])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
    else {
        return;
    };

    let _ = wait_child_with_timeout(&mut child, Duration::from_secs(10));
    if let Ok(meta) = fs::metadata(&tmp_thumb) {
        if meta.len() > 0 {
            let _ = fs::rename(&tmp_thumb, thumb_path);
        }
    }
    let _ = fs::remove_file(&tmp_thumb);
}

fn extract_accent(thumb_or_orig: &Path, accent_path: &Path) -> String {
    if accent_path.is_file() {
        if let Ok(raw) = fs::read_to_string(accent_path) {
            let trimmed = raw.trim();
            if !trimmed.is_empty() {
                return trimmed.to_string();
            }
        }
    }

    let Ok(mut child) = Command::new("matugen")
        .args([
            "image",
            &thumb_or_orig.to_string_lossy(),
            "--dry-run",
            "-j",
            "hex",
            "--mode",
            "dark",
            "--type",
            "scheme-content",
            "--source-color-index",
            "0",
        ])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
    else {
        return DEFAULT_ACCENT.to_string();
    };

    let Some(status) = wait_child_with_timeout(&mut child, Duration::from_millis(1500)).ok().flatten() else {
        return DEFAULT_ACCENT.to_string();
    };
    if !status.success() {
        return DEFAULT_ACCENT.to_string();
    }

    let Some(out) = child.stdout.take() else {
        return DEFAULT_ACCENT.to_string();
    };
    if let Ok(val) = serde_json::from_reader::<_, Value>(out) {
        if let Some(color) = val
            .pointer("/colors/primary/dark/color")
            .and_then(|v| v.as_str())
        {
            let _ = atomic_write_bytes(accent_path, color.as_bytes());
            return color.to_string();
        }
    }

    DEFAULT_ACCENT.to_string()
}

fn parse_hex_rgb(hex: &str) -> Option<(u8, u8, u8)> {
    let s = hex.trim().strip_prefix('#').unwrap_or(hex.trim());
    if s.len() != 6 || !s.bytes().all(|b| b.is_ascii_hexdigit()) {
        return None;
    }
    let r = u8::from_str_radix(&s[0..2], 16).ok()?;
    let g = u8::from_str_radix(&s[2..4], 16).ok()?;
    let b = u8::from_str_radix(&s[4..6], 16).ok()?;
    Some((r, g, b))
}

fn rgb_to_hsl(r: u8, g: u8, b: u8) -> (f32, f32, f32) {
    let rf = r as f32 / 255.0;
    let gf = g as f32 / 255.0;
    let bf = b as f32 / 255.0;
    let max = rf.max(gf).max(bf);
    let min = rf.min(gf).min(bf);
    let l = (max + min) * 0.5;
    let d = max - min;
    if d <= 1e-6 {
        return (0.0, 0.0, l);
    }
    let s = if l > 0.5 {
        d / (2.0 - max - min)
    } else {
        d / (max + min)
    };
    let mut h = if (max - rf).abs() <= 1e-6 {
        (gf - bf) / d + if gf < bf { 6.0 } else { 0.0 }
    } else if (max - gf).abs() <= 1e-6 {
        (bf - rf) / d + 2.0
    } else {
        (rf - gf) / d + 4.0
    };
    h /= 6.0;
    (h, s, l)
}

fn color_distance_sq(a: (u8, u8, u8), b: (u8, u8, u8)) -> i32 {
    let dr = a.0 as i32 - b.0 as i32;
    let dg = a.1 as i32 - b.1 as i32;
    let db = a.2 as i32 - b.2 as i32;
    dr * dr + dg * dg + db * db
}

fn select_palette_colors(raw_hexes: &[String], fallback_accent: &str) -> Vec<String> {
    type ScoredColor = (f32, f32, (u8, u8, u8), String);
    let mut scored: Vec<ScoredColor> = Vec::new();
    let mut seen_rgb: HashSet<(u8, u8, u8)> = HashSet::new();

    for raw in raw_hexes {
        let Some(rgb) = parse_hex_rgb(raw) else { continue };
        if !seen_rgb.insert(rgb) {
            continue;
        }
        let (h, s, l) = rgb_to_hsl(rgb.0, rgb.1, rgb.2);
        let mut score = s * 1.45 + (1.0 - (l - 0.58).abs() * 1.45);
        if l < 0.14 || l > 0.92 {
            score -= 1.2;
        } else if l < 0.22 || l > 0.86 {
            score -= 0.45;
        }
        let norm = format!("#{:02x}{:02x}{:02x}", rgb.0, rgb.1, rgb.2);
        scored.push((score, h, rgb, norm));
    }

    scored.sort_by(|a, b| b.0.partial_cmp(&a.0).unwrap_or(std::cmp::Ordering::Equal));

    let mut picked: Vec<(f32, (u8, u8, u8), String)> = Vec::new();
    for &min_dist_sq in &[44 * 44, 24 * 24, 0] {
        for (_, h, rgb, norm) in &scored {
            if picked.len() >= PALETTE_SIZE {
                break;
            }
            if picked.iter().any(|(_, prgb, _)| prgb == rgb) {
                continue;
            }
            if min_dist_sq > 0
                && picked
                    .iter()
                    .any(|(_, prgb, _)| color_distance_sq(*prgb, *rgb) < min_dist_sq)
            {
                continue;
            }
            picked.push((*h, *rgb, norm.clone()));
        }
        if picked.len() >= PALETTE_SIZE {
            break;
        }
    }

    if picked.is_empty() {
        let fallback = parse_hex_rgb(fallback_accent)
            .map(|(r, g, b)| format!("#{:02x}{:02x}{:02x}", r, g, b))
            .unwrap_or_else(|| DEFAULT_ACCENT.to_string());
        return vec![fallback];
    }

    // Order swatches smoothly by hue so the slanted top bar reads like a cohesive palette
    picked.sort_by(|a, b| a.0.partial_cmp(&b.0).unwrap_or(std::cmp::Ordering::Equal));
    picked.into_iter().map(|(_, _, hex)| hex).collect()
}

fn extract_palette(thumb_or_orig: &Path, palette_path: &Path, fallback_accent: &str) -> Vec<String> {
    if palette_path.is_file() {
        if let Ok(raw) = fs::read_to_string(palette_path) {
            if let Ok(parsed) = serde_json::from_str::<Vec<String>>(&raw) {
                if !parsed.is_empty() {
                    return parsed;
                }
            }
        }
    }

    let Ok(mut child) = Command::new("magick")
        .args([
            &thumb_or_orig.to_string_lossy(),
            "-resize",
            "64x64!",
            "+dither",
            "-colors",
            "16",
            "-unique-colors",
            "txt:-",
        ])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
    else {
        return vec![fallback_accent.to_string()];
    };

    let Some(status) = wait_child_with_timeout(&mut child, Duration::from_millis(2000))
        .ok()
        .flatten()
    else {
        return vec![fallback_accent.to_string()];
    };
    if !status.success() {
        return vec![fallback_accent.to_string()];
    }

    let Some(mut out) = child.stdout.take() else {
        return vec![fallback_accent.to_string()];
    };
    let mut text = String::new();
    let _ = std::io::Read::read_to_string(&mut out, &mut text);

    let mut raw_hexes = Vec::new();
    for line in text.lines() {
        if line.starts_with('#') {
            continue;
        }
        for tok in line.split_whitespace() {
            if tok.starts_with('#') && tok.len() >= 7 {
                raw_hexes.push(tok[..7].to_string());
                break;
            }
        }
    }

    let palette = select_palette_colors(&raw_hexes, fallback_accent);
    if let Ok(bytes) = serde_json::to_vec(&palette) {
        let _ = atomic_write_bytes(palette_path, &bytes);
    }
    palette
}

fn overrides_path() -> PathBuf {
    home_dir().join(".config/quickshell/wallpaper-carousel/accent-overrides.json")
}

fn write_accent_override(cfg_path: &Path, wall_path: &str, hex_opt: Option<&str>) -> Result<Option<String>, String> {
    let mut map: Map<String, Value> = if cfg_path.is_file() {
        fs::read_to_string(cfg_path)
            .ok()
            .and_then(|s| serde_json::from_str::<Value>(&s).ok())
            .and_then(|v| v.as_object().cloned())
            .unwrap_or_default()
    } else {
        Map::new()
    };

    let key = wall_path.trim();
    if key.is_empty() {
        return Err("Empty wallpaper path".to_string());
    }

    let saved = match hex_opt {
        Some(raw_hex) => {
            let Some((r, g, b)) = parse_hex_rgb(raw_hex) else {
                return Err(format!("Invalid hex color: {raw_hex}"));
            };
            let norm = format!("#{:02x}{:02x}{:02x}", r, g, b);
            map.insert(key.to_string(), Value::String(norm.clone()));
            Some(norm)
        }
        None => {
            map.remove(key);
            None
        }
    };

    let body = serde_json::to_string_pretty(&Value::Object(map)).map_err(|e| e.to_string())?;
    atomic_write_bytes(cfg_path, format!("{body}\n").as_bytes()).map_err(|e| e.to_string())?;
    Ok(saved)
}

fn lookup_accent_override(cfg_path: &Path, img_path: &str) -> Option<String> {
    if !cfg_path.is_file() {
        return None;
    }
    let raw = fs::read_to_string(cfg_path).ok()?;
    let val: Value = serde_json::from_str(&raw).ok()?;
    let map = val.as_object()?;

    let mut candidates = vec![img_path.to_string()];
    if let Ok(canon) = fs::canonicalize(img_path) {
        let canon_str = canon.to_string_lossy().to_string();
        if canon_str != img_path {
            candidates.push(canon_str);
        }
    }

    for key in candidates {
        if let Some(hex) = map.get(&key).and_then(|v| v.as_str()) {
            if let Some((r, g, b)) = parse_hex_rgb(hex) {
                return Some(format!("#{:02x}{:02x}{:02x}", r, g, b));
            }
        }
    }
    None
}

fn relative_luminance(hex: &str) -> Option<f64> {
    let (r, g, b) = parse_hex_rgb(hex)?;
    let lin = |c: u8| -> f64 {
        let v = c as f64 / 255.0;
        if v <= 0.03928 {
            v / 12.92
        } else {
            ((v + 0.055) / 1.055).powf(2.4)
        }
    };
    Some(0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b))
}

fn check_palette_ok(colors_json: &Path) -> bool {
    let Ok(raw) = fs::read_to_string(colors_json) else {
        return false;
    };
    let Ok(val) = serde_json::from_str::<Value>(&raw) else {
        return false;
    };
    let Some(bg) = val.get("bg").and_then(|v| v.as_str()) else { return false };
    let Some(fg) = val.get("fg").and_then(|v| v.as_str()) else { return false };
    let Some(accent) = val.get("accent").and_then(|v| v.as_str()) else { return false };

    let (Some(l_bg), Some(l_fg), Some(l_acc)) = (
        relative_luminance(bg),
        relative_luminance(fg),
        relative_luminance(accent),
    ) else {
        return false;
    };

    let ratio = |a: f64, b: f64| (a.max(b) + 0.05) / (a.min(b) + 0.05);
    l_bg < 0.05 && ratio(l_fg, l_bg) >= 7.0 && ratio(l_acc, l_bg) >= 4.5
}

fn process_wallpaper(entry: &str, full_path: &Path, thumb_dir: &Path) -> WallpaperEntry {
    let full_str = full_path.to_string_lossy().to_string();
    let mut chosen_thumb = full_str.clone();
    let mut accent = DEFAULT_ACCENT.to_string();
    let mut palette = vec![DEFAULT_ACCENT.to_string()];

    if let Ok(st) = fs::metadata(full_path) {
        let mtime_ns = (st.mtime() as i128) * 1_000_000_000 + (st.mtime_nsec() as i128);
        let key_input = format!("{full_str}:{mtime_ns}:{}", st.size());
        let key = hex_lower(&Md5::digest(key_input.as_bytes()));

        let thumb_path = thumb_dir.join(format!("{key}_v2.jpg"));
        let accent_path = thumb_dir.join(format!("{key}.accent"));
        let palette_path = thumb_dir.join(format!("{key}.palette_v1"));

        if !thumb_path.is_file() {
            generate_thumb(full_path, &thumb_path);
        }
        let thumb_or_orig = if thumb_path.is_file() {
            chosen_thumb = thumb_path.to_string_lossy().to_string();
            thumb_path
        } else {
            full_path.to_path_buf()
        };
        accent = extract_accent(&thumb_or_orig, &accent_path);
        palette = extract_palette(&thumb_or_orig, &palette_path, &accent);
    }

    let stem = Path::new(entry)
        .file_stem()
        .and_then(|s| s.to_str())
        .unwrap_or(entry);
    let title = stem.replace(['-', '_'], " ");

    WallpaperEntry {
        name: entry.to_string(),
        title,
        path: full_str,
        thumb: chosen_thumb,
        accent,
        palette,
    }
}

pub fn set_wallpaper_dir(cfg_path: &Path, raw_dir: &str) -> Result<String, String> {
    let expanded = expand_tilde(raw_dir);
    let abs = fs::canonicalize(&expanded).unwrap_or_else(|_| {
        if expanded.is_absolute() {
            expanded.clone()
        } else {
            std::env::current_dir()
                .map(|cwd| cwd.join(&expanded))
                .unwrap_or_else(|_| expanded.clone())
        }
    });
    if !abs.is_dir() {
        return Err(format!("Directory not found: {}", abs.to_string_lossy()));
    }
    let dir_str = abs.to_string_lossy().to_string();
    atomic_write_bytes(cfg_path, format!("{dir_str}\n").as_bytes()).map_err(|e| e.to_string())?;
    Ok(dir_str)
}

pub fn cmd_wallpapers(args: &[String]) -> i32 {
    if args.first().map(|s| s.as_str()) == Some("set-dir") {
        if args.len() < 3 {
            println!("{}", json!({"ok": false, "error": "Usage: wallpapers set-dir <cfg_path> <dir>"}));
            return 0;
        }
        match set_wallpaper_dir(Path::new(&args[1]), &args[2]) {
            Ok(dir) => println!("{}", json!({"ok": true, "dir": dir})),
            Err(err) => println!("{}", json!({"ok": false, "error": err})),
        }
        return 0;
    }

    if args.first().map(|s| s.as_str()) == Some("set-accent") {
        if args.len() < 3 {
            println!("{}", json!({"ok": false, "error": "Usage: wallpapers set-accent <wall_path> <hex>"}));
            return 0;
        }
        match write_accent_override(&overrides_path(), &args[1], Some(&args[2])) {
            Ok(saved) => println!("{}", json!({"ok": true, "accent": saved})),
            Err(err) => println!("{}", json!({"ok": false, "error": err})),
        }
        return 0;
    }

    if args.first().map(|s| s.as_str()) == Some("clear-accent") {
        if args.len() < 2 {
            println!("{}", json!({"ok": false, "error": "Usage: wallpapers clear-accent <wall_path>"}));
            return 0;
        }
        match write_accent_override(&overrides_path(), &args[1], None) {
            Ok(_) => println!("{}", json!({"ok": true})),
            Err(err) => println!("{}", json!({"ok": false, "error": err})),
        }
        return 0;
    }

    if args.first().map(|s| s.as_str()) == Some("get-accent") {
        if args.len() < 2 {
            return 1;
        }
        if let Some(hex) = lookup_accent_override(&overrides_path(), &args[1]) {
            println!("{hex}");
            return 0;
        }
        return 1;
    }

    if args.first().map(|s| s.as_str()) == Some("palette-ok") {
        let path = args
            .get(1)
            .map(PathBuf::from)
            .unwrap_or_else(|| home_dir().join(".config/quickshell/theme/colors.json"));
        return if check_palette_ok(&path) { 0 } else { 1 };
    }

    let thumb_dir = home_dir().join(".cache/wallpaper-carousel-thumbs");
    let _ = fs::create_dir_all(&thumb_dir);

    let mut candidates: Vec<(String, PathBuf)> = Vec::new();
    let mut seen: HashSet<PathBuf> = HashSet::new();

    for dir in configured_dirs() {
        if !dir.is_dir() {
            continue;
        }
        let Ok(rd) = fs::read_dir(&dir) else { continue };
        let mut names: Vec<String> = rd
            .filter_map(|e| e.ok())
            .filter_map(|e| e.file_name().into_string().ok())
            .collect();
        names.sort();

        for name in names {
            let ext_ok = Path::new(&name)
                .extension()
                .and_then(|e| e.to_str())
                .map(|e| EXTENSIONS.contains(&e.to_ascii_lowercase().as_str()))
                .unwrap_or(false);
            if !ext_ok {
                continue;
            }
            let full_path = dir.join(&name);
            if seen.insert(full_path.clone()) {
                candidates.push((name, full_path));
            }
        }
    }

    let total = candidates.len();
    let mut results: Vec<Option<WallpaperEntry>> = (0..total).map(|_| None).collect();
    let next_idx = AtomicUsize::new(0);
    let workers = total.clamp(1, 8);

    std::thread::scope(|s| {
        let mut handles = Vec::with_capacity(workers);
        for _ in 0..workers {
            handles.push(s.spawn(|| {
                let mut local = Vec::new();
                loop {
                    let i = next_idx.fetch_add(1, Ordering::Relaxed);
                    if i >= total {
                        break;
                    }
                    let (ref name, ref path) = candidates[i];
                    local.push((i, process_wallpaper(name, path, &thumb_dir)));
                }
                local
            }));
        }
        for h in handles {
            if let Ok(items) = h.join() {
                for (i, item) in items {
                    results[i] = Some(item);
                }
            }
        }
    });

    let final_list: Vec<WallpaperEntry> = results.into_iter().flatten().collect();
    println!(
        "{}",
        serde_json::to_string(&final_list).unwrap_or_else(|_| "[]".to_string())
    );
    0
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sets_wallpaper_dir_and_rejects_missing_dir() {
        let dir = std::env::temp_dir().join(format!("qs_helper_wall_{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        let target_dir = dir.join("walls");
        fs::create_dir_all(&target_dir).unwrap();
        let cfg = dir.join("cfg/wallpaper-dir");

        let saved = set_wallpaper_dir(&cfg, &target_dir.to_string_lossy()).unwrap();
        assert_eq!(PathBuf::from(&saved), fs::canonicalize(&target_dir).unwrap());
        assert_eq!(fs::read_to_string(&cfg).unwrap().trim(), saved);

        let err = set_wallpaper_dir(&cfg, &dir.join("missing").to_string_lossy()).unwrap_err();
        assert!(err.contains("Directory not found"));
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn selects_distinct_vibrant_palette_and_saves_overrides() {
        let raw = vec![
            "#0b0a0f".to_string(),
            "#af64b3".to_string(),
            "#b265b5".to_string(), // near-duplicate of #af64b3
            "#6793c1".to_string(),
            "#f5e04c".to_string(),
            "#e87a52".to_string(),
            "#52a88c".to_string(),
            "#c5a2c4".to_string(),
            "#f5e9f4".to_string(),
        ];
        let pal = select_palette_colors(&raw, "#c4bca6");
        assert_eq!(pal.len(), 6);
        assert!(pal.contains(&"#f5e04c".to_string()));
        let has_purple_a = pal.contains(&"#af64b3".to_string());
        let has_purple_b = pal.contains(&"#b265b5".to_string());
        assert_ne!(has_purple_a, has_purple_b, "should deduplicate near-identical purples");

        let dir = std::env::temp_dir().join(format!("qs_helper_acc_{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        let cfg = dir.join("accent-overrides.json");
        let saved = write_accent_override(&cfg, "/tmp/cat.png", Some("#AF64B3")).unwrap();
        assert_eq!(saved.as_deref(), Some("#af64b3"));
        assert_eq!(
            lookup_accent_override(&cfg, "/tmp/cat.png").as_deref(),
            Some("#af64b3")
        );
        assert!(write_accent_override(&cfg, "/tmp/cat.png", Some("not-a-hex")).is_err());
        let cleared = write_accent_override(&cfg, "/tmp/cat.png", None).unwrap();
        assert_eq!(cleared, None);
        assert_eq!(lookup_accent_override(&cfg, "/tmp/cat.png"), None);
        let body = fs::read_to_string(&cfg).unwrap();
        assert_eq!(body.trim(), "{}");

        let colors_ok = dir.join("colors_ok.json");
        fs::write(&colors_ok, r##"{"bg":"#121619","fg":"#e0dacc","accent":"#c4bca6"}"##).unwrap();
        assert!(check_palette_ok(&colors_ok));

        let colors_bad = dir.join("colors_bad.json");
        fs::write(&colors_bad, r##"{"bg":"#f0f0f0","fg":"#e0dacc","accent":"#c4bca6"}"##).unwrap();
        assert!(!check_palette_ok(&colors_bad));

        let _ = fs::remove_dir_all(&dir);
    }
}
