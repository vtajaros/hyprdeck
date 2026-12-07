use crate::util::{env_hyprdeck, home_dir, run_cmd_timeout, run_cmd_timeout_full};
use serde::Serialize;
use serde_json::json;
use std::collections::{BTreeMap, HashMap};
use std::env;
use std::fs;
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::thread;
use std::time::Duration;

fn read_text(path: &Path) -> Option<String> {
    fs::read_to_string(path).ok()
}

fn run_cmd(bin: &str, args: &[&str]) -> (bool, String, String) {
    run_cmd_timeout(bin, args, &[], Duration::from_secs(5))
}

fn parse_float(raw: Option<&str>) -> Option<f64> {
    let s = raw?.trim();
    let tok = s.split_whitespace().next()?.trim_end_matches('%');
    let v: f64 = tok.parse().ok()?;
    if v.is_finite() { Some(v) } else { None }
}

fn parse_kv_colon(text: &str) -> HashMap<String, String> {
    let mut out = HashMap::new();
    for line in text.lines() {
        if let Some((k, v)) = line.split_once(':') {
            let key = k.trim().to_lowercase();
            let val = v.trim().to_string();
            if !key.is_empty() && !out.contains_key(&key) {
                out.insert(key, val);
            }
        }
    }
    out
}

fn read_ac_online(sysfs_root: &Path) -> Option<bool> {
    let ps_dir = sysfs_root.join("class/power_supply");
    let mut entries: Vec<_> = fs::read_dir(&ps_dir).ok()?.filter_map(|e| e.ok()).collect();
    entries.sort_by_key(|e| e.file_name());
    for entry in entries {
        let p = entry.path();
        let ty = read_text(&p.join("type")).unwrap_or_default().trim().to_string();
        if ty == "Mains" || ty == "USB" {
            if let Some(online) = read_text(&p.join("online")) {
                match online.trim() {
                    "1" => return Some(true),
                    "0" => return Some(false),
                    _ => {}
                }
            }
        }
    }
    None
}

fn read_charge_end_threshold(sysfs_root: &Path) -> Option<i64> {
    let ps_dir = sysfs_root.join("class/power_supply");
    let mut entries: Vec<_> = fs::read_dir(&ps_dir).ok()?.filter_map(|e| e.ok()).collect();
    entries.sort_by_key(|e| e.file_name());
    for entry in entries {
        let p = entry.path();
        let ty = read_text(&p.join("type")).unwrap_or_default().trim().to_string();
        if ty == "Battery" {
            if let Some(val) = read_text(&p.join("charge_control_end_threshold")) {
                if let Ok(n) = val.trim().parse::<i64>() {
                    return Some(n);
                }
            }
        }
    }
    None
}

#[derive(Serialize)]
struct BatteryState {
    available: bool,
    name: Option<String>,
    state: Option<String>,
    percentage: Option<f64>,
    energy_wh: Option<f64>,
    energy_full_wh: Option<f64>,
    energy_full_design_wh: Option<f64>,
    health_percent: Option<f64>,
    energy_rate_w: Option<f64>,
    time_to_empty: Option<String>,
    time_to_full: Option<String>,
    charge_cycles: Option<i64>,
    charge_end_threshold: Option<i64>,
    ac_online: Option<bool>,
}

