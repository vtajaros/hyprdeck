pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "../theme"

Singleton {
    id: root

    readonly property string rootPath: Deck.env("ROOT") || (Quickshell.env("HOME") + "/Shared/Projects/hyprdeck")
    readonly property string wallpaperDirConfigPath: (Quickshell.env("HOME") || "/home/delata") + "/.config/hyprdeck/wallpaper-dir"
    readonly property bool debugMode: Deck.env("SETTINGS_DEBUG") === "1"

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
        stateProc.command = ["python3", "-m", "backend.cli", "settings", "themes", "state", "--json"];
        stateProc.running = true;
    }

    function setGtkTheme(name) {
        root.hasSessionChanges = true;
        _runOp(["python3", "-m", "backend.cli", "settings", "themes", "gtk", String(name), "--json"]);
    }

    function setIconTheme(name) {
        root.hasSessionChanges = true;
        _runOp(["python3", "-m", "backend.cli", "settings", "themes", "icons", String(name), "--json"]);
    }

    function setCursor(name, size) {
        root.hasSessionChanges = true;
        var cmd = ["python3", "-m", "backend.cli", "settings", "themes", "cursor", String(name)];
        if (size !== undefined && size !== null) {
            cmd.push(String(Math.round(Number(size))));
        }
        cmd.push("--json");
        _runOp(cmd);
    }

    function setQt(style, iconTheme, colorSchemePath) {
        root.hasSessionChanges = true;
        var cmd = ["python3", "-m", "backend.cli", "settings", "themes", "qt"];
        if (style) cmd.push("--style", String(style));
        if (iconTheme) cmd.push("--icons", String(iconTheme));
        if (colorSchemePath) cmd.push("--colors", String(colorSchemePath));
        cmd.push("--json");
        _runOp(cmd);
    }

    function openWallpaperPicker() {
        _runOp(["python3", "-m", "backend.cli", "settings", "themes", "wallpaper", "open", "--json"]);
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
        root.error = "";
        root.busy = true;
        wallDirSaveProc.targetDir = trimmed;
        wallDirSaveProc.running = true;
    }

    Component.onCompleted: _loadWallpaperDir()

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
            "python3", "-c",
            "import json, os, sys\n" +
            "cfg_p, raw_d = sys.argv[1:3]\n" +
            "d = os.path.abspath(os.path.expanduser(raw_d.strip()))\n" +
            "if not os.path.isdir(d):\n" +
            "    print(json.dumps({'ok': False, 'error': 'Directory not found: ' + d}))\n" +
            "    sys.exit(0)\n" +
            "os.makedirs(os.path.dirname(cfg_p), exist_ok=True)\n" +
            "tmp = cfg_p + '.tmp'\n" +
            "with open(tmp, 'w', encoding='utf-8') as f: f.write(d + '\\n')\n" +
            "os.replace(tmp, cfg_p)\n" +
            "print(json.dumps({'ok': True, 'dir': d}))\n",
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
                    root.error = res.error || "Failed to update wallpaper directory.";
                    return;
                }
                root.wallpaperDir = String(res.dir || wallDirSaveProc.targetDir);
                root.statusMessage = "Updated wallpaper source directory.";
                var script = (Quickshell.env("HOME") || "/home/delata") + "/.config/quickshell/wallpaper-carousel/get-wallpapers.py";
                Quickshell.execDetached(["python3", script]);
            } catch (e) {
                root.error = (wallDirErr.text || "").trim() || ("Failed to update wallpaper directory: " + e.message);
            }
        }
    }

    function revertToPrevious() {
        var snap = root._initialSnapshot;
        if (!snap) return;
        var queue = [];
        var curGtk = root.gtk.gsettings_theme || root.gtk.gtk3_theme || "";
        if (snap.gtk && snap.gtk !== curGtk) {
            queue.push(["python3", "-m", "backend.cli", "settings", "themes", "gtk", String(snap.gtk), "--json"]);
        }
        var curIcons = root.icons.gsettings_theme || root.icons.gtk3_theme || "";
        if (snap.icons && snap.icons !== curIcons) {
            queue.push(["python3", "-m", "backend.cli", "settings", "themes", "icons", String(snap.icons), "--json"]);
        }
        var curCursor = root.cursor.gsettings_theme || root.cursor.gtk4_theme || "Pop";
        var curCursorSize = Number(root.cursor.size || 24);
        if (snap.cursor && (snap.cursor !== curCursor || Number(snap.cursorSize || 24) !== curCursorSize)) {
            var cCmd = ["python3", "-m", "backend.cli", "settings", "themes", "cursor", String(snap.cursor)];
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
            var qCmd = ["python3", "-m", "backend.cli", "settings", "themes", "qt"];
            if (snap.qtStyle) qCmd.push("--style", String(snap.qtStyle));
            if (snap.qtIcons) qCmd.push("--icons", String(snap.qtIcons));
            if (snap.qtColors) qCmd.push("--colors", String(snap.qtColors));
            if (qCmd.length > 5) {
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
