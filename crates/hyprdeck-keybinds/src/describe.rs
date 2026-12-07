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

fn friendly_app_name(cmd: &str) -> String {
    let trimmed = cmd.trim();
    if trimmed.is_empty() {
        return "command".to_string();
    }
    let first = trimmed.split_whitespace().next().unwrap_or(trimmed);
    let base = Path::new(first)
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or(first);
    match base.to_lowercase().as_str() {
        "kitty" | "alacritty" | "foot" | "wezterm" | "ghostty" => format!("Open terminal ({base})"),
        "firefox" | "chromium" | "brave" | "zen-browser" => format!("Open browser ({base})"),
        "dolphin" | "thunar" | "nautilus" | "nemo" => format!("Open file manager ({base})"),
        "rofi" | "wofi" | "fuzzel" | "tofi" | "vicinae" => format!("Open launcher ({base})"),
        "spectacle" | "grim" | "slurp" | "hyprshot" => "Take screenshot".to_string(),
        "wpctl" | "pactl" | "pamixer" | "playerctl" => format!("Media control ({base})"),
        "brightnessctl" | "ddcutil" => "Adjust brightness".to_string(),
        "hyprlock" | "swaylock" => "Lock screen".to_string(),
        _ => format!("Run {trimmed}"),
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
        "fullscreen" => ("Toggle fullscreen".to_string(), false),
        "pin" => ("Pin window".to_string(), false),
        "exit" => ("Exit Hyprland".to_string(), false),
        "workspace" => (format!("Switch to workspace {arg}").trim().to_string(), false),
        "movetoworkspace" => (
            format!("Move window to workspace {arg}").trim().to_string(),
            false,
        ),
        "movetoworkspacesilent" => (
            format!("Move window silently to workspace {arg}")
                .trim()
                .to_string(),
            false,
        ),
        "togglespecialworkspace" => (
            if arg.is_empty() {
                "Toggle scratchpad workspace".to_string()
            } else {
                format!("Toggle special workspace {arg}")
            },
            false,
        ),
        "movefocus" => (format!("Move focus {arg}").trim().to_string(), false),
        "movewindow" | "move" => (
            if arg.is_empty() {
                "Move window".to_string()
            } else {
                format!("Move window {arg}")
            },
            false,
        ),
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
