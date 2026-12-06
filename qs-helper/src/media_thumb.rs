use crate::util::{hex_lower, home_dir, wait_child_with_timeout};
use md5::{Digest, Md5};
use percent_encoding::{utf8_percent_encode, AsciiSet, NON_ALPHANUMERIC};
use std::collections::HashSet;
use std::fs;
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::Duration;

const AUDIO_EXTS: &[&str] = &[
    ".mp3", ".flac", ".m4a", ".ogg", ".opus", ".wav", ".aac", ".wma", ".alac", ".aiff",
];
const THUMB_SIZES: &[&str] = &["xx-large", "x-large", "large", "normal"];

// Standard RFC-3986 encoding used by GLib/GNOME/Thunar thumbnailers: safe = "/-_.~"
const RFC3986_SET: &AsciiSet = &NON_ALPHANUMERIC
    .remove(b'/')
    .remove(b'-')
    .remove(b'_')
    .remove(b'.')
    .remove(b'~');

// Qt/KIO QUrl::toEncoded() format used by Dolphin: safe = "/-_.~!$&'()*+,;=:@"
const KIO_SET: &AsciiSet = &RFC3986_SET
    .remove(b'!')
    .remove(b'$')
    .remove(b'&')
    .remove(b'\'')
    .remove(b'(')
    .remove(b')')
    .remove(b'*')
    .remove(b'+')
    .remove(b',')
    .remove(b';')
    .remove(b'=')
    .remove(b':')
    .remove(b'@');

pub fn to_file_url(path: &Path) -> String {
    let encoded = utf8_percent_encode(&path.to_string_lossy(), RFC3986_SET).to_string();
    format!("file://{encoded}")
}

pub fn candidate_uris(local_path: &Path, raw_url: &str) -> Vec<String> {
    let mut paths: Vec<String> = vec![local_path.to_string_lossy().to_string()];
    if let Ok(real) = fs::canonicalize(local_path) {
        let real_s = real.to_string_lossy().to_string();
        if real_s != paths[0] {
            paths.push(real_s);
        }
    }

    let mut uris = Vec::new();
    let mut seen = HashSet::new();
    let mut add = |u: String| {
        if !u.is_empty() && seen.insert(u.clone()) {
            uris.push(u);
        }
    };

    for p in &paths {
        add(format!("file://{}", utf8_percent_encode(p, KIO_SET)));
    }
    if raw_url.starts_with("file://") {
        add(raw_url.to_string());
    }
    for p in &paths {
        add(format!("file://{}", utf8_percent_encode(p, RFC3986_SET)));
    }
    uris
}

fn mtime_secs(path: &Path) -> f64 {
    fs::metadata(path)
        .map(|m| (m.mtime() as f64) + (m.mtime_nsec() as f64) / 1e9)
        .unwrap_or(0.0)
}

pub fn find_freedesktop_thumb_in(thumb_root: &Path, local_path: &Path, raw_url: &str) -> Option<PathBuf> {
    if !thumb_root.is_dir() {
        return None;
    }
    let src_mtime = mtime_secs(local_path);
    let uris = candidate_uris(local_path, raw_url);

    for size_dir in THUMB_SIZES {
        let dir_path = thumb_root.join(size_dir);
        if !dir_path.is_dir() {
            continue;
        }
        for uri in &uris {
            let digest = hex_lower(&Md5::digest(uri.as_bytes()));
            let candidate = dir_path.join(format!("{digest}.png"));
            if let Ok(meta) = fs::metadata(&candidate) {
                let cand_mtime = (meta.mtime() as f64) + (meta.mtime_nsec() as f64) / 1e9;
                if meta.is_file() && meta.len() > 200 && cand_mtime >= src_mtime {
                    return Some(candidate);
                }
            }
        }
    }
    None
}

fn find_freedesktop_thumb(local_path: &Path, raw_url: &str) -> Option<PathBuf> {
    let cache_home = std::env::var_os("XDG_CACHE_HOME")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home_dir().join(".cache"));
    find_freedesktop_thumb_in(&cache_home.join("thumbnails"), local_path, raw_url)
}

fn valid_file(path: &Path) -> bool {
    fs::metadata(path)
        .map(|m| m.is_file() && m.len() > 500)
        .unwrap_or(false)
}

fn run_ffmpeg_frame(local_path: &Path, out_path: &Path, seek_sec: Option<&str>) -> bool {
    let mut args = vec!["-nostdin", "-loglevel", "error", "-y"];
    if let Some(s) = seek_sec {
        args.push("-ss");
        args.push(s);
    }
    let local_s = local_path.to_string_lossy().to_string();
    let out_s = out_path.to_string_lossy().to_string();
    args.extend([
        "-i",
        &local_s,
        "-an",
        "-frames:v",
        "1",
        "-vf",
        "crop=min(iw\\,ih):min(iw\\,ih),scale=300:300",
        "-c:v",
        "mjpeg",
        "-q:v",
        "2",
        &out_s,
    ]);

    if let Ok(mut child) = Command::new("ffmpeg")
        .args(&args)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
    {
        let _ = wait_child_with_timeout(&mut child, Duration::from_secs(10));
    }
    valid_file(out_path)
}

