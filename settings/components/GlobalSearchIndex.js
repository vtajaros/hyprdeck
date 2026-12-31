.pragma library

var PAGE_ENTRIES = [
    {
        pageId: "appearance", subTab: "", icon: "󰃟",
        title: "Appearance", section: "Desktop",
        subtitle: "Window borders, rounding, blur, opacity, shadows, and UI fonts",
        keywords: ["appearance", "borders", "gaps", "rounding", "blur", "opacity", "shadow", "fonts", "typography", "dim", "hyprland"]
    },
    {
        pageId: "desktop", subTab: "", icon: "󰖯",
        title: "Desktop Behavior", section: "Desktop",
        subtitle: "Window tiling, layout, focus, animations, and workspace behavior",
        keywords: ["desktop", "behavior", "tiling", "dwindle", "master", "layout", "focus", "animations", "windows", "gaps", "misc"]
    },
    {
        pageId: "themes", subTab: "", icon: "󰏘",
        title: "Themes & Wallpaper", section: "Desktop",
        subtitle: "Wallpaper switcher, GTK, Qt6, icon themes, dynamic icons, and cursor theme",
        keywords: ["themes", "wallpaper", "gtk", "qt", "qt6ct", "icons", "cursor", "papirus", "matugen", "colors", "palette", "dynamic", "transition"]
    },
    {
        pageId: "quickshell", subTab: "", icon: "󱔓",
        title: "Quickshell Bar & Widgets", section: "Desktop",
        subtitle: "Bar position, profiles, clock, calendar, weather, cava visualizer, notifications, clipboard",
        keywords: ["quickshell", "bar", "panel", "dock", "clock", "calendar", "weather", "open-meteo", "cava", "visualizer", "tray", "notifications", "clipboard", "youtube", "cache", "profiles", "screen frame"]
    },
    {
        pageId: "display", subTab: "", icon: "󰍹",
        title: "Display & Monitors", section: "Hardware & Network",
        subtitle: "Resolution, refresh rate, clean scale, rotation, VRR, brightness, multi-monitor layout",
        keywords: ["display", "monitor", "screen", "resolution", "refresh", "hz", "scale", "dpi", "rotation", "transform", "vrr", "freesync", "brightness", "ddc", "mirror"]
    },
    {
        pageId: "input", subTab: "keyboard", icon: "󰌌",
        title: "Input — Keyboard", section: "Hardware & Network",
        subtitle: "Keyboard layouts, variants, repeat rate/delay, NumLock, and XKB options",
        keywords: ["input", "keyboard", "layout", "xkb", "caps lock", "numlock", "repeat", "variant", "compose"]
    },
    {
        pageId: "input", subTab: "mouse", icon: "󰍽",
        title: "Input — Mouse", section: "Hardware & Network",
        subtitle: "Pointer sensitivity, acceleration profile, natural scroll, left-handed mode",
        keywords: ["mouse", "pointer", "sensitivity", "acceleration", "scroll", "dpi", "cursor"]
    },
    {
        pageId: "input", subTab: "touchpad", icon: "󰟸",
        title: "Input — Touchpad", section: "Hardware & Network",
        subtitle: "Tap to click, natural scroll, disable while typing, two-finger scroll",
        keywords: ["touchpad", "trackpad", "tap", "gesture", "palm", "natural scroll"]
    },
    {
        pageId: "input", subTab: "devices", icon: "󰌌",
        title: "Input — Devices", section: "Hardware & Network",
        subtitle: "Per-device input overrides and connected hardware list",
        keywords: ["devices", "hardware", "per-device", "input devices"]
    },
    {
        pageId: "audio", subTab: "", icon: "󰕾",
        title: "Audio & Sound", section: "Hardware & Network",
        subtitle: "Output sinks, input microphones, volume, mute, balance, live level meters",
        keywords: ["audio", "sound", "volume", "speaker", "headphone", "microphone", "mic", "mute", "balance", "pipewire", "pulseaudio", "meter"]
    },
    {
        pageId: "network", subTab: "", icon: "󰖩",
        title: "Network & Wi-Fi", section: "Hardware & Network",
        subtitle: "Wi-Fi networks, Ethernet, airplane mode, mobile hotspot with QR, VPN profiles",
        keywords: ["network", "wifi", "wi-fi", "wireless", "ethernet", "internet", "airplane", "hotspot", "qr", "vpn", "wireguard", "openvpn", "dns", "ip", "nmcli"]
    },
    {
        pageId: "bluetooth", subTab: "", icon: "󰂯",
        title: "Bluetooth", section: "Hardware & Network",
        subtitle: "Adapter power, scan, pair, trust, and connect Bluetooth devices",
        keywords: ["bluetooth", "bt", "pair", "scan", "headphones", "controller", "discoverable"]
    },
    {
        pageId: "power", subTab: "", icon: "󰁹",
        title: "Power & Battery", section: "Hardware & Network",
        subtitle: "Battery health, CPU performance (EPP), Intel Turbo Boost, idle timeouts, lid action",
        keywords: ["power", "battery", "cpu", "epp", "performance", "saver", "turbo", "boost", "idle", "hypridle", "sleep", "suspend", "lid", "dpms", "dim", "lock timeout"]
    },
    {
        pageId: "apps", subTab: "", icon: "󰀻",
        title: "Default Applications", section: "System",
        subtitle: "Default browser, terminal, file manager, editor, and MIME handlers",
        keywords: ["apps", "default", "browser", "terminal", "file manager", "mime", "open with", "associations"]
    },
    {
        pageId: "startup", subTab: "", icon: "󱓞",
        title: "Startup Applications & Services", section: "System",
        subtitle: "XDG autostart entries and systemd user startup units",
        keywords: ["startup", "autostart", "boot", "login", "systemd", "services", "exec-once"]
    },
    {
        pageId: "keyboard", subTab: "", icon: "󰘳",
        title: "Keyboard Shortcuts", section: "System",
        subtitle: "Browse, search, record, add, edit, disable, and resolve Hyprland keybind conflicts",
        keywords: ["shortcuts", "keybinds", "hotkeys", "bindings", "conflicts", "recorder", "cheatsheet", "super"]
    },
    {
        pageId: "user", subTab: "", icon: "󰀄",
        title: "User & Account", section: "System",
        subtitle: "Profile picture, display name, hostname, login/sudo password, and lockscreen identity",
        keywords: ["user", "account", "profile", "picture", "avatar", "photo", "face", "name", "display name", "hostname", "password", "sudo", "lockscreen", "login"]
    },
    {
        pageId: "datetime", subTab: "", icon: "󰥔",
        title: "Date & Time", section: "System",
        subtitle: "System timezone, automatic NTP sync, and 12h/24h clock format",
        keywords: ["date", "time", "timezone", "ntp", "clock", "24h", "12h"]
    },
    {
        pageId: "backups", subTab: "", icon: "󰁯",
        title: "Configuration Backups", section: "System",
        subtitle: "Snapshot browser, unified diffs, safe config restore, and undo",
        keywords: ["backups", "restore", "snapshot", "diff", "rollback", "undo", "recovery"]
    },
    {
        pageId: "sysinfo", subTab: "overview", icon: "󰋼",
        title: "System Info", section: "System",
        subtitle: "OS, kernel, CPU, RAM, disk, GPU, uptime, Hyprland and Quickshell versions",
        keywords: ["system", "info", "about", "hardware", "kernel", "cpu", "ram", "memory", "disk", "gpu", "uptime", "version"]
    },
    {
        pageId: "sysinfo", subTab: "diagnostics", icon: "󰒓",
        title: "Diagnostics & Logs", section: "System",
        subtitle: "Hyprland config errors, failed systemd units, and recent session logs",
        keywords: ["diagnostics", "logs", "errors", "journal", "failed units", "debug", "troubleshoot"]
    }
];

