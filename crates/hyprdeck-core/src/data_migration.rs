//! Atomic XDG data/config migration (hks -> hyprdeck).

use crate::constants::{
    ACTIVE_GUARD_FILENAME, LEGACY_STATE_DIR_NAME, REVERT_GUARD_SUBDIR, STATE_DIR_NAME,
};
use crate::env::EnvMap;
use crate::fs_safe::{pid_alive, sha256_file};
use serde_json::{json, Value};
use std::collections::BTreeMap;
use std::fs;
use std::os::unix::fs::symlink;
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

fn snapshot_tree(root: &Path) -> BTreeMap<String, String> {
    let mut out = BTreeMap::new();
    if !root.is_dir() {
        return out;
    }
    fn walk(base: &Path, cur: &Path, out: &mut BTreeMap<String, String>) {
        let Ok(rd) = fs::read_dir(cur) else { return };
        let mut entries: Vec<_> = rd.filter_map(|e| e.ok()).collect();
        entries.sort_by_key(|e| e.file_name());
        for entry in entries {
            let path = entry.path();
            let rel = path
                .strip_prefix(base)
                .unwrap_or(&path)
                .to_string_lossy()
                .to_string();
            let Ok(meta) = fs::symlink_metadata(&path) else {
                continue;
            };
            if meta.file_type().is_symlink() {
                if let Ok(target) = fs::read_link(&path) {
                    out.insert(rel, format!("symlink:{}", target.to_string_lossy()));
                }
            } else if meta.is_dir() {
                walk(base, &path, out);
            } else if meta.is_file() {
                if let Ok(h) = sha256_file(&path) {
                    out.insert(rel, h);
                }
            }
        }
    }
    walk(root, root, &mut out);
    out
}

