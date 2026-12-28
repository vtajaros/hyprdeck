mod config;
mod open_meteo;
mod wmo;

use crate::config::{
    atomic_write_json, cache_path, file_mtime, load_config_from, settings_path, WeatherConfig,
};
use crate::open_meteo::{
    build_client, fetch_weather, make_stale_fallback, WeatherCache, CURRENT_SCHEMA_VERSION,
};
use chrono::Utc;
use std::fs;
use std::path::Path;
use std::process::ExitCode;
use std::time::Duration;
use tokio::signal::unix::{signal, SignalKind};

fn read_cached_file(path: &Path) -> Option<WeatherCache> {
    let raw = fs::read_to_string(path).ok()?;
    serde_json::from_str::<WeatherCache>(&raw).ok()
}

fn config_matches_cache(cfg: &WeatherConfig, cache: &WeatherCache) -> bool {
    cache.schema_version == CURRENT_SCHEMA_VERSION
        && (cfg.latitude - cache.latitude).abs() < 1e-5
        && (cfg.longitude - cache.longitude).abs() < 1e-5
        && cfg.timezone == cache.timezone
        && cfg.location == cache.location
}

async fn perform_poll(
    client: &reqwest::Client,
    cfg: &WeatherConfig,
    out_path: &Path,
    mem_cache: &mut Option<WeatherCache>,
) -> bool {
    match fetch_weather(client, cfg).await {
        Ok(fresh) => {
            if let Err(err) = atomic_write_json(out_path, &fresh) {
                eprintln!("[hyprdeck-weather] Failed to write cache: {err}");
            }
            *mem_cache = Some(fresh);
            true
        }
        Err(err) => {
            eprintln!("[hyprdeck-weather] Poll failed: {err}");
            let prev = mem_cache.take().or_else(|| read_cached_file(out_path));
            if let Some(stale) = make_stale_fallback(prev, err) {
                if let Err(write_err) = atomic_write_json(out_path, &stale) {
                    eprintln!("[hyprdeck-weather] Failed to update stale cache: {write_err}");
                }
                *mem_cache = Some(stale);
            }
            false
        }
    }
}

#[tokio::main]
async fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let once_mode = args.iter().any(|a| a == "--once");
    let print_stdout = args.iter().any(|a| a == "--print");

    let cfg_path = settings_path();
    let out_path = cache_path();

    let client = match build_client() {
        Ok(c) => c,
        Err(err) => {
            eprintln!("[hyprdeck-weather] HTTP client init failed: {err}");
            return ExitCode::FAILURE;
        }
    };

    let mut cfg = load_config_from(&cfg_path);
    let mut cfg_mtime = file_mtime(&cfg_path);
    let mut mem_cache = read_cached_file(&out_path);

    if once_mode {
        let ok = perform_poll(&client, &cfg, &out_path, &mut mem_cache).await;
        if print_stdout {
            if let Some(ref c) = mem_cache {
                if let Ok(pretty) = serde_json::to_string_pretty(c) {
                    println!("{pretty}");
                }
            }
        }
        return if ok || mem_cache.is_some() {
            ExitCode::SUCCESS
        } else {
            ExitCode::FAILURE
        };
    }

    // Daemon mode: decide initial wait from existing cache freshness & config match
    let mut initial_delay = Duration::ZERO;
    let mut last_poll_at: Option<tokio::time::Instant> = None;
    if let Some(ref c) = mem_cache {
        if !c.stale && config_matches_cache(&cfg, c) {
            let age_ms = Utc::now().timestamp_millis() - c.fetched_at_ms;
            let poll_ms = (cfg.poll_minutes * 60 * 1000) as i64;
            if age_ms >= 0 {
                last_poll_at = Some(
                    tokio::time::Instant::now()
                        .checked_sub(Duration::from_millis(age_ms as u64))
                        .unwrap_or_else(tokio::time::Instant::now),
                );
                if age_ms < poll_ms {
                    initial_delay = Duration::from_millis((poll_ms - age_ms) as u64);
                }
            }
        }
    }

    let mut sigterm = match signal(SignalKind::terminate()) {
        Ok(s) => s,
        Err(e) => {
            eprintln!("[hyprdeck-weather] Failed to register SIGTERM handler: {e}");
            return ExitCode::FAILURE;
        }
    };
    let mut sigint = match signal(SignalKind::interrupt()) {
        Ok(s) => s,
        Err(e) => {
            eprintln!("[hyprdeck-weather] Failed to register SIGINT handler: {e}");
            return ExitCode::FAILURE;
        }
    };
    let mut sigusr1 = match signal(SignalKind::user_defined1()) {
        Ok(s) => s,
        Err(e) => {
            eprintln!("[hyprdeck-weather] Failed to register SIGUSR1 handler: {e}");
            return ExitCode::FAILURE;
        }
    };

    let mut next_poll_at = tokio::time::Instant::now() + initial_delay;
    let mut cfg_tick = tokio::time::interval(Duration::from_secs(3));
    cfg_tick.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);

    loop {
        let poll_sleep = tokio::time::sleep_until(next_poll_at);
        tokio::pin!(poll_sleep);

        tokio::select! {
            _ = &mut poll_sleep => {
                cfg = load_config_from(&cfg_path);
                cfg_mtime = file_mtime(&cfg_path);
                let ok = perform_poll(&client, &cfg, &out_path, &mut mem_cache).await;
                last_poll_at = Some(tokio::time::Instant::now());
                let wait = if ok {
                    Duration::from_secs(cfg.poll_minutes * 60)
                } else {
                    Duration::from_secs(120)
                };
                next_poll_at = tokio::time::Instant::now() + wait;
            }
            _ = cfg_tick.tick() => {
                let new_mtime = file_mtime(&cfg_path);
                if new_mtime != cfg_mtime {
                    cfg_mtime = new_mtime;
                    let next_cfg = load_config_from(&cfg_path);
                    if next_cfg != cfg {
                        let need_fetch = next_cfg.latitude != cfg.latitude
                            || next_cfg.longitude != cfg.longitude
                            || next_cfg.timezone != cfg.timezone
                            || next_cfg.location != cfg.location;
                        cfg = next_cfg;
                        if need_fetch {
                            next_poll_at = tokio::time::Instant::now();
                        } else {
                            let base = last_poll_at.unwrap_or_else(tokio::time::Instant::now);
                            let target = base + Duration::from_secs(cfg.poll_minutes * 60);
                            next_poll_at = target.max(tokio::time::Instant::now());
                        }
                    }
                }
            }
            _ = sigusr1.recv() => {
                cfg = load_config_from(&cfg_path);
                cfg_mtime = file_mtime(&cfg_path);
                let ok = perform_poll(&client, &cfg, &out_path, &mut mem_cache).await;
                last_poll_at = Some(tokio::time::Instant::now());
                let wait = if ok {
                    Duration::from_secs(cfg.poll_minutes * 60)
                } else {
                    Duration::from_secs(120)
                };
                next_poll_at = tokio::time::Instant::now() + wait;
            }
            _ = sigterm.recv() => {
                break;
            }
            _ = sigint.recv() => {
                break;
            }
        }
    }

    ExitCode::SUCCESS
}
