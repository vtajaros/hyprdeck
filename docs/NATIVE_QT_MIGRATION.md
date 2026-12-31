# Native Qt6 C++/Rust-CXX Migration Blueprint (HyprDeck Settings)

HyprDeck Settings currently runs on **Quickshell** (`quickshell -p settings/`), sharing the same QtQuick/QML runtime and Matugen live palette (`~/.config/quickshell/theme/colors.json`) as the Wayland bar, lockscreen, Popup HUD, and Floating Cheatsheet.

Because **none of `settings/pages/*.qml` import `Quickshell`**, migrating the standalone Settings window off Quickshell onto a native compiled Qt6 + Rust binary is cleanly scoped to replacing the **shell host + service IPC layer** while keeping 100% of the QML pages, shared components, and layout audit intact.

---

## 1. Current Architecture vs. Target Native Qt6 Architecture

| Layer | Today (Quickshell) | Target (Native Qt6 + CXX-Qt) |
| :--- | :--- | :--- |
| **Window Host** | `settings/shell.qml` + `FloatingWindow` (`org.quickshell`) | Rust/C++ `QGuiApplication` + `QQmlApplicationEngine` with native Wayland `app_id = "org.hyprdeck.settings"` |
| **Single-Instance & `--page`** | Bash polling `hyprctl clients -j` + `quickshell ipc` | `QLocalServer` / D-Bus activation (`org.hyprdeck.Settings`) |
| **Platform Paths (`Deck`)** | `Quickshell.env(...)`, `FileView`, `Quickshell.execDetached` in `frontend/theme/Deck.qml` | Rust/C++ `PlatformBridge` singleton (`QFileSystemWatcher` + `QProcess::startDetached`) |
| **Services (`settings/services/*`)** | 17 QML singletons spawning `Process` -> `hyprdeck-cli` / `hyprdeck-qs-helper` JSON stdout | `CXX-Qt` `#[cxx_qt::bridge]` QObject singletons calling `hyprdeck-core`, `hyprdeck-settings`, `hyprdeck-keybinds`, and `hyprdeck-qs-helper` **in-process** (zero subprocess spawn overhead, typed `QAbstractListModel`s) |
| **Pages & Components** | `settings/pages/*.qml`, `frontend/components/*.qml` | **Unchanged** — pure QtQuick / QtQuick.Controls QML |
| **Overlays (Popup HUD / Cheatsheet)** | `frontend/PopupShell.qml`, `frontend/cheatsheet/` | Keep on Quickshell (Wayland layershell) or migrate separately with `layer-shell-qt` |

---

## 2. Step-by-Step Migration Path

1. **Create `crates/hyprdeck-gui` (CXX-Qt binary):**
   - Initialize `QGuiApplication` with `QGuiApplication::setDesktopFileName("org.hyprdeck.settings")`.
   - Load `settings/WindowShell.qml` (changing root `FloatingWindow` to standard `QtQuick.Window` `ApplicationWindow`).
   - Add `QLocalServer` single-instance socket in `$XDG_RUNTIME_DIR/hyprdeck-settings.sock` accepting `--open` / `--toggle` / `--page <id>`.
2. **Replace `Deck` platform hooks:**
   - Expose `homeDir`, `configDir`, `cacheDir`, `rootPath`, `env()`, `execDetached()`, and live `colors.json` watching via a Rust `QFileSystemWatcher` bridge so `Deck.qml` no longer imports `Quickshell` or `Quickshell.Io`.
3. **Swap services incrementally (zero big-bang rewrite):**
   - Start with a generic `BackendRunner` C++/Rust `QObject` exposing async `runCommand(args)` -> JSON callback so existing `*Service.qml` files work immediately on native Qt6 without Quickshell `Process`.
   - Then convert hot services one by one (`SettingsService`, `AudioService`, `NetworkService`, `ThemesService`, `UserService`) to direct in-process Rust library calls via `CXX-Qt`, eliminating JSON serialization and subprocess spawns completely.
4. **Retire `scripts/hyprdeck-settings` daemon polling:**
   - Cold start drops to <150ms native binary launch with proper desktop entry (`org.hyprdeck.settings.desktop`), native Wayland app-id window rules, and no `--daemon` idle-exit timer needed.