fn probe_battery_sysfs(sysfs_root: &Path, ac_online: Option<bool>) -> BatteryState {
    let empty = BatteryState {
        available: false,
        name: None,
        state: None,
        percentage: None,
        energy_wh: None,
        energy_full_wh: None,
        energy_full_design_wh: None,
        health_percent: None,
        energy_rate_w: None,
        time_to_empty: None,
        time_to_full: None,
        charge_cycles: None,
        charge_end_threshold: read_charge_end_threshold(sysfs_root),
        ac_online,
    };

    let ps_dir = sysfs_root.join("class/power_supply");
    let Ok(rd) = fs::read_dir(&ps_dir) else {
        return empty;
    };
    let mut entries: Vec<_> = rd.filter_map(|e| e.ok()).collect();
    entries.sort_by_key(|e| e.file_name());

    let mut bat_path: Option<PathBuf> = None;
    for entry in entries {
        let p = entry.path();
        let ty = read_text(&p.join("type")).unwrap_or_default().trim().to_string();
        if ty == "Battery" {
            bat_path = Some(p);
            break;
        }
    }
    let Some(bp) = bat_path else {
        return empty;
    };

    let bat_name = bp.file_name().and_then(|s| s.to_str()).unwrap_or("BAT0").to_string();
    let mut vals: HashMap<String, String> = HashMap::new();
    if let Some(uevent) = read_text(&bp.join("uevent")) {
        for line in uevent.lines() {
            if let Some((k, v)) = line.split_once('=') {
                vals.insert(k.trim().to_string(), v.trim().to_string());
            }
        }
    }
    let status = vals
        .get("POWER_SUPPLY_STATUS")
        .cloned()
        .or_else(|| read_text(&bp.join("status")).map(|s| s.trim().to_string()))
        .unwrap_or_else(|| "unknown".to_string())
        .to_lowercase();
    let state = match status.as_str() {
        "full" => "fully-charged".to_string(),
        other => other.to_string(),
    };
    let pct = parse_float(vals.get("POWER_SUPPLY_CAPACITY").map(|s| s.as_str()))
        .or_else(|| parse_float(read_text(&bp.join("capacity")).as_deref()));

    let energy_wh = parse_float(vals.get("POWER_SUPPLY_ENERGY_NOW").map(|s| s.as_str()))
        .map(|v| (v / 1e6 * 10000.0).round() / 10000.0);
    let energy_full_wh = parse_float(vals.get("POWER_SUPPLY_ENERGY_FULL").map(|s| s.as_str()))
        .map(|v| (v / 1e6 * 10000.0).round() / 10000.0);
    let energy_design_wh = parse_float(vals.get("POWER_SUPPLY_ENERGY_FULL_DESIGN").map(|s| s.as_str()))
        .map(|v| (v / 1e6 * 10000.0).round() / 10000.0);
    let energy_rate_w = parse_float(vals.get("POWER_SUPPLY_POWER_NOW").map(|s| s.as_str()))
        .map(|v| (v / 1e6 * 100.0).round() / 100.0);

    let health_percent = match (energy_full_wh, energy_design_wh) {
        (Some(f), Some(d)) if d > 0.0 => Some(((f / d) * 10000.0).round() / 100.0),
        _ => {
            let cf = parse_float(vals.get("POWER_SUPPLY_CHARGE_FULL").map(|s| s.as_str()));
            let cd = parse_float(vals.get("POWER_SUPPLY_CHARGE_FULL_DESIGN").map(|s| s.as_str()));
            match (cf, cd) {
                (Some(f), Some(d)) if d > 0.0 => Some(((f / d) * 10000.0).round() / 100.0),
                _ => None,
            }
        }
    };
    let charge_cycles = parse_float(vals.get("POWER_SUPPLY_CYCLE_COUNT").map(|s| s.as_str()))
        .filter(|&v| v > 0.0)
        .map(|v| v as i64);

    BatteryState {
        available: true,
        name: Some(bat_name),
        state: Some(state),
        percentage: pct,
        energy_wh,
        energy_full_wh,
        energy_full_design_wh: energy_design_wh,
        health_percent,
        energy_rate_w,
        time_to_empty: None,
        time_to_full: None,
        charge_cycles,
        charge_end_threshold: read_charge_end_threshold(sysfs_root),
        ac_online,
    }
}

fn probe_battery(sysfs_root: &Path) -> BatteryState {
    let ac_online = read_ac_online(sysfs_root);
    let (ok, out, _) = run_cmd("upower", &["-e"]);
    let mut candidates = Vec::new();
    if ok {
        for raw in out.lines() {
            let p = raw.trim();
            if p.is_empty() || p.ends_with("/DisplayDevice") {
                continue;
            }
            let base = p.rsplit('/').next().unwrap_or("");
            if p.contains("/battery_") || base.starts_with("battery_") {
                candidates.push(p.to_string());
            }
        }
    }
    let dev_path = candidates
        .iter()
        .find(|p| p.rsplit('/').next().unwrap_or("").starts_with("battery_BAT"))
        .or_else(|| candidates.first())
        .cloned()
        .unwrap_or_else(|| "/org/freedesktop/UPower/devices/battery_BAT1".to_string());

    let (ok2, out2, _) = run_cmd("upower", &["-i", &dev_path]);
    if !ok2 || out2.trim().is_empty() {
        return probe_battery_sysfs(sysfs_root, ac_online);
    }
    let kv = parse_kv_colon(&out2);
    if kv.get("present").map(|s| s.as_str()) != Some("yes") && !kv.contains_key("percentage") {
        return probe_battery_sysfs(sysfs_root, ac_online);
    }
    let cycles = kv
        .get("charge-cycles")
        .and_then(|s| s.parse::<i64>().ok())
        .filter(|&n| n > 0);
    let health_percent = parse_float(kv.get("capacity").map(|s| s.as_str()))
        .map(|v| (v * 100.0).round() / 100.0);
    let default_name = dev_path
        .rsplit('/')
        .next()
        .unwrap_or("BAT1")
        .strip_prefix("battery_")
        .unwrap_or("BAT1")
        .to_string();

    BatteryState {
        available: true,
        name: Some(kv.get("native-path").cloned().filter(|s| !s.is_empty()).unwrap_or(default_name)),
        state: Some(kv.get("state").cloned().filter(|s| !s.is_empty()).unwrap_or_else(|| "unknown".to_string())),
        percentage: parse_float(kv.get("percentage").map(|s| s.as_str())),
        energy_wh: parse_float(kv.get("energy").map(|s| s.as_str())),
        energy_full_wh: parse_float(kv.get("energy-full").map(|s| s.as_str())),
        energy_full_design_wh: parse_float(kv.get("energy-full-design").map(|s| s.as_str())),
        health_percent,
        energy_rate_w: parse_float(kv.get("energy-rate").map(|s| s.as_str())),
        time_to_empty: kv.get("time to empty").cloned().filter(|s| !s.is_empty()),
        time_to_full: kv.get("time to full").cloned().filter(|s| !s.is_empty()),
        charge_cycles: cycles,
        charge_end_threshold: read_charge_end_threshold(sysfs_root),
        ac_online,
    }
}