function searchAll(query, hyprOptions) {
    let q = String(query || "").trim().toLowerCase();
    if (q.length === 0) {
        return { pages: [], options: [] };
    }
    let tokens = q.split(/\s+/).filter(function(t) { return t.length > 0; });

    let pageHits = [];
    for (let i = 0; i < PAGE_ENTRIES.length; i++) {
        let entry = PAGE_ENTRIES[i];
        let titleLow = entry.title.toLowerCase();
        let subLow = entry.subtitle.toLowerCase();
        let secLow = entry.section.toLowerCase();
        let kwJoined = entry.keywords.join(" ").toLowerCase();
        let hay = titleLow + " " + subLow + " " + secLow + " " + kwJoined;

        let allMatch = true;
        for (let t = 0; t < tokens.length; t++) {
            if (hay.indexOf(tokens[t]) === -1) {
                allMatch = false;
                break;
            }
        }
        if (!allMatch) continue;

        let score = 10;
        if (titleLow === q) score = 100;
        else if (titleLow.indexOf(q) === 0) score = 80;
        else if (titleLow.indexOf(q) !== -1) score = 60;
        else if (kwJoined.indexOf(q) !== -1) score = 40;
        pageHits.push({ entry: entry, score: score });
    }
    pageHits.sort(function(a, b) {
        if (b.score !== a.score) return b.score - a.score;
        return a.entry.title.localeCompare(b.entry.title);
    });

    let optHits = [];
    let opts = hyprOptions || [];
    for (let j = 0; j < opts.length; j++) {
        let opt = opts[j];
        if (!opt) continue;
        let hay = (
            String(opt.label || "") + " " +
            String(opt.id || "") + " " +
            String(opt.description || "") + " " +
            String(opt.group || "") + " " +
            String(opt.section || "")
        ).toLowerCase();
        let ok = true;
        for (let t = 0; t < tokens.length; t++) {
            if (hay.indexOf(tokens[t]) === -1) {
                ok = false;
                break;
            }
        }
        if (ok) {
            optHits.push(opt);
        }
    }

    return {
        pages: pageHits.map(function(h) { return h.entry; }),
        options: optHits
    };
}
