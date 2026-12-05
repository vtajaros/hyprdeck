pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "../theme"

Singleton {
    id: root

    readonly property string homeDir: Quickshell.env("HOME") || "/home/delata"
    readonly property string qsDataDir: homeDir + "/.config/quickshell/data"
    readonly property string qsSettingsPath: qsDataDir + "/quickshell-settings.json"
    readonly property string profilesPath: qsDataDir + "/quickshell-profiles.json"
    readonly property string calSettingsPath: qsDataDir + "/calendar-settings.json"
    readonly property string cavaSettingsPath: qsDataDir + "/cava-settings.json"

    readonly property var defaultConfig: ({
        preset: "default",
        barPosition: "top",
        barStyle: "floating",
        barHeight: 38,
        barEdgeMargin: 8,
        barSideMargin: 14,
        barRadius: 10,
        barConcaveCorners: false,
        screenFrame: false,
        screenFrameThickness: 10,
        barBorderWidth: 2,
        barShadow: true,
        barShadowRange: 18,
        barOpacity: 0.88,
        barFontSize: 13,
        popupRadius: 10,
        popupFuse: true,

        showWorkspaces: true,
        workspaceStyle: "numbers",
        workspaceCount: 5,
        workspaceShowEmpty: true,
        workspaceRadius: 6,

        showClock: true,
        clockTimeFormat: "24h",
        clockDateFormat: "ddd, MMM dd",
        showWeekNumbers: true,

        showMediaPill: true,
        mediaMarqueeWidth: 220,
        mediaArtRadius: 0,
        cardEnabled: true,
        barEnabled: true,
        barZone: "full",

        showTray: true,
        trayStyle: "tinted",
        trayIconSize: 18,
        traySpacing: 0,
        powerButtonStyle: "theme",

        clipboardPosition: "bottom-center",
        clipboardStyle: "morph",
        clipboardWidth: 440,
        clipboardHeight: 540,
        clipboardMaxItems: 50,

        notifOrigin: "bottom-left",
        notifOffsetX: 0,
        notifOffsetY: 60,
        notifFlushEdge: true,
        notifTimeout: 8,
        notifRadius: 8,
        notifFrameWidth: 2,
        notifTransparency: 8,
        notifWidth: 400,
        notifDrawerPosition: "bottom-left",
        notifDrawerStyle: "morph",
        notifDrawerWidth: 440,
        notifDrawerHeight: 540,
        notifMaxHistory: 50
    })

    readonly property var presets: ({
        "default": {
            preset: "default",
            barPosition: "top",
            barStyle: "floating",
            barHeight: 38,
            barEdgeMargin: 8,
            barSideMargin: 14,
            barRadius: 10,
            barConcaveCorners: false,
            barBorderWidth: 2,
            barShadow: true,
            barShadowRange: 18,
            barOpacity: 0.88,
            barFontSize: 13,
            popupRadius: 10,
            popupFuse: true,
            workspaceStyle: "numbers",
            workspaceRadius: 6,
            workspaceShowEmpty: true,
            trayStyle: "tinted",
            clipboardPosition: "bottom-center",
            clipboardStyle: "morph"
        },
        "caelestia": {
            preset: "caelestia",
            barPosition: "left",
            barStyle: "flush",
            barHeight: 42,
            barEdgeMargin: 0,
            barSideMargin: 0,
            barRadius: 12,
            barConcaveCorners: true,
            barBorderWidth: 1,
            barShadow: true,
            barShadowRange: 18,
            barOpacity: 0.96,
            barFontSize: 12,
            popupRadius: 14,
            popupFuse: true,
            workspaceStyle: "numbers",
            workspaceRadius: 8,
            workspaceShowEmpty: true,
            trayStyle: "monochrome",
            clipboardPosition: "bottom-center",
            clipboardStyle: "morph"
        },
        "omarchy": {
            preset: "omarchy",
            barPosition: "top",
            barStyle: "floating",
            barHeight: 32,
            barEdgeMargin: 6,
            barSideMargin: 10,
            barRadius: 6,
            barConcaveCorners: false,
            barBorderWidth: 1,
            barShadow: false,
            barShadowRange: 12,
            barOpacity: 0.92,
            barFontSize: 12,
            popupRadius: 8,
            popupFuse: false,
            workspaceStyle: "numbers",
            workspaceRadius: 6,
            workspaceShowEmpty: false,
            trayStyle: "monochrome",
            clipboardPosition: "bottom-right",
            clipboardStyle: "floating"
        },
        "ryoku": {
            preset: "ryoku",
            barPosition: "top",
            barStyle: "islands",
            barHeight: 38,
            barEdgeMargin: 8,
            barSideMargin: 14,
            barRadius: 16,
            barConcaveCorners: false,
            barBorderWidth: 2,
            barShadow: true,
            barShadowRange: 18,
            barOpacity: 0.86,
            barFontSize: 13,
            popupRadius: 14,
            popupFuse: false,
            workspaceStyle: "numbers",
            workspaceRadius: 10,
            workspaceShowEmpty: true,
            trayStyle: "tinted",
            clipboardPosition: "bottom-center",
            clipboardStyle: "floating"
        }
    })

    readonly property var _presetControlledKeys: [
        "barPosition", "barStyle", "barHeight", "barEdgeMargin", "barSideMargin",
        "barRadius", "barConcaveCorners", "barBorderWidth", "barShadow", "barShadowRange", "barOpacity", "barFontSize",
        "popupRadius", "popupFuse", "workspaceStyle", "workspaceRadius", "workspaceShowEmpty",
        "trayStyle", "clipboardPosition", "clipboardStyle"
    ]

    property var savedConfig: Object.assign({}, defaultConfig)
    property var draftConfig: Object.assign({}, defaultConfig)
    property var customProfiles: []
    property bool loading: false
    property bool busy: false
    property string error: ""
    property string statusMessage: ""
    property string activeProfileId: ""
    readonly property string effectiveActiveProfileId: (root.draftConfig && typeof root.draftConfig.preset === "string" && root.draftConfig.preset.indexOf("profile:") === 0)
        ? root.draftConfig.preset
        : root.activeProfileId
    readonly property string effectiveActiveProfileName: effectiveActiveProfileId !== "" ? profileNameForId(effectiveActiveProfileId) : ""
    readonly property bool hasActiveProfile: effectiveActiveProfileId !== "" && effectiveActiveProfileName !== ""
    property bool deleteConfirmOpen: false
    property string deleteTargetId: ""
    property string deleteTargetName: ""

    onDraftConfigChanged: {
        if (root.draftConfig && typeof root.draftConfig.preset === "string" && root.draftConfig.preset.indexOf("profile:") === 0) {
            root.activeProfileId = root.draftConfig.preset;
        }
    }

    property bool _pendingWrite: false
    property bool _pendingTestNotif: false
    property string _pendingAction: "" // "" | "save" | "discard" | "preview"
    property bool _hasPendingProfile: false
    property string _pendingProfilePayload: "[]"
    property string _pendingProfileStatus: ""

    readonly property bool hasUnsavedChanges: {
        var keys = Object.keys(root.defaultConfig);
        for (var i = 0; i < keys.length; i++) {
            var k = keys[i];
            if (!_valuesEqual(root.draftConfig[k], root.savedConfig[k])) return true;
        }
        return false;
    }

    Timer {
        id: statusClearTimer
        interval: 2600
        repeat: false
        onTriggered: root.statusMessage = ""
    }

    onStatusMessageChanged: {
        if (root.statusMessage.length > 0) statusClearTimer.restart();
        else statusClearTimer.stop();
    }

    Timer {
        id: previewWriteTimer
        interval: 60
        repeat: false
        onTriggered: root._flushWrite("preview")
    }

    function _clone(obj) {
        return Object.assign({}, obj || {});
    }

    function _valuesEqual(a, b) {
        if (a === b) return true;
        if (typeof a === "number" && typeof b === "number") return Math.abs(a - b) < 1e-5;
        return String(a) === String(b);
    }

    function getField(key) {
        if (root.draftConfig && root.draftConfig.hasOwnProperty(key)) return root.draftConfig[key];
        return root.defaultConfig[key];
    }

    function isFieldModified(key) {
        return !_valuesEqual(getField(key), root.savedConfig[key]);
    }

    function setField(key, value) {
        root.error = "";
        var next = _clone(root.draftConfig);
        next[key] = value;
        if (root._presetControlledKeys.indexOf(key) !== -1) {
            next.preset = "custom";
        }
        root.draftConfig = next;
        previewWriteTimer.restart();
    }

    function resetField(key) {
        root.error = "";
        var next = _clone(root.draftConfig);
        if (isFieldModified(key)) {
            next[key] = root.savedConfig[key];
        } else {
            next[key] = root.defaultConfig[key];
        }
        if (root._presetControlledKeys.indexOf(key) !== -1) {
            next.preset = "custom";
        }
        root.draftConfig = next;
        previewWriteTimer.restart();
    }

    function applyPreset(presetId) {
        var p = root.presets[presetId];
        if (!p) return;
        root.error = "";
        root.activeProfileId = "";
        var next = Object.assign(_clone(root.draftConfig), p);
        root.draftConfig = next;
        previewWriteTimer.restart();
    }

    function profileNameForId(profileId) {
        var list = Array.isArray(root.customProfiles) ? root.customProfiles : [];
        for (var i = 0; i < list.length; i++) {
            if (list[i] && list[i].id === profileId) return String(list[i].name || "");
        }
        return "";
    }

    function _startProfileWrite(payload, status) {
        if (profileProc.running) {
            root._hasPendingProfile = true;
            root._pendingProfilePayload = payload;
            root._pendingProfileStatus = status;
            return;
        }
        root._hasPendingProfile = false;
        profileProc.payload = payload;
        profileProc.pendingStatus = status;
        profileProc.running = true;
    }

    function saveProfile(rawName) {
        var name = String(rawName || "").trim();
        if (name.length === 0) return false;
        root.error = "";
        var slug = name.toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "");
        if (!slug) slug = "profile-" + Date.now();
        var pid = "profile:" + slug;

        var snap = _clone(root.draftConfig);
        snap.preset = pid;
        var appSnap = SettingsService.snapshotSection("appearance");
        var typoSnap = Deck.snapshotTypography();

        var nextList = [];
        var list = Array.isArray(root.customProfiles) ? root.customProfiles : [];
        var updated = false;
        var entry = {
            id: pid,
            name: name,
            config: snap,
            appearance: appSnap,
            typography: typoSnap,
            updatedAt: new Date().toISOString()
        };
        for (var i = 0; i < list.length; i++) {
            var item = list[i];
            if (item && item.id === pid) {
                nextList.push(entry);
                updated = true;
            } else if (item) {
                nextList.push(item);
            }
        }
        if (!updated) nextList.push(entry);

        root.customProfiles = nextList;
        root.activeProfileId = pid;
        var nextDraft = _clone(root.draftConfig);
        nextDraft.preset = pid;
        root.draftConfig = nextDraft;

        root._startProfileWrite(JSON.stringify(nextList), 'Saved profile "' + name + '" (Quickshell, Appearance & Fonts).');
        root.save();
        if (SettingsService.hasUnsavedChanges && SettingsService.includeInstalled) {
            SettingsService.save();
        }
        if (Deck.hasUnsavedTypography) {
            Deck.commitTypography();
        }
        return true;
    }

    function applyProfile(profileId) {
        var list = Array.isArray(root.customProfiles) ? root.customProfiles : [];
        var found = null;
        for (var i = 0; i < list.length; i++) {
            if (list[i] && list[i].id === profileId) {
                found = list[i];
                break;
            }
        }
        if (!found || !found.config) return;
        root.error = "";
        root.activeProfileId = found.id;
        var next = Object.assign(_clone(root.defaultConfig), found.config, { preset: found.id });
        root.draftConfig = next;
        previewWriteTimer.restart();
        if (found.appearance && typeof found.appearance === "object") {
            SettingsService.applySectionSnapshot("appearance", found.appearance);
        }
        if (found.typography && typeof found.typography === "object") {
            Deck.previewTypography(found.typography);
        }
        root.statusMessage = 'Loaded profile "' + found.name + '" (click Save to keep).';
    }

    function deleteProfile(profileId) {
        var list = Array.isArray(root.customProfiles) ? root.customProfiles : [];
        var nextList = [];
        var removedName = "";
        for (var i = 0; i < list.length; i++) {
            var item = list[i];
            if (item && item.id === profileId) {
                removedName = String(item.name || "");
            } else if (item) {
                nextList.push(item);
            }
        }
        root.customProfiles = nextList;
        if (root.activeProfileId === profileId) {
            root.activeProfileId = "";
        }
        if (root.draftConfig && root.draftConfig.preset === profileId) {
            var nextDraft = _clone(root.draftConfig);
            nextDraft.preset = "custom";
            root.draftConfig = nextDraft;
            previewWriteTimer.restart();
        }
        root._startProfileWrite(JSON.stringify(nextList), removedName ? ('Deleted profile "' + removedName + '".') : "Profile deleted.");
    }

    function requestDeleteActiveProfile() {
        if (!root.hasActiveProfile) return;
        root.deleteTargetId = root.effectiveActiveProfileId;
        root.deleteTargetName = root.effectiveActiveProfileName;
        root.deleteConfirmOpen = true;
    }

    function cancelDeleteProfile() {
        root.deleteConfirmOpen = false;
        root.deleteTargetId = "";
        root.deleteTargetName = "";
    }

    function confirmDeleteProfile() {
        var tid = root.deleteTargetId;
        root.deleteConfirmOpen = false;
        root.deleteTargetId = "";
        root.deleteTargetName = "";
        if (tid.length > 0) {
            root.deleteProfile(tid);
        }
    }

    function resetDefaults() {
        root.error = "";
        root.activeProfileId = "";
        root.draftConfig = _clone(root.defaultConfig);
        previewWriteTimer.restart();
    }

    function save() {
        previewWriteTimer.stop();
        root.error = "";
        root.busy = true;
        root._flushWrite("save");
    }

    function discard() {
        previewWriteTimer.stop();
        root.error = "";
        root.draftConfig = _clone(root.savedConfig);
        root._flushWrite("discard");
    }

    function _dispatchTestNotification() {
        Quickshell.execDetached([
            "notify-send",
            "-a", "HyprDeck",
            "Notification Preview",
            "Live preview of your notification corner, offset, radius, and timeout."
        ]);
    }

    function sendTestNotification() {
        if (previewWriteTimer.running || writeProc.running) {
            previewWriteTimer.stop();
            root._pendingTestNotif = true;
            root._flushWrite(root._pendingAction || "preview");
            return;
        }
        root._dispatchTestNotification();
    }

    function reload() {
        if (loadProc.running) return;
        root.error = "";
        root.loading = true;
        loadProc.running = true;
    }

    function _flushWrite(action) {
        if (writeProc.running) {
            root._pendingWrite = true;
            if (root._pendingAction !== "save" || action === "discard" || action === "save") {
                root._pendingAction = action;
            }
            return;
        }
        root._pendingWrite = false;
        root._pendingAction = "";
        writeProc.payload = JSON.stringify(root.draftConfig);
        writeProc.actionTag = action;
        writeProc.running = true;
    }

    Process {
        id: loadProc
        command: [
            "python3", "-c",
            "import json, os, sys\n" +
            "qs_p, cal_p, cava_p, prof_p, defs_raw = sys.argv[1:6]\n" +
            "cfg = json.loads(defs_raw)\n" +
            "def read_json(p):\n" +
            "    if not os.path.isfile(p): return {}\n" +
            "    try:\n" +
            "        with open(p, 'r', encoding='utf-8') as f: d = json.load(f)\n" +
            "        return d if isinstance(d, dict) else {}\n" +
            "    except Exception: return {}\n" +
            "qs = read_json(qs_p)\n" +
            "for k in list(cfg.keys()):\n" +
            "    if k in qs and k not in ('clockTimeFormat','clockDateFormat','showWeekNumbers','cardEnabled','barEnabled','barZone'):\n" +
            "        cfg[k] = qs[k]\n" +
            "cal = read_json(cal_p)\n" +
            "if 'clockTimeFormat' in cal: cfg['clockTimeFormat'] = cal['clockTimeFormat']\n" +
            "if 'clockDateFormat' in cal: cfg['clockDateFormat'] = ('none' if cal['clockDateFormat'] == '' else cal['clockDateFormat'])\n" +
            "if 'showWeekNumbers' in cal: cfg['showWeekNumbers'] = bool(cal['showWeekNumbers'])\n" +
            "cava = read_json(cava_p)\n" +
            "if 'cardEnabled' in cava: cfg['cardEnabled'] = bool(cava['cardEnabled'])\n" +
            "if 'barEnabled' in cava: cfg['barEnabled'] = bool(cava['barEnabled'])\n" +
            "if 'barZone' in cava: cfg['barZone'] = cava['barZone']\n" +
            "profiles = []\n" +
            "if os.path.isfile(prof_p):\n" +
            "    try:\n" +
            "        with open(prof_p, 'r', encoding='utf-8') as f: raw_p = json.load(f)\n" +
            "        if isinstance(raw_p, list):\n" +
            "            profiles = [p for p in raw_p if isinstance(p, dict) and p.get('id') and p.get('name') and isinstance(p.get('config'), dict)]\n" +
            "    except Exception: profiles = []\n" +
            "print(json.dumps({'config': cfg, 'profiles': profiles}, ensure_ascii=False))\n",
            root.qsSettingsPath,
            root.calSettingsPath,
            root.cavaSettingsPath,
            root.profilesPath,
            JSON.stringify(root.defaultConfig)
        ]
        stdout: StdioCollector { id: loadOut; waitForEnd: true }
        stderr: StdioCollector { id: loadErr; waitForEnd: true }
        onExited: (code, status) => {
            root.loading = false;
            if (code !== 0) {
                root.error = (loadErr.text || "").trim() || ("Failed to load Quickshell settings (exit " + code + ").");
                return;
            }
            try {
                var parsed = JSON.parse(String(loadOut.text || "{}").trim() || "{}");
                var cfgObj = (parsed && parsed.config && typeof parsed.config === "object") ? parsed.config : parsed;
                var merged = Object.assign({}, root.defaultConfig, cfgObj);
                root.savedConfig = merged;
                root.draftConfig = Object.assign({}, merged);
                root.customProfiles = Array.isArray(parsed && parsed.profiles) ? parsed.profiles : [];
            } catch (e) {
                root.error = "Failed to load Quickshell settings: " + e.message;
            }
        }
    }

    Process {
        id: profileProc
        property string payload: "[]"
        property string pendingStatus: ""
        command: [
            "python3", "-c",
            "import json, os, sys\n" +
            "prof_p, raw = sys.argv[1:3]\n" +
            "data = json.loads(raw)\n" +
            "os.makedirs(os.path.dirname(prof_p), exist_ok=True)\n" +
            "tmp = prof_p + '.tmp'\n" +
            "with open(tmp, 'w', encoding='utf-8') as f: json.dump(data, f, indent=2, ensure_ascii=False); f.write('\\n')\n" +
            "os.replace(tmp, prof_p)\n",
            root.profilesPath,
            profileProc.payload
        ]
        stderr: StdioCollector { id: profErr; waitForEnd: true }
        onExited: (code, status) => {
            if (code !== 0) {
                root.error = (profErr.text || "").trim() || "Failed to save profiles.";
            } else if (profileProc.pendingStatus.length > 0) {
                root.statusMessage = profileProc.pendingStatus;
            }
            if (root._hasPendingProfile) {
                var nextPayload = root._pendingProfilePayload;
                var nextStatus = root._pendingProfileStatus;
                root._hasPendingProfile = false;
                root._startProfileWrite(nextPayload, nextStatus);
            }
        }
    }

    Process {
        id: writeProc
        property string payload: "{}"
        property string actionTag: "preview"
        command: [
            "python3", "-c",
            "import json, os, sys\n" +
            "qs_p, cal_p, cava_p, payload_raw = sys.argv[1:5]\n" +
            "cfg = json.loads(payload_raw)\n" +
            "def atomic_json(p, obj):\n" +
            "    os.makedirs(os.path.dirname(p), exist_ok=True)\n" +
            "    tmp = p + '.tmp'\n" +
            "    with open(tmp, 'w', encoding='utf-8') as f: json.dump(obj, f, indent=2, ensure_ascii=False); f.write('\\n')\n" +
            "    os.replace(tmp, p)\n" +
            "def read_json(p):\n" +
            "    if not os.path.isfile(p): return {}\n" +
            "    try:\n" +
            "        with open(p, 'r', encoding='utf-8') as f: d = json.load(f)\n" +
            "        return d if isinstance(d, dict) else {}\n" +
            "    except Exception: return {}\n" +
            "qs_keys = ['preset','barPosition','barStyle','barHeight','barEdgeMargin','barSideMargin','barRadius','barConcaveCorners','screenFrame','screenFrameThickness','barBorderWidth','barShadow','barShadowRange','barOpacity','barFontSize','popupRadius','popupFuse','showWorkspaces','workspaceStyle','workspaceCount','workspaceShowEmpty','workspaceRadius','showClock','showMediaPill','mediaMarqueeWidth','mediaArtRadius','showTray','trayStyle','trayIconSize','traySpacing','powerButtonStyle','clipboardPosition','clipboardStyle','clipboardWidth','clipboardHeight','clipboardMaxItems','notifOrigin','notifOffsetX','notifOffsetY','notifFlushEdge','notifTimeout','notifRadius','notifFrameWidth','notifTransparency','notifWidth','notifDrawerPosition','notifDrawerStyle','notifDrawerWidth','notifDrawerHeight','notifMaxHistory']\n" +
            "qs_obj = {k: cfg[k] for k in qs_keys if k in cfg}\n" +
            "atomic_json(qs_p, qs_obj)\n" +
            "cal_obj = read_json(cal_p)\n" +
            "cal_obj['clockTimeFormat'] = cfg.get('clockTimeFormat', '24h')\n" +
            "df = cfg.get('clockDateFormat', 'ddd, MMM dd')\n" +
            "cal_obj['clockDateFormat'] = ('' if df == 'none' else df)\n" +
            "cal_obj['showWeekNumbers'] = bool(cfg.get('showWeekNumbers', True))\n" +
            "atomic_json(cal_p, cal_obj)\n" +
            "cava_obj = read_json(cava_p)\n" +
            "cava_obj['cardEnabled'] = bool(cfg.get('cardEnabled', True))\n" +
            "cava_obj['barEnabled'] = bool(cfg.get('barEnabled', True))\n" +
            "cava_obj['barZone'] = cfg.get('barZone', 'full')\n" +
            "atomic_json(cava_p, cava_obj)\n",
            root.qsSettingsPath,
            root.calSettingsPath,
            root.cavaSettingsPath,
            writeProc.payload
        ]
        stderr: StdioCollector { id: writeErr; waitForEnd: true }
        onExited: (code, status) => {
            if (code !== 0) {
                root.error = (writeErr.text || "").trim() || "Failed to write Quickshell settings.";
            } else if (writeProc.actionTag === "save") {
                root.savedConfig = _clone(root.draftConfig);
                root.statusMessage = "Quickshell settings saved.";
            }
            if (root._pendingWrite) {
                root._flushWrite(root._pendingAction || "preview");
            } else {
                root.busy = false;
                if (root._pendingTestNotif) {
                    root._pendingTestNotif = false;
                    root._dispatchTestNotification();
                }
            }
        }
    }
}
