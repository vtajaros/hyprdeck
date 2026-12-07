use crate::util::{env_hyprdeck, expand_tilde, hex_lower, xdg_data_home};
use serde::Deserialize;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::collections::HashMap;
use std::fs;
use std::io::Read;
use std::path::{Path, PathBuf};

const LEGACY_STATE_DIR_NAME: &str = "hks";

const KNOWN_EDIT_FILENAMES: &[&str] = &[
    "hyprland.lua",
    "hks-overrides.lua",
    "hypridle.conf",
    "qt6ct.conf",
    "settings.ini",
];

#[derive(Debug, Deserialize)]
struct BackupRecord {
    id: String,
    original_path: String,
    backup_path: String,
    sha256: String,
    created_at: String,
    #[serde(default)]
    sidecar_backup_path: Option<String>,
    #[serde(default)]
    sidecar_original_path: Option<String>,
    #[serde(default)]
    reason: Option<String>,
}

pub fn resolve_data_app_dir() -> PathBuf {
    let base = xdg_data_home();
    let new_dir = base.join("hyprdeck");
    let old_dir = base.join(LEGACY_STATE_DIR_NAME);
    if new_dir.exists() {
        return new_dir;
    }
    if old_dir.exists() {
        return old_dir;
    }
    new_dir
}

pub fn resolve_backup_dir() -> PathBuf {
    if let Some(override_dir) = env_hyprdeck("BACKUP_DIR") {
        return expand_tilde(&override_dir);
    }
    resolve_data_app_dir().join("backups")
}

fn sha256_file(path: &Path) -> Option<String> {
    let mut f = fs::File::open(path).ok()?;
    let mut hasher = Sha256::new();
    let mut buf = [0u8; 65536];
    loop {
        let n = f.read(&mut buf).ok()?;
        if n == 0 {
            break;
        }
        hasher.update(&buf[..n]);
    }
    Some(hex_lower(&hasher.finalize()))
}

fn resolve_backup_record_path(backup_dir: &Path, rec: &BackupRecord) -> PathBuf {
    let candidate = backup_dir.join(&rec.id);
    if candidate.is_file() {
        return candidate;
    }
    if !rec.backup_path.is_empty() {
        let stored = PathBuf::from(&rec.backup_path);
        if stored.is_file() {
            return stored;
        }
    }
    if !rec.id.is_empty() {
        candidate
    } else {
        PathBuf::from(&rec.backup_path)
    }
}

fn classify_reason(rec: &BackupRecord) -> &'static str {
    if let Some(ref r) = rec.reason {
        match r.as_str() {
            "edit" => return "edit",
            "pre-restore" => return "pre-restore",
            "other" => return "other",
            _ => {}
        }
    }
    let base = Path::new(&rec.original_path)
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("");
    if rec.sidecar_backup_path.is_some() || KNOWN_EDIT_FILENAMES.contains(&base) {
        "edit"
    } else {
        "other"
    }
}

