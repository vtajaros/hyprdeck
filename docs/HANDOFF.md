# HyprDeck — Engineering Handoff

**Project Root**: `/home/delata/Shared/Projects/hyprdeck`
**Architecture**: Compiled Rust Workspace + Quickshell / QtQuick (QML) Desktop UI

---

## 1. Executive Summary & Mission

**HyprDeck** is a native System Settings, Control Center, and Keybind Studio suite for Hyprland on Arch Linux. It combines a compiled Rust workspace backend with a responsive QML frontend (`settings/`, `frontend/`) styled dynamically from the live Matugen wallpaper palette (`~/.config/quickshell/theme/colors.json`).

### Key Architectural Invariants
1. **Compiled Rust Backend (Zero Python Runtime Dependencies)**:
   - **Multi-call binary (`hyprdeck-cli` + `hyprdeck-qs-helper` symlink):** `crates/hyprdeck-cli` links `hyprdeck-core`, `hyprdeck-keybinds`, `hyprdeck-settings`, and `hyprdeck-qs-helper`. Invoking it via the `hyprdeck-qs-helper` symlink (or `hyprdeck-cli qs-helper ...`) dispatches Quickshell and Settings helper subcommands without duplicating binaries or utilities.
   - **Root-owned privileged helper (`hyprdeck-priv-helper`):** Minimal `libc`-only Rust binary installed root-owned (`0755 root:root`) to `/usr/local/libexec/hyprdeck-priv-helper` with Polkit policy `/usr/share/polkit-1/actions/org.hyprdeck.privhelper.policy` via `./scripts/install-priv-helper`. Fails closed if missing or not root-owned (`crates/hyprdeck-core/src/priv_helper.rs`).
   - **Weather daemon (`hyprdeck-weather`):** Standalone Open-Meteo polling and caching daemon (`weather-daemon/`).
2. **Dual-Language Hyprland Config Engine**:
   - Supports both `hyprland.lua` (sandboxed Lua 5.4 recorder) and classic `hyprland.conf` (recursive Hyprlang parser handling `source =`, variables, submaps, and disabled binds).
   - Staged `Hyprland --verify-config` validation, SHA-256 concurrency guards, atomic `fsync` + `rename` writes, pre-write backups (`~/.local/share/hyprdeck/backups`), automatic rollback on reload failure, and 15-second display/input revert-guard watchdogs.
3. **Responsive QtQuick / QML UI (`Deck` Theme Singleton)**:
   - Shared design tokens and width profiles in `frontend/theme/Deck.qml` (`form: 740px`, `list: 840px`, `dense: 800px`, `grid: 1020px`), `±24px` hysteresis breakpoints, and `full` / `narrow` / `rail` sidebar modes.
   - Isolated Quickshell platform helpers so Settings can migrate cleanly to a native Qt6 C++/Rust-CXX host (see `docs/NATIVE_QT_MIGRATION.md`).

---

## 2. Workspace & Directory Map

```text
hyprdeck/
├── Cargo.toml                         # Rust workspace root
├── crates/
│   ├── hyprdeck-core/                 # Atomic FS, locking, backups, diff, Lua encoder, verify, priv_helper
│   ├── hyprdeck-keybinds/             # Dual parser, conflicts, descriptions, sidecar, safe editor, oracle
│   ├── hyprdeck-settings/             # Hyprland catalog, live preview, commit, display, input, power idle, themes, backups
│   ├── hyprdeck-cli/                  # Unified multi-call CLI binary (hyprdeck-cli + hyprdeck-qs-helper dispatch)
│   └── hyprdeck-priv-helper/          # Minimal root-owned pkexec helper (EPP, turbo, lid, GECOS, avatar, passwd)
├── qs-helper/                         # Library crate for Quickshell & Settings ops (audio, BT, network, power, themes, user, media, clipboard)
├── weather-daemon/                    # Open-Meteo background polling daemon (hyprdeck-weather)
├── polkit/                            # Polkit .policy XML for /usr/local/libexec/hyprdeck-priv-helper
├── frontend/                          # Keybind Studio, Floating Cheatsheet, Popup HUD, Deck theme & shared components
├── settings/                          # HyprDeck System Settings QML app (pages, services, components, tests)
├── scripts/                           # Launchers, installers (install-rust-helpers, install-priv-helper), and 7-stage checks
└── docs/                              # Architecture notes, runbook, roadmap, legacy compatibility inventory
```

---

## 3. Build, Install & Verification

```bash
# Build & install multi-call hyprdeck-cli (+ hyprdeck-qs-helper symlink) and hyprdeck-weather
./scripts/install-rust-helpers

# Build & install root-owned /usr/local/libexec/hyprdeck-priv-helper + Polkit policy (prompts for sudo)
./scripts/install-priv-helper

# Full 7-stage verification pipeline (Rust tests, QML tests, qmllint, theme tokens, scene warnings, layout audit, brand guard)
./scripts/hyprdeck-check

# Strict Rust lint check
cargo clippy --workspace --all-targets -- -D warnings
```

---

## 4. Compatibility Notes

See [docs/LEGACY_NAMES.md](LEGACY_NAMES.md) for intentionally retained on-disk markers (`hks-overrides.lua`, `-- HKS-disabled:`, `-- HKS: custom binds`), `HKS_*` environment variable fallbacks, and compatibility shims (`scripts/hks-*`).
