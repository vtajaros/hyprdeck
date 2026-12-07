//! Normalizer for recorded Lua keybindings into the HyprDeck Schema v1 format.

use crate::describe::populate_bind_descriptions;
use crate::discovery::{build_file_record, Diagnostic, FileRecord};
use crate::lua_runner::RawRecorderOutput;
use crate::models::{
    default_flags, BindRecord, DispatcherInfo, EffectiveDescription, SandboxStats, StatsRecord,
    TraceFrame,
};
use crate::modifiers::{classify_key_kind, derive_bind_type_from_flags, resolve_modifier_tokens};
use hyprdeck_core::env::normalize_abspath;
use hyprdeck_core::fs_safe::sha1_bytes;
use regex::Regex;
use serde_json::Value;
use std::collections::{BTreeMap, HashMap, HashSet};
use std::fs;
use std::path::Path;
use std::sync::OnceLock;

fn declared_via_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"\bhl\.(bind\w*)\s*\(").unwrap())
}

fn long_bracket_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"^\[(=*)\[").unwrap())
}

fn mod_split_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"[\s+]+").unwrap())
}

/// Extract the full Lua `hl.bind*(...)` statement starting at 1-based `source_line`.
pub fn extract_lua_statement_span(file_lines: &[String], source_line: usize) -> String {
    if source_line == 0 || source_line > file_lines.len() {
        return String::new();
    }
    let start_idx = source_line - 1;
    let first_line = &file_lines[start_idx];
    let Some(m_decl) = declared_via_re().find(first_line) else {
        return first_line.clone();
    };

    let joined = file_lines[start_idx..].join("\n");
    let bytes = joined.as_bytes();
    let n = bytes.len();
    let mut i = m_decl.end();
    let mut depth = 1i32;
    let mut in_str: Option<u8> = None;
    let mut long_str_close: Option<String> = None;
    let mut in_esc = false;
    let mut in_line_comment = false;
    let mut block_comment_close: Option<String> = None;
    let mut close_pos: Option<usize> = None;

    while i < n {
        let ch = bytes[i];
        if in_line_comment {
            if ch == b'\n' {
                in_line_comment = false;
            }
            i += 1;
            continue;
        }
        if let Some(ref close) = block_comment_close {
            if joined[i..].starts_with(close.as_str()) {
                i += close.len();
                block_comment_close = None;
                continue;
            }
            i += 1;
            continue;
        }
        if let Some(ref close) = long_str_close {
            if joined[i..].starts_with(close.as_str()) {
                i += close.len();
                long_str_close = None;
                continue;
            }
            i += 1;
            continue;
        }
        if let Some(q) = in_str {
            if in_esc {
                in_esc = false;
            } else if ch == b'\\' {
                in_esc = true;
            } else if ch == q {
                in_str = None;
            }
            i += 1;
            continue;
        }

        if joined[i..].starts_with("--") {
            if let Some(caps) = long_bracket_re().captures(&joined[i + 2..]) {
                let eqs = &caps[1];
                block_comment_close = Some(format!("]{eqs}]"));
                i += 2 + caps[0].len();
                continue;
            }
            in_line_comment = true;
            i += 2;
            continue;
        }
        if ch == b'[' {
            if let Some(caps) = long_bracket_re().captures(&joined[i..]) {
                let eqs = &caps[1];
                long_str_close = Some(format!("]{eqs}]"));
                i += caps[0].len();
                continue;
            }
        }
        if ch == b'"' || ch == b'\'' {
            in_str = Some(ch);
            i += 1;
            continue;
        }
        if ch == b'(' {
            depth += 1;
        } else if ch == b')' {
            depth -= 1;
            if depth == 0 {
                close_pos = Some(i);
                break;
            }
        }
        i += 1;
    }

    let Some(cp) = close_pos else {
        return first_line.clone();
    };
    let tail = &joined[cp + 1..];
    let nl_after = tail.find('\n');
    let line_tail = match nl_after {
        Some(pos) => &tail[..pos],
        None => tail,
    };
    let tail_stripped = line_tail.trim();
    if tail_stripped.is_empty() || tail_stripped.starts_with("--") {
        match nl_after {
            Some(pos) => joined[..cp + 1 + pos].to_string(),
            None => joined,
        }
    } else {
        joined[..=cp].to_string()
    }
}

