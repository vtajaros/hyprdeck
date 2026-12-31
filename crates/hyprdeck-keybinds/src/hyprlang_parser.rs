//! Hyprlang (.conf) recursive line-state-machine parser for HyprDeck.

use crate::describe::populate_bind_descriptions;
use crate::discovery::{build_file_record, Diagnostic, FileRecord};
use crate::lua_normalizer::{compute_bind_id, compute_stats};
use crate::models::{
    default_flags, BindRecord, DispatcherInfo, EffectiveDescription, StatsRecord, UnbindRecord,
};
use crate::modifiers::{classify_key_kind, letter_to_flag, resolve_modifier_tokens};
use hyprdeck_core::env::{normalize_abspath, EnvMap};
use regex::Regex;
use serde_json::Value;
use std::collections::{BTreeMap, HashMap, HashSet};
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::OnceLock;

const MAX_SOURCE_DEPTH: usize = 16;

fn var_def_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"^\$([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)$").unwrap())
}

fn bind_kw_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"^(bind[a-zA-Z]*|unbind)\s*=\s*(.*)$").unwrap())
}

fn submap_kw_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"^submap\s*=\s*(.*)$").unwrap())
}

fn source_kw_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"^source\s*=\s*(.*)$").unwrap())
}

fn ident_prefix_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"^[A-Za-z_][A-Za-z0-9_]*").unwrap())
}

fn mod_split_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"[\s+]+").unwrap())
}

/// Strip `#` comments while converting `##` into a literal `#`.
pub fn strip_hyprlang_comment(line: &str) -> String {
    let mut out = String::with_capacity(line.len());
    let chars: Vec<char> = line.chars().collect();
    let mut i = 0;
    while i < chars.len() {
        if chars[i] == '#' {
            if i + 1 < chars.len() && chars[i + 1] == '#' {
                out.push('#');
                i += 2;
                continue;
            }
            break;
        }
        out.push(chars[i]);
        i += 1;
    }
    out
}

/// Expand `$var` references longest-name-first, preserving `$(` untouched.
pub fn expand_variables(text: &str, variables: &HashMap<String, String>) -> (String, Vec<String>) {
    if !text.contains('$') {
        return (text.to_string(), Vec::new());
    }
    let mut sorted_vars: Vec<&String> = variables.keys().collect();
    sorted_vars.sort_by_key(|a| std::cmp::Reverse(a.len()));

    let mut unresolved = Vec::new();
    let mut out = String::with_capacity(text.len());
    let bytes = text.as_bytes();
    let n = bytes.len();
    let mut i = 0;

    while i < n {
        if bytes[i] != b'$' {
            let ch = text[i..].chars().next().unwrap();
            out.push(ch);
            i += ch.len_utf8();
            continue;
        }
        if i + 1 < n && bytes[i + 1] == b'(' {
            out.push_str("$(");
            i += 2;
            continue;
        }

        let rest = &text[i + 1..];
        let mut matched: Option<&str> = None;
        for &vname in &sorted_vars {
            if rest.starts_with(vname.as_str()) {
                matched = Some(vname.as_str());
                break;
            }
        }
        if let Some(vn) = matched {
            if let Some(val) = variables.get(vn) {
                out.push_str(val);
            }
            i += 1 + vn.len();
            continue;
        }

        if let Some(m) = ident_prefix_re().find(rest) {
            let uname = m.as_str();
            unresolved.push(uname.to_string());
            out.push('$');
            out.push_str(uname);
            i += 1 + uname.len();
        } else {
            out.push('$');
            i += 1;
        }
    }

    (out, unresolved)
}

struct ParserState<'a> {
    env: &'a EnvMap,
    variables: HashMap<String, String>,
    current_submap: String,
    binds: Vec<BindRecord>,
    unbinds: Vec<UnbindRecord>,
    diagnostics: Vec<Diagnostic>,
    ignored_keywords: BTreeMap<String, i64>,
    files: Vec<FileRecord>,
    files_seen: HashSet<String>,
    active_real_stack: Vec<PathBuf>,
    site_occurrences: HashMap<(String, usize), usize>,
}

