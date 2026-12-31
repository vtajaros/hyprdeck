//! Conflict and duplicate keybinding detection.

use crate::models::{BindRecord, ConflictRecord, ConflictSource, DisabledBindRecord};
use crate::modifiers::resolve_modifier_tokens;
use regex::Regex;
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};
use std::sync::OnceLock;

pub fn normalize_key(k: &str) -> String {
    let clean = k.trim().to_lowercase();
    match clean.as_str() {
        "enter" | "return" => "return".to_string(),
        "`" | "grave" => "grave".to_string(),
        "esc" | "escape" => "escape".to_string(),
        "slash" | "/" => "/".to_string(),
        "backslash" | "\\" => "\\".to_string(),
        "minus" | "-" => "-".to_string(),
        "equal" | "=" => "=".to_string(),
        "space" => "space".to_string(),
        "tab" => "tab".to_string(),
        _ => clean,
    }
}

pub fn detect_conflicts(binds: &mut [BindRecord]) -> Vec<ConflictRecord> {
    let mut order: Vec<(String, i64, String, bool, bool)> = Vec::new();
    let mut groups: HashMap<(String, i64, String, bool, bool), Vec<usize>> = HashMap::new();

    for (idx, b) in binds.iter_mut().enumerate() {
        b.conflict_ids.clear();
        let key = (
            b.submap.clone(),
            b.modmask,
            normalize_key(&b.key),
            *b.flags.get("release").unwrap_or(&false),
            *b.flags.get("long_press").unwrap_or(&false),
        );
        if !groups.contains_key(&key) {
            order.push(key.clone());
        }
        groups.entry(key).or_default().push(idx);
    }

    let mut conflicts = Vec::new();
    let mut conflict_idx = 1usize;

    for gk in order {
        let Some(indices) = groups.get(&gk) else {
            continue;
        };
        if indices.len() < 2 {
            continue;
        }
        let conflict_id = format!("conflict-{conflict_idx}");
        conflict_idx += 1;

        let mut actions_seen: HashSet<(String, String)> = HashSet::new();
        let mut has_duplicate = false;
        for &i in indices {
            let b = &binds[i];
            let act = (
                b.dispatcher.path.trim().to_string(),
                b.dispatcher.arg_summary.trim().to_string(),
            );
            if !actions_seen.insert(act) {
                has_duplicate = true;
            }
        }

        let (kind, severity) = if has_duplicate {
            ("duplicate", "warning")
        } else {
            ("multiple_actions", "info")
        };

        let first = &binds[indices[0]];
        let submap = first.submap.clone();
        let modifiers = first.modifiers.clone();
        let key = first.key.clone();
        let bind_ids: Vec<String> = indices.iter().map(|&i| binds[i].id.clone()).collect();
        let sources: Vec<ConflictSource> = indices
            .iter()
            .map(|&i| ConflictSource {
                file: binds[i].source_file.clone(),
                line: binds[i].source_line,
            })
            .collect();

        for &i in indices {
            if !binds[i].conflict_ids.contains(&conflict_id) {
                binds[i].conflict_ids.push(conflict_id.clone());
            }
        }

        conflicts.push(ConflictRecord {
            id: conflict_id,
            kind: kind.to_string(),
            severity: severity.to_string(),
            submap,
            modifiers,
            key,
            bind_ids,
            sources,
        });
    }

    conflicts
}

fn split_mod_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"[,+\s]+").unwrap())
}

#[allow(clippy::too_many_arguments)]
pub fn check_candidate_conflict(
    binds: &[BindRecord],
    disabled_binds: &[DisabledBindRecord],
    mods: &str,
    key: &str,
    submap: &str,
    exclude_id: Option<&str>,
    release: bool,
    long_press: bool,
) -> Value {
    let target_modmask = if let Ok(n) = mods.trim().parse::<i64>() {
        n
    } else {
        let toks: Vec<&str> = split_mod_re()
            .split(mods)
            .map(|s| s.trim())
            .filter(|s| !s.is_empty())
            .collect();
        resolve_modifier_tokens(&toks).modmask
    };

    let target_key = normalize_key(key);
    let target_submap = submap.trim();

    let mut conflicts = Vec::new();
    for b in binds {
        if exclude_id == Some(b.id.as_str()) {
            continue;
        }
        if b.submap.trim() != target_submap {
            continue;
        }
        if b.modmask != target_modmask {
            continue;
        }
        if normalize_key(&b.key) != target_key {
            continue;
        }
        if *b.flags.get("release").unwrap_or(&false) != release {
            continue;
        }
        if *b.flags.get("long_press").unwrap_or(&false) != long_press {
            continue;
        }

        let desc = if !b.description_effective.text.is_empty() {
            b.description_effective.text.clone()
        } else {
            format!("{} {}", b.dispatcher.path, b.dispatcher.arg_summary)
                .trim()
                .to_string()
        };
        let shortcut = if !b.keys_raw.is_empty() {
            b.keys_raw.clone()
        } else if b.modifiers.is_empty() {
            b.key.clone()
        } else {
            format!("{} + {}", b.modifiers.join(" + "), b.key)
        };
        conflicts.push(json!({
            "id": b.id,
            "shortcut": shortcut,
            "description": desc,
            "file": b.source_file,
            "line": b.source_line,
            "kind": "conflicting",
        }));
    }

    let mut disabled_held = false;
    let mut matched_disabled = Vec::new();
    for d in disabled_binds {
        let hint = if !d.key_hint.is_empty() {
            &d.key_hint
        } else {
            &d.original_text
        };
        if hint.is_empty() {
            continue;
        }
        let toks: Vec<&str> = split_mod_re()
            .split(hint)
            .map(|s| s.trim())
            .filter(|s| !s.is_empty())
            .collect();
        if toks.is_empty() {
            continue;
        }
        let d_key = normalize_key(toks[toks.len() - 1]);
        if d_key != target_key {
            continue;
        }
        let d_parsed = resolve_modifier_tokens(&toks[..toks.len() - 1]);
        if d_parsed.modmask == target_modmask {
            disabled_held = true;
            matched_disabled.push(json!({
                "id": d.id,
                "key_hint": hint,
                "file": d.file,
                "line": d.line,
                "description": d.description_hint.as_deref().unwrap_or(""),
            }));
        }
    }

    json!({
        "ok": true,
        "has_conflicts": !conflicts.is_empty(),
        "conflicts": conflicts,
        "disabled_held": disabled_held,
        "disabled_binds": matched_disabled,
    })
}