fn run_ffmpegthumbnailer(local_path: &Path, out_path: &Path) -> bool {
    let local_s = local_path.to_string_lossy().to_string();
    let out_s = out_path.to_string_lossy().to_string();
    if let Ok(mut child) = Command::new("ffmpegthumbnailer")
        .args([
            "-i", &local_s, "-o", &out_s, "-s", "512", "-t", "15%", "-q", "9", "-c", "jpeg",
        ])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
    {
        let _ = wait_child_with_timeout(&mut child, Duration::from_secs(10));
    }
    valid_file(out_path)
}

pub fn cmd_local_thumb(args: &[String]) -> i32 {
    if args.len() < 3 {
        println!("FAIL|");
        return 0;
    }
    let raw_local = &args[0];
    let raw_url = &args[1];
    let cache_path = PathBuf::from(&args[2]);

    if raw_local.is_empty() {
        println!("FAIL|");
        return 0;
    }
    let local_path = fs::canonicalize(raw_local).unwrap_or_else(|_| PathBuf::from(raw_local));
    if !local_path.is_file() {
        println!("FAIL|");
        return 0;
    }

    let ext = local_path
        .extension()
        .and_then(|e| e.to_str())
        .map(|e| format!(".{}", e.to_ascii_lowercase()))
        .unwrap_or_default();

    if let Some(parent) = cache_path.parent() {
        if !parent.as_os_str().is_empty() {
            let _ = fs::create_dir_all(parent);
        }
    }
    let tmp_path = PathBuf::from(format!(
        "{}.{}.tmp.jpg",
        cache_path.to_string_lossy(),
        std::process::id()
    ));

    let result: Option<PathBuf> = (|| {
        if AUDIO_EXTS.contains(&ext.as_str()) {
            if valid_file(&cache_path) {
                return Some(cache_path.clone());
            }
            if run_ffmpeg_frame(&local_path, &tmp_path, None) {
                let _ = fs::rename(&tmp_path, &cache_path);
                return Some(cache_path.clone());
            }
            let _ = fs::remove_file(&tmp_path);
            return find_freedesktop_thumb(&local_path, raw_url);
        }

        if let Some(t) = find_freedesktop_thumb(&local_path, raw_url) {
            return Some(t);
        }
        if valid_file(&cache_path) {
            return Some(cache_path.clone());
        }
        if run_ffmpegthumbnailer(&local_path, &tmp_path) {
            let _ = fs::rename(&tmp_path, &cache_path);
            return Some(cache_path.clone());
        }
        let _ = fs::remove_file(&tmp_path);

        for seek in ["5", "1"] {
            if run_ffmpeg_frame(&local_path, &tmp_path, Some(seek)) {
                let _ = fs::rename(&tmp_path, &cache_path);
                return Some(cache_path.clone());
            }
            let _ = fs::remove_file(&tmp_path);
        }
        None
    })();

    let _ = fs::remove_file(&tmp_path);
    match result {
        Some(p) => println!("OK|{}", to_file_url(&p)),
        None => println!("FAIL|"),
    }
    0
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn kio_vs_rfc3986_encoding_parity() {
        let p = Path::new("/tmp/Song (Live) [2026].mp3");
        let uris = candidate_uris(p, "");
        assert_eq!(uris[0], "file:///tmp/Song%20(Live)%20%5B2026%5D.mp3");
        assert_eq!(uris[1], "file:///tmp/Song%20%28Live%29%20%5B2026%5D.mp3");
    }

    #[test]
    fn finds_freedesktop_thumbnail_by_md5() {
        let dir = std::env::temp_dir().join(format!("qs_helper_thumb_{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        let thumb_root = dir.join("thumbnails");
        let large = thumb_root.join("large");
        fs::create_dir_all(&large).unwrap();

        let media_file = dir.join("clip (1).mp4");
        fs::write(&media_file, b"video").unwrap();
        let uris = candidate_uris(&media_file, "");
        let md5_hex = hex_lower(&Md5::digest(uris[0].as_bytes()));
        let thumb_file = large.join(format!("{md5_hex}.png"));
        fs::write(&thumb_file, vec![0u8; 300]).unwrap();

        let found = find_freedesktop_thumb_in(&thumb_root, &media_file, "");
        assert_eq!(found.as_deref(), Some(thumb_file.as_path()));

        let _ = fs::remove_dir_all(&dir);
    }
}
