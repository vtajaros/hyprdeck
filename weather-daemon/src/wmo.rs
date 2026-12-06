/// Maps Open-Meteo WMO weather interpretation codes to human-readable labels
/// and JetBrainsMono Nerd Font Material Design weather icons (day/night aware).
pub fn map_wmo(code: i32, is_day: bool) -> (&'static str, &'static str) {
    match code {
        0 => (
            "Clear",
            if is_day { "\u{F0599}" } else { "\u{F0594}" },
        ),
        1 => (
            "Mainly Clear",
            if is_day { "\u{F0599}" } else { "\u{F0594}" },
        ),
        2 => (
            "Partly Cloudy",
            if is_day { "\u{F0595}" } else { "\u{F0F31}" },
        ),
        3 => ("Overcast", "\u{F0590}"),
        45 | 48 => ("Fog", "\u{F0591}"),
        51 => ("Light Drizzle", "\u{F0597}"),
        53 | 56 => ("Drizzle", "\u{F0597}"),
        55 | 57 => ("Dense Drizzle", "\u{F0597}"),
        61 => ("Light Rain", "\u{F0597}"),
        63 | 66 => ("Rain", "\u{F0596}"),
        65 | 67 => ("Heavy Rain", "\u{F0596}"),
        71 | 73 | 75 | 77 | 85 | 86 => ("Snow", "\u{F0598}"),
        80 => ("Rain Showers", "\u{F0597}"),
        81 | 82 => ("Heavy Showers", "\u{F0596}"),
        95 => ("Thunderstorm", "\u{F067E}"),
        96 | 99 => ("Severe Storm", "\u{F067E}"),
        _ => ("Unknown", "\u{F0590}"),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn maps_required_wmo_codes_day_and_night() {
        assert_eq!(map_wmo(0, true), ("Clear", "\u{F0599}"));
        assert_eq!(map_wmo(0, false), ("Clear", "\u{F0594}"));
        assert_eq!(map_wmo(1, true), ("Mainly Clear", "\u{F0599}"));
        assert_eq!(map_wmo(1, false), ("Mainly Clear", "\u{F0594}"));
        assert_eq!(map_wmo(2, true), ("Partly Cloudy", "\u{F0595}"));
        assert_eq!(map_wmo(2, false), ("Partly Cloudy", "\u{F0F31}"));
        assert_eq!(map_wmo(3, true), ("Overcast", "\u{F0590}"));
        assert_eq!(map_wmo(45, true), ("Fog", "\u{F0591}"));
        assert_eq!(map_wmo(48, false), ("Fog", "\u{F0591}"));
        assert_eq!(map_wmo(51, true), ("Light Drizzle", "\u{F0597}"));
        assert_eq!(map_wmo(53, true), ("Drizzle", "\u{F0597}"));
        assert_eq!(map_wmo(55, false), ("Dense Drizzle", "\u{F0597}"));
        assert_eq!(map_wmo(61, true), ("Light Rain", "\u{F0597}"));
        assert_eq!(map_wmo(63, true), ("Rain", "\u{F0596}"));
        assert_eq!(map_wmo(65, false), ("Heavy Rain", "\u{F0596}"));
        assert_eq!(map_wmo(80, true), ("Rain Showers", "\u{F0597}"));
        assert_eq!(map_wmo(81, true), ("Heavy Showers", "\u{F0596}"));
        assert_eq!(map_wmo(82, false), ("Heavy Showers", "\u{F0596}"));
        assert_eq!(map_wmo(95, true), ("Thunderstorm", "\u{F067E}"));
        assert_eq!(map_wmo(96, false), ("Severe Storm", "\u{F067E}"));
        assert_eq!(map_wmo(99, true), ("Severe Storm", "\u{F067E}"));
    }
}
