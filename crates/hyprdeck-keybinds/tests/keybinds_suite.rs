//! Comprehensive unit and integration tests for `hyprdeck-keybinds`.

use hyprdeck_core::env::EnvMap;
use hyprdeck_keybinds::codegen::{
    generate_hyprlang_bind_line, generate_lua_bind_line, normalize_mods_ordered,
    validate_code_tokens, validate_required_args,
};
use hyprdeck_keybinds::conflicts::{check_candidate_conflict, detect_conflicts, normalize_key};
use hyprdeck_keybinds::describe::derive_description_and_category;
use hyprdeck_keybinds::disabled::scan_disabled_binds;
use hyprdeck_keybinds::discovery::build_file_record;
use hyprdeck_keybinds::editor::{edit_add, edit_comment_out, edit_delete, edit_replace, edit_uncomment};
use hyprdeck_keybinds::hyprlang_parser::{
    expand_variables, parse_hyprlang_config, strip_hyprlang_comment,
};
use hyprdeck_keybinds::lua_normalizer::{
    compute_bind_id, extract_lua_statement_span, summarize_dispatcher_args,
};
use hyprdeck_keybinds::models::{default_flags, BindRecord, DispatcherInfo, EffectiveDescription};
use hyprdeck_keybinds::modifiers::{
    classify_key_kind, derive_bind_type_from_flags, flag_to_letter, letter_to_flag, modifier_alias,
    modifier_bit, resolve_modifier_tokens,
};
use hyprdeck_keybinds::oracle::compare_with_oracle;
use hyprdeck_keybinds::scan::scan_config;
use hyprdeck_keybinds::sidecar_store::{sidecar_clear, sidecar_get, sidecar_list, sidecar_set};
use serde_json::{json, Value};
use std::collections::{BTreeMap, HashMap};
use std::fs;
use std::path::PathBuf;

#[allow(clippy::too_many_arguments)]
fn make_bind(
    id: &str,
    mods: &[&str],
    modmask: i64,
    key: &str,
    dispatcher: &str,
    args: &[&str],
    submap: &str,
    line: usize,
) -> BindRecord {
    BindRecord {
        id: id.to_string(),
        language: "hyprlang".to_string(),
        bind_type: "bind".to_string(),
        declared_via: Some("bind".to_string()),
        modifiers: mods.iter().map(|s| s.to_string()).collect(),
        modifiers_raw: mods.join(" "),
        modmask,
        key: key.to_string(),
        key_kind: classify_key_kind(key).to_string(),
        key_raw: Some(key.to_string()),
        keys_raw: format!("{} + {}", mods.join(" + "), key),
        args_raw: if args.is_empty() { None } else { Some(args.join(", ")) },
        flags: default_flags(),
        flags_extra: BTreeMap::new(),
        description: None,
        description_effective: EffectiveDescription {
            text: String::new(),
            source: "derived".to_string(),
            generic: false,
        },
        category: "Other".to_string(),
        category_source: "derived".to_string(),
        conflict_ids: Vec::new(),
        dispatcher: DispatcherInfo {
            path: dispatcher.to_string(),
            args: args.iter().map(|a| Value::String((*a).to_string())).collect(),
            arg_summary: args.join(", "),
            callback_line: None,
        },
        submap: submap.to_string(),
        source_file: "/tmp/hyprland.conf".to_string(),
        source_line: line,
        original_line: format!("bind = {}, {}, {}, {}", mods.join(" "), key, dispatcher, args.join(", ")),
        original_line_number: line,
        generated: false,
        occurrence: 1,
        occurrences_at_site: 1,
        trace: Vec::new(),
        parse_status: "ok".to_string(),
    }
}

fn isolated_temp_dir(tag: &str) -> PathBuf {
    let dir = std::env::temp_dir().join(format!(
        "hyprdeck_kb_test_{tag}_{}_{:?}",
        std::process::id(),
        std::thread::current().id()
    ));
    let _ = fs::remove_dir_all(&dir);
    fs::create_dir_all(&dir).unwrap();
    dir
}

