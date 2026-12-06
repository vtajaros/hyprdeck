mod clipboard;
mod media_art;
mod media_thumb;
mod notify_wifi;
mod qs_settings;
mod util;
mod wallpapers;

use std::process::ExitCode;

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let Some(cmd) = args.first().map(|s| s.as_str()) else {
        eprintln!("Usage: hyprdeck-qs-helper <clipboard|atomic-write|wallpapers|media|notify|wifi|qs-settings> ...");
        return ExitCode::from(2);
    };
    let rest = &args[1..];

    let code = match cmd {
        "clipboard" => clipboard::cmd_clipboard(rest),
        "atomic-write" => util::cmd_atomic_write(rest),
        "wallpapers" => wallpapers::cmd_wallpapers(),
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
        _ => {
            eprintln!("Unknown command: {cmd}");
            2
        }
    };

    ExitCode::from((code & 0xff) as u8)
}
