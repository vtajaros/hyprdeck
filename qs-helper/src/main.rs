mod audio;
mod audio_meter;
mod backups;
mod bluetooth_ops;
mod bluetooth_state;
mod clipboard;
mod datetime;
mod default_apps;
mod keyboard;
mod media_art;
mod media_thumb;
mod network_extras;
mod network_ops;
mod network_state;
mod notify_wifi;
mod power_brightness;
mod qs_settings;
mod startup;
mod system_info;
mod themes;
mod util;
mod wallpapers;

use std::process::ExitCode;

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let Some(cmd) = args.first().map(|s| s.as_str()) else {
        eprintln!("Usage: hyprdeck-qs-helper <clipboard|atomic-write|wallpapers|media|notify|wifi|qs-settings|system-info|power|power-state|display-brightness|audio|apps|apps-state|themes|themes-state|network|network-state|bluetooth|bluetooth-state|keyboard|backups> ...");
        return ExitCode::from(2);
    };
    let rest = &args[1..];

    let code = match cmd {
        "clipboard" => clipboard::cmd_clipboard(rest),
        "atomic-write" => util::cmd_atomic_write(rest),
        "wallpapers" => wallpapers::cmd_wallpapers(rest),
        "media" => match rest.first().map(|s| s.as_str()) {
            Some("local-thumb") => media_thumb::cmd_local_thumb(&rest[1..]),
            Some("fetch-art") => {
                let Ok(rt) = tokio::runtime::Builder::new_current_thread()
                    .enable_all()
                    .build()
                else {
                    println!("MISS|");
                    return ExitCode::SUCCESS;
                };
                rt.block_on(media_art::cmd_fetch_art(&rest[1..]))
            }
            _ => {
                eprintln!("Usage: hyprdeck-qs-helper media <local-thumb|fetch-art> ...");
                2
            }
        },
        "notify" => match rest.first().map(|s| s.as_str()) {
            Some("focus-window") => notify_wifi::cmd_focus_window(&rest[1..]),
            _ => {
                eprintln!("Usage: hyprdeck-qs-helper notify focus-window <app> <desktop_entry>");
                2
            }
        },
        "wifi" => match rest.first().map(|s| s.as_str()) {
            Some("connect") => notify_wifi::cmd_wifi_connect(&rest[1..]),
            _ => {
                eprintln!("Usage: hyprdeck-qs-helper wifi connect <ssid>");
                2
            }
        },
        "qs-settings" => qs_settings::cmd_qs_settings(rest),
        "system-info" => system_info::cmd_system_info(),
        "system-diagnostics" => system_info::cmd_system_diagnostics(),
        "startup" => startup::cmd_startup(rest),
        "startup-state" => startup::cmd_startup_state(),
        "datetime" => datetime::cmd_datetime(rest),
        "datetime-state" => datetime::cmd_datetime_state(),
        "power" => power_brightness::cmd_power(rest),
        "power-state" => power_brightness::cmd_power_state(),
        "display-brightness" => power_brightness::cmd_display_brightness_set(rest),
        "audio" => audio::cmd_audio(rest),
        "apps" => default_apps::cmd_apps(rest),
        "apps-state" => default_apps::cmd_default_apps_state(),
        "themes" => themes::cmd_themes(rest),
        "themes-state" => themes::cmd_themes_state(),
        "network" => network_ops::cmd_network(rest),
        "network-state" => network_state::cmd_network_state(),
        "bluetooth" => bluetooth_ops::cmd_bluetooth(rest),
        "bluetooth-state" => bluetooth_state::cmd_bluetooth_state(),
        "keyboard" => keyboard::cmd_keyboard(rest),
        "backups" => backups::cmd_backups(rest),
        _ => {
            eprintln!("Unknown command: {cmd}");
            2
        }
    };

    ExitCode::from((code & 0xff) as u8)
}
