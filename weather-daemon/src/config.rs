use serde::{Deserialize, Deserializer};
use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::time::SystemTime;

pub const DEFAULT_LATITUDE: f64 = 14.4297;
pub const DEFAULT_LONGITUDE: f64 = 120.9367;
pub const DEFAULT_TIMEZONE: &str = "Asia/Manila";
pub const DEFAULT_LOCATION: &str = "Imus, Cavite, Philippines";
pub const DEFAULT_POLL_MINUTES: u64 = 15;

#[derive(Debug, Clone, PartialEq)]
pub struct WeatherConfig {
    pub latitude: f64,
    pub longitude: f64,
    pub timezone: String,
    pub location: String,
    pub poll_minutes: u64,
}

impl Default for WeatherConfig {
    fn default() -> Self {
        Self {
            latitude: DEFAULT_LATITUDE,
            longitude: DEFAULT_LONGITUDE,
            timezone: DEFAULT_TIMEZONE.to_string(),
            location: DEFAULT_LOCATION.to_string(),
            poll_minutes: DEFAULT_POLL_MINUTES,
        }
    }
}

fn deserialize_opt_f64<'de, D>(deserializer: D) -> Result<Option<f64>, D::Error>
where
    D: Deserializer<'de>,
{
    #[derive(Deserialize)]
    #[serde(untagged)]
    enum NumOrStr {
        Num(f64),
        Str(String),
    }

    let opt = Option::<NumOrStr>::deserialize(deserializer)?;
    Ok(match opt {
        Some(NumOrStr::Num(v)) if v.is_finite() => Some(v),
        Some(NumOrStr::Str(s)) => s.trim().parse::<f64>().ok().filter(|v| v.is_finite()),
        _ => None,
    })
}

#[derive(Debug, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
struct RawCalendarSettings {
    #[serde(default, deserialize_with = "deserialize_opt_f64")]
    weather_latitude: Option<f64>,
    #[serde(default, deserialize_with = "deserialize_opt_f64")]
    weather_longitude: Option<f64>,
    #[serde(default)]
    weather_timezone: Option<String>,
    #[serde(default)]
    weather_location: Option<String>,
    #[serde(default)]
    weather_poll_minutes: Option<u64>,
}

pub fn home_dir() -> PathBuf {
    if let Some(h) = std::env::var_os("HOME").filter(|v| !v.is_empty()) {
        return PathBuf::from(h);
    }
    if let Some(u) = std::env::var_os("USER").filter(|v| !v.is_empty()) {
        return PathBuf::from("/home").join(u);
    }
    PathBuf::from(".")
}

pub fn settings_path() -> PathBuf {
    home_dir().join(".config/quickshell/data/calendar-settings.json")
}

pub fn cache_path() -> PathBuf {
    home_dir().join(".cache/quickshell/weather/current.json")
}

pub fn parse_config_str(raw: &str) -> WeatherConfig {
    let mut cfg = WeatherConfig::default();
    let Ok(parsed) = serde_json::from_str::<RawCalendarSettings>(raw) else {
        return cfg;
    };

    if let Some(lat) = parsed.weather_latitude {
        if (-90.0..=90.0).contains(&lat) {
            cfg.latitude = lat;
        }
    }
    if let Some(lon) = parsed.weather_longitude {
        if (-180.0..=180.0).contains(&lon) {
            cfg.longitude = lon;
        }
    }
    if let Some(tz) = parsed.weather_timezone {
        let trimmed = tz.trim();
        if !trimmed.is_empty() {
            cfg.timezone = trimmed.to_string();
        }
    }
    if let Some(loc) = parsed.weather_location {
        let trimmed = loc.trim();
        if !trimmed.is_empty() {
            cfg.location = trimmed.to_string();
        }
    }
    if let Some(mins) = parsed.weather_poll_minutes {
        cfg.poll_minutes = mins.clamp(5, 60);
    }

    cfg
}

pub fn load_config_from(path: &Path) -> WeatherConfig {
    match fs::read_to_string(path) {
        Ok(raw) => parse_config_str(&raw),
        Err(_) => WeatherConfig::default(),
    }
}

pub fn file_mtime(path: &Path) -> Option<SystemTime> {
    fs::metadata(path).ok().and_then(|m| m.modified().ok())
}

pub fn atomic_write_json<T: serde::Serialize>(path: &Path, value: &T) -> std::io::Result<()> {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent)?;
    }
    let parent = path.parent().unwrap_or_else(|| Path::new("."));
    let file_name = path
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or("cache.json");
    let tmp_path = parent.join(format!(".{file_name}.{}.tmp", std::process::id()));

    let mut payload = serde_json::to_vec(value)
        .map_err(|e| std::io::Error::new(std::io::ErrorKind::InvalidData, e))?;
    payload.push(b'\n');

    {
        let mut f = fs::File::create(&tmp_path)?;
        f.write_all(&payload)?;
        f.sync_all()?;
    }

    if let Err(err) = fs::rename(&tmp_path, path) {
        let _ = fs::remove_file(&tmp_path);
        return Err(err);
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn defaults_when_invalid_or_empty() {
        assert_eq!(parse_config_str(""), WeatherConfig::default());
        assert_eq!(parse_config_str("{not json"), WeatherConfig::default());
        assert_eq!(parse_config_str("{}"), WeatherConfig::default());
    }

    #[test]
    fn parses_numeric_and_string_coordinates() {
        let num_json = r#"{
            "weatherLatitude": 14.5995,
            "weatherLongitude": 120.9842,
            "weatherTimezone": "Asia/Tokyo",
            "weatherLocation": "Manila, PH",
            "weatherPollMinutes": 20
        }"#;
        let c1 = parse_config_str(num_json);
        assert!((c1.latitude - 14.5995).abs() < 1e-6);
        assert!((c1.longitude - 120.9842).abs() < 1e-6);
        assert_eq!(c1.timezone, "Asia/Tokyo");
        assert_eq!(c1.location, "Manila, PH");
        assert_eq!(c1.poll_minutes, 20);

        let str_json = r#"{
            "weatherLatitude": "14.4297",
            "weatherLongitude": "120.9367",
            "weatherTimezone": "  Asia/Manila ",
            "weatherLocation": " Imus, Cavite ",
            "weatherPollMinutes": 120
        }"#;
        let c2 = parse_config_str(str_json);
        assert!((c2.latitude - 14.4297).abs() < 1e-6);
        assert!((c2.longitude - 120.9367).abs() < 1e-6);
        assert_eq!(c2.timezone, "Asia/Manila");
        assert_eq!(c2.location, "Imus, Cavite");
        assert_eq!(c2.poll_minutes, 60); // clamped
    }
}
