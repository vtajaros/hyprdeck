use clap::{Args, Parser, Subcommand};
use hyprdeck_core::diff::{MAX_DIFF_BYTES, MAX_DIFF_LINES};
use hyprdeck_core::env::EnvMap;
use hyprdeck_core::revert_guard::parse_watch_pid_arg;
use hyprdeck_core::transaction::{install_include_block, uninstall_include_block};
use hyprdeck_keybinds::discovery::{discover_config, probe_hyprctl_binds};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::path::PathBuf;
use std::process::ExitCode;

#[derive(Parser)]
#[command(name = "hyprdeck-cli", about = "HyprDeck unified Rust backend CLI")]
struct Cli {
    #[command(subcommand)]
    command: Commands,
}

#[derive(Subcommand)]
enum Commands {
    #[command(name = "internal-revert-watchdog", hide = true)]
    InternalRevertWatchdog {
        #[arg(long)]
        plan: PathBuf,
        #[arg(long, default_value_t = 15.0)]
        timeout: f64,
        #[arg(long = "watch-pid", default_value_t = 0)]
        watch_pid: i32,
        #[arg(long = "ready-fd", default_value_t = -1)]
        ready_fd: i32,
        #[arg(long = "poll-interval", default_value_t = 0.05)]
        poll_interval: f64,
    },
    #[command(name = "internal-recorder-watchdog", hide = true)]
    InternalRecorderWatchdog {
        #[arg(long)]
        submap: String,
        #[arg(long, default_value_t = 20.0)]
        timeout: f64,
        #[arg(long = "watch-pid", default_value_t = 0)]
        watch_pid: i32,
        #[arg(long = "ready-fd", default_value_t = -1)]
        ready_fd: i32,
    },
    /// Scan Hyprland keybindings
    Scan {
        #[arg(long = "config-dir")]
        config_dir: Option<PathBuf>,
        #[arg(long)]
        entrypoint: Option<PathBuf>,
        #[arg(long)]
        compact: bool,
        #[arg(long = "no-live")]
        no_live: bool,
        #[arg(long)]
        oracle: bool,
        #[arg(long)]
        sidecar: Option<PathBuf>,
    },
    /// Detect or pre-flight check keybinding conflicts
    Conflicts {
        #[command(subcommand)]
        sub: Option<ConflictsCommands>,
        #[arg(long = "config-dir")]
        config_dir: Option<PathBuf>,
        #[arg(long)]
        json: bool,
    },
    /// List available Hyprland dispatchers
    Dispatchers {
        #[arg(long)]
        json: bool,
    },
    /// List valid keybind categories
    Categories {
        #[arg(long)]
        json: bool,
    },
    /// Manage persistent description/category sidecar overrides
    Sidecar {
        #[command(subcommand)]
        sub: SidecarCommands,
    },
    /// Interactive keybind recorder submap lifecycle
    Recorder {
        #[command(subcommand)]
        sub: RecorderCommands,
    },
    /// Safely edit keybindings (add, replace, comment-out, uncomment, delete)
    Edit(EditArgs),
    /// Restore a keybind config backup
    Restore {
        backup_id: Option<String>,
        #[arg(long)]
        latest: bool,
        #[arg(long)]
        apply: bool,
        #[arg(long = "dry-run")]
        dry_run: bool,
        #[arg(long)]
        reload: bool,
        #[arg(long)]
        json: bool,
    },
    /// List keybind config backups
    Backups {
        #[arg(long)]
        json: bool,
    },
    /// Manage hks-overrides.lua include block in hyprland.lua
    Overrides {
        #[command(subcommand)]
        sub: OverridesCommands,
    },
    /// Migrate legacy ~/.config/hks and ~/.local/share/hks directories
    #[command(name = "migrate-data")]
    MigrateData {
        #[arg(long)]
        apply: bool,
        #[arg(long)]
        json: bool,
    },
    /// System Settings subcommands
    Settings {
        #[command(subcommand)]
        sub: SettingsCommands,
    },
    /// Dispatch Quickshell / Settings helper subcommands (same as invoking via hyprdeck-qs-helper symlink)
    #[command(name = "qs-helper")]
    QsHelper {
        #[arg(trailing_var_arg = true, allow_hyphen_values = true)]
        args: Vec<String>,
    },
    /// Exit 0 if a Hyprland client with exact title and class is currently mapped, else 1
    #[command(name = "window-mapped")]
    WindowMapped {
        #[arg(long)]
        title: String,
        #[arg(long)]
        class: String,
    },
}

#[derive(Subcommand)]
enum ConflictsCommands {
    Check {
        #[arg(long, default_value = "", allow_hyphen_values = true)]
        mods: String,
        #[arg(long, allow_hyphen_values = true)]
        key: String,
        #[arg(long, default_value = "")]
        submap: String,
        #[arg(long = "exclude-id")]
        exclude_id: Option<String>,
        #[arg(long)]
        release: bool,
        #[arg(long = "long-press")]
        long_press: bool,
        #[arg(long)]
        json: bool,
    },
}

