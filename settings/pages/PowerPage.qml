import QtQuick
import "../theme"
import "../shared_components"
import "../components"
import "../services"

Item {
    id: root

    PowerControlLogic {
        id: pwrLogic
    }

    property string activeSubTab: "battery" // "battery" | "idle" | "sleep"
    readonly property var subTabs: [
        { id: "battery", label: "Battery & Performance" },
        { id: "idle",    label: "Screen Idle" },
        { id: "sleep",   label: "Lid & Sleep" }
    ]

    property int draftDimMin: 5
    property int draftLockMin: 10
    property int draftDpmsMin: 15
    property bool draftsDirty: false

    function syncDraftsFromState() {
        var listeners = (PowerService.hypridle && PowerService.hypridle.listeners) ? PowerService.hypridle.listeners : [];
        for (var i = 0; i < listeners.length; i++) {
            var l = listeners[i];
            if (!l) continue;
            if (l.role === "dim") root.draftDimMin = pwrLogic.secToMin(l.timeout);
            else if (l.role === "lock") root.draftLockMin = pwrLogic.secToMin(l.timeout);
            else if (l.role === "dpms") root.draftDpmsMin = pwrLogic.secToMin(l.timeout);
        }
        root.draftsDirty = false;
    }

    readonly property string idleValidationErr: pwrLogic.validateIdleOrder(
        pwrLogic.minToSec(draftDimMin),
        pwrLogic.minToSec(draftLockMin),
        pwrLogic.minToSec(draftDpmsMin)
    )

    Connections {
        target: PowerService
        function onHypridleChanged() {
            if (!root.draftsDirty) {
                root.syncDraftsFromState();
            }
        }
    }

    Component.onCompleted: root.syncDraftsFromState()

    PageViewport {
        id: viewport
        anchors.fill: parent
        widthProfile: "form"

        header: PageHeader {
            icon: "󰁹"
            title: "Power"
            subtitle: "Battery health, CPU performance profile, screen idle, and sleep info."

            IconButton {
                iconText: "󰑐"
                circular: true
                spinning: PowerService.busy
                tooltipText: PowerService.busy ? "Applying..." : "Refresh"
                implicitWidth: 30
                implicitHeight: 30
                iconPixelSize: 15
                enabled: !PowerService.busy
                onClicked: {
                    root.draftsDirty = false;
                    PowerService.reload(false);
                }
            }
        }

        // Error banner
        Rectangle {
            visible: !PowerService.loading && PowerService.error.length > 0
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
                text: PowerService.error
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.critical
                wrapMode: Text.WordWrap
            }
        }

        // Status banner
        Rectangle {
            visible: PowerService.statusMessage.length > 0 && PowerService.error.length === 0
            width: viewport.innerWidth
            height: stTxt.implicitHeight + 16
            radius: Deck.radiusSmall
            color: Deck.alpha(Deck.accent, 0.14)
            border.width: 1
            border.color: Deck.alpha(Deck.accent, 0.45)

            Text {
                id: stTxt
                anchors.fill: parent
                anchors.margins: 8
                text: PowerService.statusMessage
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.accent
                wrapMode: Text.WordWrap
            }
        }

        EmptyState {
            visible: !PowerService.loading && !PowerService.available
            width: viewport.innerWidth
            height: 220
            icon: "󰁹"
            title: "Power controls unavailable"
            message: "No battery, CPU cpufreq, or hypridle backend detected."
        }

        SubTabBar {
            visible: PowerService.available
            width: viewport.innerWidth
            tabs: root.subTabs
            activeTab: root.activeSubTab
            onTabSelected: function(tabId) { root.activeSubTab = tabId; }
        }

        EmptyState {
            visible: PowerService.available && root.activeSubTab === "battery"
                && !PowerService.capabilities.has_battery && !PowerService.cpu.available
            width: viewport.innerWidth
            height: 180
            icon: "󰁹"
            title: "Battery & CPU telemetry unavailable"
            message: "No battery or cpufreq interface detected on this system."
        }

        // Battery Section
        SectionCard {
            visible: PowerService.available && root.activeSubTab === "battery" && !!PowerService.capabilities.has_battery
            width: viewport.innerWidth
            cardPadding: Deck.space16
            spacing: 6
            title: "Battery (" + String(PowerService.battery.name || "BAT1") + ") — "
                + String(PowerService.battery.percentage !== undefined && PowerService.battery.percentage !== null ? PowerService.battery.percentage : "?") + "% · "
                + String(PowerService.battery.state || "unknown")

            Text {
                width: parent.width
                text: "Health: " + (PowerService.battery.health_percent !== null && PowerService.battery.health_percent !== undefined ? (PowerService.battery.health_percent + "%") : "Unknown")
                    + " · Rate: " + (PowerService.battery.energy_rate_w !== null && PowerService.battery.energy_rate_w !== undefined ? (PowerService.battery.energy_rate_w + " W") : "0 W")
                    + (PowerService.battery.ac_online !== null && PowerService.battery.ac_online !== undefined ? (" · AC: " + (PowerService.battery.ac_online ? "Online" : "Battery")) : "")
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.muted
                wrapMode: Text.WordWrap
            }

            Text {
                visible: !!(PowerService.battery.time_to_empty || PowerService.battery.time_to_full)
                width: parent.width
                text: PowerService.battery.time_to_empty
                    ? ("Time to empty: " + PowerService.battery.time_to_empty)
                    : ("Time to full: " + (PowerService.battery.time_to_full || ""))
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.muted
                wrapMode: Text.WordWrap
            }

            Text {
                visible: PowerService.battery.charge_cycles !== null && PowerService.battery.charge_cycles !== undefined
                width: parent.width
                text: "Charge cycles: " + String(PowerService.battery.charge_cycles || "")
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.muted
                wrapMode: Text.WordWrap
            }

            Text {
                visible: PowerService.battery.charge_end_threshold !== null && PowerService.battery.charge_end_threshold !== undefined
                width: parent.width
                text: "Charge threshold: " + String(PowerService.battery.charge_end_threshold || "") + "%"
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.muted
                wrapMode: Text.WordWrap
            }
        }

        // Performance Section (EPP + Turbo)
        SectionCard {
            visible: PowerService.available && root.activeSubTab === "battery" && !!PowerService.cpu.available
            width: viewport.innerWidth
            cardPadding: Deck.space16
            spacing: Deck.space12
            title: "Performance (" + String(PowerService.cpu.driver || "cpu") + ", " + String(PowerService.cpu.cpu_count || 0) + " threads)"
            subtitle: "Session only, resets on reboot, asks for your password."

            // Discord-style stepped slider for CPU EPP profiles
            Item {
                id: eppSliderBox
                readonly property bool allowSpread: true
                readonly property var stops: PowerService.cpu.epp_available || []
                property int dragIdx: -1
                readonly property int liveIdx: pwrLogic.eppStopIndex(stops, PowerService.cpu.epp_current)
                readonly property int activeIdx: dragIdx >= 0 ? dragIdx : liveIdx
                readonly property real activeRatio: stops.length > 1 ? (activeIdx / (stops.length - 1)) : 0
                readonly property bool compactLabels: width < 460
                readonly property real padX: Math.min(40, Math.max(24, Math.round(width * 0.06)))
                readonly property real trackW: Math.max(80, width - padX * 2)
                readonly property real trackY: 34

                visible: !!PowerService.capabilities.can_write_epp && stops.length > 0
                width: parent.width
                height: 50
                opacity: PowerService.busy ? 0.55 : 1.0

                // Base track
                Rectangle {
                    x: eppSliderBox.padX
                    y: eppSliderBox.trackY
                    width: eppSliderBox.trackW
                    height: 4
                    radius: 2
                    color: Deck.elevated
                }

                // Active track fill
                Rectangle {
                    x: eppSliderBox.padX
                    y: eppSliderBox.trackY
                    width: Math.round(eppSliderBox.trackW * eppSliderBox.activeRatio)
                    height: 4
                    radius: 2
                    color: Deck.accent
                }

                // Stepped ticks & labels
                Repeater {
                    model: eppSliderBox.stops

                    Item {
                        id: eppStopItem
                        required property string modelData
                        required property int index

                        readonly property int count: eppSliderBox.stops.length
                        readonly property real ratio: count > 1 ? (index / (count - 1)) : 0
                        readonly property real cx: eppSliderBox.padX + eppSliderBox.trackW * ratio
                        readonly property bool isActive: index === eppSliderBox.activeIdx

                        width: Math.max(12, eppStopLabel.implicitWidth)
                        height: eppSliderBox.height
                        x: Math.max(0, Math.min(eppSliderBox.width - width, Math.round(cx - width / 2)))
                        y: 0

                        Text {
                            id: eppStopLabel
                            anchors.top: parent.top
                            anchors.topMargin: 4
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: eppSliderBox.compactLabels
                                ? pwrLogic.eppShortLabel(eppStopItem.modelData)
                                : pwrLogic.eppLabel(eppStopItem.modelData)
                            font.family: Deck.fontFamily
                            font.pixelSize: Deck.fontSizeSmall
                            font.weight: eppStopItem.isActive ? Font.Bold : Font.Normal
                            color: eppStopItem.isActive ? Deck.fg : Deck.muted
                        }

                        Rectangle {
                            width: 2
                            height: 12
                            radius: 1
                            x: Math.round(eppStopItem.cx - eppStopItem.x - 1)
                            y: eppSliderBox.trackY - 4
                            color: eppStopItem.index <= eppSliderBox.activeIdx
                                ? Deck.accent
                                : Deck.alpha(Deck.muted, 0.45)
                        }
                    }
                }

                // Snapped thumb knob
                Rectangle {
                    id: eppThumb
                    z: 2
                    width: 16
                    height: 16
                    radius: 8
                    x: Math.round(eppSliderBox.padX + eppSliderBox.trackW * eppSliderBox.activeRatio - width / 2)
                    y: Math.round(eppSliderBox.trackY + 2 - height / 2)
                    color: Deck.fg
                    border.width: 2
                    border.color: Deck.accent

                    Behavior on x {
                        NumberAnimation { duration: 90; easing.type: Easing.OutCubic }
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    enabled: !PowerService.busy
                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onPressed: function(mouse) {
                        var r = (mouse.x - eppSliderBox.padX) / eppSliderBox.trackW;
                        eppSliderBox.dragIdx = pwrLogic.nearestEppIndex(eppSliderBox.stops, r);
                    }
                    onPositionChanged: function(mouse) {
                        if (pressed) {
                            var r = (mouse.x - eppSliderBox.padX) / eppSliderBox.trackW;
                            eppSliderBox.dragIdx = pwrLogic.nearestEppIndex(eppSliderBox.stops, r);
                        }
                    }
                    onReleased: {
                        var idx = eppSliderBox.dragIdx;
                        eppSliderBox.dragIdx = -1;
                        if (idx >= 0 && idx < eppSliderBox.stops.length) {
                            var chosen = String(eppSliderBox.stops[idx] || "");
                            if (chosen.length > 0 && chosen !== String(PowerService.cpu.epp_current || "")) {
                                PowerService.setEpp(chosen);
                            }
                        }
                    }
                    onCanceled: eppSliderBox.dragIdx = -1
                }
            }

            Rectangle {
                visible: !!PowerService.capabilities.can_write_turbo
                width: parent.width
                height: 1
                color: Deck.alpha(Deck.muted, 0.14)
            }

            ControlRow {
                visible: !!PowerService.capabilities.can_write_turbo
                width: parent.width
                showCardChrome: false
                cardPadding: 0
                labelColumnWidth: 260
                groupControls: true
                title: "Intel Turbo Boost: " + (PowerService.cpu.turbo_enabled ? "Enabled" : "Disabled")

                ActionButton {
                    text: PowerService.cpu.turbo_enabled ? "Disable Turbo" : "Enable Turbo"
                    variant: PowerService.cpu.turbo_enabled ? "neutral" : "accent"
                    compact: true
                    enabled: !PowerService.busy
                    onClicked: PowerService.requestTurbo(!PowerService.cpu.turbo_enabled)
                }
            }
        }

        EmptyState {
            visible: PowerService.available && root.activeSubTab === "idle" && !PowerService.capabilities.hypridle_present
            width: viewport.innerWidth
            height: 180
            icon: "󰒲"
            title: "Screen idle unavailable"
            message: "hypridle configuration was not detected."
        }

        // Screen Idle Section (hypridle)
        SectionCard {
            visible: PowerService.available && root.activeSubTab === "idle" && !!PowerService.capabilities.hypridle_present
            width: viewport.innerWidth
            cardPadding: Deck.space16
            spacing: Deck.space12
            title: "Screen Idle (hypridle: " + (PowerService.hypridle.running ? "running" : "stopped") + ")"

            headerAction: [
                ActionButton {
                    text: "Revert"
                    compact: true
                    enabled: root.draftsDirty && !PowerService.busy
                    onClicked: root.syncDraftsFromState()
                },
                ActionButton {
                    text: "Apply"
                    variant: "accent"
                    compact: true
                    enabled: root.draftsDirty && root.idleValidationErr.length === 0 && !PowerService.busy
                    onClicked: {
                        root.draftsDirty = false;
                        PowerService.setIdleTimeouts(
                            pwrLogic.minToSec(root.draftDimMin),
                            pwrLogic.minToSec(root.draftLockMin),
                            pwrLogic.minToSec(root.draftDpmsMin)
                        );
                    }
                }
            ]

            // Dim stepper
            ControlRow {
                width: parent.width
                showCardChrome: false
                cardPadding: 0
                labelColumnWidth: 260
                groupControls: true
                title: "Dim screen"

                ActionButton {
                    text: "-"
                    compact: true
                    implicitWidth: 30
                    enabled: root.draftDimMin > 1
                    onClicked: { root.draftDimMin--; root.draftsDirty = true; }
                }

                Rectangle {
                    width: 68
                    height: 28
                    radius: Deck.radiusSmall
                    color: Deck.bg
                    border.width: 1
                    border.color: Deck.alpha(Deck.muted, 0.3)

                    Text {
                        anchors.centerIn: parent
                        text: root.draftDimMin + " min"
                        font.family: Deck.monoFontFamily
                        font.pixelSize: Deck.monoFontSize
                        color: Deck.fg
                    }
                }

                ActionButton {
                    text: "+"
                    compact: true
                    implicitWidth: 30
                    enabled: root.draftDimMin < 1440
                    onClicked: { root.draftDimMin++; root.draftsDirty = true; }
                }
            }

            // Lock stepper
            ControlRow {
                width: parent.width
                showCardChrome: false
                cardPadding: 0
                labelColumnWidth: 260
                groupControls: true
                title: "Lock session"

                ActionButton {
                    text: "-"
                    compact: true
                    implicitWidth: 30
                    enabled: root.draftLockMin > 1
                    onClicked: { root.draftLockMin--; root.draftsDirty = true; }
                }

                Rectangle {
                    width: 68
                    height: 28
                    radius: Deck.radiusSmall
                    color: Deck.bg
                    border.width: 1
                    border.color: Deck.alpha(Deck.muted, 0.3)

                    Text {
                        anchors.centerIn: parent
                        text: root.draftLockMin + " min"
                        font.family: Deck.monoFontFamily
                        font.pixelSize: Deck.monoFontSize
                        color: Deck.fg
                    }
                }

                ActionButton {
                    text: "+"
                    compact: true
                    implicitWidth: 30
                    enabled: root.draftLockMin < 1440
                    onClicked: { root.draftLockMin++; root.draftsDirty = true; }
                }
            }

            // DPMS off stepper
            ControlRow {
                width: parent.width
                showCardChrome: false
                cardPadding: 0
                labelColumnWidth: 260
                groupControls: true
                title: "Turn off display"

                ActionButton {
                    text: "-"
                    compact: true
                    implicitWidth: 30
                    enabled: root.draftDpmsMin > 1
                    onClicked: { root.draftDpmsMin--; root.draftsDirty = true; }
                }

                Rectangle {
                    width: 68
                    height: 28
                    radius: Deck.radiusSmall
                    color: Deck.bg
                    border.width: 1
                    border.color: Deck.alpha(Deck.muted, 0.3)

                    Text {
                        anchors.centerIn: parent
                        text: root.draftDpmsMin + " min"
                        font.family: Deck.monoFontFamily
                        font.pixelSize: Deck.monoFontSize
                        color: Deck.fg
                    }
                }

                ActionButton {
                    text: "+"
                    compact: true
                    implicitWidth: 30
                    enabled: root.draftDpmsMin < 1440
                    onClicked: { root.draftDpmsMin++; root.draftsDirty = true; }
                }
            }

            Text {
                visible: root.idleValidationErr.length > 0
                text: root.idleValidationErr
                font.family: Deck.fontFamily
                font.pixelSize: 11
                color: Deck.critical
                width: parent.width
                wrapMode: Text.WordWrap
            }
        }

        EmptyState {
            visible: PowerService.available && root.activeSubTab === "sleep" && !PowerService.lidSleep.available
            width: viewport.innerWidth
            height: 180
            icon: "󰌢"
            title: "Lid & sleep controls unavailable"
            message: "systemd-logind lid switch controls were not detected."
        }

        // Lid and Sleep Section
        SectionCard {
            visible: PowerService.available && root.activeSubTab === "sleep" && !!PowerService.lidSleep.available
            width: viewport.innerWidth
            cardPadding: Deck.space16
            spacing: Deck.space8
            title: "Lid & Sleep"
            subtitle: "When laptop lid closes — asks for your password; updates systemd-logind for battery and AC."

            ControlRow {
                id: lidActionRow
                width: parent.width
                showCardChrome: false
                cardPadding: 0
                labelColumnWidth: 260
                groupControls: false
                title: "Lid Close Action"
                controlsNaturalWidthOverride: 170

                DropdownSelect {
                    model: pwrLogic.lidActionOptions()
                    currentValue: String(PowerService.lidSleep.handle_lid_switch || "suspend")
                    enabled: !PowerService.busy
                    dropdownWidth: Math.min(170, lidActionRow.stacked ? lidActionRow.contentInnerWidth : 170)
                    onActivated: function(val, lbl) {
                        if (val !== String(PowerService.lidSleep.handle_lid_switch || "suspend")) {
                            PowerService.setLidAction(val);
                        }
                    }
                }
            }

            Text {
                width: parent.width
                text: "Sleep mode: " + String(PowerService.lidSleep.mem_sleep || "unknown")
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.muted
                wrapMode: Text.WordWrap
            }

            Text {
                width: parent.width
                text: "Lid switch: battery=" + String(PowerService.lidSleep.handle_lid_switch || "suspend")
                    + " · ac=" + String(PowerService.lidSleep.handle_lid_switch_external_power || "suspend")
                    + " · docked=" + String(PowerService.lidSleep.handle_lid_switch_docked || "ignore")
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.muted
                wrapMode: Text.WordWrap
            }
        }
    }

    // Confirm Modal (only for turning Turbo Boost OFF)
    Rectangle {
        anchors.fill: parent
        visible: PowerService.confirmOpen
        color: Deck.alpha(Deck.bg, 0.72)
        z: 35

        MouseArea { anchors.fill: parent }

        Rectangle {
            anchors.centerIn: parent
            width: Math.min(440, parent.width - Deck.space24)
            height: modalCol.implicitHeight + 36
            radius: Deck.radius
            color: Deck.surface
            border.width: 1
            border.color: Deck.warning

            Column {
                id: modalCol
                anchors.fill: parent
                anchors.margins: 18
                spacing: Deck.space12

                Text {
                    text: PowerService.confirmTitle
                    font.family: Deck.fontFamily
                    font.pixelSize: Deck.fontSizeMedium
                    font.weight: Font.Bold
                    color: Deck.fg
                    width: parent.width
                    wrapMode: Text.WordWrap
                }

                Text {
                    text: PowerService.confirmMessage
                    font.family: Deck.fontFamily
                    font.pixelSize: Deck.fontSizeSmall
                    color: Deck.warning
                    width: parent.width
                    wrapMode: Text.WordWrap
                }

                Flow {
                    width: parent.width
                    layoutDirection: Qt.RightToLeft
                    spacing: Deck.space8

                    ActionButton {
                        text: "Disable Turbo"
                        variant: "danger"
                        compact: true
                        onClicked: PowerService.confirmPending()
                    }

                    ActionButton {
                        text: "Cancel"
                        compact: true
                        onClicked: PowerService.cancelPending()
                    }
                }
            }
        }
    }
}
