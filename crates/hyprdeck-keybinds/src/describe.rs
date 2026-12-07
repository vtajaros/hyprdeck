//! Description and category derivation for keybindings, plus sidecar override application.

use crate::models::{BindRecord, EffectiveDescription, VALID_CATEGORIES};
use hyprdeck_core::env::EnvMap;
use serde_json::Value;
use std::collections::HashSet;
use std::fs;
use std::path::{Path, PathBuf};

pub fn resolve_sidecar_path(explicit: Option<&Path>, env: &EnvMap) -> PathBuf {
    if let Some(p) = explicit {
        return env.expand_and_abspath(&p.to_string_lossy());
    }
    if let Some(ov) = env.get_hyprdeck("SIDECAR").or_else(|| env.get_hyprdeck("SIDECAR_PATH")) {
        return env.expand_and_abspath(&ov);
    }
    env.resolve_config_app_dir().join("descriptions.json")
}

fn describe_spectacle(tokens: &[&str]) -> String {
    let mut i = 1;
    while i < tokens.len() {
        match tokens[i] {
            "--stop-recording" => return "Stop Spectacle recording".to_string(),
            "-R" | "--record" => {
                let mode = tokens.get(i + 1).copied().unwrap_or("");
                return match mode {
                    "r" | "region" => "Record region with Spectacle".to_string(),
                    "s" | "screen" => "Record screen with Spectacle".to_string(),
                    "w" | "window" => "Record window with Spectacle".to_string(),
                    _ => "Record with Spectacle".to_string(),
                };
            }
            arg if arg.starts_with("--record=") => {
                let mode = arg.trim_start_matches("--record=");
                return match mode {
                    "r" | "region" => "Record region with Spectacle".to_string(),
                    "s" | "screen" => "Record screen with Spectacle".to_string(),
                    "w" | "window" => "Record window with Spectacle".to_string(),
                    _ => "Record with Spectacle".to_string(),
                };
            }
            "-r" | "--region" => return "Screenshot region (Spectacle)".to_string(),
            "-m" | "--current" => return "Screenshot current monitor (Spectacle)".to_string(),
            "-a" | "--activewindow" => return "Screenshot active window (Spectacle)".to_string(),
            "-u" | "--windowundercursor" => {
                return "Screenshot window under cursor (Spectacle)".to_string()
            }
            "-f" | "--fullscreen" => return "Screenshot fullscreen (Spectacle)".to_string(),
            "-E" | "--edit-existing" => return "Edit screenshot in Spectacle".to_string(),
            _ => {}
        }
        i += 1;
    }
    "Launch Spectacle".to_string()
}

fn describe_quickshell_ipc(tokens: &[&str]) -> Option<String> {
    // Expected: quickshell ipc call <target> <action> [args...]
    if tokens.len() < 5 || tokens[1] != "ipc" || tokens[2] != "call" {
        return None;
    }
    let target = tokens[3];
    let action = tokens[4];
    let rest = &tokens[5..];
    let text = match (target, action) {
        ("launcher", "toggle") => "Toggle app launcher".to_string(),
        ("screenshots", "toggle") => "Toggle screenshots drawer".to_string(),
        ("notifications", "toggle") => "Toggle notifications center".to_string(),
        ("popups", "toggle") => match rest.first().copied().unwrap_or("") {
            "calendar" => "Toggle calendar popup".to_string(),
            "audio" => "Toggle audio mixer".to_string(),
            "media" => "Toggle media player".to_string(),
            "agents" => "Toggle agents popup".to_string(),
            other if !other.is_empty() => format!("Toggle {other} popup"),
            _ => "Toggle popup".to_string(),
        },
        ("osd", "volumeUp") => match rest.first() {
            Some(step) => format!("Increase volume (+{step}%)"),
            None => "Increase volume".to_string(),
        },
        ("osd", "volumeDown") => match rest.first() {
            Some(step) => format!("Decrease volume (-{step}%)"),
            None => "Decrease volume".to_string(),
        },
        ("osd", "toggleMute") => "Toggle audio mute".to_string(),
        ("osd", "micMute") => "Toggle microphone mute".to_string(),
        ("osd", "brightnessUp") => match rest.first() {
            Some(step) => format!("Increase brightness (+{step}%)"),
            None => "Increase brightness".to_string(),
        },
        ("osd", "brightnessDown") => match rest.first() {
            Some(step) => format!("Decrease brightness (-{step}%)"),
            None => "Decrease brightness".to_string(),
        },
        ("osd", "toggle") => match rest.first().copied().unwrap_or("") {
            "touchpad" => "Toggle touchpad".to_string(),
            "airplane" => "Toggle airplane mode".to_string(),
            "screen" => "Toggle display output".to_string(),
            other if !other.is_empty() => format!("Toggle {other}"),
            _ => "Toggle OSD".to_string(),
        },
        _ => return None,
    };
    Some(text)
}

