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
    property bool pickingAvatar: false
    property string error: ""
    property string statusMessage: ""

    // Persisted server state
    property string username: ""
    property string displayName: ""
    property string hostname: ""
    property int uid: 0
    property int gid: 0
    property var groups: []
    property bool isSudoer: false
    property string shell: ""
    property string home: ""
    property bool autologinTty1: false
    property string avatarPath: ""
    property double avatarMtime: 0
    property bool hasAvatar: false
    property string initials: "?"
    property bool privHelperInstalled: false
    property bool lockscreenAlwaysShowProfile: false

    // Staged draft state (committed together via save() or reverted via discard())
    property var draftDisplayName: null
    property var draftHostname: null
    property var draftLockscreenAlwaysShow: null
    property string draftAvatarPath: ""
    property bool draftAvatarRemove: false

    readonly property string effectiveDisplayName: root.draftDisplayName !== null
        ? String(root.draftDisplayName)
        : root.displayName

    readonly property string effectiveHostname: root.draftHostname !== null
        ? String(root.draftHostname)
        : root.hostname

    readonly property bool effectiveLockscreenAlwaysShow: root.draftLockscreenAlwaysShow !== null
        ? Boolean(root.draftLockscreenAlwaysShow)
        : root.lockscreenAlwaysShowProfile

    readonly property bool effectiveHasAvatar: {
        if (root.draftAvatarPath.length > 0) return true;
        if (root.draftAvatarRemove) return false;
        return root.hasAvatar;
    }

    function _toFileUrl(absPath, cacheBust) {
        if (!absPath || absPath.length === 0) return "";
        let url = "file://" + encodeURI(absPath).replace(/#/g, "%23").replace(/\?/g, "%3F");
        if (cacheBust !== undefined && cacheBust !== null && String(cacheBust).length > 0) {
            url += "?t=" + String(cacheBust);
        }
        return url;
    }

    readonly property string avatarUrl: root.hasAvatar ? root._toFileUrl(root.avatarPath, root.avatarMtime) : ""

    readonly property string effectiveAvatarUrl: {
        if (root.draftAvatarPath.length > 0) return root._toFileUrl(root.draftAvatarPath, "");
        if (root.draftAvatarRemove) return "";
        return root.avatarUrl;
    }

    readonly property string effectiveInitials: {
        let src = root.effectiveDisplayName.trim().length > 0
            ? root.effectiveDisplayName.trim()
            : (root.username || "").trim();
        if (src.length === 0) return "?";
        let words = src.split(/\s+/).filter(function(w) { return w.length > 0; });
        if (words.length >= 2) {
            return (words[0].charAt(0) + words[words.length - 1].charAt(0)).toUpperCase();
        }
        return words[0].charAt(0).toUpperCase();
    }

    readonly property bool _displayNameDirty: root.draftDisplayName !== null
        && String(root.draftDisplayName).trim() !== root.displayName
    readonly property string hostnameValidationError: (root.draftHostname !== null
        && String(root.draftHostname).trim().length === 0)
        ? "Device name cannot be empty."
        : ""
    readonly property bool _hostnameDirty: root.draftHostname !== null
        && String(root.draftHostname).trim() !== root.hostname
    readonly property bool _lockscreenDirty: root.draftLockscreenAlwaysShow !== null
        && Boolean(root.draftLockscreenAlwaysShow) !== root.lockscreenAlwaysShowProfile
    readonly property bool _avatarDirty: root.draftAvatarPath.length > 0
        || (root.draftAvatarRemove && root.hasAvatar)

    readonly property bool hasUnsavedChanges: _displayNameDirty
        || _hostnameDirty
        || _lockscreenDirty
        || _avatarDirty

    property var _opQueue: []
    property int _savedCount: 0
    property string _ephemeralStdin: ""
    signal passwordChangeSucceeded()
    signal passwordChangeFailed(string message)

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

    function _applyState(data) {
        if (!data || !data.ok) return;
        root.available = true;
        root.username = String(data.username || "");
        root.displayName = String(data.display_name || "");
        root.hostname = String(data.hostname || "");
        root.uid = Number(data.uid || 0);
        root.gid = Number(data.gid || 0);
        root.groups = data.groups || [];
        root.isSudoer = !!data.is_sudoer;
        root.shell = String(data.shell || "");
        root.home = String(data.home || "");
        root.autologinTty1 = !!data.autologin_tty1;
        root.avatarPath = String(data.avatar_path || "");
        root.avatarMtime = Number(data.avatar_mtime || 0);
        root.hasAvatar = !!data.has_avatar;
        root.initials = String(data.initials || "?");
        root.privHelperInstalled = !!data.priv_helper_installed;
        root.lockscreenAlwaysShowProfile = !!data.lockscreen_always_show_profile;
    }

    function reload() {
        if (stateProc.running) return;
        root.loading = true;
        stateProc.command = [Deck.helperBin, "user-state"];
        stateProc.running = true;
    }

    // Draft setters
    function setDraftDisplayName(name) {
        let s = String(name || "");
        root.draftDisplayName = (s === root.displayName) ? null : s;
    }

    function setDraftHostname(host) {
        let s = String(host || "");
        root.draftHostname = (s === root.hostname) ? null : s;
    }

    function setDraftLockscreenAlwaysShow(always) {
        let b = Boolean(always);
        root.draftLockscreenAlwaysShow = (b === root.lockscreenAlwaysShowProfile) ? null : b;
    }

    function stageAvatarFile(path) {
        let clean = String(path || "").trim();
        if (clean.length === 0) return;
        root.draftAvatarRemove = false;
        root.draftAvatarPath = clean;
    }

    function stageRemoveAvatar() {
        root.draftAvatarPath = "";
        root.draftAvatarRemove = root.hasAvatar;
    }

    function discard() {
        root.draftDisplayName = null;
        root.draftHostname = null;
        root.draftLockscreenAlwaysShow = null;
        root.draftAvatarPath = "";
        root.draftAvatarRemove = false;
        root.error = "";
    }

    function save() {
        if (root.busy || !root.hasUnsavedChanges) return;
        if (root.hostnameValidationError.length > 0) {
            root.error = root.hostnameValidationError;
            return;
        }
        let q = [];
        // Non-privileged / fast ops first, then Polkit ops
        if (root._lockscreenDirty) {
            q.push({
                kind: "lockscreen",
                cmd: [Deck.helperBin, "user", "set-lockscreen-profile", root.effectiveLockscreenAlwaysShow ? "always" : "typing"]
            });
        }
        if (root.draftAvatarPath.length > 0) {
            q.push({
                kind: "avatar",
                cmd: [Deck.helperBin, "user", "set-avatar", root.draftAvatarPath]
            });
        } else if (root.draftAvatarRemove && root.hasAvatar) {
            q.push({
                kind: "avatar",
                cmd: [Deck.helperBin, "user", "remove-avatar"]
            });
        }
        if (root._displayNameDirty) {
            q.push({
                kind: "displayName",
                cmd: [Deck.helperBin, "user", "set-display-name", String(root.draftDisplayName).trim()]
            });
        }
        if (root._hostnameDirty) {
            q.push({
                kind: "hostname",
                cmd: [Deck.helperBin, "user", "set-hostname", String(root.draftHostname).trim()]
            });
        }
        if (q.length === 0) {
            root.discard();
            return;
        }
        root.error = "";
        root._savedCount = 0;
        root._opQueue = q;
        root._runNextQueuedOp();
    }

    function _runNextQueuedOp() {
        if (!root._opQueue || root._opQueue.length === 0) {
            root.busy = false;
            if (root._savedCount > 0) {
                root.statusMessage = root._savedCount === 1
                    ? "Account settings saved."
                    : ("Saved " + root._savedCount + " account changes.");
            }
            root.reload();
            return;
        }
        let next = root._opQueue[0];
        root._opQueue = root._opQueue.slice(1);
        root.busy = true;
        opProc.currentKind = next.kind;
        opProc.isPasswordOp = false;
        opProc.running = false;
        opProc.command = next.cmd;
        opProc.running = true;
    }

    function _clearDraftForKind(kind) {
        if (kind === "lockscreen") root.draftLockscreenAlwaysShow = null;
        else if (kind === "avatar") { root.draftAvatarPath = ""; root.draftAvatarRemove = false; }
        else if (kind === "displayName") root.draftDisplayName = null;
        else if (kind === "hostname") root.draftHostname = null;
    }

    function changePassword(currentPw, newPw) {
        if (opProc.running) return;
        root.busy = true;
        root.error = "";
        root._ephemeralStdin = String(currentPw || "") + "\n" + String(newPw || "") + "\n";
        opProc.currentKind = "password";
        opProc.isPasswordOp = true;
        opProc.command = [Deck.helperBin, "user", "set-password"];
        opProc.running = true;
    }

    function pickAvatar() {
        if (avatarPickProc.running || root.busy) return;
        root.pickingAvatar = true;
        avatarPickProc.running = true;
    }

    Process {
        id: stateProc
        workingDirectory: root.rootPath
        stdout: StdioCollector {
            onStreamFinished: {
                root.loading = false;
                let txt = (this.text || "").trim();
                if (txt.length === 0) return;
                try {
                    let data = JSON.parse(txt);
                    if (data.ok) {
                        root._applyState(data);
                        root.error = "";
                    } else {
                        root.error = String(data.error || "Failed to load user state.");
                    }
                } catch (e) {
                    root.error = "Failed to parse user state: " + e.message;
                }
            }
        }
        onExited: function() {
            root.loading = false;
        }
    }

    Process {
        id: opProc
        property string currentKind: ""
        property bool isPasswordOp: false
        workingDirectory: root.rootPath
        stdinEnabled: true
        onStarted: {
            if (root._ephemeralStdin.length > 0) {
                opProc.write(root._ephemeralStdin);
                root._ephemeralStdin = "";
            }
        }
        stdout: StdioCollector { id: opOut; waitForEnd: true }
        stderr: StdioCollector { id: opErr; waitForEnd: true }
        onExited: function(code) {
            root._ephemeralStdin = "";
            let txt = (opOut.text || "").trim();
            if (txt.length === 0) {
                let errTxt = (opErr.text || "").trim();
                let msg = errTxt.length > 0
                    ? errTxt
                    : (code !== 0
                        ? ("User backend exited with code " + code + ".")
                        : "Empty response from user backend.");
                root.busy = false;
                root._opQueue = [];
                root.error = msg;
                if (opProc.isPasswordOp) root.passwordChangeFailed(msg);
                return;
            }
            try {
                let data = JSON.parse(txt);
                if (data.ok) {
                    if (data.state) root._applyState(data.state);
                    if (opProc.isPasswordOp) {
                        root.busy = false;
                        root.error = "";
                        root.statusMessage = String(data.message || "Login & sudo password updated.");
                        root.passwordChangeSucceeded();
                    } else {
                        root._clearDraftForKind(opProc.currentKind);
                        root._savedCount += 1;
                        Qt.callLater(root._runNextQueuedOp);
                    }
                } else {
                    let errMsg = String(data.error || "User operation failed.");
                    root.busy = false;
                    root._opQueue = [];
                    root.error = errMsg;
                    if (opProc.isPasswordOp) root.passwordChangeFailed(errMsg);
                }
            } catch (e) {
                let parseMsg = "Failed to parse response: " + e.message;
                root.busy = false;
                root._opQueue = [];
                root.error = parseMsg;
                if (opProc.isPasswordOp) root.passwordChangeFailed(parseMsg);
            }
        }
    }

    Process {
        id: avatarPickProc
        command: [
            "zenity", "--file-selection",
            "--title=Select Profile Picture",
            "--file-filter=Images | *.png *.jpg *.jpeg *.webp *.bmp",
            "--filename=" + (Deck.homeDir.length > 0 ? (Deck.homeDir + "/Pictures/") : "")
        ]
        stdout: StdioCollector {
            id: avatarPickOut
            waitForEnd: true
        }
        onExited: function(code) {
            root.pickingAvatar = false;
            let picked = (avatarPickOut.text || "").trim();
            if (code === 0 && picked.length > 0) {
                root.stageAvatarFile(picked);
            }
        }
    }
}