#[test]
fn modifier_bits_aliases_flags_and_key_classification() {
    assert_eq!(modifier_bit("SUPER"), Some(64));
    assert_eq!(modifier_bit("CTRL"), Some(4));
    assert_eq!(modifier_bit("BOGUS"), None);
    assert_eq!(modifier_alias("MOD4"), Some("SUPER"));
    assert_eq!(modifier_alias("CONTROL"), Some("CTRL"));

    for letter in ['l', 'r', 'e', 'm', 't', 'i', 'o', 'n'] {
        let flag = letter_to_flag(letter).expect("known flag letter");
        assert_eq!(flag_to_letter(flag), Some(letter));
    }

    let parsed = resolve_modifier_tokens(&["Mod4", "Shift", "SUPER"]);
    assert_eq!(parsed.modifiers, vec!["SUPER", "SHIFT"]);
    assert_eq!(parsed.modmask, 64 | 1);
    assert!(parsed.unknown_tokens.is_empty());

    assert_eq!(classify_key_kind("mouse:272"), "mouse_button");
    assert_eq!(classify_key_kind("code:49"), "keycode");
    assert_eq!(classify_key_kind("Return"), "keysym");

    let mut flags = default_flags();
    flags.insert("locked".into(), true);
    flags.insert("repeating".into(), true);
    assert_eq!(derive_bind_type_from_flags(&flags, false), "bindel");
}

#[test]
fn conflict_detection_distinguishes_duplicates_submaps_and_candidates() {
    let mut binds = vec![
        make_bind("b1", &["SUPER"], 64, "Return", "exec", &["kitty"], "global", 10),
        make_bind("b2", &["SUPER"], 64, "return", "exec", &["alacritty"], "global", 20),
        make_bind("b3", &["SUPER"], 64, "Return", "exec", &["foot"], "resize", 30),
    ];
    let conflicts = detect_conflicts(&mut binds);
    assert_eq!(conflicts.len(), 1);
    assert_eq!(conflicts[0].submap, "global");
    assert_eq!(binds[0].conflict_ids.len(), 1);
    assert_eq!(binds[1].conflict_ids.len(), 1);
    assert!(binds[2].conflict_ids.is_empty());

    assert_eq!(normalize_key("slash"), "/");
    assert_eq!(normalize_key("backslash"), "\\");

    let check = check_candidate_conflict(&binds, &[], "SUPER", "Return", "global", Some("b1"), false, false);
    assert_eq!(check["has_conflicts"], json!(true));
    let clean = check_candidate_conflict(&binds, &[], "SUPER+ALT", "Z", "global", None, false, false);
    assert_eq!(clean["has_conflicts"], json!(false));
}

#[test]
fn hyprlang_comments_variables_submaps_and_disabled_binds() {
    assert_eq!(strip_hyprlang_comment("bind = SUPER, Q, killactive # close"), "bind = SUPER, Q, killactive ");
    assert_eq!(strip_hyprlang_comment("bind = SUPER, Q, exec, echo ##hi"), "bind = SUPER, Q, exec, echo #hi");

    let mut vars = HashMap::new();
    vars.insert("mainMod".into(), "SUPER".into());
    vars.insert("mainModShift".into(), "SUPER SHIFT".into());
    let (expanded, unresolved) = expand_variables("$mainModShift, Q, $missing", &vars);
    assert_eq!(expanded, "SUPER SHIFT, Q, $missing");
    assert_eq!(unresolved, vec!["missing"]);

    let dir = isolated_temp_dir("hyprlang");
    let sub = dir.join("extra.conf");
    fs::write(&sub, "bind = $mainMod, E, exec, dolphin\n").unwrap();
    let main_conf = dir.join("hyprland.conf");
    fs::write(
        &main_conf,
        "$mainMod = SUPER\n\
         bind = $mainMod, Return, exec, kitty\n\
         # HKS-disabled: bind = $mainMod, X, killactive\n\
         submap = resize\n\
         binde = , right, resizeactive, 10 0\n\
         submap = reset\n\
         source = ./extra.conf\n",
    )
    .unwrap();

    let env = EnvMap::from_map(HashMap::new());
    let (binds, _unbinds, files, _diags, _stats) = parse_hyprlang_config(&main_conf, &env);
    assert_eq!(files.len(), 2);
    assert_eq!(binds.len(), 3);
    assert!(binds.iter().any(|b| b.key == "Return" && b.submap.is_empty()));
    assert!(binds.iter().any(|b| b.key == "right" && b.submap == "resize" && b.flags.get("repeating") == Some(&true)));
    assert!(binds.iter().any(|b| b.key == "E" && b.dispatcher.arg_summary.contains("dolphin")));

    let f_rec = build_file_record(&main_conf, "entrypoint").unwrap();
    let disabled = scan_disabled_binds(&[f_rec], "hyprlang");
    assert_eq!(disabled.len(), 1);
    assert!(disabled[0].original_text.contains("killactive"));

    let _ = fs::remove_dir_all(&dir);
}

