import QtQuick
import "../theme"
import "../shared_components"
import "../components"
import "../services"

Item {
    id: root

    BluetoothControlLogic {
        id: btLogic
    }

    property bool showDetails: false
    readonly property var pairedList: btLogic.pairedDevices(BluetoothService.devices)
    readonly property var discoveredList: btLogic.discoveredDevices(BluetoothService.devices)
    readonly property bool ctrlPowered: !!(BluetoothService.controller && BluetoothService.controller.powered)
    readonly property bool ctrlPairable: !!(BluetoothService.controller && BluetoothService.controller.pairable)

    PageViewport {
        id: viewport
        anchors.fill: parent
        widthProfile: "list"

        header: PageHeader {
            icon: "󰂯"
            title: "Bluetooth"
            subtitle: btLogic.adapterSubtitle(BluetoothService.controller, root.showDetails)

            ToggleSwitch {
                label: "Power"
                checked: root.ctrlPowered
                enabled: BluetoothService.available && !BluetoothService.busy && !BluetoothService.rfkill.hard_blocked
                onToggled: BluetoothService.requestPower(!root.ctrlPowered)
            }

            ToggleSwitch {
                label: "Pairable"
                checked: root.ctrlPairable
                enabled: BluetoothService.available && root.ctrlPowered && !BluetoothService.busy
                onToggled: BluetoothService.setPairable(!root.ctrlPairable)
            }

            ActionButton {
                text: root.showDetails ? "Details: On" : "Details"
                compact: true
                variant: root.showDetails ? "accent" : "neutral"
                onClicked: root.showDetails = !root.showDetails
            }

            IconButton {
                iconText: "󰑐"
                circular: true
                spinning: BluetoothService.busy
                tooltipText: BluetoothService.busy ? "Refreshing..." : "Refresh"
                implicitWidth: 30
                implicitHeight: 30
                iconPixelSize: 15
                enabled: !BluetoothService.busy
                onClicked: BluetoothService.reload(false)
            }
        }

        // rfkill blocked banner
        Rectangle {
            visible: !BluetoothService.loading && (BluetoothService.rfkill.hard_blocked || BluetoothService.rfkill.soft_blocked)
            width: viewport.innerWidth
            height: rfTxt.implicitHeight + 16
            radius: Deck.radiusSmall
            color: Deck.alpha(Deck.warning, 0.14)
            border.width: 1
            border.color: Deck.alpha(Deck.warning, 0.5)

            Text {
                id: rfTxt
                anchors.fill: parent
                anchors.margins: 8
                text: BluetoothService.rfkill.hard_blocked
                    ? "Bluetooth is hardware-blocked (rfkill hard block). Use your hardware switch to unblock."
                    : "Bluetooth is software-blocked (rfkill soft block). Click Power: On to unblock and power on."
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.warning
                wrapMode: Text.WordWrap
            }
        }

        // Error / daemon absent banner
        Rectangle {
            visible: !BluetoothService.loading && !BluetoothService.noController && (!BluetoothService.available || BluetoothService.error.length > 0)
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
                text: BluetoothService.error.length > 0
                    ? BluetoothService.error
                    : "Bluetooth daemon (bluetoothd) unavailable."
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.critical
                wrapMode: Text.WordWrap
            }
        }

        // Manual pairing (blueman-manager) fallback banner
        DeviceCard {
            visible: BluetoothService.needsManualPairing
            width: viewport.innerWidth
            cardPadding: Deck.space12
            highlighted: true
            subtitle: "This device requires passkey or PIN confirmation."
            actions: [
                ActionButton {
                    text: "Open Blueman Manager"
                    variant: "accent"
                    compact: true
                    onClicked: BluetoothService.launchBlueman()
                }
            ]
        }

        // Empty state: no controller
        EmptyState {
            visible: !BluetoothService.loading && BluetoothService.noController
            width: viewport.innerWidth
            height: 220
            icon: "󰂲"
            title: "No Bluetooth controller found"
            message: "Ensure a Bluetooth adapter is attached and bluetoothd is running."
        }

        // Paired Devices
        SectionCard {
            visible: BluetoothService.available && !BluetoothService.noController
            width: viewport.innerWidth
            cardPadding: viewport.cardPadding
            spacing: Deck.space8
            title: "Paired Devices (" + root.pairedList.length + ")"

            Text {
                visible: root.pairedList.length === 0
                width: parent.width
                text: "No paired devices."
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.muted
                wrapMode: Text.WordWrap
            }

            Flow {
                id: pairedFlow
                width: parent.width
                spacing: Deck.space8
                readonly property bool allowSpread: true
                readonly property bool twoCol: width >= 740
                readonly property real cardW: twoCol ? Math.floor((width - Deck.space8) / 2) : width

                Repeater {
                    model: root.pairedList
                    delegate: DeviceCard {
                        id: pairedCard
                        required property var modelData
                        width: pairedFlow.cardW
                        cardPadding: Deck.space12
                        nested: true
                        inlineBadges: true
                        groupActions: false
                        minInfoWidth: 160
                        highlighted: !!pairedCard.modelData.connected
                        title: String(pairedCard.modelData.alias || pairedCard.modelData.name || pairedCard.modelData.address)
                        badges: {
                            var b = [];
                            if (pairedCard.modelData.connected && pairedCard.modelData.is_default_sink) {
                                b.push({
                                    text: "Default Audio",
                                    textColor: Deck.accent,
                                    bgColor: Deck.alpha(Deck.accent, 0.18),
                                    borderColor: Deck.alpha(Deck.accent, 0.4)
                                });
                            }
                            if (pairedCard.modelData.trusted) {
                                b.push({
                                    text: "Trusted",
                                    textColor: Deck.muted,
                                    bgColor: Deck.elevated
                                });
                            }
                            return b;
                        }
                        subtitle: btLogic.pairedDeviceSubtitle(pairedCard.modelData, root.showDetails)

                        actions: [
                            ActionButton {
                                readonly property bool isConnected: !!pairedCard.modelData.connected
                                implicitWidth: isConnected ? 104 : 84
                                text: isConnected ? (isHovered ? "Disconnect" : "Connected") : "Connect"
                                variant: isConnected ? (isHovered ? "danger" : "accent") : "accent"
                                compact: true
                                enabled: root.ctrlPowered && !BluetoothService.busy
                                onClicked: {
                                    if (isConnected) {
                                        BluetoothService.requestDisconnect(pairedCard.modelData);
                                    } else {
                                        BluetoothService.connect(pairedCard.modelData.address);
                                    }
                                }
                            },
                            IconButton {
                                iconText: pairedCard.modelData.trusted ? "󰒘" : "󰦞"
                                variant: pairedCard.modelData.trusted ? "accent" : "neutral"
                                tooltipText: pairedCard.modelData.trusted ? "Untrust device" : "Trust device"
                                enabled: !BluetoothService.busy
                                onClicked: BluetoothService.setTrusted(pairedCard.modelData.address, !pairedCard.modelData.trusted)
                            },
                            IconButton {
                                iconText: "󰆴"
                                variant: "danger"
                                tooltipText: "Remove device"
                                enabled: !BluetoothService.busy
                                onClicked: BluetoothService.requestRemove(pairedCard.modelData)
                            }
                        ]
                    }
                }
            }
        }

        // Scan & Discovered Devices
        SectionCard {
            visible: BluetoothService.available && !BluetoothService.noController
            width: viewport.innerWidth
            cardPadding: viewport.cardPadding
            spacing: Deck.space8
            title: "Nearby Devices (" + root.discoveredList.length + ")" + (BluetoothService.scanning ? " — Scanning..." : "")
            subtitle: root.discoveredList.length === 0
                ? (BluetoothService.scanning
                    ? "Listening for nearby Bluetooth devices..."
                    : "Click Scan to discover nearby unpaired devices.")
                : ""

            headerAction: ActionButton {
                text: BluetoothService.scanning ? "Stop Scan" : "Scan"
                variant: BluetoothService.scanning ? "neutral" : "accent"
                compact: true
                enabled: root.ctrlPowered && !BluetoothService.busy
                onClicked: {
                    if (BluetoothService.scanning) {
                        BluetoothService.stopScan();
                    } else {
                        BluetoothService.startScan();
                    }
                }
            }

            Flow {
                id: discFlow
                visible: root.discoveredList.length > 0
                width: parent.width
                spacing: Deck.space8
                readonly property bool allowSpread: true
                readonly property bool twoCol: width >= 740
                readonly property real cardW: twoCol ? Math.floor((width - Deck.space8) / 2) : width

                Repeater {
                    model: root.discoveredList
                    delegate: DeviceCard {
                        id: discCard
                        required property var modelData
                        width: discFlow.cardW
                        cardPadding: Deck.space12
                        nested: true
                        inlineBadges: true
                        groupActions: false
                        title: String(discCard.modelData.alias || discCard.modelData.name || discCard.modelData.address)
                        subtitle: btLogic.discoveredDeviceSubtitle(discCard.modelData, root.showDetails)
                        actions: [
                            ActionButton {
                                text: "Pair"
                                variant: "accent"
                                compact: true
                                enabled: root.ctrlPowered && !BluetoothService.busy
                                onClicked: BluetoothService.pair(discCard.modelData.address)
                            }
                        ]
                    }
                }
            }
        }
    }

    // Confirmation Modal for disruptive/destructive actions
    Rectangle {
        anchors.fill: parent
        visible: BluetoothService.confirmOpen
        color: Deck.alpha(Deck.bg, 0.72)
        z: 30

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
                    text: BluetoothService.confirmTitle
                    font.family: Deck.fontFamily
                    font.pixelSize: Deck.fontSizeMedium
                    font.weight: Font.Bold
                    color: Deck.fg
                    width: parent.width
                    wrapMode: Text.WordWrap
                }

                Text {
                    text: BluetoothService.confirmMessage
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
                        text: "Confirm"
                        variant: "danger"
                        compact: true
                        onClicked: BluetoothService.confirmPending()
                    }

                    ActionButton {
                        text: "Cancel"
                        compact: true
                        onClicked: BluetoothService.cancelPending()
                    }
                }
            }
        }
    }
}
