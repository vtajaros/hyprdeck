pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "../theme"

Singleton {
    id: root

    readonly property string rootPath: Deck.env("ROOT") || (Quickshell.env("HOME") + "/Shared/Projects/hyprdeck")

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

    function reload() {
        if (stateProc.running) return;
        root.loading = true;
        root.error = "";
        stateProc.command = [Deck.helperBin, "datetime-state"];
        stateProc.running = true;
    }

    function _runAction(args, okMsg) {
        if (actionProc.running) return;
        root.busy = true;
        root.error = "";
        root.statusMessage = "";
        actionProc.pendingOkMessage = okMsg || "";
        actionProc.command = [Deck.helperBin, "datetime"].concat(args);
        actionProc.running = true;
    }

    function setTimezone(tz) {
        _runAction(["set-timezone", String(tz)], "Timezone updated to " + String(tz) + ".");
    }

    function setNtpEnabled(enabled) {
        _runAction(["set-ntp", enabled ? "true" : "false"], enabled ? "Automatic time sync enabled." : "Automatic time sync disabled.");
    }

    function setLocale(loc) {
        _runAction(["set-locale", String(loc)], "System locale updated to " + String(loc) + " (new sessions will use it).");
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
        property string pendingOkMessage: ""
        property string stderrBuf: ""
        workingDirectory: root.rootPath
        stderr: StdioCollector {
            onStreamFinished: {
                actionProc.stderrBuf = (this.text || "").trim();
            }
        }
        onExited: function(exitCode) {
            root.busy = false;
            if (exitCode === 0) {
                root.error = "";
                root.statusMessage = actionProc.pendingOkMessage;
                root.reload();
            } else {
                root.error = actionProc.stderrBuf.length > 0
                    ? actionProc.stderrBuf
                    : ("Date/time update failed (exit code " + exitCode + ").");
            }
            actionProc.stderrBuf = "";
        }
    }
}
