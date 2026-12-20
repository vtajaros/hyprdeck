use crate::util::atomic_write_bytes;
use serde_json::{json, Map, Value};
use std::fs;
use std::path::Path;

// (bundle_key, cava_json_key)
const CAVA_KEY_MAP: &[(&str, &str)] = &[
    ("cardEnabled", "cardEnabled"),
    ("cardStyle", "cardStyle"),
    ("cardAlign", "cardAlign"),
    ("cardChannel", "cardChannel"),
    ("cardReverse", "cardReverse"),
    ("cardInvert", "cardInvert"),
    ("cardSquareBars", "cardSquareBars"),
    ("cardBars", "cardBars"),
    ("cardOpacity", "cardOpacity"),
    ("cardSensitivity", "cardSensitivity"),
    ("barEnabled", "barEnabled"),
    ("cavaBarStyle", "barStyle"),
    ("barAlign", "barAlign"),
    ("barZone", "barZone"),
    ("barChannel", "barChannel"),
    ("barReverse", "barReverse"),
    ("barInvert", "barInvert"),
    ("barSquareBars", "barSquareBars"),
    ("barBars", "barBars"),
    ("cavaBarOpacity", "barOpacity"),
    ("barLeftEnabled", "barLeftEnabled"),
    ("barLeftStyle", "barLeftStyle"),
    ("barLeftAlign", "barLeftAlign"),
    ("barLeftChannel", "barLeftChannel"),
    ("barLeftReverse", "barLeftReverse"),
    ("barLeftInvert", "barLeftInvert"),
    ("barLeftSquareBars", "barLeftSquareBars"),
    ("barLeftBars", "barLeftBars"),
    ("barLeftOpacity", "barLeftOpacity"),
    ("barRightEnabled", "barRightEnabled"),
    ("barRightStyle", "barRightStyle"),
    ("barRightAlign", "barRightAlign"),
    ("barRightChannel", "barRightChannel"),
    ("barRightReverse", "barRightReverse"),
    ("barRightInvert", "barRightInvert"),
    ("barRightSquareBars", "barRightSquareBars"),
    ("barRightBars", "barRightBars"),
    ("barRightOpacity", "barRightOpacity"),
    ("allAudio", "allAudio"),
    ("sensitivity", "sensitivity"),
    ("smooth", "smooth"),
    ("framerate", "framerate"),
];

const QS_EXCLUDE_FROM_MAIN: &[&str] = &[
    "clockTimeFormat",
    "clockDateFormat",
    "showWeekNumbers",
    "calendarPopup12h",
    "weatherLocation",
    "weatherLatitude",
    "weatherLongitude",
    "weatherTimezone",
    "weatherPollMinutes",
    "cardEnabled",
    "cardStyle",
    "cardAlign",
    "cardChannel",
    "cardReverse",
    "cardInvert",
    "cardSquareBars",
    "cardBars",
    "cardOpacity",
    "cardSensitivity",
    "barEnabled",
    "cavaBarStyle",
    "barAlign",
    "barZone",
    "barChannel",
    "barReverse",
    "barInvert",
    "barSquareBars",
    "barBars",
    "cavaBarOpacity",
    "barLeftEnabled",
    "barLeftStyle",
    "barLeftAlign",
    "barLeftChannel",
    "barLeftReverse",
    "barLeftInvert",
    "barLeftSquareBars",
    "barLeftBars",
    "barLeftOpacity",
    "barRightEnabled",
    "barRightStyle",
    "barRightAlign",
    "barRightChannel",
    "barRightReverse",
    "barRightInvert",
    "barRightSquareBars",
    "barRightBars",
    "barRightOpacity",
    "allAudio",
    "sensitivity",
    "smooth",
    "framerate",
];

