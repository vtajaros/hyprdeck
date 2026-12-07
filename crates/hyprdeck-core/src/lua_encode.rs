//! Deterministic Lua string encoding/decoding and value serialization.
//! Guarantees `.0` suffix on floats and sorted keys (`BTreeMap`) to match Python `overrides.py`.

use regex::Regex;
use serde_json::Value;
use std::collections::BTreeMap;
use std::sync::OnceLock;

const LUA_KEYWORDS: &[&str] = &[
    "and", "break", "do", "else", "elseif", "end", "false", "for", "function", "goto", "if",
    "in", "local", "nil", "not", "or", "repeat", "return", "then", "true", "until", "while",
];

fn lua_ident_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"^[A-Za-z_][A-Za-z0-9_]*$").unwrap())
}

pub fn validate_lua_key(key: &str) -> Result<&str, String> {
    if !lua_ident_re().is_match(key) || LUA_KEYWORDS.contains(&key) {
        return Err(format!(
            "Lua table key must be a valid non-keyword identifier: {key:?}"
        ));
    }
    Ok(key)
}

/// Encode a UTF-8 string as a valid Lua double-quoted string literal.
/// Refuses NUL bytes and (unless `allow_multiline`) `\n`/`\r`.
pub fn encode_lua_string(s: &str, allow_multiline: bool) -> Result<String, String> {
    if s.contains('\0') {
        return Err("NUL bytes are not allowed in string arguments".to_string());
    }
    if !allow_multiline && (s.contains('\n') || s.contains('\r')) {
        return Err("Newlines are not allowed in string arguments".to_string());
    }
    let mut out = String::with_capacity(s.len() + 2);
    out.push('"');
    for ch in s.chars() {
        match ch {
            '\\' => out.push_str("\\\\"),
            '"' => out.push_str("\\\""),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if (c as u32) < 0x20 || (c as u32) == 0x7F => {
                out.push_str(&format!("\\{:03}", c as u32));
            }
            c => out.push(c),
        }
    }
    out.push('"');
    Ok(out)
}

/// Decode a quoted Lua string literal (`"..."` or `'...'`) into its unescaped text.
pub fn decode_lua_string(lit: &str) -> String {
    let trimmed = lit.trim();
    if trimmed.len() < 2 {
        return trimmed.to_string();
    }
    let bytes = trimmed.as_bytes();
    let quote = bytes[0];
    if (quote != b'"' && quote != b'\'') || bytes[bytes.len() - 1] != quote {
        return trimmed.to_string();
    }
    let inner = &trimmed[1..trimmed.len() - 1];
    let mut out = String::with_capacity(inner.len());
    let chars: Vec<char> = inner.chars().collect();
    let mut i = 0;
    while i < chars.len() {
        if chars[i] == '\\' && i + 1 < chars.len() {
            i += 1;
            match chars[i] {
                '\\' => {
                    out.push('\\');
                    i += 1;
                }
                '"' => {
                    out.push('"');
                    i += 1;
                }
                '\'' => {
                    out.push('\'');
                    i += 1;
                }
                'n' => {
                    out.push('\n');
                    i += 1;
                }
                'r' => {
                    out.push('\r');
                    i += 1;
                }
                't' => {
                    out.push('\t');
                    i += 1;
                }
                c if c.is_ascii_digit() => {
                    let mut num = 0u32;
                    let mut count = 0;
                    while i < chars.len() && count < 3 && chars[i].is_ascii_digit() {
                        num = num * 10 + (chars[i] as u32 - '0' as u32);
                        i += 1;
                        count += 1;
                    }
                    if let Some(ch) = char::from_u32(num) {
                        out.push(ch);
                    }
                }
                other => {
                    out.push(other);
                    i += 1;
                }
            }
        } else {
            out.push(chars[i]);
            i += 1;
        }
    }
    out
}

/// Format an f64 matching Python `repr(float)` (always contains `.` or `e`).
pub fn format_lua_float(v: f64) -> Result<String, String> {
    if !v.is_finite() {
        return Err(format!("Non-finite float is not valid in Lua: {v}"));
    }
    let s = format!("{v}");
    if s.contains('.') || s.contains('e') || s.contains('E') {
        Ok(s)
    } else {
        Ok(format!("{s}.0"))
    }
}

/// Serialize a `serde_json::Value` into a deterministic Lua literal.
pub fn serialize_lua_value(value: &Value) -> Result<String, String> {
    match value {
        Value::Null => Err("None is not a valid Lua value; omit the key instead".to_string()),
        Value::Bool(b) => Ok(if *b { "true" } else { "false" }.to_string()),
        Value::Number(n) => {
            if let Some(i) = n.as_i64() {
                Ok(i.to_string())
            } else if let Some(u) = n.as_u64() {
                Ok(u.to_string())
            } else if let Some(f) = n.as_f64() {
                format_lua_float(f)
            } else {
                Err(format!("Unsupported number: {n}"))
            }
        }
        Value::String(s) => encode_lua_string(s, true),
        Value::Array(arr) => {
            if arr.is_empty() {
                return Ok("{}".to_string());
            }
            let mut items = Vec::with_capacity(arr.len());
            for item in arr {
                items.push(serialize_lua_value(item)?);
            }
            Ok(format!("{{ {} }}", items.join(", ")))
        }
        Value::Object(map) => {
            if map.is_empty() {
                return Ok("{}".to_string());
            }
            let sorted: BTreeMap<&String, &Value> = map.iter().collect();
            let mut parts = Vec::with_capacity(sorted.len());
            for (k, v) in sorted {
                let valid_k = validate_lua_key(k)?;
                parts.push(format!("{valid_k} = {}", serialize_lua_value(v)?));
            }
            Ok(format!("{{ {} }}", parts.join(", ")))
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn float_formatting_preserves_decimal() {
        assert_eq!(format_lua_float(1.0).unwrap(), "1.0");
        assert_eq!(format_lua_float(0.75).unwrap(), "0.75");
        assert!(format_lua_float(f64::NAN).is_err());
    }

    #[test]
    fn lua_string_roundtrip() {
        let enc = encode_lua_string("hello \"world\" \\ \x07", false).unwrap();
        assert_eq!(enc, "\"hello \\\"world\\\" \\\\ \\007\"");
        assert_eq!(decode_lua_string(&enc), "hello \"world\" \\ \x07");
    }

    #[test]
    fn serialize_object_sorts_keys() {
        let v = json!({"b": 1, "a": 1.0, "c": true});
        assert_eq!(
            serialize_lua_value(&v).unwrap(),
            "{ a = 1.0, b = 1, c = true }"
        );
    }
}
