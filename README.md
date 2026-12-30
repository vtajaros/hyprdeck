# HyprDeck

**System Settings & Control Center for Hyprland** — built with Quickshell (QtQuick / QML) and a compiled Rust workspace backend (`hyprdeck-cli`, `hyprdeck-qs-helper`, `hyprdeck-weather`).

HyprDeck provides a unified **System Settings** application (`./scripts/hyprdeck-settings`) for configuring Hyprland visuals, displays, input devices, audio, networking, Bluetooth, themes, power, default applications, keyboard shortcuts, and config backups, alongside **Keybind Studio** (`./scripts/hyprdeck-window`), the **Floating Keybind Cheatsheet** (`./scripts/hyprdeck-cheatsheet`), and the **Popup HUD** (`./scripts/hyprdeck-popup`) for inspecting, recording, and safely editing `hyprland.lua` / `hyprland.conf` bindings.

---

## Features

### HyprDeck Settings (`./scripts/hyprdeck-settings`)

#### Hyprland Customization
- **Appearance** — Interactive **Hyprland Live Preview Card** synced to the live wallpaper (with interactive Open, Close, and Resize controls), grouped 2-column compact boolean (`BoolToggleChip`) and enum (`EnumOptionChip`) cards, live `hyprctl eval` preview, staged writes to `hks-overrides.lua`, and wallpaper-accented **Reset to Defaults**.
- **Desktop Behavior** — Window management, gaps/layout/tiling, focus, and animations arranged in grouped 2-column compact cards with live `hyprctl eval` preview and per-section reset.
- **Quickshell** — Live bar preview (`QuickshellPreviewCard`), Calendar & Clock preview, preset/profile save & load (`quickshell-profiles.json`), visual `PlacementPicker` for bar docking (`top` / `bottom` / `left` / `right`), clipboard drawer placement (`bottom-left` / `bottom-center` / `bottom-right`), native Quickshell notification placement & edge-border hiding, YouTube preview cache size/pinned-clip reporting & cleanup, and clock/calendar/Open-Meteo weather/media/tray controls.
- **Keyboard Shortcuts** — Embedded Keybind Studio with 5 tabs (`All Keybindings`, `Conflicts`, `Disabled`, `Backups`, `Studio Settings`), smart collapsible **2-column app & category group cards** (*Spectacle & Screenshots*, *Quickshell & OSD*, *Media Playback*, *Brightness Controls*, *App Launchers*, *Window Management*, *Workspaces*, *System & Session*, *Mouse Actions*, plus auto-promoted apps with 3+ shortcuts) using chevron expand buttons, auto-expand on search/filter with **Expand All / Collapse All**, a 2-column compact shortcut grid that hides raw commands until click-to-expand, wallpaper-accented keycaps, and human-friendly labels for laptop `Fn` / `XF86` keys.

#### Hardware & System Controls
- **Display** — Monitor enable/disable, inline resolution & refresh rate selector, **Discord-style stepped clean-scale tick slider** (per-monitor integer-divisible sharp stops `>= 1x` with logical resolution readout), `Rotation` dropdown, VRR segmented toggle (automatically hidden on panels without VRR support), panel/DDC brightness slider with a 5% safety floor, `ⓘ` info tooltips, multi-monitor positioning/mirroring, and a 15-second revert-guard watchdog.
- **Input** — Four dedicated sub-tabs: centered **Keyboard** form (layouts/variants, repeat rate & delay, NumLock, collapsible XKB options, live test area), 2-column compact **Mouse** & **Touchpad** cards, and a 2-column **Devices** grid.
- **Audio** — PipeWire / PulseAudio output sinks and input sources, live input/output level metering, volume & mute controls, channel balance, and default device switching.
- **Bluetooth** — Adapter power, discoverable/pairable toggles, bounded scanning, pairing, trust, connect/disconnect, and 2-column device cards.
- **Network** — NetworkManager status, airplane mode toggle, mobile hotspot with QR code sharing, VPN profile management, responsive 2-column device and Wi-Fi cards with centered connect/disconnect actions, active scanning, masked password prompt, and a collapsible **Saved Connections** card.
- **Date & Time** — System timezone picker, automatic NTP time synchronization, and 12h/24h clock format controls.
- **Startup** — Unified manager for XDG autostart entries and `systemd --user` startup services.
- **Power** — Battery health, wattage rate, and AC telemetry; **Discord-style stepped CPU Performance (EPP) slider** (*Default*, *Performance*, *Balanced*, *Power Saver*, *Max Saver* — previews smoothly while dragging and applies on release); Intel Turbo Boost toggle with confirmation modal; `hypridle.conf` dim/lock/DPMS steppers with ordering validation; and **Lid & Sleep** (`Lid Close Action` dropdown for *Sleep*, *Lock*, or *Do Nothing* plus sleep mode telemetry).

