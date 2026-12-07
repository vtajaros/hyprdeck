use crate::util::{atomic_write_bytes, run_cmd_timeout, xdg_config_home, xdg_data_home};
use serde::Serialize;
use serde_json::json;
use std::collections::{BTreeSet, HashMap, HashSet};
use std::env;
use std::fs;
use std::path::{Path, PathBuf};
use std::time::Duration;

const CATEGORIES: &[&str] = &[
    "All",
    "Web",
    "Files",
    "Documents",
    "Images",
    "Video",
    "Audio",
    "Text",
    "Archives",
    "Other",
];

const CURATED_MIMES: &[(&str, &str, &str, &[&str])] = &[
    ("x-scheme-handler/http", "Web Browser (HTTP)", "Web", &["http://"]),
    ("x-scheme-handler/https", "Web Browser (HTTPS)", "Web", &["https://"]),
    ("text/html", "HTML Document", "Web", &[".html", ".htm"]),
    ("x-scheme-handler/mailto", "Email Client (mailto)", "Web", &["mailto:"]),
    ("inode/directory", "File Manager (Folders)", "Files", &["folder"]),
    ("application/pdf", "PDF Document", "Documents", &[".pdf"]),
    ("text/plain", "Plain Text", "Text", &[".txt", ".log", ".md"]),
    ("application/json", "JSON File", "Text", &[".json"]),
    ("image/png", "PNG Image", "Images", &[".png"]),
    ("image/jpeg", "JPEG Image", "Images", &[".jpg", ".jpeg"]),
    ("image/webp", "WebP Image", "Images", &[".webp"]),
    ("image/svg+xml", "SVG Vector Image", "Images", &[".svg"]),
    ("image/gif", "GIF Image", "Images", &[".gif"]),
    ("video/mp4", "MP4 Video", "Video", &[".mp4", ".m4v"]),
    ("video/x-matroska", "Matroska Video", "Video", &[".mkv"]),
    ("video/webm", "WebM Video", "Video", &[".webm"]),
    ("audio/mpeg", "MP3 Audio", "Audio", &[".mp3"]),
    ("audio/flac", "FLAC Audio", "Audio", &[".flac"]),
    ("audio/ogg", "Ogg Audio", "Audio", &[".ogg"]),
    ("audio/x-wav", "WAV Audio", "Audio", &[".wav"]),
    ("application/zip", "ZIP Archive", "Archives", &[".zip"]),
    ("application/x-tar", "TAR Archive", "Archives", &[".tar"]),
    ("application/gzip", "Gzip Archive", "Archives", &[".gz"]),
];

const ESSENTIAL_MIMES: &[&str] = &[
    "x-scheme-handler/http",
    "x-scheme-handler/https",
    "x-scheme-handler/mailto",
    "inode/directory",
    "application/pdf",
    "text/plain",
    "image/png",
    "image/jpeg",
    "video/mp4",
    "video/x-matroska",
    "audio/mpeg",
    "audio/flac",
];

struct DesktopApp {
    name: String,
    exec: String,
    mime_types: Vec<String>,
    no_display: bool,
    terminal: bool,
}

#[derive(Serialize)]
struct AppCandidate {
    desktop_id: String,
    name: String,
    exec: String,
    terminal: bool,
}

#[derive(Serialize)]
struct Association {
    mime_type: String,
    label: String,
    category: String,
    extensions: Vec<String>,
    curated: bool,
    essential: bool,
    default_desktop_id: String,
    default_app_name: String,
    candidates: Vec<AppCandidate>,
}

#[derive(Serialize)]
struct Summary {
    total_associations: usize,
    configured_defaults: usize,
    installed_apps: usize,
}

#[derive(Serialize)]
struct DefaultAppsState {
    available: bool,
    xdg_mime_available: bool,
    categories: Vec<String>,
    associations: Vec<Association>,
    installed_apps: Vec<AppCandidate>,
    summary: Summary,
}

fn which_exists(bin: &str) -> bool {
    let path_var = env::var("PATH").unwrap_or_default();
    for dir in path_var.split(':') {
        if dir.is_empty() {
            continue;
        }
        let p = Path::new(dir).join(bin);
        if p.is_file() {
            return true;
        }
    }
    false
}

