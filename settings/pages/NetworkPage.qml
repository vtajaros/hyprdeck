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
    property bool hotspotExpanded: false
    property bool vpnExpanded: false
    property bool hotspotPasswordVisible: false
    property string hotspotSsidDraft: ""
    property string hotspotPassDraft: ""
    property string hotspotBandDraft: "bg"
    property bool hotspotDraftInitialized: false
    readonly property bool wifiToggleEnabled: NetworkService.available && NetworkService.hasWifiDevice && NetworkService.general.wifi_hw_enabled && !NetworkService.busy
    readonly property bool hotspotDirty: root.hotspotDraftInitialized && (
        root.hotspotSsidDraft !== String(NetworkService.hotspot.ssid || "") ||
        root.hotspotPassDraft !== String(NetworkService.hotspot.password || "") ||
        root.hotspotBandDraft !== String(NetworkService.hotspot.band || "bg")
    )
    readonly property var visibleDevices: (NetworkService.devices || []).filter(function(d) {
        var t = String((d && d.type) || "").toLowerCase();
        return t !== "bt" && t !== "bluetooth";
    })
    readonly property var savedConnections: netLogic.savedConnectionsExcludingActiveDevices(NetworkService.connections, NetworkService.devices, root.showDetails)

    Connections {
        target: NetworkService
        function onHotspotChanged() {
            if (!root.hotspotDraftInitialized || !root.hotspotDirty) {
                root.hotspotSsidDraft = String(NetworkService.hotspot.ssid || "");
                root.hotspotPassDraft = String(NetworkService.hotspot.password || "");
                root.hotspotBandDraft = String(NetworkService.hotspot.band || "bg");
                if (root.hotspotSsidDraft.length > 0) {
                    root.hotspotDraftInitialized = true;
                }
            }
        }
    }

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
                label: "󰀝"
                labelFontFamily: Deck.iconFontFamily
                labelPixelSize: 20
                tooltipText: NetworkService.airplaneMode.active ? "Turn Airplane Mode off" : "Turn Airplane Mode on"
                checked: !!NetworkService.airplaneMode.active
                enabled: NetworkService.available && !NetworkService.busy
                onToggled: NetworkService.setAirplaneMode(!NetworkService.airplaneMode.active)
            }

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

        // Mobile Hotspot Section (collapsed by default)
        SectionCard {
            visible: NetworkService.available
            width: viewport.innerWidth
            cardPadding: viewport.cardPadding
            spacing: root.hotspotExpanded ? Deck.space12 : 0
            clickableHeader: true
            onHeaderClicked: root.hotspotExpanded = !root.hotspotExpanded
            title: "Mobile Hotspot" + (NetworkService.hotspot.active
                ? (" · Active (" + (NetworkService.hotspot.clients ? NetworkService.hotspot.clients.length : 0) + " connected)")
                : "")

            headerAction: IconButton {
                iconText: root.hotspotExpanded ? "󰅃" : "󰅀"
                iconPixelSize: 18
                implicitWidth: 32
                implicitHeight: 28
                tooltipText: root.hotspotExpanded ? "Hide mobile hotspot" : "Show mobile hotspot"
                onClicked: root.hotspotExpanded = !root.hotspotExpanded
            }

            Column {
                visible: root.hotspotExpanded
                width: parent.width
                spacing: Deck.space12

                Item {
                    width: parent.width
                    height: 30
                    readonly property bool allowSpread: true

                    Text {
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Enable Mobile Hotspot"
                        font.family: Deck.fontFamily
                        font.pixelSize: Deck.fontSize
                        font.weight: Font.DemiBold
                        color: Deck.fg
                    }

                    ToggleSwitch {
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        checked: !!NetworkService.hotspot.active
                        enabled: NetworkService.hotspot.supported && !NetworkService.busy
                        tooltipText: NetworkService.hotspot.active ? "Stop Mobile Hotspot" : "Start Mobile Hotspot"
                        onToggled: {
                            if (NetworkService.hotspot.active) NetworkService.stopHotspot();
                            else NetworkService.startHotspot();
                        }
                    }
                }

            // Uplink / dependency notice banner
            Rectangle {
                readonly property var notice: netLogic.hotspotUplinkNotice(NetworkService.hotspot)
                readonly property bool isWarn: notice.level === "warning"
                visible: notice.text.length > 0
                width: parent.width
                height: hsNoticeTxt.implicitHeight + 14
                radius: Deck.radiusSmall
                color: isWarn ? Deck.alpha(Deck.warning, 0.14) : Deck.alpha(Deck.accent, 0.12)
                border.width: 1
                border.color: isWarn ? Deck.alpha(Deck.warning, 0.45) : Deck.alpha(Deck.accent, 0.35)

                Text {
                    id: hsNoticeTxt
                    anchors.fill: parent
                    anchors.margins: 7
                    text: parent.notice.text
                    font.family: Deck.fontFamily
                    font.pixelSize: Deck.fontSizeSmall
                    color: parent.isWarn ? Deck.warning : Deck.accent
                    wrapMode: Text.WordWrap
                }
            }

            Flow {
                id: hotspotFlow
                width: parent.width
                spacing: Deck.space16
                readonly property bool wide: width >= 620
                readonly property real leftW: wide ? (width - 196 - Deck.space16) : width

                // Left: SSID / Password / Band config
                Column {
                    width: hotspotFlow.leftW
                    spacing: Deck.space8

                    Text {
                        text: "Network name (SSID)"
                        font.family: Deck.fontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        color: Deck.muted
                    }

                    Rectangle {
                        width: parent.width
                        height: 34
                        radius: Deck.radiusSmall
                        color: Deck.elevated
                        border.width: 1
                        border.color: hsSsidInput.activeFocus ? Deck.accent : Deck.alpha(Deck.muted, 0.3)

                        TextInput {
                            id: hsSsidInput
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            verticalAlignment: TextInput.AlignVCenter
                            text: root.hotspotSsidDraft
                            color: Deck.fg
                            font.family: Deck.fontFamily
                            font.pixelSize: Deck.fontSizeSmall
                            clip: true
                            onTextEdited: {
                                root.hotspotDraftInitialized = true;
                                root.hotspotSsidDraft = text;
                            }
                        }
                    }

                    Text {
                        text: "Password (min 8 characters)"
                        font.family: Deck.fontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        color: Deck.muted
                    }

                    Row {
                        width: parent.width
                        spacing: Deck.space8

                        Rectangle {
                            width: Math.max(120, parent.width - 132)
                            height: 34
                            radius: Deck.radiusSmall
                            color: Deck.elevated
                            border.width: 1
                            border.color: hsPassInput.activeFocus ? Deck.accent : Deck.alpha(Deck.muted, 0.3)

                            TextInput {
                                id: hsPassInput
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 10
                                verticalAlignment: TextInput.AlignVCenter
                                text: root.hotspotPassDraft
                                echoMode: root.hotspotPasswordVisible ? TextInput.Normal : TextInput.Password
                                color: Deck.fg
                                font.family: Deck.monoFontFamily || Deck.fontFamily
                                font.pixelSize: Deck.fontSizeSmall
                                clip: true
                                onTextEdited: {
                                    root.hotspotDraftInitialized = true;
                                    root.hotspotPassDraft = text;
                                }
                            }
                        }

                        ActionButton {
                            text: root.hotspotPasswordVisible ? "Hide" : "Show"
                            compact: true
                            implicitWidth: 56
                            onClicked: root.hotspotPasswordVisible = !root.hotspotPasswordVisible
                        }

                        ActionButton {
                            text: "Copy"
                            compact: true
                            implicitWidth: 56
                            enabled: root.hotspotPassDraft.length > 0
                            onClicked: NetworkService.copyToClipboard(root.hotspotPassDraft)
                        }
                    }

                    Row {
                        width: parent.width
                        spacing: Deck.space8

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Band:"
                            font.family: Deck.fontFamily
                            font.pixelSize: Deck.fontSizeSmall
                            color: Deck.muted
                        }

                        ActionButton {
                            text: "2.4 GHz"
                            compact: true
                            variant: root.hotspotBandDraft === "bg" ? "accent" : "neutral"
                            onClicked: {
                                root.hotspotDraftInitialized = true;
                                root.hotspotBandDraft = "bg";
                            }
                        }

                        ActionButton {
                            text: "5 GHz"
                            compact: true
                            variant: root.hotspotBandDraft === "a" ? "accent" : "neutral"
                            onClicked: {
                                root.hotspotDraftInitialized = true;
                                root.hotspotBandDraft = "a";
                            }
                        }

                        Item { width: 8; height: 1 }

                        ActionButton {
                            text: "Save"
                            variant: "accent"
                            compact: true
                            enabled: root.hotspotDirty && root.hotspotSsidDraft.trim().length > 0 && root.hotspotPassDraft.length >= 8 && !NetworkService.busy
                            onClicked: NetworkService.saveHotspotConfig(root.hotspotSsidDraft, root.hotspotPassDraft, root.hotspotBandDraft)
                        }
                    }
                }

                // Right: QR code card
                Column {
                    width: hotspotFlow.wide ? 180 : parent.width
                    spacing: Deck.space8

                    Rectangle {
                        width: 156
                        height: 156
                        radius: Deck.radiusSmall
                        color: "#ffffff"
                        anchors.horizontalCenter: hotspotFlow.wide ? parent.horizontalCenter : undefined

                        Image {
                            anchors.fill: parent
                            anchors.margins: 8
                            source: NetworkService.hotspotQrUri
                            fillMode: Image.PreserveAspectFit
                            smooth: false
                            visible: NetworkService.hotspotQrUri.length > 0
                        }

                        Text {
                            anchors.centerIn: parent
                            visible: NetworkService.hotspotQrUri.length === 0
                            text: NetworkService.hotspotQrLoading ? "Generating…" : "QR unavailable"
                            font.family: Deck.fontFamily
                            font.pixelSize: Deck.fontSizeSmall
                            color: "#444444"
                        }
                    }

                    Text {
                        width: 156
                        anchors.horizontalCenter: hotspotFlow.wide ? parent.horizontalCenter : undefined
                        horizontalAlignment: Text.AlignHCenter
                        text: "Scan on phone to join"
                        font.family: Deck.fontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        color: Deck.muted
                    }
                }
            }

            // Connected clients list (when hotspot active)
            Column {
                visible: NetworkService.hotspot.active
                width: parent.width
                spacing: Deck.space8

                Text {
                    readonly property int clientCount: (NetworkService.hotspot.clients || []).length
                    text: "Connected Devices (" + clientCount + ")"
                        + (NetworkService.hotspot.ip4_address ? (" · Gateway " + NetworkService.hotspot.ip4_address) : "")
                    font.family: Deck.fontFamily
                    font.pixelSize: Deck.fontSizeSmall
                    font.weight: Font.DemiBold
                    color: Deck.fg
                }

                Text {
                    visible: (NetworkService.hotspot.clients || []).length === 0
                    text: "No devices connected yet."
                    font.family: Deck.fontFamily
                    font.pixelSize: Deck.fontSizeSmall
                    color: Deck.muted
                }

                Repeater {
                    model: NetworkService.hotspot.clients || []
                    delegate: Rectangle {
                        id: clientRow
                        required property var modelData
                        width: parent.width
                        height: 30
                        radius: Deck.radiusSmall
                        color: Deck.elevated

                        Row {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            spacing: Deck.space12

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: clientRow.modelData.hostname || clientRow.modelData.ip
                                font.family: Deck.fontFamily
                                font.pixelSize: Deck.fontSizeSmall
                                font.weight: Font.DemiBold
                                color: Deck.fg
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: clientRow.modelData.ip + " · " + clientRow.modelData.mac
                                font.family: Deck.monoFontFamily || Deck.fontFamily
                                font.pixelSize: Deck.fontSizeSmall
                                color: Deck.muted
                            }
                        }
                    }
                }
            }
            }
        }

        // VPN Section (collapsed by default)
        SectionCard {
            visible: NetworkService.available
            width: viewport.innerWidth
            cardPadding: viewport.cardPadding
            spacing: root.vpnExpanded ? Deck.space8 : 0
            clickableHeader: true
            onHeaderClicked: root.vpnExpanded = !root.vpnExpanded
            title: "VPN (" + ((NetworkService.vpn && NetworkService.vpn.profiles) ? NetworkService.vpn.profiles.length : 0) + ")"

            headerAction: [
                ActionButton {
                    visible: root.vpnExpanded
                    text: "Import VPN"
                    variant: "accent"
                    compact: true
                    enabled: !NetworkService.busy
                    onClicked: NetworkService.importVpnFile()
                },
                IconButton {
                    iconText: root.vpnExpanded ? "󰅃" : "󰅀"
                    iconPixelSize: 18
                    implicitWidth: 32
                    implicitHeight: 28
                    tooltipText: root.vpnExpanded ? "Hide VPN" : "Show VPN"
                    onClicked: root.vpnExpanded = !root.vpnExpanded
                }
            ]

            Column {
                visible: root.vpnExpanded
                width: parent.width
                spacing: Deck.space8

            // Plugin availability notice
            Rectangle {
                visible: !(NetworkService.vpn && NetworkService.vpn.plugins && NetworkService.vpn.plugins.openvpn)
                width: parent.width
                height: vpnPluginTxt.implicitHeight + 14
                radius: Deck.radiusSmall
                color: Deck.alpha(Deck.accent, 0.10)
                border.width: 1
                border.color: Deck.alpha(Deck.accent, 0.30)

                Text {
                    id: vpnPluginTxt
                    anchors.fill: parent
                    anchors.margins: 7
                    text: "WireGuard (.conf) is supported natively. For OpenVPN (.ovpn) files, install networkmanager-openvpn (sudo pacman -S networkmanager-openvpn)."
                    font.family: Deck.fontFamily
                    font.pixelSize: Deck.fontSizeSmall
                    color: Deck.muted
                    wrapMode: Text.WordWrap
                }
            }

            Text {
                visible: !NetworkService.vpn || !NetworkService.vpn.profiles || NetworkService.vpn.profiles.length === 0
                width: parent.width
                text: "No VPN connections configured. Click Import VPN to add a WireGuard (.conf) or OpenVPN (.ovpn) profile."
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.muted
                wrapMode: Text.WordWrap
            }

            Repeater {
                model: (NetworkService.vpn && NetworkService.vpn.profiles) ? NetworkService.vpn.profiles : []
                delegate: DeviceCard {
                    id: vpnCard
                    required property var modelData
                    width: parent.width
                    cardPadding: Deck.space12
                    nested: true
                    inlineBadges: true
                    groupActions: false
                    highlighted: !!vpnCard.modelData.active
                    title: String(vpnCard.modelData.name || vpnCard.modelData.uuid)
                    badges: [
                        {
                            text: netLogic.vpnTypeLabel(vpnCard.modelData.vpn_type),
                            textColor: Deck.muted,
                            bgColor: Deck.elevated
                        },
                        {
                            text: vpnCard.modelData.active ? "Connected" : "Disconnected",
                            textColor: vpnCard.modelData.active ? Deck.accent : Deck.muted,
                            bgColor: vpnCard.modelData.active ? Deck.alpha(Deck.accent, 0.16) : Deck.elevated,
                            borderColor: vpnCard.modelData.active ? Deck.alpha(Deck.accent, 0.45) : Deck.alpha(Deck.muted, 0.25)
                        }
                    ]
                    subtitle: {
                        var parts = [];
                        if (vpnCard.modelData.active && vpnCard.modelData.ip4_address) {
                            parts.push("IP: " + vpnCard.modelData.ip4_address);
                        }
                        if (vpnCard.modelData.device) {
                            parts.push(vpnCard.modelData.device);
                        }
                        parts.push(vpnCard.modelData.never_default ? "Split tunnel (remote subnet only)" : "Routes all traffic");
                        return parts.join(" · ");
                    }

                    actions: [
                        ActionButton {
                            text: vpnCard.modelData.active ? "Disconnect" : "Connect"
                            variant: vpnCard.modelData.active ? "danger" : "accent"
                            compact: true
                            enabled: !NetworkService.busy
                            onClicked: {
                                if (vpnCard.modelData.active) NetworkService.vpnDisconnect(vpnCard.modelData.uuid);
                                else NetworkService.vpnConnect(vpnCard.modelData.uuid);
                            }
                        },
                        ActionButton {
                            text: vpnCard.modelData.autoconnect ? "Auto: On" : "Auto: Off"
                            compact: true
                            enabled: !NetworkService.busy
                            onClicked: NetworkService.vpnUpdate(vpnCard.modelData.uuid, { autoconnect: !vpnCard.modelData.autoconnect })
                        },
                        ActionButton {
                            text: vpnCard.modelData.never_default ? "Split: On" : "Split: Off"
                            compact: true
                            enabled: !NetworkService.busy
                            onClicked: NetworkService.vpnUpdate(vpnCard.modelData.uuid, { never_default: !vpnCard.modelData.never_default })
                        },
                        ActionButton {
                            text: "Delete"
                            variant: "danger"
                            compact: true
                            enabled: !NetworkService.busy
                            onClicked: NetworkService.requestVpnDelete(vpnCard.modelData)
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