#[derive(Serialize)]
struct CpuState {
    available: bool,
    driver: Option<String>,
    governor: Option<String>,
    available_governors: Vec<String>,
    epp_current: Option<String>,
    epp_available: Vec<String>,
    turbo_enabled: Option<bool>,
    cpu_count: usize,
}

fn cpu_dirs_sorted(sysfs_root: &Path) -> Vec<(usize, PathBuf)> {
    let cpu_base = sysfs_root.join("devices/system/cpu");
    let mut cdirs: Vec<(usize, PathBuf)> = Vec::new();
    if let Ok(rd) = fs::read_dir(&cpu_base) {
        for entry in rd.filter_map(|e| e.ok()) {
            let name = entry.file_name().to_string_lossy().to_string();
            if let Some(rest) = name.strip_prefix("cpu") {
                if !rest.is_empty() && rest.chars().all(|c| c.is_ascii_digit()) && entry.path().is_dir() {
                    if let Ok(idx) = rest.parse::<usize>() {
                        cdirs.push((idx, entry.path()));
                    }
                }
            }
        }
    }
    cdirs.sort_by_key(|(idx, _)| *idx);
    cdirs
}

fn probe_cpu(sysfs_root: &Path) -> CpuState {
    let cpu_base = sysfs_root.join("devices/system/cpu");
    let cdirs = cpu_dirs_sorted(sysfs_root);
    if cdirs.is_empty() {
        return CpuState {
            available: false,
            driver: None,
            governor: None,
            available_governors: vec![],
            epp_current: None,
            epp_available: vec![],
            turbo_enabled: None,
            cpu_count: 0,
        };
    }

    let first_cpufreq = cdirs[0].1.join("cpufreq");
    let driver = read_text(&first_cpufreq.join("scaling_driver"))
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty());
    let governor = read_text(&first_cpufreq.join("scaling_governor"))
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty());
    let available_governors: Vec<String> = read_text(&first_cpufreq.join("scaling_available_governors"))
        .unwrap_or_default()
        .split_whitespace()
        .map(|s| s.to_string())
        .collect();
    let epp_current = read_text(&first_cpufreq.join("energy_performance_preference"))
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty());
    let epp_available: Vec<String> =
        read_text(&first_cpufreq.join("energy_performance_available_preferences"))
            .unwrap_or_default()
            .split_whitespace()
            .map(|s| s.to_string())
            .collect();
    let turbo_enabled = read_text(&cpu_base.join("intel_pstate/no_turbo")).and_then(|s| match s.trim() {
        "0" => Some(true),
        "1" => Some(false),
        _ => None,
    });
    let available = driver.is_some() || epp_current.is_some() || turbo_enabled.is_some();

    CpuState {
        available,
        driver,
        governor,
        available_governors,
        epp_current,
        epp_available,
        turbo_enabled,
        cpu_count: cdirs.len(),
    }
}

#[derive(Serialize)]
struct HypridleListener {
    index: usize,
    role: String,
    timeout: i64,
    on_timeout: String,
    on_resume: String,
}

#[derive(Serialize)]
struct HypridleState {
    available: bool,
    running: bool,
    config_path: String,
    listeners: Vec<HypridleListener>,
}

fn classify_role(on_timeout: &str) -> String {
    let cmd = on_timeout.to_lowercase();
    if cmd.contains("dpms off") {
        "dpms".to_string()
    } else if cmd.contains("lock-session") || cmd.contains("hyprlock") {
        "lock".to_string()
    } else if cmd.contains("brightnessctl") || cmd.contains("ddcutil") {
        "dim".to_string()
    } else if cmd.contains("suspend") || cmd.contains("hibernate") {
        "suspend".to_string()
    } else {
        "other".to_string()
    }
}

