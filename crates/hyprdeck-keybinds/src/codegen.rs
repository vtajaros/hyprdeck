//! Dual-language keybinding code generator (`hyprland.lua` and `hyprland.conf`).

use crate::modifiers::resolve_modifier_tokens;
use hyprdeck_core::lua_encode::encode_lua_string;

const CANONICAL_MOD_ORDER: &[&str] = &["SUPER", "CTRL", "ALT", "SHIFT", "MOD2", "MOD3", "MOD5"];

const REQUIRE_ARGS_DISPATCHERS: &[&str] = &[
    "exec_cmd",
    "hl.dsp.exec_cmd",
    "exec",
    "workspace",
    "movetoworkspace",
    "movetoworkspacesilent",
    "submap",
    "hl.dsp.submap",
];

pub fn validate_required_args(dispatcher: &str, args: Option<&str>) -> Result<(), String> {
    let clean = dispatcher.trim();
    if clean.is_empty() || clean.contains('(') {
        return Ok(());
    }
    if REQUIRE_ARGS_DISPATCHERS.contains(&clean.to_lowercase().as_str()) {
        if args.map(|s| s.trim().is_empty()).unwrap_or(true) {
            return Err(format!("Dispatcher '{clean}' requires non-empty arguments"));
        }
    }
    Ok(())
}

pub fn validate_code_tokens(dispatcher: &str, args: Option<&str>) -> Result<(), String> {
    if dispatcher.contains('\n') || dispatcher.contains('\r') {
        return Err("Newlines are not allowed in dispatcher".to_string());
    }
    if let Some(a) = args {
        if a.contains('\n') || a.contains('\r') {
            return Err("Newlines are not allowed in args".to_string());
        }
    }
    let combined = match args {
        Some(a) if !a.is_empty() => format!("{dispatcher} {a}"),
        _ => dispatcher.to_string(),
    };

    let mut sq = 0usize;
    let mut dq = 0usize;
    let mut esc = false;
    for ch in combined.chars() {
        if esc {
            esc = false;
            continue;
        }
        match ch {
            '\\' => esc = true,
            '\'' => sq += 1,
            '"' => dq += 1,
            _ => {}
        }
    }
    if sq % 2 != 0 {
        return Err(format!("Unbalanced single quotes in code: {combined:?}"));
    }
    if dq % 2 != 0 {
        return Err(format!("Unbalanced double quotes in code: {combined:?}"));
    }

    let mut stack: Vec<char> = Vec::new();
    let mut in_str: Option<char> = None;
    let mut in_esc = false;
    for ch in combined.chars() {
        if in_esc {
            in_esc = false;
            continue;
        }
        if ch == '\\' {
            in_esc = true;
            continue;
        }
        if let Some(q) = in_str {
            if ch == q {
                in_str = None;
            }
            continue;
        }
        if ch == '\'' || ch == '"' {
            in_str = Some(ch);
            continue;
        }
        match ch {
            '(' | '[' | '{' => stack.push(ch),
            ')' => {
                if stack.pop() != Some('(') {
                    return Err(format!("Unbalanced bracket ')' in code: {combined:?}"));
                }
            }
            ']' => {
                if stack.pop() != Some('[') {
                    return Err(format!("Unbalanced bracket ']' in code: {combined:?}"));
                }
            }
            '}' => {
                if stack.pop() != Some('{') {
                    return Err(format!("Unbalanced bracket '}}' in code: {combined:?}"));
                }
            }
            _ => {}
        }
    }
    if !stack.is_empty() {
        return Err(format!("Unclosed bracket(s) {stack:?} in code: {combined:?}"));
    }
    Ok(())
}

pub fn normalize_mods_ordered(mods: &str) -> Result<Vec<String>, String> {
    let toks: Vec<&str> = mods
        .split(|c: char| c == ',' || c == '+' || c.is_whitespace())
        .filter(|s| !s.is_empty())
        .collect();
    let parsed = resolve_modifier_tokens(&toks);
    if !parsed.unknown_tokens.is_empty() {
        return Err(format!(
            "Unknown modifier(s): {}",
            parsed.unknown_tokens.join(", ")
        ));
    }
    let mut ordered = Vec::new();
    for &c in CANONICAL_MOD_ORDER {
        if parsed.modifiers.iter().any(|m| m == c) {
            ordered.push(c.to_string());
        }
    }
    for m in &parsed.modifiers {
        if !ordered.contains(m) {
            ordered.push(m.clone());
        }
    }
    Ok(ordered)
}

