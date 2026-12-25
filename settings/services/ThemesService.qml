pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "../theme"

Singleton {
    id: root

    readonly property string rootPath: Deck.env("ROOT") || (Quickshell.env("HOME") + "/Shared/Projects/hyprdeck")
    readonly property string homeDir: Quickshell.env("HOME") || "/home/delata"
    readonly property string wallpaperDirConfigPath: homeDir + "/.config/hyprdeck/wallpaper-dir"
    readonly property string wallFxConfigPath: homeDir + "/.config/quickshell/data/wallpaper-fx-settings.json"
    readonly property string wallFxShaderUrl: "file://" + homeDir + "/.config/quickshell/shaders/wallpaper-fx.v17.frag.qsb"
    readonly property string wallpaperListPath: homeDir + "/.config/quickshell/wallpaper-carousel/wallpapers.json"
    readonly property bool debugMode: Deck.env("SETTINGS_DEBUG") === "1"

    readonly property var wallFxTransitions: [
        { id: "glitch",       kindIndex: 0, label: "Glitch Cut",     description: "Horizontal digital scanline slices with RGB split.",          dirCount: 4, scale: 1.0 },
        { id: "whip",         kindIndex: 1, label: "Whip Zoom",      description: "Kinetic radial motion-blur punch and snappy resolve.",        dirCount: 1, scale: 1.0 },
        { id: "disintegrate", kindIndex: 4, label: "Disintegrate",   description: "Cyber particle wind blowing old wallpaper into sparks.",      dirCount: 2, scale: 1.15 },
        { id: "hexgrid",      kindIndex: 5, label: "Hex Grid",       description: "Sci-fi hexagonal shield wave with cyan rim pulse.",           dirCount: 4, scale: 1.55 },
        { id: "shatter",      kindIndex: 6, label: "Bullet Shatter", description: "10-shot SMG bullet impacts and falling glass shards.",        dirCount: 4, scale: 1.85 },
        { id: "yamato",       kindIndex: 7, label: "Yamato Portal",  description: "Cross-slash tearing open a dark dimensional void.",           dirCount: 4, scale: 2.3875 }
    ]

    property bool wallFxEnabled: true
    property string wallFxMode: "random"
    property int wallFxDurationMs: 800
    property var wallFxEnabledList: ["glitch", "whip", "disintegrate", "hexgrid", "shatter", "yamato"]
    property string wallFxPreviewing: ""
    property bool _savingWallFx: false

    // In-app 2-way GPU preview state (never touches the real desktop wallpaper)
    property var _wallpaperList: []
    property string wallFxPreviewPhase: "idle"      // "idle" | "forward" | "hold" | "backward"
    property int wallFxPreviewKindIndex: 0
    property int wallFxPreviewDirIndex: 0
    property real wallFxPreviewT: 0.0
    property real _wallFxPreviewElapsedMs: 0.0
    property real _wallFxPreviewDurationMs: 800.0
    property string wallFxPreviewOldPath: ""
    property string wallFxPreviewNewPath: ""
    property string _wallFxPreviewOrigPath: ""
    property string _wallFxPreviewNextPath: ""

    property bool available: false
    property string wallpaperDir: "/mnt/BEWD/wallpaper bg/goated"
    property var wallpaper: ({ path: "", exists: false, source: "none" })
    property var gtk: ({ gsettings_theme: "", gtk3_theme: "", gtk4_theme: "", env_theme: null, effective_theme: "", installed: [] })
    property var icons: ({ gsettings_theme: "", gtk3_theme: "", gtk4_theme: "", qt6ct_theme: "", is_dynamic: false, installed: [] })
    property var cursor: ({ gsettings_theme: "", gtk3_theme: "", gtk4_theme: "", env_theme: null, size: 24, installed: [] })
    property var qt: ({ style: "", icon_theme: "", color_scheme_path: "", platform_theme_env: null, installed_styles: [], installed_color_schemes: [] })
    property string colorScheme: "prefer-dark"
    property var conflicts: []

    property bool loading: false
    property bool busy: false
    property string error: ""
    property string wallpaperDirError: ""
    property string statusMessage: ""
    property string warningMessage: ""
    property bool pollingEnabled: false

    // Session snapshot for "Revert to previous"
    property var _initialSnapshot: null
    property bool hasSessionChanges: false
    property var _opQueue: []
    property bool _revertingSession: false

    Timer {
        id: pollTimer
        interval: 1000
        repeat: true
        running: root.pollingEnabled && !root.busy && !stateProc.running
        onTriggered: root.reload(true)
    }

    function _applyState(data) {
        root.available = !!data.available;
        root.wallpaper = data.wallpaper || root.wallpaper;
        root.gtk = data.gtk || root.gtk;
        root.icons = data.icons || root.icons;
        root.cursor = data.cursor || root.cursor;
        root.qt = data.qt || root.qt;
        root.colorScheme = String(data.color_scheme || "prefer-dark");
        root.conflicts = data.conflicts || [];
        root.error = data.error ? String(data.error) : "";
        if (!root._initialSnapshot && root.available) {
            root._initialSnapshot = {
                gtk: root.gtk.gsettings_theme || root.gtk.gtk3_theme || "",
                icons: root.icons.gsettings_theme || root.icons.gtk3_theme || "",
                cursor: root.cursor.gsettings_theme || root.cursor.gtk4_theme || "Pop",
                cursorSize: Number(root.cursor.size || 24),
                qtStyle: root.qt.style || "",
                qtIcons: root.qt.icon_theme || "",
                qtColors: root.qt.color_scheme_path || ""
            };
        }
    }

    function reload(silent) {
        if (stateProc.running) return;
        if (!silent) {
            root.loading = true;
            root.error = "";
        }
        stateProc.command = [Deck.helperBin, "themes", "state"];
        stateProc.running = true;
    }

    function setGtkTheme(name) {
        root.hasSessionChanges = true;
        _runOp([Deck.cliBin, "settings", "themes", "gtk", String(name), "--json"]);
    }

    function setIconTheme(name) {
        root.hasSessionChanges = true;
        _runOp([Deck.cliBin, "settings", "themes", "icons", String(name), "--json"]);
    }

    function setCursor(name, size) {
        root.hasSessionChanges = true;
        var cmd = [Deck.cliBin, "settings", "themes", "cursor", String(name)];
        if (size !== undefined && size !== null) {
            cmd.push(String(Math.round(Number(size))));
        }
        cmd.push("--json");
        _runOp(cmd);
    }

    function setQt(style, iconTheme, colorSchemePath) {
        root.hasSessionChanges = true;
        var cmd = [Deck.cliBin, "settings", "themes", "qt"];
        if (style) cmd.push("--style", String(style));
        if (iconTheme) cmd.push("--icons", String(iconTheme));
        if (colorSchemePath) cmd.push("--colors", String(colorSchemePath));
        cmd.push("--json");
        _runOp(cmd);
    }

    function openWallpaperPicker() {
        _runOp([Deck.helperBin, "themes", "wallpaper-open"]);
    }

    function _loadWallpaperDir() {
        var raw = (typeof wallDirFile.text === "function")
            ? wallDirFile.text()
            : String(wallDirFile.text || "");
        var line = String(raw || "").split(/\r?\n/)[0].trim();
        if (line.length > 0) {
            root.wallpaperDir = line;
        }
    }

    function setWallpaperDir(rawPath) {
        var trimmed = String(rawPath || "").trim();
        if (trimmed.length === 0 || wallDirSaveProc.running) return;
        root.wallpaperDirError = "";
        root.busy = true;
        wallDirSaveProc.targetDir = trimmed;
        wallDirSaveProc.running = true;
    }

    function clearWallpaperDirError() {
        root.wallpaperDirError = "";
    }

    function openWallpaperFolder() {
        var dir = String(root.wallpaperDir || "").trim();
        if (dir.length === 0) return;
        Quickshell.execDetached(["xdg-open", dir]);
    }

    function openWallpaperImage() {
        var p = String((root.wallpaper && root.wallpaper.path) || "").trim();
        if (p.length === 0 || !root.wallpaper.exists) return;
        Quickshell.execDetached(["xdg-open", p]);
    }

    function revealWallpaperFile() {
        var p = String((root.wallpaper && root.wallpaper.path) || "").trim();
        if (p.length === 0) return;
        var idx = p.lastIndexOf("/");
        var parentDir = idx > 0 ? p.slice(0, idx) : "/";
        var fileUri = "file://" + p.split("/").map(function(seg) {
            return encodeURIComponent(seg).replace(/'/g, "%27");
        }).join("/");
        Quickshell.execDetached([
            "bash", "-c",
            "gdbus call --session --dest org.freedesktop.FileManager1 " +
            "--object-path /org/freedesktop/FileManager1 " +
            "--method org.freedesktop.FileManager1.ShowItems \"['$1']\" '' >/dev/null 2>&1 " +
            "|| xdg-open \"$2\"",
            "_", fileUri, parentDir
        ]);
    }

    function copyWallpaperPath() {
        var p = String((root.wallpaper && root.wallpaper.path) || "").trim();
        if (p.length === 0) return;
        Quickshell.execDetached(["bash", "-c", "printf '%s' \"$1\" | wl-copy", "_", p]);
    }

    property bool pickingFolder: false

    // Dynamic (wallpaper-accent) icon themes: single-accent themes only
    property var dynamicCandidates: []
    readonly property string _dynScript: String(Qt.resolvedUrl("../scripts/icons_dynamic.py")).replace("file://", "")

    function refreshDynamicCandidates() {
        dynListProc.running = false;
        dynListProc.running = true;
    }

    function setDynamicIcons(name, on) {
        if (dynOpProc.running) return;
        root.busy = true;
        dynOpProc.command = ["python3", root._dynScript, on ? "add" : "remove", String(name)];
        dynOpProc.running = true;
    }

    Process {
        id: dynListProc
        command: ["python3", root._dynScript, "list", "--json"]
        stdout: StdioCollector { id: dynListOut; waitForEnd: true }
        onExited: {
            try { root.dynamicCandidates = JSON.parse((dynListOut.text || "").trim() || "[]"); }
            catch (e) { root.dynamicCandidates = []; }
        }
    }

    Process {
        id: dynOpProc
        stderr: StdioCollector { id: dynOpErr; waitForEnd: true }
        onExited: (code, status) => {
            root.busy = false;
            if (code !== 0) root.error = (dynOpErr.text || "").trim() || "Could not update dynamic icon theme.";
            else root.statusMessage = "Dynamic icon themes updated.";
            root.refreshDynamicCandidates();
            root.reload(true);
        }
    }

    // Theme previews (sample icons / cursor renders)
    property var iconPreview: []
    property var cursorPreview: []
    readonly property string _previewScript: String(Qt.resolvedUrl("../scripts/theme_preview.py")).replace("file://", "")
    readonly property string _iconThemeName: String(icons.gsettings_theme || icons.gtk3_theme || "")
    readonly property string _cursorThemeName: String(cursor.gsettings_theme || "")
    readonly property int _cursorSizePx: Math.round(Number(cursor.size || 24))
    on_IconThemeNameChanged: refreshIconPreview()
    on_CursorThemeNameChanged: refreshCursorPreview()
    on_CursorSizePxChanged: refreshCursorPreview()

    function refreshIconPreview() {
        if (_iconThemeName.length === 0) { iconPreview = []; return; }
        iconPreviewProc.theme = _iconThemeName;
        iconPreviewProc.running = false;
        iconPreviewProc.running = true;
    }

    function refreshCursorPreview() {
        if (_cursorThemeName.length === 0) { cursorPreview = []; return; }
        cursorPreviewProc.theme = _cursorThemeName;
        cursorPreviewProc.size = _cursorSizePx;
        cursorPreviewProc.running = false;
        cursorPreviewProc.running = true;
    }

    Process {
        id: iconPreviewProc
        property string theme: ""
        command: ["python3", root._previewScript, "icons", iconPreviewProc.theme]
        stdout: StdioCollector { id: iconPreviewOut; waitForEnd: true }
        onExited: {
            try { root.iconPreview = JSON.parse((iconPreviewOut.text || "").trim() || "[]"); }
            catch (e) { root.iconPreview = []; }
        }
    }

    Process {
        id: cursorPreviewProc
        property string theme: ""
        property int size: 24
        command: ["python3", root._previewScript, "cursor", cursorPreviewProc.theme, String(cursorPreviewProc.size)]
        stdout: StdioCollector { id: cursorPreviewOut; waitForEnd: true }
        onExited: {
            try { root.cursorPreview = JSON.parse((cursorPreviewOut.text || "").trim() || "[]"); }
            catch (e) { root.cursorPreview = []; }
        }
    }

    function pickWallpaperFolder() {
        if (folderPickProc.running) return;
        root.pickingFolder = true;
        folderPickProc.running = true;
    }

    Process {
        id: folderPickProc
        command: ["zenity", "--file-selection", "--directory",
                  "--title=Select wallpaper folder",
                  "--filename=" + root.wallpaperDir + "/"]
        stdout: StdioCollector { id: folderPickOut; waitForEnd: true }
        onExited: (code, status) => {
            root.pickingFolder = false;
            var picked = (folderPickOut.text || "").trim();
            if (code === 0 && picked.length > 0) root.setWallpaperDir(picked);
        }
    }

    Component.onCompleted: { _loadWallpaperDir(); refreshDynamicCandidates(); }

    FileView {
        id: wallDirFile
        path: root.wallpaperDirConfigPath
        blockLoading: true
        watchChanges: true
        printErrors: false
        onFileChanged: wallDirFile.reload()
        onLoaded: root._loadWallpaperDir()
    }

    Process {
        id: wallDirSaveProc
        property string targetDir: ""
        command: [
            Deck.helperBin,
            "wallpapers",
            "set-dir",
            root.wallpaperDirConfigPath,
            wallDirSaveProc.targetDir
        ]
        stdout: StdioCollector { id: wallDirOut; waitForEnd: true }
        stderr: StdioCollector { id: wallDirErr; waitForEnd: true }
        onExited: (code, status) => {
            root.busy = false;
            try {
                var res = JSON.parse((wallDirOut.text || "").trim() || "{}");
                if (!res.ok) {
                    root.wallpaperDirError = res.error || "Failed to update wallpaper directory.";
                    return;
                }
                root.wallpaperDirError = "";
                root.wallpaperDir = String(res.dir || wallDirSaveProc.targetDir);
                root.statusMessage = "Updated wallpaper source directory.";
                Quickshell.execDetached([Deck.helperBin, "wallpapers"]);
            } catch (e) {
                root.wallpaperDirError = (wallDirErr.text || "").trim() || ("Failed to update wallpaper directory: " + e.message);
            }
        }
    }

    function revertToPrevious() {
        var snap = root._initialSnapshot;
        if (!snap) return;
        var queue = [];
        var curGtk = root.gtk.gsettings_theme || root.gtk.gtk3_theme || "";
        if (snap.gtk && snap.gtk !== curGtk) {
            queue.push([Deck.cliBin, "settings", "themes", "gtk", String(snap.gtk), "--json"]);
        }
        var curIcons = root.icons.gsettings_theme || root.icons.gtk3_theme || "";
        if (snap.icons && snap.icons !== curIcons) {
            queue.push([Deck.cliBin, "settings", "themes", "icons", String(snap.icons), "--json"]);
        }
        var curCursor = root.cursor.gsettings_theme || root.cursor.gtk4_theme || "Pop";
        var curCursorSize = Number(root.cursor.size || 24);
        if (snap.cursor && (snap.cursor !== curCursor || Number(snap.cursorSize || 24) !== curCursorSize)) {
            var cCmd = [Deck.cliBin, "settings", "themes", "cursor", String(snap.cursor)];
            if (snap.cursorSize !== undefined && snap.cursorSize !== null) {
                cCmd.push(String(Math.round(Number(snap.cursorSize))));
            }
            cCmd.push("--json");
            queue.push(cCmd);
        }
        var curQtStyle = root.qt.style || "";
        var curQtIcons = root.qt.icon_theme || "";
        var curQtColors = root.qt.color_scheme_path || "";
        if ((snap.qtStyle && snap.qtStyle !== curQtStyle)
                || (snap.qtIcons && snap.qtIcons !== curQtIcons)
                || (snap.qtColors && snap.qtColors !== curQtColors)) {
            var qCmd = [Deck.cliBin, "settings", "themes", "qt"];
            if (snap.qtStyle) qCmd.push("--style", String(snap.qtStyle));
            if (snap.qtIcons) qCmd.push("--icons", String(snap.qtIcons));
            if (snap.qtColors) qCmd.push("--colors", String(snap.qtColors));
            if (qCmd.length > 4) {
                qCmd.push("--json");
                queue.push(qCmd);
            }
        }
        root.hasSessionChanges = false;
        if (queue.length === 0) {
            root.statusMessage = "Already at initial session theme.";
            return;
        }
        root._revertingSession = true;
        root._opQueue = queue.slice(1);
        _runOp(queue[0]);
    }

    function _runOp(cmd) {
        root.busy = true;
        root.error = "";
        root.statusMessage = "";
        root.warningMessage = "";
        opProc.running = false;
        opProc.command = cmd;
        opProc.running = true;
    }

    Process {
        id: stateProc
        workingDirectory: root.rootPath
        stdout: StdioCollector {
            onStreamFinished: {
                root.loading = false;
                var txt = this.text || "";
                if (txt.trim().length === 0) {
                    root.available = false;
                    root.error = "Empty response from themes state probe.";
                    return;
                }
                try {
                    var data = JSON.parse(txt);
                    root._applyState(data);
                } catch (e) {
                    root.available = false;
                    root.error = "Failed to parse themes state JSON: " + e.message;
                }
            }
        }
        stderr: StdioCollector {
            onStreamFinished: {
                var errTxt = (this.text || "").trim();
                if (errTxt.length > 0 && root.error.length === 0 && !root.available) {
                    root.error = errTxt;
                }
            }
        }
        onExited: function(exitCode) {
            root.loading = false;
            if (exitCode !== 0 && root.error.length === 0) {
                root.available = false;
                root.error = "Themes probe exited with code " + exitCode;
            }
        }
    }

    function isWallFxTransitionEnabled(kindId) {
        return (root.wallFxEnabledList || []).indexOf(String(kindId || "")) !== -1;
    }

    function _allWallFxIds() {
        var out = [];
        for (var i = 0; i < root.wallFxTransitions.length; i++) {
            out.push(root.wallFxTransitions[i].id);
        }
        return out;
    }

    function _loadWallFxConfig() {
        var raw = (typeof wallFxFile.text === "function")
            ? wallFxFile.text()
            : String(wallFxFile.text || "");
        if (!raw || !raw.trim()) return;
        try {
            var d = JSON.parse(raw);
            if (!d || typeof d !== "object") return;
            if (typeof d.enabled === "boolean") root.wallFxEnabled = d.enabled;
            if (typeof d.transitionMode === "string" && d.transitionMode.length > 0) root.wallFxMode = d.transitionMode;
            if (typeof d.durationMs === "number") root.wallFxDurationMs = Math.round(d.durationMs);
            if (Array.isArray(d.enabledTransitions)) {
                var valid = root._allWallFxIds();
                var cleaned = [];
                for (var i = 0; i < d.enabledTransitions.length; i++) {
                    var k = String(d.enabledTransitions[i] || "");
                    if (valid.indexOf(k) !== -1 && cleaned.indexOf(k) === -1) cleaned.push(k);
                }
                root.wallFxEnabledList = cleaned;
            }
        } catch (e) {
            // Keep defaults if file is malformed
        }
    }

    function _saveWallFxConfig() {
        root._savingWallFx = true;
        var payload = {
            enabled: root.wallFxEnabled,
            transitionMode: root.wallFxMode || "random",
            durationMs: root.wallFxDurationMs || 800,
            enabledTransitions: root.wallFxEnabledList || []
        };
        wallFxFile.setText(JSON.stringify(payload, null, 2) + "\n");
        wallFxSaveCooldown.restart();
    }

    function setWallFxEnabled(en) {
        root.wallFxEnabled = !!en;
        root._saveWallFxConfig();
    }

    function toggleWallFxTransition(kindId) {
        var id = String(kindId || "");
        var cur = (root.wallFxEnabledList || []).slice();
        var idx = cur.indexOf(id);
        if (idx !== -1) {
            cur.splice(idx, 1);
        } else {
            cur.push(id);
        }
        root.wallFxEnabledList = cur;
        root._saveWallFxConfig();
    }

    function _loadWallpaperList() {
        var raw = (typeof wallpaperListFile.text === "function")
            ? wallpaperListFile.text()
            : String(wallpaperListFile.text || "");
        if (!raw || !raw.trim()) return;
        try {
            var parsed = JSON.parse(raw);
            if (Array.isArray(parsed)) root._wallpaperList = parsed;
        } catch (e) {}
    }

    function _pickNextWallpaper(curPath) {
        var list = root._wallpaperList || [];
        if (list.length === 0) return "";
        var idx = -1;
        for (var i = 0; i < list.length; i++) {
            if (list[i] && String(list[i].path || "") === curPath) {
                idx = i;
                break;
            }
        }
        if (idx >= 0 && list.length > 1) {
            return String(list[(idx + 1) % list.length].path || "");
        }
        for (var j = 0; j < list.length; j++) {
            var p = list[j] ? String(list[j].path || "") : "";
            if (p && p !== curPath) return p;
        }
        return "";
    }

    function stopWallFxPreview() {
        wallFxHoldTimer.stop();
        root.wallFxPreviewPhase = "idle";
        root.wallFxPreviewing = "";
        root.wallFxPreviewT = 0.0;
        root._wallFxPreviewElapsedMs = 0.0;
    }

    function previewWallFxTransition(kindId) {
        var id = String(kindId || "");
        var cur = root.wallpaper && root.wallpaper.path ? String(root.wallpaper.path) : "";
        var next = root._pickNextWallpaper(cur);
        if (!id || !cur || !next) return;

        var kIdx = -1;
        var item = null;
        for (var i = 0; i < root.wallFxTransitions.length; i++) {
            if (root.wallFxTransitions[i].id === id) {
                kIdx = i;
                item = root.wallFxTransitions[i];
                break;
            }
        }
        if (kIdx < 0 || !item) return;

        wallFxHoldTimer.stop();
        root.wallFxPreviewing = id;
        root.wallFxPreviewKindIndex = (item.kindIndex !== undefined) ? item.kindIndex : kIdx;
        root.wallFxPreviewDirIndex = Math.floor(Math.random() * (item.dirCount || 1));
        root._wallFxPreviewDurationMs = Math.round(Math.max(150, root.wallFxDurationMs || 800) * (item.scale || 1.0));
        root._wallFxPreviewOrigPath = cur;
        root._wallFxPreviewNextPath = next;
        root.wallFxPreviewOldPath = cur;
        root.wallFxPreviewNewPath = next;
        root._wallFxPreviewElapsedMs = 0.0;
        root.wallFxPreviewT = 0.0;
        root.wallFxPreviewPhase = "forward";
    }

    Timer {
        id: wallFxSaveCooldown
        interval: 250
        repeat: false
        onTriggered: root._savingWallFx = false
    }

    Timer {
        id: wallFxHoldTimer
        interval: 1000
        repeat: false
        onTriggered: {
            if (root.wallFxPreviewPhase !== "hold") return;
            root._wallFxPreviewElapsedMs = 0.0;
            root.wallFxPreviewT = 0.0;
            root.wallFxPreviewPhase = "backward";
        }
    }

    FrameAnimation {
        running: root.wallFxPreviewPhase === "forward" || root.wallFxPreviewPhase === "backward"
        onTriggered: {
            var dtMs = Math.min(Math.max(frameTime * 1000.0, 1.0), 40.0);
            root._wallFxPreviewElapsedMs += dtMs;
            root.wallFxPreviewT = Math.min(1.0, root._wallFxPreviewElapsedMs / Math.max(150.0, root._wallFxPreviewDurationMs));
            if (root.wallFxPreviewT >= 1.0) {
                if (root.wallFxPreviewPhase === "forward") {
                    root.wallFxPreviewPhase = "hold";
                    wallFxHoldTimer.restart();
                } else {
                    root.stopWallFxPreview();
                }
            }
        }
    }

    FileView {
        id: wallpaperListFile
        path: root.wallpaperListPath
        blockLoading: true
        watchChanges: true
        onLoaded: root._loadWallpaperList()
        onFileChanged: wallpaperListFile.reload()
    }

    FileView {
        id: wallFxFile
        path: root.wallFxConfigPath
        blockLoading: true
        watchChanges: true
        atomicWrites: true
        onLoaded: root._loadWallFxConfig()
        onFileChanged: {
            if (!root._savingWallFx) {
                wallFxFile.reload();
            }
        }
    }

    Process {
        id: opProc
        workingDirectory: root.rootPath
        stdout: StdioCollector {
            onStreamFinished: {
                var txt = this.text || "";
                if (txt.trim().length === 0) {
                    if (root.error.length === 0) root.error = "Empty response from theme operation.";
                    return;
                }
                try {
                    var data = JSON.parse(txt);
                    if (data.ok) {
                        var scope = data.apply_scope ? (" (" + data.apply_scope + ")") : "";
                        root.statusMessage = root._revertingSession
                            ? "Reverted to initial session theme."
                            : ("Theme updated" + scope + ".");
                        root.warningMessage = data.warning ? String(data.warning) : "";
                        root.error = "";
                    } else {
                        root.error = String(data.error || "Theme operation failed.");
                    }
                } catch (e) {
                    root.error = "Failed to parse theme op response: " + e.message;
                }
            }
        }
        stderr: StdioCollector {
            onStreamFinished: {
                var errTxt = (this.text || "").trim();
                if (errTxt.length > 0 && root.error.length === 0) {
                    root.error = errTxt;
                }
            }
        }
        onExited: function(exitCode) {
            if (exitCode !== 0 && root.error.length === 0) {
                root.error = "Theme command exited with code " + exitCode;
            }
            if (root._opQueue.length > 0) {
                var nextCmd = root._opQueue.shift();
                opProc.command = nextCmd;
                opProc.running = true;
                return;
            }
            root._revertingSession = false;
            root.busy = false;
            root.reload(true);
        }
    }
}