fn collect_desktop_files(dir: &Path, base: &Path, out: &mut Vec<(String, PathBuf)>) {
    let Ok(rd) = fs::read_dir(dir) else { return };
    for entry in rd.filter_map(|e| e.ok()) {
        let p = entry.path();
        if p.is_dir() {
            collect_desktop_files(&p, base, out);
        } else if p.extension().and_then(|s| s.to_str()) == Some("desktop") {
            if let Ok(rel) = p.strip_prefix(base) {
                let parts: Vec<String> = rel
                    .components()
                    .map(|c| c.as_os_str().to_string_lossy().to_string())
                    .collect();
                out.push((parts.join("-"), p));
            }
        }
    }
}

fn parse_desktop_file(path: &Path, desktop_id: &str) -> Option<DesktopApp> {
    let text = fs::read_to_string(path).ok()?;
    let mut in_entry = false;
    let mut name = String::new();
    let mut exec_cmd = String::new();
    let mut mime_raw = String::new();
    let mut no_display = false;
    let mut hidden = false;
    let mut terminal = false;
    let mut entry_type = String::new();

    for raw_line in text.lines() {
        let line = raw_line.trim();
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        if line.starts_with('[') && line.ends_with(']') {
            in_entry = line == "[Desktop Entry]";
            continue;
        }
        if !in_entry {
            continue;
        }
        let Some((k, v)) = line.split_once('=') else { continue };
        let k = k.trim();
        let v = v.trim();
        match k {
            "Type" => entry_type = v.to_string(),
            "Name" if name.is_empty() => name = v.to_string(),
            "Exec" if exec_cmd.is_empty() => exec_cmd = v.to_string(),
            "MimeType" => mime_raw = v.to_string(),
            "NoDisplay" => no_display = v.eq_ignore_ascii_case("true"),
            "Hidden" => hidden = v.eq_ignore_ascii_case("true"),
            "Terminal" => terminal = v.eq_ignore_ascii_case("true"),
            _ => {}
        }
    }

    if (!entry_type.is_empty() && entry_type != "Application") || hidden {
        return None;
    }

    let mime_types: Vec<String> = mime_raw
        .split(';')
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .collect();
    if name.is_empty() {
        name = desktop_id.strip_suffix(".desktop").unwrap_or(desktop_id).to_string();
    }
    Some(DesktopApp {
        name,
        exec: exec_cmd,
        mime_types,
        no_display,
        terminal,
    })
}

fn infer_category(mt: &str, curated: &HashMap<&str, (&str, &str, &[&str])>) -> String {
    if let Some((_, cat, _)) = curated.get(mt) {
        return (*cat).to_string();
    }
    if mt.starts_with("x-scheme-handler/http") || mt == "text/html" || mt == "application/xhtml+xml" {
        return "Web".to_string();
    }
    if mt == "inode/directory" {
        return "Files".to_string();
    }
    if mt == "application/pdf"
        || mt.contains("document")
        || mt.contains("opendocument")
        || mt.contains("word")
    {
        return "Documents".to_string();
    }
    if mt.starts_with("image/") {
        return "Images".to_string();
    }
    if mt.starts_with("video/") {
        return "Video".to_string();
    }
    if mt.starts_with("audio/") {
        return "Audio".to_string();
    }
    if mt.starts_with("text/")
        || mt == "application/json"
        || mt == "application/xml"
        || mt == "application/javascript"
    {
        return "Text".to_string();
    }
    for kw in ["zip", "tar", "gzip", "bzip", "xz", "7z", "rar", "archive", "compressed"] {
        if mt.contains(kw) {
            return "Archives".to_string();
        }
    }
    "Other".to_string()
}

fn title_case(s: &str) -> String {
    s.split_whitespace()
        .map(|w| {
            let mut chars = w.chars();
            match chars.next() {
                None => String::new(),
                Some(first) => first.to_uppercase().collect::<String>() + &chars.as_str().to_lowercase(),
            }
        })
        .collect::<Vec<_>>()
        .join(" ")
}

fn infer_label(mt: &str, curated: &HashMap<&str, (&str, &str, &[&str])>) -> String {
    if let Some((lbl, _, _)) = curated.get(mt) {
        return (*lbl).to_string();
    }
    if let Some(scheme) = mt.strip_prefix("x-scheme-handler/") {
        return format!("{} Link Handler", scheme.to_uppercase());
    }
    let sub = mt.split_once('/').map(|(_, r)| r).unwrap_or(mt);
    let sub = sub.strip_prefix("x-").unwrap_or(sub).replace(['-', '.'], " ");
    title_case(&sub)
}

