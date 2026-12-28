use crate::config::WeatherConfig;
use crate::wmo::map_wmo;
use chrono::{DateTime, FixedOffset, NaiveDate, NaiveDateTime, Timelike, Utc};
use serde::{Deserialize, Serialize};
use std::time::Duration;

pub const CURRENT_SCHEMA_VERSION: u32 = 2;
const OPEN_METEO_ENDPOINT: &str = "https://api.open-meteo.com/v1/forecast";
const OPEN_METEO_AQI_ENDPOINT: &str = "https://air-quality-api.open-meteo.com/v1/air-quality";
const FORECAST_MODEL: &str = "ecmwf_ifs025";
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
    #[serde(default)]
    pub model: String,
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
    #[serde(default)]
    pub wind_speed: f64,
    #[serde(default)]
    pub wind_gusts: f64,
    #[serde(default)]
    pub wind_direction: i32,
    #[serde(default)]
    pub wind_compass: String,
    #[serde(default)]
    pub surface_pressure: f64,
    #[serde(default)]
    pub cloud_cover: i32,
    #[serde(default)]
    pub dew_point: f64,
    #[serde(default)]
    pub uv_index: Option<f64>,
    #[serde(default)]
    pub uv_index_max: Option<f64>,
    #[serde(default)]
    pub us_aqi: Option<i32>,
    #[serde(default)]
    pub pm2_5: Option<f64>,
    #[serde(default)]
    pub sunrise: String,
    #[serde(default)]
    pub sunset: String,
    #[serde(default)]
    pub sunrise_ms: i64,
    #[serde(default)]
    pub sunset_ms: i64,
    #[serde(default)]
    pub precip_sum_today: f64,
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
    #[serde(default)]
    pub precip_sum: f64,
    #[serde(default)]
    pub sunrise: String,
    #[serde(default)]
    pub sunset: String,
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
    #[serde(default)]
    wind_speed_10m: f64,
    #[serde(default)]
    wind_gusts_10m: f64,
    #[serde(default)]
    wind_direction_10m: f64,
    #[serde(default)]
    surface_pressure: f64,
    #[serde(default)]
    cloud_cover: f64,
    #[serde(default)]
    dew_point_2m: f64,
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
    #[serde(default)]
    precipitation_sum: Vec<Option<f64>>,
    #[serde(default)]
    sunrise: Vec<Option<String>>,
    #[serde(default)]
    sunset: Vec<Option<String>>,
}

#[derive(Debug, Deserialize, Default)]
struct AirQualityResponse {
    #[serde(default)]
    current: Option<AirQualityCurrent>,
    #[serde(default)]
    hourly: Option<AirQualityHourly>,
}

#[derive(Debug, Deserialize, Default)]
struct AirQualityCurrent {
    #[serde(default)]
    us_aqi: Option<f64>,
    #[serde(default)]
    pm2_5: Option<f64>,
    #[serde(default)]
    uv_index: Option<f64>,
}

#[derive(Debug, Deserialize, Default)]
struct AirQualityHourly {
    #[serde(default)]
    uv_index: Vec<Option<f64>>,
}

#[derive(Debug, Default, Clone)]
pub struct AirQualityTelemetry {
    pub us_aqi: Option<i32>,
    pub pm2_5: Option<f64>,
    pub uv_index: Option<f64>,
    pub uv_index_max: Option<f64>,
}

pub fn degrees_to_compass(deg: f64) -> &'static str {
    const DIRS: [&str; 16] = [
        "N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE", "S", "SSW", "SW", "WSW", "W", "WNW",
        "NW", "NNW",
    ];
    let norm = ((deg % 360.0) + 360.0) % 360.0;
    let idx = ((norm + 11.25) / 22.5).floor() as usize % 16;
    DIRS[idx]
}

fn parse_local_iso_ms(iso: &str, tz_offset: FixedOffset) -> (String, i64) {
    if let Ok(naive) = NaiveDateTime::parse_from_str(iso, "%Y-%m-%dT%H:%M") {
        if let Some(dt) = naive.and_local_timezone(tz_offset).single() {
            return (dt.format("%H:%M").to_string(), dt.timestamp_millis());
        }
    }
    (String::new(), 0)
}