#### Desktop Integration & Recovery
- **Themes** — Wallpaper switcher with live transition previews and dependency checks, compact `DropdownSelect` pickers for GTK (`settings.ini`), icon themes (highlighting wallpaper-matched recommendations), cursor theme/size, Qt (`qt6ct.conf` widget style & color schemes), and cross-toolkit consistency checks.
- **Default Applications** — Common and advanced MIME / URL scheme associations with quick Open With selection.
- **Backups** — Snapshot browser grouped by config file, unified diff viewer, safe restore with pre-restore snapshots, automatic rollback on reload failure, and one-click **Undo**.
- **System Info** — Hardware, OS/kernel, Hyprland, Quickshell, memory/disk summary, and one-click Copy All.

### Keybind Studio, Cheatsheet & Popup HUD (`./scripts/hyprdeck-window`, `./scripts/hyprdeck-cheatsheet`, `./scripts/hyprdeck-popup`)

- **Floating Keybind Cheatsheet (`./scripts/hyprdeck-cheatsheet`)** — Centered frosted floating overlay (`toggle` / `--open` / `--daemon`) grouping live keybindings via `ShortcutGrouping.js` for instant lookup.
- Dual-language parser (`hyprland.lua` and `hyprland.conf`) with live `hyprctl binds -j` oracle verification.
- Conflict/duplicate detection, human-readable descriptions with persistent sidecar overrides (`~/.config/hyprdeck/descriptions.json`), interactive keybind recorder, and responsive compact/two-line/column rows.

---

## Theming & Responsive Layout

- **Live Wallpaper Palette (`Deck.qml`)** — Syncs dynamically with Matugen palette output (`~/.config/quickshell/theme/colors.json`) with an offline graphite fallback, accent-tinted shortcut keycaps, and WCAG relative-luminance adaptive contrast (`Deck.contrastOn`) so active `ToggleSwitch` knobs stay high-contrast against light or dark wallpaper accents.
- **Adaptive Width Profiles** — Per-page content widths (`form: 740px`, `list: 840px`, `dense: 800px`, `grid: 1020px`), `±24px` hysteresis-stabilized breakpoints (`compact` / `medium` / `wide` / `expanded` / `xl`), adaptive sidebar (`full` / `narrow` / `rail`), full-viewport scrolling across gutters/headers with conditional edge scrollbars, clamped modals, and automated multi-size verification via `LayoutAudit.js`.

---

## Safety Model

Every config-mutating or privileged operation in HyprDeck is designed to fail closed and recover cleanly:

- **Staged validation** — Lua changes are staged in a temporary copy and validated with `lua5.4` before touching live config files.
- **Concurrency & integrity checks** — Target files and backup snapshots are verified by SHA-256 before and after writes.
- **Snapshots & automatic rollback** — Edits and restores create snapshots in `~/.local/share/hyprdeck/backups` (`HYPRDECK_BACKUP_DIR` override supported). Failed post-write Hyprland reloads roll back automatically.
- **Display revert-guard** — Monitor changes require explicit confirmation within 15 seconds or automatically revert via a watchdog process.
- **Privileged safeguards** — System-level changes (CPU EPP/Turbo Boost, systemd-logind lid switch) prompt explicitly via `pkexec`.

---

## Requirements

- **Rust toolchain (`cargo` / `rustc`)** (for building the workspace binaries: `hyprdeck-cli`, `hyprdeck-qs-helper`, `hyprdeck-weather`)
- **`lua5.4`** (for `hyprland.lua` syntax validation and sandboxed bind recording)
- **`quickshell`** (Qt 6 / QtQuick Wayland shell runtime)
- **`hyprctl`** / Hyprland (live monitor/input state, `eval` preview, config reload, and `--oracle` verification)
- Optional runtime tools used by individual Settings pages: `pactl` / `wpctl`, `bluetoothctl`, `nmcli`, `hypridle`, `ddcutil` / `brightnessctl`, `pkexec`, `upower`

---

## Quick Start

### Build & Install Rust Quickshell Helpers

