#!/usr/bin/env bash
# Shared environment variable helpers for HyprDeck shell scripts.
# Resolution order: HYPRDECK_<SUFFIX> > HKS_<SUFFIX> > default.

hyprdeck_env_get() {
    local suffix="$1"
    local def="${2:-}"
    local new_name="HYPRDECK_${suffix}"
    local old_name="HKS_${suffix}"
    if [ -n "${!new_name:-}" ]; then
        printf '%s' "${!new_name}"
    elif [ -n "${!old_name:-}" ]; then
        printf '%s' "${!old_name}"
    else
        printf '%s' "$def"
    fi
}

hyprdeck_env_export_pair() {
    local suffix="$1"
    local val="$2"
    export "HYPRDECK_${suffix}=$val"
    export "HKS_${suffix}=$val"
}

hyprdeck_env_unset_pair() {
    local suffix="$1"
    unset "HYPRDECK_${suffix}" "HKS_${suffix}"
}

hyprdeck_cli_bin() {
    local override
    override="$(hyprdeck_env_get CLI_BIN "")"
    if [ -n "$override" ] && [ -x "$override" ]; then
        printf '%s' "$override"
        return 0
    fi
    local installed="${XDG_CONFIG_HOME:-$HOME/.config}/quickshell/scripts/hyprdeck-cli"
    if [ -x "$installed" ]; then
        printf '%s' "$installed"
        return 0
    fi
    if [ -n "${REPO_ROOT:-}" ] && [ -x "$REPO_ROOT/target/release/hyprdeck-cli" ]; then
        printf '%s' "$REPO_ROOT/target/release/hyprdeck-cli"
        return 0
    fi
    if command -v hyprdeck-cli >/dev/null 2>&1; then
        command -v hyprdeck-cli
        return 0
    fi
    return 1
}

# Ground truth window mapping check via compiled Rust `hyprdeck-cli window-mapped`
# (falls back to jq if binary has not been built yet).
hyprdeck_window_mapped() {
    local title="$1"
    local wclass="$2"
    local cli rc
    if cli="$(hyprdeck_cli_bin 2>/dev/null)"; then
        "$cli" window-mapped --title "$title" --class "$wclass" 2>/dev/null
        rc=$?
        # Exit 2 indicates an older installed binary without the `window-mapped` subcommand.
        if [ "$rc" -ne 2 ]; then
            return "$rc"
        fi
    fi
    hyprctl clients -j 2>/dev/null | jq -e --arg t "$title" --arg c "$wclass" \
        'any(.[]; .title == $t and .class == $c and ((.mapped // true) == true))' >/dev/null 2>&1
}
