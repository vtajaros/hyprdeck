use crate::util::run_cmd_timeout;
use serde::Serialize;
use std::collections::HashMap;
use std::time::Duration;

#[derive(Serialize)]
struct DateTimeState {
    available: bool,
    timezone: String,
    ntp_enabled: bool,
    ntp_synced: bool,
    rtc_local: bool,
    locale: String,
    timezones: Vec<String>,
    locales: Vec<String>,
}

fn parse_kv_lines(raw: &str) -> HashMap<String, String> {
    let mut map = HashMap::new();
    for line in raw.lines() {
        if let Some((k, v)) = line.split_once('=') {
            map.insert(k.trim().to_string(), v.trim().to_string());
        }
    }
    map
}

fn read_locale() -> String {
    let (ok, out, _) = run_cmd_timeout("localectl", &["status"], &[], Duration::from_secs(4));
    if ok {
        for line in out.lines() {
            if let Some(rest) = line.trim().strip_prefix("System Locale:") {
                for tok in rest.split_whitespace() {
                    if let Some(lang) = tok.strip_prefix("LANG=") {
                        return lang.to_string();
                    }
                }
            }
        }
    }
    std::env::var("LANG").unwrap_or_else(|_| "en_US.UTF-8".to_string())
}

fn list_timezones() -> Vec<String> {
    let (ok, out, _) = run_cmd_timeout("timedatectl", &["list-timezones"], &[], Duration::from_secs(4));
    if !ok {
        return Vec::new();
    }
    out.lines()
        .map(|l| l.trim().to_string())
        .filter(|l| !l.is_empty())
        .collect()
}

fn list_locales() -> Vec<String> {
    let (ok, out, _) = run_cmd_timeout("localectl", &["list-locales"], &[], Duration::from_secs(4));
    if !ok {
        return Vec::new();
    }
    out.lines()
        .map(|l| l.trim().to_string())
        .filter(|l| !l.is_empty())
        .collect()
}

pub fn cmd_datetime_state() -> i32 {
    let (ok, out, _) = run_cmd_timeout("timedatectl", &["show"], &[], Duration::from_secs(4));
    if !ok {
        let fallback = DateTimeState {
            available: false,
            timezone: String::new(),
            ntp_enabled: false,
            ntp_synced: false,
            rtc_local: false,
            locale: read_locale(),
            timezones: Vec::new(),
            locales: Vec::new(),
        };
        println!("{}", serde_json::to_string(&fallback).unwrap_or_else(|_| "{}".to_string()));
        return 0;
    }

    let kv = parse_kv_lines(&out);
    let state = DateTimeState {
        available: true,
        timezone: kv.get("Timezone").cloned().unwrap_or_else(|| "UTC".to_string()),
        ntp_enabled: kv.get("NTP").map(|v| v == "yes").unwrap_or(false),
        ntp_synced: kv.get("NTPSynchronized").map(|v| v == "yes").unwrap_or(false),
        rtc_local: kv.get("LocalRTC").map(|v| v == "yes").unwrap_or(false),
        locale: read_locale(),
        timezones: list_timezones(),
        locales: list_locales(),
    };
    match serde_json::to_string(&state) {
        Ok(json) => {
            println!("{json}");
            0
        }
        Err(e) => {
            eprintln!("datetime-state serialize error: {e}");
            1
        }
    }
}

pub fn cmd_datetime(args: &[String]) -> i32 {
    let Some(action) = args.first().map(|s| s.as_str()) else {
        eprintln!("Usage: hyprdeck-qs-helper datetime <set-timezone|set-ntp|set-locale> <value>");
        return 2;
    };
    if args.len() < 2 {
        eprintln!("Missing value for datetime {action}");
        return 2;
    }
    let val = args[1].trim();
    match action {
        "set-timezone" => {
            let valid = list_timezones();
            if !valid.iter().any(|tz| tz == val) {
                eprintln!("Unknown timezone: {val}");
                return 2;
            }
            let (ok, _, err) = run_cmd_timeout(
                "timedatectl",
                &["set-timezone", val],
                &[],
                Duration::from_secs(15),
            );
            if !ok {
                eprintln!("{}", if err.trim().is_empty() { "Failed to set timezone (authentication may be required)." } else { err.trim() });
                return 1;
            }
            0
        }
        "set-ntp" => {
            let arg = if val.eq_ignore_ascii_case("true") || val == "1" {
                "true"
            } else if val.eq_ignore_ascii_case("false") || val == "0" {
                "false"
            } else {
                eprintln!("Invalid boolean for set-ntp: {val}");
                return 2;
            };
            let (ok, _, err) = run_cmd_timeout(
                "timedatectl",
                &["set-ntp", arg],
                &[],
                Duration::from_secs(15),
            );
            if !ok {
                eprintln!("{}", if err.trim().is_empty() { "Failed to toggle NTP sync." } else { err.trim() });
                return 1;
            }
            0
        }
        "set-locale" => {
            let valid = list_locales();
            if !valid.iter().any(|loc| loc == val) {
                eprintln!("Unknown locale: {val}");
                return 2;
            }
            let lang_arg = format!("LANG={val}");
            let (ok, _, err) = run_cmd_timeout(
                "localectl",
                &["set-locale", &lang_arg],
                &[],
                Duration::from_secs(15),
            );
            if !ok {
                eprintln!("{}", if err.trim().is_empty() { "Failed to set system locale." } else { err.trim() });
                return 1;
            }
            0
        }
        _ => {
            eprintln!("Unknown datetime action: {action}");
            2
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_timedatectl_kv() {
        let raw = "Timezone=Asia/Manila\nNTP=yes\nNTPSynchronized=yes\nLocalRTC=no\n";
        let kv = parse_kv_lines(raw);
        assert_eq!(kv.get("Timezone").map(|s| s.as_str()), Some("Asia/Manila"));
        assert_eq!(kv.get("NTP").map(|s| s.as_str()), Some("yes"));
    }
}
