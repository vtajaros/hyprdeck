pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "ThemeLogic.js" as ThemeLogic

Singleton {
    id: root

    // Default fixed graphite palette (offline fallback / manual choice)
    readonly property var fallbackPalette: ({
        bg: "#141414",
        surface: "#1c1c1e",
        elevated: "#26262a",
        fg: "#e6e6e6",
        muted: "#9a9a9f",
        accent: "#7fae8b",
        secondary: "#85867c",
        warning: "#d79921",
        critical: "#e06c6c"
    })

    // Active theme mode: "system" ("Follow system (Matugen)") | "graphite" ("Fixed graphite")
    // Note: In-memory selection only for now; not persisted to disk.
    property string themeMode: "system"

    // Overridable colors.json path for isolated tests
    readonly property string colorsPath: env("THEME_COLORS_PATH")
        || (Quickshell.env("HOME") + "/.config/quickshell/theme/colors.json")

    // Internal state for atomic-replace diffing & partial-write protection
    property string _lastAppliedRaw: ""
    property bool _hasAppliedSystemPalette: false

    // Active palette colors
    property color bg: "#141414"
    property color surface: "#1c1c1e"
    property color elevated: "#26262a"
    property color fg: "#e6e6e6"
    property color foreground: fg
    property color muted: "#9a9a9f"
    property color accent: "#7fae8b"
    property color secondary: "#85867c"
    property color warning: "#d79921"
    property color amber: warning
    property color critical: "#e06c6c"
    property color borderColor: alpha(accent, 0.5)

    // Metrics
    readonly property int radius: 10
    readonly property int radiusMedium: 8
    readonly property int radiusSmall: 6
    readonly property int border: 1
    readonly property int fontSize: 13
    readonly property int fontSizeSmall: 11
    readonly property int fontSizeMedium: 14
    readonly property int fontSizeLarge: 15
    readonly property int fontSizeTitle: 18

    // Spacing scale: 4 / 8 / 12 / 16 / 24
    readonly property int space4: 4
    readonly property int space8: 8
    readonly property int space12: 12
    readonly property int space16: 16
    readonly property int space24: 24

    // Responsive layout thresholds & sizes
    readonly property int contentMaxWidth: 1100
    readonly property int contentWidthForm: 740
    readonly property int contentWidthList: 840
    readonly property int contentWidthDense: 800
    readonly property int contentWidthGrid: 1020
    readonly property int twoColumnThreshold: 1200
    readonly property int twoColumnMinInnerWidth: 900
    readonly property int defaultLabelColumnWidth: 260
    readonly property int defaultDeviceInfoColumnWidth: 280
    readonly property int minContentScrollWidth: 320
    readonly property int minWindowWidth: 360
    readonly property int minWindowHeight: 320
    readonly property int sidebarFullThreshold: 1100
    readonly property int sidebarCompactThreshold: 760
    readonly property int sidebarFullWidth: 256
    readonly property int sidebarNarrowWidth: 216
    readonly property int sidebarRailWidth: 64

    // Typography
    readonly property var fontFamilies: [
        "JetBrainsMono Nerd Font",
        "JetBrainsMono Nerd Font Mono",
        "monospace"
    ]
    readonly property string fontFamily: "JetBrainsMono Nerd Font"

    function env(suffix, fallback) {
        var newVal = Quickshell.env("HYPRDECK_" + suffix);
        if (newVal !== undefined && newVal !== null && String(newVal).length > 0)
            return String(newVal);
        var oldVal = Quickshell.env("HKS_" + suffix);
        if (oldVal !== undefined && oldVal !== null && String(oldVal).length > 0)
            return String(oldVal);
        return fallback !== undefined ? String(fallback) : "";
    }

    function alpha(c, opacity) {
        var col = Qt.color(c);
        return Qt.rgba(col.r, col.g, col.b, opacity);
    }

    function relativeLuminance(c) {
        var col = Qt.color(c);
        function lin(v) {
            return v <= 0.03928 ? (v / 12.92) : Math.pow((v + 0.055) / 1.055, 2.4);
        }
        return 0.2126 * lin(col.r) + 0.7152 * lin(col.g) + 0.0722 * lin(col.b);
    }

    function contrastOn(c) {
        return relativeLuminance(c) > 0.18 ? bg : fg;
    }

    function densityMultiplier(layoutClass) {
        if (layoutClass === "compact")
            return 0.75;
        if (layoutClass === "medium")
            return 0.85;
        return 1.0;
    }

    function scaledSpace(basePx, layoutClass, layoutShort) {
        var mult = densityMultiplier(layoutClass);
        if (layoutShort)
            mult *= 0.8;
        return Math.max(2, Math.round(basePx * mult));
    }

    function _applyPalette(p) {
        bg = p.bg;
        surface = p.surface;
        elevated = p.elevated;
        fg = p.fg;
        muted = p.muted;
        accent = p.accent;
        secondary = p.secondary;
        warning = p.warning;
        critical = p.critical;
        borderColor = alpha(accent, 0.5);
    }

    function refreshTheme() {
        if (root.themeMode === "system") {
            colorFile.reload();
        }
    }

    FileView {
        id: colorFile
        path: root.colorsPath
        blockLoading: true
        watchChanges: true
        onFileChanged: root.refreshTheme()
        onLoaded: {
            if (root.themeMode === "system") {
                root.applyTheme();
            }
        }
    }

    // Poll every 5s while following system theme so atomic renames (write + mv) are detected
    property bool pollEnabled: true
    onPollEnabledChanged: {
        if (pollEnabled) refreshTheme();
    }

    Timer {
        id: atomicPollTimer
        interval: 5000
        repeat: true
        running: root.themeMode === "system" && root.pollEnabled
        onTriggered: root.refreshTheme()
    }

    function applyTheme() {
        if (themeMode === "graphite") {
            _applyPalette(fallbackPalette);
            return;
        }

        // themeMode === "system": validate before applying; keep previous palette on partial/invalid writes
        var raw = (typeof colorFile.text === "function") ? colorFile.text() : String(colorFile.text || "");
        var res = ThemeLogic.evaluateThemeText(raw, root._lastAppliedRaw);
        if (!res.changed) {
            return;
        }
        if (res.valid && res.palette) {
            root._lastAppliedRaw = String(raw);
            root._hasAppliedSystemPalette = true;
            _applyPalette(res.palette);
            return;
        }

        if (!root._hasAppliedSystemPalette) {
            _applyPalette(fallbackPalette);
        }
    }

    onThemeModeChanged: {
        if (themeMode === "system") {
            _lastAppliedRaw = "";
            applyTheme();
            refreshTheme();
        } else {
            applyTheme();
        }
    }

    Component.onCompleted: applyTheme()
}
