pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "../theme"

Singleton {
    id: root

    readonly property string rootPath: Deck.env("ROOT") || (Quickshell.env("HOME") + "/Shared/Projects/hyprdeck")
    readonly property bool debugMode: Deck.env("SETTINGS_DEBUG") === "1"

    property bool available: false
    property string defaultSink: ""
    property string defaultSource: ""
    property var outputs: []
    property var inputs: []
    property var streams: []
    property var sinkLevels: ({})
    property var sourceLevels: ({})
    property var streamLevels: ({})
    property string testingSource: ""
    property bool loading: false
    property bool busy: false
    property string error: ""
    property string statusMessage: ""
    property bool pollingEnabled: false
    property bool pausePolling: false
    property var _pendingLiveCmd: null
    property bool _reloadAfterLive: false

    Timer {
        id: pollTimer
        interval: 1000
        repeat: true
        running: root.pollingEnabled && !root.busy && !stateProc.running && !liveVolProc.running && !root.pausePolling
        onTriggered: root.reload(true)
    }

    function _applyState(data) {
        root.available = !!data.available;
        root.defaultSink = String(data.default_sink || "");
        root.defaultSource = String(data.default_source || "");
        root.outputs = data.outputs || [];
        root.inputs = data.inputs || [];
        root.streams = data.streams || [];
        root.error = data.error ? String(data.error) : "";
    }

    function reload(silent) {
        if (stateProc.running) return;
        if (!silent) {
            root.loading = true;
            root.error = "";
        }
        stateProc.command = [Deck.helperBin, "audio", "state"];
        stateProc.running = true;
    }

    function setVolume(kind, name, pct) {
        var k = (String(kind || "sink").toLowerCase() === "source") ? "source" : "sink";
        var sub = (k === "source") ? "source-volume" : "sink-volume";
        var n = Math.max(0, Math.min(100, Math.round(Number(pct) || 0)));
        root._runOp([Deck.helperBin, "audio", sub, String(name), String(n)]);
    }

    function setVolumeLive(kind, name, pct, reloadAfter) {
        var node = String(name || "").trim();
        if (node.length === 0) return;
        var k = (String(kind || "sink").toLowerCase() === "source") ? "source" : "sink";
        var sub = (k === "source") ? "set-source-volume" : "set-sink-volume";
        var n = Math.max(0, Math.min(100, Math.round(Number(pct) || 0)));
        root._enqueueLiveVol(["pactl", sub, node, String(n) + "%"], !!reloadAfter);
    }

    function setMute(kind, name, mode) {
        var k = (String(kind || "sink").toLowerCase() === "source") ? "source" : "sink";
        var sub = (k === "source") ? "source-mute" : "sink-mute";
        root._runOp([Deck.helperBin, "audio", sub, String(name), String(mode)]);
    }

    function setStreamVolume(index, pct) {
        var idx = Math.round(Number(index));
        if (!isFinite(idx) || idx < 0) return;
        var n = Math.max(0, Math.min(100, Math.round(Number(pct) || 0)));
        root._runOp([Deck.helperBin, "audio", "stream-volume", String(idx), String(n)]);
    }

    function setStreamVolumeLive(index, pct, reloadAfter) {
        var idx = Math.round(Number(index));
        if (!isFinite(idx) || idx < 0) return;
        var n = Math.max(0, Math.min(100, Math.round(Number(pct) || 0)));
        root._enqueueLiveVol(["pactl", "set-sink-input-volume", String(idx), String(n) + "%"], !!reloadAfter);
    }

    function setStreamMute(index, mode) {
        var idx = Math.round(Number(index));
        if (!isFinite(idx) || idx < 0) return;
        root._runOp([Deck.helperBin, "audio", "stream-mute", String(idx), String(mode)]);
    }

    function toggleTestSource(name) {
        var n = String(name || "").trim();
        if (n.length === 0 || root.testingSource === n) {
            root.testingSource = "";
            root.sourceLevels = ({});
        } else {
            root.testingSource = n;
        }
        root._restartMeter();
    }

    function _restartMeter() {
        if (!root.pollingEnabled || !root.available) {
            meterProc.running = false;
            return;
        }
        meterProc.running = false;
        Qt.callLater(function() {
            if (root.pollingEnabled && root.available) {
                meterProc.running = true;
            }
        });
    }

    onPollingEnabledChanged: {
        if (!pollingEnabled) {
            root.testingSource = "";
        }
    }

    function setDefault(kind, name) {
        var k = (String(kind || "sink").toLowerCase() === "source") ? "source" : "sink";
        var sub = (k === "source") ? "default-source" : "default-sink";
        root._runOp([Deck.helperBin, "audio", sub, String(name)]);
    }

    function _enqueueLiveVol(cmd, reloadAfter) {
        if (reloadAfter) {
            root._reloadAfterLive = true;
        }
        if (liveVolProc.running) {
            root._pendingLiveCmd = cmd;
            return;
        }
        root._pendingLiveCmd = null;
        liveVolProc.command = cmd;
        liveVolProc.running = true;
    }

    function _drainLiveVol() {
        if (liveVolProc.running) return;
        if (root._pendingLiveCmd) {
            var next = root._pendingLiveCmd;
            root._pendingLiveCmd = null;
            liveVolProc.command = next;
            liveVolProc.running = true;
            return;
        }
        if (root._reloadAfterLive && !root.pausePolling) {
            root._reloadAfterLive = false;
            root.reload(true);
        }
    }

    function _runOp(cmd) {
        root.busy = true;
        root.error = "";
        root.statusMessage = "";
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
                    root.error = "Empty response from audio state probe.";
                    return;
                }
                try {
                    var data = JSON.parse(txt);
                    if (!root.pausePolling) {
                        root._applyState(data);
                    }
                } catch (e) {
                    root.available = false;
                    root.error = "Failed to parse audio state JSON: " + e.message;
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
                root.error = "Audio probe exited with code " + exitCode;
            }
        }
    }

    Process {
        id: opProc
        workingDirectory: root.rootPath
        stdout: StdioCollector {
            onStreamFinished: {
                root.busy = false;
                var txt = this.text || "";
                if (txt.trim().length === 0) {
                    root.error = "Empty response from audio operation.";
                    return;
                }
                try {
                    var data = JSON.parse(txt);
                    if (data.ok) {
                        root.statusMessage = "Audio updated.";
                        root.error = "";
                    } else {
                        root.error = String(data.error || "Audio operation failed.");
                    }
                    root.reload(true);
                } catch (e) {
                    root.error = "Failed to parse audio op response: " + e.message;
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
            root.busy = false;
            if (exitCode !== 0 && root.error.length === 0) {
                root.error = "Audio command exited with code " + exitCode;
            }
        }
    }

    Process {
        id: liveVolProc
        workingDirectory: root.rootPath
        onExited: function() {
            Qt.callLater(root._drainLiveVol);
        }
    }

    Process {
        id: meterProc
        workingDirectory: root.rootPath
        command: root.testingSource.length > 0
            ? [Deck.helperBin, "audio", "meter", "--test-source", root.testingSource]
            : [Deck.helperBin, "audio", "meter"]
        running: root.pollingEnabled && root.available
        stdout: SplitParser {
            onRead: function(line) {
                if (!line || line.trim().length === 0) return;
                try {
                    var msg = JSON.parse(line);
                    if (msg.sinks) root.sinkLevels = msg.sinks;
                    if (msg.sources) root.sourceLevels = msg.sources;
                    if (msg.streams) root.streamLevels = msg.streams;
                } catch (e) {}
            }
        }
        onRunningChanged: {
            if (!running) {
                root.sinkLevels = ({});
                root.sourceLevels = ({});
                root.streamLevels = ({});
            }
        }
    }
}