pub fn summarize_dispatcher_args(args: &[Value]) -> String {
    if args.is_empty() {
        return String::new();
    }
    if args.len() == 1 {
        match &args[0] {
            Value::String(s) => return s.clone(),
            Value::Object(map) => {
                let sorted: BTreeMap<&String, &Value> = map.iter().collect();
                return sorted
                    .into_iter()
                    .map(|(k, v)| match v {
                        Value::String(s) => format!("{k}={s}"),
                        _ => format!("{k}={v}"),
                    })
                    .collect::<Vec<_>>()
                    .join(", ");
            }
            other => return serde_json::to_string(other).unwrap_or_default(),
        }
    }
    serde_json::to_string(args).unwrap_or_default()
}

/// Deterministic 12-hex SHA1 bind ID matching Python `compute_bind_id`.
pub fn compute_bind_id(
    abs_file: &str,
    line: usize,
    occurrence: usize,
    keys: &str,
    dispatcher_path: &str,
) -> String {
    let payload = format!("{abs_file}|{line}|{occurrence}|{keys}|{dispatcher_path}");
    let digest = sha1_bytes(payload.as_bytes());
    format!("b_{}", &digest[..12])
}

pub fn compute_stats(
    binds: &[BindRecord],
    ignored_calls: &BTreeMap<String, i64>,
    ignored_keywords: &BTreeMap<String, i64>,
    sandbox: Option<SandboxStats>,
) -> StatsRecord {
    let mut by_type: BTreeMap<String, usize> = BTreeMap::new();
    let mut by_dispatcher_path: BTreeMap<String, usize> = BTreeMap::new();
    let mut flag_counts: BTreeMap<String, usize> = default_flags()
        .into_keys()
        .map(|k| (k, 0))
        .collect();
    let mut by_modmask: BTreeMap<String, usize> = BTreeMap::new();
    let mut generated_binds = 0usize;
    let mut partial = 0usize;
    let mut unsupported = 0usize;
    let mut unresolved = 0usize;

    for b in binds {
        *by_type.entry(b.bind_type.clone()).or_insert(0) += 1;
        *by_dispatcher_path
            .entry(b.dispatcher.path.clone())
            .or_insert(0) += 1;
        for (fk, &fv) in &b.flags {
            if fv {
                *flag_counts.entry(fk.clone()).or_insert(0) += 1;
            }
        }
        *by_modmask.entry(b.modmask.to_string()).or_insert(0) += 1;
        if b.generated {
            generated_binds += 1;
        }
        match b.parse_status.as_str() {
            "partial" => partial += 1,
            "unsupported" => unsupported += 1,
            "unresolved" => unresolved += 1,
            _ => {}
        }
    }

    StatsRecord {
        total_binds: binds.len(),
        disabled_binds: 0,
        by_type,
        by_dispatcher_path,
        flag_counts,
        by_modmask,
        generated_binds,
        partial,
        unsupported,
        unresolved,
        ignored_calls: ignored_calls.clone(),
        ignored_keywords: ignored_keywords.clone(),
        sandbox,
        sidecar: crate::models::SidecarStats::default(),
        conflicts: crate::models::ConflictStats::default(),
    }
}

fn read_lines_preserved<'a>(
    file_path: &str,
    cache: &'a mut HashMap<String, Vec<String>>,
) -> &'a [String] {
    if !cache.contains_key(file_path) {
        let lines = match fs::read(file_path) {
            Ok(mut raw) => {
                if raw.starts_with(&[0xEF, 0xBB, 0xBF]) {
                    raw.drain(..3);
                }
                let text = String::from_utf8_lossy(&raw);
                text.split_inclusive('\n')
                    .map(|ln| ln.trim_end_matches(&['\r', '\n'][..]).to_string())
                    .collect()
            }
            Err(_) => Vec::new(),
        };
        cache.insert(file_path.to_string(), lines);
    }
    cache.get(file_path).map(|v| v.as_slice()).unwrap_or(&[])
}