fn probe_hypridle(config_path: &Path) -> HypridleState {
    let (running, _, _) = run_cmd("pgrep", &["-x", "hypridle"]);
    let path_str = config_path.to_string_lossy().to_string();
    let Some(raw) = read_text(config_path) else {
        return HypridleState {
            available: false,
            running,
            config_path: path_str,
            listeners: vec![],
        };
    };

    let mut listeners = Vec::new();
    let mut in_listener = false;
    let mut depth: i32 = 0;
    let mut timeout: Option<i64> = None;
    let mut on_timeout = String::new();
    let mut on_resume = String::new();

    for line in raw.lines() {
        let stripped = line.split('#').next().unwrap_or("").trim();
        if !in_listener {
            if stripped.starts_with("listener") && stripped.ends_with('{') {
                let middle = stripped["listener".len()..stripped.len() - 1].trim();
                if middle.is_empty() {
                    in_listener = true;
                    depth = 1;
                    timeout = None;
                    on_timeout.clear();
                    on_resume.clear();
                }
            }
            continue;
        }
        depth += stripped.matches('{').count() as i32 - stripped.matches('}').count() as i32;
        if let Some((k, v)) = stripped.split_once('=') {
            let k = k.trim();
            let v = v.trim();
            match k {
                "timeout" => {
                    if let Ok(n) = v.parse::<i64>() {
                        timeout = Some(n);
                    }
                }
                "on-timeout" => on_timeout = v.to_string(),
                "on-resume" => on_resume = v.to_string(),
                _ => {}
            }
        }
        if depth <= 0 {
            in_listener = false;
            if let Some(t) = timeout {
                let role = classify_role(&on_timeout);
                listeners.push(HypridleListener {
                    index: listeners.len(),
                    role,
                    timeout: t,
                    on_timeout: on_timeout.clone(),
                    on_resume: on_resume.clone(),
                });
            }
        }
    }

    HypridleState {
        available: true,
        running,
        config_path: path_str,
        listeners,
    }
}

#[derive(Serialize)]
struct LidSleepState {
    available: bool,
    mem_sleep: Option<String>,
    mem_sleep_active: Option<String>,
    handle_lid_switch: String,
    handle_lid_switch_external_power: String,
    handle_lid_switch_docked: String,
}

fn probe_lid_sleep(sysfs_root: &Path) -> LidSleepState {
    let mem_sleep = read_text(&sysfs_root.join("power/mem_sleep"))
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty());
    let mem_sleep_active = mem_sleep.as_ref().and_then(|raw| {
        let start = raw.find('[')? + 1;
        let end = raw[start..].find(']')? + start;
        Some(raw[start..end].to_string())
    });

    let mut handle_lid_switch = "suspend".to_string();
    let mut handle_lid_switch_external_power = "suspend".to_string();
    let mut handle_lid_switch_docked = "ignore".to_string();

    let (ok, out, _) = run_cmd("systemd-analyze", &["cat-config", "systemd/logind.conf"]);
    if ok {
        for line in out.lines() {
            let s = line.trim();
            if s.is_empty() || s.starts_with('#') {
                continue;
            }
            if let Some((k, v)) = s.split_once('=') {
                let val = v.trim();
                if val.is_empty() {
                    continue;
                }
                match k.trim() {
                    "HandleLidSwitch" => handle_lid_switch = val.to_string(),
                    "HandleLidSwitchExternalPower" => handle_lid_switch_external_power = val.to_string(),
                    "HandleLidSwitchDocked" => handle_lid_switch_docked = val.to_string(),
                    _ => {}
                }
            }
        }
    }

    LidSleepState {
        available: mem_sleep.is_some() || ok,
        mem_sleep,
        mem_sleep_active,
        handle_lid_switch,
        handle_lid_switch_external_power,
        handle_lid_switch_docked,
    }
}

#[derive(Serialize)]
struct PowerCapabilities {
    has_battery: bool,
    can_write_epp: bool,
    can_write_turbo: bool,
    hypridle_present: bool,
}

#[derive(Serialize)]
struct PowerState {
    available: bool,
    battery: BatteryState,
    cpu: CpuState,
    hypridle: HypridleState,
    lid_sleep: LidSleepState,
    capabilities: PowerCapabilities,
    error: Option<String>,
}