fn is_exec_dispatcher(dispatcher: &str) -> bool {
    let d = dispatcher.trim().trim_start_matches("hl.dsp.");
    matches!(d, "exec" | "exec_cmd" | "execr" | "exec_once" | "execr_once")
}

fn map_lua_flag_to_hyprlang_letter(tok: &str) -> Option<char> {
    match tok.trim().to_ascii_lowercase().as_str() {
        "l" | "locked" => Some('l'),
        "e" | "repeat" | "repeating" => Some('e'),
        "r" | "release" => Some('r'),
        "m" | "mouse" => Some('m'),
        "t" | "transparent" => Some('t'),
        "n" | "non_consuming" => Some('n'),
        "i" | "ignore_mods" => Some('i'),
        "d" | "description" | "has_description" => Some('d'),
        "p" | "bypass" => Some('p'),
        "o" | "long_press" => Some('o'),
        "s" | "separate" => Some('s'),
        _ => None,
    }
}

fn map_lua_dispatcher_to_hyprlang(dispatcher: &str) -> String {
    let d = dispatcher.trim().trim_start_matches("hl.dsp.");
    let mapped = match d {
        "exec_cmd" => "exec",
        "window.close" => "killactive",
        "window.toggle_floating" => "togglefloating",
        "window.fullscreen" => "fullscreen",
        "window.focus" => "movefocus",
        "window.move" => "movewindow",
        "window.swap" => "swapwindow",
        "window.resize" => "resizeactive",
        "window.pin" => "pin",
        "window.center" => "centerwindow",
        "window.pseudo" => "pseudo",
        "window.toggle_split" => "togglesplit",
        "workspace.switch" => "workspace",
        "workspace.move_to" => "movetoworkspace",
        "workspace.move_to_silent" => "movetoworkspacesilent",
        "workspace.toggle_special" => "togglespecialworkspace",
        "monitor.focus" => "focusmonitor",
        "monitor.move_workspace" => "movecurrentworkspacetomonitor",
        "system.exit" => "exit",
        "system.force_renderer_reload" => "forcerendererreload",
        other => other,
    };
    mapped.to_string()
}

pub fn generate_lua_bind_line(
    mods: &str,
    key: &str,
    dispatcher: &str,
    args: Option<&str>,
    flags: Option<&str>,
    description: Option<&str>,
) -> Result<String, String> {
    validate_required_args(dispatcher, args)?;
    if !is_exec_dispatcher(dispatcher) {
        validate_code_tokens(dispatcher, args)?;
    }
    let ordered_mods = normalize_mods_ordered(mods)?;
    let keys_str = if ordered_mods.is_empty() {
        key.trim().to_string()
    } else {
        format!("{} + {}", ordered_mods.join(" + "), key.trim())
    };
    let keys_lit = encode_lua_string(&keys_str, false)?;

    let dsp_clean = dispatcher.trim();
    let dsp_expr = if dsp_clean.starts_with("hl.dsp.") && dsp_clean.contains('(') {
        dsp_clean.to_string()
    } else {
        let fn_name = if dsp_clean.starts_with("hl.dsp.") {
            dsp_clean.to_string()
        } else if dsp_clean == "exec" {
            "hl.dsp.exec_cmd".to_string()
        } else {
            format!("hl.dsp.{dsp_clean}")
        };
        match args.map(|s| s.trim()).filter(|s| !s.is_empty()) {
            Some(a) => format!("{fn_name}({})", encode_lua_string(a, false)?),
            None => format!("{fn_name}()"),
        }
    };

    let mut opt_parts: Vec<String> = Vec::new();
    if let Some(fl) = flags {
        for tok in fl.split(|c: char| c == ',' || c.is_whitespace()).filter(|s| !s.is_empty()) {
            opt_parts.push(format!("{tok} = true"));
        }
    }
    if let Some(desc) = description.map(|s| s.trim()).filter(|s| !s.is_empty()) {
        opt_parts.push(format!("description = {}", encode_lua_string(desc, false)?));
    }

    if opt_parts.is_empty() {
        Ok(format!("hl.bind({keys_lit}, {dsp_expr})"))
    } else {
        Ok(format!(
            "hl.bind({keys_lit}, {dsp_expr}, {{ {} }})",
            opt_parts.join(", ")
        ))
    }
}