const QS_WRITE_KEYS: &[&str] = &[
    "preset",
    "barPosition",
    "barStyle",
    "showArchLogo",
    "barHeight",
    "barEdgeMargin",
    "barSideMargin",
    "barRadius",
    "barConcaveCorners",
    "screenFrame",
    "screenFrameThickness",
    "barBorderWidth",
    "barShadow",
    "barShadowRange",
    "barOpacity",
    "barFontSize",
    "popupRadius",
    "popupFuse",
    "showWorkspaces",
    "workspaceStyle",
    "workspaceCount",
    "workspaceShowEmpty",
    "workspaceRadius",
    "showClock",
    "showMediaPill",
    "mediaMarqueeWidth",
    "mediaArtRadius",
    "mediaControlStyle",
    "mediaShaderEffects",
    "showTray",
    "trayStyle",
    "trayIconSize",
    "traySpacing",
    "powerButtonStyle",
    "clipboardPosition",
    "clipboardStyle",
    "clipboardWidth",
    "clipboardHeight",
    "clipboardMaxItems",
    "notifOrigin",
    "notifOffsetX",
    "notifOffsetY",
    "notifFlushEdge",
    "notifTimeout",
    "notifRadius",
    "notifFrameWidth",
    "notifTransparency",
    "notifWidth",
    "notifDrawerPosition",
    "notifDrawerStyle",
    "notifDrawerWidth",
    "notifDrawerHeight",
    "notifMaxHistory",
];

fn read_json_object(path: &Path) -> Map<String, Value> {
    let Ok(raw) = fs::read_to_string(path) else {
        return Map::new();
    };
    match serde_json::from_str::<Value>(&raw) {
        Ok(Value::Object(map)) => map,
        _ => Map::new(),
    }
}

fn atomic_pretty_json(path: &Path, val: &Value) -> Result<(), String> {
    let mut bytes = serde_json::to_vec_pretty(val).map_err(|e| e.to_string())?;
    bytes.push(b'\n');
    atomic_write_bytes(path, &bytes).map_err(|e| e.to_string())
}

fn value_as_f64(v: Option<&Value>) -> Option<f64> {
    match v? {
        Value::Number(n) => n.as_f64().filter(|x| x.is_finite()),
        Value::String(s) => s.trim().parse::<f64>().ok().filter(|x| x.is_finite()),
        _ => None,
    }
}

fn value_as_bool(v: Option<&Value>, default: bool) -> bool {
    match v {
        Some(Value::Bool(b)) => *b,
        Some(Value::Number(n)) => n.as_i64().unwrap_or(0) != 0,
        _ => default,
    }
}

pub fn load_settings_bundle(
    qs_path: &Path,
    cal_path: &Path,
    cava_path: &Path,
    prof_path: &Path,
    defaults_raw: &str,
) -> Result<Value, String> {
    let mut cfg = match serde_json::from_str::<Value>(defaults_raw) {
        Ok(Value::Object(m)) => m,
        Ok(_) => return Err("defaults JSON must be an object".to_string()),
        Err(e) => return Err(format!("invalid defaults JSON: {e}")),
    };

    let qs = read_json_object(qs_path);
    let keys: Vec<String> = cfg.keys().cloned().collect();
    for k in keys {
        if !QS_EXCLUDE_FROM_MAIN.contains(&k.as_str()) {
            if let Some(v) = qs.get(&k) {
                cfg.insert(k, v.clone());
            }
        }
    }

    let cal = read_json_object(cal_path);
    if let Some(v) = cal.get("clockTimeFormat") {
        cfg.insert("clockTimeFormat".to_string(), v.clone());
    }
    if let Some(v) = cal.get("clockDateFormat") {
        let next = if v.as_str() == Some("") {
            json!("none")
        } else {
            v.clone()
        };
        cfg.insert("clockDateFormat".to_string(), next);
    }
    if let Some(v) = cal.get("showWeekNumbers") {
        cfg.insert("showWeekNumbers".to_string(), json!(value_as_bool(Some(v), true)));
    }
    if let Some(v) = cal.get("calendarPopup12h") {
        cfg.insert("calendarPopup12h".to_string(), json!(value_as_bool(Some(v), true)));
    }
    if let Some(s) = cal.get("weatherLocation").and_then(|v| v.as_str()).filter(|s| !s.trim().is_empty()) {
        cfg.insert("weatherLocation".to_string(), json!(s));
    }
    if let Some(v) = cal.get("weatherLatitude").filter(|v| !v.is_null()) {
        let s = v.as_str().map(|x| x.to_string()).unwrap_or_else(|| v.to_string());
        cfg.insert("weatherLatitude".to_string(), json!(s));
    }
    if let Some(v) = cal.get("weatherLongitude").filter(|v| !v.is_null()) {
        let s = v.as_str().map(|x| x.to_string()).unwrap_or_else(|| v.to_string());
        cfg.insert("weatherLongitude".to_string(), json!(s));
    }
    if let Some(s) = cal.get("weatherTimezone").and_then(|v| v.as_str()).filter(|s| !s.trim().is_empty()) {
        cfg.insert("weatherTimezone".to_string(), json!(s));
    }
    if let Some(pm) = value_as_f64(cal.get("weatherPollMinutes")) {
        cfg.insert("weatherPollMinutes".to_string(), json!(pm.round() as i64));
    }

    let cava = read_json_object(cava_path);
    for &(bundle_k, cava_k) in CAVA_KEY_MAP {
        if let Some(v) = cava.get(cava_k) {
            cfg.insert(bundle_k.to_string(), v.clone());
        }
    }

    let mut profiles = Vec::new();
    if prof_path.is_file() {
        if let Ok(raw) = fs::read_to_string(prof_path) {
            if let Ok(Value::Array(arr)) = serde_json::from_str::<Value>(&raw) {
                for p in arr {
                    let Some(obj) = p.as_object() else { continue };
                    let has_id = obj.get("id").and_then(|v| v.as_str()).map(|s| !s.is_empty()).unwrap_or(false);
                    let has_name = obj.get("name").and_then(|v| v.as_str()).map(|s| !s.is_empty()).unwrap_or(false);
                    let has_cfg = obj.get("config").map(|v| v.is_object()).unwrap_or(false);
                    if has_id && has_name && has_cfg {
                        profiles.push(p);
                    }
                }
            }
        }
    }

    Ok(json!({
        "config": Value::Object(cfg),
        "profiles": profiles,
    }))
}