pub fn cmd_power_state() -> i32 {
    let sysfs_root = PathBuf::from(
        env::var("HYPRDECK_POWER_SYSFS_ROOT").unwrap_or_else(|_| "/sys".to_string()),
    );
    let home = env::var("HOME").unwrap_or_else(|_| "/root".to_string());
    let hypridle_path = PathBuf::from(
        env::var("HYPRDECK_HYPRIDLE_PATH")
            .unwrap_or_else(|_| format!("{home}/.config/hypr/hypridle.conf")),
    );

    let (battery, cpu, hypridle, lid_sleep) = thread::scope(|s| {
        let t_bat = s.spawn(|| probe_battery(&sysfs_root));
        let t_cpu = s.spawn(|| probe_cpu(&sysfs_root));
        let t_idle = s.spawn(|| probe_hypridle(&hypridle_path));
        let t_lid = s.spawn(|| probe_lid_sleep(&sysfs_root));
        (
            t_bat.join().unwrap(),
            t_cpu.join().unwrap(),
            t_idle.join().unwrap(),
            t_lid.join().unwrap(),
        )
    });

    let capabilities = PowerCapabilities {
        has_battery: battery.available,
        can_write_epp: cpu.available && !cpu.epp_available.is_empty(),
        can_write_turbo: cpu.available && cpu.turbo_enabled.is_some(),
        hypridle_present: hypridle.available,
    };
    let any_avail = battery.available || cpu.available || hypridle.available || lid_sleep.available;
    let state = PowerState {
        available: any_avail,
        battery,
        cpu,
        hypridle,
        lid_sleep,
        capabilities,
        error: if any_avail {
            None
        } else {
            Some("No power backends available.".to_string())
        },
    };
    match serde_json::to_string(&state) {
        Ok(j) => {
            println!("{j}");
            0
        }
        Err(e) => {
            eprintln!("Failed to serialize power state: {e}");
            1
        }
    }
}

#[derive(Serialize)]
struct BrightnessSetResult {
    ok: bool,
    percent: i64,
    requested_percent: i64,
    clamped: bool,
    device: String,
    error: Option<String>,
}

pub fn cmd_display_brightness_set(args: &[String]) -> i32 {
    let mut percent_str: Option<String> = None;
    let mut device: Option<String> = None;
    let mut use_ddc = false;

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--set" if i + 1 < args.len() => {
                percent_str = Some(args[i + 1].clone());
                i += 2;
            }
            "--device" if i + 1 < args.len() => {
                device = Some(args[i + 1].clone());
                i += 2;
            }
            "--ddc" => {
                use_ddc = true;
                i += 1;
            }
            "--json" => {
                i += 1;
            }
            _ => {
                i += 1;
            }
        }
    }

    let emit = |res: BrightnessSetResult| -> i32 {
        if let Ok(j) = serde_json::to_string(&res) {
            println!("{j}");
        }
        if res.ok { 0 } else { 1 }
    };

    let Some(p_str) = percent_str else {
        return emit(BrightnessSetResult {
            ok: false,
            percent: 0,
            requested_percent: 0,
            clamped: false,
            device: String::new(),
            error: Some("Missing --set <percent>".to_string()),
        });
    };

    let Ok(raw_f) = p_str.parse::<f64>() else {
        return emit(BrightnessSetResult {
            ok: false,
            percent: 0,
            requested_percent: 0,
            clamped: false,
            device: String::new(),
            error: Some(format!("Invalid brightness percent: {p_str}")),
        });
    };
    if !raw_f.is_finite() {
        return emit(BrightnessSetResult {
            ok: false,
            percent: 0,
            requested_percent: 0,
            clamped: false,
            device: String::new(),
            error: Some(format!("Non-finite brightness percent: {p_str}")),
        });
    }

    let requested = raw_f.round() as i64;
    let clamped = requested.clamp(5, 100);
    let was_clamped = clamped != requested;

    if let Some(ref dev) = device {
        if dev.starts_with('-') || dev.contains('\0') || dev.contains('\n') || dev.contains('\r') {
            return emit(BrightnessSetResult {
                ok: false,
                percent: clamped,
                requested_percent: requested,
                clamped: was_clamped,
                device: dev.clone(),
                error: Some(format!("Invalid brightnessctl device name: {dev}")),
            });
        }
    }

    let (ok, stdout, stderr) = if use_ddc {
        run_cmd("ddcutil", &["setvcp", "10", &clamped.to_string()])
    } else {
        let mut argv: Vec<String> = Vec::new();
        if let Some(ref dev) = device {
            if !dev.is_empty() {
                argv.push("-d".to_string());
                argv.push(dev.clone());
            }
        }
        argv.push("set".to_string());
        argv.push(format!("{clamped}%"));
        let refs: Vec<&str> = argv.iter().map(|s| s.as_str()).collect();
        run_cmd("brightnessctl", &refs)
    };

    if !ok {
        let detail = if !stderr.trim().is_empty() {
            stderr.trim().to_string()
        } else {
            stdout.trim().to_string()
        };
        return emit(BrightnessSetResult {
            ok: false,
            percent: clamped,
            requested_percent: requested,
            clamped: was_clamped,
            device: device.unwrap_or_default(),
            error: Some(format!("Failed to set brightness: {detail}")),
        });
    }

    emit(BrightnessSetResult {
        ok: true,
        percent: clamped,
        requested_percent: requested,
        clamped: was_clamped,
        device: device.unwrap_or_default(),
        error: None,
    })
}