pub fn generate_hyprlang_bind_line(
    mods: &str,
    key: &str,
    dispatcher: &str,
    args: Option<&str>,
    flags: Option<&str>,
    description: Option<&str>,
) -> Result<String, String> {
    validate_required_args(dispatcher, args)?;
    if !is_exec_dispatcher(dispatcher) {
        validate_code_tokens(dispatcher, args)?;
    }
    let ordered_mods = normalize_mods_ordered(mods)?;
    let mods_str = ordered_mods.join(" ");
    let mut kw = String::from("bind");
    if let Some(fl) = flags {
        let trimmed = fl.trim();
        if !trimmed.is_empty() {
            let tokens: Vec<&str> = trimmed
                .split(|c: char| c == ',' || c.is_whitespace())
                .filter(|s| !s.is_empty())
                .collect();
            if tokens.len() == 1 && tokens[0].chars().all(|c| map_lua_flag_to_hyprlang_letter(&c.to_string()).is_some()) {
                for ch in tokens[0].chars() {
                    if !kw[4..].contains(ch) {
                        kw.push(ch);
                    }
                }
            } else {
                for tok in tokens {
                    if let Some(ch) = map_lua_flag_to_hyprlang_letter(tok) {
                        if !kw[4..].contains(ch) {
                            kw.push(ch);
                        }
                    }
                }
            }
        }
    }
    let has_desc = description.map(|s| !s.trim().is_empty()).unwrap_or(false);
    if has_desc && !kw[4..].contains('d') {
        kw.push('d');
    }
    let dsp = map_lua_dispatcher_to_hyprlang(dispatcher);
    let arg_part = args.map(|s| s.trim()).unwrap_or("");
    if has_desc {
        let desc = description.unwrap_or("").trim();
        if arg_part.is_empty() {
            Ok(format!("{kw} = {mods_str}, {}, {desc}, {dsp}", key.trim()))
        } else {
            Ok(format!(
                "{kw} = {mods_str}, {}, {desc}, {dsp}, {arg_part}",
                key.trim()
            ))
        }
    } else if arg_part.is_empty() {
        Ok(format!("{kw} = {mods_str}, {}, {dsp}", key.trim()))
    } else {
        Ok(format!("{kw} = {mods_str}, {}, {dsp}, {arg_part}", key.trim()))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn generates_lua_and_hyprlang_lines() {
        let lua = generate_lua_bind_line("SUPER+SHIFT", "Q", "exec_cmd", Some("kitty"), None, None).unwrap();
        assert_eq!(lua, r#"hl.bind("SUPER + SHIFT + Q", hl.dsp.exec_cmd("kitty"))"#);
        let conf = generate_hyprlang_bind_line("SUPER", "Tab", "workspace", Some("-1"), None, None).unwrap();
        assert_eq!(conf, "bind = SUPER, Tab, workspace, -1");

        // Flags and Lua dispatcher names map properly to Hyprlang
        let conf_flags = generate_hyprlang_bind_line(
            "SUPER",
            "Q",
            "window.close",
            None,
            Some("locked,repeating"),
            None,
        )
        .unwrap();
        assert_eq!(conf_flags, "bindle = SUPER, Q, killactive");

        // Exec commands with quotes/parens are not rejected by code-token validation
        let exec_lua = generate_lua_bind_line(
            "SUPER",
            "E",
            "exec_cmd",
            Some("sh -c 'echo (hi)'"),
            None,
            None,
        )
        .unwrap();
        assert!(exec_lua.contains("hl.dsp.exec_cmd"));
    }
}
