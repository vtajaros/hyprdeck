//! Live Hyprland option reader (`[[BATCH]]` socket + `hyprctl getoption` fallback)
//! and `hks-overrides.lua` table parser/merger.

use crate::catalog::{catalog, catalog_by_id};
use hyprdeck_core::constants::{OVERRIDES_FILENAME, SHA256_ABSENT};
use hyprdeck_core::env::EnvMap;
use hyprdeck_core::fs_safe::sha256_file;
use hyprdeck_core::include_block::has_include;
use hyprdeck_core::live_cmd::{batch_getoptions_via_socket, run_live_cmd};
use hyprdeck_core::lua_encode::decode_lua_string;
use hyprdeck_core::overrides::parse_sections;
use hyprdeck_keybinds::discovery::discover_config;
use regex::Regex;
use serde_json::{json, Map, Value};
use std::collections::HashMap;
use std::fs;
use std::path::Path;
use std::sync::OnceLock;
use std::time::Duration;

fn hex_color_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"^[0-9a-fA-F]{6,8}$").unwrap())
}

fn config_call_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"(?s)hl\.config\s*\(\s*(\{.*\})\s*\)\s*$").unwrap())
}

/// Parse `hyprctl getoption <name> -j` output into `(capable, typed_value)`.
pub fn parse_getoption_output(raw: &str, expected_type: &str) -> (bool, Value) {
    let text = raw.trim();
    if text.is_empty() || text == "no such option" {
        return (false, Value::Null);
    }
    let Ok(val) = serde_json::from_str::<Value>(text) else {
        return (false, Value::Null);
    };
    let Some(obj) = val.as_object() else {
        return (false, Value::Null);
    };

    if let Some(b) = obj.get("bool").and_then(|v| v.as_bool()) {
        return (true, Value::Bool(b));
    }
    if let Some(i) = obj.get("int").and_then(|v| v.as_i64()) {
        if expected_type == "bool" {
            return (true, Value::Bool(i != 0));
        }
        return (true, json!(i));
    }
    if let Some(f) = obj.get("float").and_then(|v| v.as_f64()) {
        let rounded = (f * 10000.0).round() / 10000.0;
        return (true, json!(rounded));
    }
    if let Some(s) = obj.get("str").and_then(|v| v.as_str()) {
        let clean = if s == "[[EMPTY]]" { "" } else { s };
        return (true, Value::String(clean.to_string()));
    }
    if let Some(css) = obj.get("css").and_then(|v| v.as_str()) {
        let first = css.split_whitespace().next().unwrap_or("");
        if let Ok(n) = first.parse::<i64>() {
            return (true, json!(n));
        }
        return (true, Value::String(css.to_string()));
    }
    if let Some(grad) = obj.get("gradient").and_then(|v| v.as_str()) {
        let first = grad.split_whitespace().next().unwrap_or("");
        if hex_color_re().is_match(first) {
            return (true, Value::String(format!("0x{}", first.to_lowercase())));
        }
        return (true, Value::String(first.to_string()));
    }
    (false, Value::Null)
}

pub fn tokenize_lua_table(src: &str) -> Vec<String> {
    let mut tokens = Vec::new();
    let bytes = src.as_bytes();
    let n = bytes.len();
    let mut i = 0;
    while i < n {
        let b = bytes[i];
        if b.is_ascii_whitespace() {
            i += 1;
        } else if matches!(b, b'{' | b'}' | b'=' | b',') {
            tokens.push((b as char).to_string());
            i += 1;
        } else if b == b'"' || b == b'\'' {
            let quote = b;
            let mut j = i + 1;
            while j < n {
                if bytes[j] == b'\\' {
                    j = (j + 2).min(n);
                } else if bytes[j] == quote {
                    j += 1;
                    break;
                } else {
                    j += 1;
                }
            }
            tokens.push(src[i..j].to_string());
            i = j;
        } else {
            let mut j = i;
            while j < n
                && !bytes[j].is_ascii_whitespace()
                && !matches!(bytes[j], b'{' | b'}' | b'=' | b',')
            {
                j += 1;
            }
            tokens.push(src[i..j].to_string());
            i = j;
        }
    }
    tokens
}

pub fn parse_lua_literal(tokens: &[String], mut pos: usize) -> Result<(Value, usize), String> {
    if pos >= tokens.len() {
        return Err("Unexpected end of Lua literal".to_string());
    }
    let tok = &tokens[pos];
    if tok == "{" {
        pos += 1;
        let mut out = Map::new();
        while pos < tokens.len() && tokens[pos] != "}" {
            let key = tokens[pos].clone();
            pos += 1;
            if pos >= tokens.len() || tokens[pos] != "=" {
                return Err(format!("Expected '=' after key {key:?}"));
            }
            pos += 1;
            let (val, next_pos) = parse_lua_literal(tokens, pos)?;
            pos = next_pos;
            out.insert(key, val);
            if pos < tokens.len() && tokens[pos] == "," {
                pos += 1;
            }
        }
        if pos >= tokens.len() || tokens[pos] != "}" {
            return Err("Unclosed Lua table".to_string());
        }
        return Ok((Value::Object(out), pos + 1));
    }
    if tok == "true" {
        return Ok((Value::Bool(true), pos + 1));
    }
    if tok == "false" {
        return Ok((Value::Bool(false), pos + 1));
    }
    if tok.len() >= 2
        && ((tok.starts_with('"') && tok.ends_with('"'))
            || (tok.starts_with('\'') && tok.ends_with('\'')))
    {
        return Ok((Value::String(decode_lua_string(tok)), pos + 1));
    }
    if tok.contains('.') {
        let f: f64 = tok.parse().map_err(|_| format!("Invalid float token {tok:?}"))?;
        return Ok((json!(f), pos + 1));
    }
    let i: i64 = tok.parse().map_err(|_| format!("Invalid int token {tok:?}"))?;
    Ok((json!(i), pos + 1))
}

