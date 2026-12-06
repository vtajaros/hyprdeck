use crate::util::{atomic_write_bytes, hex_lower, home_dir, run_capture_capped};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::collections::HashMap;
use std::fs;
use std::io::Read;
use std::path::Path;
use std::time::Duration;

const IMAGE_MIMES: &[(&str, &str)] = &[
    ("image/png", "png"),
    ("image/jpeg", "jpg"),
    ("image/webp", "webp"),
    ("image/bmp", "bmp"),
];
const TEXT_MIMES: &[&str] = &["text/plain;charset=utf-8", "text/plain"];
const MAX_IMAGE_BYTES: usize = 20 * 1024 * 1024;
const MAX_TEXT_CHARS: usize = 65536;
const MAX_TEXT_BYTES: usize = MAX_TEXT_CHARS * 4;
const PREVIEW_CHARS: usize = 400;
const CHUNK_BYTES: usize = 65536;

pub fn png_dimensions(data: &[u8]) -> (u32, u32) {
    if data.len() >= 24 && &data[..8] == b"\x89PNG\r\n\x1a\n" && &data[12..16] == b"IHDR" {
        let w = u32::from_be_bytes([data[16], data[17], data[18], data[19]]);
        let h = u32::from_be_bytes([data[20], data[21], data[22], data[23]]);
        return (w, h);
    }
    (0, 0)
}

pub fn hash_file(path: &Path) -> Option<(String, u32, u32)> {
    if !path.is_file() {
        return None;
    }
    let mut file = fs::File::open(path).ok()?;
    let mut hasher = Sha256::new();
    let mut header = Vec::with_capacity(24);
    let mut buf = [0u8; CHUNK_BYTES];
    loop {
        let n = file.read(&mut buf).ok()?;
        if n == 0 {
            break;
        }
        if header.len() < 24 {
            let take = (24 - header.len()).min(n);
            header.extend_from_slice(&buf[..take]);
        }
        hasher.update(&buf[..n]);
    }
    let digest = hex_lower(&hasher.finalize());
    let (w, h) = png_dimensions(&header);
    Some((digest, w, h))
}

fn handle_hash_file(path_str: &str) -> i32 {
    if let Some((digest, w, h)) = hash_file(Path::new(path_str)) {
        println!("{}", json!({ "hash": digest, "width": w, "height": h }));
    }
    0
}

fn handle_capture() -> i32 {
    let Some((code, types_bytes)) =
        run_capture_capped("wl-paste", &["--list-types"], 1024 * 1024, Duration::from_secs(2))
    else {
        return 0;
    };
    if code != 0 {
        return 0;
    }
    let types_str = String::from_utf8_lossy(&types_bytes);
    if types_str.trim().is_empty() {
        return 0;
    }

    let mut lower_map: HashMap<String, String> = HashMap::new();
    for line in types_str.lines() {
        let t = line.trim();
        if !t.is_empty() {
            lower_map.entry(t.to_lowercase()).or_insert_with(|| t.to_string());
        }
    }

    if lower_map.contains_key("x-kde-passwordmanagerhint") {
        return 0;
    }

    let mut chosen_image: Option<(&str, &str, &str)> = None;
    for &(mime, ext) in IMAGE_MIMES {
        if let Some(raw_mime) = lower_map.get(mime) {
            chosen_image = Some((raw_mime.as_str(), mime, ext));
            break;
        }
    }

    let mut chosen_text: Option<&str> = None;
    for &mime in TEXT_MIMES {
        if let Some(raw_mime) = lower_map.get(mime) {
            chosen_text = Some(raw_mime.as_str());
            break;
        }
    }

    if let (Some((raw_mime, canonical_mime, ext)), None) = (chosen_image, chosen_text) {
        let Some((rc, data)) = run_capture_capped(
            "wl-paste",
            &["--type", raw_mime],
            MAX_IMAGE_BYTES,
            Duration::from_secs(3),
        ) else {
            return 0;
        };
        if rc != 0 || data.is_empty() || data.len() > MAX_IMAGE_BYTES {
            return 0;
        }

        let digest = hex_lower(&Sha256::digest(&data));
        let images_dir = home_dir().join(".cache/quickshell/clipboard/images");
        let out_path = images_dir.join(format!("{}.{ext}", &digest[..16]));
        if !out_path.exists() {
            if atomic_write_bytes(&out_path, &data).is_err() {
                return 0;
            }
        }

        let (w, h) = if canonical_mime == "image/png" {
            png_dimensions(&data)
        } else {
            (0, 0)
        };
        println!(
            "{}",
            json!({
                "kind": "image",
                "hash": digest,
                "path": out_path.to_string_lossy(),
                "mime": canonical_mime,
                "width": w,
                "height": h,
            })
        );
        return 0;
    }

    if let Some(text_mime) = chosen_text {
        let Some((rc, raw_txt)) = run_capture_capped(
            "wl-paste",
            &["--no-newline", "--type", text_mime],
            MAX_TEXT_BYTES,
            Duration::from_secs(2),
        ) else {
            return 0;
        };
        if rc != 0 || raw_txt.is_empty() {
            return 0;
        }

        let decoded = String::from_utf8_lossy(&raw_txt);
        if decoded.trim().is_empty() {
            return 0;
        }

        let text: String = decoded.chars().take(MAX_TEXT_CHARS).collect();
        let digest = hex_lower(&Sha256::digest(text.as_bytes()));
        let line_count = text.matches('\n').count() + 1;
        let char_count = text.chars().count();
        let preview: String = text.chars().take(PREVIEW_CHARS).collect();

        println!(
            "{}",
            json!({
                "kind": "text",
                "hash": digest,
                "text": text,
                "preview": preview,
                "lineCount": line_count,
                "charCount": char_count,
            })
        );
    }

    0
}

