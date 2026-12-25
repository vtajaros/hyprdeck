use crate::util::run_cmd_timeout;
use serde::Serialize;
use std::fs;
use std::thread;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

#[derive(Serialize)]
struct SystemInfo {
    available: bool,
    hostname: Option<String>,
    os_name: Option<String>,
    os_age: Option<String>,
    kernel: Option<String>,
    vendor_model: Option<String>,
    cpu_model: Option<String>,
    cpu_cores: Option<usize>,
    ram_total: Option<String>,
    ram_used: Option<String>,
    disk_root_total: Option<String>,
    disk_root_used: Option<String>,
    disk_root_percent: Option<String>,
    gpu: Option<String>,
    uptime: Option<String>,
    hyprland_version: Option<String>,
    quickshell_version: Option<String>,
}

fn read_trimmed(path: &str) -> Option<String> {
    fs::read_to_string(path)
        .ok()
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
}

fn run_cmd(bin: &str, args: &[&str]) -> Option<String> {
    let (ok, out, _) = run_cmd_timeout(bin, args, &[], Duration::from_secs(5));
    if !ok {
        return None;
    }
    let s = out.trim().to_string();
    if s.is_empty() { None } else { Some(s) }
}

fn fmt_bytes(n: u64) -> String {
    let mut val = n as f64;
    for unit in ["B", "KiB", "MiB", "GiB", "TiB"] {
        if val < 1024.0 || unit == "TiB" {
            return if unit == "B" {
                format!("{n} B")
            } else {
                format!("{val:.1} {unit}")
            };
        }
        val /= 1024.0;
    }
    format!("{n} B")
}

fn parse_os_name() -> Option<String> {
    let raw = fs::read_to_string("/etc/os-release").ok()?;
    for line in raw.lines() {
        if let Some(rest) = line.strip_prefix("PRETTY_NAME=") {
            let v = rest.trim().trim_matches('"').to_string();
            if !v.is_empty() {
                return Some(v);
            }
        }
    }
    None
}

fn parse_cpu() -> (Option<String>, Option<usize>) {
    let Ok(raw) = fs::read_to_string("/proc/cpuinfo") else {
        return (None, None);
    };
    let mut model: Option<String> = None;
    let mut cores: usize = 0;
    for line in raw.lines() {
        if line.starts_with("processor") && line.contains(':') {
            cores += 1;
        } else if model.is_none() && line.starts_with("model name") {
            if let Some((_, val)) = line.split_once(':') {
                let v = val.trim().to_string();
                if !v.is_empty() {
                    model = Some(v);
                }
            }
        }
    }
    (model, if cores > 0 { Some(cores) } else { None })
}

fn parse_ram() -> (Option<String>, Option<String>) {
    let Ok(raw) = fs::read_to_string("/proc/meminfo") else {
        return (None, None);
    };
    let mut total_kb: Option<u64> = None;
    let mut avail_kb: Option<u64> = None;
    for line in raw.lines() {
        if let Some(rest) = line.strip_prefix("MemTotal:") {
            total_kb = rest.split_whitespace().next().and_then(|s| s.parse().ok());
        } else if let Some(rest) = line.strip_prefix("MemAvailable:") {
            avail_kb = rest.split_whitespace().next().and_then(|s| s.parse().ok());
        }
        if total_kb.is_some() && avail_kb.is_some() {
            break;
        }
    }
    match (total_kb, avail_kb) {
        (Some(t), Some(a)) => {
            let used = t.saturating_sub(a);
            (Some(fmt_bytes(t * 1024)), Some(fmt_bytes(used * 1024)))
        }
        _ => (None, None),
    }
}

fn format_uptime_secs(secs: u64) -> String {
    let days = secs / 86400;
    let hours = (secs % 86400) / 3600;
    let mins = (secs % 3600) / 60;
    let mut parts = Vec::new();
    if days > 0 {
        parts.push(format!("{days} {}", if days == 1 { "day" } else { "days" }));
    }
    if hours > 0 {
        parts.push(format!("{hours} {}", if hours == 1 { "hour" } else { "hours" }));
    }
    if mins > 0 || parts.is_empty() {
        parts.push(format!("{mins} {}", if mins == 1 { "minute" } else { "minutes" }));
    }
    format!("up {}", parts.join(", "))
}

