pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "../theme"

Singleton {
    id: root

    readonly property string rootPath: Deck.rootPath
    readonly property bool debugMode: Deck.env("SETTINGS_DEBUG") === "1"
    readonly property string debugConfigDir: debugMode ? (Deck.env("SETTINGS_CONFIG_DIR") || "") : ""
    readonly property string debugReloadMode: debugMode ? (Deck.env("SETTINGS_RELOAD_MODE") || "") : ""

    property var options: []
    property var draftValues: ({})
    property var pendingResets: ({})
    property bool includeInstalled: false
    property bool overridesPresent: false
    property string overridesSha256: "absent"
    property bool loading: true
    property bool busy: false
    property string error: ""
    property string statusMessage: ""

    Timer {
        id: statusClearTimer
        interval: 2600
        repeat: false
        onTriggered: root.statusMessage = ""
    }

    onStatusMessageChanged: {
        if (root.statusMessage.length > 0) {
            statusClearTimer.restart();
        } else {
            statusClearTimer.stop();
        }
    }

    signal overridesFileChanged(string newSha256)

    function syncOverridesSha256(sha) {
        if (sha && String(sha).length > 0) {
            root.overridesSha256 = String(sha);
        }
    }

    function _dirtyHasSection(targetSection) {
        var ids = Object.keys(root.draftValues || {}).concat(Object.keys(root.pendingResets || {}));
        for (var i = 0; i < ids.length; i++) {
            var opt = root.findOption(ids[i]);
            if (opt && String(opt.section || "") === targetSection) {
                return true;
            }
        }
        return false;
    }

    readonly property bool hasAppearanceChanges: root._dirtyHasSection("appearance")
    readonly property bool hasDesktopChanges: root._dirtyHasSection("desktop")

    readonly property bool hasUnsavedChanges: {
        return Object.keys(draftValues).length > 0 || Object.keys(pendingResets).length > 0;
    }

    property var _pendingPreview: ({})
    property var _previewRestore: ({})

    function findOption(optId) {
        var list = root.options || [];
        for (var i = 0; i < list.length; i++) {
            if (list[i] && list[i].id === optId) {
                return list[i];
            }
        }
        return null;
    }

    function _valuesEqual(opt, a, b) {
        if (a === b) return true;
        if (a === null || a === undefined || b === null || b === undefined) return false;
        var t = opt && opt.type ? String(opt.type) : "";
        if (t === "bool") return Boolean(a) === Boolean(b);
        if (t === "int") return Math.round(Number(a)) === Math.round(Number(b));
        if (t === "float") {
            var na = Number(a);
            var nb = Number(b);
            return isFinite(na) && isFinite(nb) && Math.abs(na - nb) < 1e-6;
        }
        if (t === "color") {
            return String(a).trim().toLowerCase() === String(b).trim().toLowerCase();
        }
        return String(a) === String(b);
    }

    function effectiveValue(opt) {
        if (!opt) return null;
        if (root.pendingResets.hasOwnProperty(opt.id)) {
            return opt.live_value;
        }
        if (root.draftValues.hasOwnProperty(opt.id)) {
            return root.draftValues[opt.id];
        }
        return opt.effective_value;
    }

    function isOptionModified(opt) {
        if (!opt) return false;
        return root.draftValues.hasOwnProperty(opt.id) || root.pendingResets.hasOwnProperty(opt.id);
    }

    function hasOverride(opt) {
        if (!opt) return false;
        return opt.override_value !== null && opt.override_value !== undefined;
    }

    function setDraft(optId, val) {
        var opt = findOption(optId);
        var wasDraft = root.draftValues.hasOwnProperty(optId);
        var wasReset = root.pendingResets.hasOwnProperty(optId);
        var nextDraft = Object.assign({}, root.draftValues);
        var nextResets = Object.assign({}, root.pendingResets);
        var nextRestore = Object.assign({}, root._previewRestore);
        delete nextResets[optId];

        if (opt && _valuesEqual(opt, val, opt.effective_value)) {
            delete nextDraft[optId];
            if ((wasDraft || wasReset) && opt.effective_value !== undefined && opt.effective_value !== null) {
                nextRestore[optId] = opt.effective_value;
            } else {
                delete nextRestore[optId];
            }
            root._previewRestore = nextRestore;
            root.draftValues = nextDraft;
            root.pendingResets = nextResets;
            root.error = "";
            root.statusMessage = "";
            if (wasDraft || wasReset) {
                schedulePreview();
            }
            return;
        }

        nextDraft[optId] = val;
        delete nextRestore[optId];
        root._previewRestore = nextRestore;
        root.draftValues = nextDraft;
        root.pendingResets = nextResets;
        root.error = "";
        root.statusMessage = "";
        schedulePreview();
    }

    function markReset(optId) {
        var opt = findOption(optId);
        var wasDraft = root.draftValues.hasOwnProperty(optId);
        var nextDraft = Object.assign({}, root.draftValues);
        var nextResets = Object.assign({}, root.pendingResets);
        var nextRestore = Object.assign({}, root._previewRestore);
        delete nextDraft[optId];

        var needsPreview = false;
        if (opt && hasOverride(opt)) {
            nextResets[optId] = true;
            if (opt.live_value !== undefined && opt.live_value !== null) {
                nextRestore[optId] = opt.live_value;
                needsPreview = true;
            }
        } else {
            delete nextResets[optId];
            if (wasDraft && opt && opt.effective_value !== undefined && opt.effective_value !== null) {
                nextRestore[optId] = opt.effective_value;
                needsPreview = true;
            }
        }

        root._previewRestore = nextRestore;
        root.draftValues = nextDraft;
        root.pendingResets = nextResets;
        root.error = "";
        root.statusMessage = "";
        if (needsPreview) {
            schedulePreview();
        }
    }

    function snapshotSection(sectionName) {
        var snap = ({});
        var list = root.options || [];
        for (var i = 0; i < list.length; i++) {
            var o = list[i];
            if (!o || !o.capable || o.section !== sectionName) continue;
            var val = root.effectiveValue(o);
            if (val !== undefined && val !== null) {
                snap[o.id] = val;
            }
        }
        return snap;
    }

    function applySectionSnapshot(sectionName, snap) {
        if (!snap || typeof snap !== "object") return 0;
        var applied = 0;
        var list = root.options || [];
        for (var i = 0; i < list.length; i++) {
            var o = list[i];
            if (!o || !o.capable || o.section !== sectionName) continue;
            if (snap.hasOwnProperty(o.id)) {
                root.setDraft(o.id, snap[o.id]);
                applied++;
            }
        }
        return applied;
    }

    function _appendDebugArgs(cmd, includeReloadMode) {
        if (root.debugMode && root.debugConfigDir.length > 0) {
            cmd.push("--config-dir", root.debugConfigDir);
        }
        if (includeReloadMode && root.debugMode && root.debugReloadMode.length > 0) {
            cmd.push("--reload-mode", root.debugReloadMode);
        }
        return cmd;
    }

    function schedulePreview() {
        previewTimer.restart();
    }

    Timer {
        id: previewTimer
        interval: 150
        repeat: false
        onTriggered: {
            var merged = Object.assign({}, root._previewRestore, root.draftValues);
            root._previewRestore = ({});
            var keys = Object.keys(merged);
            if (keys.length === 0) return;
            var payload = JSON.stringify(merged);
            previewProc.running = false;
            previewProc.command = [
                Deck.cliBin, "settings", "preview",
                "--inline", payload, "--json"
            ];
            previewProc.running = true;
        }
    }

    Process {
        id: stateProc
        workingDirectory: root.rootPath
        stdout: StdioCollector { id: stateOut; waitForEnd: true }
        stderr: StdioCollector { id: stateErr; waitForEnd: true }
        onExited: (code, status) => {
            root.loading = false;
            if (code !== 0) {
                root.error = (stateErr.text || "").trim() || ("Failed to load settings state (exit " + code + ")");
                return;
            }
            try {
                var data = JSON.parse(stateOut.text || "{}");
                root.options = data.options || [];
                root.includeInstalled = !!data.include_installed;
                root.overridesPresent = !!data.overrides_present;
                root.overridesSha256 = data.overrides_sha256 || "absent";
                root.overridesFileChanged(root.overridesSha256);
            } catch (e) {
                root.error = "Failed to parse settings state: " + e.message;
            }
        }
    }

    Process {
        id: previewProc
        workingDirectory: root.rootPath
        stdout: StdioCollector { id: prevOut; waitForEnd: true }
        stderr: StdioCollector { id: prevErr; waitForEnd: true }
        onExited: (code, status) => {
            try {
                var data = JSON.parse(prevOut.text || "{}");
                if (!data.ok) {
                    root.error = data.error || "Preview failed";
                }
            } catch (e) {
                if (code !== 0) {
                    root.error = (prevErr.text || "").trim() || ("Preview failed (exit " + code + ")");
                }
            }
        }
    }

    Process {
        id: revertProc
        workingDirectory: root.rootPath
        command: [Deck.cliBin, "settings", "revert-preview", "--json"]
        stdout: StdioCollector { id: revOut; waitForEnd: true }
        stderr: StdioCollector { id: revErr; waitForEnd: true }
        onExited: (code, status) => {
            root.busy = false;
            if (code !== 0) {
                root.error = (revErr.text || "").trim() || "Failed to revert preview";
                return;
            }
            root.reload();
        }
    }

    Process {
        id: commitProc
        workingDirectory: root.rootPath
        stdout: StdioCollector { id: comOut; waitForEnd: true }
        stderr: StdioCollector { id: comErr; waitForEnd: true }
        onExited: (code, status) => {
            root.busy = false;
            try {
                var data = JSON.parse(comOut.text || "{}");
                if (data.errors && data.errors.length > 0) {
                    root.error = data.errors.join("; ");
                    return;
                }
                if (data.applied) {
                    var nextSha = String(data.sha_after || (data.transaction && data.transaction.sha_after) || "");
                    if (nextSha.length > 0) {
                        root.overridesSha256 = nextSha;
                        root.overridesFileChanged(nextSha);
                    }
                    root.draftValues = ({});
                    root.pendingResets = ({});
                    root.statusMessage = "Saved & reloaded.";
                    root.reload();
                } else {
                    root.error = "Changes were not applied.";
                }
            } catch (e) {
                root.error = (comErr.text || "").trim() || ("Save failed: " + e.message);
            }
        }
    }

    function reload() {
        root.error = "";
        root.loading = true;
        var cmd = [Deck.cliBin, "settings", "state", "--json"];
        _appendDebugArgs(cmd, false);
        stateProc.running = false;
        stateProc.command = cmd;
        stateProc.running = true;
    }

    function discard() {
        previewTimer.stop();
        previewProc.running = false;
        root._previewRestore = ({});
        root.draftValues = ({});
        root.pendingResets = ({});
        root.error = "";
        root.statusMessage = "";
        root.busy = true;
        revertProc.running = false;
        revertProc.running = true;
    }

    function save() {
        if (root.busy || !root.hasUnsavedChanges) return;
        previewTimer.stop();
        previewProc.running = false;
        root._previewRestore = ({});
        root.error = "";
        root.statusMessage = "";
        root.busy = true;
        var payload = JSON.stringify({
            changes: root.draftValues,
            resets: Object.keys(root.pendingResets)
        });
        var cmd = [
            Deck.cliBin, "settings", "commit",
            "--inline", payload,
            "--apply",
            "--scan-sha256", root.overridesSha256,
            "--json"
        ];
        _appendDebugArgs(cmd, true);
        commitProc.running = false;
        commitProc.command = cmd;
        commitProc.running = true;
    }

    function resetSection(sectionName) {
        if (root.busy) return;
        previewTimer.stop();
        previewProc.running = false;
        root._previewRestore = ({});
        root.error = "";
        root.statusMessage = "";
        root.busy = true;
        var cmd = [
            Deck.cliBin, "settings", "reset",
            "--section", sectionName,
            "--apply",
            "--scan-sha256", root.overridesSha256,
            "--json"
        ];
        _appendDebugArgs(cmd, true);
        commitProc.running = false;
        commitProc.command = cmd;
        commitProc.running = true;
    }
}
