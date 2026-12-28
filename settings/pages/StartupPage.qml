pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import "../theme"
import "../shared_components"
import "../services"

Item {
    id: root

    property string activeSubTab: "autostart" // "autostart" | "services"
    property string serviceFilter: "active"   // "all" | "active" | "enabled" | "failed"
    property string searchQuery: ""
    property bool addFormOpen: false
    property bool autostartUnlocked: false
    property bool servicesUnlocked: false
    property string newAppName: ""
    property string newAppExec: ""
    property string newAppComment: ""

    signal navigateRequested(string pageId, string subTab)

    readonly property var subTabs: [
        { id: "default_apps", label: "Default Apps" },
        { id: "autostart",    label: "Autostart" },
        { id: "services",     label: "User Services" }
    ]

    readonly property var filteredAutostart: {
        const list = StartupService.autostart || [];
        const q = root.searchQuery.trim().toLowerCase();
        if (q.length === 0) return list;
        return list.filter(function(item) {
            const hay = (String(item.name || "") + " " + String(item.exec || "") + " " + String(item.comment || "") + " " + String(item.id || "")).toLowerCase();
            return hay.indexOf(q) !== -1;
        });
    }

    readonly property var filteredServices: {
        const list = StartupService.services || [];
        const q = root.searchQuery.trim().toLowerCase();
        const mode = root.serviceFilter;
        return list.filter(function(svc) {
            if (mode === "active" && !svc.active) return false;
            if (mode === "enabled" && !svc.enabled) return false;
            if (mode === "failed" && !svc.failed) return false;
            if (q.length > 0) {
                const hay = (String(svc.unit || "") + " " + String(svc.description || "")).toLowerCase();
                if (hay.indexOf(q) === -1) return false;
            }
            return true;
        });
    }

    PageViewport {
        id: viewport
        anchors.fill: parent
        widthProfile: "grid"
        allowTwoColumns: true

        header: PageHeader {
            icon: "󰀻"
            title: "Apps & Startup"
            subtitle: "Default applications, autostart entries, and systemd user services."

            ActionButton {
                visible: root.activeSubTab === "autostart"
                text: root.addFormOpen ? "Close" : "+ Add App"
                variant: root.addFormOpen ? "neutral" : "accent"
                compact: true
                enabled: !StartupService.busy
                onClicked: {
                    root.addFormOpen = !root.addFormOpen;
                    if (root.addFormOpen) {
                        addNameInput.forceActiveFocus();
                    }
                }
            }

            IconButton {
                iconText: "󰑐"
                circular: true
                spinning: StartupService.loading || StartupService.busy
                tooltipText: (StartupService.loading || StartupService.busy) ? "Refreshing..." : "Refresh"
                implicitWidth: 30
                implicitHeight: 30
                iconPixelSize: 15
                enabled: !StartupService.busy
                onClicked: StartupService.reload()
            }
        }

        SubTabBar {
            width: viewport.innerWidth
            tabs: root.subTabs
            activeTab: root.activeSubTab
            onTabSelected: function(tabId) {
                if (tabId === "default_apps") {
                    root.navigateRequested("apps", "");
                } else {
                    root.activeSubTab = tabId;
                    root.searchQuery = "";
                }
            }
        }

        // Error banner
        Rectangle {
            visible: StartupService.error.length > 0
            width: viewport.innerWidth
            height: errTxt.implicitHeight + 16
            radius: Deck.radiusSmall
            color: Deck.alpha(Deck.critical, 0.14)
            border.width: 1
            border.color: Deck.alpha(Deck.critical, 0.5)

            Text {
                id: errTxt
                anchors.fill: parent
                anchors.margins: 8
                text: StartupService.error
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.critical
                wrapMode: Text.WordWrap
            }
        }

        // Status banner
        Rectangle {
            visible: StartupService.statusMessage.length > 0 && StartupService.error.length === 0
            width: viewport.innerWidth
            height: stTxt.implicitHeight + 14
            radius: Deck.radiusSmall
            color: Deck.alpha(Deck.accent, 0.12)
            border.width: 1
            border.color: Deck.alpha(Deck.accent, 0.4)

            Text {
                id: stTxt
                anchors.fill: parent
                anchors.margins: 7
                text: StartupService.statusMessage
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.accent
                wrapMode: Text.WordWrap
            }
        }

        // Search & Filter bar
        Flow {
            width: viewport.innerWidth
            spacing: Deck.space8
            readonly property bool allowSpread: true

            TextField {
                width: root.activeSubTab === "services" && viewport.innerWidth >= 560
                    ? Math.max(180, viewport.innerWidth - svcFilterRow.implicitWidth - Deck.space8)
                    : viewport.innerWidth
                height: 32
                text: root.searchQuery
                onTextChanged: root.searchQuery = text
                placeholderText: root.activeSubTab === "autostart"
                    ? "Filter autostart apps..."
                    : "Filter systemd user services..."
                placeholderTextColor: Deck.alpha(Deck.muted, 0.6)
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.fg
                leftPadding: 10
                rightPadding: 10
                verticalAlignment: TextInput.AlignVCenter
                background: Rectangle {
                    radius: Deck.radiusSmall
                    color: Deck.surface
                    border.width: 1
                    border.color: parent.activeFocus ? Deck.accent : Deck.alpha(Deck.muted, 0.25)
                }
            }

            Row {
                id: svcFilterRow
                visible: root.activeSubTab === "services"
                spacing: 4

                Repeater {
                    model: [
                        { id: "active",  label: "Active" },
                        { id: "enabled", label: "Enabled" },
                        { id: "failed",  label: "Failed" },
                        { id: "all",     label: "All" }
                    ]
                    delegate: ActionButton {
                        required property var modelData
                        text: modelData.label
                        compact: true
                        variant: root.serviceFilter === modelData.id ? "accent" : "neutral"
                        onClicked: root.serviceFilter = modelData.id
                    }
                }
            }
        }

        // ---------------- Tab 1: Autostart Apps ----------------
        Column {
            visible: root.activeSubTab === "autostart"
            width: viewport.innerWidth
            spacing: Deck.space12

            // Inline Add Autostart Form
            SectionCard {
                visible: root.addFormOpen
                width: parent.width
                cardPadding: viewport.cardPadding
                spacing: Deck.space8
                highlighted: true
                title: "Add Autostart Application"
                subtitle: "Creates a desktop entry in ~/.config/autostart/."

                Flow {
                    id: addFormFlow
                    width: parent.width
                    spacing: Deck.space8
                    readonly property real halfW: width >= 460 ? Math.floor((width - Deck.space8) / 2) : width
                    readonly property bool allowSpread: true

                    TextField {
                        id: addNameInput
                        width: addFormFlow.halfW
                        height: 32
                        placeholderText: "Application name (e.g. Discord)"
                        placeholderTextColor: Deck.alpha(Deck.muted, 0.6)
                        text: root.newAppName
                        onTextChanged: root.newAppName = text
                        font.family: Deck.fontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        color: Deck.fg
                        leftPadding: 8
                        rightPadding: 8
                        background: Rectangle {
                            radius: Deck.radiusSmall
                            color: Deck.bg
                            border.width: 1
                            border.color: parent.activeFocus ? Deck.accent : Deck.alpha(Deck.muted, 0.3)
                        }
                    }

                    TextField {
                        width: addFormFlow.halfW
                        height: 32
                        placeholderText: "Command (e.g. /usr/bin/discord --start-minimized)"
                        placeholderTextColor: Deck.alpha(Deck.muted, 0.6)
                        text: root.newAppExec
                        onTextChanged: root.newAppExec = text
                        font.family: Deck.monoFontFamily
                        font.pixelSize: Deck.monoFontSize
                        color: Deck.fg
                        leftPadding: 8
                        rightPadding: 8
                        background: Rectangle {
                            radius: Deck.radiusSmall
                            color: Deck.bg
                            border.width: 1
                            border.color: parent.activeFocus ? Deck.accent : Deck.alpha(Deck.muted, 0.3)
                        }
                    }

                    TextField {
                        width: parent.width
                        height: 32
                        placeholderText: "Optional description"
                        placeholderTextColor: Deck.alpha(Deck.muted, 0.6)
                        text: root.newAppComment
                        onTextChanged: root.newAppComment = text
                        font.family: Deck.fontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        color: Deck.fg
                        leftPadding: 8
                        rightPadding: 8
                        background: Rectangle {
                            radius: Deck.radiusSmall
                            color: Deck.bg
                            border.width: 1
                            border.color: parent.activeFocus ? Deck.accent : Deck.alpha(Deck.muted, 0.3)
                        }
                    }
                }

                Row {
                    spacing: Deck.space8
                    ActionButton {
                        text: "Save Entry"
                        variant: "accent"
                        compact: true
                        enabled: root.newAppName.trim().length > 0 && root.newAppExec.trim().length > 0 && !StartupService.busy
                        onClicked: {
                            StartupService.addAutostart(root.newAppName, root.newAppExec, root.newAppComment);
                            root.newAppName = "";
                            root.newAppExec = "";
                            root.newAppComment = "";
                            root.addFormOpen = false;
                        }
                    }
                    ActionButton {
                        text: "Cancel"
                        compact: true
                        onClicked: root.addFormOpen = false
                    }
                }
            }

            EmptyState {
                visible: !StartupService.loading && root.filteredAutostart.length === 0
                width: parent.width
                height: 180
                icon: "󰑓"
                title: "No autostart entries"
                message: root.searchQuery.trim().length > 0
                    ? "Try a different filter query."
                    : "Click + Add App to run an application automatically at login."
            }

            SectionCard {
                visible: root.filteredAutostart.length > 0
                width: parent.width
                cardPadding: viewport.cardPadding
                spacing: Deck.space8
                title: "Autostart Applications (" + root.filteredAutostart.length + ")"
                subtitle: root.autostartUnlocked
                    ? "Advanced editing unlocked — toggling system entries can affect session services."
                    : "Locked to prevent accidental changes. Enable Advanced to toggle or remove entries."

                headerAction: ToggleSwitch {
                    label: "Advanced"
                    checked: root.autostartUnlocked
                    tooltipText: root.autostartUnlocked ? "Lock autostart editing" : "Unlock autostart editing"
                    onToggled: root.autostartUnlocked = !root.autostartUnlocked
                }

                Grid {
                    id: autostartGrid
                    width: parent.width
                    columns: viewport.twoColumns ? 2 : 1
                    columnSpacing: Deck.space8
                    rowSpacing: Deck.space8
                    opacity: root.autostartUnlocked ? 1.0 : 0.45

                    Behavior on opacity { NumberAnimation { duration: 120 } }

                    Repeater {
                        model: root.filteredAutostart
                        delegate: DeviceCard {
                            id: autoCard
                            required property var modelData
                            width: autostartGrid.columns > 1
                                ? Math.floor((autostartGrid.width - autostartGrid.columnSpacing) / 2)
                                : autostartGrid.width
                            minInfoWidth: 160
                            cardPadding: Deck.space12
                            nested: true
                            inlineBadges: true
                            groupActions: false
                            highlighted: root.autostartUnlocked && !!autoCard.modelData.enabled
                            title: String(autoCard.modelData.name || autoCard.modelData.id)
                            subtitle: String(autoCard.modelData.exec || autoCard.modelData.comment || "")
                            badges: [
                                {
                                    text: autoCard.modelData.scope === "user" ? "User" : "System",
                                    textColor: Deck.muted,
                                    bgColor: Deck.elevated
                                }
                            ]
                            actions: [
                                ToggleSwitch {
                                    checked: !!autoCard.modelData.enabled
                                    enabled: root.autostartUnlocked && !StartupService.busy
                                    tooltipText: root.autostartUnlocked
                                        ? (autoCard.modelData.enabled ? "Disable at login" : "Enable at login")
                                        : "Turn on Advanced to edit"
                                    onToggled: StartupService.toggleAutostart(autoCard.modelData.id, !autoCard.modelData.enabled)
                                },
                                ActionButton {
                                    visible: autoCard.modelData.scope === "user"
                                    text: "Remove"
                                    variant: "danger"
                                    compact: true
                                    enabled: root.autostartUnlocked && !StartupService.busy
                                    onClicked: StartupService.removeAutostart(autoCard.modelData.id)
                                }
                            ]
                        }
                    }
                }
            }
        }

        // ---------------- Tab 2: User Services ----------------
        Column {
            visible: root.activeSubTab === "services"
            width: viewport.innerWidth
            spacing: Deck.space12

            EmptyState {
                visible: !StartupService.loading && root.filteredServices.length === 0
                width: parent.width
                height: 180
                icon: "󰒓"
                title: "No matching user services"
                message: root.serviceFilter === "failed"
                    ? "No failed systemd user services."
                    : "Try switching the status filter or clearing search."
            }

            SectionCard {
                visible: root.filteredServices.length > 0
                width: parent.width
                cardPadding: viewport.cardPadding
                spacing: Deck.space8
                title: "Systemd User Services (" + root.filteredServices.length + ")"
                subtitle: root.servicesUnlocked
                    ? "Advanced editing unlocked — stopping or disabling core services can affect your session."
                    : "Read-only view. Turn on Advanced to start, stop, restart, or enable services."

                headerAction: ToggleSwitch {
                    label: "Advanced"
                    checked: root.servicesUnlocked
                    tooltipText: root.servicesUnlocked ? "Lock service controls" : "Unlock service controls"
                    onToggled: root.servicesUnlocked = !root.servicesUnlocked
                }

                Column {
                    id: servicesList
                    width: parent.width
                    spacing: 0

                    Repeater {
                        model: root.filteredServices
                        delegate: Item {
                            id: svcRow
                            required property var modelData
                            required property int index
                            readonly property bool isActive: !!svcRow.modelData.active
                            readonly property bool isFailed: !!svcRow.modelData.failed
                            readonly property string unitName: String(svcRow.modelData.unit || "")
                            readonly property string unitDesc: String(svcRow.modelData.description || "")
                            readonly property bool showDesc: unitDesc.length > 0 && unitDesc !== unitName
                            readonly property string fileState: String(svcRow.modelData.unit_file_state || "")
                            readonly property bool canToggleEnable: fileState === "enabled" || fileState === "disabled"
                            readonly property bool compactRow: width < 520

                            width: servicesList.width
                            height: showDesc ? 54 : 42

                            // Hairline divider between rows (skip above first row)
                            Rectangle {
                                visible: svcRow.index > 0
                                anchors.top: parent.top
                                anchors.left: parent.left
                                anchors.right: parent.right
                                height: 1
                                color: Deck.alpha(Deck.muted, 0.1)
                            }

                            // Subtle row hover surface
                            Rectangle {
                                anchors.fill: parent
                                anchors.topMargin: svcRow.index > 0 ? 2 : 0
                                anchors.bottomMargin: 1
                                radius: Deck.radiusSmall
                                color: rowHover.containsMouse
                                    ? Deck.alpha(Deck.elevated, 0.75)
                                    : (svcRow.isFailed ? Deck.alpha(Deck.critical, 0.06) : "transparent")

                                Behavior on color { ColorAnimation { duration: 100 } }
                            }

                            MouseArea {
                                id: rowHover
                                anchors.fill: parent
                                hoverEnabled: true
                                acceptedButtons: Qt.NoButton
                            }

                            Item {
                                id: svcRowContent
                                anchors.fill: parent
                                anchors.leftMargin: Deck.space8
                                anchors.rightMargin: Deck.space8
                                readonly property bool allowSpread: true

                                // Status dot
                                Rectangle {
                                    id: statusDot
                                    width: 7
                                    height: 7
                                    radius: 4
                                    anchors.left: parent.left
                                    anchors.verticalCenter: parent.verticalCenter
                                    color: svcRow.isFailed
                                        ? Deck.critical
                                        : (svcRow.isActive ? Deck.accent : Deck.alpha(Deck.muted, 0.35))
                                }

                                // Right-aligned state + compact icon controls
                                Row {
                                    id: svcRightCluster
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    spacing: Deck.space12

                                    Text {
                                        visible: !svcRow.compactRow && (svcRow.isFailed || svcRow.fileState.length > 0)
                                        objectName: "elideOk"
                                        width: 64
                                        anchors.verticalCenter: parent.verticalCenter
                                        horizontalAlignment: Text.AlignRight
                                        text: svcRow.isFailed ? "failed" : svcRow.fileState
                                        font.family: Deck.monoFontFamily
                                        font.pixelSize: Deck.fontSizeSmall
                                        font.weight: (svcRow.isFailed || svcRow.fileState === "enabled") ? Font.Medium : Font.Normal
                                        color: svcRow.isFailed
                                            ? Deck.critical
                                            : (svcRow.fileState === "enabled" ? Deck.accent : Deck.alpha(Deck.muted, 0.75))
                                        elide: Text.ElideRight
                                    }

                                    Row {
                                        id: svcActionBtns
                                        anchors.verticalCenter: parent.verticalCenter
                                        spacing: Deck.space4
                                        opacity: root.servicesUnlocked ? 1.0 : 0.32

                                        Behavior on opacity { NumberAnimation { duration: 120 } }

                                        IconButton {
                                            implicitWidth: 28
                                            implicitHeight: 28
                                            iconPixelSize: 14
                                            variant: svcRow.isActive ? "subtle" : "accent"
                                            iconText: svcRow.isActive ? "󰓛" : "󰐊"
                                            tooltipText: root.servicesUnlocked
                                                ? (svcRow.isActive ? "Stop service" : "Start service")
                                                : "Turn on Advanced to control services"
                                            enabled: root.servicesUnlocked && !StartupService.busy
                                            onClicked: StartupService.runServiceAction(svcRow.unitName, svcRow.isActive ? "stop" : "start")
                                        }

                                        Item {
                                            width: 28
                                            height: 28

                                            IconButton {
                                                visible: svcRow.isActive || svcRow.isFailed
                                                anchors.fill: parent
                                                implicitWidth: 28
                                                implicitHeight: 28
                                                iconPixelSize: 14
                                                variant: "subtle"
                                                iconText: "󰑐"
                                                tooltipText: root.servicesUnlocked
                                                    ? "Restart service"
                                                    : "Turn on Advanced to control services"
                                                enabled: root.servicesUnlocked && !StartupService.busy
                                                onClicked: StartupService.runServiceAction(svcRow.unitName, "restart")
                                            }
                                        }

                                        Item {
                                            width: 28
                                            height: 28

                                            IconButton {
                                                visible: svcRow.canToggleEnable
                                                anchors.fill: parent
                                                implicitWidth: 28
                                                implicitHeight: 28
                                                iconPixelSize: 14
                                                variant: svcRow.modelData.enabled ? "accent" : "subtle"
                                                iconText: svcRow.modelData.enabled ? "󰄴" : "󰄰"
                                                tooltipText: root.servicesUnlocked
                                                    ? (svcRow.modelData.enabled ? "Disable at login" : "Enable at login")
                                                    : "Turn on Advanced to control services"
                                                enabled: root.servicesUnlocked && !StartupService.busy
                                                onClicked: StartupService.runServiceAction(svcRow.unitName, svcRow.modelData.enabled ? "disable" : "enable")
                                            }
                                        }
                                    }
                                }

                                // Service name + single-line description
                                Column {
                                    anchors.left: statusDot.right
                                    anchors.leftMargin: Deck.space12
                                    anchors.right: svcRightCluster.left
                                    anchors.rightMargin: Deck.space12
                                    anchors.verticalCenter: parent.verticalCenter
                                    spacing: 2

                                    Text {
                                        objectName: "elideOk"
                                        width: parent.width
                                        text: svcRow.unitName
                                        font.family: Deck.fontFamily
                                        font.pixelSize: Deck.fontSize
                                        font.weight: Font.Medium
                                        color: svcRow.isFailed ? Deck.critical : Deck.fg
                                        elide: Text.ElideRight
                                    }

                                    Text {
                                        visible: svcRow.showDesc
                                        objectName: "elideOk"
                                        width: parent.width
                                        text: svcRow.unitDesc
                                        font.family: Deck.smallFontFamily
                                        font.pixelSize: Deck.fontSizeSmall
                                        color: Deck.muted
                                        elide: Text.ElideRight
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