#[derive(Subcommand)]
enum SidecarCommands {
    Get {
        #[arg(long)]
        id: String,
        #[arg(long)]
        json: bool,
    },
    Set {
        #[arg(long)]
        id: String,
        #[arg(long, allow_hyphen_values = true)]
        desc: Option<String>,
        #[arg(long)]
        cat: Option<String>,
        #[arg(long)]
        json: bool,
    },
    Clear {
        #[arg(long)]
        id: Option<String>,
        #[arg(long, allow_hyphen_values = true)]
        key: Option<String>,
        #[arg(long, allow_hyphen_values = true)]
        mods: Option<String>,
        #[arg(long)]
        submap: Option<String>,
        #[arg(long)]
        dispatcher: Option<String>,
        #[arg(long)]
        json: bool,
    },
    List {
        #[arg(long)]
        orphans: bool,
        #[arg(long)]
        json: bool,
    },
}

#[derive(Subcommand)]
enum RecorderCommands {
    Enter {
        #[arg(long, default_value_t = 20.0)]
        timeout: f64,
        #[arg(long)]
        json: bool,
    },
    Leave {
        #[arg(long)]
        json: bool,
    },
    Heal {
        #[arg(long)]
        json: bool,
    },
    Status {
        #[arg(long)]
        json: bool,
    },
}

#[derive(Args)]
struct EditArgs {
    #[command(subcommand)]
    sub: Option<EditSubcommand>,
    #[arg(long = "comment-out")]
    comment_out: Option<String>,
    #[arg(long)]
    uncomment: Option<String>,
    #[arg(long)]
    delete: Option<String>,
    #[arg(long)]
    apply: bool,
    #[arg(long = "dry-run")]
    dry_run: bool,
    #[arg(long)]
    reload: bool,
    #[arg(long)]
    json: bool,
}

#[derive(Subcommand)]
enum EditSubcommand {
    Add {
        #[arg(long, default_value = "", allow_hyphen_values = true)]
        mods: String,
        #[arg(long, allow_hyphen_values = true)]
        key: String,
        #[arg(long, default_value = "exec_cmd")]
        dispatcher: String,
        #[arg(long, allow_hyphen_values = true)]
        args: Option<String>,
        #[arg(long)]
        flags: Option<String>,
        #[arg(long)]
        submap: Option<String>,
        #[arg(long, allow_hyphen_values = true)]
        desc: Option<String>,
        #[arg(long)]
        cat: Option<String>,
        #[arg(long)]
        apply: bool,
        #[arg(long = "dry-run")]
        dry_run: bool,
        #[arg(long)]
        reload: bool,
        #[arg(long)]
        json: bool,
    },
    Replace {
        #[arg(long)]
        id: String,
        #[arg(long, default_value = "", allow_hyphen_values = true)]
        mods: String,
        #[arg(long, allow_hyphen_values = true)]
        key: String,
        #[arg(long)]
        dispatcher: Option<String>,
        #[arg(long, allow_hyphen_values = true)]
        args: Option<String>,
        #[arg(long = "preserve-dispatcher")]
        preserve_dispatcher: bool,
        #[arg(long, allow_hyphen_values = true)]
        desc: Option<String>,
        #[arg(long)]
        cat: Option<String>,
        #[arg(long)]
        apply: bool,
        #[arg(long = "dry-run")]
        dry_run: bool,
        #[arg(long)]
        reload: bool,
        #[arg(long)]
        json: bool,
    },
}

#[derive(Subcommand)]
enum OverridesCommands {
    #[command(name = "install-include")]
    InstallInclude {
        #[arg(long = "config-dir")]
        config_dir: Option<PathBuf>,
        #[arg(long = "scan-sha256")]
        scan_sha256: String,
        #[arg(long = "reload-mode", default_value = "config-only")]
        reload_mode: String,
        #[arg(long)]
        apply: bool,
        #[arg(long)]
        json: bool,
    },
    #[command(name = "uninstall-include")]
    UninstallInclude {
        #[arg(long = "config-dir")]
        config_dir: Option<PathBuf>,
        #[arg(long = "scan-sha256")]
        scan_sha256: String,
        #[arg(long = "reload-mode", default_value = "config-only")]
        reload_mode: String,
        #[arg(long)]
        apply: bool,
        #[arg(long)]
        json: bool,
    },
}