fn parse_uptime() -> Option<String> {
    let raw = fs::read_to_string("/proc/uptime").ok()?;
    let secs: u64 = raw.split_whitespace().next()?.parse::<f64>().ok()? as u64;
    Some(format_uptime_secs(secs))
}

fn format_date_from_unix(ts: i64) -> String {
    // Civil date from Unix days (Howard Hinnant's algorithm, UTC)
    let z = ts.div_euclid(86400) + 719468;
    let era = if z >= 0 { z } else { z - 146096 } / 146097;
    let doe = (z - era * 146097) as u64;
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    let y = (yoe as i64) + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let year = if m <= 2 { y + 1 } else { y };
    let mon = match m {
        1 => "Jan",
        2 => "Feb",
        3 => "Mar",
        4 => "Apr",
        5 => "May",
        6 => "Jun",
        7 => "Jul",
        8 => "Aug",
        9 => "Sep",
        10 => "Oct",
        11 => "Nov",
        _ => "Dec",
    };
    format!("{mon} {d:02}, {year}")
}

fn parse_os_age() -> Option<String> {
    let created = fs::metadata("/").ok()?.created().ok()?;
    let birth_secs = created.duration_since(UNIX_EPOCH).ok()?.as_secs();
    if birth_secs == 0 {
        return None;
    }
    let now_secs = SystemTime::now().duration_since(UNIX_EPOCH).ok()?.as_secs();
    let days = now_secs.saturating_sub(birth_secs) / 86400;
    let since = format_date_from_unix(birth_secs as i64);
    let day_word = if days == 1 { "day" } else { "days" };
    Some(format!("{days} {day_word} (since {since})"))
}

pub fn cmd_system_info() -> i32 {
    // Fast direct /proc & /sys reads
    let hostname = read_trimmed("/proc/sys/kernel/hostname").or_else(|| read_trimmed("/etc/hostname"));
    let os_name = parse_os_name();
    let os_age = parse_os_age();
    let kernel = read_trimmed("/proc/sys/kernel/osrelease");

    let vendor = read_trimmed("/sys/class/dmi/id/sys_vendor");
    let product = read_trimmed("/sys/class/dmi/id/product_name");
    let vendor_model = match (vendor, product) {
        (Some(v), Some(p)) => Some(format!("{v} {p}")),
        (Some(v), None) => Some(v),
        (None, Some(p)) => Some(p),
        (None, None) => None,
    };

    let (cpu_model, cpu_cores) = parse_cpu();
    let (ram_total, ram_used) = parse_ram();
    let uptime = parse_uptime();

    // Run only the 4 external commands that can't be trivially read from /proc, in parallel
    let (df_out, lspci_out, hypr_out, qs_out) = thread::scope(|s| {
        let t_df = s.spawn(|| run_cmd("df", &["-B1", "/"]));
        let t_pci = s.spawn(|| run_cmd("lspci", &[]));
        let t_hypr = s.spawn(|| run_cmd("hyprctl", &["version"]));
        let t_qs = s.spawn(|| run_cmd("quickshell", &["--version"]));
        (
            t_df.join().ok().flatten(),
            t_pci.join().ok().flatten(),
            t_hypr.join().ok().flatten(),
            t_qs.join().ok().flatten(),
        )
    });

    let mut disk_root_total = None;
    let mut disk_root_used = None;
    let mut disk_root_percent = None;
    if let Some(out) = df_out {
        if let Some(line) = out.lines().nth(1) {
            let parts: Vec<&str> = line.split_whitespace().collect();
            if parts.len() >= 5 {
                if let (Ok(t), Ok(u)) = (parts[1].parse::<u64>(), parts[2].parse::<u64>()) {
                    disk_root_total = Some(fmt_bytes(t));
                    disk_root_used = Some(fmt_bytes(u));
                    disk_root_percent = Some(parts[4].to_string());
                }
            }
        }
    }

    let gpu = lspci_out.and_then(|out| {
        for line in out.lines() {
            let low = line.to_lowercase();
            if low.contains("vga compatible controller:")
                || low.contains("3d controller:")
                || low.contains("display controller:")
            {
                return Some(
                    line.trim()
                        .split_once(' ')
                        .map(|(_, rest)| rest.trim().to_string())
                        .unwrap_or_else(|| line.trim().to_string()),
                );
            }
        }
        None
    });

    let hyprland_version = hypr_out.and_then(|out| {
        let first = out.lines().next()?.trim();
        let mut parts = first.split_whitespace();
        match (parts.next(), parts.next()) {
            (Some("Hyprland"), Some(ver)) => Some(format!("Hyprland {ver}")),
            _ => Some(first.to_string()),
        }
    });

    let quickshell_version = qs_out.and_then(|out| out.lines().next().map(|l| l.trim().to_string()));

    let info = SystemInfo {
        available: true,
        hostname,
        os_name,
        os_age,
        kernel,
        vendor_model,
        cpu_model,
        cpu_cores,
        ram_total,
        ram_used,
        disk_root_total,
        disk_root_used,
        disk_root_percent,
        gpu,
        uptime,
        hyprland_version,
        quickshell_version,
    };

    match serde_json::to_string(&info) {
        Ok(json) => {
            println!("{json}");
            0
        }
        Err(e) => {
            eprintln!("Failed to serialize system info: {e}");
            1
        }
    }
}

