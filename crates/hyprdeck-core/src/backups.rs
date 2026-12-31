//! Backup creation, listing, enrichment, and atomic restoration with `flock(2)` locking.

use crate::constants::KNOWN_EDIT_FILENAMES;
use crate::env::{normalize_abspath, EnvMap};
use crate::fs_safe::{
    atomic_write_bytes, ensure_not_inside_config_dir, sha256_bytes, sha256_file, FlockGuard,
};
use chrono::Utc;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::fs;
use std::path::{Path, PathBuf};

#[derive(Debug, Clone)]
pub enum BackupError {
    General(String),
    Conflict(String),
}

impl std::fmt::Display for BackupError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            BackupError::General(s) | BackupError::Conflict(s) => f.write_str(s),
        }
    }
}

impl std::error::Error for BackupError {}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct BackupRecord {
    pub backup_path: String,
    pub created_at: String,
    pub id: String,
    pub original_path: String,
    pub sha256: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    #[serde(default)]
    pub sidecar_backup_path: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    #[serde(default)]
    pub sidecar_original_path: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    #[serde(default)]
    pub reason: Option<String>,
}

fn read_index(index_path: &Path) -> Result<Vec<BackupRecord>, BackupError> {
    if !index_path.is_file() {
        return Ok(Vec::new());
    }
    let raw = fs::read(index_path).map_err(|e| BackupError::General(e.to_string()))?;
    let text = String::from_utf8_lossy(&raw).trim().to_string();
    if text.is_empty() {
        return Ok(Vec::new());
    }
    let val: Value = serde_json::from_str(&text).map_err(|e| {
        BackupError::General(format!("Corrupt backups index ({}): {e}", index_path.display()))
    })?;
    let Value::Array(items) = val else {
        return Err(BackupError::General(format!(
            "Corrupt backups index (expected JSON list): {}",
            index_path.display()
        )));
    };
    let mut out = Vec::with_capacity(items.len());
    for item in items {
        if item.is_object() {
            if let Ok(rec) = serde_json::from_value::<BackupRecord>(item) {
                out.push(rec);
            }
        }
    }
    Ok(out)
}

fn write_index(index_path: &Path, records: &[BackupRecord]) -> Result<(), BackupError> {
    let mut payload = serde_json::to_string_pretty(records)
        .map_err(|e| BackupError::General(e.to_string()))?;
    payload.push('\n');
    atomic_write_bytes(index_path, payload.as_bytes(), None)
        .map_err(|e| BackupError::General(e.to_string()))
}