#[derive(Subcommand)]
enum SettingsCommands {
    State {
        #[arg(long = "config-dir")]
        config_dir: Option<PathBuf>,
        #[arg(long = "no-live")]
        no_live: bool,
        #[arg(long)]
        json: bool,
    },
    Preview {
        #[arg(long, allow_hyphen_values = true)]
        inline: String,
        #[arg(long)]
        json: bool,
    },
    #[command(name = "revert-preview")]
    RevertPreview {
        #[arg(long)]
        json: bool,
    },
    Commit {
        #[arg(long, allow_hyphen_values = true)]
        inline: String,
        #[arg(long = "scan-sha256")]
        scan_sha256: String,
        #[arg(long = "config-dir")]
        config_dir: Option<PathBuf>,
        #[arg(long = "reload-mode", default_value = "config-only")]
        reload_mode: String,
        #[arg(long)]
        apply: bool,
        #[arg(long)]
        json: bool,
    },
    Reset {
        #[arg(long)]
        section: Option<String>,
        #[arg(long = "option-id")]
        option_id: Option<String>,
        #[arg(long = "scan-sha256")]
        scan_sha256: String,
        #[arg(long = "config-dir")]
        config_dir: Option<PathBuf>,
        #[arg(long = "reload-mode", default_value = "config-only")]
        reload_mode: String,
        #[arg(long)]
        apply: bool,
        #[arg(long)]
        json: bool,
    },
    Display {
        #[command(subcommand)]
        sub: DisplayCommands,
    },
    Input {
        #[command(subcommand)]
        sub: InputCommands,
    },
    Power {
        #[command(subcommand)]
        sub: PowerCommands,
    },
    Themes {
        #[command(subcommand)]
        sub: ThemesCommands,
    },
    Backups {
        #[command(subcommand)]
        sub: BackupsCommands,
    },
}

#[derive(Subcommand)]
enum DisplayCommands {
    State {
        #[arg(long = "config-dir")]
        config_dir: Option<PathBuf>,
        #[arg(long = "no-live")]
        no_live: bool,
        #[arg(long)]
        json: bool,
    },
    Apply {
        #[arg(long, allow_hyphen_values = true)]
        inline: String,
        #[arg(long = "scan-sha256")]
        scan_sha256: String,
        #[arg(long = "config-dir")]
        config_dir: Option<PathBuf>,
        #[arg(long = "reload-mode", default_value = "config-only")]
        reload_mode: String,
        #[arg(long, default_value_t = 15.0)]
        timeout: f64,
        #[arg(long = "watch-pid")]
        watch_pid: Option<String>,
        #[arg(long)]
        apply: bool,
        #[arg(long)]
        json: bool,
    },
    Confirm {
        #[arg(long)]
        json: bool,
    },
    Revert {
        #[arg(long = "no-live")]
        no_live: bool,
        #[arg(long)]
        json: bool,
    },
}

#[derive(Subcommand)]
enum InputCommands {
    State {
        #[arg(long = "config-dir")]
        config_dir: Option<PathBuf>,
        #[arg(long = "no-live")]
        no_live: bool,
        #[arg(long)]
        json: bool,
    },
    Apply {
        #[arg(long, allow_hyphen_values = true)]
        inline: String,
        #[arg(long = "scan-sha256")]
        scan_sha256: String,
        #[arg(long = "config-dir")]
        config_dir: Option<PathBuf>,
        #[arg(long = "reload-mode", default_value = "config-only")]
        reload_mode: String,
        #[arg(long, default_value_t = 15.0)]
        timeout: f64,
        #[arg(long = "watch-pid")]
        watch_pid: Option<String>,
        #[arg(long)]
        apply: bool,
        #[arg(long)]
        json: bool,
    },
    Confirm {
        #[arg(long)]
        json: bool,
    },
    Revert {
        #[arg(long = "no-live")]
        no_live: bool,
        #[arg(long)]
        json: bool,
    },
}

#[derive(Subcommand)]
enum PowerCommands {
    Idle {
        #[arg(long)]
        dim: Option<i64>,
        #[arg(long)]
        lock: Option<i64>,
        #[arg(long)]
        dpms: Option<i64>,
        #[arg(long)]
        json: bool,
    },
}

#[derive(Subcommand)]
enum ThemesCommands {
    Gtk {
        name: String,
        #[arg(long)]
        json: bool,
    },
    Icons {
        name: String,
        #[arg(long)]
        json: bool,
    },
    Cursor {
        name: String,
        size: Option<i64>,
        #[arg(long)]
        json: bool,
    },
    Qt {
        #[arg(long)]
        style: Option<String>,
        #[arg(long)]
        icons: Option<String>,
        #[arg(long)]
        colors: Option<String>,
        #[arg(long)]
        json: bool,
    },
}

#[derive(Subcommand)]
enum BackupsCommands {
    List {
        #[arg(long)]
        json: bool,
    },
    Diff {
        #[arg(long)]
        id: String,
        #[arg(long)]
        json: bool,
    },
    Restore {
        #[arg(long)]
        id: String,
        #[arg(long)]
        apply: bool,
        #[arg(long = "dry-run")]
        dry_run: bool,
        #[arg(long)]
        force: bool,
        #[arg(long = "no-reload")]
        no_reload: bool,
        #[arg(long = "expected-sha256")]
        expected_sha256: Option<String>,
        #[arg(long)]
        json: bool,
    },
}

fn emit_json(val: &Value, compact: bool) {
    if compact {
        println!("{}", serde_json::to_string(val).unwrap_or_default());
    } else {
        println!("{}", serde_json::to_string_pretty(val).unwrap_or_default());
    }
}