pub fn migrate_data(apply: bool, env: &EnvMap) -> Value {
    let cfg_base = env.config_base();
    let data_base = env.data_base();
    let now_epoch = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs_f64())
        .unwrap_or(0.0);

    for data_dir in [
        data_base.join(LEGACY_STATE_DIR_NAME),
        data_base.join(STATE_DIR_NAME),
    ] {
        let guard_file = data_dir
            .join(REVERT_GUARD_SUBDIR)
            .join(ACTIVE_GUARD_FILENAME);
        if guard_file.exists() {
            let mut stale = false;
            if let Ok(raw) = fs::read_to_string(&guard_file) {
                if let Ok(v) = serde_json::from_str::<Value>(&raw) {
                    let pid = v.get("pid").and_then(|x| x.as_i64()).unwrap_or(0) as i32;
                    let dl = v
                        .get("deadline_epoch")
                        .and_then(|x| x.as_f64())
                        .unwrap_or(0.0);
                    if pid > 1 && !pid_alive(pid) && (dl <= 0.0 || now_epoch > dl + 5.0) {
                        stale = true;
                    }
                }
            }
            if stale {
                let _ = fs::remove_file(&guard_file);
                continue;
            }
            return json!({
                "ok": false,
                "applied": false,
                "error": format!("Pending revert-guard state detected ({}); resolve or cancel before migrating.", guard_file.display()),
                "pairs": [],
                "undo_commands": [],
            });
        }
    }

    let candidates = [
        (
            "config",
            cfg_base.join(LEGACY_STATE_DIR_NAME),
            cfg_base.join(STATE_DIR_NAME),
        ),
        (
            "data",
            data_base.join(LEGACY_STATE_DIR_NAME),
            data_base.join(STATE_DIR_NAME),
        ),
    ];

    let sh_quote = |p: &Path| -> String {
        let s = p.to_string_lossy();
        format!("'{}'", s.replace('\'', "'\\''"))
    };

    let mut pairs = Vec::new();
    let mut undo_commands = Vec::new();
    type MigrationItem<'a> = (&'a str, PathBuf, PathBuf, bool, BTreeMap<String, String>);
    let mut to_migrate: Vec<MigrationItem<'_>> = Vec::new();

    // Phase 1: validate ALL candidate pairs before performing any filesystem mutation.
    for (kind, old_p, new_p) in candidates {
        let old_meta = fs::symlink_metadata(&old_p).ok();
        let new_meta = fs::symlink_metadata(&new_p).ok();
        let old_is_link = old_meta
            .as_ref()
            .map(|m| m.file_type().is_symlink())
            .unwrap_or(false);
        let new_is_link = new_meta
            .as_ref()
            .map(|m| m.file_type().is_symlink())
            .unwrap_or(false);
        let old_exists = old_meta.is_some();
        let new_exists = new_meta.is_some();

        if old_is_link && new_exists {
            if let (Ok(ro), Ok(rn)) = (fs::canonicalize(&old_p), fs::canonicalize(&new_p)) {
                if ro == rn {
                    pairs.push(json!({
                        "kind": kind,
                        "source": old_p.to_string_lossy(),
                        "destination": new_p.to_string_lossy(),
                        "status": "already_migrated",
                        "files": snapshot_tree(&new_p),
                    }));
                    continue;
                }
            }
        }
        if old_is_link {
            return json!({
                "ok": false,
                "applied": false,
                "error": format!("Refusing to migrate symlink source: {}", old_p.display()),
                "pairs": pairs,
                "undo_commands": [],
            });
        }
        if new_is_link {
            return json!({
                "ok": false,
                "applied": false,
                "error": format!("Refusing to overwrite symlink destination: {}", new_p.display()),
                "pairs": pairs,
                "undo_commands": [],
            });
        }
        if new_exists && !old_exists {
            pairs.push(json!({
                "kind": kind,
                "source": old_p.to_string_lossy(),
                "destination": new_p.to_string_lossy(),
                "status": "already_new",
                "files": snapshot_tree(&new_p),
            }));
            continue;
        }
        if !old_exists && !new_exists {
            pairs.push(json!({
                "kind": kind,
                "source": old_p.to_string_lossy(),
                "destination": new_p.to_string_lossy(),
                "status": "absent",
                "files": {},
            }));
            continue;
        }
        let mut remove_empty_dest = false;
        if old_exists && new_exists {
            let is_empty_dir = new_p.is_dir()
                && fs::read_dir(&new_p)
                    .map(|mut rd| rd.next().is_none())
                    .unwrap_or(false);
            if is_empty_dir {
                remove_empty_dest = true;
            } else {
                return json!({
                    "ok": false,
                    "applied": false,
                    "error": format!("Both legacy ({}) and new ({}) directories exist; resolve manually.", old_p.display(), new_p.display()),
                    "pairs": pairs,
                    "undo_commands": [],
                });
            }
        }

        let files_before = snapshot_tree(&old_p);
        undo_commands.push(format!(
            "rm -f {} && mv {} {}",
            sh_quote(&old_p),
            sh_quote(&new_p),
            sh_quote(&old_p)
        ));
        to_migrate.push((kind, old_p, new_p, remove_empty_dest, files_before));
    }

    let any_pending = !to_migrate.is_empty();

    // Phase 2: apply validated migrations (or report dry-run).
    for (kind, old_p, new_p, remove_empty_dest, files_before) in to_migrate {
        if apply {
            if remove_empty_dest {
                if let Err(e) = fs::remove_dir(&new_p) {
                    return json!({
                        "ok": false,
                        "applied": false,
                        "error": format!("Failed removing empty destination {}: {e}", new_p.display()),
                        "pairs": pairs,
                        "undo_commands": undo_commands,
                    });
                }
            }
            if let Err(e) = fs::rename(&old_p, &new_p) {
                return json!({
                    "ok": false,
                    "applied": false,
                    "error": format!("Failed renaming {} -> {}: {e}", old_p.display(), new_p.display()),
                    "pairs": pairs,
                    "undo_commands": undo_commands,
                });
            }
            let files_after = snapshot_tree(&new_p);
            if files_before != files_after {
                return json!({
                    "ok": false,
                    "applied": false,
                    "error": format!("Post-rename SHA-256 verification failed for {}", new_p.display()),
                    "pairs": pairs,
                    "undo_commands": undo_commands,
                });
            }
            if let Err(e) = symlink(&new_p, &old_p) {
                return json!({
                    "ok": false,
                    "applied": false,
                    "error": format!("Migrated {} -> {}, but failed creating compatibility symlink: {e}", old_p.display(), new_p.display()),
                    "pairs": pairs,
                    "undo_commands": undo_commands,
                });
            }
            pairs.push(json!({
                "kind": kind,
                "source": old_p.to_string_lossy(),
                "destination": new_p.to_string_lossy(),
                "status": "migrated",
                "files": files_after,
            }));
        } else {
            pairs.push(json!({
                "kind": kind,
                "source": old_p.to_string_lossy(),
                "destination": new_p.to_string_lossy(),
                "status": "would_migrate",
                "files": files_before,
            }));
        }
    }

    json!({
        "ok": true,
        "applied": apply && any_pending,
        "pending": any_pending,
        "pairs": pairs,
        "undo_commands": undo_commands,
    })
}
