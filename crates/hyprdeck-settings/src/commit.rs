//! Transactional commit and reset for Hyprland System Settings (`hks-overrides.lua`).

use crate::catalog::{catalog, catalog_by_id};
use crate::preview::{build_nested_config, validate_changes};
use crate::state::extract_overrides_map;
use hyprdeck_core::constants::OVERRIDES_FILENAME;
use hyprdeck_core::env::{normalize_abspath, EnvMap};
use hyprdeck_core::include_block::has_include;
use hyprdeck_core::overrides::{remove_section, render_config_call, replace_section};
use hyprdeck_core::transaction::{apply_managed_change, ManagedChangeOpts, TransactionResult};
use serde_json::{Map, Value};
use std::collections::HashMap;
use std::fs;
use std::path::Path;

fn check_include_installed(entrypoint: &Path) -> Option<String> {
    let abs_entry = normalize_abspath(entrypoint);
    if !abs_entry.to_string_lossy().to_lowercase().ends_with(".lua") {
        return Some(format!(
            "Settings overrides require a Lua (.lua) entrypoint, got: {}",
            abs_entry.display()
        ));
    }
    if !abs_entry.is_file() {
        return Some(format!("Entrypoint does not exist: {}", abs_entry.display()));
    }
    match fs::read_to_string(&abs_entry).and_then(|s| {
        has_include(&s).map_err(|e| std::io::Error::new(std::io::ErrorKind::InvalidData, e))
    }) {
        Ok(true) => None,
        Ok(false) => Some(
            "Overrides include block is not installed in hyprland.lua. Run `hyprdeck-cli overrides install-include --apply --scan-sha256 <sha>` first."
                .to_string(),
        ),
        Err(e) => Some(format!("Malformed include block in {}: {e}", abs_entry.display())),
    }
}

fn render_overrides_document(
    existing_text: Option<&str>,
    merged: &HashMap<String, Value>,
) -> Result<String, String> {
    let by_id = catalog_by_id();
    let mut doc = existing_text.map(|s| s.to_string());
    for sec in ["appearance", "desktop", "input"] {
        let sec_vals: HashMap<String, Value> = merged
            .iter()
            .filter(|(k, _)| by_id.get(*k).map(|s| s.section == sec).unwrap_or(false))
            .map(|(k, v)| (k.clone(), v.clone()))
            .collect();
        if !sec_vals.is_empty() {
            let body = render_config_call(&build_nested_config(&sec_vals))?;
            doc = Some(replace_section(doc.as_deref(), sec, &body)?);
        } else if let Some(ref cur) = doc {
            doc = Some(remove_section(cur, sec)?);
        }
    }
    Ok(doc.unwrap_or_default())
}

#[allow(clippy::too_many_arguments)]
pub fn commit_settings(
    changes: &Map<String, Value>,
    resets: &[String],
    config_dir: &Path,
    entrypoint: &Path,
    expected_sha256: &str,
    reload_mode: &str,
    backup_dir: Option<&Path>,
    env: &EnvMap,
    dry_run: bool,
) -> TransactionResult {
    let abs_cfg = normalize_abspath(config_dir);
    let abs_entry = normalize_abspath(entrypoint);
    let ov_path = abs_cfg.join(OVERRIDES_FILENAME);

    if let Some(err) = check_include_installed(&abs_entry) {
        return TransactionResult::err(&ov_path, reload_mode, err);
    }

    let validated = match validate_changes(changes) {
        Ok(v) => v,
        Err(e) => return TransactionResult::err(&ov_path, reload_mode, e),
    };

    let mut existing_text: Option<String> = None;
    let mut existing_map: HashMap<String, Value> = HashMap::new();
    if ov_path.is_file() {
        match fs::read_to_string(&ov_path) {
            Ok(txt) => {
                match extract_overrides_map(&txt) {
                    Ok(m) => {
                        existing_map = m;
                        existing_text = Some(txt);
                    }
                    Err(e) => {
                        return TransactionResult::err(
                            &ov_path,
                            reload_mode,
                            format!("Malformed overrides file: {e}"),
                        );
                    }
                }
            }
            Err(e) => return TransactionResult::err(&ov_path, reload_mode, e.to_string()),
        }
    }

    let mut merged = existing_map;
    for opt_id in resets {
        merged.remove(opt_id);
    }
    for (k, v) in validated {
        merged.insert(k, v);
    }

    let new_text = match render_overrides_document(existing_text.as_deref(), &merged) {
        Ok(t) => t,
        Err(e) => return TransactionResult::err(&ov_path, reload_mode, e),
    };

    apply_managed_change(&ManagedChangeOpts {
        target_path: &ov_path,
        new_bytes: new_text.as_bytes(),
        expected_sha256,
        config_dir: &abs_cfg,
        entrypoint: &abs_entry,
        reload_mode,
        verify: true,
        backup_dir,
        env,
        dry_run,
    })
}

#[allow(clippy::too_many_arguments)]
pub fn reset_settings(
    section: Option<&str>,
    option_id: Option<&str>,
    config_dir: &Path,
    entrypoint: &Path,
    expected_sha256: &str,
    reload_mode: &str,
    backup_dir: Option<&Path>,
    env: &EnvMap,
    dry_run: bool,
) -> TransactionResult {
    let ov_path = normalize_abspath(config_dir).join(OVERRIDES_FILENAME);
    let resets: Vec<String> = if let Some(oid) = option_id {
        if !catalog_by_id().contains_key(oid) {
            return TransactionResult::err(
                &ov_path,
                reload_mode,
                format!("Unknown option id: {oid:?}"),
            );
        }
        vec![oid.to_string()]
    } else if let Some(sec) = section {
        if !["appearance", "desktop", "input"].contains(&sec) {
            return TransactionResult::err(
                &ov_path,
                reload_mode,
                format!("Unknown section: {sec:?}"),
            );
        }
        catalog()
            .iter()
            .filter(|o| o.section == sec)
            .map(|o| o.id.clone())
            .collect()
    } else {
        catalog().iter().map(|o| o.id.clone()).collect()
    };

    commit_settings(
        &Map::new(),
        &resets,
        config_dir,
        entrypoint,
        expected_sha256,
        reload_mode,
        backup_dir,
        env,
        dry_run,
    )
}