pub fn resolve_backup_record_path(backup_dir: &Path, rec: &BackupRecord) -> PathBuf {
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

pub fn resolve_sidecar_backup_path(backup_dir: &Path, rec: &BackupRecord) -> Option<String> {
    let sb = rec.sidecar_backup_path.as_deref()?;
    if sb.is_empty() {
        return None;
    }
    if sb == "none" {
        return Some("none".to_string());
    }
    let fname = Path::new(sb).file_name()?.to_string_lossy();
    let candidate = backup_dir.join("sidecar").join(fname.as_ref());
    if candidate.is_file() {
        return Some(candidate.to_string_lossy().to_string());
    }
    if Path::new(sb).is_file() {
        return Some(sb.to_string());
    }
    Some(candidate.to_string_lossy().to_string())
}

pub fn classify_backup_reason(rec: &BackupRecord) -> &'static str {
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

/// Snapshot existing sidecar file into `<backup_dir>/sidecar/`, keeping newest 20.
pub fn backup_sidecar_file(sidecar_path: &Path, backup_dir: &Path) -> Result<Option<String>, BackupError> {
    if !sidecar_path.is_file() {
        return Ok(None);
    }
    let sidecar_bdir = backup_dir.join("sidecar");
    fs::create_dir_all(&sidecar_bdir).map_err(|e| BackupError::General(e.to_string()))?;

    let data = fs::read(sidecar_path).map_err(|e| BackupError::General(e.to_string()))?;
    let shorthash = &sha256_bytes(&data)[..8];
    let ts_str = Utc::now().format("%Y%m%d-%H%M%S").to_string();

    let mut snap_name = format!("descriptions_{ts_str}_{shorthash}.json");
    let mut snap_path = sidecar_bdir.join(&snap_name);
    let mut counter = 2usize;
    while snap_path.exists() {
        snap_name = format!("descriptions_{ts_str}_{shorthash}_{counter}.json");
        snap_path = sidecar_bdir.join(&snap_name);
        counter += 1;
    }

    atomic_write_bytes(&snap_path, &data, Some(sidecar_path))
        .map_err(|e| BackupError::General(e.to_string()))?;

    // Prune: keep newest 20 snapshots
    if let Ok(rd) = fs::read_dir(&sidecar_bdir) {
        let mut entries: Vec<(std::time::SystemTime, PathBuf)> = rd
            .filter_map(|e| e.ok())
            .map(|e| e.path())
            .filter(|p| p.is_file())
            .filter_map(|p| {
                let mtime = fs::metadata(&p).ok()?.modified().ok()?;
                Some((mtime, p))
            })
            .collect();
        entries.sort_by_key(|a| std::cmp::Reverse(a.0));
        for (_, old) in entries.into_iter().skip(20) {
            let _ = fs::remove_file(old);
        }
    }

    Ok(Some(snap_path.to_string_lossy().to_string()))
}

pub fn create_backup(
    path: &Path,
    backup_dir: Option<&Path>,
    config_dir: Option<&Path>,
    env: &EnvMap,
    sidecar_path: Option<&Path>,
    reason: Option<&str>,
) -> Result<BackupRecord, BackupError> {
    let abs_path = env.expand_and_abspath(&path.to_string_lossy());
    if !abs_path.is_file() {
        return Err(BackupError::General(format!(
            "Cannot back up non-existent file: {}",
            abs_path.display()
        )));
    }

    let resolved_bdir = env.resolve_backup_dir(backup_dir);
    let cfg_to_check = config_dir
        .map(normalize_abspath)
        .unwrap_or_else(|| {
            abs_path
                .parent()
                .map(|p| p.to_path_buf())
                .unwrap_or_else(|| PathBuf::from("/"))
        });
    ensure_not_inside_config_dir(&resolved_bdir, &cfg_to_check)
        .map_err(BackupError::General)?;

    fs::create_dir_all(&resolved_bdir).map_err(|e| BackupError::General(e.to_string()))?;
    let lock_path = resolved_bdir.join("backups.lock");

    let raw_bytes = fs::read(&abs_path).map_err(|e| BackupError::General(e.to_string()))?;
    let sha256 = sha256_bytes(&raw_bytes);
    let shorthash = &sha256[..8];
    let now = Utc::now();
    let ts_str = now.format("%Y%m%d-%H%M%S").to_string();
    let created_at = now.format("%Y-%m-%dT%H:%M:%SZ").to_string();
    let basename = abs_path
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("file");

    let _guard = FlockGuard::lock_exclusive(&lock_path, false)
        .map_err(|e| BackupError::General(format!("Failed locking backups.lock: {e}")))?;

    let mut candidate_id = format!("{basename}.{ts_str}-{shorthash}");
    let mut candidate_path = resolved_bdir.join(&candidate_id);
    let mut counter = 2usize;
    while candidate_path.exists() {
        candidate_id = format!("{basename}.{ts_str}-{shorthash}-{counter}");
        candidate_path = resolved_bdir.join(&candidate_id);
        counter += 1;
    }

    atomic_write_bytes(&candidate_path, &raw_bytes, Some(&abs_path))
        .map_err(|e| BackupError::General(e.to_string()))?;

    let mut s_backup_path: Option<String> = None;
    let mut s_orig_path: Option<String> = None;
    if let Some(sp) = sidecar_path {
        let abs_sidecar = env.expand_and_abspath(&sp.to_string_lossy());
        s_orig_path = Some(abs_sidecar.to_string_lossy().to_string());
        if abs_sidecar.is_file() {
            s_backup_path = backup_sidecar_file(&abs_sidecar, &resolved_bdir)?;
        } else {
            s_backup_path = Some("none".to_string());
        }
    }

    let record = BackupRecord {
        id: candidate_id,
        original_path: abs_path.to_string_lossy().to_string(),
        backup_path: candidate_path.to_string_lossy().to_string(),
        sha256,
        created_at,
        sidecar_backup_path: s_backup_path,
        sidecar_original_path: s_orig_path,
        reason: reason.map(|s| s.to_string()),
    };

    let index_path = resolved_bdir.join("backups.json");
    let mut records = read_index(&index_path)?;
    records.push(record.clone());
    write_index(&index_path, &records)?;

    Ok(record)
}

pub fn list_backups(
    filter_path: Option<&Path>,
    backup_dir: Option<&Path>,
    env: &EnvMap,
) -> Result<Vec<BackupRecord>, BackupError> {
    let resolved_bdir = env.resolve_backup_dir(backup_dir);
    let index_path = resolved_bdir.join("backups.json");
    let records = read_index(&index_path)?;
    let Some(fp) = filter_path else {
        return Ok(records);
    };
    let abs_filter = env.expand_and_abspath(&fp.to_string_lossy());
    Ok(records
        .into_iter()
        .filter(|r| normalize_abspath(Path::new(&r.original_path)) == abs_filter)
        .collect())
}

pub fn enrich_backup_record(
    rec: &BackupRecord,
    backup_dir: &Path,
    sha_cache: &mut HashMap<String, Option<String>>,
) -> Value {
    let resolved_path = resolve_backup_record_path(backup_dir, rec);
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
        let computed = if orig.is_file() {
            sha256_file(orig).ok()
        } else {
            None
        };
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
    obj.insert(
        "resolved_backup_path".into(),
        json!(resolved_path.to_string_lossy()),
    );
    obj.insert("available".into(), json!(available));
    obj.insert("size".into(), json!(size));
    obj.insert("is_current".into(), json!(is_current));
    obj.insert("reason".into(), json!(classify_backup_reason(rec)));
    obj.insert("file_name".into(), json!(file_name));
    obj.insert("has_sidecar".into(), json!(has_sidecar));
    Value::Object(obj)
}

pub fn list_enriched_backups(
    filter_path: Option<&Path>,
    backup_dir: Option<&Path>,
    env: &EnvMap,
) -> Result<Vec<Value>, BackupError> {
    let resolved_bdir = env.resolve_backup_dir(backup_dir);
    let records = list_backups(filter_path, Some(&resolved_bdir), env)?;
    let mut sha_cache = HashMap::new();
    Ok(records
        .iter()
        .map(|r| enrich_backup_record(r, &resolved_bdir, &mut sha_cache))
        .collect())
}

pub fn restore_backup_by_id(
    backup_id: &str,
    expected_current_sha256: Option<&str>,
    force: bool,
    backup_dir: Option<&Path>,
    env: &EnvMap,
) -> Result<BackupRecord, BackupError> {
    let resolved_bdir = env.resolve_backup_dir(backup_dir);
    let records = list_backups(None, Some(&resolved_bdir), env)?;
    let target = records
        .into_iter()
        .find(|r| r.id == backup_id || r.backup_path == backup_id)
        .ok_or_else(|| BackupError::General(format!("Backup record not found: {backup_id}")))?;
    restore_backup_record(&target, expected_current_sha256, force, &resolved_bdir)
}

pub fn restore_backup_record(
    target_record: &BackupRecord,
    expected_current_sha256: Option<&str>,
    force: bool,
    resolved_bdir: &Path,
) -> Result<BackupRecord, BackupError> {
    let resolved_backup_path = resolve_backup_record_path(resolved_bdir, target_record);
    if !resolved_backup_path.is_file() {
        return Err(BackupError::General(format!(
            "Backup file is missing on disk: {}",
            resolved_backup_path.display()
        )));
    }

    let backup_bytes =
        fs::read(&resolved_backup_path).map_err(|e| BackupError::General(e.to_string()))?;
    let actual_sha = sha256_bytes(&backup_bytes);
    if actual_sha != target_record.sha256 {
        return Err(BackupError::General(format!(
            "Backup file integrity check failed for {}: expected {}, got {}",
            target_record.id, target_record.sha256, actual_sha
        )));
    }

    if !force {
        if let Some(expected_sha) = expected_current_sha256 {
            let orig = Path::new(&target_record.original_path);
            if orig.is_file() {
                let current_sha =
                    sha256_file(orig).map_err(|e| BackupError::General(e.to_string()))?;
                if current_sha != expected_sha {
                    return Err(BackupError::Conflict(format!(
                        "Refusing to restore {}: current file {} has sha256 {}, expected {} (concurrent modification).",
                        target_record.id, target_record.original_path, current_sha, expected_sha
                    )));
                }
            } else {
                return Err(BackupError::Conflict(format!(
                    "Refusing to restore {}: target file {} does not exist (expected sha256 {}).",
                    target_record.id, target_record.original_path, expected_sha
                )));
            }
        }
    }

    atomic_write_bytes(
        Path::new(&target_record.original_path),
        &backup_bytes,
        Some(&resolved_backup_path),
    )
    .map_err(|e| BackupError::General(e.to_string()))?;

    if let (Some(_), Some(ref sidecar_orig)) = (
        target_record.sidecar_backup_path.as_ref(),
        target_record.sidecar_original_path.as_ref(),
    ) {
        if let Some(resolved_sidecar) = resolve_sidecar_backup_path(resolved_bdir, target_record) {
            if resolved_sidecar == "none" {
                let p = Path::new(sidecar_orig);
                if p.is_file() {
                    let _ = fs::remove_file(p);
                }
            } else {
                let sb_path = Path::new(&resolved_sidecar);
                if sb_path.is_file() {
                    let s_bytes =
                        fs::read(sb_path).map_err(|e| BackupError::General(e.to_string()))?;
                    atomic_write_bytes(Path::new(sidecar_orig), &s_bytes, Some(sb_path))
                        .map_err(|e| BackupError::General(e.to_string()))?;
                }
            }
        }
    }

    Ok(target_record.clone())
}