fn expand_source_path(raw: &str, base_dir: &Path, env: &EnvMap) -> PathBuf {
    let home = env.home_dir().to_string_lossy().to_string();
    let mut p = raw.trim().to_string();
    p = p.replace("${HOME}", &home).replace("$HOME", &home);
    let pb = env.expand_tilde(&p);
    if pb.is_absolute() {
        normalize_abspath(&pb)
    } else {
        normalize_abspath(&base_dir.join(pb))
    }
}

fn parse_file_recursive(file_path: &Path, role: &str, depth: usize, state: &mut ParserState<'_>) {
    if depth > MAX_SOURCE_DEPTH {
        state.diagnostics.push(Diagnostic {
            level: "error".to_string(),
            code: "source_depth_exceeded".to_string(),
            message: format!("Max source depth ({MAX_SOURCE_DEPTH}) exceeded at {}", file_path.display()),
            file: Some(file_path.to_string_lossy().to_string()),
            line: None,
        });
        return;
    }

    let abs_path = normalize_abspath(file_path);
    let real_path = fs::canonicalize(&abs_path).unwrap_or_else(|_| abs_path.clone());
    if state.active_real_stack.contains(&real_path) {
        state.diagnostics.push(Diagnostic {
            level: "warning".to_string(),
            code: "source_cycle".to_string(),
            message: format!("Circular source detected: {}", abs_path.display()),
            file: Some(abs_path.to_string_lossy().to_string()),
            line: None,
        });
        return;
    }

    let abs_str = abs_path.to_string_lossy().to_string();
    if state.files_seen.insert(abs_str.clone()) {
        if let Ok(rec) = build_file_record(&abs_path, role) {
            state.files.push(rec);
        }
    }

    let Ok(raw_bytes) = fs::read(&abs_path) else {
        state.diagnostics.push(Diagnostic {
            level: "warning".to_string(),
            code: "source_missing".to_string(),
            message: format!("Could not read config file: {abs_str}"),
            file: Some(abs_str),
            line: None,
        });
        return;
    };
    let text = String::from_utf8_lossy(if raw_bytes.starts_with(&[0xEF, 0xBB, 0xBF]) {
        &raw_bytes[3..]
    } else {
        &raw_bytes[..]
    });

    state.active_real_stack.push(real_path);
    let base_dir = abs_path.parent().unwrap_or_else(|| Path::new("/"));
    let mut section_stack: Vec<String> = Vec::new();

    for (idx, raw_line) in text.lines().enumerate() {
        let line_no = idx + 1;
        let uncommented = strip_hyprlang_comment(raw_line);
        let stripped = uncommented.trim();
        if stripped.is_empty() {
            continue;
        }

        if stripped == "}" {
            section_stack.pop();
            continue;
        }
        if let Some(prefix) = stripped.strip_suffix('{') {
            let sec_name = prefix.trim().to_string();
            if !sec_name.is_empty() && !sec_name.contains('=') {
                section_stack.push(sec_name);
                continue;
            }
        }

        if let Some(caps) = var_def_re().captures(stripped) {
            let vname = caps[1].to_string();
            let (expanded, _) = expand_variables(caps[2].trim(), &state.variables);
            state.variables.insert(vname, expanded);
            continue;
        }

        if !section_stack.is_empty() {
            if let Some((kw, _)) = stripped.split_once('=') {
                let k = kw.trim();
                if !k.is_empty() {
                    let full_k = format!("{}.{k}", section_stack.join("."));
                    *state.ignored_keywords.entry(full_k).or_insert(0) += 1;
                }
            }
            continue;
        }

        if let Some(caps) = source_kw_re().captures(stripped) {
            let (expanded, _) = expand_variables(caps[1].trim(), &state.variables);
            let pattern_path = expand_source_path(&expanded, base_dir, state.env);
            let pattern_str = pattern_path.to_string_lossy().to_string();
            if pattern_str.contains('*') || pattern_str.contains('?') || pattern_str.contains('[') {
                if let Ok(paths) = glob::glob(&pattern_str) {
                    let mut matched: Vec<PathBuf> = paths.filter_map(|p| p.ok()).collect();
                    matched.sort();
                    for mp in matched {
                        if mp.is_file() {
                            parse_file_recursive(&mp, "loaded", depth + 1, state);
                        }
                    }
                }
            } else {
                parse_file_recursive(&pattern_path, "loaded", depth + 1, state);
            }
            continue;
        }

        if let Some(caps) = submap_kw_re().captures(stripped) {
            let (expanded, _) = expand_variables(caps[1].trim(), &state.variables);
            let sm = expanded.trim();
            state.current_submap = if sm.eq_ignore_ascii_case("reset") {
                String::new()
            } else {
                sm.to_string()
            };
            continue;
        }

        if let Some(caps) = bind_kw_re().captures(stripped) {
            let kw = caps[1].to_lowercase();
            let rhs_raw = caps[2].trim();

            if kw == "unbind" {
                let raw_parts: Vec<&str> = rhs_raw.splitn(2, ',').map(|s| s.trim()).collect();
                if raw_parts.len() == 2 {
                    let (mods_exp, _) = expand_variables(raw_parts[0], &state.variables);
                    let (key_exp, _) = expand_variables(raw_parts[1], &state.variables);
                    let mod_toks: Vec<&str> = mod_split_re()
                        .split(&mods_exp)
                        .filter(|s| !s.is_empty())
                        .collect();
                    let pm = resolve_modifier_tokens(&mod_toks);
                    state.unbinds.push(UnbindRecord {
                        modifiers: pm.modifiers,
                        modifiers_raw: raw_parts[0].to_string(),
                        modmask: pm.modmask,
                        key: key_exp,
                        key_raw: raw_parts[1].to_string(),
                        submap: state.current_submap.clone(),
                        source_file: abs_str.clone(),
                        source_line: line_no,
                        original_line: raw_line.to_string(),
                        parse_status: "ok".to_string(),
                    });
                }
                continue;
            }

            let suffix = &kw[4..]; // after "bind"
            let mut flags = default_flags();
            let mut flags_extra: BTreeMap<String, Value> = BTreeMap::new();
            let mut has_desc = false;
            let mut has_unknown_flag = false;
            for ch in suffix.chars() {
                if let Some(fname) = letter_to_flag(ch) {
                    if fname == "has_description" {
                        has_desc = true;
                    } else if flags.contains_key(fname) {
                        flags.insert(fname.to_string(), true);
                    } else {
                        flags_extra.insert(fname.to_string(), Value::Bool(true));
                    }
                } else {
                    has_unknown_flag = true;
                    flags_extra.insert(ch.to_string(), Value::Bool(true));
                    state.diagnostics.push(Diagnostic {
                        level: "warning".to_string(),
                        code: "unknown_bind_flag".to_string(),
                        message: format!("Unknown bind flag letter '{ch}' in {kw}"),
                        file: Some(abs_str.clone()),
                        line: Some(line_no),
                    });
                }
            }

            // Split on commas BEFORE expanding $variables so variables containing commas
            // don't corrupt field boundaries.
            let max_splits = if has_desc { 4 } else { 3 };
            let raw_parts: Vec<&str> = rhs_raw.splitn(max_splits + 1, ',').map(|s| s.trim()).collect();
            let min_parts = if has_desc { 4 } else { 3 };
            if raw_parts.len() < min_parts {
                state.diagnostics.push(Diagnostic {
                    level: "warning".to_string(),
                    code: "malformed_bind".to_string(),
                    message: format!("Malformed {kw} statement (expected at least {min_parts} fields)"),
                    file: Some(abs_str.clone()),
                    line: Some(line_no),
                });
                continue;
            }

            let mut unresolved: Vec<String> = Vec::new();
            let mods_raw = raw_parts[0].to_string();
            let key_raw = raw_parts[1].to_string();
            let (mods_exp, u1) = expand_variables(&mods_raw, &state.variables);
            let (key, u2) = expand_variables(&key_raw, &state.variables);
            unresolved.extend(u1);
            unresolved.extend(u2);

            let (description, dsp_path, arg_raw, arg_str) = if has_desc {
                let (d_exp, u3) = expand_variables(raw_parts[2], &state.variables);
                let (dp_exp, u4) = expand_variables(raw_parts[3], &state.variables);
                let a_raw = raw_parts.get(4).copied().unwrap_or("").to_string();
                let (a_exp, u5) = expand_variables(&a_raw, &state.variables);
                unresolved.extend(u3);
                unresolved.extend(u4);
                unresolved.extend(u5);
                (Some(d_exp), dp_exp, a_raw, a_exp)
            } else {
                let (dp_exp, u3) = expand_variables(raw_parts[2], &state.variables);
                let a_raw = raw_parts.get(3).copied().unwrap_or("").to_string();
                let (a_exp, u4) = expand_variables(&a_raw, &state.variables);
                unresolved.extend(u3);
                unresolved.extend(u4);
                (None, dp_exp, a_raw, a_exp)
            };

            let mod_toks: Vec<&str> = mod_split_re()
                .split(&mods_exp)
                .filter(|s| !s.is_empty())
                .collect();
            let pm = resolve_modifier_tokens(&mod_toks);
            let occ = {
                let e = state
                    .site_occurrences
                    .entry((abs_str.clone(), line_no))
                    .or_insert(0);
                let cur = *e;
                *e += 1;
                cur
            };
            let keys_raw = if mods_raw.is_empty() {
                format!(", {key_raw}")
            } else {
                format!("{mods_raw}, {key_raw}")
            };
            let id = compute_bind_id(&abs_str, line_no, occ, &keys_raw, &dsp_path);
            let args_vec = if arg_str.is_empty() {
                Vec::new()
            } else {
                vec![Value::String(arg_str.clone())]
            };

            let parse_status = if has_unknown_flag {
                "unsupported"
            } else if !unresolved.is_empty() {
                "unresolved"
            } else if !pm.unknown_tokens.is_empty() {
                "partial"
            } else {
                "ok"
            };

            state.binds.push(BindRecord {
                id,
                language: "hyprlang".to_string(),
                bind_type: kw.clone(),
                declared_via: Some(kw),
                modifiers: pm.modifiers,
                modifiers_raw: mods_raw,
                modmask: pm.modmask,
                key: key.clone(),
                key_kind: classify_key_kind(&key).to_string(),
                key_raw: Some(key_raw),
                keys_raw,
                args_raw: if arg_raw.is_empty() { None } else { Some(arg_raw) },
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
                    args: args_vec,
                    arg_summary: arg_str,
                    callback_line: None,
                },
                submap: state.current_submap.clone(),
                source_file: abs_str.clone(),
                source_line: line_no,
                original_line: raw_line.to_string(),
                original_line_number: line_no,
                generated: false,
                occurrence: occ,
                occurrences_at_site: 1,
                trace: vec![crate::models::TraceFrame {
                    file: abs_str.clone(),
                    line: line_no,
                    what: "hyprlang".to_string(),
                    istailcall: false,
                }],
                parse_status: parse_status.to_string(),
            });
            continue;
        }

        if let Some((kw, _)) = stripped.split_once('=') {
            let k = kw.trim().to_string();
            if !k.is_empty() {
                *state.ignored_keywords.entry(k).or_insert(0) += 1;
            }
        }
    }

    state.active_real_stack.pop();
}