fn emit_ok_json(val: &Value) -> i32 {
    emit_json(val, false);
    if val.get("ok").and_then(|v| v.as_bool()).unwrap_or(false)
        || val.get("applied").and_then(|v| v.as_bool()).unwrap_or(false)
    {
        0
    } else {
        1
    }
}

fn is_qs_helper_argv0(argv0: &str) -> bool {
    let base = std::path::Path::new(argv0)
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or(argv0);
    base == "hyprdeck-qs-helper" || base == "qs-helper"
}

fn is_window_mapped_in_json(clients_json: &str, title: &str, class: &str) -> bool {
    let Ok(Value::Array(clients)) = serde_json::from_str::<Value>(clients_json) else {
        return false;
    };
    clients.iter().any(|item| {
        let Some(obj) = item.as_object() else {
            return false;
        };
        obj.get("title").and_then(|v| v.as_str()) == Some(title)
            && obj.get("class").and_then(|v| v.as_str()) == Some(class)
            && obj.get("mapped").and_then(|v| v.as_bool()).unwrap_or(true)
    })
}

fn check_window_mapped(title: &str, class: &str) -> i32 {
    let Ok(out) = std::process::Command::new("hyprctl")
        .args(["clients", "-j"])
        .output()
    else {
        return 1;
    };
    if !out.status.success() {
        return 1;
    }
    let raw = String::from_utf8_lossy(&out.stdout);
    if is_window_mapped_in_json(&raw, title, class) {
        0
    } else {
        1
    }
}