fn read_per_cpu_epp(sysfs_root: &Path) -> BTreeMap<String, String> {
    let mut out = BTreeMap::new();
    for (_, dir) in cpu_dirs_sorted(sysfs_root) {
        if let Some(val) = read_text(&dir.join("cpufreq/energy_performance_preference")) {
            let cpu_name = dir.file_name().and_then(|s| s.to_str()).unwrap_or("").to_string();
            out.insert(cpu_name, val.trim().to_string());
        }
    }
    out
}

fn read_turbo_enabled(sysfs_root: &Path) -> Option<bool> {
    read_text(&sysfs_root.join("devices/system/cpu/intel_pstate/no_turbo")).and_then(|s| match s.trim() {
        "0" => Some(true),
        "1" => Some(false),
        _ => None,
    })
}

fn resolve_power_helper_path(repo_root_override: Option<&Path>) -> PathBuf {
    let sys_helper = Path::new("/usr/lib/hyprdeck/hks-power-helper");
    if let Ok(meta) = fs::metadata(sys_helper) {
        if meta.is_file() && meta.uid() == 0 && (meta.mode() & 0o022) == 0 {
            return sys_helper.to_path_buf();
        }
    }
    let root = repo_root_override
        .map(PathBuf::from)
        .or_else(|| env_hyprdeck("ROOT").map(PathBuf::from))
        .unwrap_or_else(|| home_dir().join("Shared/Projects/hyprdeck"));
    root.join("scripts/hks-power-helper")
}

fn sysfs_and_root_from_args(args: &[String]) -> (PathBuf, Option<PathBuf>) {
    let sysfs_root = PathBuf::from(
        env::var("HYPRDECK_POWER_SYSFS_ROOT").unwrap_or_else(|_| "/sys".to_string()),
    );
    let mut root_override: Option<PathBuf> = None;
    let mut i = 0;
    while i < args.len() {
        if args[i] == "--root" && i + 1 < args.len() {
            root_override = Some(PathBuf::from(&args[i + 1]));
            i += 2;
        } else {
            i += 1;
        }
    }
    (sysfs_root, root_override)
}

fn emit_power_json(v: serde_json::Value, ok: bool) -> i32 {
    println!("{v}");
    if ok { 0 } else { 1 }
}

fn op_epp(args: &[String]) -> i32 {
    let Some(raw_val) = args.first().filter(|s| !s.starts_with("--")) else {
        return emit_power_json(json!({"ok": false, "before": null, "after": null, "error": "EPP preference must be a non-empty string."}), false);
    };
    let clean = raw_val.trim();
    if clean.is_empty() {
        return emit_power_json(json!({"ok": false, "before": null, "after": null, "error": "EPP preference must be a non-empty string."}), false);
    }
    let (sysfs_root, root_override) = sysfs_and_root_from_args(&args[1..]);
    let cpu_before = probe_cpu(&sysfs_root);
    if !cpu_before.available {
        return emit_power_json(json!({"ok": false, "before": null, "after": null, "error": "CPU cpufreq / EPP is unavailable on this system."}), false);
    }
    if !cpu_before.epp_available.iter().any(|v| v == clean) {
        return emit_power_json(json!({"ok": false, "before": cpu_before, "after": null, "error": format!("EPP preference '{clean}' not in available list.")}), false);
    }

    let before_per_cpu = read_per_cpu_epp(&sysfs_root);
    let helper = resolve_power_helper_path(root_override.as_deref());
    let helper_s = helper.to_string_lossy().to_string();
    let (rc, _, err, timed_out) = run_cmd_timeout_full(
        "pkexec",
        &[&helper_s, "epp", clean],
        &[],
        Duration::from_secs(15),
    );
    if rc == 126 || rc == 127 {
        return emit_power_json(json!({"ok": false, "before": cpu_before, "after": null, "cancelled": true, "error": "Authorization cancelled (pkexec dismissed or unauthorized)."}), false);
    }
    if rc != 0 || timed_out {
        let msg = if timed_out {
            "pkexec helper timed out".to_string()
        } else if !err.trim().is_empty() {
            err.trim().to_string()
        } else {
            format!("pkexec helper failed (rc={rc})")
        };
        return emit_power_json(json!({"ok": false, "before": cpu_before, "after": null, "cancelled": false, "error": msg}), false);
    }

    let after_per_cpu = read_per_cpu_epp(&sysfs_root);
    let cpu_after = probe_cpu(&sysfs_root);
    if after_per_cpu.is_empty() || after_per_cpu.values().any(|v| v != clean) {
        return emit_power_json(json!({
            "ok": false,
            "before": {"cpu": cpu_before, "per_cpu": before_per_cpu},
            "after": {"cpu": cpu_after, "per_cpu": after_per_cpu},
            "error": format!("EPP readback mismatch across CPUs: expected all '{clean}'.")
        }), false);
    }

    emit_power_json(json!({
        "ok": true,
        "before": cpu_before,
        "after": cpu_after,
        "message": format!("EPP set to {clean} (session-only; resets on reboot)."),
        "error": null
    }), true)
}

