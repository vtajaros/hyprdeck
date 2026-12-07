//! Environment variable resolution (HYPRDECK_* > HKS_* > default), XDG directories,
//! and debug-isolation companion paths.

use crate::constants::{LEGACY_STATE_DIR_NAME, REVERT_GUARD_SUBDIR, STATE_DIR_NAME};
use crate::fs_safe::sha256_bytes;
use std::collections::HashMap;
use std::env;
use std::path::{Component, Path, PathBuf};

/// Injectable environment map for deterministic unit testing.
#[derive(Debug, Clone)]
pub struct EnvMap {
    vars: HashMap<String, String>,
}

impl EnvMap {
    pub fn from_system() -> Self {
        Self {
            vars: env::vars().collect(),
        }
    }

    pub fn from_map(vars: HashMap<String, String>) -> Self {
        Self { vars }
    }

    pub fn get_raw(&self, key: &str) -> Option<&str> {
        self.vars.get(key).map(|s| s.as_str())
    }

    pub fn set(&mut self, key: impl Into<String>, val: impl Into<String>) {
        self.vars.insert(key.into(), val.into());
    }

    pub fn as_map(&self) -> &HashMap<String, String> {
        &self.vars
    }

    /// Return HYPRDECK_<suffix> if non-empty, else HKS_<suffix>, else None.
    pub fn get_hyprdeck(&self, suffix: &str) -> Option<String> {
        for prefix in ["HYPRDECK_", "HKS_"] {
            let key = format!("{prefix}{suffix}");
            if let Some(raw) = self.vars.get(&key) {
                let trimmed = raw.trim();
                if !trimmed.is_empty() {
                    return Some(trimmed.to_string());
                }
            }
        }
        None
    }

    pub fn get_hyprdeck_flag(&self, suffix: &str, default: bool) -> bool {
        match self.get_hyprdeck(suffix).as_deref() {
            Some("1") => true,
            Some("0") => false,
            _ => default,
        }
    }

    pub fn home_dir(&self) -> PathBuf {
        if let Some(h) = self.vars.get("HOME").map(|s| s.trim()).filter(|s| !s.is_empty()) {
            return normalize_abspath(Path::new(h));
        }
        if let Some(u) = self.vars.get("USER").map(|s| s.trim()).filter(|s| !s.is_empty()) {
            return PathBuf::from("/home").join(u);
        }
        env::current_dir().unwrap_or_else(|_| PathBuf::from("."))
    }

    pub fn expand_tilde(&self, raw: &str) -> PathBuf {
        let trimmed = raw.trim();
        if trimmed == "~" {
            return self.home_dir();
        }
        if let Some(rest) = trimmed.strip_prefix("~/") {
            return self.home_dir().join(rest);
        }
        PathBuf::from(trimmed)
    }

    pub fn expand_and_abspath(&self, raw: &str) -> PathBuf {
        normalize_abspath(&self.expand_tilde(raw))
    }

    pub fn config_base(&self) -> PathBuf {
        if let Some(xdg) = self
            .vars
            .get("XDG_CONFIG_HOME")
            .map(|s| s.trim())
            .filter(|s| !s.is_empty())
        {
            return self.expand_and_abspath(xdg);
        }
        self.home_dir().join(".config")
    }

    pub fn data_base(&self) -> PathBuf {
        if let Some(xdg) = self
            .vars
            .get("XDG_DATA_HOME")
            .map(|s| s.trim())
            .filter(|s| !s.is_empty())
        {
            return self.expand_and_abspath(xdg);
        }
        self.home_dir().join(".local").join("share")
    }

    /// Resolve HyprDeck config dir: new if exists > legacy if exists > new default.
    pub fn resolve_config_app_dir(&self) -> PathBuf {
        let base = self.config_base();
        let new_dir = base.join(STATE_DIR_NAME);
        let old_dir = base.join(LEGACY_STATE_DIR_NAME);
        if new_dir.exists() {
            return normalize_abspath(&new_dir);
        }
        if old_dir.exists() {
            return normalize_abspath(&old_dir);
        }
        normalize_abspath(&new_dir)
    }

