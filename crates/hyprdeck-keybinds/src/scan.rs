//! Unified Keybind Studio scan pipeline: discovery -> Lua/Hyprlang parser -> disabled binds
//! -> sidecar overrides -> conflicts -> Schema v1 `ScanDocument`.

use crate::conflicts::detect_conflicts;
use crate::describe::{apply_sidecar_overrides, resolve_sidecar_path};
use crate::disabled::scan_disabled_binds;
use crate::discovery::discover_config;
use crate::hyprlang_parser::parse_hyprlang_config;
use crate::lua_normalizer::normalize_lua_output;
use crate::lua_runner::{run_lua_recorder, WALL_TIMEOUT_SECONDS};
use crate::models::{ScanDocument, ToolInfo};
use chrono::Utc;
use hyprdeck_core::env::EnvMap;
use std::path::Path;

pub fn scan_config(
    config_dir: Option<&Path>,
    entrypoint: Option<&Path>,
    no_live: bool,
    sidecar_override: Option<&Path>,
    env: &EnvMap,
) -> Result<ScanDocument, String> {
    let disc = discover_config(config_dir, entrypoint, no_live, env)?;
    let entry_path = Path::new(&disc.environment.entrypoint);
    let cfg_path = Path::new(&disc.environment.config_dir);

    let (mut binds, unbinds, files, mut diagnostics, mut stats, complete) =
        if disc.environment.language == "lua" {
            let raw = run_lua_recorder(entry_path, cfg_path, None, WALL_TIMEOUT_SECONDS, env);
            let (b, f, d, s) = normalize_lua_output(&raw, entry_path);
            (b, Vec::new(), f, d, s, raw.complete)
        } else {
            let (b, u, f, d, s) = parse_hyprlang_config(entry_path, env);
            (b, u, f, d, s, true)
        };

    let mut all_diags = disc.diagnostics;
    all_diags.append(&mut diagnostics);

    let sidecar_path = resolve_sidecar_path(sidecar_override, env);
    stats.sidecar = apply_sidecar_overrides(&mut binds, &sidecar_path);

    let conflicts = detect_conflicts(&mut binds);
    let dup_count = conflicts.iter().filter(|c| c.kind == "duplicate").count();
    let multi_count = conflicts
        .iter()
        .filter(|c| c.kind == "multiple_actions")
        .count();
    stats.conflicts = crate::models::ConflictStats {
        total: conflicts.len(),
        duplicate: dup_count,
        multiple_actions: multi_count,
    };

    let disabled_binds = scan_disabled_binds(&files, &disc.environment.language);
    stats.disabled_binds = disabled_binds.len();

    Ok(ScanDocument {
        schema_version: 1,
        tool: ToolInfo {
            name: "hyprdeck".to_string(),
            version: env!("CARGO_PKG_VERSION").to_string(),
        },
        generated_at: Utc::now().format("%Y-%m-%dT%H:%M:%SZ").to_string(),
        environment: disc.environment,
        files,
        binds,
        unbinds,
        diagnostics: all_diags,
        stats,
        complete,
        conflicts,
        disabled_binds,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::PathBuf;

    #[test]
    fn scans_lua_and_hyprlang_fixtures() {
        let root = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
            .parent()
            .unwrap()
            .parent()
            .unwrap()
            .to_path_buf();
        let env = EnvMap::from_system();

        let lua_dir = root.join("tests/fixtures/lua_user_like");
        if lua_dir.is_dir() {
            let doc = scan_config(Some(&lua_dir), None, true, None, &env).unwrap();
            assert_eq!(doc.environment.language, "lua");
            assert!(doc.complete);
            assert!(!doc.binds.is_empty());
        }

        let conf_dir = root.join("tests/fixtures/hyprlang_user_like");
        if conf_dir.is_dir() {
            let doc = scan_config(Some(&conf_dir), None, true, None, &env).unwrap();
            assert_eq!(doc.environment.language, "hyprlang");
            assert!(doc.complete);
            assert!(!doc.binds.is_empty());
        }
    }
}