pub fn load_index_json(idx_path: &Path, legacy_path: &Path, max_n: usize) -> Vec<Value> {
    if idx_path.is_file() {
        if let Ok(raw) = fs::read_to_string(idx_path) {
            if let Ok(Value::Array(arr)) = serde_json::from_str::<Value>(&raw) {
                let mut out = Vec::new();
                for item in arr {
                    let Some(obj) = item.as_object() else { continue };
                    let kind = obj.get("kind").and_then(|v| v.as_str()).unwrap_or("");
                    if kind == "text" {
                        let has_text = obj
                            .get("text")
                            .and_then(|v| v.as_str())
                            .map(|s| !s.is_empty())
                            .unwrap_or(false);
                        if has_text {
                            out.push(item);
                        }
                    } else if kind == "image" || kind == "screenshot" {
                        let path_ok = obj
                            .get("path")
                            .and_then(|v| v.as_str())
                            .map(|p| !p.is_empty() && Path::new(p).is_file())
                            .unwrap_or(false);
                        if path_ok {
                            out.push(item);
                        }
                    }
                    if out.len() >= max_n {
                        break;
                    }
                }
                return out;
            }
        }
        return Vec::new();
    }

    if legacy_path.is_file() {
        if let Ok(raw) = fs::read_to_string(legacy_path) {
            if let Ok(Value::Array(arr)) = serde_json::from_str::<Value>(&raw) {
                let mut out = Vec::new();
                for item in arr {
                    let Some(mut obj) = item.as_object().cloned() else {
                        continue;
                    };
                    let path_ok = obj
                        .get("path")
                        .and_then(|v| v.as_str())
                        .map(|p| !p.is_empty() && Path::new(p).is_file())
                        .unwrap_or(false);
                    if !path_ok {
                        continue;
                    }
                    obj.entry("kind").or_insert_with(|| json!("screenshot"));
                    obj.entry("mime").or_insert_with(|| json!("image/png"));
                    obj.entry("hash").or_insert_with(|| json!(""));
                    obj.entry("width").or_insert_with(|| json!(0));
                    obj.entry("height").or_insert_with(|| json!(0));
                    out.push(Value::Object(obj));
                    if out.len() >= max_n {
                        break;
                    }
                }
                return out;
            }
        }
    }

    Vec::new()
}

pub fn cmd_clipboard(args: &[String]) -> i32 {
    let Some(sub) = args.first().map(|s| s.as_str()) else {
        eprintln!("Usage: hyprdeck-qs-helper clipboard <capture|hash-file|load-index> ...");
        return 2;
    };
    match sub {
        "capture" => handle_capture(),
        "hash-file" => {
            let Some(path) = args.get(1) else { return 0 };
            handle_hash_file(path)
        }
        "load-index" => {
            if args.len() < 4 {
                println!("[]");
                return 0;
            }
            let max_n = args[3].parse::<usize>().unwrap_or(50);
            let out = load_index_json(Path::new(&args[1]), Path::new(&args[2]), max_n);
            println!("{}", serde_json::to_string(&out).unwrap_or_else(|_| "[]".to_string()));
            0
        }
        _ => {
            eprintln!("Unknown clipboard subcommand: {sub}");
            2
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_png_ihdr_dimensions() {
        let mut fake_png = Vec::new();
        fake_png.extend_from_slice(b"\x89PNG\r\n\x1a\n");
        fake_png.extend_from_slice(&13u32.to_be_bytes());
        fake_png.extend_from_slice(b"IHDR");
        fake_png.extend_from_slice(&1920u32.to_be_bytes());
        fake_png.extend_from_slice(&1080u32.to_be_bytes());
        assert_eq!(png_dimensions(&fake_png), (1920, 1080));
        assert_eq!(png_dimensions(b"not a png"), (0, 0));
    }

    #[test]
    fn load_index_filters_missing_files_and_migrates_legacy() {
        let dir = std::env::temp_dir().join(format!("qs_helper_clip_{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let img = dir.join("shot.png");
        fs::write(&img, b"png").unwrap();

        let idx = dir.join("index.json");
        let legacy = dir.join("legacy.json");
        fs::write(
            &legacy,
            serde_json::to_string(&json!([
                {"path": img.to_string_lossy()},
                {"path": dir.join("missing.png").to_string_lossy()}
            ]))
            .unwrap(),
        )
        .unwrap();

        let migrated = load_index_json(&idx, &legacy, 10);
        assert_eq!(migrated.len(), 1);
        assert_eq!(migrated[0]["kind"], "screenshot");
        assert_eq!(migrated[0]["mime"], "image/png");

        fs::write(
            &idx,
            serde_json::to_string(&json!([
                {"kind": "text", "text": "hello"},
                {"kind": "image", "path": dir.join("gone.png").to_string_lossy()},
                {"kind": "image", "path": img.to_string_lossy()}
            ]))
            .unwrap(),
        )
        .unwrap();
        let loaded = load_index_json(&idx, &legacy, 10);
        assert_eq!(loaded.len(), 2);
        assert_eq!(loaded[0]["kind"], "text");
        assert_eq!(loaded[1]["kind"], "image");

        let _ = fs::remove_dir_all(&dir);
    }
}
