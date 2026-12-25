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
    property var autostart: []
    property var execOnce: []
    property var services: []

    function reload() {
        if (stateProc.running) return;
        root.loading = true;
        root.error = "";
        stateProc.command = [Deck.helperBin, "startup-state"];
        stateProc.running = true;
    }

    function _runAction(args, okMsg) {
        if (actionProc.running) return;
        root.busy = true;
        root.error = "";
        root.statusMessage = "";
        actionProc.pendingOkMessage = okMsg || "";
        actionProc.command = [Deck.helperBin, "startup"].concat(args);
        actionProc.running = true;
    }

    function toggleAutostart(filename, enable) {
        _runAction(["toggle-autostart", String(filename), enable ? "true" : "false"], enable ? "Autostart entry enabled." : "Autostart entry disabled.");
    }

    function addAutostart(name, execCmd, comment) {
        var args = ["add-autostart", String(name || "").trim(), String(execCmd || "").trim()];
        if (comment && String(comment).trim().length > 0) args.push(String(comment).trim());
        _runAction(args, "Added autostart application.");
    }

    function removeAutostart(filename) {
        _runAction(["remove-autostart", String(filename)], "Removed autostart entry.");
    }

    function runServiceAction(unit, verb) {
        _runAction(["service", String(unit), String(verb)], String(unit) + ": " + String(verb) + " completed.");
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
                    root.error = "Empty response from startup probe.";
                    return;
                }
                try {
                    const data = JSON.parse(txt);
                    root.available = !!data.available;
                    root.autostart = data.autostart || [];
                    root.execOnce = data.exec_once || [];
                    root.services = data.services || [];
                    root.error = "";
                } catch (e) {
                    root.available = false;
                    root.error = "Failed to parse startup JSON: " + e.message;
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
                root.error = "Startup probe exited with code " + exitCode;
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
                    : ("Startup action failed (exit code " + exitCode + ").");
            }
            actionProc.stderrBuf = "";
        }
    }
}