pub fn parse_hyprlang_config(
    entrypoint: &Path,
    env: &EnvMap,
) -> (
    Vec<BindRecord>,
    Vec<UnbindRecord>,
    Vec<FileRecord>,
    Vec<Diagnostic>,
    StatsRecord,
) {
    let mut state = ParserState {
        env,
        variables: HashMap::new(),
        current_submap: String::new(),
        binds: Vec::new(),
        unbinds: Vec::new(),
        diagnostics: Vec::new(),
        ignored_keywords: BTreeMap::new(),
        files: Vec::new(),
        files_seen: HashSet::new(),
        active_real_stack: Vec::new(),
        site_occurrences: HashMap::new(),
    };
    parse_file_recursive(entrypoint, "entrypoint", 0, &mut state);
    for b in &mut state.binds {
        let total = *state
            .site_occurrences
            .get(&(b.source_file.clone(), b.source_line))
            .unwrap_or(&1);
        b.occurrences_at_site = total;
        if total > 1 {
            b.generated = true;
        }
    }
    populate_bind_descriptions(&mut state.binds);
    let stats = compute_stats(&state.binds, &BTreeMap::new(), &state.ignored_keywords, None);
    (
        state.binds,
        state.unbinds,
        state.files,
        state.diagnostics,
        stats,
    )
}