fn flatten_to_options(node: &Map<String, Value>, prefix: &str, out: &mut HashMap<String, Value>) {
    let by_id = catalog_by_id();
    for (k, v) in node {
        let path = if prefix.is_empty() {
            k.clone()
        } else {
            format!("{prefix}.{k}")
        };
        if let Some(sub) = v.as_object() {
            flatten_to_options(sub, &path, out);
        } else if by_id.contains_key(&path) {
            out.insert(path, v.clone());
        }
    }
}

pub fn extract_overrides_map(overrides_text: &str) -> Result<HashMap<String, Value>, String> {
    let mut result = HashMap::new();
    if overrides_text.trim().is_empty() {
        return Ok(result);
    }
    let sections = parse_sections(overrides_text)?;
    for body in sections.values() {
        let Some(caps) = config_call_re().captures(body.trim()) else {
            continue;
        };
        let tokens = tokenize_lua_table(&caps[1]);
        if let Ok((Value::Object(map), _)) = parse_lua_literal(&tokens, 0) {
            flatten_to_options(&map, "", &mut result);
        }
    }
    Ok(result)
}

pub fn current_state(
    config_dir: Option<&Path>,
    entrypoint: Option<&Path>,
    no_live: bool,
    env: &EnvMap,
) -> Result<Value, String> {
    let disc = discover_config(config_dir, entrypoint, no_live, env)?;
    let env_info = &disc.environment;
    let abs_cfg = Path::new(&env_info.config_dir);
    let abs_entry = Path::new(&env_info.entrypoint);

    let include_installed = if env_info.language == "lua" && abs_entry.is_file() {
        fs::read_to_string(abs_entry)
            .ok()
            .and_then(|s| has_include(&s).ok())
            .unwrap_or(false)
    } else {
        false
    };

    let ov_path = abs_cfg.join(OVERRIDES_FILENAME);
    let ov_present = ov_path.is_file();
    let ov_sha = if ov_present {
        sha256_file(&ov_path).unwrap_or_else(|_| SHA256_ABSENT.to_string())
    } else {
        SHA256_ABSENT.to_string()
    };
    let ov_values = if ov_present {
        fs::read_to_string(&ov_path)
            .ok()
            .and_then(|s| extract_overrides_map(&s).ok())
            .unwrap_or_default()
    } else {
        HashMap::new()
    };

    let specs = catalog();
    let batch_map = if no_live {
        None
    } else {
        let names: Vec<&str> = specs.iter().map(|s| s.getoption_name.as_str()).collect();
        batch_getoptions_via_socket(&names, Duration::from_secs(3))
    };

    let mut options_out = Vec::with_capacity(specs.len());
    for spec in specs {
        let (capable, live_val) = if no_live {
            (false, Value::Null)
        } else if let Some(ref bmap) = batch_map {
            match bmap.get(&spec.getoption_name) {
                Some(raw) => parse_getoption_output(raw, &spec.opt_type),
                None => (false, Value::Null),
            }
        } else {
            let res = run_live_cmd(
                &["hyprctl", "getoption", &spec.getoption_name, "-j"],
                Duration::from_secs(3),
                None,
            );
            if res.ok {
                parse_getoption_output(&res.out, &spec.opt_type)
            } else {
                (false, Value::Null)
            }
        };

        let ov_val = ov_values.get(&spec.id).cloned();
        let effective = ov_val.clone().unwrap_or_else(|| live_val.clone());
        let mut d = serde_json::to_value(spec).unwrap_or_else(|_| json!({}));
        if let Some(obj) = d.as_object_mut() {
            obj.insert("capable".into(), json!(capable));
            obj.insert("live_value".into(), live_val);
            obj.insert(
                "override_value".into(),
                ov_val.clone().unwrap_or(Value::Null),
            );
            obj.insert("is_overridden".into(), json!(ov_val.is_some()));
            obj.insert("effective_value".into(), effective);
        }
        options_out.push(d);
    }

    Ok(json!({
        "config_dir": env_info.config_dir,
        "entrypoint": env_info.entrypoint,
        "language": env_info.language,
        "include_installed": include_installed,
        "overrides_path": ov_path.to_string_lossy(),
        "overrides_present": ov_present,
        "overrides_sha256": ov_sha,
        "options": options_out,
    }))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_getoption_variants() {
        assert_eq!(parse_getoption_output(r#"{"int": 1}"#, "bool"), (true, json!(true)));
        assert_eq!(parse_getoption_output(r#"{"str": "[[EMPTY]]"}"#, "string"), (true, json!("")));
        assert_eq!(parse_getoption_output(r#"{"css": "8 8 8 8"}"#, "int"), (true, json!(8)));
        assert_eq!(
            parse_getoption_output(r#"{"gradient": "ee0b0e10 0deg"}"#, "color"),
            (true, json!("0xee0b0e10"))
        );
    }

    #[test]
    fn extracts_overrides_from_lua_section() {
        let doc = "\
-- Managed by HyprDeck.
-- HKS-SECTION-BEGIN: appearance
hl.config({ general = { border_size = 2, gaps_in = 8 }, decoration = { active_opacity = 0.95 } })
-- HKS-SECTION-END: appearance
";
        let map = extract_overrides_map(doc).unwrap();
        assert_eq!(map.get("general.gaps_in"), Some(&json!(8)));
        assert_eq!(map.get("decoration.active_opacity"), Some(&json!(0.95)));
    }
}