fn describe_playerctl(tokens: &[&str]) -> String {
    match tokens.get(1).copied().unwrap_or("").to_lowercase().as_str() {
        "play-pause" => "Play / Pause media".to_string(),
        "play" => "Play media".to_string(),
        "pause" => "Pause media".to_string(),
        "next" => "Next media track".to_string(),
        "previous" => "Previous media track".to_string(),
        "stop" => "Stop media playback".to_string(),
        _ => "Media control".to_string(),
    }
}

fn describe_brightnessctl(cmd: &str) -> String {
    let low = cmd.to_lowercase();
    let is_kbd = low.contains("kbd_backlight") || low.contains("keyboard");
    let is_up = low.contains('+') || low.contains(" up");
    let is_down = low.contains("%-") || low.contains(" -") || low.contains(" down");
    match (is_kbd, is_up, is_down) {
        (true, true, _) => "Increase keyboard brightness".to_string(),
        (true, _, true) => "Decrease keyboard brightness".to_string(),
        (true, _, _) => "Adjust keyboard brightness".to_string(),
        (false, true, _) => "Increase brightness".to_string(),
        (false, _, true) => "Decrease brightness".to_string(),
        (false, _, _) => "Adjust brightness".to_string(),
    }
}

fn friendly_app_name(cmd: &str) -> String {
    let trimmed = cmd.trim();
    if trimmed.is_empty() {
        return "command".to_string();
    }
    let low = trimmed.to_lowercase();
    if low.contains("wlogout") {
        return "Open power menu".to_string();
    }
    if low.contains("systemctl") && low.contains("restart") && low.contains("quickshell") {
        return "Restart Quickshell".to_string();
    }

    let tokens: Vec<&str> = trimmed.split_whitespace().collect();
    let first = tokens.first().copied().unwrap_or(trimmed);
    let base = Path::new(first)
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or(first);
    match base.to_lowercase().as_str() {
        "kitty" | "alacritty" | "foot" | "wezterm" | "ghostty" => format!("Open terminal ({base})"),
        "firefox" | "chromium" | "brave" | "zen-browser" => format!("Open browser ({base})"),
        "dolphin" | "thunar" | "nautilus" | "nemo" => format!("Open file manager ({base})"),
        "rofi" | "wofi" | "fuzzel" | "tofi" | "vicinae" => format!("Open launcher ({base})"),
        "spectacle" | "spectacle-hypr" => describe_spectacle(&tokens),
        "screenshot-capture" => match tokens.get(1).copied().unwrap_or("") {
            "fullscreen" => "Screenshot fullscreen".to_string(),
            "region" => "Screenshot region".to_string(),
            "window" => "Screenshot window".to_string(),
            _ => "Take screenshot".to_string(),
        },
        "grim" | "slurp" | "hyprshot" => "Take screenshot".to_string(),
        "quickshell" => describe_quickshell_ipc(&tokens).unwrap_or_else(|| format!("Run {trimmed}")),
        "playerctl" => describe_playerctl(&tokens),
        "wpctl" | "pactl" | "pamixer" => format!("Media control ({base})"),
        "brightnessctl" | "ddcutil" => describe_brightnessctl(trimmed),
        "hyprlock" | "swaylock" => "Lock screen".to_string(),
        "wallpaper-carousel" => "Open wallpaper picker".to_string(),
        "gnome-text-editor" => "Open text editor".to_string(),
        "obsidian" => "Open Obsidian".to_string(),
        "blueman-manager" => "Open Bluetooth manager".to_string(),
        "toggle-input-remapper.sh" | "toggle-input-remapper" => {
            "Toggle Input Remapper".to_string()
        }
        _ => format!("Run {trimmed}"),
    }
}

fn parse_kv_arg<'a>(arg: &'a str, key: &str) -> Option<&'a str> {
    let prefix = format!("{key}=");
    for part in arg.split(',') {
        let trimmed = part.trim();
        if let Some(val) = trimmed.strip_prefix(&prefix) {
            return Some(val.trim());
        }
    }
    None
}

fn describe_workspace_target(ws: &str) -> String {
    match ws {
        "e+1" | "+1" => "next workspace".to_string(),
        "e-1" | "-1" => "previous workspace".to_string(),
        "special:minimized" => "minimized workspace".to_string(),
        other => format!("workspace {other}"),
    }
}