```bash
./scripts/install-rust-helpers
```

Compiles `hyprdeck-cli`, `qs-helper` (`hyprdeck-qs-helper`), and `weather-daemon` (`hyprdeck-weather`) in release mode and installs them into `~/.config/quickshell/scripts/`.

### Launch the GUI

```bash
# HyprDeck System Settings
./scripts/hyprdeck-settings

# Keybind Studio (floating window)
./scripts/hyprdeck-window

# Floating Keybind Cheatsheet (toggle / --open / --daemon)
./scripts/hyprdeck-cheatsheet

# Keybind Popup HUD (Wayland layershell)
./scripts/hyprdeck-popup
```

Running any launcher while its window is already active toggles or focuses it cleanly via Quickshell IPC.

### Useful CLI Commands

```bash
# Inspect merged Hyprland settings state
hyprdeck-cli settings state --json

# Inspect Display, Input, or Backups JSON state
hyprdeck-cli settings display state --json
hyprdeck-cli settings input state --json

# List, diff, or dry-run restore config backups
hyprdeck-cli settings backups list --json
hyprdeck-cli settings backups diff --id <BACKUP_ID> --json
hyprdeck-cli settings backups restore --id <BACKUP_ID> --dry-run --json

# Scan keybindings and verify against live hyprctl
hyprdeck-cli scan --oracle
hyprdeck-cli conflicts --json

# Migrate legacy ~/.config/hks and ~/.local/share/hks data (dry-run by default)
hyprdeck-cli migrate-data --json
```

### Key Environment Overrides

- `HYPRDECK_ROOT` — Override the repository root directory.
- `HYPRDECK_BACKUP_DIR` — Override the backup snapshot directory (default `~/.local/share/hyprdeck/backups`).
- `HYPRDECK_THEME_COLORS_PATH` — Override `colors.json` path for theme palette testing.
- `HYPRDECK_SETTINGS_IDLE_EXIT_SEC` — Idle timeout in seconds before a hidden `hyprdeck-settings --daemon` window auto-exits to free RAM (default `300`; `0` disables auto-exit).
- `HYPRDECK_SETTINGS_DEBUG=1` — Expose Quickshell IPC layout audit and inspection helpers.

---

## Repository Structure

```text
settings/       HyprDeck Settings QML app (pages, services, components, tests)
frontend/       Keybind Studio, Floating Cheatsheet, Popup HUD, shared Deck theme, and responsive UI primitives
crates/         Rust workspace crates (hyprdeck-core, hyprdeck-settings, hyprdeck-keybinds, hyprdeck-cli)
weather-daemon/ Rust Open-Meteo background polling & caching daemon (hyprdeck-weather)
qs-helper/      Rust unified CLI helper for Quickshell & Settings JSON/media/clipboard (hyprdeck-qs-helper)
scripts/        Launchers (hyprdeck-settings, hyprdeck-window, hyprdeck-cheatsheet, hyprdeck-popup), Rust installer & guards
shared/         JSON schemas (bindings.schema.json)
tests/          Shared fixtures for Rust integration tests
docs/           Runbook, roadmap, legacy compatibility inventory, and architecture notes
```

---

## Verification & Development

Run the 7-stage verification pipeline (backend tests, frontend & settings QML tests, `qmllint`, `Deck.*` theme token check, headless scene-warning check, multi-size responsive layout audit, and brand guard):

```bash
./scripts/hyprdeck-check

# Strict responsive layout audit across 1.0x / 1.25x / 1.5x viewport matrix and hysteresis sweeps
./scripts/hyprdeck-layout-check --strict --target all
```

Generate offscreen visual layout contact sheets in `build/layout-shots/`:

```bash
python3 scripts/ui-capture/capture_layout_matrix.py --target all
```

---

## Documentation

- [docs/RUNBOOK.md](docs/RUNBOOK.md) — Manual verification checklist and sandboxed CLI workflows
- [docs/ROADMAP.md](docs/ROADMAP.md) — Project priorities and upcoming work
- [docs/LEGACY_NAMES.md](docs/LEGACY_NAMES.md) — Legacy compatibility shims, environment variables, and migration path
- [docs/HANDOFF.md](docs/HANDOFF.md) — Architecture and engineering overview
- [docs/MILESTONES.md](docs/MILESTONES.md) — Completed milestone summary
- [shared/schemas/bindings.schema.json](shared/schemas/bindings.schema.json) — Bindings JSON Schema