fn map_opt_flag(k: &str) -> Option<&'static str> {
    match k {
        "locked" => Some("locked"),
        "repeating" | "repeat" => Some("repeating"),
        "release" => Some("release"),
        "mouse" => Some("mouse"),
        "non_consuming" => Some("non_consuming"),
        "long_press" => Some("long_press"),
        "transparent" => Some("transparent"),
        "ignore_mods" => Some("ignore_mods"),
        _ => None,
    }
}

pub fn normalize_lua_output(
    raw: &RawRecorderOutput,
    entrypoint: &Path,
) -> (Vec<BindRecord>, Vec<FileRecord>, Vec<Diagnostic>, StatsRecord) {
    let abs_entry = normalize_abspath(entrypoint).to_string_lossy().to_string();
    let mut diagnostics = raw.diagnostics.clone();
    let mut lines_cache: HashMap<String, Vec<String>> = HashMap::new();

    // Build FileRecord list
    let mut files: Vec<FileRecord> = Vec::new();
    let mut seen_files: HashSet<String> = HashSet::new();
    if Path::new(&abs_entry).is_file() {
        if let Ok(rec) = build_file_record(Path::new(&abs_entry), "entrypoint") {
            seen_files.insert(rec.path.clone());
            files.push(rec);
        }
    }
    for f in &raw.files_loaded {
        let af = normalize_abspath(Path::new(f)).to_string_lossy().to_string();
        if seen_files.insert(af.clone()) && Path::new(&af).is_file() {
            if let Ok(rec) = build_file_record(Path::new(&af), "loaded") {
                files.push(rec);
            }
        }
    }

    // Count occurrences per (source_file, source_line)
    let mut site_counts: HashMap<(String, usize), usize> = HashMap::new();
    for rb in &raw.binds {
        let sf = rb
            .get("source_file")
            .and_then(|v| v.as_str())
            .map(|s| normalize_abspath(Path::new(s)).to_string_lossy().to_string())
            .unwrap_or_else(|| abs_entry.clone());
        let sl = rb.get("source_line").and_then(|v| v.as_u64()).unwrap_or(1) as usize;
        *site_counts.entry((sf, sl)).or_insert(0) += 1;
    }

    let mut site_seen: HashMap<(String, usize), usize> = HashMap::new();
    let mut binds: Vec<BindRecord> = Vec::with_capacity(raw.binds.len());

    for rb in &raw.binds {
        let source_file = rb
            .get("source_file")
            .and_then(|v| v.as_str())
            .map(|s| normalize_abspath(Path::new(s)).to_string_lossy().to_string())
            .unwrap_or_else(|| abs_entry.clone());
        let source_line = rb.get("source_line").and_then(|v| v.as_u64()).unwrap_or(1) as usize;
        let occ = rb
            .get("occurrence")
            .and_then(|v| v.as_u64())
            .map(|n| n as usize)
            .unwrap_or_else(|| {
                let e = site_seen
                    .entry((source_file.clone(), source_line))
                    .or_insert(0);
                let cur = *e;
                *e += 1;
                cur
            });
        let occ_at_site = rb
            .get("occurrences_at_site")
            .and_then(|v| v.as_u64())
            .map(|n| n as usize)
            .unwrap_or_else(|| {
                *site_counts
                    .get(&(source_file.clone(), source_line))
                    .unwrap_or(&1)
            });

        let keys_raw = rb
            .get("keys")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .trim()
            .to_string();

        // Parse modifiers & key from keys_raw (format "MOD + KEY" or "MOD, KEY" or single "KEY")
        let (mod_tokens, key_str, mods_raw): (Vec<String>, String, String) =
            if let Some(m_arr) = rb.get("modifiers").and_then(|v| v.as_array()) {
                let toks: Vec<String> = m_arr
                    .iter()
                    .filter_map(|v| v.as_str().map(|s| s.to_string()))
                    .collect();
                let k = rb
                    .get("key")
                    .and_then(|v| v.as_str())
                    .unwrap_or("")
                    .trim()
                    .to_string();
                let mr = toks.join(" ");
                (toks, k, mr)
            } else if keys_raw.contains(',') {
                let mut parts = keys_raw.splitn(2, ',');
                let m_part = parts.next().unwrap_or("").trim();
                let k_part = parts.next().unwrap_or("").trim().to_string();
                let toks: Vec<String> = mod_split_re()
                    .split(m_part)
                    .filter(|s| !s.is_empty())
                    .map(|s| s.to_string())
                    .collect();
                (toks, k_part, m_part.to_string())
            } else if keys_raw == "+" {
                (Vec::new(), "+".to_string(), String::new())
            } else {
                // Handle literal "+" key at the end like "SUPER + +" or "SUPER++"
                let (prefix_str, trailing_plus) = if let Some(stripped) = keys_raw.strip_suffix('+') {
                    let trimmed = stripped.trim_end();
                    if let Some(before_sep) = trimmed.strip_suffix('+') {
                        (before_sep.trim_end(), true)
                    } else if trimmed.is_empty() {
                        ("", true)
                    } else {
                        (keys_raw.as_str(), false)
                    }
                } else {
                    (keys_raw.as_str(), false)
                };
                if trailing_plus {
                    let m_toks: Vec<String> = prefix_str
                        .split('+')
                        .map(|s| s.trim())
                        .filter(|s| !s.is_empty())
                        .map(|s| s.to_string())
                        .collect();
                    let mr = m_toks.join(" + ");
                    (m_toks, "+".to_string(), mr)
                } else {
                    let parts: Vec<&str> = keys_raw
                        .split('+')
                        .map(|s| s.trim())
                        .filter(|s| !s.is_empty())
                        .collect();
                    if parts.is_empty() {
                        (Vec::new(), String::new(), String::new())
                    } else if parts.len() == 1 {
                        (Vec::new(), parts[0].to_string(), String::new())
                    } else {
                        let k = parts[parts.len() - 1].to_string();
                        let m_toks: Vec<String> =
                            parts[..parts.len() - 1].iter().map(|s| s.to_string()).collect();
                        let mr = m_toks.join(" + ");
                        (m_toks, k, mr)
                    }
                }
            };

        let parsed_mods = resolve_modifier_tokens(&mod_tokens);
        let key_kind = classify_key_kind(&key_str).to_string();

        // Flags
        let mut flags = default_flags();
        let mut flags_extra: BTreeMap<String, Value> = BTreeMap::new();
        if let Some(opts) = rb.get("opts").and_then(|v| v.as_object()) {
            for (k, v) in opts {
                if let Some(canon) = map_opt_flag(k) {
                    if let Some(b) = v.as_bool() {
                        flags.insert(canon.to_string(), b);
                    }
                } else if k != "description" && k != "desc" {
                    flags_extra.insert(k.clone(), v.clone());
                }
            }
        }
        if let Some(fl) = rb.get("flags").and_then(|v| v.as_object()) {
            for (k, v) in fl {
                if let Some(canon) = map_opt_flag(k) {
                    if let Some(b) = v.as_bool() {
                        flags.insert(canon.to_string(), b);
                    }
                } else {
                    flags_extra.insert(k.clone(), v.clone());
                }
            }
        }

        let description = rb
            .get("description")
            .and_then(|v| v.as_str())
            .map(|s| s.to_string())
            .or_else(|| {
                rb.get("opts")
                    .and_then(|o| o.get("description").or_else(|| o.get("desc")))
                    .and_then(|v| v.as_str())
                    .map(|s| s.to_string())
            });

        let bind_type = rb
            .get("bind_type")
            .and_then(|v| v.as_str())
            .map(|s| s.to_string())
            .unwrap_or_else(|| derive_bind_type_from_flags(&flags, description.is_some()));

        // Dispatcher
        let dsp_obj = rb.get("dispatcher").and_then(|v| v.as_object());
        let dsp_kind = dsp_obj
            .and_then(|d| d.get("kind").and_then(|v| v.as_str()))
            .unwrap_or("builtin");
        let dsp_path = dsp_obj
            .and_then(|d| d.get("path").and_then(|v| v.as_str()))
            .unwrap_or("unknown")
            .to_string();
        let dsp_args: Vec<Value> = dsp_obj
            .and_then(|d| d.get("args").and_then(|v| v.as_array()))
            .cloned()
            .unwrap_or_default();
        let arg_summary = summarize_dispatcher_args(&dsp_args);
        let callback_line = dsp_obj
            .and_then(|d| d.get("callback_line").and_then(|v| v.as_u64()))
            .map(|n| n as usize);

        let submap = rb
            .get("submap")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .to_string();

        let file_lines = read_lines_preserved(&source_file, &mut lines_cache);
        let original_line = extract_lua_statement_span(file_lines, source_line);
        let declared_via = rb
            .get("declared_via")
            .and_then(|v| v.as_str())
            .map(|s| s.to_string())
            .or_else(|| {
                declared_via_re()
                    .captures(&original_line)
                    .map(|c| c[1].to_string())
            });

        let trace: Vec<TraceFrame> = rb
            .get("trace")
            .and_then(|v| v.as_array())
            .map(|arr| {
                arr.iter()
                    .filter_map(|t| {
                        let obj = t.as_object()?;
                        let file_s = obj
                            .get("file")
                            .and_then(|v| v.as_str())
                            .filter(|s| !s.is_empty())
                            .unwrap_or(&source_file)
                            .to_string();
                        Some(TraceFrame {
                            file: file_s,
                            line: obj.get("line").and_then(|v| v.as_u64()).unwrap_or(0) as usize,
                            what: obj
                                .get("what")
                                .and_then(|v| v.as_str())
                                .unwrap_or("Lua")
                                .to_string(),
                            istailcall: obj
                                .get("istailcall")
                                .and_then(|v| v.as_bool())
                                .unwrap_or(false),
                        })
                    })
                    .collect()
            })
            .unwrap_or_default();

        let keys_for_id = if !keys_raw.is_empty() {
            keys_raw.clone()
        } else if parsed_mods.modifiers.is_empty() {
            key_str.clone()
        } else {
            format!("{} + {key_str}", parsed_mods.modifiers.join(" + "))
        };
        let id = compute_bind_id(&source_file, source_line, occ, &keys_for_id, &dsp_path);

        let raw_parse_status = rb.get("parse_status").and_then(|v| v.as_str());
        let parse_status = if let Some(ps) = raw_parse_status.filter(|s| *s != "ok") {
            ps.to_string()
        } else if !parsed_mods.unknown_tokens.is_empty() {
            diagnostics.push(Diagnostic {
                level: "warning".to_string(),
                code: "unknown_modifier".to_string(),
                message: format!(
                    "Unknown modifier token(s): {}",
                    parsed_mods.unknown_tokens.join(", ")
                ),
                file: Some(source_file.clone()),
                line: Some(source_line),
            });
            "partial".to_string()
        } else if dsp_kind == "lua_callback" || dsp_path == "<lua-function>" || dsp_path == "unknown" {
            "unsupported".to_string()
        } else {
            "ok".to_string()
        };

        binds.push(BindRecord {
            id,
            language: "lua".to_string(),
            bind_type,
            declared_via,
            modifiers: parsed_mods.modifiers,
            modifiers_raw: mods_raw,
            modmask: parsed_mods.modmask,
            key: key_str.clone(),
            key_kind,
            key_raw: Some(key_str),
            keys_raw: keys_for_id,
            args_raw: if arg_summary.is_empty() { None } else { Some(arg_summary.clone()) },
            flags,
            flags_extra,
            description,
            description_effective: EffectiveDescription {
                text: String::new(),
                source: "derived".to_string(),
                generic: true,
            },
            category: "Other".to_string(),
            category_source: "derived".to_string(),
            conflict_ids: Vec::new(),
            dispatcher: DispatcherInfo {
                path: dsp_path,
                args: dsp_args,
                arg_summary,
                callback_line,
            },
            submap,
            source_file,
            source_line,
            original_line,
            original_line_number: source_line,
            generated: occ_at_site > 1,
            occurrence: occ,
            occurrences_at_site: occ_at_site,
            trace,
            parse_status,
        });
    }

    populate_bind_descriptions(&mut binds);
    let stats = compute_stats(&binds, &raw.ignored_calls, &BTreeMap::new(), raw.sandbox.clone());
    (binds, files, diagnostics, stats)
}
