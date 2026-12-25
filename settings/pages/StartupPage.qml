pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import "../theme"
import "../shared_components"
import "../services"

Item {
    id: root

    property string activeSubTab: "autostart" // "autostart" | "services" | "exec_once"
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
        { id: "services",     label: "User Services" },
        { id: "exec_once",    label: "Hyprland exec-once" }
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

    readonly property var filteredExecOnce: {
        const list = StartupService.execOnce || [];
        const q = root.searchQuery.trim().toLowerCase();
        if (q.length === 0) return list;
        return list.filter(function(item) {
            const hay = (String(item.command || "") + " " + String(item.source || "")).toLowerCase();
            return hay.indexOf(q) !== -1;
        });
    }

    PageViewport {
        id: viewport
        anchors.fill: parent
        widthProfile: "list"

        header: PageHeader {
            icon: "󰀻"
            title: "Apps & Startup"
            subtitle: "Default applications, autostart entries, systemd user services, and Hyprland exec-once."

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
                    : (root.activeSubTab === "services" ? "Filter systemd user services..." : "Filter exec-once commands...")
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

                Column {
                    width: parent.width
                    spacing: Deck.space8
                    opacity: root.autostartUnlocked ? 1.0 : 0.45

                    Behavior on opacity { NumberAnimation { duration: 120 } }

                    Repeater {
                        model: root.filteredAutostart
                        delegate: DeviceCard {
                            id: autoCard
                            required property var modelData
                            width: parent.width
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
                    : "Locked to prevent accidental changes. Turn on Advanced to control services."

                headerAction: ToggleSwitch {
                    label: "Advanced"
                    checked: root.servicesUnlocked
                    tooltipText: root.servicesUnlocked ? "Lock service controls" : "Unlock service controls"
                    onToggled: root.servicesUnlocked = !root.servicesUnlocked
                }

                Column {
                    width: parent.width
                    spacing: Deck.space8
                    opacity: root.servicesUnlocked ? 1.0 : 0.45

                    Behavior on opacity { NumberAnimation { duration: 120 } }

                    Repeater {
                        model: root.filteredServices
                        delegate: DeviceCard {
                            id: svcCard
                            required property var modelData
                            width: parent.width
                            cardPadding: Deck.space12
                            nested: true
                            inlineBadges: true
                            groupActions: false
                            highlighted: root.servicesUnlocked && !!svcCard.modelData.active
                            title: String(svcCard.modelData.unit || "")
                            subtitle: String(svcCard.modelData.description || "")
                            badges: [
                                {
                                    text: svcCard.modelData.failed ? "Failed" : (svcCard.modelData.active ? "Active" : "Inactive"),
                                    textColor: svcCard.modelData.failed ? Deck.critical : (svcCard.modelData.active ? Deck.accent : Deck.muted),
                                    bgColor: svcCard.modelData.failed
                                        ? Deck.alpha(Deck.critical, 0.16)
                                        : (svcCard.modelData.active ? Deck.alpha(Deck.accent, 0.16) : Deck.elevated),
                                    borderColor: svcCard.modelData.failed
                                        ? Deck.alpha(Deck.critical, 0.45)
                                        : (svcCard.modelData.active ? Deck.alpha(Deck.accent, 0.45) : Deck.alpha(Deck.muted, 0.25))
                                },
                                {
                                    text: String(svcCard.modelData.unit_file_state || ""),
                                    textColor: Deck.muted,
                                    bgColor: Deck.elevated
                                }
                            ]
                            actions: [
                                ActionButton {
                                    text: svcCard.modelData.active ? "Stop" : "Start"
                                    variant: svcCard.modelData.active ? "neutral" : "accent"
                                    compact: true
                                    enabled: root.servicesUnlocked && !StartupService.busy
                                    onClicked: StartupService.runServiceAction(svcCard.modelData.unit, svcCard.modelData.active ? "stop" : "start")
                                },
                                ActionButton {
                                    visible: !!svcCard.modelData.active || !!svcCard.modelData.failed
                                    text: "Restart"
                                    compact: true
                                    enabled: root.servicesUnlocked && !StartupService.busy
                                    onClicked: StartupService.runServiceAction(svcCard.modelData.unit, "restart")
                                },
                                ActionButton {
                                    visible: svcCard.modelData.unit_file_state === "enabled" || svcCard.modelData.unit_file_state === "disabled"
                                    text: svcCard.modelData.enabled ? "Disable" : "Enable"
                                    compact: true
                                    enabled: root.servicesUnlocked && !StartupService.busy
                                    onClicked: StartupService.runServiceAction(svcCard.modelData.unit, svcCard.modelData.enabled ? "disable" : "enable")
                                }
                            ]
                        }
                    }
                }
            }
        }

        // ---------------- Tab 3: Hyprland exec-once ----------------
        Column {
            visible: root.activeSubTab === "exec_once"
            width: viewport.innerWidth
            spacing: Deck.space12

            EmptyState {
                visible: !StartupService.loading && root.filteredExecOnce.length === 0
                width: parent.width
                height: 180
                icon: "󰆍"
                title: "No exec-once commands found"
                message: "Hyprland startup commands from ~/.config/hypr/ appear here."
            }

            SectionCard {
                visible: root.filteredExecOnce.length > 0
                width: parent.width
                cardPadding: viewport.cardPadding
                spacing: Deck.space8
                title: "Hyprland exec-once Commands (" + root.filteredExecOnce.length + ")"
                subtitle: "Read-only summary of startup commands defined in your Hyprland config."

                Repeater {
                    model: root.filteredExecOnce
                    delegate: DeviceCard {
                        id: execCard
                        required property var modelData
                        width: parent.width
                        cardPadding: Deck.space12
                        nested: true
                        inlineBadges: true
                        title: String(execCard.modelData.command || "")
                        badges: [
                            {
                                text: String(execCard.modelData.source || "hyprland"),
                                textColor: Deck.muted,
                                bgColor: Deck.elevated
                            }
                        ]
                    }
                }
            }
        }
    }
}
