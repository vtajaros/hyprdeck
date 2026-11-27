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
            title: "Power"
            subtitle: "Battery health, CPU performance profile, screen idle, and sleep info."

            ActionButton {
                text: PowerService.busy ? "Applying..." : "Refresh"
                compact: true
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

        // Battery Section
        SectionCard {
            visible: PowerService.available && !!PowerService.capabilities.has_battery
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
            visible: PowerService.available && !!PowerService.cpu.available
            width: viewport.innerWidth
            cardPadding: Deck.space16
            spacing: Deck.space12
            title: "Performance (" + String(PowerService.cpu.driver || "cpu") + ", " + String(PowerService.cpu.cpu_count || 0) + " threads)"
            subtitle: "Session only, resets on reboot, asks for your password."

            ChipFlow {
                visible: !!PowerService.capabilities.can_write_epp
                width: parent.width
                layoutClass: viewport.layoutClass
                layoutShort: viewport.layoutShort
                spacing: 6

                Repeater {
                    model: PowerService.cpu.epp_available || []
                    delegate: ActionButton {
                        required property string modelData
                        text: pwrLogic.eppLabel(modelData)
                        variant: PowerService.cpu.epp_current === modelData ? "accent" : "neutral"
                        compact: true
                        enabled: !PowerService.busy
                        onClicked: PowerService.setEpp(modelData)
                    }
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

        // Screen Idle Section (hypridle)
        SectionCard {
            visible: PowerService.available && !!PowerService.capabilities.hypridle_present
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
                        font.family: Deck.fontFamily
                        font.pixelSize: Deck.fontSizeSmall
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
                        font.family: Deck.fontFamily
                        font.pixelSize: Deck.fontSizeSmall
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
                        font.family: Deck.fontFamily
                        font.pixelSize: Deck.fontSizeSmall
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

        // Lid and Sleep Section
        SectionCard {
            visible: PowerService.available && !!PowerService.lidSleep.available
            width: viewport.innerWidth
            cardPadding: Deck.space16
            spacing: Deck.space8
            title: "Lid & Sleep"
            subtitle: "When laptop lid closes — asks for your password; updates systemd-logind for battery and AC."

            ChipFlow {
                width: parent.width
                layoutClass: viewport.layoutClass
                layoutShort: viewport.layoutShort
                spacing: 6

                Repeater {
                    model: [
                        { mode: "suspend", label: "Sleep" },
                        { mode: "lock", label: "Lock" },
                        { mode: "ignore", label: "Do Nothing" }
                    ]
                    delegate: ActionButton {
                        required property var modelData
                        readonly property bool isActive: String(PowerService.lidSleep.handle_lid_switch || "suspend") === modelData.mode
                        text: modelData.label
                        compact: true
                        variant: isActive ? "accent" : "neutral"
                        enabled: !PowerService.busy
                        onClicked: PowerService.setLidAction(modelData.mode)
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
