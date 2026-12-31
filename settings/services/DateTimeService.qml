pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "../theme"

Singleton {
    id: root

    readonly property string rootPath: Deck.rootPath

    property bool available: false
    property bool loading: false
    property bool busy: false
    property string error: ""
    property string statusMessage: ""
    property string timezone: ""
    property bool ntpEnabled: false
    property bool ntpSynced: false
    property bool rtcLocal: false
    property string locale: ""
    property var timezones: []
    property var locales: []

    // Staged drafts (committed via save() or reverted via discard())
    property var draftNtpEnabled: null
    property var draftTimezone: null
    property var draftLocale: null

    readonly property bool effectiveNtpEnabled: root.draftNtpEnabled !== null
        ? Boolean(root.draftNtpEnabled)
        : root.ntpEnabled

    readonly property string effectiveTimezone: root.draftTimezone !== null
        ? String(root.draftTimezone)
        : root.timezone

    readonly property string effectiveLocale: root.draftLocale !== null
        ? String(root.draftLocale)
        : root.locale

    readonly property bool _ntpDirty: root.draftNtpEnabled !== null
        && Boolean(root.draftNtpEnabled) !== root.ntpEnabled
    readonly property bool _timezoneDirty: root.draftTimezone !== null
        && String(root.draftTimezone).length > 0
        && String(root.draftTimezone) !== root.timezone
    readonly property bool _localeDirty: root.draftLocale !== null
        && String(root.draftLocale).length > 0
        && String(root.draftLocale) !== root.locale

    readonly property bool hasUnsavedChanges: _ntpDirty || _timezoneDirty || _localeDirty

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

    function reload() {
        if (stateProc.running) return;
        root.loading = true;
        root.error = "";
        stateProc.command = [Deck.helperBin, "datetime-state"];
        stateProc.running = true;
    }

    function setDraftNtpEnabled(enabled) {
        let b = Boolean(enabled);
        root.draftNtpEnabled = (b === root.ntpEnabled) ? null : b;
    }

    function setDraftTimezone(tz) {
        let s = String(tz || "");
        root.draftTimezone = (s === root.timezone || s.length === 0) ? null : s;
    }

    function setDraftLocale(loc) {
        let s = String(loc || "");
        root.draftLocale = (s === root.locale || s.length === 0) ? null : s;
    }

    function discard() {
        root.draftNtpEnabled = null;
        root.draftTimezone = null;
        root.draftLocale = null;
        root.error = "";
    }

    function save() {
        if (root.busy || !root.hasUnsavedChanges) return;
        let q = [];
        if (root._ntpDirty) {
            let en = root.effectiveNtpEnabled;
            q.push({
                kind: "ntp",
                args: ["set-ntp", en ? "true" : "false"],
                okMsg: en ? "Automatic time sync enabled." : "Automatic time sync disabled."
            });
        }
        if (root._timezoneDirty) {
            let tz = root.effectiveTimezone;
            q.push({
                kind: "timezone",
                args: ["set-timezone", tz],
                okMsg: "Timezone updated to " + tz + "."
            });
        }
        if (root._localeDirty) {
            let loc = root.effectiveLocale;
            q.push({
                kind: "locale",
                args: ["set-locale", loc],
                okMsg: "System locale updated to " + loc + " (new sessions will use it)."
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
                root.statusMessage = "Saved " + root._savedCount + " date & time changes.";
            }
            root.reload();
            return;
        }
        let next = root._opQueue[0];
        root._opQueue = root._opQueue.slice(1);
        root.busy = true;
        actionProc.currentKind = next.kind;
        actionProc.pendingOkMessage = next.okMsg || "";
        actionProc.running = false;
        actionProc.command = [Deck.helperBin, "datetime"].concat(next.args);
        actionProc.running = true;
    }

    function _clearDraftForKind(kind) {
        if (kind === "ntp") root.draftNtpEnabled = null;
        else if (kind === "timezone") root.draftTimezone = null;
        else if (kind === "locale") root.draftLocale = null;
    }

    function setTimezone(tz) {
        root.setDraftTimezone(tz);
        root.save();
    }

    function setNtpEnabled(enabled) {
        root.setDraftNtpEnabled(enabled);
        root.save();
    }

    function setLocale(loc) {
        root.setDraftLocale(loc);
        root.save();
    }

    Process {
        id: stateProc
        workingDirectory: root.rootPath
        stdout: StdioCollector {
            onStreamFinished: {
                root.loading = false;
                const txt = (this.text || "").trim();
                if (txt.length === 0) {
                    root.available = false;
                    root.error = "Empty response from date/time probe.";
                    return;
                }
                try {
                    const data = JSON.parse(txt);
                    root.available = !!data.available;
                    root.timezone = String(data.timezone || "");
                    root.ntpEnabled = !!data.ntp_enabled;
                    root.ntpSynced = !!data.ntp_synced;
                    root.rtcLocal = !!data.rtc_local;
                    root.locale = String(data.locale || "");
                    root.timezones = data.timezones || [];
                    root.locales = data.locales || [];
                    root.error = "";
                } catch (e) {
                    root.available = false;
                    root.error = "Failed to parse date/time JSON: " + e.message;
                }
            }
        }
        stderr: StdioCollector {
            onStreamFinished: {
                const errTxt = (this.text || "").trim();
                if (errTxt.length > 0 && root.error.length === 0 && !root.available) {
                    root.error = errTxt;
                }
            }
        }
        onExited: function(exitCode) {
            root.loading = false;
            if (exitCode !== 0 && root.error.length === 0) {
                root.available = false;
                root.error = "Date/time probe exited with code " + exitCode;
            }
        }
    }

    Process {
        id: actionProc
        property string currentKind: ""
        property string pendingOkMessage: ""
        property string stderrBuf: ""
        workingDirectory: root.rootPath
        stderr: StdioCollector {
            onStreamFinished: {
                actionProc.stderrBuf = (this.text || "").trim();
            }
        }
        onExited: function(exitCode) {
            if (exitCode === 0) {
                root.error = "";
                root.statusMessage = actionProc.pendingOkMessage;
                root._clearDraftForKind(actionProc.currentKind);
                root._savedCount += 1;
                actionProc.stderrBuf = "";
                Qt.callLater(root._runNextQueuedOp);
            } else {
                root.busy = false;
                root._opQueue = [];
                root.error = actionProc.stderrBuf.length > 0
                    ? actionProc.stderrBuf
                    : ("Date/time update failed (exit code " + exitCode + ").");
                actionProc.stderrBuf = "";
            }
        }
    }
}
