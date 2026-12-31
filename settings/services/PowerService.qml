pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "../theme"

Singleton {
    id: root

    readonly property string rootPath: Deck.rootPath
    readonly property bool debugMode: Deck.env("SETTINGS_DEBUG") === "1"

    property bool available: false
    property var battery: ({ available: false })
    property var cpu: ({ available: false, epp_available: [] })
    property var hypridle: ({ available: false, running: false, listeners: [] })
    property var lidSleep: ({ available: false })
    property var capabilities: ({ has_battery: false, can_write_epp: false, can_write_turbo: false, hypridle_present: false })

    property bool loading: false
    property bool busy: false
    property string error: ""
    property string statusMessage: ""
    property bool pollingEnabled: false

    // Confirm modal state (only for turning Turbo Boost OFF)
    property bool confirmOpen: false
    property string confirmTitle: ""
    property string confirmMessage: ""

    // Persisted idle baseline (minutes)
    property int baseDimMin: 5
    property int baseLockMin: 10
    property int baseDpmsMin: 15

    // Staged drafts (Screen Idle & Lid Close Action)
    property int draftDimMin: 5
    property int draftLockMin: 10
    property int draftDpmsMin: 15
    property bool idleDraftsDirty: false
    property var draftLidAction: null

    readonly property string effectiveLidAction: root.draftLidAction !== null
        ? String(root.draftLidAction)
        : String((root.lidSleep && root.lidSleep.handle_lid_switch) || "suspend")

    readonly property bool lidDraftDirty: root.draftLidAction !== null
        && String(root.draftLidAction) !== String((root.lidSleep && root.lidSleep.handle_lid_switch) || "suspend")

    readonly property string idleValidationError: {
        if (!root.idleDraftsDirty) return "";
        if (root.draftDimMin < 1 || root.draftLockMin < 1 || root.draftDpmsMin < 1) {
            return "All idle timeouts must be at least 1 minute.";
        }
        if (root.draftDimMin >= root.draftLockMin) {
            return "Dim timeout must be shorter than Lock timeout.";
        }
        if (root.draftLockMin >= root.draftDpmsMin) {
            return "Lock timeout must be shorter than Display Off timeout.";
        }
        return "";
    }

    readonly property bool hasUnsavedChanges: root.idleDraftsDirty || root.lidDraftDirty

    property var _opQueue: []
    property int _savedCount: 0

    Timer {
        id: statusClearTimer
        interval: 3200
        repeat: false
        onTriggered: root.statusMessage = ""
    }

    onStatusMessageChanged: {
        if (root.statusMessage.length > 0) statusClearTimer.restart();
        else statusClearTimer.stop();
    }

    Timer {
        id: pollTimer
        interval: 15000
        repeat: true
        running: root.pollingEnabled && !root.busy && !stateProc.running
        onTriggered: root.reload(true)
    }

    function _syncIdleBaseline() {
        let listeners = (root.hypridle && root.hypridle.listeners) ? root.hypridle.listeners : [];
        let dim = root.baseDimMin;
        let lock = root.baseLockMin;
        let dpms = root.baseDpmsMin;
        for (let i = 0; i < listeners.length; i++) {
            let l = listeners[i];
            if (!l) continue;
            let mins = Math.max(1, Math.round(Number(l.timeout || 60) / 60));
            if (l.role === "dim") dim = mins;
            else if (l.role === "lock") lock = mins;
            else if (l.role === "dpms") dpms = mins;
        }
        root.baseDimMin = dim;
        root.baseLockMin = lock;
        root.baseDpmsMin = dpms;
        if (!root.idleDraftsDirty) {
            root.draftDimMin = dim;
            root.draftLockMin = lock;
            root.draftDpmsMin = dpms;
        }
    }

    function _applyState(data) {
        root.available = !!data.available;
        root.battery = data.battery || ({ available: false });
        root.cpu = data.cpu || ({ available: false, epp_available: [] });
        root.hypridle = data.hypridle || ({ available: false, running: false, listeners: [] });
        root.lidSleep = data.lid_sleep || ({ available: false });
        root.capabilities = data.capabilities || ({ has_battery: false, can_write_epp: false, can_write_turbo: false, hypridle_present: false });
        root.error = data.error ? String(data.error) : "";
        root._syncIdleBaseline();
    }

    function reload(silent) {
        if (stateProc.running) return;
        if (!silent) {
            root.loading = true;
            root.error = "";
        }
        stateProc.command = [Deck.helperBin, "power", "state"];
        stateProc.running = true;
    }

    function setDraftIdle(dimMin, lockMin, dpmsMin) {
        root.draftDimMin = Math.max(1, Math.min(1440, Math.round(Number(dimMin))));
        root.draftLockMin = Math.max(1, Math.min(1440, Math.round(Number(lockMin))));
        root.draftDpmsMin = Math.max(1, Math.min(1440, Math.round(Number(dpmsMin))));
        root.idleDraftsDirty = (root.draftDimMin !== root.baseDimMin)
            || (root.draftLockMin !== root.baseLockMin)
            || (root.draftDpmsMin !== root.baseDpmsMin);
    }

    function setDraftLidAction(mode) {
        let m = String(mode || "suspend");
        let cur = String((root.lidSleep && root.lidSleep.handle_lid_switch) || "suspend");
        root.draftLidAction = (m === cur) ? null : m;
    }

    function discard() {
        root.draftDimMin = root.baseDimMin;
        root.draftLockMin = root.baseLockMin;
        root.draftDpmsMin = root.baseDpmsMin;
        root.idleDraftsDirty = false;
        root.draftLidAction = null;
        root.error = "";
    }

    function save() {
        if (root.busy || !root.hasUnsavedChanges) return;
        if (root.idleDraftsDirty && root.idleValidationError.length > 0) {
            root.error = root.idleValidationError;
            return;
        }
        let q = [];
        if (root.idleDraftsDirty) {
            q.push({
                kind: "idle",
                cmd: [
                    Deck.cliBin, "settings", "power", "idle",
                    "--dim", String(root.draftDimMin * 60),
                    "--lock", String(root.draftLockMin * 60),
                    "--dpms", String(root.draftDpmsMin * 60),
                    "--json"
                ]
            });
        }
        if (root.lidDraftDirty) {
            q.push({
                kind: "lid",
                cmd: [Deck.helperBin, "power", "lid", String(root.draftLidAction)]
            });
        }
        if (q.length === 0) {
            root.discard();
            return;
        }
        root.error = "";
        root.statusMessage = "";
        root._savedCount = 0;
        root._opQueue = q;
        root._runNextQueuedOp();
    }

    function _runNextQueuedOp() {
        if (!root._opQueue || root._opQueue.length === 0) {
            root.busy = false;
            if (root._savedCount > 1) {
                root.statusMessage = "Saved " + root._savedCount + " power changes.";
            }
            root.reload(true);
            return;
        }
        let next = root._opQueue[0];
        root._opQueue = root._opQueue.slice(1);
        root.busy = true;
        opProc.currentKind = next.kind;
        opProc.running = false;
        opProc.command = next.cmd;
        opProc.running = true;
    }

    function _clearDraftForKind(kind) {
        if (kind === "idle") {
            root.baseDimMin = root.draftDimMin;
            root.baseLockMin = root.draftLockMin;
            root.baseDpmsMin = root.draftDpmsMin;
            root.idleDraftsDirty = false;
        } else if (kind === "lid") {
            root.draftLidAction = null;
        }
    }

    function setEpp(value) {
        _runImmediateOp([Deck.helperBin, "power", "epp", String(value)]);
    }

    function requestTurbo(enabled) {
        if (!enabled) {
            root.confirmTitle = "Disable CPU Turbo Boost?";
            root.confirmMessage = "Disabling Turbo Boost lowers peak CPU performance for this session (resets on reboot).";
            root.confirmOpen = true;
            return;
        }
        _runImmediateOp([Deck.helperBin, "power", "turbo", "on"]);
    }

    function confirmPending() {
        root.confirmOpen = false;
        root.confirmTitle = "";
        root.confirmMessage = "";
        _runImmediateOp([Deck.helperBin, "power", "turbo", "off"]);
    }

    function cancelPending() {
        root.confirmOpen = false;
        root.confirmTitle = "";
        root.confirmMessage = "";
    }

    function setIdleTimeouts(dimSec, lockSec, dpmsSec) {
        root.setDraftIdle(
            Math.round(Number(dimSec) / 60),
            Math.round(Number(lockSec) / 60),
            Math.round(Number(dpmsSec) / 60)
        );
        root.save();
    }

    function setLidAction(mode) {
        root.setDraftLidAction(mode);
        root.save();
    }

    function _runImmediateOp(cmd) {
        root.busy = true;
        root.error = "";
        root.statusMessage = "";
        root._opQueue = [];
        opProc.currentKind = "immediate";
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
                let txt = this.text || "";
                if (txt.trim().length === 0) {
                    root.available = false;
                    root.error = "Empty response from power state probe.";
                    return;
                }
                try {
                    let data = JSON.parse(txt);
                    root._applyState(data);
                } catch (e) {
                    root.available = false;
                    root.error = "Failed to parse power state JSON: " + e.message;
                }
            }
        }
        stderr: StdioCollector {
            onStreamFinished: {
                let errTxt = (this.text || "").trim();
                if (errTxt.length > 0 && root.error.length === 0 && !root.available) {
                    root.error = errTxt;
                }
            }
        }
        onExited: function(exitCode) {
            root.loading = false;
            if (exitCode !== 0 && root.error.length === 0) {
                root.available = false;
                root.error = "Power probe exited with code " + exitCode;
            }
        }
    }

    Process {
        id: opProc
        property string currentKind: ""
        workingDirectory: root.rootPath
        stdout: StdioCollector { id: opOut; waitForEnd: true }
        stderr: StdioCollector { id: opErr; waitForEnd: true }
        onExited: function(exitCode) {
            let txt = (opOut.text || "").trim();
            let errTxt = (opErr.text || "").trim();
            if (txt.length === 0) {
                root.busy = false;
                root._opQueue = [];
                root.error = errTxt.length > 0
                    ? errTxt
                    : (exitCode !== 0
                        ? ("Power command exited with code " + exitCode)
                        : "Empty response from power operation.");
                return;
            }
            try {
                let data = JSON.parse(txt);
                if (data.ok) {
                    root.statusMessage = String(data.message || "Power settings updated.");
                    root.error = "";
                    if (opProc.currentKind === "immediate") {
                        root.busy = false;
                        root.reload(true);
                    } else {
                        root._clearDraftForKind(opProc.currentKind);
                        root._savedCount += 1;
                        Qt.callLater(root._runNextQueuedOp);
                    }
                } else {
                    root.busy = false;
                    root._opQueue = [];
                    root.error = String(data.error || errTxt || "Power operation failed.");
                    root.reload(true);
                }
            } catch (e) {
                root.busy = false;
                root._opQueue = [];
                root.error = errTxt.length > 0
                    ? errTxt
                    : ("Failed to parse power op response: " + e.message);
            }
        }
    }
}