fn scan_desktop_apps(
    data_home: &Path,
    raw_dirs: &str,
) -> (HashMap<String, DesktopApp>, HashMap<String, Vec<String>>) {
    let mut app_dirs = vec![data_home.join("applications")];
    for d in raw_dirs.split(':') {
        let d = d.trim();
        if !d.is_empty() {
            app_dirs.push(PathBuf::from(d).join("applications"));
        }
    }

    let mut apps: HashMap<String, DesktopApp> = HashMap::new();
    let mut mime_to_apps: HashMap<String, Vec<String>> = HashMap::new();

    for app_dir in &app_dirs {
        if !app_dir.is_dir() {
            continue;
        }
        let mut files = Vec::new();
        collect_desktop_files(app_dir, app_dir, &mut files);
        files.sort_by(|a, b| a.1.cmp(&b.1));
        for (did, path) in files {
            if apps.contains_key(&did) {
                continue;
            }
            if let Some(parsed) = parse_desktop_file(&path, &did) {
                for mt in &parsed.mime_types {
                    let list = mime_to_apps.entry(mt.clone()).or_default();
                    if !list.contains(&did) {
                        list.push(did.clone());
                    }
                }
                apps.insert(did, parsed);
            }
        }

        let cache_path = app_dir.join("mimeinfo.cache");
        if let Ok(text) = fs::read_to_string(&cache_path) {
            for raw in text.lines() {
                let line = raw.trim();
                if line.is_empty() || line.starts_with('[') || line.starts_with('#') {
                    continue;
                }
                if let Some((mt, vals)) = line.split_once('=') {
                    let mt = mt.trim();
                    for did in vals.split(';').map(|s| s.trim()).filter(|s| !s.is_empty()) {
                        let list = mime_to_apps.entry(mt.to_string()).or_default();
                        if !list.iter().any(|x| x == did) {
                            list.push(did.to_string());
                        }
                    }
                }
            }
        }
    }

    (apps, mime_to_apps)
}

