use crate::config::WeatherConfig;
use crate::wmo::map_wmo;
use chrono::{DateTime, FixedOffset, NaiveDate, NaiveDateTime, Timelike, Utc};
use serde::{Deserialize, Serialize};
use std::time::Duration;

const OPEN_METEO_ENDPOINT: &str = "https://api.open-meteo.com/v1/forecast";
const MAX_HOURLY_SLOTS: usize = 36;
const DEFAULT_UTC_OFFSET_SECS: i32 = 8 * 3600; // Asia/Manila (+08:00)

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct WeatherCache {
    pub schema_version: u32,
    pub location: String,
    pub latitude: f64,
    pub longitude: f64,
    pub timezone: String,
    pub utc_offset_seconds: i32,
    pub fetched_at_ms: i64,
    pub stale: bool,
    pub error: String,
    pub current: CurrentWeather,
    pub hourly: Vec<HourlyForecast>,
    pub daily: Vec<DailyForecast>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct CurrentWeather {
    pub temperature: f64,
    pub apparent_temperature: f64,
    pub humidity: i32,
    pub precipitation: f64,
    pub is_day: bool,
    pub weather_code: i32,
    pub condition: String,
    pub icon: String,
    pub time: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct HourlyForecast {
    pub time: String,
    pub iso_time: String,
    pub date: String,
    pub day_short: String,
    pub epoch_ms: i64,
    pub is_new_day: bool,
    pub temperature: f64,
    pub precip_prob: i32,
    pub weather_code: i32,
    pub is_day: bool,
    pub condition: String,
    pub icon: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct DailyForecast {
    pub date: String,
    pub day_label: String,
    pub temp_min: f64,
    pub temp_max: f64,
    pub precip_prob_max: i32,
    pub weather_code: i32,
    pub condition: String,
    pub icon: String,
}

#[derive(Debug, Deserialize)]
struct ApiResponse {
    #[serde(default)]
    utc_offset_seconds: Option<i32>,
    #[serde(default)]
    timezone: Option<String>,
    current: ApiCurrent,
    hourly: ApiHourly,
    daily: ApiDaily,
}

#[derive(Debug, Deserialize)]
struct ApiCurrent {
    #[serde(default)]
    time: String,
    #[serde(default)]
    temperature_2m: f64,
    #[serde(default)]
    relative_humidity_2m: f64,
    #[serde(default)]
    apparent_temperature: f64,
    #[serde(default = "default_is_day")]
    is_day: i32,
    #[serde(default)]
    precipitation: f64,
    #[serde(default)]
    weather_code: i32,
}

fn default_is_day() -> i32 {
    1
}

#[derive(Debug, Deserialize)]
struct ApiHourly {
    #[serde(default)]
    time: Vec<String>,
    #[serde(default)]
    temperature_2m: Vec<Option<f64>>,
    #[serde(default)]
    precipitation_probability: Vec<Option<f64>>,
    #[serde(default)]
    weather_code: Vec<Option<i32>>,
    #[serde(default)]
    is_day: Vec<Option<i32>>,
}

#[derive(Debug, Deserialize)]
struct ApiDaily {
    #[serde(default)]
    time: Vec<String>,
    #[serde(default)]
    weather_code: Vec<Option<i32>>,
    #[serde(default)]
    temperature_2m_max: Vec<Option<f64>>,
    #[serde(default)]
    temperature_2m_min: Vec<Option<f64>>,
    #[serde(default)]
    precipitation_probability_max: Vec<Option<f64>>,
}

pub fn build_client() -> Result<reqwest::Client, reqwest::Error> {
    reqwest::Client::builder()
        .timeout(Duration::from_secs(15))
        .user_agent("hyprdeck-weather/0.1")
        .build()
}

pub async fn fetch_weather(
    client: &reqwest::Client,
    cfg: &WeatherConfig,
) -> Result<WeatherCache, String> {
    let lat = format!("{:.6}", cfg.latitude);
    let lon = format!("{:.6}", cfg.longitude);
    let resp = client
        .get(OPEN_METEO_ENDPOINT)
        .query(&[
            ("latitude", lat.as_str()),
            ("longitude", lon.as_str()),
            ("timezone", cfg.timezone.as_str()),
            (
                "current",
                "temperature_2m,relative_humidity_2m,apparent_temperature,is_day,precipitation,weather_code",
            ),
            (
                "hourly",
                "temperature_2m,precipitation_probability,weather_code,is_day",
            ),
            (
                "daily",
                "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max",
            ),
            ("forecast_days", "7"),
        ])
        .send()
        .await
        .map_err(|e| format!("Network request failed: {e}"))?;

    if !resp.status().is_success() {
        return Err(format!("Open-Meteo HTTP {}", resp.status().as_u16()));
    }

    let raw = resp
        .text()
        .await
        .map_err(|e| format!("Failed to read response body: {e}"))?;

    parse_api_response(&raw, cfg, Utc::now())
}

pub fn parse_api_response(
    raw_json: &str,
    cfg: &WeatherConfig,
    now_utc: DateTime<Utc>,
) -> Result<WeatherCache, String> {
    let api: ApiResponse =
        serde_json::from_str(raw_json).map_err(|e| format!("Invalid Open-Meteo JSON: {e}"))?;

    let offset_secs = api.utc_offset_seconds.unwrap_or(DEFAULT_UTC_OFFSET_SECS);
    let tz_offset = FixedOffset::east_opt(offset_secs)
        .or_else(|| FixedOffset::east_opt(DEFAULT_UTC_OFFSET_SECS))
        .ok_or_else(|| "Invalid UTC offset".to_string())?;

    let now_local = now_utc.with_timezone(&tz_offset);
    let now_hour_local = now_local
        .with_minute(0)
        .and_then(|d| d.with_second(0))
        .and_then(|d| d.with_nanosecond(0))
        .unwrap_or(now_local);

    let cur_is_day = api.current.is_day != 0;
    let (cur_cond, cur_icon) = map_wmo(api.current.weather_code, cur_is_day);

    let current = CurrentWeather {
        temperature: api.current.temperature_2m,
        apparent_temperature: api.current.apparent_temperature,
        humidity: api.current.relative_humidity_2m.round() as i32,
        precipitation: api.current.precipitation,
        is_day: cur_is_day,
        weather_code: api.current.weather_code,
        condition: cur_cond.to_string(),
        icon: cur_icon.to_string(),
        time: api.current.time,
    };

    let mut hourly = Vec::with_capacity(MAX_HOURLY_SLOTS);
    let mut prev_date: Option<String> = None;

    for (i, iso_str) in api.hourly.time.iter().enumerate() {
        let Ok(naive) = NaiveDateTime::parse_from_str(iso_str, "%Y-%m-%dT%H:%M") else {
            continue;
        };
        let Some(dt_local) = naive.and_local_timezone(tz_offset).single() else {
            continue;
        };

        if dt_local < now_hour_local {
            continue;
        }

        let temp = api
            .hourly
            .temperature_2m
            .get(i)
            .and_then(|v| *v)
            .unwrap_or(current.temperature);
        let precip_prob = api
            .hourly
            .precipitation_probability
            .get(i)
            .and_then(|v| *v)
            .unwrap_or(0.0)
            .round() as i32;
        let wcode = api
            .hourly
            .weather_code
            .get(i)
            .and_then(|v| *v)
            .unwrap_or(0);
        let h_is_day = api
            .hourly
            .is_day
            .get(i)
            .and_then(|v| *v)
            .map(|v| v != 0)
            .unwrap_or_else(|| {
                let h = dt_local.hour();
                (6..18).contains(&h)
            });

        let (cond, icon) = map_wmo(wcode, h_is_day);
        let date_str = dt_local.format("%Y-%m-%d").to_string();
        let is_new_day = match &prev_date {
            Some(prev) => prev != &date_str || (dt_local.hour() == 0 && !hourly.is_empty()),
            None => false,
        };
        prev_date = Some(date_str.clone());

        hourly.push(HourlyForecast {
            time: dt_local.format("%H:%M").to_string(),
            iso_time: iso_str.clone(),
            date: date_str,
            day_short: dt_local.format("%a").to_string(),
            epoch_ms: dt_local.timestamp_millis(),
            is_new_day,
            temperature: temp,
            precip_prob: precip_prob.clamp(0, 100),
            weather_code: wcode,
            is_day: h_is_day,
            condition: cond.to_string(),
            icon: icon.to_string(),
        });

        if hourly.len() >= MAX_HOURLY_SLOTS {
            break;
        }
    }

    let today_naive = now_local.date_naive();
    let mut daily = Vec::with_capacity(7);

    for (i, date_str) in api.daily.time.iter().enumerate() {
        let parsed_date = NaiveDate::parse_from_str(date_str, "%Y-%m-%d").ok();
        let day_label = match parsed_date {
            Some(d) if d == today_naive || i == 0 => "Today".to_string(),
            Some(d) => d.format("%a").to_string(),
            None if i == 0 => "Today".to_string(),
            None => date_str.clone(),
        };

        let wcode = api
            .daily
            .weather_code
            .get(i)
            .and_then(|v| *v)
            .unwrap_or(0);
        let t_max = api
            .daily
            .temperature_2m_max
            .get(i)
            .and_then(|v| *v)
            .unwrap_or(current.temperature);
        let t_min = api
            .daily
            .temperature_2m_min
            .get(i)
            .and_then(|v| *v)
            .unwrap_or(current.temperature);
        let p_max = api
            .daily
            .precipitation_probability_max
            .get(i)
            .and_then(|v| *v)
            .unwrap_or(0.0)
            .round() as i32;

        // Daily summary always uses daytime icon representation
        let (cond, icon) = map_wmo(wcode, true);

        daily.push(DailyForecast {
            date: date_str.clone(),
            day_label,
            temp_min: t_min,
            temp_max: t_max,
            precip_prob_max: p_max.clamp(0, 100),
            weather_code: wcode,
            condition: cond.to_string(),
            icon: icon.to_string(),
        });
    }

    Ok(WeatherCache {
        schema_version: 1,
        location: cfg.location.clone(),
        latitude: cfg.latitude,
        longitude: cfg.longitude,
        timezone: api.timezone.unwrap_or_else(|| cfg.timezone.clone()),
        utc_offset_seconds: offset_secs,
        fetched_at_ms: now_utc.timestamp_millis(),
        stale: false,
        error: String::new(),
        current,
        hourly,
        daily,
    })
}

pub fn make_stale_fallback(prev: Option<WeatherCache>, err: String) -> Option<WeatherCache> {
    prev.map(|mut cache| {
        cache.stale = true;
        cache.error = err;
        cache
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use chrono::TimeZone;

    #[test]
    fn filters_hourly_across_midnight_in_pht() {
        // Current time: 2026-12-06 22:40 Asia/Manila (UTC+8) = 2026-12-06 14:40 UTC
        let now_utc = Utc.with_ymd_and_hms(2026, 12, 6, 14, 40, 0).unwrap();
        let sample = r#"{
            "utc_offset_seconds": 28800,
            "timezone": "Asia/Manila",
            "current": {
                "time": "2026-12-06T22:30",
                "temperature_2m": 27.5,
                "relative_humidity_2m": 78,
                "apparent_temperature": 31.0,
                "is_day": 0,
                "precipitation": 0.0,
                "weather_code": 2
            },
            "hourly": {
                "time": [
                    "2026-12-06T21:00",
                    "2026-12-06T22:00",
                    "2026-12-06T23:00",
                    "2026-12-07T00:00",
                    "2026-12-07T01:00"
                ],
                "temperature_2m": [28.0, 27.5, 27.0, 26.5, 26.0],
                "precipitation_probability": [0, 10, 20, 45, 5],
                "weather_code": [2, 2, 3, 61, 80],
                "is_day": [0, 0, 0, 0, 0]
            },
            "daily": {
                "time": ["2026-12-06", "2026-12-07"],
                "weather_code": [2, 61],
                "temperature_2m_max": [32.0, 31.0],
                "temperature_2m_min": [25.0, 24.5],
                "precipitation_probability_max": [20, 65]
            }
        }"#;

        let cfg = WeatherConfig::default();
        let parsed = parse_api_response(sample, &cfg, now_utc).unwrap();

        assert_eq!(parsed.location, "Imus, Cavite, Philippines");
        assert_eq!(parsed.current.condition, "Partly Cloudy");
        assert_eq!(parsed.current.icon, "\u{F0F31}"); // night partly cloudy

        // 21:00 should be excluded; 22:00, 23:00, 00:00, 01:00 retained
        assert_eq!(parsed.hourly.len(), 4);
        assert_eq!(parsed.hourly[0].time, "22:00");
        assert!(!parsed.hourly[0].is_new_day);
        assert_eq!(parsed.hourly[1].time, "23:00");
        assert!(!parsed.hourly[1].is_new_day);
        assert_eq!(parsed.hourly[2].time, "00:00");
        assert_eq!(parsed.hourly[2].date, "2026-12-07");
        assert_eq!(parsed.hourly[2].day_short, "Mon");
        assert!(parsed.hourly[2].is_new_day);
        assert_eq!(parsed.hourly[2].precip_prob, 45);
        assert_eq!(parsed.hourly[3].time, "01:00");
        assert!(!parsed.hourly[3].is_new_day);

        assert_eq!(parsed.daily.len(), 2);
        assert_eq!(parsed.daily[0].day_label, "Today");
        assert_eq!(parsed.daily[1].day_label, "Mon");
    }

    #[test]
    fn offline_fallback_preserves_cache_and_marks_stale() {
        let now_utc = Utc.with_ymd_and_hms(2026, 12, 6, 8, 0, 0).unwrap();
        let cfg = WeatherConfig::default();
        let raw = r#"{
            "utc_offset_seconds": 28800,
            "current": { "temperature_2m": 30.0, "relative_humidity_2m": 60, "apparent_temperature": 33.0, "is_day": 1, "precipitation": 0.0, "weather_code": 0 },
            "hourly": { "time": ["2026-12-06T16:00"], "temperature_2m": [30.0], "precipitation_probability": [0], "weather_code": [0], "is_day": [1] },
            "daily": { "time": ["2026-12-06"], "weather_code": [0], "temperature_2m_max": [32.0], "temperature_2m_min": [25.0], "precipitation_probability_max": [0] }
        }"#;
        let cached = parse_api_response(raw, &cfg, now_utc).unwrap();
        let stale = make_stale_fallback(Some(cached.clone()), "offline".to_string()).unwrap();
        assert!(stale.stale);
        assert_eq!(stale.error, "offline");
        assert_eq!(stale.current, cached.current);
        assert_eq!(stale.daily, cached.daily);
        assert!(make_stale_fallback(None, "offline".to_string()).is_none());
    }
}