    /// Resolve HyprDeck data dir: new if exists > legacy if exists > new default.
    pub fn resolve_data_app_dir(&self) -> PathBuf {
        let base = self.data_base();
        let new_dir = base.join(STATE_DIR_NAME);
        let old_dir = base.join(LEGACY_STATE_DIR_NAME);
        if new_dir.exists() {
            return normalize_abspath(&new_dir);
        }
        if old_dir.exists() {
            return normalize_abspath(&old_dir);
        }
        normalize_abspath(&new_dir)
    }

    /// Resolve backup directory: explicit > $HYPRDECK_BACKUP_DIR > $HKS_BACKUP_DIR > data_dir/backups.
    pub fn resolve_backup_dir(&self, explicit: Option<&Path>) -> PathBuf {
        if let Some(p) = explicit {
            return self.expand_and_abspath(&p.to_string_lossy());
        }
        if let Some(ov) = self.get_hyprdeck("BACKUP_DIR") {
            return self.expand_and_abspath(&ov);
        }
        normalize_abspath(&self.resolve_data_app_dir().join("backups"))
    }

    /// Resolve revert-guard state directory with debug companion isolation.
    pub fn resolve_state_dir(&self, explicit: Option<&Path>) -> PathBuf {
        if let Some(p) = explicit {
            return self.expand_and_abspath(&p.to_string_lossy());
        }
        if let Some(ov) = self.get_hyprdeck("STATE_DIR") {
            return self.expand_and_abspath(&ov);
        }
        if self.get_hyprdeck_flag("SETTINGS_DEBUG", false) {
            if let Some(dbg_cfg) = self.get_hyprdeck("SETTINGS_CONFIG_DIR") {
                return resolve_debug_companion_dir(
                    &self.expand_and_abspath(&dbg_cfg),
                    REVERT_GUARD_SUBDIR,
                );
            }
        }
        normalize_abspath(&self.resolve_data_app_dir().join(REVERT_GUARD_SUBDIR))
    }
}

/// Pure lexical abspath matching Python's `os.path.abspath` (does NOT resolve symlinks).
pub fn normalize_abspath(path: &Path) -> PathBuf {
    let abs = if path.is_absolute() {
        path.to_path_buf()
    } else {
        env::current_dir()
            .unwrap_or_else(|_| PathBuf::from("/"))
            .join(path)
    };
    let mut out = PathBuf::new();
    for comp in abs.components() {
        match comp {
            Component::Prefix(p) => out.push(p.as_os_str()),
            Component::RootDir => out.push(comp.as_os_str()),
            Component::CurDir => {}
            Component::ParentDir => {
                out.pop();
            }
            Component::Normal(c) => out.push(c),
        }
    }
    if out.as_os_str().is_empty() {
        PathBuf::from("/")
    } else {
        out
    }
}

/// Return an isolated temp-dir companion path outside both $HOME and `config_dir`.
pub fn resolve_debug_companion_dir(config_dir: &Path, leaf: &str) -> PathBuf {
    let abs_cfg = normalize_abspath(config_dir);
    let digest = &sha256_bytes(abs_cfg.to_string_lossy().as_bytes())[..12];
    normalize_abspath(&env::temp_dir().join(format!("hyprdeck-debug-{digest}")).join(leaf))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn env_precedence_hyprdeck_over_hks() {
        let mut m = HashMap::new();
        m.insert("HKS_BACKUP_DIR".into(), "/tmp/old".into());
        m.insert("HYPRDECK_BACKUP_DIR".into(), "/tmp/new".into());
        let env = EnvMap::from_map(m);
        assert_eq!(env.get_hyprdeck("BACKUP_DIR").as_deref(), Some("/tmp/new"));
    }

    #[test]
    fn env_fallback_to_hks() {
        let mut m = HashMap::new();
        m.insert("HKS_SETTINGS_DEBUG".into(), "1".into());
        let env = EnvMap::from_map(m);
        assert!(env.get_hyprdeck_flag("SETTINGS_DEBUG", false));
    }

    #[test]
    fn debug_companion_dir_is_deterministic() {
        let p = resolve_debug_companion_dir(Path::new("/tmp/test-cfg"), "revert-guard");
        let s = p.to_string_lossy();
        assert!(s.contains("hyprdeck-debug-"));
        assert!(s.ends_with("/revert-guard"));
    }
}