pub fn cmd_default_apps_state() -> i32 {
    let data_home = xdg_data_home();
    let config_home = xdg_config_home();
    let raw_dirs = env::var("XDG_DATA_DIRS")
        .ok()
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "/usr/local/share:/usr/share".to_string());

    let (apps, mime_to_apps) = scan_desktop_apps(&data_home, &raw_dirs);

    let mimeapps_paths = [
        config_home.join("mimeapps.list"),
        data_home.join("applications/mimeapps.list"),
        PathBuf::from("/etc/xdg/mimeapps.list"),
        PathBuf::from("/usr/local/share/applications/mimeapps.list"),
        PathBuf::from("/usr/share/applications/mimeapps.list"),
    ];

    let mut defaults: HashMap<String, Vec<String>> = HashMap::new();
    let mut added: HashMap<String, Vec<String>> = HashMap::new();
    let mut removed: HashMap<String, HashSet<String>> = HashMap::new();

    for p in &mimeapps_paths {
        let Ok(text) = fs::read_to_string(p) else { continue };
        let mut section = String::new();
        for raw in text.lines() {
            let line = raw.trim();
            if line.is_empty() || line.starts_with('#') {
                continue;
            }
            if line.starts_with('[') && line.ends_with(']') {
                section = line.to_string();
                continue;
            }
            let Some((mt, vals)) = line.split_once('=') else { continue };
            let mt = mt.trim();
            let ids: Vec<String> = vals
                .split(';')
                .map(|s| s.trim().to_string())
                .filter(|s| !s.is_empty())
                .collect();
            if mt.is_empty() || ids.is_empty() {
                continue;
            }
            match section.as_str() {
                "[Default Applications]" => {
                    let list = defaults.entry(mt.to_string()).or_default();
                    for id in ids {
                        if !list.contains(&id) {
                            list.push(id);
                        }
                    }
                }
                "[Added Associations]" => {
                    let list = added.entry(mt.to_string()).or_default();
                    for id in ids {
                        if !list.contains(&id) {
                            list.push(id);
                        }
                    }
                }
                "[Removed Associations]" => {
                    removed.entry(mt.to_string()).or_default().extend(ids);
                }
                _ => {}
            }
        }
    }

    let mut etc_exts: HashMap<String, Vec<String>> = HashMap::new();
    if let Ok(text) = fs::read_to_string("/etc/mime.types") {
        for raw in text.lines() {
            let line = raw.split('#').next().unwrap_or("").trim();
            if line.is_empty() {
                continue;
            }
            let mut parts = line.split_whitespace();
            if let Some(mt) = parts.next() {
                let exts: Vec<String> = parts
                    .take(4)
                    .map(|e| format!(".{}", e.trim_start_matches('.')))
                    .collect();
                if !exts.is_empty() {
                    etc_exts.insert(mt.to_string(), exts);
                }
            }
        }
    }

    let curated_map: HashMap<&str, (&str, &str, &[&str])> = CURATED_MIMES
        .iter()
        .map(|&(m, l, c, e)| (m, (l, c, e)))
        .collect();
    let essential_set: HashSet<&str> = ESSENTIAL_MIMES.iter().copied().collect();

    let mut seen_mimes: HashSet<String> = HashSet::new();
    let mut ordered_mimes: Vec<String> = Vec::new();
    for &(mt, _, _, _) in CURATED_MIMES {
        if seen_mimes.insert(mt.to_string()) {
            ordered_mimes.push(mt.to_string());
        }
    }
    let mut extra_mimes: BTreeSet<String> = BTreeSet::new();
    extra_mimes.extend(defaults.keys().cloned());
    extra_mimes.extend(added.keys().cloned());
    for mt in extra_mimes {
        if seen_mimes.insert(mt.clone()) {
            ordered_mimes.push(mt);
        }
    }

    let mut associations = Vec::new();
    let mut configured_count = 0usize;

    for mt in &ordered_mimes {
        let rem = removed.get(mt);
        let is_removed = |did: &str| rem.map(|s| s.contains(did)).unwrap_or(false);

        let mut default_id = String::new();
        if let Some(dlist) = defaults.get(mt) {
            for did in dlist {
                if !is_removed(did) && (apps.contains_key(did) || did.ends_with(".desktop")) {
                    default_id = did.clone();
                    break;
                }
            }
        }
        if default_id.is_empty() {
            let chain = added
                .get(mt)
                .into_iter()
                .flatten()
                .chain(mime_to_apps.get(mt).into_iter().flatten());
            for did in chain {
                if !is_removed(did) && apps.contains_key(did) {
                    default_id = did.clone();
                    break;
                }
            }
        }

        if !default_id.is_empty() {
            configured_count += 1;
        }
        let default_app_name = apps
            .get(&default_id)
            .map(|a| a.name.clone())
            .unwrap_or_else(|| {
                if default_id.is_empty() {
                    String::new()
                } else {
                    default_id
                        .strip_suffix(".desktop")
                        .unwrap_or(&default_id)
                        .to_string()
                }
            });

        let mut cand_ids: Vec<String> = Vec::new();
        if !default_id.is_empty() && !is_removed(&default_id) {
            cand_ids.push(default_id.clone());
        }
        for did in added
            .get(mt)
            .into_iter()
            .flatten()
            .chain(mime_to_apps.get(mt).into_iter().flatten())
        {
            if !did.is_empty() && !is_removed(did) && !cand_ids.contains(did) {
                cand_ids.push(did.clone());
            }
        }

        let mut candidates = Vec::new();
        for did in cand_ids {
            if let Some(info) = apps.get(&did) {
                candidates.push(AppCandidate {
                    desktop_id: did,
                    name: info.name.clone(),
                    exec: info.exec.clone(),
                    terminal: info.terminal,
                });
            }
        }

        let extensions = curated_map
            .get(mt.as_str())
            .map(|(_, _, exts)| exts.iter().map(|s| (*s).to_string()).collect())
            .unwrap_or_else(|| etc_exts.get(mt).cloned().unwrap_or_default());

        associations.push(Association {
            mime_type: mt.clone(),
            label: infer_label(mt, &curated_map),
            category: infer_category(mt, &curated_map),
            extensions,
            curated: curated_map.contains_key(mt.as_str()),
            essential: essential_set.contains(mt.as_str()),
            default_desktop_id: default_id,
            default_app_name,
            candidates,
        });
    }

    let mut installed_apps: Vec<AppCandidate> = apps
        .iter()
        .filter(|(_, info)| !info.no_display)
        .map(|(did, info)| AppCandidate {
            desktop_id: did.clone(),
            name: info.name.clone(),
            exec: info.exec.clone(),
            terminal: info.terminal,
        })
        .collect();
    installed_apps.sort_by(|a, b| {
        a.name
            .to_lowercase()
            .cmp(&b.name.to_lowercase())
            .then_with(|| a.desktop_id.to_lowercase().cmp(&b.desktop_id.to_lowercase()))
    });

    let summary = Summary {
        total_associations: associations.len(),
        configured_defaults: configured_count,
        installed_apps: installed_apps.len(),
    };

    let state = DefaultAppsState {
        available: true,
        xdg_mime_available: which_exists("xdg-mime"),
        categories: CATEGORIES.iter().map(|s| (*s).to_string()).collect(),
        associations,
        installed_apps,
        summary,
    };

    match serde_json::to_string(&state) {
        Ok(j) => {
            println!("{j}");
            0
        }
        Err(e) => {
            eprintln!("Failed to serialize default apps state: {e}");
            1
        }
    }
}