pub fn write_settings_bundle(
    qs_path: &Path,
    cal_path: &Path,
    cava_path: &Path,
    payload_raw: &str,
) -> Result<(), String> {
    let cfg = match serde_json::from_str::<Value>(payload_raw) {
        Ok(Value::Object(m)) => m,
        Ok(_) => return Err("payload must be a JSON object".to_string()),
        Err(e) => return Err(format!("invalid payload JSON: {e}")),
    };

    let mut qs_obj = Map::new();
    for &k in QS_WRITE_KEYS {
        if let Some(v) = cfg.get(k) {
            qs_obj.insert(k.to_string(), v.clone());
        }
    }
    atomic_pretty_json(qs_path, &Value::Object(qs_obj))?;

    let mut cal_obj = read_json_object(cal_path);
    cal_obj.insert(
        "clockTimeFormat".to_string(),
        cfg.get("clockTimeFormat").cloned().unwrap_or_else(|| json!("24h")),
    );
    let df = cfg
        .get("clockDateFormat")
        .and_then(|v| v.as_str())
        .unwrap_or("ddd, MMM dd");
    cal_obj.insert(
        "clockDateFormat".to_string(),
        json!(if df == "none" { "" } else { df }),
    );
    cal_obj.insert(
        "showWeekNumbers".to_string(),
        json!(value_as_bool(cfg.get("showWeekNumbers"), true)),
    );
    cal_obj.insert(
        "calendarPopup12h".to_string(),
        json!(value_as_bool(cfg.get("calendarPopup12h"), true)),
    );
    let loc = cfg
        .get("weatherLocation")
        .and_then(|v| v.as_str())
        .map(|s| s.trim())
        .filter(|s| !s.is_empty())
        .unwrap_or("Imus, Cavite, Philippines");
    cal_obj.insert("weatherLocation".to_string(), json!(loc));

    let lat_v = value_as_f64(cfg.get("weatherLatitude"))
        .filter(|v| (-90.0..=90.0).contains(v))
        .unwrap_or(14.4297);
    cal_obj.insert("weatherLatitude".to_string(), json!(lat_v));

    let lon_v = value_as_f64(cfg.get("weatherLongitude"))
        .filter(|v| (-180.0..=180.0).contains(v))
        .unwrap_or(120.9367);
    cal_obj.insert("weatherLongitude".to_string(), json!(lon_v));

    let tz = cfg
        .get("weatherTimezone")
        .and_then(|v| v.as_str())
        .map(|s| s.trim())
        .filter(|s| !s.is_empty())
        .unwrap_or("Asia/Manila");
    cal_obj.insert("weatherTimezone".to_string(), json!(tz));

    let pm = value_as_f64(cfg.get("weatherPollMinutes"))
        .map(|v| (v.round() as i64).clamp(5, 60))
        .unwrap_or(15);
    cal_obj.insert("weatherPollMinutes".to_string(), json!(pm));
    atomic_pretty_json(cal_path, &Value::Object(cal_obj))?;

    let mut cava_obj = read_json_object(cava_path);
    for &(bundle_k, cava_k) in CAVA_KEY_MAP {
        if let Some(v) = cfg.get(bundle_k) {
            cava_obj.insert(cava_k.to_string(), v.clone());
        }
    }
    atomic_pretty_json(cava_path, &Value::Object(cava_obj))?;

    Ok(())
}

