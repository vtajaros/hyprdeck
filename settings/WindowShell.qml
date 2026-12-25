import QtQuick
import Quickshell
import "theme"
import "shared_components"
import "components"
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
        && !SettingsService.busy
        && !QuickshellService.busy
        && !DisplayService.countdownActive
        && !InputService.countdownActive
    property bool reopening: false
    property bool unsavedPromptOpen: false
    property bool _quitAfterDiscard: false
    property string currentPage: Deck.env("SETTINGS_PAGE") || "appearance"
    property string pendingSubTab: ""

    function navigateToSubPage(pageId, subTab) {
        win.pendingSubTab = String(subTab || "");
        win.currentPage = String(pageId || "appearance");
        win._ensureServiceForPage(win.currentPage, false);
        var pg = win.pageItemById(win.currentPage);
        if (pg && win.pendingSubTab.length > 0 && pg.hasOwnProperty("activeSubTab")) {
            pg.activeSubTab = win.pendingSubTab;
            win.pendingSubTab = "";
        }
    }
    readonly property bool anyUnsavedChanges: SettingsService.hasUnsavedChanges || QuickshellService.hasUnsavedChanges || Deck.hasUnsavedTypography
    readonly property string activeStatusMessage: SettingsService.statusMessage.length > 0
        ? SettingsService.statusMessage
        : QuickshellService.statusMessage
    readonly property bool _preloadAllServices: Deck.env("SETTINGS_DEBUG") === "1"
    property var _serviceLoaded: ({})
    readonly property var inputPageRef: inputPageLoader.item
    readonly property var _networkPage: networkPageLoader.item
    readonly property var _defaultAppsPage: defaultAppsPageLoader.item
    readonly property var _backupsPage: backupsPageLoader.item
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

    function activePageItem() {
        if (globalSearch.text.trim().length > 0) return optionsPage;
        if (win.currentPage === "appearance" || win.currentPage === "desktop") return optionsPage;
        if (win.currentPage === "quickshell") return quickshellPageLoader.item;
        if (win.currentPage === "display") return displayPageLoader.item;
        if (win.currentPage === "input") return inputPageLoader.item;
        if (win.currentPage === "audio") return audioPageLoader.item;
        if (win.currentPage === "bluetooth") return bluetoothPageLoader.item;
        if (win.currentPage === "network") return networkPageLoader.item;
        if (win.currentPage === "themes") return themesPageLoader.item;
        if (win.currentPage === "power") return powerPageLoader.item;
        if (win.currentPage === "apps") return defaultAppsPageLoader.item;
        if (win.currentPage === "startup") return startupPageLoader.item;
        if (win.currentPage === "datetime") return dateTimePageLoader.item;
        if (win.currentPage === "sysinfo") return systemPageLoader.item;
        if (win.currentPage === "keyboard") return keyboardPageLoader.item;
        if (win.currentPage === "backups") return backupsPageLoader.item;
        return optionsPage;
    }

    function pageItemById(pageId) {
        if (pageId === "appearance" || pageId === "desktop") return optionsPage;
        if (pageId === "quickshell") return quickshellPageLoader.item;
        if (pageId === "display") return displayPageLoader.item;
        if (pageId === "input") return inputPageLoader.item;
        if (pageId === "audio") return audioPageLoader.item;
        if (pageId === "bluetooth") return bluetoothPageLoader.item;
        if (pageId === "network") return networkPageLoader.item;
        if (pageId === "themes") return themesPageLoader.item;
        if (pageId === "power") return powerPageLoader.item;
        if (pageId === "apps") return defaultAppsPageLoader.item;
        if (pageId === "startup") return startupPageLoader.item;
        if (pageId === "datetime") return dateTimePageLoader.item;
        if (pageId === "sysinfo") return systemPageLoader.item;
        if (pageId === "keyboard") return keyboardPageLoader.item;
        if (pageId === "backups") return backupsPageLoader.item;
        return null;
    }

    function _ensureServiceForPage(pageId, forceRefresh) {
        var pid = String(pageId || "appearance");
        var firstTime = !win._serviceLoaded[pid];
        if (!firstTime && !forceRefresh) {
            return;
        }
        if (firstTime) {
            const nextMap = Object.assign({}, win._serviceLoaded);
            nextMap[pid] = true;
            win._serviceLoaded = nextMap;
        }
        if (pid === "appearance" || pid === "desktop") {
            if (!SettingsService.loading && !SettingsService.hasUnsavedChanges) {
                SettingsService.reload();
            }
        } else if (pid === "quickshell") {
            if (!QuickshellService.loading && !QuickshellService.hasUnsavedChanges) {
                QuickshellService.reload();
            }
        } else if (pid === "display") {
            if (!DisplayService.loading && !DisplayService.hasDraftChanges && !DisplayService.countdownActive) {
                DisplayService.reload();
            }
        } else if (pid === "input") {
            if (!InputService.loading && !InputService.hasDraftChanges && !InputService.countdownActive) {
                InputService.reload();
            }
        } else if (pid === "audio") {
            if (!AudioService.loading && !AudioService.busy) {
                AudioService.reload(!firstTime);
            }
        } else if (pid === "bluetooth") {
            if (!BluetoothService.loading && !BluetoothService.busy) {
                BluetoothService.reload(!firstTime);
            }
        } else if (pid === "network") {
            if (!NetworkService.loading && !NetworkService.busy) {
                NetworkService.reload(!firstTime);
            }
        } else if (pid === "themes") {
            if (!ThemesService.loading && !ThemesService.busy) {
                ThemesService.reload(!firstTime);
            }
        } else if (pid === "power") {
            if (!PowerService.loading && !PowerService.busy) {
                PowerService.reload(!firstTime);
            }
        } else if (pid === "apps") {
            if (!DefaultAppsService.loading && !DefaultAppsService.busy) {
                DefaultAppsService.reload();
            }
        } else if (pid === "startup") {
            if (!StartupService.loading && !StartupService.busy) {
                StartupService.reload();
            }
        } else if (pid === "datetime") {
            if (!DateTimeService.loading && !DateTimeService.busy) {
                DateTimeService.reload();
            }
        } else if (pid === "sysinfo") {
            if (!SystemService.loading) {
                SystemService.reload();
            }
        } else if (pid === "keyboard") {
            if (!KeyboardService.loading && !KeyboardService.busy) {
                KeyboardService.reload();
            }
        } else if (pid === "backups") {
            if (!BackupsService.loading && !BackupsService.busy) {
                BackupsService.reload();
            }
        }
    }

    onClosed: {
        if (win.reopening) {
            return;
        }
        if (SettingsService.hasUnsavedChanges) {
            SettingsService.discard();
        }
        if (QuickshellService.hasUnsavedChanges) {
            QuickshellService.discard();
        }
        if (Deck.hasUnsavedTypography) {
            Deck.discardTypography();
        }
        win.unsavedPromptOpen = false;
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
        }
    }

    Connections {
        target: SettingsService
        function onBusyChanged() { win._maybeCompleteDeferredQuit(); }
    }

    Connections {
        target: QuickshellService
        function onBusyChanged() { win._maybeCompleteDeferredQuit(); }
    }

    function _performClose() {
        reopenTimer.stop();
        win.reopening = false;
        win.unsavedPromptOpen = false;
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
        var discardedAsync = false;
        if (SettingsService.hasUnsavedChanges) {
            SettingsService.discard();
            discardedAsync = true;
        }
        if (QuickshellService.hasUnsavedChanges) {
            QuickshellService.discard();
            discardedAsync = true;
        }
        if (Deck.hasUnsavedTypography) {
            Deck.discardTypography();
        }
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
        focusItem: rootSurface.Window.activeFocusItem
    }

    Component.onCompleted: {
        SettingsService.reload();
        QuickshellService.reload();
        if (win._preloadAllServices) {
            DisplayService.reload();
            InputService.reload();
            AudioService.reload(false);
            BluetoothService.reload(false);
            NetworkService.reload(false);
            ThemesService.reload(false);
            PowerService.reload(false);
            DefaultAppsService.reload();
            BackupsService.reload();
            KeyboardService.reload();
            SystemService.reload();
            win._serviceLoaded = ({
                "appearance": true, "desktop": true, "quickshell": true, "display": true,
                "input": true, "audio": true, "bluetooth": true, "network": true,
                "themes": true, "power": true, "apps": true, "keyboard": true,
                "backups": true, "sysinfo": true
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

                        Column {
                            visible: !win.compactRail
                            width: Math.max(0, parent.width - 46)
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 2

                            Text {
                                objectName: "elideOk"
                                width: parent.width
                                text: AppInfo.appDisplayName
                                font.family: Deck.headingFontFamily
                                font.pixelSize: Deck.fontSizeLarge
                                font.weight: Font.Bold
                                color: Deck.fg
                                elide: Text.ElideRight
                            }

                            Text {
                                objectName: "elideOk"
                                width: parent.width
                                text: AppInfo.subtitle
                                font.family: Deck.smallFontFamily
                                font.pixelSize: Deck.fontSizeSmall
                                color: Deck.muted
                                elide: Text.ElideRight
                            }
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

                        // Group 1: Desktop
                        SidebarGroupHeader { title: "Desktop"; firstGroup: true }

                        SidebarItem {
                            width: parent.width
                            icon: "󰃟"
                            text: "Appearance"
                            compactRail: win.compactRail
                            showRailTooltip: false
                            active: (win.currentPage === "appearance" || win.currentPage === "desktop") && globalSearch.text.trim().length === 0
                            onRailHoverState: function(h, lbl, src) { win._updateRailTip(h, lbl, src); }
                            onClicked: {
                                globalSearch.text = "";
                                win.railSearchExpanded = false;
                                win.currentPage = "appearance";
                            }
                        }

                        SidebarItem {
                            width: parent.width
                            icon: "󰏘"
                            text: "Themes"
                            compactRail: win.compactRail
                            showRailTooltip: false
                            active: win.currentPage === "themes" && globalSearch.text.trim().length === 0
                            onRailHoverState: function(h, lbl, src) { win._updateRailTip(h, lbl, src); }
                            onClicked: {
                                globalSearch.text = "";
                                win.railSearchExpanded = false;
                                win.currentPage = "themes";
                                ThemesService.reload(false);
                            }
                        }

                        SidebarItem {
                            width: parent.width
                            icon: "󱔓"
                            text: "Quickshell"
                            compactRail: win.compactRail
                            showRailTooltip: false
                            active: win.currentPage === "quickshell" && globalSearch.text.trim().length === 0
                            onRailHoverState: function(h, lbl, src) { win._updateRailTip(h, lbl, src); }
                            onClicked: {
                                globalSearch.text = "";
                                win.railSearchExpanded = false;
                                win.currentPage = "quickshell";
                            }
                        }

                        // Group 2: Hardware & Network
                        SidebarGroupHeader { title: "Hardware & Network" }

                        SidebarItem {
                            width: parent.width
                            icon: "󰍹"
                            text: "Display"
                            compactRail: win.compactRail
                            showRailTooltip: false
                            active: win.currentPage === "display" && globalSearch.text.trim().length === 0
                            onRailHoverState: function(h, lbl, src) { win._updateRailTip(h, lbl, src); }
                            onClicked: {
                                globalSearch.text = "";
                                win.railSearchExpanded = false;
                                win.currentPage = "display";
                            }
                        }

                        SidebarItem {
                            width: parent.width
                            icon: "󰌌"
                            text: "Input"
                            compactRail: win.compactRail
                            showRailTooltip: false
                            active: win.currentPage === "input" && globalSearch.text.trim().length === 0
                            onRailHoverState: function(h, lbl, src) { win._updateRailTip(h, lbl, src); }
                            onClicked: {
                                globalSearch.text = "";
                                win.railSearchExpanded = false;
                                win.currentPage = "input";
                            }
                        }

                        SidebarItem {
                            width: parent.width
                            icon: "󰕾"
                            text: "Audio"
                            compactRail: win.compactRail
                            showRailTooltip: false
                            active: win.currentPage === "audio" && globalSearch.text.trim().length === 0
                            onRailHoverState: function(h, lbl, src) { win._updateRailTip(h, lbl, src); }
                            onClicked: {
                                globalSearch.text = "";
                                win.railSearchExpanded = false;
                                win.currentPage = "audio";
                                AudioService.reload(false);
                            }
                        }

                        SidebarItem {
                            width: parent.width
                            icon: "󰖩"
                            text: "Network"
                            compactRail: win.compactRail
                            showRailTooltip: false
                            active: win.currentPage === "network" && globalSearch.text.trim().length === 0
                            onRailHoverState: function(h, lbl, src) { win._updateRailTip(h, lbl, src); }
                            onClicked: {
                                globalSearch.text = "";
                                win.railSearchExpanded = false;
                                win.currentPage = "network";
                                NetworkService.reload(false);
                            }
                        }

                        SidebarItem {
                            width: parent.width
                            icon: "󰂯"
                            text: "Bluetooth"
                            compactRail: win.compactRail
                            showRailTooltip: false
                            active: win.currentPage === "bluetooth" && globalSearch.text.trim().length === 0
                            onRailHoverState: function(h, lbl, src) { win._updateRailTip(h, lbl, src); }
                            onClicked: {
                                globalSearch.text = "";
                                win.railSearchExpanded = false;
                                win.currentPage = "bluetooth";
                                BluetoothService.reload(false);
                            }
                        }

                        SidebarItem {
                            width: parent.width
                            icon: "󰁹"
                            text: "Power"
                            compactRail: win.compactRail
                            showRailTooltip: false
                            active: win.currentPage === "power" && globalSearch.text.trim().length === 0
                            onRailHoverState: function(h, lbl, src) { win._updateRailTip(h, lbl, src); }
                            onClicked: {
                                globalSearch.text = "";
                                win.railSearchExpanded = false;
                                win.currentPage = "power";
                                PowerService.reload(false);
                            }
                        }

                        // Group 3: System
                        SidebarGroupHeader { title: "System" }

                        SidebarItem {
                            width: parent.width
                            icon: "󰀻"
                            text: "Apps & Startup"
                            compactRail: win.compactRail
                            showRailTooltip: false
                            active: (win.currentPage === "apps" || win.currentPage === "startup") && globalSearch.text.trim().length === 0
                            onRailHoverState: function(h, lbl, src) { win._updateRailTip(h, lbl, src); }
                            onClicked: {
                                globalSearch.text = "";
                                win.railSearchExpanded = false;
                                win.currentPage = "apps";
                                DefaultAppsService.reload();
                            }
                        }

                        SidebarItem {
                            width: parent.width
                            icon: "󰌌"
                            text: "Keyboard Shortcuts"
                            compactRail: win.compactRail
                            showRailTooltip: false
                            active: win.currentPage === "keyboard" && globalSearch.text.trim().length === 0
                            onRailHoverState: function(h, lbl, src) { win._updateRailTip(h, lbl, src); }
                            onClicked: {
                                globalSearch.text = "";
                                win.railSearchExpanded = false;
                                win.currentPage = "keyboard";
                            }
                        }

                        SidebarItem {
                            width: parent.width
                            icon: "󰋼"
                            text: "System"
                            compactRail: win.compactRail
                            showRailTooltip: false
                            active: (win.currentPage === "sysinfo" || win.currentPage === "datetime" || win.currentPage === "backups") && globalSearch.text.trim().length === 0
                            onRailHoverState: function(h, lbl, src) { win._updateRailTip(h, lbl, src); }
                            onClicked: {
                                globalSearch.text = "";
                                win.railSearchExpanded = false;
                                win.currentPage = "sysinfo";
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

                OptionsPage {
                    id: optionsPage
                    anchors.fill: parent
                    visible: globalSearch.text.trim().length > 0 || win.currentPage === "appearance" || win.currentPage === "desktop"
                    section: win.currentPage === "desktop" ? "desktop" : "appearance"
                    pageTitle: win.currentPage === "desktop" ? "Desktop Behavior" : "Appearance"
                    searchQuery: globalSearch.text
                }

                Loader {
                    id: quickshellPageLoader
                    anchors.fill: parent
                    asynchronous: false
                    active: globalSearch.text.trim().length === 0 && win.currentPage === "quickshell"
                    visible: active
                    source: "pages/QuickshellPage.qml"
                }

                Loader {
                    id: displayPageLoader
                    anchors.fill: parent
                    asynchronous: false
                    active: globalSearch.text.trim().length === 0 && win.currentPage === "display"
                    visible: active
                    source: "pages/DisplayPage.qml"
                }

                Loader {
                    id: inputPageLoader
                    anchors.fill: parent
                    asynchronous: false
                    active: globalSearch.text.trim().length === 0 && win.currentPage === "input"
                    visible: active
                    source: "pages/InputPage.qml"
                }

                Loader {
                    id: audioPageLoader
                    anchors.fill: parent
                    asynchronous: false
                    active: globalSearch.text.trim().length === 0 && win.currentPage === "audio"
                    visible: active
                    source: "pages/AudioPage.qml"
                }

                Loader {
                    id: bluetoothPageLoader
                    anchors.fill: parent
                    asynchronous: false
                    active: globalSearch.text.trim().length === 0 && win.currentPage === "bluetooth"
                    visible: active
                    source: "pages/BluetoothPage.qml"
                }

                Loader {
                    id: networkPageLoader
                    anchors.fill: parent
                    asynchronous: false
                    active: globalSearch.text.trim().length === 0 && win.currentPage === "network"
                    visible: active
                    source: "pages/NetworkPage.qml"
                }

                Loader {
                    id: themesPageLoader
                    anchors.fill: parent
                    asynchronous: false
                    active: globalSearch.text.trim().length === 0 && win.currentPage === "themes"
                    visible: active
                    source: "pages/ThemesPage.qml"
                }

                Loader {
                    id: powerPageLoader
                    anchors.fill: parent
                    asynchronous: false
                    active: globalSearch.text.trim().length === 0 && win.currentPage === "power"
                    visible: active
                    source: "pages/PowerPage.qml"
                }

                Loader {
                    id: defaultAppsPageLoader
                    anchors.fill: parent
                    asynchronous: false
                    active: globalSearch.text.trim().length === 0 && win.currentPage === "apps"
                    visible: active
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
                    active: globalSearch.text.trim().length === 0 && win.currentPage === "startup"
                    visible: active
                    source: "pages/StartupPage.qml"
                    onLoaded: {
                        if (item && win.pendingSubTab.length > 0 && item.hasOwnProperty("activeSubTab")) {
                            item.activeSubTab = win.pendingSubTab;
                            win.pendingSubTab = "";
                        }
                    }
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
                    active: globalSearch.text.trim().length === 0 && win.currentPage === "datetime"
                    visible: active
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
                    active: globalSearch.text.trim().length === 0 && win.currentPage === "sysinfo"
                    visible: active
                    source: "pages/SystemPage.qml"
                    onLoaded: {
                        if (item && win.pendingSubTab.length > 0 && item.hasOwnProperty("activeSubTab")) {
                            item.activeSubTab = win.pendingSubTab;
                            win.pendingSubTab = "";
                        }
                    }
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
                    active: globalSearch.text.trim().length === 0 && win.currentPage === "keyboard"
                    visible: active
                    source: "pages/KeyboardPage.qml"
                }

                Loader {
                    id: backupsPageLoader
                    anchors.fill: parent
                    asynchronous: false
                    active: globalSearch.text.trim().length === 0 && win.currentPage === "backups"
                    visible: active
                    source: "pages/BackupsPage.qml"
                }

                Connections {
                    target: backupsPageLoader.item
                    ignoreUnknownSignals: true
                    function onNavigateRequested(pageId, subTab) { win.navigateToSubPage(pageId, subTab); }
                }
            }
        }

        // Single persistent SearchField (inline in full/narrow sidebar, floating overlay in compactRail mode)
        SearchField {
            id: globalSearch
            z: 40
            visible: !win.compactRail || win.railSearchExpanded || text.length > 0
            x: win.compactRail ? (sidebarRect.width + Deck.space8) : (sidebarRect.x + Deck.space12)
            y: Deck.space12 + brandRow.height + Deck.space12
            width: win.compactRail
                ? Math.min(280, Math.max(180, rootSurface.width - sidebarRect.width - Deck.space16))
                : (sidebarRect.width - Deck.space12 * 2)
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
                    text: "You have unsaved changes (live preview active)."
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
                        enabled: !SettingsService.busy && !QuickshellService.busy
                        onClicked: {
                            if (SettingsService.hasUnsavedChanges) SettingsService.discard();
                            if (QuickshellService.hasUnsavedChanges) QuickshellService.discard();
                            if (Deck.hasUnsavedTypography) Deck.discardTypography();
                        }
                    }

                    ActionButton {
                        id: saveBtn
                        text: (SettingsService.busy || QuickshellService.busy) ? "Saving..." : "Save"
                        variant: "accent"
                        compact: true
                        enabled: !SettingsService.busy && !QuickshellService.busy && (!SettingsService.hasUnsavedChanges || SettingsService.includeInstalled)
                        onClicked: {
                            if (SettingsService.hasUnsavedChanges) SettingsService.save();
                            if (QuickshellService.hasUnsavedChanges) QuickshellService.save();
                            if (Deck.hasUnsavedTypography) Deck.commitTypography();
                        }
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
                target: SettingsService
                function onStatusMessageChanged() {
                    if (SettingsService.statusMessage.length > 0) {
                        statusToast.lastText = SettingsService.statusMessage;
                    }
                }
            }

            Connections {
                target: QuickshellService
                function onStatusMessageChanged() {
                    if (QuickshellService.statusMessage.length > 0) {
                        statusToast.lastText = QuickshellService.statusMessage;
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
                width: Math.min(420, parent.width - Deck.space24)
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
                        text: "Discard live preview changes and close, or keep editing?"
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
