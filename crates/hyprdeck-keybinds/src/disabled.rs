//! Disabled keybinding scanner (`-- HKS-disabled: ` / `# HKS-disabled: `).

use crate::discovery::FileRecord;
use crate::models::DisabledBindRecord;
use hyprdeck_core::constants::{HYPRLANG_DISABLED_PREFIX, LUA_DISABLED_PREFIX};
use hyprdeck_core::fs_safe::sha1_bytes;
use regex::Regex;
use std::fs;
use std::sync::OnceLock;

fn lua_key_hint_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r#"hl\.bind\w*\s*\(\s*["']([^"']+)["']"#).unwrap())
}

fn hyprlang_key_hint_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"^bind\w*\s*=\s*([^,]*),\s*([^,]+)").unwrap())
}

pub fn scan_disabled_binds(files: &[FileRecord], language: &str) -> Vec<DisabledBindRecord> {
    let prefix = if language == "lua" {
        LUA_DISABLED_PREFIX
    } else {
        HYPRLANG_DISABLED_PREFIX
    };

    let mut out = Vec::new();
    for frec in files {
        let Ok(raw) = fs::read_to_string(&frec.path) else {
            continue;
        };
        for (idx, line) in raw.lines().enumerate() {
            let line_no = idx + 1;
            let trimmed = line.trim_start();
            let Some(rest) = trimmed.strip_prefix(prefix) else {
                continue;
            };
            let orig_text = rest.trim().to_string();
            let key_hint = if language == "lua" {
                lua_key_hint_re()
                    .captures(&orig_text)
                    .map(|c| c[1].trim().to_string())
                    .unwrap_or_default()
            } else {
                hyprlang_key_hint_re()
                    .captures(&orig_text)
                    .map(|c| {
                        let m = c[1].trim();
                        let k = c[2].trim();
                        if m.is_empty() {
                            k.to_string()
                        } else {
                            format!("{m} + {k}")
                        }
                    })
                    .unwrap_or_default()
            };

            let id_payload = format!("disabled|{}|{}|{}", frec.path, line_no, orig_text);
            let id = format!("d_{}", &sha1_bytes(id_payload.as_bytes())[..12]);
            out.push(DisabledBindRecord {
                id,
                file: frec.path.clone(),
                line: line_no,
                original_text: orig_text,
                key_hint,
                description_hint: None,
            });
        }
    }
    out
}