fn op_turbo(args: &[String]) -> i32 {
    let Some(raw_mode) = args.first().filter(|s| !s.starts_with("--")) else {
        return emit_power_json(json!({"ok": false, "before": null, "after": null, "error": "turbo mode must be on or off."}), false);
    };
    let enabled = match raw_mode.trim().to_lowercase().as_str() {
        "on" | "1" | "true" => true,
        "off" | "0" | "false" => false,
        other => return emit_power_json(json!({"ok": false, "before": null, "after": null, "error": format!("Invalid turbo mode: {other}")}), false),
    };
    let (sysfs_root, root_override) = sysfs_and_root_from_args(&args[1..]);
    let cpu_before = probe_cpu(&sysfs_root);
    if !cpu_before.available || cpu_before.turbo_enabled.is_none() {
        return emit_power_json(json!({"ok": false, "before": null, "after": null, "error": "intel_pstate/no_turbo is unavailable on this system."}), false);
    }

    let mode_str = if enabled { "on" } else { "off" };
    let helper = resolve_power_helper_path(root_override.as_deref());
    let helper_s = helper.to_string_lossy().to_string();
    let (rc, _, err, timed_out) = run_cmd_timeout_full(
        "pkexec",
        &[&helper_s, "turbo", mode_str],
        &[],
        Duration::from_secs(15),
    );
    if rc == 126 || rc == 127 {
        return emit_power_json(json!({"ok": false, "before": cpu_before, "after": null, "cancelled": true, "error": "Authorization cancelled (pkexec dismissed or unauthorized)."}), false);
    }
    if rc != 0 || timed_out {
        let msg = if timed_out {
            "pkexec helper timed out".to_string()
        } else if !err.trim().is_empty() {
            err.trim().to_string()
        } else {
            format!("pkexec helper failed (rc={rc})")
        };
        return emit_power_json(json!({"ok": false, "before": cpu_before, "after": null, "cancelled": false, "error": msg}), false);
    }

    let actual = read_turbo_enabled(&sysfs_root);
    let cpu_after = probe_cpu(&sysfs_root);
    if actual != Some(enabled) {
        return emit_power_json(json!({
            "ok": false,
            "before": cpu_before,
            "after": cpu_after,
            "error": format!("Turbo readback mismatch: expected {enabled}, got {actual:?}.")
        }), false);
    }
    emit_power_json(json!({
        "ok": true,
        "before": cpu_before,
        "after": cpu_after,
        "message": format!("Turbo boost {} (session-only; resets on reboot).", if enabled { "enabled" } else { "disabled" }),
        "error": null
    }), true)
}

fn op_lid(args: &[String]) -> i32 {
    let Some(raw_mode) = args.first().filter(|s| !s.starts_with("--")) else {
        return emit_power_json(json!({"ok": false, "before": null, "after": null, "error": "Lid action must be one of suspend, lock, ignore."}), false);
    };
    let clean = raw_mode.trim();
    if !matches!(clean, "suspend" | "lock" | "ignore") {
        return emit_power_json(json!({"ok": false, "before": null, "after": null, "error": format!("Lid action must be one of suspend, lock, ignore; got '{clean}'.")}), false);
    }
    let (sysfs_root, root_override) = sysfs_and_root_from_args(&args[1..]);
    let before = probe_lid_sleep(&sysfs_root);
    let helper = resolve_power_helper_path(root_override.as_deref());
    let helper_s = helper.to_string_lossy().to_string();
    let (rc, _, err, timed_out) = run_cmd_timeout_full(
        "pkexec",
        &[&helper_s, "lid", clean],
        &[],
        Duration::from_secs(15),
    );
    if rc == 126 || rc == 127 {
        return emit_power_json(json!({"ok": false, "before": before, "after": null, "cancelled": true, "error": "Authorization cancelled (pkexec dismissed or unauthorized)."}), false);
    }
    if rc != 0 || timed_out {
        let msg = if timed_out {
            "pkexec helper timed out".to_string()
        } else if !err.trim().is_empty() {
            err.trim().to_string()
        } else {
            format!("pkexec helper failed (rc={rc})")
        };
        return emit_power_json(json!({"ok": false, "before": before, "after": null, "cancelled": false, "error": msg}), false);
    }

    let after = probe_lid_sleep(&sysfs_root);
    if after.available
        && (after.handle_lid_switch != clean || after.handle_lid_switch_external_power != clean)
    {
        return emit_power_json(json!({
            "ok": false,
            "before": before,
            "after": after,
            "error": format!("Lid action readback mismatch: expected '{clean}'.")
        }), false);
    }

    let label = match clean {
        "suspend" => "Sleep",
        "lock" => "Lock",
        _ => "Do Nothing",
    };
    emit_power_json(json!({
        "ok": true,
        "before": before,
        "after": after,
        "message": format!("Lid close action set to {label}."),
        "error": null
    }), true)
}

