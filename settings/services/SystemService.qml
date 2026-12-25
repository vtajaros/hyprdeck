pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "../theme"

Singleton {
    id: root

    readonly property string rootPath: Deck.env("ROOT") || (Quickshell.env("HOME") + "/Shared/Projects/hyprdeck")

    property bool available: false
    property var info: ({})
    property bool loading: false
    property string error: ""

    property bool diagAvailable: false
    property bool diagLoading: false
    property string diagError: ""
    property var hyprlandErrors: []
    property var failedUnits: []
    property var recentLogs: []

    function reload() {
        if (infoProc.running) return;
        root.loading = true;
        root.error = "";
        infoProc.command = [Deck.helperBin, "system-info"];
        infoProc.running = true;
    }

    function reloadDiagnostics() {
        if (diagProc.running) return;
        root.diagLoading = true;
        root.diagError = "";
        diagProc.command = [Deck.helperBin, "system-diagnostics"];
        diagProc.running = true;
    }

    Process {
        id: diagProc
        workingDirectory: root.rootPath
        stdout: StdioCollector {
            onStreamFinished: {
                root.diagLoading = false;
                const txt = (this.text || "").trim();
                if (txt.length === 0) {
                    root.diagAvailable = false;
                    root.diagError = "Empty response from diagnostics probe.";
                    return;
                }
                try {
                    const data = JSON.parse(txt);
                    root.diagAvailable = !!data.available;
                    root.hyprlandErrors = data.hyprland_errors || [];
                    root.failedUnits = data.failed_units || [];
                    root.recentLogs = data.recent_logs || [];
                    root.diagError = "";
                } catch (e) {
                    root.diagAvailable = false;
                    root.diagError = "Failed to parse diagnostics JSON: " + e.message;
                }
            }
        }
        onExited: function(exitCode) {
            root.diagLoading = false;
            if (exitCode !== 0 && root.diagError.length === 0) {
                root.diagAvailable = false;
                root.diagError = "Diagnostics probe exited with code " + exitCode;
            }
        }
    }

    Process {
        id: infoProc
        workingDirectory: root.rootPath
        stdout: StdioCollector {
            onStreamFinished: {
                root.loading = false;
                var txt = this.text || "";
                if (txt.trim().length === 0) {
                    root.available = false;
                    root.error = "Empty response from system info probe.";
                    return;
                }
                try {
                    var data = JSON.parse(txt);
                    root.available = !!data.available;
                    root.info = data;
                    root.error = "";
                } catch (e) {
                    root.available = false;
                    root.error = "Failed to parse system info JSON: " + e.message;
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
                root.error = "System info probe exited with code " + exitCode;
            }
        }
    }
}
