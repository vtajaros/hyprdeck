//! Modifier bitmask table and key classification for HyprDeck.

use std::collections::{BTreeMap, HashSet};

pub fn modifier_bit(canonical: &str) -> Option<i64> {
    match canonical {
        "SHIFT" => Some(1),
        "CAPS" => Some(2),
        "CTRL" => Some(4),
        "ALT" => Some(8),
        "MOD2" => Some(16),
        "MOD3" => Some(32),
        "SUPER" => Some(64),
        "MOD5" => Some(128),
        _ => None,
    }
}

pub fn modifier_alias(upper: &str) -> Option<&'static str> {
    match upper {
        "SHIFT" => Some("SHIFT"),
        "CAPS" | "CAPSLOCK" | "LOCK" => Some("CAPS"),
        "CTRL" | "CONTROL" => Some("CTRL"),
        "ALT" | "MOD1" => Some("ALT"),
        "MOD2" => Some("MOD2"),
        "MOD3" => Some("MOD3"),
        "SUPER" | "META" | "WIN" | "LOGO" | "MOD4" => Some("SUPER"),
        "MOD5" => Some("MOD5"),
        _ => None,
    }
}

pub fn letter_to_flag(ch: char) -> Option<&'static str> {
    match ch {
        'l' => Some("locked"),
        'r' => Some("release"),
        'e' => Some("repeating"),
        'n' => Some("non_consuming"),
        'm' => Some("mouse"),
        't' => Some("transparent"),
        'i' => Some("ignore_mods"),
        'o' => Some("long_press"),
        's' => Some("separate"),
        'd' => Some("has_description"),
        'g' => Some("group"),
        'p' => Some("bypass"),
        _ => None,
    }
}

pub fn flag_to_letter(flag: &str) -> Option<char> {
    match flag {
        "repeating" => Some('e'),
        "ignore_mods" => Some('i'),
        "locked" => Some('l'),
        "mouse" => Some('m'),
        "non_consuming" => Some('n'),
        "long_press" => Some('o'),
        "release" => Some('r'),
        "transparent" => Some('t'),
        _ => None,
    }
}

#[derive(Debug, Clone, Default)]
pub struct ParsedModifiers {
    pub modifiers: Vec<String>,
    pub modmask: i64,
    pub unknown_tokens: Vec<String>,
    pub has_empty_token: bool,
}

pub fn resolve_modifier_tokens<S: AsRef<str>>(tokens: &[S]) -> ParsedModifiers {
    let mut res = ParsedModifiers::default();
    let mut seen: HashSet<&'static str> = HashSet::new();
    for raw in tokens {
        let tok = raw.as_ref().trim();
        if tok.is_empty() {
            res.has_empty_token = true;
            continue;
        }
        let upper = tok.to_uppercase();
        let Some(canonical) = modifier_alias(&upper) else {
            res.unknown_tokens.push(tok.to_string());
            continue;
        };
        if let Some(bit) = modifier_bit(canonical) {
            res.modmask |= bit;
        }
        if seen.insert(canonical) {
            res.modifiers.push(canonical.to_string());
        }
    }
    res
}

pub fn classify_key_kind(key: &str) -> &'static str {
    let lower = key.to_lowercase();
    if lower.starts_with("mouse:") {
        "mouse_button"
    } else if matches!(
        lower.as_str(),
        "mouse_up" | "mouse_down" | "mouse_left" | "mouse_right"
    ) {
        "mouse_wheel"
    } else if lower.starts_with("code:") {
        "keycode"
    } else {
        "keysym"
    }
}

pub fn derive_bind_type_from_flags(
    flags: &BTreeMap<String, bool>,
    has_description: bool,
) -> String {
    let mut letters: Vec<char> = Vec::new();
    for (k, &v) in flags {
        if v {
            if let Some(ch) = flag_to_letter(k) {
                letters.push(ch);
            }
        }
    }
    if has_description {
        letters.push('d');
    }
    letters.sort_unstable();
    let mut out = String::from("bind");
    for ch in letters {
        out.push(ch);
    }
    out
}