pub fn list_enriched_backups_in(backup_dir: &Path) -> Result<Vec<Value>, String> {
    let index_path = backup_dir.join("backups.json");
    if !index_path.is_file() {
        return Ok(Vec::new());
    }
    let raw = fs::read_to_string(&index_path).map_err(|e| e.to_string())?;
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Ok(Vec::new());
    }
    let val: Value = serde_json::from_str(trimmed)
        .map_err(|e| format!("Corrupt backups index ({}): {e}", index_path.to_string_lossy()))?;
    let Value::Array(items) = val else {
        return Err(format!(
            "Corrupt backups index (expected JSON list): {}",
            index_path.to_string_lossy()
        ));
    };

    let mut sha_cache: HashMap<String, Option<String>> = HashMap::new();
    let mut out = Vec::with_capacity(items.len());

    for item in items {
        if !item.is_object() {
            continue;
        }
        let rec: BackupRecord = match serde_json::from_value(item) {
            Ok(r) => r,
            Err(_) => continue,
        };
        let resolved_path = resolve_backup_record_path(backup_dir, &rec);
        let meta = fs::metadata(&resolved_path).ok();
        let available = meta.as_ref().map(|m| m.is_file()).unwrap_or(false);
        let size = if available {
            meta.map(|m| m.len()).unwrap_or(0)
        } else {
            0
        };

        let curr_sha = if let Some(cached) = sha_cache.get(&rec.original_path) {
            cached.clone()
        } else {
            let orig = Path::new(&rec.original_path);
            let computed = if orig.is_file() { sha256_file(orig) } else { None };
            sha_cache.insert(rec.original_path.clone(), computed.clone());
            computed
        };

        let is_current = available && curr_sha.as_deref() == Some(rec.sha256.as_str());
        let file_name = Path::new(&rec.original_path)
            .file_name()
            .and_then(|s| s.to_str())
            .unwrap_or("")
            .to_string();
        let has_sidecar = rec
            .sidecar_backup_path
            .as_deref()
            .map(|s| !s.is_empty() && s != "none")
            .unwrap_or(false);

        let mut obj = serde_json::Map::new();
        obj.insert("backup_path".into(), json!(rec.backup_path));
        obj.insert("created_at".into(), json!(rec.created_at));
        obj.insert("id".into(), json!(rec.id));
        obj.insert("original_path".into(), json!(rec.original_path));
        obj.insert("sha256".into(), json!(rec.sha256));
        if let Some(ref sb) = rec.sidecar_backup_path {
            obj.insert("sidecar_backup_path".into(), json!(sb));
        }
        if let Some(ref so) = rec.sidecar_original_path {
            obj.insert("sidecar_original_path".into(), json!(so));
        }
        obj.insert("resolved_backup_path".into(), json!(resolved_path.to_string_lossy()));
        obj.insert("available".into(), json!(available));
        obj.insert("size".into(), json!(size));
        obj.insert("is_current".into(), json!(is_current));
        obj.insert("reason".into(), json!(classify_reason(&rec)));
        obj.insert("file_name".into(), json!(file_name));
        obj.insert("has_sidecar".into(), json!(has_sidecar));
        out.push(Value::Object(obj));
    }

    Ok(out)
}

pub fn cmd_backups(args: &[String]) -> i32 {
    let sub = args.first().map(|s| s.as_str()).unwrap_or("list");
    if sub != "list" {
        eprintln!("Usage: hyprdeck-qs-helper backups list");
        return 2;
    }
    let backup_dir = resolve_backup_dir();
    match list_enriched_backups_in(&backup_dir) {
        Ok(backups) => {
            println!("{}", json!({"ok": true, "backups": backups}));
            0
        }
        Err(err) => {
            println!("{}", json!({"ok": false, "backups": [], "error": err}));
            1
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn enriches_backups_and_detects_is_current() {
        let dir = std::env::temp_dir().join(format!("qs_helper_backups_{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();

        let orig = dir.join("hyprland.lua");
        fs::write(&orig, b"hl.bind({})\n").unwrap();
        let sha = sha256_file(&orig).unwrap();

        let bak_id = "hyprland.lua.20261206-120000";
        fs::write(dir.join(bak_id), b"hl.bind({})\n").unwrap();

        let index = json!([
            {
                "id": bak_id,
                "original_path": orig.to_string_lossy(),
                "backup_path": dir.join(bak_id).to_string_lossy(),
                "sha256": sha,
                "created_at": "2026-12-06T12:00:00Z"
            },
            {
                "id": "missing.bak",
                "original_path": dir.join("other.conf").to_string_lossy(),
                "backup_path": dir.join("missing.bak").to_string_lossy(),
                "sha256": "deadbeef",
                "created_at": "2026-12-06T11:00:00Z",
                "reason": "pre-restore"
            }
        ]);
        fs::write(dir.join("backups.json"), serde_json::to_string(&index).unwrap()).unwrap();

        let list = list_enriched_backups_in(&dir).unwrap();
        assert_eq!(list.len(), 2);
        assert_eq!(list[0]["available"], true);
        assert_eq!(list[0]["is_current"], true);
        assert_eq!(list[0]["reason"], "edit");
        assert_eq!(list[0]["file_name"], "hyprland.lua");
        assert_eq!(list[1]["available"], false);
        assert_eq!(list[1]["is_current"], false);
        assert_eq!(list[1]["reason"], "pre-restore");

        let _ = fs::remove_dir_all(&dir);
    }
}