pub fn build_client() -> Result<reqwest::Client, reqwest::Error> {
    reqwest::Client::builder()
        .timeout(Duration::from_secs(15))
        .user_agent("hyprdeck-weather/0.2")
        .build()
}

async fn fetch_air_quality(
    client: &reqwest::Client,
    lat: &str,
    lon: &str,
    tz: &str,
) -> AirQualityTelemetry {
    let resp = client
        .get(OPEN_METEO_AQI_ENDPOINT)
        .query(&[
            ("latitude", lat),
            ("longitude", lon),
            ("timezone", tz),
            ("current", "us_aqi,pm2_5,uv_index"),
            ("hourly", "uv_index"),
            ("forecast_days", "1"),
        ])
        .send()
        .await;

    let Ok(r) = resp else {
        return AirQualityTelemetry::default();
    };
    if !r.status().is_success() {
        return AirQualityTelemetry::default();
    }
    let Ok(body) = r.text().await else {
        return AirQualityTelemetry::default();
    };
    parse_air_quality_json(&body)
}

pub fn parse_air_quality_json(raw: &str) -> AirQualityTelemetry {
    let Ok(parsed) = serde_json::from_str::<AirQualityResponse>(raw) else {
        return AirQualityTelemetry::default();
    };
    let mut out = AirQualityTelemetry::default();
    if let Some(cur) = parsed.current {
        out.us_aqi = cur.us_aqi.map(|v| v.round() as i32);
        out.pm2_5 = cur.pm2_5;
        out.uv_index = cur.uv_index;
    }
    if let Some(hr) = parsed.hourly {
        let mut max_uv: Option<f64> = None;
        for v in hr.uv_index.into_iter().flatten() {
            if v.is_finite() {
                max_uv = Some(match max_uv {
                    Some(prev) => prev.max(v),
                    None => v,
                });
            }
        }
        out.uv_index_max = max_uv;
    }
    out
}

pub async fn fetch_weather(
    client: &reqwest::Client,
    cfg: &WeatherConfig,
) -> Result<WeatherCache, String> {
    let lat = format!("{:.6}", cfg.latitude);
    let lon = format!("{:.6}", cfg.longitude);

    let forecast_fut = client
        .get(OPEN_METEO_ENDPOINT)
        .query(&[
            ("latitude", lat.as_str()),
            ("longitude", lon.as_str()),
            ("timezone", cfg.timezone.as_str()),
            ("models", FORECAST_MODEL),
            (
                "current",
                "temperature_2m,relative_humidity_2m,apparent_temperature,is_day,precipitation,weather_code,wind_speed_10m,wind_gusts_10m,wind_direction_10m,surface_pressure,cloud_cover,dew_point_2m",
            ),
            (
                "hourly",
                "temperature_2m,precipitation_probability,weather_code,is_day",
            ),
            (
                "daily",
                "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,precipitation_sum,sunrise,sunset",
            ),
            ("forecast_days", "7"),
        ])
        .send();

    let aqi_fut = fetch_air_quality(client, &lat, &lon, cfg.timezone.as_str());
    let (forecast_res, aqi) = tokio::join!(forecast_fut, aqi_fut);

    let resp = forecast_res.map_err(|e| format!("Network request failed: {e}"))?;
    if !resp.status().is_success() {
        return Err(format!("Open-Meteo HTTP {}", resp.status().as_u16()));
    }

    let raw = resp
        .text()
        .await
        .map_err(|e| format!("Failed to read response body: {e}"))?;

    parse_api_response_with_aqi(&raw, &aqi, cfg, Utc::now())
}

#[allow(dead_code)]
pub fn parse_api_response(
    raw_json: &str,
    cfg: &WeatherConfig,
    now_utc: DateTime<Utc>,
) -> Result<WeatherCache, String> {
    parse_api_response_with_aqi(raw_json, &AirQualityTelemetry::default(), cfg, now_utc)
}