pub fn cmd_qs_settings(args: &[String]) -> i32 {
    let Some(sub) = args.first().map(|s| s.as_str()) else {
        eprintln!("Usage: hyprdeck-qs-helper qs-settings <load|write|write-profiles> ...");
        return 2;
    };
    match sub {
        "load" => {
            if args.len() < 6 {
                eprintln!("Usage: qs-settings load <qs> <cal> <cava> <prof> <defaults_json>");
                return 2;
            }
            match load_settings_bundle(
                Path::new(&args[1]),
                Path::new(&args[2]),
                Path::new(&args[3]),
                Path::new(&args[4]),
                &args[5],
            ) {
                Ok(val) => {
                    println!("{}", serde_json::to_string(&val).unwrap());
                    0
                }
                Err(err) => {
                    eprintln!("{err}");
                    1
                }
            }
        }
        "write" => {
            if args.len() < 5 {
                eprintln!("Usage: qs-settings write <qs> <cal> <cava> <payload_json>");
                return 2;
            }
            if let Err(err) = write_settings_bundle(
                Path::new(&args[1]),
                Path::new(&args[2]),
                Path::new(&args[3]),
                &args[4],
            ) {
                eprintln!("{err}");
                return 1;
            }
            0
        }
        "write-profiles" => {
            if args.len() < 3 {
                eprintln!("Usage: qs-settings write-profiles <prof> <payload_json>");
                return 2;
            }
            match serde_json::from_str::<Value>(&args[2]) {
                Ok(val) => {
                    if let Err(err) = atomic_pretty_json(Path::new(&args[1]), &val) {
                        eprintln!("{err}");
                        return 1;
                    }
                    0
                }
                Err(err) => {
                    eprintln!("Invalid profiles JSON: {err}");
                    1
                }
            }
        }
        _ => {
            eprintln!("Unknown qs-settings subcommand: {sub}");
            2
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn roundtrips_settings_preserving_region() {
        let dir = std::env::temp_dir().join(format!("qs_helper_cfg_{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();

        let qs_p = dir.join("quickshell-settings.json");
        let cal_p = dir.join("calendar-settings.json");
        let cava_p = dir.join("cava-settings.json");
        let prof_p = dir.join("quickshell-profiles.json");

        fs::write(&cal_p, r#"{"region":"ph_en","clockDateFormat":"","weatherLatitude":14.4297}"#).unwrap();

        let defs = r#"{"preset":"default","barHeight":38,"clockDateFormat":"ddd, MMM dd","weatherLatitude":"14.4297","weatherPollMinutes":15,"cardEnabled":true}"#;
        let loaded = load_settings_bundle(&qs_p, &cal_p, &cava_p, &prof_p, defs).unwrap();
        assert_eq!(loaded["config"]["clockDateFormat"], "none");
        assert_eq!(loaded["config"]["weatherLatitude"], "14.4297");

        let payload = r#"{"preset":"custom","showArchLogo":false,"barHeight":40,"clockDateFormat":"none","weatherLatitude":"14.5","weatherLongitude":"121.0","weatherPollMinutes":20,"cardEnabled":false,"barEnabled":true,"barZone":"split"}"#;
        write_settings_bundle(&qs_p, &cal_p, &cava_p, payload).unwrap();

        let qs_saved = read_json_object(&qs_p);
        assert_eq!(qs_saved.get("showArchLogo").and_then(Value::as_bool), Some(false));

        let cal_saved = read_json_object(&cal_p);
        assert_eq!(cal_saved.get("region").unwrap(), "ph_en");
        assert_eq!(cal_saved.get("clockDateFormat").unwrap(), "");
        assert_eq!(cal_saved.get("weatherLatitude").unwrap(), 14.5);
        assert_eq!(cal_saved.get("weatherPollMinutes").unwrap(), 20);

        let _ = fs::remove_dir_all(&dir);
    }
}