fn describe_window_move(arg: &str) -> String {
    if arg.is_empty() {
        return "Move window".to_string();
    }
    let silent = parse_kv_arg(arg, "silent") == Some("true");
    if let Some(ws) = parse_kv_arg(arg, "workspace") {
        if ws == "special:minimized" {
            return "Minimize window".to_string();
        }
        let target = describe_workspace_target(ws);
        return if silent {
            format!("Move window silently to {target}")
        } else {
            format!("Move window to {target}")
        };
    }
    if let Some(dir) = parse_kv_arg(arg, "direction") {
        return format!("Move window {dir}");
    }
    format!("Move window {arg}")
}

fn describe_focus(arg: &str) -> String {
    if let Some(dir) = parse_kv_arg(arg, "direction") {
        return format!("Move focus {dir}");
    }
    if let Some(ws) = parse_kv_arg(arg, "workspace") {
        return format!("Switch to {}", describe_workspace_target(ws));
    }
    if arg.is_empty() {
        "Focus".to_string()
    } else {
        format!("Focus {arg}")
    }
}

pub fn derive_description_and_category(bind: &BindRecord) -> (EffectiveDescription, String) {
    let dsp = bind.dispatcher.path.trim();
    let leaf = dsp.rsplit('.').next().unwrap_or(dsp).to_lowercase();
    let arg = bind.dispatcher.arg_summary.trim();
    let arg_low = arg.to_lowercase();

    // Category derivation (matches bindings.schema.json enum)
    let category = if bind.key_kind == "mouse_button" || bind.key_kind == "mouse_wheel" {
        "Mouse"
    } else if leaf == "exec" || leaf == "exec_cmd" || leaf == "execr" {
        if arg_low.contains("wpctl")
            || arg_low.contains("pactl")
            || arg_low.contains("playerctl")
            || arg_low.contains("pamixer")
            || arg_low.contains("volume")
            || arg_low.contains("brightnessctl")
            || arg_low.contains("ddcutil")
        {
            "Media & Hardware"
        } else if arg_low.contains("hyprlock")
            || arg_low.contains("loginctl")
            || arg_low.contains("systemctl")
            || arg_low.contains("wlogout")
            || arg_low.contains("quickshell")
        {
            "System"
        } else {
            "Apps"
        }
    } else if leaf.contains("workspace") || leaf == "togglespecialworkspace" {
        "Workspaces"
    } else if matches!(
        leaf.as_str(),
        "killactive"
            | "close"
            | "togglefloating"
            | "float"
            | "fullscreen"
            | "movefocus"
            | "movewindow"
            | "resizeactive"
            | "resize"
            | "move"
            | "pin"
            | "cyclenext"
            | "swapnext"
            | "togglesplit"
            | "pseudo"
            | "centerwindow"
            | "focuswindow"
    ) || dsp.starts_with("window.")
    {
        "Windows"
    } else if matches!(leaf.as_str(), "exit" | "submap" | "forcerendererreload" | "dpms") {
        "System"
    } else {
        "Other"
    };

    // If explicit config description exists, prefer it.
    if let Some(ref desc) = bind.description {
        let trimmed = desc.trim();
        if !trimmed.is_empty() {
            return (
                EffectiveDescription {
                    text: trimmed.to_string(),
                    source: "config".to_string(),
                    generic: false,
                },
                category.to_string(),
            );
        }
    }

    let (text, generic) = match leaf.as_str() {
        "exec" | "exec_cmd" | "execr" => (friendly_app_name(arg), false),
        "killactive" | "close" => ("Close active window".to_string(), false),
        "togglefloating" | "float" => ("Toggle floating window".to_string(), false),
        "fullscreen" => (
            if parse_kv_arg(arg, "mode") == Some("maximized") {
                "Toggle maximize window".to_string()
            } else {
                "Toggle fullscreen".to_string()
            },
            false,
        ),
        "pseudo" => ("Toggle pseudo-tiling".to_string(), false),
        "layout" => (
            match arg {
                "togglesplit" => "Toggle split direction".to_string(),
                "" => "Layout action".to_string(),
                other => format!("Layout: {other}"),
            },
            false,
        ),
        "pin" => ("Pin window".to_string(), false),
        "exit" => ("Exit Hyprland".to_string(), false),
        "workspace" => (
            format!("Switch to {}", describe_workspace_target(arg))
                .trim()
                .to_string(),
            false,
        ),
        "movetoworkspace" => (
            format!("Move window to {}", describe_workspace_target(arg))
                .trim()
                .to_string(),
            false,
        ),
        "movetoworkspacesilent" => (
            format!("Move window silently to {}", describe_workspace_target(arg))
                .trim()
                .to_string(),
            false,
        ),
        "togglespecialworkspace" | "toggle_special" => (
            match arg {
                "" => "Toggle scratchpad workspace".to_string(),
                "minimized" => "Toggle minimized windows".to_string(),
                other => format!("Toggle special workspace {other}"),
            },
            false,
        ),
        "cycle_next" | "cyclenext" => (
            if parse_kv_arg(arg, "prev") == Some("true") || arg == "prev" {
                "Cycle to previous window".to_string()
            } else {
                "Cycle to next window".to_string()
            },
            false,
        ),
        "focus" => (describe_focus(arg), false),
        "movefocus" => (format!("Move focus {arg}").trim().to_string(), false),
        "movewindow" | "move" => (describe_window_move(arg), false),
        "drag" => ("Drag window".to_string(), false),
        "resizeactive" | "resize" => ("Resize window".to_string(), false),
        "submap" => (format!("Switch submap to {arg}").trim().to_string(), false),
        _ => {
            let fallback = if arg.is_empty() {
                dsp.to_string()
            } else {
                format!("{dsp} {arg}")
            };
            (fallback, true)
        }
    };

    (
        EffectiveDescription {
            text,
            source: "derived".to_string(),
            generic,
        },
        category.to_string(),
    )
}

