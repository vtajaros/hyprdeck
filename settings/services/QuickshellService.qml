pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "../theme"

Singleton {
    id: root

    readonly property string homeDir: Quickshell.env("HOME") || (Quickshell.env("USER") ? ("/home/" + Quickshell.env("USER")) : "")
    readonly property string qsDataDir: (Quickshell.env("XDG_CONFIG_HOME") || (homeDir + "/.config")) + "/quickshell/data"
    readonly property string qsSettingsPath: qsDataDir + "/quickshell-settings.json"
    readonly property string profilesPath: qsDataDir + "/quickshell-profiles.json"
    readonly property string calSettingsPath: qsDataDir + "/calendar-settings.json"
    readonly property string cavaSettingsPath: qsDataDir + "/cava-settings.json"

    readonly property var defaultConfig: ({
        preset: "default",
        barPosition: "top",
        barStyle: "floating",
        showArchLogo: true,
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
        workspaceWidth: 26,

        showClock: true,
        clockTimeFormat: "24h",
        clockDateFormat: "ddd, MMM dd",
        showWeekNumbers: true,
        calendarPopup12h: true,
        weatherLocation: "Imus, Cavite, Philippines",
        weatherLatitude: "14.4297",
        weatherLongitude: "120.9367",
        weatherTimezone: "Asia/Manila",
        weatherPollMinutes: 15,

        showMediaPill: true,
        mediaMarqueeWidth: 220,
        mediaArtRadius: 6,
        mediaControlStyle: "capsule",
        mediaShaderEffects: true,
        cardEnabled: true,
        cardStyle: "wave",
        cardAlign: "bottom",
        cardChannel: "stereo",
        cardReverse: false,
        cardInvert: false,
        cardSquareBars: false,
        cardBars: 40,
        cardOpacity: 0.24,
        cardSensitivity: 100,
        barEnabled: true,
        cavaBarStyle: "mirror",
        barAlign: "bottom",
        barZone: "full",
        barChannel: "stereo",
        barReverse: false,
        barInvert: false,
        barSquareBars: false,
        barBars: 72,
        cavaBarOpacity: 0.18,
        barLeftEnabled: true,
        barLeftStyle: "mirror",
        barLeftAlign: "bottom",
        barLeftChannel: "left",
        barLeftReverse: true,
        barLeftInvert: false,
        barLeftSquareBars: false,
        barLeftBars: 36,
        barLeftOpacity: 0.18,
        barRightEnabled: true,
        barRightStyle: "mirror",
        barRightAlign: "bottom",
        barRightChannel: "right",
        barRightReverse: false,
        barRightInvert: false,
        barRightSquareBars: false,
        barRightBars: 36,
        barRightOpacity: 0.18,
        allAudio: false,
        sensitivity: 100,
        smooth: true,
        framerate: 30,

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
        workspaceWidth: 26,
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
        workspaceWidth: 26,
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
    property string ytCacheSizeText: "0 B"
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

    function clearYtPreviewCache() {
        if (ytCacheClearProc.running) return;
        ytCacheClearProc.running = true;
    }

    function refreshYtCacheSize() {
        if (!ytCacheSizeProc.running) {
            ytCacheSizeProc.running = true;
        }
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
        refreshYtCacheSize();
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
        id: ytCacheClearProc
        readonly property string cacheDir: (Quickshell.env("XDG_CACHE_HOME") || (root.homeDir + "/.cache")) + "/quickshell/yt-previews"
        command: [
            "sh", "-c",
            "rm -f \"$1\"/*.webp \"$1\"/*.gif \"$1\"/*.skip \"$1\"/*.sec \"$1\"/*.lock 2>/dev/null || true",
            "sh", ytCacheClearProc.cacheDir
        ]
        onExited: {
            root.statusMessage = "YouTube preview cache cleared.";
            root.refreshYtCacheSize();
        }
    }

    Process {
        id: ytCacheSizeProc
        readonly property string cacheDir: (Quickshell.env("XDG_CACHE_HOME") || (root.homeDir + "/.cache")) + "/quickshell/yt-previews"
        readonly property string pinManifest: (Quickshell.env("XDG_CONFIG_HOME") || (root.homeDir + "/.config")) + "/quickshell/data/yt-pinned.json"
        command: [
            "sh", "-c",
            "d=\"$1\"; m=\"$2\"; " +
            "bytes=0; clips=0; " +
            "if [ -d \"$d\" ]; then " +
            "  bytes=$(du -sb \"$d\" 2>/dev/null | cut -f1); " +
            "  clips=$(ls -1 \"$d\"/*.webp \"$d\"/*.gif 2>/dev/null | wc -l); " +
            "fi; " +
            "pinned=0; " +
            "if [ -s \"$m\" ] && command -v jq >/dev/null 2>&1; then " +
            "  pinned=$(jq -r 'if type == \"object\" then length else 0 end' \"$m\" 2>/dev/null || echo 0); " +
            "fi; " +
            "awk -v b=\"${bytes:-0}\" -v c=\"${clips:-0}\" -v p=\"${pinned:-0}\" 'BEGIN { " +
            "if (b >= 1048576) sz = sprintf(\"%.1f MB (%d clips)\", b/1048576, c); " +
            "else if (b >= 1024) sz = sprintf(\"%.0f KB (%d clips)\", b/1024, c); " +
            "else sz = sprintf(\"%d B (%d clips)\", b, c); " +
            "if (p > 0) printf \"%s · %d pinned\\n\", sz, p; " +
            "else printf \"%s\\n\", sz; }'",
            "sh", ytCacheSizeProc.cacheDir, ytCacheSizeProc.pinManifest
        ]
        stdout: StdioCollector { id: ytCacheOut; waitForEnd: true }
        onExited: (code) => {
            if (code === 0) {
                var txt = String(ytCacheOut.text || "").trim();
                if (txt) root.ytCacheSizeText = txt;
            }
        }
    }

    Process {
        id: loadProc
        command: [
            Deck.helperBin,
            "qs-settings",
            "load",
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
            Deck.helperBin,
            "qs-settings",
            "write-profiles",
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
            Deck.helperBin,
            "qs-settings",
            "write",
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
