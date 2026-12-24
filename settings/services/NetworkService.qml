pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "../components"
import "../theme"

Singleton {
    id: root

    readonly property string rootPath: Deck.env("ROOT") || (Quickshell.env("HOME") + "/Shared/Projects/hyprdeck")
    readonly property bool debugMode: Deck.env("SETTINGS_DEBUG") === "1"

    property bool available: false
    property var general: ({
        state: "unknown",
        connectivity: "none",
        wifi_hw_enabled: false,
        wifi_enabled: false,
        wwan_present: false,
        wwan_enabled: false,
        networking_enabled: false
    })
    property bool hasWifiDevice: false
    property var devices: []
    property var debugDevices: []
    property var connections: []
    property var wifiNetworks: []
    property var warnings: []
    property var safety: ({
        active_connection_count: 0,
        wifi_off_would_cut_session: false
    })
    property var airplaneMode: ({
        active: false,
        saved_wifi: true,
        saved_bluetooth: false,
        bluetooth_enabled: false
    })
    property var hotspot: ({
        active: false,
        supported: false,
        dnsmasq_installed: false,
        wifi_device: "",
        uplink_mode: "none",
        ssid: "",
        password: "",
        band: "bg",
        profile_uuid: "",
        ip4_address: "",
        clients: []
    })
    property var vpn: ({
        plugins: {
            wireguard: true,
            openvpn: false,
            l2tp: false,
            strongswan: false
        },
        profiles: [],
        last_used_uuid: ""
    })
    property string hotspotQrUri: ""
    property bool hotspotQrLoading: false
    property string _lastQrKey: ""
    property bool loading: false
    property bool busy: false
    property bool scanning: false
    property string error: ""
    property string statusMessage: ""
    property bool pollingEnabled: false
    property real lastScanEpochMs: 0
    property bool _autoRescanCheckedForShow: false

    onPollingEnabledChanged: {
        if (!root.pollingEnabled) {
            root._autoRescanCheckedForShow = false;
        } else {
            root.maybeAutoRescanOnShow();
        }
    }

    // Confirmation modal state
    property bool confirmOpen: false
    property string confirmTitle: ""
    property string confirmMessage: ""
    property var pendingAction: null

    // Connection settings editor modal state
    property bool profileEditorOpen: false
    property bool profileLoading: false
    property bool profileSaving: false
    property string profileError: ""
    property var activeProfile: null
    property string _profileSaveStdin: ""

    signal profileSaved(string uuid, bool reapplied)

    // Ephemeral stdin buffer for joinWifi; cleared immediately on process start
    property string _ephemeralStdin: ""

    readonly property NetworkControlLogic logic: NetworkControlLogic {}

    Timer {
        id: pollTimer
        interval: 1000
        repeat: true
        running: root.pollingEnabled && !root.busy && !stateProc.running
        onTriggered: root.reload(true)
    }

    function _applyState(data) {
        root.available = !!data.available;
        root.general = data.general || root.general;
        root.hasWifiDevice = !!data.has_wifi_device;
        root.devices = data.devices || [];
        root.debugDevices = data.debug_devices || [];
        root.connections = data.connections || [];
        root.wifiNetworks = data.wifi_networks || [];
        root.warnings = data.warnings || [];
        root.safety = data.safety || root.safety;
        if (data.airplane_mode) root.airplaneMode = data.airplane_mode;
        if (data.hotspot) {
            root.hotspot = data.hotspot;
            var qrKey = String(data.hotspot.ssid || "") + "\x00" + String(data.hotspot.password || "");
            if (root.pollingEnabled && qrKey !== root._lastQrKey && String(data.hotspot.ssid || "").length > 0) {
                root._lastQrKey = qrKey;
                root.refreshHotspotQr();
            }
        }
        if (data.vpn) root.vpn = data.vpn;
        root.error = data.error ? String(data.error) : "";
    }

    function reload(silent) {
        if (stateProc.running) return;
        if (!silent) {
            root.loading = true;
            root.error = "";
        }
        stateProc.command = [Deck.helperBin, "network", "state"];
        stateProc.running = true;
    }

    function requestWifiEnabled(enabled) {
        if (!enabled) {
            var msg = root.logic.destructiveConsequence("wifi_off", null, root.safety);
            if (msg.length > 0) {
                root.confirmTitle = "Turn off Wi-Fi?";
                root.confirmMessage = msg;
                root.pendingAction = { type: "wifi", value: false };
                root.confirmOpen = true;
                return;
            }
        }
        _runOp([Deck.helperBin, "network", "wifi", enabled ? "on" : "off"]);
    }

    function rescan() {
        if (root.busy || root.scanning || opProc.running) return;
        root.scanning = true;
        _runOp([Deck.helperBin, "network", "rescan"]);
    }

    function maybeAutoRescanOnShow() {
        if (root._autoRescanCheckedForShow || root.loading) return;
        root._autoRescanCheckedForShow = true;
        if (root.logic.shouldAutoRescanOnShow(
            root.pollingEnabled,
            root.available,
            root.hasWifiDevice,
            !!(root.general && root.general.wifi_enabled),
            root.busy,
            root.scanning,
            root.loading,
            (root.wifiNetworks || []).length,
            root.lastScanEpochMs,
            Date.now(),
            30000
        )) {
            root.rescan();
        }
    }

    function connectSaved(uuid) {
        _runOp([Deck.helperBin, "network", "connect", String(uuid)]);
    }

    function requestDisconnect(deviceObj) {
        if (!deviceObj) return;
        var msg = root.logic.destructiveConsequence("disconnect", deviceObj, root.safety);
        if (msg.length > 0) {
            root.confirmTitle = "Disconnect " + (deviceObj.name || "device") + "?";
            root.confirmMessage = msg;
            root.pendingAction = { type: "disconnect", device: String(deviceObj.name) };
            root.confirmOpen = true;
            return;
        }
        _runOp([Deck.helperBin, "network", "disconnect", String(deviceObj.name)]);
    }

    function requestForget(connObj) {
        if (!connObj) return;
        var msg = root.logic.destructiveConsequence("forget", connObj, root.safety);
        root.confirmTitle = "Forget " + (connObj.name || connObj.uuid) + "?";
        root.confirmMessage = msg;
        root.pendingAction = { type: "forget", uuid: String(connObj.uuid) };
        root.confirmOpen = true;
    }

    function confirmPending() {
        var act = root.pendingAction;
        root.confirmOpen = false;
        root.confirmTitle = "";
        root.confirmMessage = "";
        root.pendingAction = null;
        if (!act) return;
        if (act.type === "wifi") {
            _runOp([Deck.helperBin, "network", "wifi", act.value ? "on" : "off"]);
        } else if (act.type === "disconnect") {
            _runOp([Deck.helperBin, "network", "disconnect", String(act.device), "--confirm"]);
        } else if (act.type === "forget") {
            _runOp([Deck.helperBin, "network", "forget", String(act.uuid), "--confirm"]);
        } else if (act.type === "vpn_delete") {
            _runOp([Deck.helperBin, "network", "vpn", "delete", String(act.uuid)]);
        }
    }

    function cancelPending() {
        root.confirmOpen = false;
        root.confirmTitle = "";
        root.confirmMessage = "";
        root.pendingAction = null;
    }

    function joinWifi(ssid, security, password) {
        var cmd = [Deck.helperBin, "network", "join"];
        if (security && String(security).length > 0) {
            cmd.push("--security", String(security));
        }
        cmd.push("--", String(ssid));
        // Never put password in argv; always send a terminated line via stdin so readline() never blocks on open networks
        root._ephemeralStdin = (password && String(password).length > 0) ? (String(password) + "\n") : "\n";
        _runOp(cmd);
    }

    function setAutoconnect(uuid, enabled) {
        _runOp([Deck.helperBin, "network", "autoconnect", String(uuid), enabled ? "on" : "off"]);
    }

    function setMetered(uuid, value) {
        _runOp([Deck.helperBin, "network", "metered", String(uuid), String(value)]);
    }

    function setAirplaneMode(enabled) {
        _runOp([Deck.helperBin, "network", "airplane", enabled ? "on" : "off"]);
    }

    function startHotspot() {
        _runOp([Deck.helperBin, "network", "hotspot", "start"]);
    }

    function stopHotspot() {
        _runOp([Deck.helperBin, "network", "hotspot", "stop"]);
    }

    function saveHotspotConfig(ssid, password, band) {
        root._ephemeralStdin = JSON.stringify({
            ssid: String(ssid || ""),
            password: String(password || ""),
            band: String(band || "bg")
        }) + "\n";
        _runOp([Deck.helperBin, "network", "hotspot", "config"]);
    }

    function refreshHotspotQr() {
        if (hotspotQrProc.running) return;
        root.hotspotQrLoading = true;
        hotspotQrProc.command = [Deck.helperBin, "network", "hotspot", "qr"];
        hotspotQrProc.running = true;
    }

    function importVpnFile() {
        if (vpnPickerProc.running || root.busy) return;
        vpnPickerProc.running = true;
    }

    function vpnConnect(uuid) {
        _runOp([Deck.helperBin, "network", "vpn", "up", String(uuid)]);
    }

    function vpnDisconnect(uuid) {
        _runOp([Deck.helperBin, "network", "vpn", "down", String(uuid)]);
    }

    function vpnUpdate(uuid, payload) {
        root._ephemeralStdin = JSON.stringify(payload || ({})) + "\n";
        _runOp([Deck.helperBin, "network", "vpn", "update", String(uuid)]);
    }

    function requestVpnDelete(profileObj) {
        if (!profileObj || !profileObj.uuid) return;
        root.confirmTitle = "Delete VPN \"" + (profileObj.name || profileObj.uuid) + "\"?";
        root.confirmMessage = "This will permanently remove the saved VPN profile from NetworkManager.";
        root.pendingAction = { type: "vpn_delete", uuid: String(profileObj.uuid) };
        root.confirmOpen = true;
    }

    function copyToClipboard(text) {
        var t = String(text || "");
        if (t.length === 0) return;
        Quickshell.execDetached(["bash", "-c", "printf '%s' \"$1\" | wl-copy", "_", t]);
        root.statusMessage = "Copied to clipboard.";
    }

    function openProfileEditor(uuid) {
        var u = String(uuid || "").trim();
        if (u.length === 0) return;
        root.profileEditorOpen = true;
        root.profileLoading = true;
        root.profileSaving = false;
        root.profileError = "";
        root.activeProfile = null;
        profileLoadProc.running = false;
        profileLoadProc.command = [Deck.helperBin, "network", "profile", u];
        profileLoadProc.running = true;
    }

    function closeProfileEditor() {
        profileLoadProc.running = false;
        profileSaveProc.running = false;
        root.profileEditorOpen = false;
        root.profileLoading = false;
        root.profileSaving = false;
        root.profileError = "";
        root.activeProfile = null;
        root._profileSaveStdin = "";
    }

    function saveProfile(uuid, payload, applyNow) {
        var u = String(uuid || "").trim();
        if (u.length === 0 || root.profileSaving) return;
        root.profileSaving = true;
        root.profileError = "";
        root._profileSaveStdin = JSON.stringify(payload || ({})) + "\n";
        var cmd = [Deck.helperBin, "network", "update-profile", u];
        if (!applyNow) cmd.push("--no-apply");
        profileSaveProc.running = false;
        profileSaveProc.command = cmd;
        profileSaveProc.running = true;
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
                    root.error = "Empty response from NetworkManager state probe.";
                    return;
                }
                try {
                    var data = JSON.parse(txt);
                    root._applyState(data);
                    if (root.pollingEnabled && !root._autoRescanCheckedForShow) {
                        root.maybeAutoRescanOnShow();
                    }
                } catch (e) {
                    root.available = false;
                    root.error = "Failed to parse Network state JSON: " + e.message;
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
                root.error = "Network probe exited with code " + exitCode;
            }
        }
    }

    Process {
        id: opProc
        workingDirectory: root.rootPath
        stdinEnabled: true
        onStarted: {
            var payload = root._ephemeralStdin;
            root._ephemeralStdin = "";
            if (payload.length > 0) {
                opProc.write(payload);
            }
            opProc.stdinEnabled = false;
        }
        stdout: StdioCollector {
            onStreamFinished: {
                var wasScanning = root.scanning;
                root.busy = false;
                root.scanning = false;
                root._ephemeralStdin = "";
                var txt = this.text || "";
                if (txt.trim().length === 0) {
                    root.error = "Empty response from network operation.";
                    return;
                }
                try {
                    var data = JSON.parse(txt);
                    if (data.ok) {
                        root.statusMessage = "Network updated.";
                        root.error = "";
                        if (wasScanning) {
                            root.lastScanEpochMs = Date.now();
                        }
                    } else {
                        root.error = String(data.error || "Network operation failed.");
                    }
                    root.reload(true);
                } catch (e) {
                    root.error = "Failed to parse network op response: " + e.message;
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
            opProc.stdinEnabled = true;
            root.busy = false;
            root.scanning = false;
            root._ephemeralStdin = "";
            if (exitCode !== 0 && root.error.length === 0) {
                root.error = "Network command exited with code " + exitCode;
            }
        }
    }

    Process {
        id: profileLoadProc
        workingDirectory: root.rootPath
        stdout: StdioCollector {
            onStreamFinished: {
                root.profileLoading = false;
                var txt = (this.text || "").trim();
                if (txt.length === 0) {
                    root.profileError = "Empty response while loading connection profile.";
                    return;
                }
                try {
                    var data = JSON.parse(txt);
                    if (data.ok && data.profile) {
                        root.activeProfile = data.profile;
                        root.profileError = "";
                    } else {
                        root.profileError = String(data.error || "Failed to load connection profile.");
                    }
                } catch (e) {
                    root.profileError = "Failed to parse profile JSON: " + e.message;
                }
            }
        }
        stderr: StdioCollector {
            onStreamFinished: {
                var errTxt = (this.text || "").trim();
                if (errTxt.length > 0 && root.profileError.length === 0) {
                    root.profileError = errTxt;
                }
            }
        }
        onExited: function(exitCode) {
            root.profileLoading = false;
            if (exitCode !== 0 && root.profileError.length === 0 && !root.activeProfile) {
                root.profileError = "Profile probe exited with code " + exitCode;
            }
        }
    }

    Process {
        id: profileSaveProc
        workingDirectory: root.rootPath
        stdinEnabled: true
        onStarted: {
            if (root._profileSaveStdin.length > 0) {
                profileSaveProc.write(root._profileSaveStdin);
                root._profileSaveStdin = "";
            }
        }
        stdout: StdioCollector {
            onStreamFinished: {
                root.profileSaving = false;
                root._profileSaveStdin = "";
                var txt = (this.text || "").trim();
                if (txt.length === 0) {
                    root.profileError = "Empty response while saving connection settings.";
                    return;
                }
                try {
                    var data = JSON.parse(txt);
                    if (data.ok && data.after) {
                        var savedUuid = String(data.after.uuid || "");
                        var reapplied = !!data.reapplied;
                        root.profileEditorOpen = false;
                        root.activeProfile = null;
                        root.profileError = "";
                        root.statusMessage = reapplied
                            ? "Connection settings saved and applied."
                            : "Connection settings saved.";
                        root.reload(true);
                        root.profileSaved(savedUuid, reapplied);
                    } else {
                        root.profileError = String(data.error || "Failed to save connection settings.");
                    }
                } catch (e) {
                    root.profileError = "Failed to parse save response: " + e.message;
                }
            }
        }
        stderr: StdioCollector {
            onStreamFinished: {
                var errTxt = (this.text || "").trim();
                if (errTxt.length > 0 && root.profileError.length === 0) {
                    root.profileError = errTxt;
                }
            }
        }
        onExited: function(exitCode) {
            root.profileSaving = false;
            root._profileSaveStdin = "";
            if (exitCode !== 0 && root.profileError.length === 0 && root.profileEditorOpen) {
                root.profileError = "Save command exited with code " + exitCode;
            }
        }
    }

    Process {
        id: hotspotQrProc
        workingDirectory: root.rootPath
        stdout: StdioCollector {
            onStreamFinished: {
                root.hotspotQrLoading = false;
                var txt = (this.text || "").trim();
                if (txt.length === 0) return;
                try {
                    var data = JSON.parse(txt);
                    if (data.ok && data.data_uri) {
                        root.hotspotQrUri = String(data.data_uri);
                    }
                } catch (e) {}
            }
        }
        onExited: function() {
            root.hotspotQrLoading = false;
        }
    }

    Process {
        id: vpnPickerProc
        workingDirectory: root.rootPath
        command: [
            "zenity",
            "--file-selection",
            "--title=Import VPN Configuration",
            "--file-filter=VPN Profiles (*.ovpn *.conf) | *.ovpn *.conf",
            "--file-filter=All files | *"
        ]
        stdout: StdioCollector {
            onStreamFinished: {
                var picked = (this.text || "").trim();
                if (picked.length > 0) {
                    root._runOp([Deck.helperBin, "network", "vpn", "import", picked]);
                }
            }
        }
    }
}
