//! Managed-document model for `hks-overrides.lua` section markers.

use crate::constants::{
    section_begin_marker, section_end_marker, OVERRIDES_HEADER, SECTION_BEGIN_PREFIX,
    SECTION_END_PREFIX,
};
use crate::lua_encode::serialize_lua_value;
use regex::Regex;
use serde_json::Value;
use std::collections::BTreeMap;
use std::sync::OnceLock;

fn section_name_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"^[A-Za-z0-9_.-]+$").unwrap())
}

pub fn create_overrides_text() -> String {
    OVERRIDES_HEADER.to_string()
}

pub fn validate_section_name(name: &str) -> Result<&str, String> {
    if !section_name_re().is_match(name) {
        return Err(format!("Invalid overrides section name: {name:?}"));
    }
    Ok(name)
}

pub fn render_config_call(nested_obj: &Value) -> Result<String, String> {
    if !nested_obj.is_object() {
        return Err("render_config_call requires a JSON object".to_string());
    }
    Ok(format!("hl.config({})", serialize_lua_value(nested_obj)?))
}

type SectionSpan = (usize, usize, usize, usize);

fn scan_sections(text: &str) -> Result<BTreeMap<String, SectionSpan>, String> {
    let mut sections: BTreeMap<String, SectionSpan> = BTreeMap::new();
    let mut open_name: Option<String> = None;
    let mut open_block_start = 0usize;
    let mut open_body_start = 0usize;

    let mut offset = 0usize;
    for line in text.split_inclusive('\n') {
        let stripped = line.trim_end_matches(&['\r', '\n'][..]);
        let line_end = offset + line.len();
        if let Some(name) = stripped.strip_prefix(SECTION_BEGIN_PREFIX) {
            validate_section_name(name)?;
            if let Some(ref open) = open_name {
                return Err(format!(
                    "Nested section {name:?} inside unclosed section {open:?}"
                ));
            }
            if sections.contains_key(name) {
                return Err(format!("Duplicate overrides section: {name:?}"));
            }
            open_name = Some(name.to_string());
            open_block_start = offset;
            open_body_start = line_end;
        } else if let Some(name) = stripped.strip_prefix(SECTION_END_PREFIX) {
            validate_section_name(name)?;
            let Some(ref open) = open_name else {
                return Err(format!("Orphan section END marker for {name:?}"));
            };
            if name != open {
                return Err(format!(
                    "Mismatched section END marker {name:?} (expected {open:?})"
                ));
            }
            sections.insert(
                name.to_string(),
                (open_block_start, open_body_start, offset, line_end),
            );
            open_name = None;
        }
        offset = line_end;
    }

    if let Some(open) = open_name {
        return Err(format!("Unclosed section BEGIN marker for {open:?}"));
    }
    Ok(sections)
}

pub fn parse_sections(text: &str) -> Result<BTreeMap<String, String>, String> {
    let spans = scan_sections(text)?;
    let mut out = BTreeMap::new();
    for (name, (_, body_start, body_end, _)) in spans {
        out.insert(
            name,
            text[body_start..body_end]
                .trim_end_matches(&['\r', '\n'][..])
                .to_string(),
        );
    }
    Ok(out)
}

pub fn replace_section(text: Option<&str>, name: &str, body: &str) -> Result<String, String> {
    validate_section_name(name)?;
    let base = match text {
        None | Some("") => create_overrides_text(),
        Some(s) => s.to_string(),
    };
    let spans = scan_sections(&base)?;
    let body_norm = body.trim_end_matches(&['\r', '\n'][..]);
    let inner = if body_norm.is_empty() {
        String::new()
    } else {
        format!("{body_norm}\n")
    };
    let block = format!(
        "{}\n{inner}{}\n",
        section_begin_marker(name),
        section_end_marker(name)
    );

    if let Some(&(block_start, _, _, block_end)) = spans.get(name) {
        return Ok(format!("{}{block}{}", &base[..block_start], &base[block_end..]));
    }

    if base.ends_with('\n') {
        if base.ends_with("\n\n") {
            Ok(format!("{base}{block}"))
        } else {
            Ok(format!("{base}\n{block}"))
        }
    } else {
        Ok(format!("{base}\n\n{block}"))
    }
}

pub fn remove_section(text: &str, name: &str) -> Result<String, String> {
    validate_section_name(name)?;
    let spans = scan_sections(text)?;
    let Some(&(block_start, _, _, block_end)) = spans.get(name) else {
        return Ok(text.to_string());
    };
    let mut before = &text[..block_start];
    let after = &text[block_end..];
    if before.ends_with("\n\n") && (after.is_empty() || after.starts_with('\n')) {
        before = &before[..before.len() - 1];
    }
    Ok(format!("{before}{after}"))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn section_replace_parse_remove() {
        let doc = replace_section(None, "appearance", "hl.config({ general = { gaps_in = 8 } })").unwrap();
        let secs = parse_sections(&doc).unwrap();
        assert_eq!(secs.get("appearance").unwrap(), "hl.config({ general = { gaps_in = 8 } })");
        let removed = remove_section(&doc, "appearance").unwrap();
        assert!(parse_sections(&removed).unwrap().is_empty());
        assert_eq!(removed, OVERRIDES_HEADER);
    }
}
