//! Pure functions for managing the HyprDeck overrides include block in hyprland.lua.

use crate::constants::{INCLUDE_BEGIN_MARKER, INCLUDE_END_MARKER, OVERRIDES_FILENAME};

pub fn render_include_block() -> String {
    [
        INCLUDE_BEGIN_MARKER.to_string(),
        "do".to_string(),
        r#"    local _hks_src = (debug and debug.getinfo and debug.getinfo(1, "S") and debug.getinfo(1, "S").source) or """#.to_string(),
        r#"    local _hks_dir = (_hks_src:sub(1, 1) == "@" and _hks_src:sub(2):match("^(.*[/\\])")) or """#.to_string(),
        r#"    local _hks_xdg = os.getenv("XDG_CONFIG_HOME") or """#.to_string(),
        r#"    local _hks_home = os.getenv("HOME") or """#.to_string(),
        r#"    local _hks_base = (_hks_dir ~= "" and _hks_dir) or (_hks_xdg ~= "" and (_hks_xdg .. "/hypr/")) or (_hks_home ~= "" and (_hks_home .. "/.config/hypr/")) or """#.to_string(),
        r#"    if _hks_base ~= "" then"#.to_string(),
        format!(r#"        local _hks_overrides = _hks_base .. "{OVERRIDES_FILENAME}""#),
        r#"        local _hks_f = io.open(_hks_overrides, "r")"#.to_string(),
        "        if _hks_f then".to_string(),
        "            _hks_f:close()".to_string(),
        "            pcall(dofile, _hks_overrides)".to_string(),
        "        end".to_string(),
        "    end".to_string(),
        "end".to_string(),
        INCLUDE_END_MARKER.to_string(),
    ]
    .join("\n")
}

fn locate_markers(text: &str) -> Result<Option<(usize, usize)>, String> {
    let mut begin_matches: Vec<(usize, usize)> = Vec::new();
    let mut end_matches: Vec<(usize, usize)> = Vec::new();

    let mut offset = 0usize;
    for line in text.split_inclusive('\n') {
        let stripped = line.trim_end_matches(&['\r', '\n'][..]);
        let line_end = offset + line.len();
        if stripped == INCLUDE_BEGIN_MARKER {
            begin_matches.push((offset, line_end));
        } else if stripped == INCLUDE_END_MARKER {
            end_matches.push((offset, line_end));
        }
        offset = line_end;
    }

    if begin_matches.is_empty() && end_matches.is_empty() {
        return Ok(None);
    }
    if begin_matches.len() > 1 {
        return Err("Duplicate HyprDeck include BEGIN marker found".to_string());
    }
    if end_matches.len() > 1 {
        return Err("Duplicate HyprDeck include END marker found".to_string());
    }
    if begin_matches.len() != end_matches.len() {
        return Err("Unpaired HyprDeck include marker (missing BEGIN or END)".to_string());
    }

    let (begin_start, _) = begin_matches[0];
    let (end_start, end_finish) = end_matches[0];
    if end_start < begin_start {
        return Err(
            "Malformed HyprDeck include markers (END appears before BEGIN)".to_string(),
        );
    }
    Ok(Some((begin_start, end_finish)))
}

pub fn has_include(text: &str) -> Result<bool, String> {
    Ok(locate_markers(text)?.is_some())
}

pub fn insert_include(text: &str) -> Result<String, String> {
    if has_include(text)? {
        return Ok(text.to_string());
    }
    let block = render_include_block();
    if text.is_empty() {
        return Ok(format!("{block}\n"));
    }
    if text.ends_with('\n') {
        return Ok(format!("{text}\n{block}\n"));
    }
    Ok(format!("{text}\n{block}"))
}

pub fn remove_include(text: &str) -> Result<String, String> {
    let Some((begin_start, end_finish)) = locate_markers(text)? else {
        return Ok(text.to_string());
    };
    let before = &text[..begin_start];
    let after = &text[end_finish..];

    if after.is_empty() {
        if before.is_empty() {
            return Ok(String::new());
        }
        let block_had_trailing_nl = text[..end_finish].ends_with('\n');
        if block_had_trailing_nl && before.ends_with("\n\n") {
            return Ok(before[..before.len() - 1].to_string());
        }
        if block_had_trailing_nl && before == "\n" {
            return Ok("\n".to_string());
        }
        if !block_had_trailing_nl && before.ends_with('\n') {
            return Ok(before[..before.len() - 1].to_string());
        }
        return Ok(before.to_string());
    }

    if before.ends_with("\n\n") && after.starts_with('\n') {
        return Ok(format!("{}{}", &before[..before.len() - 1], &after[1..]));
    }
    if before.ends_with('\n') && after.starts_with('\n') {
        return Ok(format!("{before}{}", &after[1..]));
    }
    Ok(format!("{before}{after}"))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn insert_and_remove_include_roundtrip() {
        for orig in ["", "hl.bind({})\n", "hl.bind({})", "\n"] {
            let with = insert_include(orig).unwrap();
            assert!(has_include(&with).unwrap());
            let back = remove_include(&with).unwrap();
            assert_eq!(back, orig, "roundtrip failed for {orig:?}");
        }
    }
}