pub fn parse_api_response_with_aqi(
    raw_json: &str,
    aqi: &AirQualityTelemetry,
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

    let (today_sunrise_hhmm, today_sunrise_ms) = api
        .daily
        .sunrise
        .first()
        .and_then(|o| o.as_deref())
        .map(|s| parse_local_iso_ms(s, tz_offset))
        .unwrap_or_default();
    let (today_sunset_hhmm, today_sunset_ms) = api
        .daily
        .sunset
        .first()
        .and_then(|o| o.as_deref())
        .map(|s| parse_local_iso_ms(s, tz_offset))
        .unwrap_or_default();
    let today_precip_sum = api
        .daily
        .precipitation_sum
        .first()
        .and_then(|v| *v)
        .unwrap_or(0.0);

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
        wind_speed: api.current.wind_speed_10m,
        wind_gusts: api.current.wind_gusts_10m,
        wind_direction: api.current.wind_direction_10m.round() as i32,
        wind_compass: degrees_to_compass(api.current.wind_direction_10m).to_string(),
        surface_pressure: api.current.surface_pressure,
        cloud_cover: (api.current.cloud_cover.round() as i32).clamp(0, 100),
        dew_point: api.current.dew_point_2m,
        uv_index: aqi.uv_index,
        uv_index_max: aqi.uv_index_max,
        us_aqi: aqi.us_aqi,
        pm2_5: aqi.pm2_5,
        sunrise: today_sunrise_hhmm,
        sunset: today_sunset_hhmm,
        sunrise_ms: today_sunrise_ms,
        sunset_ms: today_sunset_ms,
        precip_sum_today: today_precip_sum,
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
        let p_sum = api
            .daily
            .precipitation_sum
            .get(i)
            .and_then(|v| *v)
            .unwrap_or(0.0);
        let sr = api
            .daily
            .sunrise
            .get(i)
            .and_then(|o| o.as_deref())
            .map(|s| parse_local_iso_ms(s, tz_offset).0)
            .unwrap_or_default();
        let ss = api
            .daily
            .sunset
            .get(i)
            .and_then(|o| o.as_deref())
            .map(|s| parse_local_iso_ms(s, tz_offset).0)
            .unwrap_or_default();

        let (cond, icon) = map_wmo(wcode, true);

        daily.push(DailyForecast {
            date: date_str.clone(),
            day_label,
            temp_min: t_min,
            temp_max: t_max,
            precip_prob_max: p_max.clamp(0, 100),
            precip_sum: p_sum,
            sunrise: sr,
            sunset: ss,
            weather_code: wcode,
            condition: cond.to_string(),
            icon: icon.to_string(),
        });
    }

    Ok(WeatherCache {
        schema_version: CURRENT_SCHEMA_VERSION,
        location: cfg.location.clone(),
        latitude: cfg.latitude,
        longitude: cfg.longitude,
        timezone: api.timezone.unwrap_or_else(|| cfg.timezone.clone()),
        utc_offset_seconds: offset_secs,
        fetched_at_ms: now_utc.timestamp_millis(),
        stale: false,
        error: String::new(),
        model: FORECAST_MODEL.to_string(),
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
    fn filters_hourly_across_midnight_in_pht_and_parses_telemetry() {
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
                "weather_code": 2,
                "wind_speed_10m": 11.4,
                "wind_gusts_10m": 19.8,
                "wind_direction_10m": 120.0,
                "surface_pressure": 1011.2,
                "cloud_cover": 42,
                "dew_point_2m": 23.1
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
                "precipitation_probability_max": [20, 65],
                "precipitation_sum": [1.2, 4.5],
                "sunrise": ["2026-12-06T06:08", "2026-12-07T06:09"],
                "sunset": ["2026-12-06T17:26", "2026-12-07T17:27"]
            }
        }"#;

        let aqi = parse_air_quality_json(
            r#"{"current":{"us_aqi":52,"pm2_5":16.8,"uv_index":0.1},"hourly":{"uv_index":[0.0,4.5,7.7,2.1]}}"#,
        );
        let cfg = WeatherConfig::default();
        let parsed = parse_api_response_with_aqi(sample, &aqi, &cfg, now_utc).unwrap();

        assert_eq!(parsed.schema_version, 2);
        assert_eq!(parsed.current.wind_compass, "ESE");
        assert!((parsed.current.wind_speed - 11.4).abs() < 1e-5);
        assert_eq!(parsed.current.cloud_cover, 42);
        assert_eq!(parsed.current.sunrise, "06:08");
        assert_eq!(parsed.current.sunset, "17:26");
        assert_eq!(parsed.current.us_aqi, Some(52));
        assert_eq!(parsed.current.uv_index_max, Some(7.7));
        assert_eq!(parsed.hourly.len(), 4);
        assert_eq!(parsed.daily.len(), 2);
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