#[test]
fn lua_normalizer_helpers_and_codegen_validation() {
    let lines: Vec<String> = vec![
        "hl.bind(".into(),
        "  'SUPER + Q',".into(),
        "  hl.dsp.killactive()".into(),
        ")".into(),
    ];
    let span = extract_lua_statement_span(&lines, 1);
    assert!(span.contains("hl.dsp.killactive()"));

    assert_eq!(summarize_dispatcher_args(&[json!("kitty")]), "kitty");
    assert_eq!(summarize_dispatcher_args(&[json!("kitty"), json!(42)]), "[\"kitty\",42]");

    let id1 = compute_bind_id("/a.lua", 10, 1, "SUPER+Q", "killactive");
    let id2 = compute_bind_id("/a.lua", 10, 1, "SUPER+Q", "killactive");
    let id3 = compute_bind_id("/a.lua", 11, 1, "SUPER+Q", "killactive");
    assert_eq!(id1, id2);
    assert_ne!(id1, id3);

    assert!(validate_required_args("exec", None).is_err());
    assert!(validate_required_args("exec", Some("kitty")).is_ok());
    assert!(validate_required_args("killactive", None).is_ok());

    assert!(validate_code_tokens("exec", Some("echo 'unterminated")).is_err());
    assert!(validate_code_tokens("exec", Some("echo 'ok'")).is_ok());

    assert_eq!(normalize_mods_ordered("shift + super").unwrap(), vec!["SUPER", "SHIFT"]);
    assert!(generate_lua_bind_line("SUPER", "Return", "exec", Some("kitty"), None, None).is_ok());
    assert!(generate_hyprlang_bind_line("SUPER", "Return", "exec", Some("kitty"), None, None).is_ok());
}

#[test]
fn description_derivation_and_isolated_sidecar_lifecycle() {
    let b_win = make_bind("w1", &["SUPER"], 64, "Q", "killactive", &[], "global", 5);
    let (desc, cat) = derive_description_and_category(&b_win);
    assert!(!desc.text.is_empty());
    assert_eq!(cat, "Windows");

    let b_ws = make_bind("ws1", &["SUPER"], 64, "2", "workspace", &["2"], "global", 6);
    let (_, ws_cat) = derive_description_and_category(&b_ws);
    assert_eq!(ws_cat, "Workspaces");

    let dir = isolated_temp_dir("sidecar");
    let sidecar_path = dir.join("descriptions.json");
    let mut raw_env = HashMap::new();
    raw_env.insert("HOME".into(), dir.to_string_lossy().to_string());
    raw_env.insert("HYPRDECK_BACKUP_DIR".into(), dir.join("backups").to_string_lossy().to_string());
    raw_env.insert("HYPRDECK_SIDECAR".into(), sidecar_path.to_string_lossy().to_string());
    let env = EnvMap::from_map(raw_env);

    let set_res = sidecar_set(&b_win, Some("Close current window"), Some("Windows"), &env);
    assert_eq!(set_res["ok"], json!(true));

    let got = sidecar_get(&b_win, &env);
    assert_eq!(got["override"]["description"], json!("Close current window"));

    let list_all = sidecar_list(std::slice::from_ref(&b_win), false, &env);
    assert_eq!(list_all["overrides"].as_array().map(|a| a.len()), Some(1));
    let list_orphans = sidecar_list(&[b_ws], true, &env);
    assert_eq!(list_orphans["orphans"].as_array().map(|a| a.len()), Some(1));

    let cleared = sidecar_clear(Some(&b_win), None, None, None, None, &env);
    assert_eq!(cleared["ok"], json!(true));
    let after_clear = sidecar_list(&[b_win], false, &env);
    assert_eq!(after_clear["overrides"].as_array().map(|a| a.len()), Some(0));

    let _ = fs::remove_dir_all(&dir);
}

