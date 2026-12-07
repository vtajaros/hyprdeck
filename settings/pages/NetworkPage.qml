import QtQuick
import "../theme"
import "../shared_components"
import "../components"
import "../services"

Item {
    id: root

    NetworkControlLogic {
        id: netLogic
    }

    property string joinPromptSsid: ""
    property string joinPromptSecurity: ""
    property bool joinPromptOpen: false
    property bool showDetails: false
    property bool savedExpanded: false
    readonly property bool wifiToggleEnabled: NetworkService.available && NetworkService.hasWifiDevice && NetworkService.general.wifi_hw_enabled && !NetworkService.busy
    readonly property var visibleDevices: (NetworkService.devices || []).filter(function(d) {
        var t = String((d && d.type) || "").toLowerCase();
        return t !== "bt" && t !== "bluetooth";
    })
    readonly property var savedConnections: netLogic.savedConnectionsExcludingActiveDevices(NetworkService.connections, NetworkService.devices, root.showDetails)

    function openJoinPrompt(ssid, security) {
        root.joinPromptSsid = String(ssid || "");
        root.joinPromptSecurity = String(security || "");
        pwInput.text = "";
        root.joinPromptOpen = true;
        pwInput.forceActiveFocus();
    }

    function closeJoinPrompt() {
        pwInput.text = "";
        root.joinPromptOpen = false;
        root.joinPromptSsid = "";
        root.joinPromptSecurity = "";
    }

    PageViewport {
        id: viewport
        anchors.fill: parent
        widthProfile: "list"

        header: PageHeader {
            icon: "󰖩"
            title: "Network"
            subtitle: (NetworkService.available
                ? ("Connectivity: " + netLogic.connectivityLabel(NetworkService.general.connectivity) + " · ")
                : "")
                + "Interfaces, Wi-Fi networks, and saved connection profiles."

            ToggleSwitch {
                label: "󰖩"
                labelFontFamily: Deck.iconFontFamily
                labelPixelSize: 22
                tooltipText: NetworkService.general.wifi_enabled ? "Turn Wi-Fi off" : "Turn Wi-Fi on"
                checked: !!NetworkService.general.wifi_enabled
                enabled: root.wifiToggleEnabled
                onToggled: NetworkService.requestWifiEnabled(!NetworkService.general.wifi_enabled)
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
                spinning: NetworkService.busy
                tooltipText: NetworkService.busy ? "Refreshing..." : "Refresh"
                implicitWidth: 30
                implicitHeight: 30
                iconPixelSize: 15
                enabled: !NetworkService.busy
                onClicked: NetworkService.reload(false)
            }
        }

        // Error / NM down banner
        Rectangle {
            visible: !NetworkService.loading && (!NetworkService.available || NetworkService.error.length > 0)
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
                text: NetworkService.error.length > 0
                    ? NetworkService.error
                    : "NetworkManager is unavailable."
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.critical
                wrapMode: Text.WordWrap
            }
        }

        // Empty state when NM is down
        EmptyState {
            visible: !NetworkService.loading && !NetworkService.available
            width: viewport.innerWidth
            height: 220
            icon: "󰖪"
            title: "NetworkManager unavailable"
            message: "Ensure NetworkManager is running and click Refresh."
        }

        // Devices
        SectionCard {
            visible: NetworkService.available
            width: viewport.innerWidth
            cardPadding: viewport.cardPadding
            spacing: Deck.space8
            title: "Devices (" + root.visibleDevices.length + ")"

            Flow {
                id: devFlow
                width: parent.width
                spacing: Deck.space8
                readonly property bool twoCol: width >= 740 && root.visibleDevices.length >= 2
                readonly property real cardW: twoCol ? Math.floor((width - Deck.space8) / 2) : width

                Repeater {
                    model: root.visibleDevices
                    delegate: DeviceCard {
                        id: devCard
                        required property var modelData
                        readonly property var devProfile: netLogic.findBestProfileForDevice(devCard.modelData, NetworkService.connections)
                        width: devFlow.cardW
                        cardPadding: Deck.space12
                        nested: true
                        inlineBadges: true
                        groupActions: false
                        highlighted: !!devCard.modelData.is_active
                        title: netLogic.deviceFriendlyName(devCard.modelData)
                        badges: [
                            {
                                text: netLogic.deviceStateLabel(devCard.modelData),
                                textColor: devCard.modelData.is_active ? Deck.accent : Deck.muted,
                                bgColor: devCard.modelData.is_active ? Deck.alpha(Deck.accent, 0.16) : Deck.elevated,
                                borderColor: devCard.modelData.is_active ? Deck.alpha(Deck.accent, 0.45) : Deck.alpha(Deck.muted, 0.25)
                            }
                        ]
                        subtitle: {
                            var summary = netLogic.deviceSummarySubtitle(devCard.modelData);
                            if (!root.showDetails) return summary;
                            var tech = netLogic.deviceTechnicalDetails(devCard.modelData);
                            return tech.length > 0 ? (summary + "\n" + tech) : summary;
                        }
                        actions: [
                            ActionButton {
                                text: "Connect"
                                variant: "accent"
                                compact: true
                                visible: !devCard.modelData.is_active && !!(devCard.devProfile && devCard.devProfile.uuid)
                                enabled: !NetworkService.busy
                                onClicked: NetworkService.connectSaved(devCard.devProfile.uuid)
                            },
                            ActionButton {
                                text: "Disconnect"
                                compact: true
                                visible: !!devCard.modelData.is_active
                                enabled: !NetworkService.busy
                                onClicked: NetworkService.requestDisconnect(devCard.modelData)
                            },
                            IconButton {
                                iconText: "󰒓"
                                tooltipText: "Connection settings"
                                visible: !!(devCard.devProfile && devCard.devProfile.uuid)
                                enabled: !NetworkService.busy
                                onClicked: NetworkService.openProfileEditor(devCard.devProfile.uuid)
                            }
                        ]
                    }
                }
            }
        }

        // Wi-Fi Section
        SectionCard {
            visible: NetworkService.available
            width: viewport.innerWidth
            cardPadding: viewport.cardPadding
            spacing: Deck.space8
            title: "Wi-Fi Networks (" + NetworkService.wifiNetworks.length + ")" + (NetworkService.scanning ? " — Scanning..." : "")

            headerAction: ActionButton {
                text: NetworkService.scanning ? "Scanning..." : "Rescan"
                variant: "accent"
                compact: true
                enabled: NetworkService.hasWifiDevice && NetworkService.general.wifi_enabled && NetworkService.general.wifi_hw_enabled && !NetworkService.busy
                onClicked: NetworkService.rescan()
            }

            Text {
                readonly property string banner: netLogic.wifiStateBanner(NetworkService.available, NetworkService.hasWifiDevice, NetworkService.general)
                visible: banner.length > 0
                width: parent.width
                text: banner
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.warning
                wrapMode: Text.WordWrap
            }

            Flow {
                id: wifiFlow
                width: parent.width
                spacing: Deck.space8
                readonly property bool twoCol: width >= 740 && NetworkService.wifiNetworks.length >= 2
                readonly property real cardW: twoCol ? Math.floor((width - Deck.space8) / 2) : width

                Repeater {
                    model: NetworkService.wifiNetworks
                    delegate: DeviceCard {
                        id: wifiCard
                        required property var modelData
                        readonly property var savedConn: (wifiCard.modelData.in_use || wifiCard.modelData.known)
                            ? netLogic.findSavedConnectionForSsid(NetworkService.connections, wifiCard.modelData.ssid)
                            : null
                        width: wifiFlow.cardW
                        cardPadding: Deck.space12
                        nested: true
                        inlineBadges: true
                        groupActions: false
                        highlighted: !!wifiCard.modelData.in_use
                        title: wifiCard.modelData.hidden ? "(Hidden network)" : String(wifiCard.modelData.ssid || "")
                        badges: {
                            if (!wifiCard.modelData.in_use && wifiCard.modelData.known) {
                                return [
                                    {
                                        text: "Saved",
                                        textColor: Deck.muted,
                                        bgColor: Deck.elevated
                                    }
                                ];
                            }
                            return [];
                        }
                        subtitle: "Signal: " + String(wifiCard.modelData.signal || 0) + "%"
                            + (wifiCard.modelData.security ? (" · " + wifiCard.modelData.security) : " · Open")

                        actions: [
                            ActionButton {
                                id: wifiActionBtn
                                readonly property bool isConnected: !!wifiCard.modelData.in_use
                                readonly property var activeDev: isConnected ? netLogic.activeWifiDevice(NetworkService.devices) : null
                                implicitWidth: isConnected ? 104 : 84
                                text: isConnected ? (isHovered ? "Disconnect" : "Connected") : "Connect"
                                variant: isConnected ? (isHovered ? "danger" : "accent") : "accent"
                                compact: true
                                enabled: isConnected
                                    ? (!!activeDev && !NetworkService.busy)
                                    : (!wifiCard.modelData.hidden && !NetworkService.busy)
                                onClicked: {
                                    if (isConnected) {
                                        if (activeDev) {
                                            NetworkService.requestDisconnect(activeDev);
                                        }
                                        return;
                                    }
                                    if (wifiCard.modelData.known) {
                                        var saved = netLogic.findSavedConnectionForSsid(NetworkService.connections, wifiCard.modelData.ssid);
                                        if (saved && saved.uuid) {
                                            NetworkService.connectSaved(saved.uuid);
                                            return;
                                        }
                                    }
                                    var sec = String(wifiCard.modelData.security || "").trim();
                                    if (sec.length === 0 || sec === "--") {
                                        NetworkService.joinWifi(wifiCard.modelData.ssid, "", "");
                                    } else {
                                        root.openJoinPrompt(wifiCard.modelData.ssid, sec);
                                    }
                                }
                            },
                            IconButton {
                                iconText: "󰒓"
                                tooltipText: "Connection settings"
                                visible: !!(wifiCard.savedConn && wifiCard.savedConn.uuid)
                                enabled: !NetworkService.busy
                                onClicked: NetworkService.openProfileEditor(wifiCard.savedConn.uuid)
                            }
                        ]
                    }
                }
            }
        }

        // Saved Connections (collapsible spoiler, collapsed by default)
        SectionCard {
            visible: NetworkService.available
            width: viewport.innerWidth
            cardPadding: viewport.cardPadding
            spacing: Deck.space8
            clickableHeader: true
            title: "Saved Connections (" + root.savedConnections.length + ")"
            onHeaderClicked: root.savedExpanded = !root.savedExpanded

            headerAction: IconButton {
                iconText: root.savedExpanded ? "󰅃" : "󰅀"
                iconPixelSize: 18
                implicitWidth: 32
                implicitHeight: 28
                tooltipText: root.savedExpanded ? "Hide saved connections" : "Show saved connections"
                onClicked: root.savedExpanded = !root.savedExpanded
            }

            Repeater {
                model: NetworkService.warnings
                delegate: Rectangle {
                    id: warnBanner
                    required property var modelData
                    width: parent.width
                    height: warnTxt.implicitHeight + 16
                    radius: Deck.radiusSmall
                    color: Deck.alpha(Deck.warning, 0.14)
                    border.width: 1
                    border.color: Deck.alpha(Deck.warning, 0.5)

                    Text {
                        id: warnTxt
                        anchors.fill: parent
                        anchors.margins: 8
                        text: String(warnBanner.modelData.message || "")
                        font.family: Deck.fontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        color: Deck.warning
                        wrapMode: Text.WordWrap
                    }
                }
            }

            Column {
                visible: root.savedExpanded
                width: parent.width
                spacing: Deck.space8

                Repeater {
                    model: root.savedExpanded ? root.savedConnections : []
                    delegate: DeviceCard {
                        id: connCard
                        required property var modelData
                        width: parent.width
                        cardPadding: Deck.space12
                        nested: true
                        groupActions: false
                        highlighted: !!connCard.modelData.active
                        title: String(connCard.modelData.name || connCard.modelData.uuid) + (connCard.modelData.active ? " (Active)" : "")
                        subtitle: root.showDetails ? "" : String(connCard.modelData.type || "")
                        detailText: root.showDetails ? (String(connCard.modelData.type || "") + " · " + String(connCard.modelData.uuid || "")) : ""

                        actions: [
                            ActionButton {
                                text: connCard.modelData.autoconnect ? "Auto: On" : "Auto: Off"
                                compact: true
                                enabled: !NetworkService.busy
                                onClicked: NetworkService.setAutoconnect(connCard.modelData.uuid, !connCard.modelData.autoconnect)
                            },
                            ActionButton {
                                text: "Connect"
                                variant: "accent"
                                compact: true
                                visible: !connCard.modelData.active && connCard.modelData.type !== "loopback"
                                enabled: !NetworkService.busy
                                onClicked: NetworkService.connectSaved(connCard.modelData.uuid)
                            },
                            ActionButton {
                                text: "Forget"
                                variant: "danger"
                                compact: true
                                visible: connCard.modelData.type !== "loopback"
                                enabled: !NetworkService.busy
                                onClicked: NetworkService.requestForget(connCard.modelData)
                            },
                            IconButton {
                                iconText: "󰒓"
                                tooltipText: "Connection settings"
                                visible: connCard.modelData.type !== "loopback"
                                enabled: !NetworkService.busy
                                onClicked: NetworkService.openProfileEditor(connCard.modelData.uuid)
                            }
                        ]
                    }
                }
            }
        }
    }

    // Masked Password Entry Modal (never persisted or echoed)
    Rectangle {
        anchors.fill: parent
        visible: root.joinPromptOpen
        color: Deck.alpha(Deck.bg, 0.72)
        z: 30

        MouseArea { anchors.fill: parent }

        Rectangle {
            anchors.centerIn: parent
            width: Math.min(420, parent.width - Deck.space24)
            height: pwCol.implicitHeight + 36
            radius: Deck.radius
            color: Deck.surface
            border.width: 1
            border.color: Deck.accent

            Column {
                id: pwCol
                anchors.fill: parent
                anchors.margins: 18
                spacing: Deck.space12

                Text {
                    width: parent.width
                    text: "Connect to " + root.joinPromptSsid
                    font.family: Deck.fontFamily
                    font.pixelSize: Deck.fontSizeMedium
                    font.weight: Font.Bold
                    color: Deck.fg
                    wrapMode: Text.WordWrap
                }

                Rectangle {
                    width: parent.width
                    height: 36
                    radius: Deck.radiusSmall
                    color: Deck.elevated
                    border.width: 1
                    border.color: Deck.alpha(Deck.accent, 0.5)

                    TextInput {
                        id: pwInput
                        anchors.fill: parent
                        anchors.margins: 8
                        echoMode: TextInput.Password
                        color: Deck.fg
                        font.family: Deck.fontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        clip: true
                        onAccepted: {
                            var ssid = root.joinPromptSsid;
                            var sec = root.joinPromptSecurity;
                            var pw = pwInput.text;
                            root.closeJoinPrompt();
                            NetworkService.joinWifi(ssid, sec, pw);
                        }
                    }
                }

                Flow {
                    width: parent.width
                    layoutDirection: Qt.RightToLeft
                    spacing: Deck.space8

                    ActionButton {
                        text: "Connect"
                        variant: "accent"
                        compact: true
                        onClicked: {
                            var ssid = root.joinPromptSsid;
                            var sec = root.joinPromptSecurity;
                            var pw = pwInput.text;
                            root.closeJoinPrompt();
                            NetworkService.joinWifi(ssid, sec, pw);
                        }
                    }

                    ActionButton {
                        text: "Cancel"
                        compact: true
                        onClicked: root.closeJoinPrompt()
                    }
                }
            }
        }
    }

    // Confirmation Modal for disruptive/destructive actions
    Rectangle {
        anchors.fill: parent
        visible: NetworkService.confirmOpen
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
                    text: NetworkService.confirmTitle
                    font.family: Deck.fontFamily
                    font.pixelSize: Deck.fontSizeMedium
                    font.weight: Font.Bold
                    color: Deck.fg
                    width: parent.width
                    wrapMode: Text.WordWrap
                }

                Text {
                    text: NetworkService.confirmMessage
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
                        onClicked: NetworkService.confirmPending()
                    }

                    ActionButton {
                        text: "Cancel"
                        compact: true
                        onClicked: NetworkService.cancelPending()
                    }
                }
            }
        }
    }

    // Connection Settings Modal (General, IPv4, IPv6, DNS, Gateway, MTU)
    NetworkProfileModal {
        anchors.fill: parent
        z: 32
    }
}