fn main() -> ExitCode {
    let raw_args: Vec<String> = std::env::args().collect();
    if raw_args
        .first()
        .map(|s| is_qs_helper_argv0(s))
        .unwrap_or(false)
    {
        let code = hyprdeck_qs_helper::run(&raw_args[1..]);
        return ExitCode::from((code & 0xff) as u8);
    }

    let cli = Cli::parse();
    let env = EnvMap::from_system();

    let code: i32 = match cli.command {
        Commands::InternalRevertWatchdog {
            plan,
            timeout,
            watch_pid,
            ready_fd,
            poll_interval,
        } => hyprdeck_core::revert_watchdog::run_revert_watchdog(
            &plan,
            timeout,
            watch_pid,
            if ready_fd >= 0 { Some(ready_fd) } else { None },
            poll_interval,
        ),
        Commands::InternalRecorderWatchdog {
            submap,
            timeout,
            watch_pid,
            ready_fd,
        } => hyprdeck_keybinds::recorder::run_recorder_watchdog(
            &submap,
            timeout,
            watch_pid,
            if ready_fd >= 0 { Some(ready_fd) } else { None },
        ),
        Commands::Scan {
            config_dir,
            entrypoint,
            compact,
            no_live,
            oracle,
            sidecar,
        } => match hyprdeck_keybinds::scan::scan_config(
            config_dir.as_deref(),
            entrypoint.as_deref(),
            no_live,
            sidecar.as_deref(),
            &env,
        ) {
            Ok(doc) => {
                let mut v = serde_json::to_value(&doc).unwrap_or_else(|_| json!({}));
                if oracle {
                    let live = probe_hyprctl_binds().unwrap_or_default();
                    let cmp = hyprdeck_keybinds::oracle::compare_with_oracle(&doc.binds, &live);
                    let ok = cmp.get("matched").and_then(|x| x.as_bool()).unwrap_or(false);
                    if let Some(obj) = v.as_object_mut() {
                        obj.insert("oracle".into(), cmp);
                    }
                    emit_json(&v, compact);
                    if ok { 0 } else { 1 }
                } else {
                    emit_json(&v, compact);
                    0
                }
            }
            Err(e) => {
                eprintln!("{e}");
                1
            }
        },
        Commands::Conflicts {
            sub, config_dir, ..
        } => match sub {
            Some(ConflictsCommands::Check {
                mods,
                key,
                submap,
                exclude_id,
                release,
                long_press,
                ..
            }) => match hyprdeck_keybinds::scan::scan_config(None, None, true, None, &env) {
                Ok(doc) => {
                    let res = hyprdeck_keybinds::conflicts::check_candidate_conflict(
                        &doc.binds,
                        &doc.disabled_binds,
                        &mods,
                        &key,
                        &submap,
                        exclude_id.as_deref(),
                        release,
                        long_press,
                    );
                    emit_ok_json(&res)
                }
                Err(e) => {
                    emit_ok_json(&json!({"ok": false, "error": e}))
                }
            },
            None => match hyprdeck_keybinds::scan::scan_config(
                config_dir.as_deref(),
                None,
                true,
                None,
                &env,
            ) {
                Ok(doc) => {
                    emit_json(&json!({"ok": true, "conflicts": doc.conflicts}), false);
                    0
                }
                Err(e) => {
                    eprintln!("{e}");
                    1
                }
            },
        },
        Commands::Dispatchers { .. } => {
            emit_json(&hyprdeck_keybinds::dispatchers::dispatchers_json(), false);
            0
        }
        Commands::Categories { .. } => {
            emit_json(&hyprdeck_keybinds::dispatchers::categories_json(), false);
            0
        }
        Commands::Sidecar { sub } => match sub {
            SidecarCommands::Get { id, .. } => {
                match hyprdeck_keybinds::scan::scan_config(None, None, true, None, &env) {
                    Ok(doc) => match doc.binds.iter().find(|b| b.id == id) {
                        Some(b) => emit_ok_json(&hyprdeck_keybinds::sidecar_store::sidecar_get(b, &env)),
                        None => emit_ok_json(&json!({"ok": false, "error": format!("Bind not found: {id}")})),
                    },
                    Err(e) => emit_ok_json(&json!({"ok": false, "error": e})),
                }
            }
            SidecarCommands::Set { id, desc, cat, .. } => {
                match hyprdeck_keybinds::scan::scan_config(None, None, true, None, &env) {
                    Ok(doc) => match doc.binds.iter().find(|b| b.id == id) {
                        Some(b) => emit_ok_json(&hyprdeck_keybinds::sidecar_store::sidecar_set(
                            b,
                            desc.as_deref(),
                            cat.as_deref(),
                            &env,
                        )),
                        None => emit_ok_json(&json!({"ok": false, "error": format!("Bind not found: {id}")})),
                    },
                    Err(e) => emit_ok_json(&json!({"ok": false, "error": e})),
                }
            }
            SidecarCommands::Clear {
                id,
                key,
                mods,
                submap,
                dispatcher,
                ..
            } => {
                if let Some(bid) = id {
                    match hyprdeck_keybinds::scan::scan_config(None, None, true, None, &env) {
                        Ok(doc) => match doc.binds.iter().find(|b| b.id == bid) {
                            Some(b) => emit_ok_json(&hyprdeck_keybinds::sidecar_store::sidecar_clear(
                                Some(b),
                                None,
                                None,
                                None,
                                None,
                                &env,
                            )),
                            None => emit_ok_json(&json!({"ok": false, "error": format!("Bind not found: {bid}")})),
                        },
                        Err(e) => emit_ok_json(&json!({"ok": false, "error": e})),
                    }
                } else {
                    emit_ok_json(&hyprdeck_keybinds::sidecar_store::sidecar_clear(
                        None,
                        key.as_deref(),
                        mods.as_deref(),
                        submap.as_deref(),
                        dispatcher.as_deref(),
                        &env,
                    ))
                }
            }
            SidecarCommands::List { orphans, .. } => {
                let binds = hyprdeck_keybinds::scan::scan_config(None, None, true, None, &env)
                    .map(|d| d.binds)
                    .unwrap_or_default();
                emit_ok_json(&hyprdeck_keybinds::sidecar_store::sidecar_list(
                    &binds, orphans, &env,
                ))
            }
        },
        Commands::Recorder { sub } => match sub {
            RecorderCommands::Enter { timeout, .. } => {
                emit_ok_json(&hyprdeck_keybinds::recorder::recorder_enter(timeout))
            }
            RecorderCommands::Leave { .. } => {
                emit_ok_json(&hyprdeck_keybinds::recorder::recorder_leave())
            }
            RecorderCommands::Heal { .. } => {
                emit_ok_json(&hyprdeck_keybinds::recorder::recorder_heal())
            }
            RecorderCommands::Status { .. } => {
                emit_ok_json(&hyprdeck_keybinds::recorder::recorder_status())
            }
        },
        Commands::Edit(e) => match e.sub {
            Some(EditSubcommand::Add {
                mods,
                key,
                dispatcher,
                args,
                flags,
                submap,
                desc,
                cat,
                apply,
                dry_run,
                reload,
                ..
            }) => {
                let res = hyprdeck_keybinds::editor::edit_add(
                    &mods,
                    &key,
                    &dispatcher,
                    args.as_deref(),
                    flags.as_deref(),
                    submap.as_deref(),
                    desc.as_deref(),
                    cat.as_deref(),
                    apply && !dry_run,
                    reload,
                    &env,
                );
                emit_ok_json(&res)
            }
            Some(EditSubcommand::Replace {
                id,
                mods,
                key,
                dispatcher,
                args,
                preserve_dispatcher,
                desc,
                cat,
                apply,
                dry_run,
                reload,
                ..
            }) => {
                let res = hyprdeck_keybinds::editor::edit_replace(
                    &id,
                    &mods,
                    &key,
                    dispatcher.as_deref(),
                    args.as_deref(),
                    preserve_dispatcher,
                    desc.as_deref(),
                    cat.as_deref(),
                    apply && !dry_run,
                    reload,
                    &env,
                );
                emit_ok_json(&res)
            }
            None => {
                let eff_apply = e.apply && !e.dry_run;
                if let Some(id) = e.comment_out {
                    emit_ok_json(&hyprdeck_keybinds::editor::edit_comment_out(
                        &id, eff_apply, e.reload, &env,
                    ))
                } else if let Some(id) = e.uncomment {
                    emit_ok_json(&hyprdeck_keybinds::editor::edit_uncomment(
                        &id, eff_apply, e.reload, &env,
                    ))
                } else if let Some(id) = e.delete {
                    emit_ok_json(&hyprdeck_keybinds::editor::edit_delete(
                        &id, eff_apply, e.reload, &env,
                    ))
                } else {
                    emit_ok_json(&json!({"ok": false, "applied": false, "errors": ["No edit action specified."]}))
                }
            }
        },
        Commands::Restore {
            backup_id,
            latest,
            apply,
            dry_run,
            reload,
            ..
        } => emit_ok_json(&hyprdeck_keybinds::editor::keybind_restore(
            backup_id.as_deref(),
            latest,
            apply && !dry_run,
            reload,
            &env,
        )),
        Commands::Backups { .. } => {
            emit_ok_json(&hyprdeck_settings::backups_ops::list_backups_json(None, &env))
        }
        Commands::Overrides { sub } => match sub {
            OverridesCommands::InstallInclude {
                config_dir,
                scan_sha256,
                reload_mode,
                apply,
                ..
            } => match discover_config(config_dir.as_deref(), None, true, &env) {
                Ok(disc) => {
                    let tx = install_include_block(
                        std::path::Path::new(&disc.environment.config_dir),
                        std::path::Path::new(&disc.environment.entrypoint),
                        &scan_sha256,
                        &reload_mode,
                        None,
                        &env,
                        !apply,
                    );
                    let v = serde_json::to_value(&tx).unwrap_or_else(|_| json!({}));
                    emit_json(&v, false);
                    if tx.errors.is_empty() { 0 } else { 1 }
                }
                Err(e) => emit_ok_json(&json!({"ok": false, "errors": [e]})),
            },
            OverridesCommands::UninstallInclude {
                config_dir,
                scan_sha256,
                reload_mode,
                apply,
                ..
            } => match discover_config(config_dir.as_deref(), None, true, &env) {
                Ok(disc) => {
                    let tx = uninstall_include_block(
                        std::path::Path::new(&disc.environment.config_dir),
                        std::path::Path::new(&disc.environment.entrypoint),
                        &scan_sha256,
                        &reload_mode,
                        None,
                        &env,
                        !apply,
                    );
                    let v = serde_json::to_value(&tx).unwrap_or_else(|_| json!({}));
                    emit_json(&v, false);
                    if tx.errors.is_empty() { 0 } else { 1 }
                }
                Err(e) => emit_ok_json(&json!({"ok": false, "errors": [e]})),
            },
        },
        Commands::MigrateData { apply, .. } => {
            emit_ok_json(&hyprdeck_core::data_migration::migrate_data(apply, &env))
        }
        Commands::Settings { sub } => match sub {
            SettingsCommands::State {
                config_dir,
                no_live,
                ..
            } => match hyprdeck_settings::state::current_state(
                config_dir.as_deref(),
                None,
                no_live,
                &env,
            ) {
                Ok(v) => {
                    emit_json(&v, false);
                    0
                }
                Err(e) => {
                    eprintln!("{e}");
                    1
                }
            },
            SettingsCommands::Preview { inline, .. } => {
                match serde_json::from_str::<Value>(&inline) {
                    Ok(Value::Object(map)) => {
                        emit_ok_json(&hyprdeck_settings::preview::preview_settings(&map))
                    }
                    _ => emit_ok_json(&json!({"ok": false, "error": "Invalid --inline JSON object"})),
                }
            }
            SettingsCommands::RevertPreview { .. } => {
                emit_ok_json(&hyprdeck_settings::preview::revert_preview())
            }
            SettingsCommands::Commit {
                inline,
                scan_sha256,
                config_dir,
                reload_mode,
                apply,
                ..
            } => match discover_config(config_dir.as_deref(), None, true, &env) {
                Ok(disc) => {
                    let parsed: Value = match serde_json::from_str(&inline) {
                        Ok(v) => v,
                        Err(e) => {
                            return ExitCode::from(emit_ok_json(&json!({
                                "applied": false,
                                "errors": [format!("Invalid --inline JSON: {e}")],
                            })) as u8);
                        }
                    };
                    let changes = parsed
                        .get("changes")
                        .and_then(|v| v.as_object())
                        .cloned()
                        .unwrap_or_else(|| parsed.as_object().cloned().unwrap_or_default());
                    let resets: Vec<String> = parsed
                        .get("resets")
                        .and_then(|v| v.as_array())
                        .map(|a| a.iter().filter_map(|x| x.as_str().map(|s| s.to_string())).collect())
                        .unwrap_or_default();
                    let tx = hyprdeck_settings::commit::commit_settings(
                        &changes,
                        &resets,
                        std::path::Path::new(&disc.environment.config_dir),
                        std::path::Path::new(&disc.environment.entrypoint),
                        &scan_sha256,
                        &reload_mode,
                        None,
                        &env,
                        !apply,
                    );
                    let v = serde_json::to_value(&tx).unwrap_or_else(|_| json!({}));
                    emit_json(&v, false);
                    if tx.errors.is_empty() { 0 } else { 1 }
                }
                Err(e) => emit_ok_json(&json!({"applied": false, "errors": [e]})),
            },
            SettingsCommands::Reset {
                section,
                option_id,
                scan_sha256,
                config_dir,
                reload_mode,
                apply,
                ..
            } => match discover_config(config_dir.as_deref(), None, true, &env) {
                Ok(disc) => {
                    let tx = hyprdeck_settings::commit::reset_settings(
                        section.as_deref(),
                        option_id.as_deref(),
                        std::path::Path::new(&disc.environment.config_dir),
                        std::path::Path::new(&disc.environment.entrypoint),
                        &scan_sha256,
                        &reload_mode,
                        None,
                        &env,
                        !apply,
                    );
                    let v = serde_json::to_value(&tx).unwrap_or_else(|_| json!({}));
                    emit_json(&v, false);
                    if tx.errors.is_empty() { 0 } else { 1 }
                }
                Err(e) => emit_ok_json(&json!({"applied": false, "errors": [e]})),
            },
            SettingsCommands::Display { sub } => match sub {
                DisplayCommands::State {
                    config_dir,
                    no_live,
                    ..
                } => match hyprdeck_settings::display::get_display_state(
                    config_dir.as_deref(),
                    None,
                    no_live,
                    None,
                    &env,
                ) {
                    Ok(v) => {
                        emit_json(&v, false);
                        0
                    }
                    Err(e) => {
                        eprintln!("{e}");
                        1
                    }
                },
                DisplayCommands::Apply {
                    inline,
                    scan_sha256,
                    config_dir,
                    reload_mode,
                    timeout,
                    watch_pid,
                    apply,
                    ..
                } => match discover_config(config_dir.as_deref(), None, true, &env) {
                    Ok(disc) => {
                        let parsed: Value = match serde_json::from_str(&inline) {
                            Ok(v) => v,
                            Err(e) => {
                                return ExitCode::from(emit_ok_json(&json!({
                                    "applied": false,
                                    "errors": [format!("Invalid --inline JSON: {e}")],
                                })) as u8);
                            }
                        };
                        let wp = match parse_watch_pid_arg(watch_pid.as_deref()) {
                            Ok(p) => Some(p),
                            Err(e) => {
                                return ExitCode::from(emit_ok_json(&json!({
                                    "applied": false,
                                    "errors": [e],
                                })) as u8);
                            }
                        };
                        let res = hyprdeck_settings::display::apply_display_changes(
                            &parsed,
                            std::path::Path::new(&disc.environment.config_dir),
                            std::path::Path::new(&disc.environment.entrypoint),
                            &scan_sha256,
                            timeout,
                            wp,
                            &reload_mode,
                            None,
                            None,
                            &env,
                            !apply,
                        );
                        emit_json(&res, false);
                        let errs_empty = res
                            .get("errors")
                            .and_then(|v| v.as_array())
                            .map(|a| a.is_empty())
                            .unwrap_or(false);
                        if errs_empty && (!apply || res.get("applied").and_then(|v| v.as_bool()) == Some(true)) {
                            0
                        } else {
                            1
                        }
                    }
                    Err(e) => emit_ok_json(&json!({"applied": false, "errors": [e]})),
                },
                DisplayCommands::Confirm { .. } => {
                    emit_ok_json(&hyprdeck_settings::display::confirm_display(None, &env))
                }
                DisplayCommands::Revert { no_live, .. } => emit_ok_json(
                    &hyprdeck_settings::display::revert_display(None, no_live, &env),
                ),
            },
            SettingsCommands::Input { sub } => match sub {
                InputCommands::State {
                    config_dir,
                    no_live,
                    ..
                } => match hyprdeck_settings::input::get_input_state(
                    config_dir.as_deref(),
                    None,
                    no_live,
                    None,
                    &env,
                ) {
                    Ok(v) => {
                        emit_json(&v, false);
                        0
                    }
                    Err(e) => {
                        eprintln!("{e}");
                        1
                    }
                },
                InputCommands::Apply {
                    inline,
                    scan_sha256,
                    config_dir,
                    reload_mode,
                    timeout,
                    watch_pid,
                    apply,
                    ..
                } => match discover_config(config_dir.as_deref(), None, true, &env) {
                    Ok(disc) => {
                        let parsed: Value = match serde_json::from_str(&inline) {
                            Ok(v) => v,
                            Err(e) => {
                                return ExitCode::from(emit_ok_json(&json!({
                                    "applied": false,
                                    "errors": [format!("Invalid --inline JSON: {e}")],
                                })) as u8);
                            }
                        };
                        let wp = match parse_watch_pid_arg(watch_pid.as_deref()) {
                            Ok(p) => Some(p),
                            Err(e) => {
                                return ExitCode::from(emit_ok_json(&json!({
                                    "applied": false,
                                    "errors": [e],
                                })) as u8);
                            }
                        };
                        let res = hyprdeck_settings::input::apply_input_changes(
                            &parsed,
                            std::path::Path::new(&disc.environment.config_dir),
                            std::path::Path::new(&disc.environment.entrypoint),
                            &scan_sha256,
                            timeout,
                            wp,
                            &reload_mode,
                            None,
                            None,
                            &env,
                            !apply,
                        );
                        emit_json(&res, false);
                        let errs_empty = res
                            .get("errors")
                            .and_then(|v| v.as_array())
                            .map(|a| a.is_empty())
                            .unwrap_or(false);
                        if errs_empty && (!apply || res.get("applied").and_then(|v| v.as_bool()) == Some(true)) {
                            0
                        } else {
                            1
                        }
                    }
                    Err(e) => emit_ok_json(&json!({"applied": false, "errors": [e]})),
                },
                InputCommands::Confirm { .. } => {
                    emit_ok_json(&hyprdeck_settings::input::confirm_input(None, &env))
                }
                InputCommands::Revert { no_live, .. } => {
                    emit_ok_json(&hyprdeck_settings::input::revert_input(None, no_live, &env))
                }
            },
            SettingsCommands::Power { sub } => match sub {
                PowerCommands::Idle {
                    dim, lock, dpms, ..
                } => {
                    let mut ch = HashMap::new();
                    if let Some(d) = dim {
                        ch.insert("dim".to_string(), d);
                    }
                    if let Some(l) = lock {
                        ch.insert("lock".to_string(), l);
                    }
                    if let Some(p) = dpms {
                        ch.insert("dpms".to_string(), p);
                    }
                    emit_ok_json(&hyprdeck_settings::power_idle::set_idle_timeouts(
                        &ch, &env, None, false,
                    ))
                }
            },
            SettingsCommands::Themes { sub } => match sub {
                ThemesCommands::Gtk { name, .. } => {
                    emit_ok_json(&hyprdeck_settings::themes_ops::set_gtk_theme(&name, &env, None))
                }
                ThemesCommands::Icons { name, .. } => {
                    emit_ok_json(&hyprdeck_settings::themes_ops::set_icon_theme(&name, &env, None))
                }
                ThemesCommands::Cursor { name, size, .. } => {
                    emit_ok_json(&hyprdeck_settings::themes_ops::set_cursor(&name, size, &env, None))
                }
                ThemesCommands::Qt {
                    style,
                    icons,
                    colors,
                    ..
                } => emit_ok_json(&hyprdeck_settings::themes_ops::set_qt(
                    style.as_deref(),
                    icons.as_deref(),
                    colors.as_deref(),
                    &env,
                    None,
                )),
            },
            SettingsCommands::Backups { sub } => match sub {
                BackupsCommands::List { .. } => {
                    emit_ok_json(&hyprdeck_settings::backups_ops::list_backups_json(None, &env))
                }
                BackupsCommands::Diff { id, .. } => {
                    emit_ok_json(&hyprdeck_settings::backups_ops::diff_backup(
                        &id,
                        None,
                        &env,
                        MAX_DIFF_LINES,
                        MAX_DIFF_BYTES,
                    ))
                }
                BackupsCommands::Restore {
                    id,
                    apply,
                    dry_run,
                    force,
                    no_reload,
                    expected_sha256,
                    ..
                } => emit_ok_json(&hyprdeck_settings::backups_ops::safe_restore_backup(
                    &id,
                    apply && !dry_run,
                    !no_reload,
                    force,
                    expected_sha256.as_deref(),
                    None,
                    &env,
                )),
            },
        },
        Commands::QsHelper { args } => hyprdeck_qs_helper::run(&args),
        Commands::WindowMapped { title, class } => check_window_mapped(&title, &class),
    };

    ExitCode::from((code & 0xff) as u8)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn detects_qs_helper_multicall_argv0() {
        assert!(is_qs_helper_argv0("hyprdeck-qs-helper"));
        assert!(is_qs_helper_argv0("/home/u/.config/quickshell/scripts/hyprdeck-qs-helper"));
        assert!(is_qs_helper_argv0("qs-helper"));
        assert!(!is_qs_helper_argv0("hyprdeck-cli"));
        assert!(!is_qs_helper_argv0("/usr/bin/hyprdeck-cli"));
    }

    #[test]
    fn checks_window_mapped_from_hyprctl_clients_json() {
        let sample = r#"[
            {"title": "HyprDeck Settings", "class": "org.quickshell", "mapped": true},
            {"title": "Hidden Deck", "class": "org.quickshell", "mapped": false},
            {"title": "Terminal", "class": "kitty"}
        ]"#;
        assert!(is_window_mapped_in_json(sample, "HyprDeck Settings", "org.quickshell"));
        assert!(!is_window_mapped_in_json(sample, "Hidden Deck", "org.quickshell"));
        assert!(is_window_mapped_in_json(sample, "Terminal", "kitty"));
        assert!(!is_window_mapped_in_json(sample, "Missing", "org.quickshell"));
        assert!(!is_window_mapped_in_json("not json", "HyprDeck Settings", "org.quickshell"));
    }
}
