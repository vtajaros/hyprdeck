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

    // Platform paths (single source of truth; isolates Quickshell.env for future native Qt6 migration)
    readonly property string homeDir: Quickshell.env("HOME") || (Quickshell.env("USER") ? ("/home/" + Quickshell.env("USER")) : "")
    readonly property string configDir: Quickshell.env("XDG_CONFIG_HOME") || (homeDir + "/.config")
    readonly property string cacheDir: Quickshell.env("XDG_CACHE_HOME") || (homeDir + "/.cache")
    readonly property string rootPath: env("ROOT") || (homeDir + "/Shared/Projects/hyprdeck")

    // Overridable colors.json path for isolated tests
    readonly property string colorsPath: env("THEME_COLORS_PATH")
        || (configDir + "/quickshell/theme/colors.json")
    readonly property string _scriptsDir: configDir + "/quickshell/scripts"
    readonly property string helperBin: env("HELPER_BIN") || (_scriptsDir + "/hyprdeck-qs-helper")
    readonly property string cliBin: env("CLI_BIN") || (_scriptsDir + "/hyprdeck-cli")

    function execDetached(cmd) {
        Quickshell.execDetached(cmd);
    }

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
    readonly property string defaultFontFamily: "JetBrainsMono Nerd Font"
    readonly property string iconFontFamily: "JetBrainsMono Nerd Font"
    readonly property int defaultBaseFontSize: 13
    readonly property int defaultHeadingFontSize: 18
    readonly property int defaultSmallFontSize: 11
    readonly property int defaultMonoFontSize: 12
    readonly property int minBaseFontSize: 10
    readonly property int maxBaseFontSize: 18
    property string fontFamily: defaultFontFamily
    property int baseFontSize: defaultBaseFontSize
    property string headingFontFamily: defaultFontFamily
    property int headingFontSize: defaultHeadingFontSize
    property string smallFontFamily: defaultFontFamily
    property int smallFontSize: defaultSmallFontSize
    property string monoFontFamily: defaultFontFamily
    property int monoFontSize: defaultMonoFontSize
    readonly property int fontSize: baseFontSize
    readonly property int fontSizeSmall: smallFontSize
    readonly property int fontSizeMedium: baseFontSize + 1
    readonly property int fontSizeLarge: baseFontSize + 2
    readonly property int fontSizeTitle: headingFontSize
    readonly property int sectionTitleFontSize: Math.max(12, headingFontSize - 4)
    readonly property real fontScale: baseFontSize / defaultBaseFontSize
    readonly property bool isTypographyDefault: fontFamily === defaultFontFamily
        && baseFontSize === defaultBaseFontSize
        && headingFontFamily === defaultFontFamily
        && headingFontSize === defaultHeadingFontSize
        && smallFontFamily === defaultFontFamily
        && smallFontSize === defaultSmallFontSize
        && monoFontFamily === defaultFontFamily
        && monoFontSize === defaultMonoFontSize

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

    // Typography & persistent UI settings
    readonly property var fontFamilies: [fontFamily, iconFontFamily, "monospace"]
    readonly property string uiSettingsPath: env("UI_SETTINGS_PATH")
        || (configDir + "/hyprdeck/ui-settings.json")
    property string _lastAppliedUiSettingsRaw: ""
    property bool _pendingUiSave: false
    readonly property bool typographySaving: uiSaveDebounce.running || uiSaveProc.running
    property bool hasUnsavedTypography: false
    property var _typographyBackup: null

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

    Component.onCompleted: {
        applyTheme();
        _loadUiSettings();
    }

    FileView {
        id: uiSettingsFile
        path: root.uiSettingsPath
        blockLoading: true
        watchChanges: true
        printErrors: false
        onFileChanged: uiSettingsFile.reload()
        onLoaded: root._loadUiSettings()
    }

    Timer {
        id: uiSaveDebounce
        interval: 120
        repeat: false
        onTriggered: root._flushUiSettingsSave()
    }

    Process {
        id: uiSaveProc
        property string payload: "{}"
        command: [
            root.helperBin,
            "atomic-write",
            "--content",
            uiSaveProc.payload,
            root.uiSettingsPath
        ]
        onExited: function(code, status) {
            if (root._pendingUiSave) {
                root._pendingUiSave = false;
                root._flushUiSettingsSave();
            }
        }
    }

    function snapshotTypography() {
        return {
            fontFamily: root.fontFamily,
            baseFontSize: root.baseFontSize,
            headingFontFamily: root.headingFontFamily,
            headingFontSize: root.headingFontSize,
            smallFontFamily: root.smallFontFamily,
            smallFontSize: root.smallFontSize,
            monoFontFamily: root.monoFontFamily,
            monoFontSize: root.monoFontSize
        };
    }

    function _applyTypographyObject(obj) {
        if (!obj || typeof obj !== "object") return;
        var fam = (typeof obj.fontFamily === "string" && obj.fontFamily.trim().length > 0)
            ? obj.fontFamily.trim() : root.defaultFontFamily;
        var baseSz = ThemeLogic.clampBaseFontSize(obj.baseFontSize, root.defaultBaseFontSize);
        root.fontFamily = fam;
        root.baseFontSize = baseSz;
        root.headingFontFamily = (typeof obj.headingFontFamily === "string" && obj.headingFontFamily.trim().length > 0)
            ? obj.headingFontFamily.trim() : fam;
        root.headingFontSize = ThemeLogic.clampFontSize(obj.headingFontSize, 12, 26, baseSz + 5);
        root.smallFontFamily = (typeof obj.smallFontFamily === "string" && obj.smallFontFamily.trim().length > 0)
            ? obj.smallFontFamily.trim() : fam;
        root.smallFontSize = ThemeLogic.clampFontSize(obj.smallFontSize, 9, 16, Math.max(9, baseSz - 2));
        root.monoFontFamily = (typeof obj.monoFontFamily === "string" && obj.monoFontFamily.trim().length > 0)
            ? obj.monoFontFamily.trim() : root.defaultFontFamily;
        root.monoFontSize = ThemeLogic.clampFontSize(obj.monoFontSize, 9, 18, Math.max(9, baseSz - 1));
    }

    function _loadUiSettings() {
        var raw = (typeof uiSettingsFile.text === "function")
            ? uiSettingsFile.text()
            : String(uiSettingsFile.text || "");
        var res = ThemeLogic.evaluateUiSettingsText(
            raw,
            root._lastAppliedUiSettingsRaw,
            root.defaultFontFamily,
            root.defaultBaseFontSize
        );
        if (!res.changed || !res.valid || !res.settings) {
            return;
        }
        root._lastAppliedUiSettingsRaw = String(raw);
        root._applyTypographyObject(res.settings);
    }

    function _flushUiSettingsSave() {
        if (uiSaveProc.running) {
            root._pendingUiSave = true;
            return;
        }
        root._pendingUiSave = false;
        var payload = JSON.stringify(root.snapshotTypography(), null, 2) + "\n";
        root._lastAppliedUiSettingsRaw = payload;
        uiSaveProc.payload = payload;
        uiSaveProc.running = true;
    }

    function setFontFamily(family) {
        var trimmed = String(family || "").trim();
        if (trimmed.length === 0) return;
        root.fontFamily = trimmed;
        root._typographyBackup = null;
        root.hasUnsavedTypography = false;
        uiSaveDebounce.restart();
    }

    function setBaseFontSize(px) {
        root.baseFontSize = ThemeLogic.clampBaseFontSize(px, root.defaultBaseFontSize);
        root._typographyBackup = null;
        root.hasUnsavedTypography = false;
        uiSaveDebounce.restart();
    }

    function setRoleFont(role, family, px) {
        var trimmed = String(family || "").trim();
        if (role === "general") {
            if (trimmed.length > 0) root.fontFamily = trimmed;
            if (px !== undefined && px !== null) {
                root.baseFontSize = ThemeLogic.clampFontSize(px, 10, 18, root.baseFontSize);
            }
        } else if (role === "heading") {
            if (trimmed.length > 0) root.headingFontFamily = trimmed;
            if (px !== undefined && px !== null) {
                root.headingFontSize = ThemeLogic.clampFontSize(px, 12, 26, root.headingFontSize);
            }
        } else if (role === "small") {
            if (trimmed.length > 0) root.smallFontFamily = trimmed;
            if (px !== undefined && px !== null) {
                root.smallFontSize = ThemeLogic.clampFontSize(px, 9, 16, root.smallFontSize);
            }
        } else if (role === "mono") {
            if (trimmed.length > 0) root.monoFontFamily = trimmed;
            if (px !== undefined && px !== null) {
                root.monoFontSize = ThemeLogic.clampFontSize(px, 9, 18, root.monoFontSize);
            }
        }
        root._typographyBackup = null;
        root.hasUnsavedTypography = false;
        uiSaveDebounce.restart();
    }

    function setAllFonts(family, basePx) {
        var trimmed = String(family || "").trim();
        if (trimmed.length > 0) {
            root.fontFamily = trimmed;
            root.headingFontFamily = trimmed;
            root.smallFontFamily = trimmed;
            root.monoFontFamily = trimmed;
        }
        if (basePx !== undefined && basePx !== null) {
            var b = ThemeLogic.clampBaseFontSize(basePx, root.defaultBaseFontSize);
            root.baseFontSize = b;
            root.headingFontSize = ThemeLogic.clampFontSize(b + 5, 12, 26, root.defaultHeadingFontSize);
            root.smallFontSize = ThemeLogic.clampFontSize(b - 2, 9, 16, root.defaultSmallFontSize);
            root.monoFontSize = ThemeLogic.clampFontSize(b - 1, 9, 18, root.defaultMonoFontSize);
        }
        root._typographyBackup = null;
        root.hasUnsavedTypography = false;
        uiSaveDebounce.restart();
    }

    function resetTypography() {
        root.fontFamily = root.defaultFontFamily;
        root.baseFontSize = root.defaultBaseFontSize;
        root.headingFontFamily = root.defaultFontFamily;
        root.headingFontSize = root.defaultHeadingFontSize;
        root.smallFontFamily = root.defaultFontFamily;
        root.smallFontSize = root.defaultSmallFontSize;
        root.monoFontFamily = root.defaultFontFamily;
        root.monoFontSize = root.defaultMonoFontSize;
        root._typographyBackup = null;
        root.hasUnsavedTypography = false;
        uiSaveDebounce.restart();
    }

    function previewTypography(typoObj) {
        if (!typoObj || typeof typoObj !== "object") return;
        if (!root.hasUnsavedTypography) {
            root._typographyBackup = root.snapshotTypography();
        }
        root._applyTypographyObject(typoObj);
        root.hasUnsavedTypography = true;
    }

    function commitTypography() {
        root._typographyBackup = null;
        root.hasUnsavedTypography = false;
        uiSaveDebounce.stop();
        root._flushUiSettingsSave();
    }

    function discardTypography() {
        if (root._typographyBackup) {
            root._applyTypographyObject(root._typographyBackup);
        }
        root._typographyBackup = null;
        root.hasUnsavedTypography = false;
    }
}