fn is_valid_mime_token(s: &str) -> bool {
    let mut chars = s.chars();
    let Some(first) = chars.next() else { return false };
    if !first.is_ascii_alphanumeric() {
        return false;
    }
    chars.all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '+' | '_' | '-'))
}

pub fn validate_mime_type(raw: &str) -> Result<String, String> {
    let mt = raw.trim();
    let Some((left, right)) = mt.split_once('/') else {
        return Err(format!("Invalid MIME type: '{raw}'"));
    };
    if right.contains('/') || !is_valid_mime_token(left) || !is_valid_mime_token(right) {
        return Err(format!("Invalid MIME type: '{raw}'"));
    }
    Ok(mt.to_string())
}

pub fn validate_desktop_id(raw: &str) -> Result<String, String> {
    let did = raw.trim();
    let Some(stem) = did.strip_suffix(".desktop") else {
        return Err(format!("Invalid desktop ID: '{raw}'"));
    };
    let mut chars = stem.chars();
    let Some(first) = chars.next() else {
        return Err(format!("Invalid desktop ID: '{raw}'"));
    };
    if !first.is_ascii_alphanumeric()
        || !chars.all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | '-'))
    {
        return Err(format!("Invalid desktop ID: '{raw}'"));
    }
    Ok(did.to_string())
}

fn update_mimeapps_default(path: &Path, mime_type: &str, desktop_id: &str) -> Result<(), String> {
    let existing = fs::read_to_string(path).unwrap_or_default();
    let mut out: Vec<String> = Vec::new();
    let mut in_defaults = false;
    let mut found_defaults = false;
    let mut replaced = false;

    for line in existing.lines() {
        let stripped = line.trim();
        if stripped.starts_with('[') && stripped.ends_with(']') {
            if in_defaults && !replaced {
                out.push(format!("{mime_type}={desktop_id}"));
                replaced = true;
            }
            in_defaults = stripped == "[Default Applications]";
            if in_defaults {
                found_defaults = true;
            }
            out.push(line.to_string());
            continue;
        }
        if in_defaults && !stripped.starts_with('#') {
            if let Some((k, _)) = line.split_once('=') {
                if k.trim() == mime_type {
                    if !replaced {
                        out.push(format!("{mime_type}={desktop_id}"));
                        replaced = true;
                    }
                    continue;
                }
            }
        }
        out.push(line.to_string());
    }

    if !found_defaults {
        if out.last().map(|l| !l.trim().is_empty()).unwrap_or(false) {
            out.push(String::new());
        }
        out.push("[Default Applications]".to_string());
    }
    if !replaced {
        out.push(format!("{mime_type}={desktop_id}"));
    }

    let mut payload = out.join("\n");
    payload.push('\n');
    atomic_write_bytes(path, payload.as_bytes()).map_err(|e| e.to_string())
}

