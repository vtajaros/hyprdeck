import QtQuick
import Quickshell
import "theme"
import "shared_components"
import "pages"
import "services"
import "keybind_studio/services" as StudioServices

FloatingWindow {
    id: win

    title: AppInfo.windowTitle
    implicitWidth: 1040
    implicitHeight: 720
    minimumSize: Qt.size(Deck.minWindowWidth, Deck.minWindowHeight)
    color: Deck.bg
    visible: Deck.env("START_HIDDEN") !== "1"

    readonly property bool keepAlive: Deck.env("KEEP_ALIVE") === "1"
    readonly property int idleExitSec: {
        var raw = Deck.env("SETTINGS_IDLE_EXIT_SEC");
        if (raw === "") return 300;
        var n = parseInt(raw, 10);
        return isNaN(n) ? 300 : Math.max(0, n);
    }
    readonly property bool _canIdleExit: win.keepAlive
        && win.idleExitSec > 0
        && !win.visible
        && !win.reopening
        && !win.anyUnsavedChanges
        && !win.anySaveBusy
        && !DisplayService.countdownActive
        && !InputService.countdownActive
    property bool reopening: false
    property bool unsavedPromptOpen: false
    property bool _quitAfterDiscard: false
    property bool _quitAfterSave: false
    property string currentPage: Deck.env("SETTINGS_PAGE") || "appearance"
    property string pendingSubTab: ""

    function _applyPendingSubTab(pg) {
        if (pg && win.pendingSubTab.length > 0 && pg.hasOwnProperty("activeSubTab")) {
            pg.activeSubTab = win.pendingSubTab;
            win.pendingSubTab = "";
        }
    }

    function navigateToSubPage(pageId, subTab) {
        win.pendingSubTab = String(subTab || "");
        win.currentPage = String(pageId || "appearance");
        win._markVisited(win.currentPage);
        win._ensureServiceForPage(win.currentPage, false);
        win._applyPendingSubTab(win.pageItemById(win.currentPage));
    }
    readonly property var dirtySectionLabels: {
        let out = [];
        if (SettingsService.hasUnsavedChanges) {
            if (SettingsService.hasAppearanceChanges) out.push("Appearance");
            if (SettingsService.hasDesktopChanges) out.push("Desktop");
            if (!SettingsService.hasAppearanceChanges && !SettingsService.hasDesktopChanges) out.push("Appearance");
        }
        if (QuickshellService.hasUnsavedChanges) out.push("Quickshell");
        if (Deck.hasUnsavedTypography) out.push("Fonts");
        if (DisplayService.hasDraftChanges) out.push("Display");
        if (InputService.hasDraftChanges) out.push("Input");
        if (PowerService.hasUnsavedChanges) out.push("Power");
        if (DateTimeService.hasUnsavedChanges) out.push("Date & Time");
        if (UserService.hasUnsavedChanges) out.push("User");
        return out;
    }
    readonly property bool anyUnsavedChanges: win.dirtySectionLabels.length > 0
    readonly property bool anyLivePreviewActive: SettingsService.hasUnsavedChanges || QuickshellService.hasUnsavedChanges
    readonly property bool anyRevertGuardPending: DisplayService.hasDraftChanges || InputService.hasDraftChanges
    readonly property bool anyCountdownActive: DisplayService.countdownActive || InputService.countdownActive
    property var _saveQueue: []
    property bool _saveQueueRunning: false
    readonly property bool servicesBusy: SettingsService.busy
        || QuickshellService.busy
        || Deck.typographySaving
        || DisplayService.busy
        || InputService.busy
        || PowerService.busy
        || DateTimeService.busy
        || UserService.busy
    readonly property bool anySaveBusy: win.servicesBusy || win._saveQueueRunning
    readonly property bool canSaveAll: !win.anySaveBusy
        && !win.anyCountdownActive
        && (!SettingsService.hasUnsavedChanges || SettingsService.includeInstalled)
        && (!DisplayService.hasDraftChanges || DisplayService.includeInstalled)
        && (!InputService.hasDraftChanges || InputService.includeInstalled)
        && (!PowerService.idleDraftsDirty || PowerService.idleValidationError.length === 0)
        && (!UserService.hasUnsavedChanges || UserService.hostnameValidationError.length === 0)
    readonly property string unsavedSummaryText: {
        if (win.dirtySectionLabels.length === 0) return "";
        let suffix = win.anyLivePreviewActive ? " (live preview active)" : "";
        return "Unsaved changes in " + win.dirtySectionLabels.join(", ") + suffix + ".";
    }
    readonly property string saveButtonLabel: win.anySaveBusy
        ? "Saving..."
        : (win.anyRevertGuardPending ? "Apply (15s guard)" : "Save changes")
    readonly property string activeStatusMessage: {
        if (SettingsService.statusMessage.length > 0) return SettingsService.statusMessage;
        if (QuickshellService.statusMessage.length > 0) return QuickshellService.statusMessage;
        if (UserService.statusMessage.length > 0) return UserService.statusMessage;
        if (DateTimeService.statusMessage.length > 0) return DateTimeService.statusMessage;
        if (PowerService.statusMessage.length > 0) return PowerService.statusMessage;
        return "";
    }

    function _broadcastOverridesSha256(sha) {
        if (!sha || String(sha).length === 0) return;
        SettingsService.syncOverridesSha256(sha);
        DisplayService.syncOverridesSha256(sha);
        InputService.syncOverridesSha256(sha);
    }

    Connections {
        target: SettingsService
        function onOverridesFileChanged(sha) { win._broadcastOverridesSha256(sha); }
    }
    Connections {
        target: DisplayService
        function onOverridesFileChanged(sha) { win._broadcastOverridesSha256(sha); }
    }
    Connections {
        target: InputService
        function onOverridesFileChanged(sha) { win._broadcastOverridesSha256(sha); }
    }

    function discardAllChanges() {
        win._saveQueue = [];
        win._saveQueueRunning = false;
        let hadAsync = false;
        if (SettingsService.hasUnsavedChanges) { SettingsService.discard(); hadAsync = true; }
        if (QuickshellService.hasUnsavedChanges) { QuickshellService.discard(); hadAsync = true; }
        if (Deck.hasUnsavedTypography) Deck.discardTypography();
        if (DisplayService.hasDraftChanges) DisplayService.discardDrafts();
        if (InputService.hasDraftChanges) InputService.discardDrafts();
        if (PowerService.hasUnsavedChanges) PowerService.discard();
        if (DateTimeService.hasUnsavedChanges) DateTimeService.discard();
        if (UserService.hasUnsavedChanges) UserService.discard();
        return hadAsync;
    }

    function _runNextSaveStage() {
        if (!win._saveQueueRunning) return;
        if (win.servicesBusy) return;
        if (win.anyCountdownActive) {
            // Pause remaining stages while a 15s revert guard is active so watchdogs never collide.
            win._saveQueue = [];
            win._saveQueueRunning = false;
            win._maybeCompleteDeferredQuit();
            return;
        }
        while (win._saveQueue.length > 0) {
            let stage = win._saveQueue[0];
            win._saveQueue = win._saveQueue.slice(1);
            if (stage === "typography" && Deck.hasUnsavedTypography) {
                Deck.commitTypography();
                if (win.servicesBusy) return;
            } else if (stage === "quickshell" && QuickshellService.hasUnsavedChanges) {
                QuickshellService.save();
                if (win.servicesBusy) return;
            } else if (stage === "settings" && SettingsService.hasUnsavedChanges) {
                SettingsService.save();
                if (win.servicesBusy) return;
            } else if (stage === "user" && UserService.hasUnsavedChanges) {
                UserService.save();
                if (win.servicesBusy) return;
            } else if (stage === "datetime" && DateTimeService.hasUnsavedChanges) {
                DateTimeService.save();
                if (win.servicesBusy) return;
            } else if (stage === "power" && PowerService.hasUnsavedChanges) {
                PowerService.save();
                if (win.servicesBusy) return;
            } else if (stage === "display" && DisplayService.hasDraftChanges) {
                DisplayService.applyChanges(null);
                if (win.servicesBusy) return;
            } else if (stage === "input" && InputService.hasDraftChanges) {
                InputService.applyChanges(null);
                if (win.servicesBusy) return;
            }
        }
        win._saveQueueRunning = false;
        win._maybeCompleteDeferredQuit();
    }

    onServicesBusyChanged: {
        if (!win.servicesBusy && win._saveQueueRunning) {
            Qt.callLater(win._runNextSaveStage);
        }
    }

    function saveAllChanges(closeAfter) {
        if (!win.canSaveAll || !win.anyUnsavedChanges) return;
        win.unsavedPromptOpen = false;
        if (closeAfter) win._quitAfterSave = true;
        let q = [];
        if (Deck.hasUnsavedTypography) q.push("typography");
        if (QuickshellService.hasUnsavedChanges) q.push("quickshell");
        if (SettingsService.hasUnsavedChanges) q.push("settings");
        if (UserService.hasUnsavedChanges) q.push("user");
        if (DateTimeService.hasUnsavedChanges) q.push("datetime");
        if (PowerService.hasUnsavedChanges) q.push("power");
        if (DisplayService.hasDraftChanges) q.push("display");
        if (InputService.hasDraftChanges) q.push("input");
        win._saveQueue = q;
        win._saveQueueRunning = true;
        win._runNextSaveStage();
    }
    readonly property bool _preloadAllServices: Deck.env("SETTINGS_DEBUG") === "1"
    property var _serviceLoaded: ({})
    property var _visitedPages: ({})
    readonly property bool searchActive: globalSearch.text.trim().length > 0

    function _markVisited(pageId) {
        let pid = String(pageId || "appearance");
        if (win._visitedPages[pid]) return;
        Qt.callLater(function() {
            if (win._visitedPages[pid]) return;
            let next = Object.assign({}, win._visitedPages);
            next[pid] = true;
            win._visitedPages = next;
        });
    }

    function _isPageActive(pageId) {
        return !!win._visitedPages[pageId] || win.currentPage === pageId;
    }

    readonly property var sidebarModel: [
        {
            group: "Desktop",
            items: [
                { id: "appearance", icon: "󰃟", label: "Appearance", matches: ["appearance", "desktop"] },
                { id: "themes",     icon: "󰏘", label: "Themes",     matches: ["themes"] },
                { id: "quickshell", icon: "󱔓", label: "Quickshell", matches: ["quickshell"] }
            ]
        },
        {
            group: "Hardware & Network",
            items: [
                { id: "display",   icon: "󰍹", label: "Display",   matches: ["display"] },
                { id: "input",     icon: "󰌌", label: "Input",     matches: ["input"] },
                { id: "audio",     icon: "󰕾", label: "Audio",     matches: ["audio"] },
                { id: "network",   icon: "󰖩", label: "Network",   matches: ["network"] },
                { id: "bluetooth", icon: "󰂯", label: "Bluetooth", matches: ["bluetooth"] },
                { id: "power",     icon: "󰁹", label: "Power",     matches: ["power"] }
            ]
        },
        {
            group: "System",
            items: [
                { id: "user",     icon: "󰀄", label: "User",               matches: ["user"] },
                { id: "apps",     icon: "󰀻", label: "Apps & Startup",     matches: ["apps", "startup"] },
                { id: "keyboard", icon: "󰘳", label: "Keyboard Shortcuts", matches: ["keyboard"] },
                { id: "sysinfo",  icon: "󰋼", label: "System",             matches: ["sysinfo", "datetime", "backups"] }
            ]
        }
    ]
    readonly property var inputPageRef: inputPageLoader.item
    readonly property var _networkPage: networkPageLoader.item
    readonly property var _defaultAppsPage: defaultAppsPageLoader.item
    readonly property var _backupsPage: backupsPageLoader.item
    readonly property var _userPage: userPageLoader.item
    property alias globalSearchRef: globalSearch
    property alias rootSurfaceRef: rootSurface
    property string lastGrabStatus: ""
    property int lastGrabSeq: 0
    property int debugOverrideWidth: 0
    property int debugOverrideHeight: 0
    readonly property real effectiveWinWidth: win.debugOverrideWidth > 0 ? win.debugOverrideWidth : win.width
    readonly property real effectiveWinHeight: win.debugOverrideHeight > 0 ? win.debugOverrideHeight : win.height
    property string sidebarMode: ResponsiveLogic.sidebarModeForWindowWidth(win.effectiveWinWidth, "")
    readonly property bool compactRail: win.sidebarMode === "rail"

    function _updateSidebarMode() {
        var next = ResponsiveLogic.sidebarModeForWindowWidth(win.effectiveWinWidth, win.sidebarMode);
        if (next !== win.sidebarMode) {
            win.sidebarMode = next;
        }
    }

    onEffectiveWinWidthChanged: _updateSidebarMode()
    property bool railSearchExpanded: false
    property string railTipText: ""
    property real railTipY: 0

    function _updateRailTip(hovered, label, sourceItem) {
        if (!win.compactRail || !hovered || !sourceItem) {
            if (!hovered && win.railTipText === label) {
                win.railTipText = "";
            }
            return;
        }
        var pt = sourceItem.mapToItem(rootSurface, 0, Math.round(sourceItem.height / 2));
        win.railTipY = Math.max(8, Math.min(rootSurface.height - 34, pt.y - 13));
        win.railTipText = label;
    }

    function _pageLoaderById(pageId) {
        let map = {
            "quickshell": quickshellPageLoader,
            "display": displayPageLoader,
            "input": inputPageLoader,
            "audio": audioPageLoader,
            "bluetooth": bluetoothPageLoader,
            "network": networkPageLoader,
            "themes": themesPageLoader,
            "power": powerPageLoader,
            "apps": defaultAppsPageLoader,
            "startup": startupPageLoader,
            "datetime": dateTimePageLoader,
            "sysinfo": systemPageLoader,
            "keyboard": keyboardPageLoader,
            "backups": backupsPageLoader,
            "user": userPageLoader
        };
        return map[String(pageId || "")] || null;
    }

    function activePageItem() {
        if (win.searchActive) return searchResultsPage;
        return win.pageItemById(win.currentPage) || optionsPage;
    }

    function pageItemById(pageId) {
        let pid = String(pageId || "");
        if (pid === "appearance" || pid === "desktop") return optionsPage;
        let loader = win._pageLoaderById(pid);
        return loader ? loader.item : null;
    }

    function _ensureServiceForPage(pageId, forceRefresh) {
        let pid = String(pageId || "appearance");
        let firstTime = !win._serviceLoaded[pid];
        if (!firstTime && !forceRefresh) {
            return;
        }
        if (firstTime) {
            const nextMap = Object.assign({}, win._serviceLoaded);
            nextMap[pid] = true;
            win._serviceLoaded = nextMap;
        }
        let reloaders = {
            "appearance": function() { if (!SettingsService.loading && !SettingsService.hasUnsavedChanges) SettingsService.reload(); },
            "desktop":    function() { if (!SettingsService.loading && !SettingsService.hasUnsavedChanges) SettingsService.reload(); },
            "quickshell": function() { if (!QuickshellService.loading && !QuickshellService.hasUnsavedChanges) QuickshellService.reload(); },
            "display":    function() { if (!DisplayService.loading && !DisplayService.hasDraftChanges && !DisplayService.countdownActive) DisplayService.reload(); },
            "input":      function() { if (!InputService.loading && !InputService.hasDraftChanges && !InputService.countdownActive) InputService.reload(); },
            "audio":      function() { if (!AudioService.loading && !AudioService.busy) AudioService.reload(!firstTime); },
            "bluetooth":  function() { if (!BluetoothService.loading && !BluetoothService.busy) BluetoothService.reload(!firstTime); },
            "network":    function() { if (!NetworkService.loading && !NetworkService.busy) NetworkService.reload(!firstTime); },
            "themes":     function() { if (!ThemesService.loading && !ThemesService.busy) ThemesService.reload(!firstTime); },
            "power":      function() { if (!PowerService.loading && !PowerService.busy) PowerService.reload(!firstTime); },
            "apps":       function() { if (!DefaultAppsService.loading && !DefaultAppsService.busy) DefaultAppsService.reload(); },
            "startup":    function() { if (!StartupService.loading && !StartupService.busy) StartupService.reload(); },
            "datetime":   function() { if (!DateTimeService.loading && !DateTimeService.busy) DateTimeService.reload(); },
            "sysinfo":    function() { if (!SystemService.loading) SystemService.reload(); },
            "keyboard":   function() { if (!KeyboardService.loading && !KeyboardService.busy) KeyboardService.reload(); },
            "backups":    function() { if (!BackupsService.loading && !BackupsService.busy) BackupsService.reload(); },
            "user":       function() { if (!UserService.loading && !UserService.busy) UserService.reload(); }
        };
        let fn = reloaders[pid];
        if (fn) fn();
    }

    onClosed: {
        if (win.reopening) {
            return;
        }
        win.discardAllChanges();
        win.unsavedPromptOpen = false;
        win._quitAfterSave = false;
        if (win.keepAlive) {
            win.visible = false;
        }
    }
    onVisibleChanged: {
        if (win.visible) {
            Deck.refreshTheme();
        } else {
            BluetoothService.stopScanIfActive();
        }
    }
    onCurrentPageChanged: {
        if (win.currentPage !== "bluetooth") {
            BluetoothService.stopScanIfActive();
        }
        win._markVisited(win.currentPage);
        win._ensureServiceForPage(win.currentPage, false);
    }

    Timer {
        id: reopenTimer
        interval: 16
        repeat: false
        onTriggered: {
            win.visible = true;
            win.reopening = false;
        }
    }

    Timer {
        id: idleExitTimer
        interval: Math.max(1000, win.idleExitSec * 1000)
        repeat: false
        running: win._canIdleExit
        onTriggered: {
            if (win._canIdleExit) {
                Qt.quit();
            }
        }
    }

    function openWindow() {
        win.reopening = true;
        win.visible = false;
        reopenTimer.restart();
        if (!SettingsService.loading && !SettingsService.hasUnsavedChanges) {
            SettingsService.reload();
        }
        win._ensureServiceForPage(win.currentPage, true);
    }

    function _maybeCompleteDeferredQuit() {
        if (win._quitAfterDiscard && !SettingsService.busy && !QuickshellService.busy) {
            win._quitAfterDiscard = false;
            _performClose();
            return;
        }
        if (win._quitAfterSave && !win.anySaveBusy) {
            if (!win.anyUnsavedChanges && !DisplayService.countdownActive && !InputService.countdownActive) {
                win._quitAfterSave = false;
                _performClose();
            } else {
                // Keep window open if a save failed or a 15s revert-guard confirmation is active
                win._quitAfterSave = false;
            }
        }
    }

    onAnySaveBusyChanged: win._maybeCompleteDeferredQuit()

    function _performClose() {
        reopenTimer.stop();
        win.reopening = false;
        win.unsavedPromptOpen = false;
        win._quitAfterSave = false;
        win._saveQueue = [];
        win._saveQueueRunning = false;
        if (win.keepAlive) {
            win.visible = false;
        } else {
            Qt.quit();
        }
    }

    function closeWindow(force) {
        if (!force && win.anyUnsavedChanges) {
            win.unsavedPromptOpen = true;
            return;
        }
        let discardedAsync = win.discardAllChanges();
        if (!win.keepAlive && (discardedAsync || SettingsService.busy || QuickshellService.busy)) {
            win.unsavedPromptOpen = false;
            win._quitAfterDiscard = true;
            win._maybeCompleteDeferredQuit();
            return;
        }
        _performClose();
    }

    function toggleWindow() {
        if (win.backingWindowVisible) {
            win.closeWindow(false);
        } else {
            win.openWindow();
        }
    }

    function navigate(pageId) {
        if (pageId) {
            if (globalSearch.text.length > 0) {
                globalSearch.text = "";
            }
            win.currentPage = String(pageId);
        }
    }

    CloseGuard {
        id: closeGuard
        recorderActive: StudioServices.RecorderService.active
        editDialogOpen: StudioServices.EditService.editDialogOpen
        dialogOpen: win.unsavedPromptOpen
            || DisplayService.countdownActive
            || InputService.countdownActive
            || BluetoothService.confirmOpen
            || NetworkService.confirmOpen
            || NetworkService.profileEditorOpen
            || PowerService.confirmOpen
            || QuickshellService.deleteConfirmOpen
            || StudioServices.EditService.dialogOpen
            || optionsPage.fontPickerOpen
            || !!(win._networkPage && win._networkPage.joinPromptOpen)
            || !!(win._userPage && win._userPage.passwordModalOpen)
        focusItem: rootSurface.Window.activeFocusItem
    }

    Component.onCompleted: {
        win._markVisited(win.currentPage);
        SettingsService.reload();
        QuickshellService.reload();
        UserService.reload();
        if (win._preloadAllServices) {
            DisplayService.reload();
            InputService.reload();
            AudioService.reload(false);
            BluetoothService.reload(false);
            NetworkService.reload(false);
            ThemesService.reload(false);
            PowerService.reload(false);
            DefaultAppsService.reload();
            StartupService.reload();
            DateTimeService.reload();
            BackupsService.reload();
            KeyboardService.reload();
            SystemService.reload();
            win._serviceLoaded = ({
                "appearance": true, "desktop": true, "quickshell": true, "display": true,
                "input": true, "audio": true, "bluetooth": true, "network": true,
                "themes": true, "power": true, "apps": true, "startup": true,
                "datetime": true, "keyboard": true, "backups": true, "sysinfo": true,
                "user": true
            });
        } else {
            win._ensureServiceForPage(win.currentPage, false);
        }
    }

    Binding {
        target: AudioService
        property: "pollingEnabled"
        value: win.visible && win.currentPage === "audio"
    }

    Binding {
        target: BluetoothService
        property: "pollingEnabled"
        value: win.visible && win.currentPage === "bluetooth"
    }

    Binding {
        target: NetworkService
        property: "pollingEnabled"
        value: win.visible && win.currentPage === "network"
    }

    Binding {
        target: ThemesService
        property: "pollingEnabled"
        value: win.visible && win.currentPage === "themes"
    }

    Binding {
        target: PowerService
        property: "pollingEnabled"
        value: win.visible && win.currentPage === "power"
    }

    Rectangle {
        id: rootSurface
        width: win.effectiveWinWidth
        height: win.effectiveWinHeight
        color: Deck.bg
        focus: true

        Keys.onEscapePressed: function(event) {
            if (win.compactRail && win.railSearchExpanded) {
                win.railSearchExpanded = false;
                event.accepted = true;
                return;
            }
            if (win.unsavedPromptOpen) {
                win.unsavedPromptOpen = false;
                event.accepted = true;
                return;
            }
            if (win.currentPage === "network" && win._networkPage && win._networkPage.joinPromptOpen) {
                win._networkPage.closeJoinPrompt();
                event.accepted = true;
                return;
            }
            if (win.currentPage === "keyboard") {
                if (StudioServices.EditService.dialogOpen) {
                    StudioServices.EditService.cancelDialog();
                    event.accepted = true;
                    return;
                }
                if (StudioServices.EditService.editDialogOpen && !StudioServices.RecorderService.active) {
                    StudioServices.EditService.closeEditDialog();
                    event.accepted = true;
                    return;
                }
            }
            if (win.currentPage === "apps" && win._defaultAppsPage && win._defaultAppsPage.handleEscape()) {
                event.accepted = true;
                return;
            }
            if (win.currentPage === "backups" && win._backupsPage && win._backupsPage.handleEscape()) {
                event.accepted = true;
                return;
            }
            if (win.currentPage === "user" && win._userPage && win._userPage.handleEscape()) {
                event.accepted = true;
                return;
            }
            if (closeGuard.escapeAllowed) {
                win.closeWindow(false);
                event.accepted = true;
            } else {
                event.accepted = false;
            }
        }

        Row {
            anchors.fill: parent
            anchors.bottomMargin: unsavedBar.visible ? unsavedBar.height : 0

            // Sidebar
            Rectangle {
                id: sidebarRect
                width: ResponsiveLogic.sidebarWidthForMode(win.sidebarMode)
                height: parent.height
                color: Deck.surface

                Column {
                    id: sidebarTopCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: Deck.space16
                    spacing: Deck.space16

                    // Brand Header
                    Row {
                        id: brandRow
                        spacing: 12
                        width: parent.width
                        topPadding: 4
                        bottomPadding: 4

                        Item {
                            width: win.compactRail ? parent.width : 34
                            height: 34

                            Rectangle {
                                x: win.compactRail ? Math.round((parent.width - width) / 2) : 0
                                width: 34
                                height: 34
                                radius: 9
                                color: Deck.alpha(Deck.accent, 0.15)
                                border.width: 1
                                border.color: Deck.accent

                                Text {
                                    anchors.centerIn: parent
                                    text: ""
                                    font.family: Deck.iconFontFamily
                                    font.pixelSize: 16
                                    color: Deck.accent
                                }
                            }
                        }

                        Text {
                            visible: !win.compactRail
                            objectName: "elideOk"
                            width: Math.max(0, parent.width - 46)
                            anchors.verticalCenter: parent.verticalCenter
                            text: AppInfo.appDisplayName
                            font.family: Deck.headingFontFamily
                            font.pixelSize: Deck.fontSizeLarge
                            font.weight: Font.Bold
                            color: Deck.fg
                            elide: Text.ElideRight
                        }
                    }

                    // Slot reserving space for inline SearchField when expanded/narrow, or search toggle icon when rail
                    Item {
                        id: searchSlotBox
                        width: parent.width
                        height: 34

                        Rectangle {
                            visible: win.compactRail
                            anchors.fill: parent
                            radius: 6
                            color: (win.railSearchExpanded || globalSearch.text.length > 0)
                                ? Deck.alpha(Deck.accent, 0.18)
                                : Deck.elevated
                            border.width: 1
                            border.color: (win.railSearchExpanded || globalSearch.text.length > 0)
                                ? Deck.accent
                                : Deck.alpha(Deck.muted, 0.25)

                            Text {
                                anchors.centerIn: parent
                                text: "󰍉"
                                font.family: Deck.iconFontFamily
                                font.pixelSize: 15
                                color: (win.railSearchExpanded || globalSearch.text.length > 0) ? Deck.accent : Deck.fg
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    win.railSearchExpanded = !win.railSearchExpanded;
                                    if (win.railSearchExpanded) {
                                        globalSearch.forceFocus();
                                    }
                                }
                            }
                        }
                    }
                }

                Flickable {
                    id: sidebarNavFlick
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: sidebarTopCol.bottom
                    anchors.topMargin: Deck.space8
                    anchors.bottom: parent.bottom
                    anchors.leftMargin: Deck.space12
                    anchors.rightMargin: Deck.space12
                    anchors.bottomMargin: Deck.space12
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    contentWidth: width
                    contentHeight: navCol.implicitHeight

                    Column {
                        id: navCol
                        width: sidebarNavFlick.width
                        spacing: 4

                        component SidebarGroupHeader: Item {
                            property string title: ""
                            property bool firstGroup: false
                            width: navCol.width
                            height: win.compactRail
                                ? (firstGroup ? 0 : 12)
                                : (firstGroup ? 22 : 30)

                            Rectangle {
                                visible: win.compactRail && !parent.firstGroup
                                anchors.centerIn: parent
                                width: Math.max(16, parent.width - 16)
                                height: 1
                                color: Deck.alpha(Deck.muted, 0.22)
                            }

                            Text {
                                visible: !win.compactRail
                                anchors.left: parent.left
                                anchors.leftMargin: 12
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 3
                                text: parent.title
                                font.family: Deck.smallFontFamily
                                font.pixelSize: Math.max(10, Deck.fontSizeSmall - 1)
                                font.weight: Font.DemiBold
                                color: Deck.alpha(Deck.muted, 0.72)
                            }
                        }

                        Repeater {
                            model: win.sidebarModel
                            delegate: Column {
                                id: groupCol
                                required property var modelData
                                required property int index
                                width: navCol.width
                                spacing: 4

                                SidebarGroupHeader {
                                    title: String(groupCol.modelData.group || "")
                                    firstGroup: groupCol.index === 0
                                }

                                Repeater {
                                    model: groupCol.modelData.items || []
                                    delegate: SidebarItem {
                                        id: navBtn
                                        required property var modelData
                                        width: groupCol.width
                                        icon: String(navBtn.modelData.icon || "")
                                        text: String(navBtn.modelData.label || "")
                                        compactRail: win.compactRail
                                        showRailTooltip: false
                                        active: !win.searchActive && (navBtn.modelData.matches || []).indexOf(win.currentPage) !== -1
                                        onRailHoverState: function(h, lbl, src) { win._updateRailTip(h, lbl, src); }
                                        onClicked: {
                                            globalSearch.text = "";
                                            win.railSearchExpanded = false;
                                            win.currentPage = String(navBtn.modelData.id || "appearance");
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // Main Content
            Item {
                id: mainContentItem
                width: parent.width - sidebarRect.width
                height: parent.height

                SearchResultsPage {
                    id: searchResultsPage
                    anchors.fill: parent
                    visible: win.searchActive
                    query: globalSearch.text
                    onOpenResult: function(pageId, subTab) {
                        globalSearch.text = "";
                        win.railSearchExpanded = false;
                        win.navigateToSubPage(pageId, subTab);
                    }
                }

                OptionsPage {
                    id: optionsPage
                    anchors.fill: parent
                    visible: !win.searchActive && (win.currentPage === "appearance" || win.currentPage === "desktop")
                    section: win.currentPage === "desktop" ? "desktop" : "appearance"
                    pageTitle: win.currentPage === "desktop" ? "Desktop Behavior" : "Appearance"
                    searchQuery: ""
                }

                Loader {
                    id: quickshellPageLoader
                    anchors.fill: parent
                    asynchronous: false
                    active: win._isPageActive("quickshell")
                    visible: !win.searchActive && win.currentPage === "quickshell"
                    source: "pages/QuickshellPage.qml"
                    onLoaded: win._applyPendingSubTab(item)
                }

                Loader {
                    id: displayPageLoader
                    anchors.fill: parent
                    asynchronous: false
                    active: win._isPageActive("display")
                    visible: !win.searchActive && win.currentPage === "display"
                    source: "pages/DisplayPage.qml"
                }

                Loader {
                    id: inputPageLoader
                    anchors.fill: parent
                    asynchronous: false
                    active: win._isPageActive("input")
                    visible: !win.searchActive && win.currentPage === "input"
                    source: "pages/InputPage.qml"
                    onLoaded: win._applyPendingSubTab(item)
                }

                Loader {
                    id: audioPageLoader
                    anchors.fill: parent
                    asynchronous: false
                    active: win._isPageActive("audio")
                    visible: !win.searchActive && win.currentPage === "audio"
                    source: "pages/AudioPage.qml"
                }

                Loader {
                    id: bluetoothPageLoader
                    anchors.fill: parent
                    asynchronous: false
                    active: win._isPageActive("bluetooth")
                    visible: !win.searchActive && win.currentPage === "bluetooth"
                    source: "pages/BluetoothPage.qml"
                }

                Loader {
                    id: networkPageLoader
                    anchors.fill: parent
                    asynchronous: false
                    active: win._isPageActive("network")
                    visible: !win.searchActive && win.currentPage === "network"
                    source: "pages/NetworkPage.qml"
                    onLoaded: win._applyPendingSubTab(item)
                }

                Loader {
                    id: themesPageLoader
                    anchors.fill: parent
                    asynchronous: false
                    active: win._isPageActive("themes")
                    visible: !win.searchActive && win.currentPage === "themes"
                    source: "pages/ThemesPage.qml"
                    onLoaded: win._applyPendingSubTab(item)
                }

                Loader {
                    id: powerPageLoader
                    anchors.fill: parent
                    asynchronous: false
                    active: win._isPageActive("power")
                    visible: !win.searchActive && win.currentPage === "power"
                    source: "pages/PowerPage.qml"
                }

                Loader {
                    id: defaultAppsPageLoader
                    anchors.fill: parent
                    asynchronous: false
                    active: win._isPageActive("apps")
                    visible: !win.searchActive && win.currentPage === "apps"
                    source: "pages/DefaultAppsPage.qml"
                }

                Connections {
                    target: defaultAppsPageLoader.item
                    ignoreUnknownSignals: true
                    function onNavigateRequested(pageId, subTab) { win.navigateToSubPage(pageId, subTab); }
                }

                Loader {
                    id: startupPageLoader
                    anchors.fill: parent
                    asynchronous: false
                    active: win._isPageActive("startup")
                    visible: !win.searchActive && win.currentPage === "startup"
                    source: "pages/StartupPage.qml"
                    onLoaded: win._applyPendingSubTab(item)
                }

                Connections {
                    target: startupPageLoader.item
                    ignoreUnknownSignals: true
                    function onNavigateRequested(pageId, subTab) { win.navigateToSubPage(pageId, subTab); }
                }

                Loader {
                    id: dateTimePageLoader
                    anchors.fill: parent
                    asynchronous: false
                    active: win._isPageActive("datetime")
                    visible: !win.searchActive && win.currentPage === "datetime"
                    source: "pages/DateTimePage.qml"
                }

                Connections {
                    target: dateTimePageLoader.item
                    ignoreUnknownSignals: true
                    function onNavigateRequested(pageId, subTab) { win.navigateToSubPage(pageId, subTab); }
                }

                Loader {
                    id: systemPageLoader
                    anchors.fill: parent
                    asynchronous: false
                    active: win._isPageActive("sysinfo")
                    visible: !win.searchActive && win.currentPage === "sysinfo"
                    source: "pages/SystemPage.qml"
                    onLoaded: win._applyPendingSubTab(item)
                }

                Connections {
                    target: systemPageLoader.item
                    ignoreUnknownSignals: true
                    function onNavigateRequested(pageId, subTab) { win.navigateToSubPage(pageId, subTab); }
                }

                Loader {
                    id: keyboardPageLoader
                    anchors.fill: parent
                    asynchronous: false
                    active: win._isPageActive("keyboard")
                    visible: !win.searchActive && win.currentPage === "keyboard"
                    source: "pages/KeyboardPage.qml"
                }

                Loader {
                    id: backupsPageLoader
                    anchors.fill: parent
                    asynchronous: false
                    active: win._isPageActive("backups")
                    visible: !win.searchActive && win.currentPage === "backups"
                    source: "pages/BackupsPage.qml"
                }

                Connections {
                    target: backupsPageLoader.item
                    ignoreUnknownSignals: true
                    function onNavigateRequested(pageId, subTab) { win.navigateToSubPage(pageId, subTab); }
                }

                Loader {
                    id: userPageLoader
                    anchors.fill: parent
                    asynchronous: false
                    active: win._isPageActive("user")
                    visible: !win.searchActive && win.currentPage === "user"
                    source: "pages/UserPage.qml"
                }
            }
        }

        // Single persistent SearchField (inline in full/narrow sidebar, floating overlay in compactRail mode)
        SearchField {
            id: globalSearch
            z: 40
            visible: !win.compactRail || win.railSearchExpanded || text.length > 0
            x: win.compactRail ? (sidebarRect.width + Deck.space8) : (sidebarRect.x + Deck.space16)
            y: Deck.space16 + brandRow.height + Deck.space16
            width: win.compactRail
                ? Math.min(280, Math.max(180, rootSurface.width - sidebarRect.width - Deck.space16))
                : (sidebarRect.width - Deck.space16 * 2)
            height: 34
            placeholder: "Search settings..."
        }

        // Rail hover tooltip rendered above content outside Flickable clipping
        Rectangle {
            visible: win.compactRail && win.railTipText.length > 0
            z: 45
            x: sidebarRect.width + 8
            y: win.railTipY
            width: railOverlayTipTxt.implicitWidth + 16
            height: 26
            radius: 6
            color: Deck.elevated
            border.width: 1
            border.color: Deck.alpha(Deck.accent, 0.5)

            Text {
                id: railOverlayTipTxt
                anchors.centerIn: parent
                text: win.railTipText
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.fg
            }
        }

        // Unsaved-changes bottom bar
        Rectangle {
            id: unsavedBar
            visible: win.anyUnsavedChanges
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: unsavedInner.implicitHeight + Deck.space16
            color: Deck.surface
            border.width: 1
            border.color: Deck.alpha(Deck.accent, 0.35)

            Item {
                id: unsavedInner
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.leftMargin: Deck.space16
                anchors.rightMargin: Deck.space16
                anchors.topMargin: Deck.space8

                readonly property real actionsNaturalW: discardBtn.implicitWidth + Deck.space8 + saveBtn.implicitWidth
                readonly property bool stacked: (unsavedMsgMetrics.advanceWidth + Deck.space12 + actionsNaturalW > unsavedInner.width)

                implicitHeight: stacked
                    ? (unsavedTxt.implicitHeight + Deck.space8 + actionsRow.implicitHeight)
                    : Math.max(unsavedTxt.implicitHeight, actionsRow.implicitHeight)
                height: implicitHeight

                TextMetrics {
                    id: unsavedMsgMetrics
                    font.family: Deck.smallFontFamily
                    font.pixelSize: Deck.fontSizeSmall
                    text: unsavedTxt.text
                }

                Text {
                    id: unsavedTxt
                    x: 0
                    y: unsavedInner.stacked ? 0 : Math.max(0, Math.round((unsavedInner.implicitHeight - height) / 2))
                    width: unsavedInner.stacked
                        ? unsavedInner.width
                        : Math.max(0, unsavedInner.width - unsavedInner.actionsNaturalW - Deck.space12)
                    text: win.unsavedSummaryText
                    font.family: Deck.smallFontFamily
                    font.pixelSize: Deck.fontSizeSmall
                    color: Deck.warning
                    wrapMode: Text.WordWrap
                }

                Flow {
                    id: actionsRow
                    x: unsavedInner.stacked ? 0 : Math.max(0, unsavedInner.width - width)
                    y: unsavedInner.stacked
                        ? (unsavedTxt.implicitHeight + Deck.space8)
                        : Math.max(0, Math.round((unsavedInner.implicitHeight - height) / 2))
                    width: unsavedInner.stacked ? unsavedInner.width : unsavedInner.actionsNaturalW
                    spacing: Deck.space8

                    ActionButton {
                        id: discardBtn
                        text: "Discard"
                        compact: true
                        enabled: !win.anySaveBusy && !win.anyCountdownActive
                        onClicked: win.discardAllChanges()
                    }

                    ActionButton {
                        id: saveBtn
                        text: win.saveButtonLabel
                        variant: "accent"
                        compact: true
                        enabled: win.canSaveAll
                        onClicked: win.saveAllChanges(false)
                    }
                }
            }
        }

        // Auto-dismissing floating mini notification for save/reload status
        Rectangle {
            id: statusToast
            readonly property bool shown: win.activeStatusMessage.length > 0 && !win.anyUnsavedChanges
            property string lastText: ""

            Connections {
                target: win
                function onActiveStatusMessageChanged() {
                    if (win.activeStatusMessage.length > 0) {
                        statusToast.lastText = win.activeStatusMessage;
                    }
                }
            }

            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.rightMargin: Deck.space16
            anchors.bottomMargin: Deck.space16
            width: statusToastRow.implicitWidth + 24
            height: 32
            radius: 16
            color: Deck.elevated
            border.width: 1
            border.color: Deck.alpha(Deck.accent, 0.45)
            z: 80
            opacity: shown ? 1.0 : 0.0
            visible: opacity > 0.01

            transform: Translate {
                y: statusToast.shown ? 0 : 8
                Behavior on y { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
            }

            Behavior on opacity { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }

            Row {
                id: statusToastRow
                anchors.centerIn: parent
                spacing: 8

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "󰄬"
                    font.family: Deck.iconFontFamily
                    font.pixelSize: 12
                    font.weight: Font.Bold
                    color: Deck.accent
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: statusToast.lastText
                    font.family: Deck.smallFontFamily
                    font.pixelSize: Deck.fontSizeSmall
                    font.weight: Font.Medium
                    color: Deck.fg
                }
            }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    SettingsService.statusMessage = "";
                    QuickshellService.statusMessage = "";
                    UserService.statusMessage = "";
                    DateTimeService.statusMessage = "";
                    PowerService.statusMessage = "";
                }
            }
        }

        // Unsaved changes close confirmation modal
        Rectangle {
            anchors.fill: parent
            visible: win.unsavedPromptOpen
            color: Deck.alpha(Deck.bg, 0.72)
            z: 20

            MouseArea { anchors.fill: parent }

            Rectangle {
                anchors.centerIn: parent
                width: Math.min(460, parent.width - Deck.space24)
                height: promptCol.implicitHeight + 36
                radius: Deck.radius
                color: Deck.surface
                border.width: 1
                border.color: Deck.accent

                Column {
                    id: promptCol
                    anchors.fill: parent
                    anchors.margins: 18
                    spacing: 12

                    Text {
                        width: parent.width
                        text: "Unsaved Changes"
                        font.family: Deck.fontFamily
                        font.pixelSize: Deck.fontSizeLarge
                        font.weight: Font.Bold
                        color: Deck.fg
                        wrapMode: Text.WordWrap
                    }

                    Text {
                        width: parent.width
                        text: win.unsavedSummaryText + " Save before closing, discard them, or keep editing?"
                        font.family: Deck.fontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        color: Deck.muted
                        wrapMode: Text.WordWrap
                    }

                    Flow {
                        width: parent.width
                        layoutDirection: Qt.RightToLeft
                        spacing: 8

                        ActionButton {
                            text: win.anyRevertGuardPending ? "Apply & Keep Open" : "Save & Close"
                            variant: "accent"
                            compact: true
                            enabled: win.canSaveAll
                            onClicked: win.saveAllChanges(!win.anyRevertGuardPending)
                        }

                        ActionButton {
                            text: "Discard & Close"
                            variant: "danger"
                            compact: true
                            onClicked: win.closeWindow(true)
                        }

                        ActionButton {
                            text: "Keep Editing"
                            compact: true
                            onClicked: win.unsavedPromptOpen = false
                        }
                    }
                }
            }
        }

        // Shared 15s Confirm-or-Revert Countdown Modal (Display & Input)
        Rectangle {
            readonly property bool inputModal: InputService.countdownActive && !DisplayService.countdownActive
            readonly property bool modalBusy: inputModal ? InputService.busy : DisplayService.busy
            readonly property int modalSecs: inputModal ? InputService.remainingSeconds : DisplayService.remainingSeconds
            anchors.fill: parent
            visible: DisplayService.countdownActive || InputService.countdownActive
            color: Deck.alpha(Deck.bg, 0.78)
            z: 30

            MouseArea { anchors.fill: parent }

            Rectangle {
                anchors.centerIn: parent
                width: Math.min(440, parent.width - Deck.space24)
                height: displayConfirmCol.implicitHeight + 36
                radius: Deck.radius
                color: Deck.surface
                border.width: 1
                border.color: Deck.accent

                Column {
                    id: displayConfirmCol
                    anchors.fill: parent
                    anchors.margins: 18
                    spacing: 12

                    Text {
                        width: parent.width
                        text: parent.parent.parent.inputModal ? "Keep these input settings?" : "Keep these display settings?"
                        font.family: Deck.fontFamily
                        font.pixelSize: Deck.fontSizeLarge
                        font.weight: Font.Bold
                        color: Deck.fg
                        wrapMode: Text.WordWrap
                    }

                    Text {
                        width: parent.width
                        text: "Reverting automatically in " + parent.parent.parent.modalSecs + "s unless confirmed."
                        font.family: Deck.fontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        color: Deck.warning
                        wrapMode: Text.WordWrap
                    }

                    Flow {
                        width: parent.width
                        layoutDirection: Qt.RightToLeft
                        spacing: 8

                        ActionButton {
                            text: "Keep changes"
                            variant: "accent"
                            compact: true
                            enabled: !parent.parent.parent.parent.modalBusy
                            onClicked: {
                                if (parent.parent.parent.parent.inputModal) {
                                    InputService.keepChanges();
                                } else {
                                    DisplayService.keepChanges();
                                }
                            }
                        }

                        ActionButton {
                            text: "Revert now"
                            variant: "danger"
                            compact: true
                            enabled: !parent.parent.parent.parent.modalBusy
                            onClicked: {
                                if (parent.parent.parent.parent.inputModal) {
                                    InputService.revertChanges();
                                } else {
                                    DisplayService.revertChanges();
                                }
                            }
                        }
                    }
                }
            }
        }

        // Delete Saved Profile Confirmation Modal
        Rectangle {
            anchors.fill: parent
            visible: QuickshellService.deleteConfirmOpen
            color: Deck.alpha(Deck.bg, 0.72)
            z: 36
            focus: QuickshellService.deleteConfirmOpen

            Keys.onEscapePressed: function(event) {
                QuickshellService.cancelDeleteProfile();
                event.accepted = true;
            }

            MouseArea {
                anchors.fill: parent
                onClicked: QuickshellService.cancelDeleteProfile()
            }

            Rectangle {
                anchors.centerIn: parent
                width: Math.min(440, parent.width - Deck.space24)
                height: delProfCol.implicitHeight + 36
                radius: Deck.radius
                color: Deck.surface
                border.width: 1
                border.color: Deck.critical

                MouseArea { anchors.fill: parent }

                Column {
                    id: delProfCol
                    anchors.fill: parent
                    anchors.margins: 18
                    spacing: 12

                    Text {
                        width: parent.width
                        text: "Delete profile?"
                        font.family: Deck.headingFontFamily
                        font.pixelSize: Deck.fontSizeLarge
                        font.weight: Font.Bold
                        color: Deck.fg
                        wrapMode: Text.WordWrap
                    }

                    Text {
                        width: parent.width
                        text: 'Are you sure you want to delete "' + QuickshellService.deleteTargetName + '"? This cannot be undone.'
                        font.family: Deck.smallFontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        color: Deck.muted
                        wrapMode: Text.WordWrap
                    }

                    Flow {
                        width: parent.width
                        layoutDirection: Qt.RightToLeft
                        spacing: 8

                        ActionButton {
                            text: "Delete Profile"
                            variant: "danger"
                            compact: true
                            enabled: !QuickshellService.busy
                            onClicked: QuickshellService.confirmDeleteProfile()
                        }

                        ActionButton {
                            text: "Cancel"
                            compact: true
                            onClicked: QuickshellService.cancelDeleteProfile()
                        }
                    }
                }
            }
        }
    }
}