pub fn cmd_power(args: &[String]) -> i32 {
    let sub = args.first().map(|s| s.as_str()).unwrap_or("state");
    match sub {
        "state" => cmd_power_state(),
        "epp" => op_epp(&args[1..]),
        "turbo" => op_turbo(&args[1..]),
        "lid" => op_lid(&args[1..]),
        _ => {
            eprintln!("Usage: hyprdeck-qs-helper power <state|epp|turbo|lid> ...");
            2
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_floats_kv_and_hypridle_listeners() {
        assert_eq!(parse_float(Some(" 78% ")), Some(78.0));
        assert_eq!(parse_float(Some("12.5 W")), Some(12.5));
        assert_eq!(parse_float(Some("nan")), None);

        let kv = parse_kv_colon("present: yes\npercentage: 82%\ncapacity: 91.5%\n");
        assert_eq!(kv.get("present").map(|s| s.as_str()), Some("yes"));
        assert_eq!(kv.get("percentage").map(|s| s.as_str()), Some("82%"));

        let dir = std::env::temp_dir().join(format!("qs_helper_power_{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let conf = dir.join("hypridle.conf");
        fs::write(
            &conf,
            "listener {\n  timeout = 180\n  on-timeout = brightnessctl -s set 10\n}\nlistener {\n  timeout = 300\n  on-timeout = loginctl lock-session\n}\nlistener {\n  timeout = 600\n  on-timeout = hyprctl dispatch dpms off\n}\n",
        )
        .unwrap();
        let st = probe_hypridle(&conf);
        assert!(st.available);
        assert_eq!(st.listeners.len(), 3);
        assert_eq!(st.listeners[0].role, "dim");
        assert_eq!(st.listeners[1].role, "lock");
        assert_eq!(st.listeners[2].role, "dpms");
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn probes_temp_sysfs_cpu_and_battery() {
        let dir = std::env::temp_dir().join(format!("qs_helper_sysfs_{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        let cpu0 = dir.join("devices/system/cpu/cpu0/cpufreq");
        let cpu10 = dir.join("devices/system/cpu/cpu10/cpufreq");
        fs::create_dir_all(&cpu0).unwrap();
        fs::create_dir_all(&cpu10).unwrap();
        fs::write(cpu0.join("scaling_driver"), "intel_pstate\n").unwrap();
        fs::write(cpu0.join("scaling_governor"), "powersave\n").unwrap();
        fs::write(cpu0.join("scaling_available_governors"), "performance powersave\n").unwrap();
        fs::write(cpu0.join("energy_performance_preference"), "balance_performance\n").unwrap();
        fs::write(cpu0.join("energy_performance_available_preferences"), "performance balance_performance power\n").unwrap();
        fs::write(cpu10.join("energy_performance_preference"), "balance_performance\n").unwrap();

        let pstate = dir.join("devices/system/cpu/intel_pstate");
        fs::create_dir_all(&pstate).unwrap();
        fs::write(pstate.join("no_turbo"), "0\n").unwrap();

        let bat = dir.join("class/power_supply/BAT0");
        fs::create_dir_all(&bat).unwrap();
        fs::write(bat.join("type"), "Battery\n").unwrap();
        fs::write(
            bat.join("uevent"),
            "POWER_SUPPLY_STATUS=Discharging\nPOWER_SUPPLY_CAPACITY=64\nPOWER_SUPPLY_ENERGY_FULL=45000000\nPOWER_SUPPLY_ENERGY_FULL_DESIGN=50000000\n",
        )
        .unwrap();
        let ac = dir.join("class/power_supply/AC");
        fs::create_dir_all(&ac).unwrap();
        fs::write(ac.join("type"), "Mains\n").unwrap();
        fs::write(ac.join("online"), "0\n").unwrap();

        let cpu = probe_cpu(&dir);
        assert!(cpu.available);
        assert_eq!(cpu.cpu_count, 2);
        assert_eq!(cpu.driver.as_deref(), Some("intel_pstate"));
        assert_eq!(cpu.turbo_enabled, Some(true));
        assert_eq!(read_per_cpu_epp(&dir).len(), 2);

        let ac_on = read_ac_online(&dir);
        assert_eq!(ac_on, Some(false));
        let bat_st = probe_battery_sysfs(&dir, ac_on);
        assert!(bat_st.available);
        assert_eq!(bat_st.percentage, Some(64.0));
        assert_eq!(bat_st.health_percent, Some(90.0));

        let _ = fs::remove_dir_all(&dir);
    }
}