fn cmd_apps_set(args: &[String]) -> i32 {
    let mut mime_raw = String::new();
    let mut desktop_raw = String::new();
    let mut dry_run = false;

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--mime" if i + 1 < args.len() => {
                mime_raw = args[i + 1].clone();
                i += 2;
            }
            "--desktop" if i + 1 < args.len() => {
                desktop_raw = args[i + 1].clone();
                i += 2;
            }
            "--dry-run" => {
                dry_run = true;
                i += 1;
            }
            _ => {
                i += 1;
            }
        }
    }

    let mt = match validate_mime_type(&mime_raw) {
        Ok(m) => m,
        Err(e) => {
            println!("{}", json!({"ok": false, "error": e}));
            return 1;
        }
    };
    let did = match validate_desktop_id(&desktop_raw) {
        Ok(d) => d,
        Err(e) => {
            println!("{}", json!({"ok": false, "error": e}));
            return 1;
        }
    };

    let data_home = xdg_data_home();
    let config_home = xdg_config_home();
    let raw_dirs = env::var("XDG_DATA_DIRS")
        .ok()
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "/usr/local/share:/usr/share".to_string());
    let (apps, _) = scan_desktop_apps(&data_home, &raw_dirs);

    let Some(app) = apps.get(&did) else {
        println!("{}", json!({"ok": false, "error": format!("Application not found: {did}")}));
        return 1;
    };

    if dry_run {
        println!(
            "{}",
            json!({
                "ok": true,
                "dry_run": true,
                "mime_type": mt,
                "desktop_id": did,
                "app_name": app.name,
            })
        );
        return 0;
    }

    if which_exists("xdg-mime") {
        let (ok, out, err) = run_cmd_timeout(
            "xdg-mime",
            &["default", &did, &mt],
            &[],
            Duration::from_secs(5),
        );
        if !ok {
            let detail = if !err.trim().is_empty() {
                err.trim().to_string()
            } else {
                out.trim().to_string()
            };
            println!("{}", json!({"ok": false, "error": detail}));
            return 1;
        }
    } else {
        let mimeapps = config_home.join("mimeapps.list");
        if let Err(e) = update_mimeapps_default(&mimeapps, &mt, &did) {
            println!("{}", json!({"ok": false, "error": e}));
            return 1;
        }
    }

    println!(
        "{}",
        json!({
            "ok": true,
            "dry_run": false,
            "mime_type": mt,
            "desktop_id": did,
            "app_name": app.name,
        })
    );
    0
}

pub fn cmd_apps(args: &[String]) -> i32 {
    let sub = args.first().map(|s| s.as_str()).unwrap_or("state");
    match sub {
        "state" => cmd_default_apps_state(),
        "set" => cmd_apps_set(&args[1..]),
        _ => {
            eprintln!("Usage: hyprdeck-qs-helper apps <state|set> ...");
            2
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn validates_mime_and_desktop_ids_and_labels() {
        assert_eq!(validate_mime_type("text/plain").unwrap(), "text/plain");
        assert!(validate_mime_type("invalid").is_err());
        assert!(validate_mime_type("a/b/c").is_err());
        assert_eq!(validate_desktop_id("firefox.desktop").unwrap(), "firefox.desktop");
        assert!(validate_desktop_id("-bad.desktop").is_err());
        assert!(validate_desktop_id("bad").is_err());

        let curated: HashMap<&str, (&str, &str, &[&str])> = CURATED_MIMES
            .iter()
            .map(|&(m, l, c, e)| (m, (l, c, e)))
            .collect();
        assert_eq!(infer_category("image/avif", &curated), "Images");
        assert_eq!(infer_label("x-scheme-handler/tg", &curated), "TG Link Handler");
    }

    #[test]
    fn parses_desktop_file_and_updates_mimeapps() {
        let dir = std::env::temp_dir().join(format!("qs_helper_apps_{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let desktop = dir.join("code.desktop");
        fs::write(
            &desktop,
            "[Desktop Entry]\nType=Application\nName=Code\nExec=code %F\nMimeType=text/plain;application/json;\nTerminal=false\n",
        )
        .unwrap();
        let parsed = parse_desktop_file(&desktop, "code.desktop").unwrap();
        assert_eq!(parsed.name, "Code");
        assert_eq!(parsed.mime_types, vec!["text/plain", "application/json"]);
        assert!(!parsed.terminal);

        let mimeapps = dir.join("mimeapps.list");
        fs::write(&mimeapps, "[Default Applications]\ntext/plain=gedit.desktop\n").unwrap();
        update_mimeapps_default(&mimeapps, "text/plain", "code.desktop").unwrap();
        update_mimeapps_default(&mimeapps, "application/pdf", "okular.desktop").unwrap();
        let saved = fs::read_to_string(&mimeapps).unwrap();
        assert!(saved.contains("text/plain=code.desktop"));
        assert!(!saved.contains("gedit.desktop"));
        assert!(saved.contains("application/pdf=okular.desktop"));
        let _ = fs::remove_dir_all(&dir);
    }
}
