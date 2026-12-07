use crate::util::{atomic_write_bytes, expand_tilde, hex_lower, home_dir, wait_child_with_timeout};
use md5::{Digest, Md5};
use serde::Serialize;
use serde_json::{json, Value};
use std::collections::HashSet;
use std::fs;
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::time::Duration;

const EXTENSIONS: &[&str] = &["jpg", "jpeg", "png", "webp"];
const DEFAULT_ACCENT: &str = "#c4bca6";

#[derive(Debug, Serialize)]
pub struct WallpaperEntry {
    pub name: String,
    pub title: String,
    pub path: String,
    pub thumb: String,
    pub accent: String,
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

fn process_wallpaper(entry: &str, full_path: &Path, thumb_dir: &Path) -> WallpaperEntry {
    let full_str = full_path.to_string_lossy().to_string();
    let mut chosen_thumb = full_str.clone();
    let mut accent = DEFAULT_ACCENT.to_string();

    if let Ok(st) = fs::metadata(full_path) {
        let mtime_ns = (st.mtime() as i128) * 1_000_000_000 + (st.mtime_nsec() as i128);
        let key_input = format!("{full_str}:{mtime_ns}:{}", st.size());
        let key = hex_lower(&Md5::digest(key_input.as_bytes()));

        let thumb_path = thumb_dir.join(format!("{key}_v2.jpg"));
        let accent_path = thumb_dir.join(format!("{key}.accent"));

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
}
