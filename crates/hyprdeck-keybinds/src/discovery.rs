//! Configuration directory and entrypoint discovery for HyprDeck.

use hyprdeck_core::env::{normalize_abspath, EnvMap};
use hyprdeck_core::fs_safe::sha256_bytes;
use hyprdeck_core::live_cmd::run_live_cmd;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::fs;
use std::path::{Path, PathBuf};
use std::time::Duration;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ShadowedFile {
    pub path: String,
    pub reason: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct EnvironmentInfo {
    pub config_dir: String,
    pub entrypoint: String,
    pub entrypoint_source: String,
    pub language: String,
    pub detected_by: String,
    pub shadowed: Vec<ShadowedFile>,
    pub hyprland_version: Option<String>,
    /// Preserved for `bindings.schema.json` v1 compatibility (`additionalProperties: false`).
    pub python: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct FileRecord {
    pub path: String,
    pub real_path: String,
    pub role: String,
    pub sha256: String,
    pub line_count: usize,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Diagnostic {
    pub level: String,
    pub code: String,
    pub message: String,
    pub file: Option<String>,
    pub line: Option<usize>,
}

#[derive(Debug, Clone)]
pub struct DiscoveryResult {
    pub environment: EnvironmentInfo,
    pub entrypoint_record: FileRecord,
    pub diagnostics: Vec<Diagnostic>,
    pub live_binds: Option<Vec<Value>>,
}

pub fn resolve_default_config_dir(env: &EnvMap) -> PathBuf {
    normalize_abspath(&env.config_base().join("hypr"))
}

pub fn build_file_record(path: &Path, role: &str) -> Result<FileRecord, String> {
    let abs_path = normalize_abspath(path);
    let real_path = fs::canonicalize(&abs_path).unwrap_or_else(|_| abs_path.clone());
    let raw = fs::read(&abs_path)
        .map_err(|e| format!("Failed reading {}: {e}", abs_path.display()))?;
    let sha256 = sha256_bytes(&raw);
    let text = String::from_utf8_lossy(&raw);
    let line_count = text.lines().count();
    Ok(FileRecord {
        path: abs_path.to_string_lossy().to_string(),
        real_path: real_path.to_string_lossy().to_string(),
        role: role.to_string(),
        sha256,
        line_count,
    })
}

pub fn probe_hyprctl_version() -> Option<String> {
    let res = run_live_cmd(&["hyprctl", "version", "-j"], Duration::from_secs(3), None);
    if !res.ok || res.out.trim().is_empty() {
        return None;
    }
    let val: Value = serde_json::from_str(&res.out).ok()?;
    let obj = val.as_object()?;
    let tag = obj
        .get("tag")
        .or_else(|| obj.get("version"))
        .and_then(|v| v.as_str())
        .filter(|s| !s.is_empty());
    let commit = obj
        .get("commit")
        .and_then(|v| v.as_str())
        .filter(|s| !s.is_empty());
    if let (Some(t), Some(c)) = (tag, commit) {
        let short: String = c.chars().take(8).collect();
        return Some(format!("{t} ({short})"));
    }
    if let Some(t) = tag {
        return Some(t.to_string());
    }
    obj.get("branch")
        .and_then(|v| v.as_str())
        .filter(|s| !s.is_empty())
        .map(|s| s.to_string())
}

pub fn probe_hyprctl_binds() -> Option<Vec<Value>> {
    let res = run_live_cmd(&["hyprctl", "binds", "-j"], Duration::from_secs(3), None);
    if !res.ok || res.out.trim().is_empty() {
        return None;
    }
    let val: Value = serde_json::from_str(&res.out).ok()?;
    let arr = val.as_array()?;
    Some(
        arr.iter()
            .filter(|b| {
                b.is_object()
                    && b.get("submap").and_then(|s| s.as_str()) != Some("hks_record")
            })
            .cloned()
            .collect(),
    )
}

pub fn detect_live_language(live_binds: &[Value]) -> &'static str {
    for entry in live_binds {
        if let Some(dsp) = entry.get("dispatcher").and_then(|v| v.as_str()) {
            if dsp.starts_with("HL.Dispatcher(") {
                return "lua";
            }
        }
    }
    "hyprlang"
}

pub fn discover_config(
    config_dir: Option<&Path>,
    entrypoint: Option<&Path>,
    no_live: bool,
    env: &EnvMap,
) -> Result<DiscoveryResult, String> {
    let mut diagnostics: Vec<Diagnostic> = Vec::new();
    let mut shadowed: Vec<ShadowedFile> = Vec::new();

    let (resolved_dir, resolved_entry, language, entrypoint_source) = if let Some(ep) = entrypoint {
        let exp_entry = env.expand_tilde(&ep.to_string_lossy());
        let (r_dir, r_entry) = if let Some(cd) = config_dir {
            let rd = env.expand_and_abspath(&cd.to_string_lossy());
            let re = if !exp_entry.is_absolute() && !exp_entry.exists() {
                normalize_abspath(&rd.join(&exp_entry))
            } else {
                normalize_abspath(&exp_entry)
            };
            (rd, re)
        } else {
            let re = normalize_abspath(&exp_entry);
            let rd = re
                .parent()
                .map(|p| p.to_path_buf())
                .unwrap_or_else(|| PathBuf::from("/"));
            (rd, re)
        };
        if !r_dir.is_dir() {
            return Err(format!(
                "Configuration directory does not exist: {}",
                r_dir.display()
            ));
        }
        if !r_entry.is_file() {
            return Err(format!(
                "Entrypoint file does not exist: {}",
                r_entry.display()
            ));
        }
        let lang = if r_entry.to_string_lossy().ends_with(".lua") {
            "lua"
        } else {
            "hyprlang"
        };
        let lua_def = r_dir.join("hyprland.lua");
        let conf_def = r_dir.join("hyprland.conf");
        if r_entry == lua_def && conf_def.is_file() {
            shadowed.push(ShadowedFile {
                path: conf_def.to_string_lossy().to_string(),
                reason: "hyprland.lua takes precedence over hyprland.conf".to_string(),
            });
        } else if r_entry == conf_def && lua_def.is_file() {
            shadowed.push(ShadowedFile {
                path: lua_def.to_string_lossy().to_string(),
                reason: "explicit --entrypoint selected hyprland.conf over hyprland.lua"
                    .to_string(),
            });
        }
        (r_dir, r_entry, lang, "explicit")
    } else if let Some(cd) = config_dir.filter(|p| env.expand_tilde(&p.to_string_lossy()).is_file()) {
        let r_entry = env.expand_and_abspath(&cd.to_string_lossy());
        let r_dir = r_entry
            .parent()
            .map(|p| p.to_path_buf())
            .unwrap_or_else(|| PathBuf::from("/"));
        let lang = if r_entry.to_string_lossy().ends_with(".lua") {
            "lua"
        } else {
            "hyprlang"
        };
        let lua_def = r_dir.join("hyprland.lua");
        let conf_def = r_dir.join("hyprland.conf");
        if r_entry == lua_def && conf_def.is_file() {
            shadowed.push(ShadowedFile {
                path: conf_def.to_string_lossy().to_string(),
                reason: "hyprland.lua takes precedence over hyprland.conf".to_string(),
            });
        } else if r_entry == conf_def && lua_def.is_file() {
            shadowed.push(ShadowedFile {
                path: lua_def.to_string_lossy().to_string(),
                reason: "explicit entrypoint selected hyprland.conf over hyprland.lua".to_string(),
            });
        }
        (r_dir, r_entry, lang, "explicit")
    } else {
        let r_dir = match config_dir {
            Some(cd) => env.expand_and_abspath(&cd.to_string_lossy()),
            None => resolve_default_config_dir(env),
        };
        if !r_dir.is_dir() {
            return Err(format!(
                "Configuration directory does not exist: {}",
                r_dir.display()
            ));
        }
        let lua_cand = r_dir.join("hyprland.lua");
        let conf_cand = r_dir.join("hyprland.conf");
        if lua_cand.is_file() {
            if conf_cand.is_file() {
                shadowed.push(ShadowedFile {
                    path: conf_cand.to_string_lossy().to_string(),
                    reason: "hyprland.lua takes precedence over hyprland.conf".to_string(),
                });
            }
            (r_dir, lua_cand, "lua", "auto")
        } else if conf_cand.is_file() {
            (r_dir, conf_cand, "hyprlang", "auto")
        } else {
            return Err(format!(
                "Neither hyprland.lua nor hyprland.conf found in {}",
                r_dir.display()
            ));
        }
    };

    let mut detected_by = "file-precedence".to_string();
    let mut hypr_version = None;
    let mut live_binds = None;

    if !no_live {
        hypr_version = probe_hyprctl_version();
        live_binds = probe_hyprctl_binds();
    }

    if let Some(ref lb) = live_binds {
        let live_lang = detect_live_language(lb);
        if live_lang == language {
            detected_by = "live-hyprctl".to_string();
        } else if entrypoint_source == "auto" {
            diagnostics.push(Diagnostic {
                level: "warning".to_string(),
                code: "entrypoint_live_mismatch".to_string(),
                message: format!(
                    "File precedence selected {language} ({}), but live hyprctl binds indicate {live_lang} is currently active.",
                    resolved_entry
                        .file_name()
                        .and_then(|s| s.to_str())
                        .unwrap_or("")
                ),
                file: Some(resolved_entry.to_string_lossy().to_string()),
                line: Some(1),
            });
        }
    }

    let entrypoint_record = build_file_record(&resolved_entry, "entrypoint")?;
    let environment = EnvironmentInfo {
        config_dir: resolved_dir.to_string_lossy().to_string(),
        entrypoint: resolved_entry.to_string_lossy().to_string(),
        entrypoint_source: entrypoint_source.to_string(),
        language: language.to_string(),
        detected_by,
        shadowed,
        hyprland_version: hypr_version,
        python: "rust/hyprdeck".to_string(),
    };

    Ok(DiscoveryResult {
        environment,
        entrypoint_record,
        diagnostics,
        live_binds,
    })
}