pub fn populate_bind_descriptions(binds: &mut [BindRecord]) {
    for b in binds.iter_mut() {
        let (eff, cat) = derive_description_and_category(b);
        b.description_effective = eff;
        b.category = cat;
        b.category_source = "derived".to_string();
    }
}

fn dispatcher_matches(bind_dsp_path: &str, filter_dsp: &str) -> bool {
    let full = bind_dsp_path.trim();
    let leaf = full.rsplit('.').next().unwrap_or(full);
    filter_dsp == full || filter_dsp == leaf
}

pub fn match_override_to_bind(ov_match: &Value, bind: &BindRecord) -> bool {
    let ov_mods: HashSet<String> = ov_match
        .get("modifiers")
        .and_then(|v| v.as_array())
        .map(|a| {
            a.iter()
                .filter_map(|x| x.as_str().map(|s| s.to_string()))
                .collect()
        })
        .unwrap_or_default();
    let bind_mods: HashSet<String> = bind.modifiers.iter().cloned().collect();
    if ov_mods != bind_mods {
        return false;
    }
    let ov_key = ov_match
        .get("key")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .trim()
        .to_lowercase();
    if ov_key != bind.key.trim().to_lowercase() {
        return false;
    }
    let ov_submap = ov_match
        .get("submap")
        .and_then(|v| v.as_str())
        .unwrap_or("");
    if ov_submap != bind.submap {
        return false;
    }
    if let Some(ov_dsp) = ov_match.get("dispatcher").and_then(|v| v.as_str()).filter(|s| !s.is_empty()) {
        if !dispatcher_matches(&bind.dispatcher.path, ov_dsp) {
            return false;
        }
    }
    true
}

pub fn apply_sidecar_overrides(
    binds: &mut [BindRecord],
    sidecar_path: &Path,
) -> crate::models::SidecarStats {
    if !sidecar_path.is_file() {
        return crate::models::SidecarStats {
            path: Some(sidecar_path.to_string_lossy().to_string()),
            loaded: false,
            overrides: 0,
            matched: 0,
            unmatched: 0,
        };
    }
    let Ok(raw) = fs::read_to_string(sidecar_path) else {
        return crate::models::SidecarStats::default();
    };
    let Ok(doc) = serde_json::from_str::<Value>(&raw) else {
        return crate::models::SidecarStats::default();
    };
    let Some(overrides) = doc.get("overrides").and_then(|v| v.as_array()) else {
        return crate::models::SidecarStats::default();
    };

    let mut matched_indices: HashSet<usize> = HashSet::new();
    for b in binds.iter_mut() {
        for (idx, ov) in overrides.iter().enumerate() {
            let Some(m) = ov.get("match") else { continue };
            if match_override_to_bind(m, b) {
                matched_indices.insert(idx);
                if let Some(desc) = ov
                    .get("description")
                    .and_then(|v| v.as_str())
                    .map(|s| s.trim())
                    .filter(|s| !s.is_empty())
                {
                    b.description_effective = EffectiveDescription {
                        text: desc.to_string(),
                        source: "sidecar".to_string(),
                        generic: false,
                    };
                }
                if let Some(cat) = ov
                    .get("category")
                    .and_then(|v| v.as_str())
                    .map(|s| s.trim())
                    .filter(|s| VALID_CATEGORIES.contains(s))
                {
                    b.category = cat.to_string();
                    b.category_source = "sidecar".to_string();
                }
                break;
            }
        }
    }
    let total = overrides.len();
    let matched = matched_indices.len();
    crate::models::SidecarStats {
        path: Some(sidecar_path.to_string_lossy().to_string()),
        loaded: true,
        overrides: total,
        matched,
        unmatched: total.saturating_sub(matched),
    }
}