#[derive(Serialize)]
struct FailedUnit {
    unit: String,
    scope: String, // "user" | "system"
    state: String,
    description: String,
}

#[derive(Serialize)]
struct SystemDiagnostics {
    available: bool,
    hyprland_errors: Vec<String>,
    failed_units: Vec<FailedUnit>,
    recent_logs: Vec<String>,
}

fn parse_failed_units(raw: &str, scope: &str) -> Vec<FailedUnit> {
    let mut out = Vec::new();
    for line in raw.lines() {
        let trimmed = line.trim_start_matches(['●', ' ']);
        if trimmed.is_empty() {
            continue;
        }
        let parts: Vec<&str> = trimmed.split_whitespace().collect();
        if parts.len() >= 4 {
            out.push(FailedUnit {
                unit: parts[0].to_string(),
                scope: scope.to_string(),
                state: format!("{}/{}", parts[2], parts[3]),
                description: if parts.len() > 4 {
                    parts[4..].join(" ")
                } else {
                    String::new()
                },
            });
        }
    }
    out
}

pub fn cmd_system_diagnostics() -> i32 {
    let h_hypr = thread::spawn(|| run_cmd("hyprctl", &["configerrors"]));
    let h_user_fail = thread::spawn(|| {
        run_cmd(
            "systemctl",
            &["--user", "--failed", "--no-pager", "--no-legend"],
        )
    });
    let h_sys_fail = thread::spawn(|| {
        run_cmd("systemctl", &["--failed", "--no-pager", "--no-legend"])
    });
    let h_logs = thread::spawn(|| {
        run_cmd(
            "journalctl",
            &["--user", "-n", "60", "--no-pager", "-o", "short"],
        )
    });

    let hyprland_errors: Vec<String> = h_hypr
        .join()
        .ok()
        .flatten()
        .map(|raw| {
            raw.lines()
                .map(|l| l.trim().to_string())
                .filter(|l| !l.is_empty())
                .collect()
        })
        .unwrap_or_default();

    let mut failed_units = Vec::new();
    if let Some(raw) = h_user_fail.join().ok().flatten() {
        failed_units.extend(parse_failed_units(&raw, "user"));
    }
    if let Some(raw) = h_sys_fail.join().ok().flatten() {
        failed_units.extend(parse_failed_units(&raw, "system"));
    }

    let recent_logs: Vec<String> = h_logs
        .join()
        .ok()
        .flatten()
        .map(|raw| {
            raw.lines()
                .map(|l| l.to_string())
                .filter(|l| !l.trim().is_empty())
                .collect()
        })
        .unwrap_or_default();

    let diag = SystemDiagnostics {
        available: true,
        hyprland_errors,
        failed_units,
        recent_logs,
    };
    match serde_json::to_string(&diag) {
        Ok(json) => {
            println!("{json}");
            0
        }
        Err(e) => {
            eprintln!("Failed to serialize system diagnostics: {e}");
            1
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn formats_bytes_dates_and_uptime() {
        assert_eq!(fmt_bytes(512), "512 B");
        assert_eq!(fmt_bytes(1536), "1.5 KiB");
        assert_eq!(fmt_bytes(2 * 1024 * 1024 * 1024), "2.0 GiB");
        assert_eq!(format_date_from_unix(0), "Jan 01, 1970");
        assert_eq!(format_uptime_secs(90061), "up 1 day, 1 hour, 1 minute");
        assert_eq!(format_uptime_secs(30), "up 0 minutes");
    }
}
