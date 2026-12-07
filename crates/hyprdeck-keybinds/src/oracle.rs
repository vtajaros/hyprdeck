//! Live `hyprctl binds -j` oracle comparator.

use crate::conflicts::normalize_key;
use crate::models::BindRecord;
use serde_json::{json, Value};
use std::collections::BTreeMap;

type OracleSig = (String, i64, String, bool, bool, bool, bool, bool, String);

fn short_dispatcher(dsp: &str) -> String {
    let s = dsp.trim().trim_start_matches("hl.dsp.");
    match s {
        "exec_cmd" => "exec".to_string(),
        "window.close" => "killactive".to_string(),
        "window.toggle_floating" => "togglefloating".to_string(),
        "window.fullscreen" => "fullscreen".to_string(),
        "window.focus" => "movefocus".to_string(),
        "window.move" => "movewindow".to_string(),
        "window.swap" => "swapwindow".to_string(),
        "window.resize" => "resizeactive".to_string(),
        "workspace.switch" => "workspace".to_string(),
        "workspace.move_to" => "movetoworkspace".to_string(),
        "workspace.move_to_silent" => "movetoworkspacesilent".to_string(),
        "workspace.toggle_special" => "togglespecialworkspace".to_string(),
        other => other.rsplit('.').next().unwrap_or(other).to_lowercase(),
    }
}

fn sig_to_json(sig: &OracleSig) -> Value {
    json!({
        "submap": sig.0,
        "modmask": sig.1,
        "key": sig.2,
        "locked": sig.3,
        "repeat": sig.4,
        "release": sig.5,
        "mouse": sig.6,
        "non_consuming": sig.7,
        "dispatcher": sig.8,
    })
}

pub fn compare_with_oracle(parsed_binds: &[BindRecord], live_binds: &[Value]) -> Value {
    let parsed_seq: Vec<OracleSig> = parsed_binds
        .iter()
        .filter(|b| b.submap != "hks_record")
        .map(|b| {
            (
                b.submap.clone(),
                b.modmask,
                normalize_key(&b.key),
                *b.flags.get("locked").unwrap_or(&false),
                *b.flags.get("repeat").unwrap_or(&false),
                *b.flags.get("release").unwrap_or(&false),
                *b.flags.get("mouse").unwrap_or(&false),
                *b.flags.get("non_consuming").unwrap_or(&false),
                short_dispatcher(&b.dispatcher.path),
            )
        })
        .collect();

    let mut live_seq: Vec<OracleSig> = Vec::new();
    for lb in live_binds {
        let sm = lb
            .get("submap")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .to_string();
        if sm == "hks_record" {
            continue;
        }
        let mm = lb.get("modmask").and_then(|v| v.as_i64()).unwrap_or(0);
        let k = lb
            .get("key")
            .and_then(|v| v.as_str())
            .map(normalize_key)
            .unwrap_or_default();
        if k.is_empty() {
            continue;
        }
        let locked = lb.get("locked").and_then(|v| v.as_bool()).unwrap_or(false);
        let repeat = lb.get("repeat").and_then(|v| v.as_bool()).unwrap_or(false);
        let release = lb.get("release").and_then(|v| v.as_bool()).unwrap_or(false);
        let mouse = lb.get("mouse").and_then(|v| v.as_bool()).unwrap_or(false);
        let non_consuming = lb.get("non_consuming").and_then(|v| v.as_bool()).unwrap_or(false);
        let dsp = lb
            .get("dispatcher")
            .and_then(|v| v.as_str())
            .map(short_dispatcher)
            .unwrap_or_default();
        live_seq.push((sm, mm, k, locked, repeat, release, mouse, non_consuming, dsp));
    }

    let mut parsed_counts: BTreeMap<&OracleSig, usize> = BTreeMap::new();
    for s in &parsed_seq {
        *parsed_counts.entry(s).or_insert(0) += 1;
    }
    let mut live_counts: BTreeMap<&OracleSig, usize> = BTreeMap::new();
    for s in &live_seq {
        *live_counts.entry(s).or_insert(0) += 1;
    }

    let mut missing_in_parser: Vec<Value> = Vec::new();
    for (sig, &lc) in &live_counts {
        let pc = *parsed_counts.get(sig).unwrap_or(&0);
        for _ in pc..lc {
            missing_in_parser.push(sig_to_json(sig));
        }
    }
    let mut extra_in_parser: Vec<Value> = Vec::new();
    for (sig, &pc) in &parsed_counts {
        let lc = *live_counts.get(sig).unwrap_or(&0);
        for _ in lc..pc {
            extra_in_parser.push(sig_to_json(sig));
        }
    }

    let matched = missing_in_parser.is_empty() && extra_in_parser.is_empty();
    let count_match = parsed_seq.len() == live_seq.len();
    let order_match = parsed_seq == live_seq;

    json!({
        "ok": matched,
        "matched": matched,
        "count_match": count_match,
        "order_match": order_match,
        "parser_count": parsed_seq.len(),
        "parsed_count": parsed_seq.len(),
        "live_count": live_seq.len(),
        "missing_in_parser": missing_in_parser,
        "extra_in_parser": extra_in_parser,
    })
}