#[test]
fn oracle_detects_matches_and_missing_binds() {
    let binds = vec![
        make_bind("o1", &["SUPER"], 64, "Return", "exec", &["kitty"], "", 1),
        make_bind("o2", &["SUPER"], 64, "Q", "killactive", &[], "", 2),
    ];
    let live = vec![
        json!({"modmask": 64, "key": "Return", "dispatcher": "exec", "arg": "kitty", "submap": ""}),
        json!({"modmask": 64, "key": "M", "dispatcher": "exit", "arg": "", "submap": ""}),
    ];
    let report = compare_with_oracle(&binds, &live);
    assert_eq!(report["matched"], json!(false));
    assert_eq!(report["extra_in_parser"].as_array().map(|a| a.len()), Some(1));
    assert_eq!(report["missing_in_parser"].as_array().map(|a| a.len()), Some(1));
}

#[test]
fn editor_add_disable_enable_replace_and_delete_roundtrip() {
    let dir = isolated_temp_dir("editor");
    let cfg_dir = dir.join("hypr");
    let backup_dir = dir.join("backups");
    let sidecar_path = dir.join("descriptions.json");
    fs::create_dir_all(&cfg_dir).unwrap();
    fs::create_dir_all(&backup_dir).unwrap();
    let conf = cfg_dir.join("hyprland.lua");
    fs::write(
        &conf,
        "-- HKS: custom binds\nhl.bind(\"SUPER + Return\", hl.dsp.exec_cmd(\"kitty\"))\n",
    )
    .unwrap();

    let mut raw_env = HashMap::new();
    raw_env.insert("HOME".into(), dir.to_string_lossy().to_string());
    raw_env.insert("XDG_CONFIG_HOME".into(), dir.to_string_lossy().to_string());
    raw_env.insert("XDG_DATA_HOME".into(), dir.join("share").to_string_lossy().to_string());
    raw_env.insert("HYPRDECK_BACKUP_DIR".into(), backup_dir.to_string_lossy().to_string());
    raw_env.insert("HYPRDECK_SIDECAR".into(), sidecar_path.to_string_lossy().to_string());
    let env = EnvMap::from_map(raw_env);

    // Dry-run add should produce a diff without mutating disk
    let dry_add = edit_add("SUPER", "W", "exec", Some("firefox"), None, None, None, None, false, false, &env);
    assert_eq!(dry_add["applied"], json!(false));
    assert!(dry_add["diff"].as_str().unwrap_or("").contains("firefox"));

    // Apply add (no hyprctl reload in test)
    let applied_add = edit_add("SUPER", "W", "exec", Some("firefox"), None, None, Some("Open browser"), Some("Apps"), true, false, &env);
    assert_eq!(applied_add["applied"], json!(true), "applied_add failed: {applied_add}");

    let doc = scan_config(Some(&cfg_dir), None, true, Some(&sidecar_path), &env).unwrap();
    let firefox_bind = doc.binds.iter().find(|b| b.key == "W").expect("added bind present");

    // Disable -> verify disabled -> uncomment -> replace -> delete
    let dis = edit_comment_out(&firefox_bind.id, true, false, &env);
    assert_eq!(dis["applied"], json!(true));

    let doc_after_dis = scan_config(Some(&cfg_dir), None, true, Some(&sidecar_path), &env).unwrap();
    assert_eq!(doc_after_dis.disabled_binds.len(), 1);
    let dis_id = doc_after_dis.disabled_binds[0].id.clone();

    let en = edit_uncomment(&dis_id, true, false, &env);
    assert_eq!(en["applied"], json!(true));

    let doc_after_en = scan_config(Some(&cfg_dir), None, true, Some(&sidecar_path), &env).unwrap();
    let re_enabled = doc_after_en.binds.iter().find(|b| b.key == "W").expect("re-enabled bind");

    let rep = edit_replace(&re_enabled.id, "SUPER+SHIFT", "W", Some("exec"), Some("librewolf"), false, None, None, true, false, &env);
    assert_eq!(rep["applied"], json!(true));

    let doc_after_rep = scan_config(Some(&cfg_dir), None, true, Some(&sidecar_path), &env).unwrap();
    let replaced = doc_after_rep.binds.iter().find(|b| b.dispatcher.arg_summary.contains("librewolf")).expect("replaced bind");

    let del = edit_delete(&replaced.id, true, false, &env);
    assert_eq!(del["applied"], json!(true));

    let final_doc = scan_config(Some(&cfg_dir), None, true, Some(&sidecar_path), &env).unwrap();
    assert!(!final_doc.binds.iter().any(|b| b.key == "W"));

    let _ = fs::remove_dir_all(&dir);
}
