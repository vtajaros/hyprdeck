//! Single source of truth for HyprDeck app-owned names, markers, and state paths.

pub const OVERRIDES_FILENAME: &str = "hks-overrides.lua";

pub const APP_DISPLAY_NAME: &str = "HyprDeck Settings";
pub const SETTINGS_WINDOW_TITLE: &str = "HyprDeck Settings";
pub const SETTINGS_QUICKSHELL_DIR: &str = "settings";

pub const INCLUDE_BEGIN_MARKER: &str = "-- HKS-OVERRIDES-BEGIN";
pub const INCLUDE_END_MARKER: &str = "-- HKS-OVERRIDES-END";

pub const SECTION_BEGIN_PREFIX: &str = "-- HKS-SECTION-BEGIN: ";
pub const SECTION_END_PREFIX: &str = "-- HKS-SECTION-END: ";

pub const OVERRIDES_HEADER: &str = "-- Managed by HyprDeck. Content inside HKS-SECTION markers may be updated automatically.\n";

pub const LUA_DISABLED_PREFIX: &str = "-- HKS-disabled: ";
pub const HYPRLANG_DISABLED_PREFIX: &str = "# HKS-disabled: ";

pub const STATE_DIR_NAME: &str = "hyprdeck";
pub const LEGACY_STATE_DIR_NAME: &str = "hks";
pub const REVERT_GUARD_SUBDIR: &str = "revert-guard";
pub const WATCHDOG_LOG_FILENAME: &str = "revert-watchdog.log";
pub const ACTIVE_GUARD_FILENAME: &str = "active-guard.json";

pub const MONITORS_SECTION_NAME: &str = "monitors";
pub const INPUT_SECTION_NAME: &str = "input";
pub const DEVICES_SECTION_NAME: &str = "devices";

pub const SHA256_ABSENT: &str = "absent";

pub const KNOWN_EDIT_FILENAMES: &[&str] = &[
    "hyprland.lua",
    "hks-overrides.lua",
    "hypridle.conf",
    "qt6ct.conf",
    "settings.ini",
];

pub fn section_begin_marker(name: &str) -> String {
    format!("{SECTION_BEGIN_PREFIX}{name}")
}

pub fn section_end_marker(name: &str) -> String {
    format!("{SECTION_END_PREFIX}{name}")
}
