pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "../theme"
import "../shared_components"
import "../services"

// KDE/Windows-style Connection Settings Modal (General, IPv4, IPv6, DNS, Gateway, MTU).
Rectangle {
    id: root

    visible: NetworkService.profileEditorOpen
    color: Deck.alpha(Deck.bg, 0.72)
    focus: NetworkService.profileEditorOpen

    Keys.onEscapePressed: function(event) {
        if (NetworkService.profileEditorOpen && !NetworkService.profileSaving) {
            NetworkService.closeProfileEditor();
            event.accepted = true;
        }
    }

    NetworkControlLogic {
        id: netLogic
    }

    property string editTab: "ipv4" // "ipv4" | "ipv6" | "general"
    property string editUuid: ""
    property string editType: ""
    property bool editAutoconnect: true
    property string editMetered: "unknown"
    property string editIp4Method: "auto"
    property bool editIp4IgnoreAutoDns: false
    property string editIp6Method: "auto"
    property bool editIp6IgnoreAutoDns: false
    property bool editApplyNow: true

    function populateFromProfile(prof) {
        if (!prof) return;
        root.editTab = "ipv4";
        root.editUuid = String(prof.uuid || "");
        root.editType = String(prof.type || "");
        root.editAutoconnect = !!prof.autoconnect;
        root.editMetered = String(prof.metered || "unknown");
        root.editApplyNow = true;

        nameInput.text = String(prof.name || "");
        mtuInput.text = String(prof.mtu || "auto");

        var ip4 = prof.ipv4 || ({});
        root.editIp4Method = String(ip4.method || "auto");
        var firstIp4 = (ip4.addresses && ip4.addresses.length > 0) ? String(ip4.addresses[0]) : "";
        var split4 = netLogic.splitCidr(firstIp4);
        ip4AddrInput.text = split4.ip;
        ip4PrefixInput.text = split4.prefix;
        ip4GatewayInput.text = String(ip4.gateway || "");
        ip4DnsInput.text = (ip4.dns && ip4.dns.length > 0) ? ip4.dns.join(", ") : "";
        ip4SearchInput.text = (ip4.dns_search && ip4.dns_search.length > 0) ? ip4.dns_search.join(", ") : "";
        root.editIp4IgnoreAutoDns = !!ip4.ignore_auto_dns;

        var ip6 = prof.ipv6 || ({});
        root.editIp6Method = String(ip6.method || "auto");
        ip6AddrsInput.text = (ip6.addresses && ip6.addresses.length > 0) ? ip6.addresses.join(", ") : "";
        ip6GatewayInput.text = String(ip6.gateway || "");
        ip6DnsInput.text = (ip6.dns && ip6.dns.length > 0) ? ip6.dns.join(", ") : "";
        ip6SearchInput.text = (ip6.dns_search && ip6.dns_search.length > 0) ? ip6.dns_search.join(", ") : "";
        root.editIp6IgnoreAutoDns = !!ip6.ignore_auto_dns;
    }

    function submitProfile() {
        if (root.editUuid.length === 0 || NetworkService.profileSaving) return;

        var ip4Addrs = [];
        if (root.editIp4Method === "manual") {
            let combined = netLogic.combineCidr(ip4AddrInput.text, ip4PrefixInput.text);
            if (combined.length > 0) ip4Addrs.push(combined);
        }

        var payload = {
            name: nameInput.text.trim(),
            autoconnect: root.editAutoconnect,
            metered: root.editMetered,
            mtu: mtuInput.text.trim() || "auto",
            ipv4: {
                method: root.editIp4Method,
                addresses: ip4Addrs,
                gateway: ip4GatewayInput.text.trim(),
                dns: ip4DnsInput.text.trim(),
                dns_search: ip4SearchInput.text.trim(),
                ignore_auto_dns: root.editIp4IgnoreAutoDns
            },
            ipv6: {
                method: root.editIp6Method,
                addresses: ip6AddrsInput.text.trim(),
                gateway: ip6GatewayInput.text.trim(),
                dns: ip6DnsInput.text.trim(),
                dns_search: ip6SearchInput.text.trim(),
                ignore_auto_dns: root.editIp6IgnoreAutoDns
            }
        };

        NetworkService.saveProfile(root.editUuid, payload, root.editApplyNow);
    }

    Connections {
        target: NetworkService
        function onActiveProfileChanged() {
            if (NetworkService.activeProfile) {
                root.populateFromProfile(NetworkService.activeProfile);
            }
        }
    }

    // Backdrop absorbs clicks
    MouseArea {
        anchors.fill: parent
        onClicked: {}
    }

    Rectangle {
        id: dialogCard
        anchors.centerIn: parent
        width: Math.min(560, parent.width - Deck.space24)
        height: Math.min(620, parent.height - Deck.space24)
        radius: Deck.radius
        color: Deck.surface
        border.width: 1
        border.color: Deck.accent

        // Prevent backdrop click-through
        MouseArea {
            anchors.fill: parent
            onClicked: {}
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 18
            spacing: Deck.space12

            // ---------------- Header ----------------
            RowLayout {
                Layout.fillWidth: true
                spacing: Deck.space8

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2

                    Text {
                        Layout.fillWidth: true
                        text: nameInput.text.trim().length > 0 ? nameInput.text.trim() : "Connection Settings"
                        font.family: Deck.fontFamily
                        font.pixelSize: Deck.fontSizeMedium
                        font.weight: Font.Bold
                        color: Deck.fg
                        elide: Text.ElideRight
                    }

                    Text {
                        Layout.fillWidth: true
                        text: (root.editType === "802-3-ethernet" ? "Ethernet" : (root.editType === "802-11-wireless" ? "Wi-Fi" : root.editType))
                            + (root.editUuid.length > 0 ? (" · " + root.editUuid) : "")
                        font.family: Deck.fontFamily
                        font.pixelSize: Deck.fontSizeSmall - 1
                        color: Deck.muted
                        elide: Text.ElideRight
                    }
                }

                IconButton {
                    iconText: "󰅖"
                    tooltipText: "Close"
                    enabled: !NetworkService.profileSaving
                    onClicked: NetworkService.closeProfileEditor()
                }
            }

            // ---------------- Tab Bar ----------------
            RowLayout {
                Layout.fillWidth: true
                spacing: Deck.space8

                ActionButton {
                    text: "IPv4"
                    compact: true
                    variant: root.editTab === "ipv4" ? "accent" : "neutral"
                    onClicked: root.editTab = "ipv4"
                }

                ActionButton {
                    text: "IPv6"
                    compact: true
                    variant: root.editTab === "ipv6" ? "accent" : "neutral"
                    onClicked: root.editTab = "ipv6"
                }

                ActionButton {
                    text: "General"
                    compact: true
                    variant: root.editTab === "general" ? "accent" : "neutral"
                    onClicked: root.editTab = "general"
                }

                Item { Layout.fillWidth: true }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                color: Deck.alpha(Deck.muted, 0.22)
            }

            // ---------------- Loading State ----------------
            Item {
                visible: NetworkService.profileLoading
                Layout.fillWidth: true
                Layout.fillHeight: true

                Text {
                    anchors.centerIn: parent
                    text: "Loading connection settings…"
                    font.family: Deck.fontFamily
                    font.pixelSize: Deck.fontSizeSmall
                    color: Deck.muted
                }
            }

            // ---------------- Form Body ----------------
            Flickable {
                id: bodyFlick
                visible: !NetworkService.profileLoading && !!NetworkService.activeProfile
                Layout.fillWidth: true
                Layout.fillHeight: true
                contentWidth: width
                contentHeight: bodyCol.implicitHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds

                Column {
                    id: bodyCol
                    width: bodyFlick.width
                    spacing: Deck.space12

                    // ============ IPv4 TAB ============
                    Column {
                        visible: root.editTab === "ipv4"
                        width: parent.width
                        spacing: Deck.space12

                        Text {
                            text: "IPv4 Assignment Method"
                            font.family: Deck.fontFamily
                            font.pixelSize: Deck.fontSizeSmall
                            font.weight: Font.DemiBold
                            color: Deck.fg
                        }

                        Flow {
                            width: parent.width
                            spacing: Deck.space8

                            Repeater {
                                model: [
                                    { value: "auto", label: "Automatic (DHCP)" },
                                    { value: "manual", label: "Manual (Static)" },
                                    { value: "disabled", label: "Disabled" }
                                ]

                                ActionButton {
                                    required property var modelData
                                    text: modelData.label
                                    compact: true
                                    variant: root.editIp4Method === modelData.value ? "accent" : "neutral"
                                    onClicked: root.editIp4Method = modelData.value
                                }
                            }
                        }

                        // Static IPv4 Address + Subnet/Prefix + Gateway
                        Column {
                            visible: root.editIp4Method === "manual"
                            width: parent.width
                            spacing: Deck.space8

                            RowLayout {
                                width: parent.width
                                spacing: Deck.space8

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    Layout.preferredWidth: 2
                                    spacing: 4

                                    Text {
                                        text: "IPv4 Address"
                                        font.family: Deck.fontFamily
                                        font.pixelSize: Deck.fontSizeSmall - 1
                                        color: Deck.muted
                                    }

                                    Rectangle {
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 36
                                        radius: Deck.radiusSmall
                                        color: Deck.elevated
                                        border.width: 1
                                        border.color: ip4AddrInput.activeFocus ? Deck.accent : Deck.alpha(Deck.muted, 0.3)

                                        TextInput {
                                            id: ip4AddrInput
                                            anchors.fill: parent
                                            anchors.leftMargin: 10
                                            anchors.rightMargin: 10
                                            verticalAlignment: TextInput.AlignVCenter
                                            selectByMouse: true
                                            color: Deck.fg
                                            font.family: Deck.fontFamily
                                            font.pixelSize: Deck.fontSizeSmall
                                            clip: true

                                            Text {
                                                visible: ip4AddrInput.text.length === 0 && !ip4AddrInput.activeFocus
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: "192.168.1.50"
                                                font.family: Deck.fontFamily
                                                font.pixelSize: Deck.fontSizeSmall
                                                color: Deck.muted
                                            }
                                        }
                                    }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    Layout.preferredWidth: 1
                                    spacing: 4

                                    Text {
                                        text: "Prefix / Subnet Mask"
                                        font.family: Deck.fontFamily
                                        font.pixelSize: Deck.fontSizeSmall - 1
                                        color: Deck.muted
                                    }

                                    Rectangle {
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 36
                                        radius: Deck.radiusSmall
                                        color: Deck.elevated
                                        border.width: 1
                                        border.color: ip4PrefixInput.activeFocus ? Deck.accent : Deck.alpha(Deck.muted, 0.3)

                                        TextInput {
                                            id: ip4PrefixInput
                                            anchors.fill: parent
                                            anchors.leftMargin: 10
                                            anchors.rightMargin: 10
                                            verticalAlignment: TextInput.AlignVCenter
                                            selectByMouse: true
                                            color: Deck.fg
                                            font.family: Deck.fontFamily
                                            font.pixelSize: Deck.fontSizeSmall
                                            clip: true

                                            Text {
                                                visible: ip4PrefixInput.text.length === 0 && !ip4PrefixInput.activeFocus
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: "24 or 255.255.255.0"
                                                font.family: Deck.fontFamily
                                                font.pixelSize: Deck.fontSizeSmall
                                                color: Deck.muted
                                            }
                                        }
                                    }
                                }
                            }

                            Text {
                                text: "Default Gateway"
                                font.family: Deck.fontFamily
                                font.pixelSize: Deck.fontSizeSmall - 1
                                color: Deck.muted
                            }

                            Rectangle {
                                width: parent.width
                                height: 36
                                radius: Deck.radiusSmall
                                color: Deck.elevated
                                border.width: 1
                                border.color: ip4GatewayInput.activeFocus ? Deck.accent : Deck.alpha(Deck.muted, 0.3)

                                TextInput {
                                    id: ip4GatewayInput
                                    anchors.fill: parent
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 10
                                    verticalAlignment: TextInput.AlignVCenter
                                    selectByMouse: true
                                    color: Deck.fg
                                    font.family: Deck.fontFamily
                                    font.pixelSize: Deck.fontSizeSmall
                                    clip: true

                                    Text {
                                        visible: ip4GatewayInput.text.length === 0 && !ip4GatewayInput.activeFocus
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "192.168.1.1"
                                        font.family: Deck.fontFamily
                                        font.pixelSize: Deck.fontSizeSmall
                                        color: Deck.muted
                                    }
                                }
                            }
                        }

                        // DNS & Search Domains (auto or manual)
                        Column {
                            visible: root.editIp4Method !== "disabled"
                            width: parent.width
                            spacing: Deck.space8

                            RowLayout {
                                width: parent.width
                                spacing: Deck.space8

                                Text {
                                    text: "DNS Servers"
                                    font.family: Deck.fontFamily
                                    font.pixelSize: Deck.fontSizeSmall
                                    font.weight: Font.DemiBold
                                    color: Deck.fg
                                    Layout.fillWidth: true
                                }

                                ActionButton {
                                    text: "Auto"
                                    compact: true
                                    variant: ip4DnsInput.text.trim().length === 0 && !root.editIp4IgnoreAutoDns ? "accent" : "neutral"
                                    onClicked: {
                                        ip4DnsInput.text = "";
                                        root.editIp4IgnoreAutoDns = false;
                                    }
                                }

                                ActionButton {
                                    text: "Cloudflare"
                                    compact: true
                                    variant: ip4DnsInput.text.indexOf("1.1.1.1") !== -1 ? "accent" : "neutral"
                                    onClicked: {
                                        ip4DnsInput.text = "1.1.1.1, 1.0.0.1";
                                        root.editIp4IgnoreAutoDns = true;
                                    }
                                }

                                ActionButton {
                                    text: "Google"
                                    compact: true
                                    variant: ip4DnsInput.text.indexOf("8.8.8.8") !== -1 ? "accent" : "neutral"
                                    onClicked: {
                                        ip4DnsInput.text = "8.8.8.8, 8.8.4.4";
                                        root.editIp4IgnoreAutoDns = true;
                                    }
                                }

                                ActionButton {
                                    text: "Quad9"
                                    compact: true
                                    variant: ip4DnsInput.text.indexOf("9.9.9.9") !== -1 ? "accent" : "neutral"
                                    onClicked: {
                                        ip4DnsInput.text = "9.9.9.9, 149.112.112.112";
                                        root.editIp4IgnoreAutoDns = true;
                                    }
                                }
                            }

                            Rectangle {
                                width: parent.width
                                height: 36
                                radius: Deck.radiusSmall
                                color: Deck.elevated
                                border.width: 1
                                border.color: ip4DnsInput.activeFocus ? Deck.accent : Deck.alpha(Deck.muted, 0.3)

                                TextInput {
                                    id: ip4DnsInput
                                    anchors.fill: parent
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 10
                                    verticalAlignment: TextInput.AlignVCenter
                                    selectByMouse: true
                                    color: Deck.fg
                                    font.family: Deck.fontFamily
                                    font.pixelSize: Deck.fontSizeSmall
                                    clip: true

                                    Text {
                                        visible: ip4DnsInput.text.length === 0 && !ip4DnsInput.activeFocus
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "Comma-separated (e.g. 1.1.1.1, 8.8.8.8) or leave blank for Auto"
                                        font.family: Deck.fontFamily
                                        font.pixelSize: Deck.fontSizeSmall
                                        color: Deck.muted
                                    }
                                }
                            }

                            Text {
                                text: "Search Domains (Optional)"
                                font.family: Deck.fontFamily
                                font.pixelSize: Deck.fontSizeSmall - 1
                                color: Deck.muted
                            }

                            Rectangle {
                                width: parent.width
                                height: 36
                                radius: Deck.radiusSmall
                                color: Deck.elevated
                                border.width: 1
                                border.color: ip4SearchInput.activeFocus ? Deck.accent : Deck.alpha(Deck.muted, 0.3)

                                TextInput {
                                    id: ip4SearchInput
                                    anchors.fill: parent
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 10
                                    verticalAlignment: TextInput.AlignVCenter
                                    selectByMouse: true
                                    color: Deck.fg
                                    font.family: Deck.fontFamily
                                    font.pixelSize: Deck.fontSizeSmall
                                    clip: true

                                    Text {
                                        visible: ip4SearchInput.text.length === 0 && !ip4SearchInput.activeFocus
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "home.arpa, corp.local"
                                        font.family: Deck.fontFamily
                                        font.pixelSize: Deck.fontSizeSmall
                                        color: Deck.muted
                                    }
                                }
                            }

                            ToggleSwitch {
                                visible: root.editIp4Method === "auto"
                                label: "Ignore automatic (DHCP) DNS servers"
                                checked: root.editIp4IgnoreAutoDns
                                onToggled: root.editIp4IgnoreAutoDns = !root.editIp4IgnoreAutoDns
                            }
                        }
                    }

                    // ============ IPv6 TAB ============
                    Column {
                        visible: root.editTab === "ipv6"
                        width: parent.width
                        spacing: Deck.space12

                        Text {
                            text: "IPv6 Assignment Method"
                            font.family: Deck.fontFamily
                            font.pixelSize: Deck.fontSizeSmall
                            font.weight: Font.DemiBold
                            color: Deck.fg
                        }

                        Flow {
                            width: parent.width
                            spacing: Deck.space8

                            Repeater {
                                model: [
                                    { value: "auto", label: "Automatic" },
                                    { value: "dhcp", label: "DHCPv6" },
                                    { value: "manual", label: "Manual" },
                                    { value: "disabled", label: "Disabled" },
                                    { value: "ignore", label: "Ignore" }
                                ]

                                ActionButton {
                                    required property var modelData
                                    text: modelData.label
                                    compact: true
                                    variant: root.editIp6Method === modelData.value ? "accent" : "neutral"
                                    onClicked: root.editIp6Method = modelData.value
                                }
                            }
                        }

                        Column {
                            visible: root.editIp6Method === "manual"
                            width: parent.width
                            spacing: Deck.space8

                            Text {
                                text: "IPv6 Address / Prefix"
                                font.family: Deck.fontFamily
                                font.pixelSize: Deck.fontSizeSmall - 1
                                color: Deck.muted
                            }

                            Rectangle {
                                width: parent.width
                                height: 36
                                radius: Deck.radiusSmall
                                color: Deck.elevated
                                border.width: 1
                                border.color: ip6AddrsInput.activeFocus ? Deck.accent : Deck.alpha(Deck.muted, 0.3)

                                TextInput {
                                    id: ip6AddrsInput
                                    anchors.fill: parent
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 10
                                    verticalAlignment: TextInput.AlignVCenter
                                    selectByMouse: true
                                    color: Deck.fg
                                    font.family: Deck.fontFamily
                                    font.pixelSize: Deck.fontSizeSmall
                                    clip: true

                                    Text {
                                        visible: ip6AddrsInput.text.length === 0 && !ip6AddrsInput.activeFocus
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "fd00::50/64"
                                        font.family: Deck.fontFamily
                                        font.pixelSize: Deck.fontSizeSmall
                                        color: Deck.muted
                                    }
                                }
                            }

                            Text {
                                text: "IPv6 Gateway"
                                font.family: Deck.fontFamily
                                font.pixelSize: Deck.fontSizeSmall - 1
                                color: Deck.muted
                            }

                            Rectangle {
                                width: parent.width
                                height: 36
                                radius: Deck.radiusSmall
                                color: Deck.elevated
                                border.width: 1
                                border.color: ip6GatewayInput.activeFocus ? Deck.accent : Deck.alpha(Deck.muted, 0.3)

                                TextInput {
                                    id: ip6GatewayInput
                                    anchors.fill: parent
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 10
                                    verticalAlignment: TextInput.AlignVCenter
                                    selectByMouse: true
                                    color: Deck.fg
                                    font.family: Deck.fontFamily
                                    font.pixelSize: Deck.fontSizeSmall
                                    clip: true

                                    Text {
                                        visible: ip6GatewayInput.text.length === 0 && !ip6GatewayInput.activeFocus
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "fd00::1"
                                        font.family: Deck.fontFamily
                                        font.pixelSize: Deck.fontSizeSmall
                                        color: Deck.muted
                                    }
                                }
                            }
                        }

                        Column {
                            visible: root.editIp6Method !== "disabled" && root.editIp6Method !== "ignore"
                            width: parent.width
                            spacing: Deck.space8

                            RowLayout {
                                width: parent.width
                                spacing: Deck.space8

                                Text {
                                    text: "IPv6 DNS Servers"
                                    font.family: Deck.fontFamily
                                    font.pixelSize: Deck.fontSizeSmall
                                    font.weight: Font.DemiBold
                                    color: Deck.fg
                                    Layout.fillWidth: true
                                }

                                ActionButton {
                                    text: "Auto"
                                    compact: true
                                    variant: ip6DnsInput.text.trim().length === 0 && !root.editIp6IgnoreAutoDns ? "accent" : "neutral"
                                    onClicked: {
                                        ip6DnsInput.text = "";
                                        root.editIp6IgnoreAutoDns = false;
                                    }
                                }

                                ActionButton {
                                    text: "Cloudflare"
                                    compact: true
                                    variant: ip6DnsInput.text.indexOf("2606:4700") !== -1 ? "accent" : "neutral"
                                    onClicked: {
                                        ip6DnsInput.text = "2606:4700:4700::1111, 2606:4700:4700::1001";
                                        root.editIp6IgnoreAutoDns = true;
                                    }
                                }

                                ActionButton {
                                    text: "Google"
                                    compact: true
                                    variant: ip6DnsInput.text.indexOf("2001:4860") !== -1 ? "accent" : "neutral"
                                    onClicked: {
                                        ip6DnsInput.text = "2001:4860:4860::8888, 2001:4860:4860::8844";
                                        root.editIp6IgnoreAutoDns = true;
                                    }
                                }
                            }

                            Rectangle {
                                width: parent.width
                                height: 36
                                radius: Deck.radiusSmall
                                color: Deck.elevated
                                border.width: 1
                                border.color: ip6DnsInput.activeFocus ? Deck.accent : Deck.alpha(Deck.muted, 0.3)

                                TextInput {
                                    id: ip6DnsInput
                                    anchors.fill: parent
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 10
                                    verticalAlignment: TextInput.AlignVCenter
                                    selectByMouse: true
                                    color: Deck.fg
                                    font.family: Deck.fontFamily
                                    font.pixelSize: Deck.fontSizeSmall
                                    clip: true

                                    Text {
                                        visible: ip6DnsInput.text.length === 0 && !ip6DnsInput.activeFocus
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "Comma-separated IPv6 DNS or leave blank for Auto"
                                        font.family: Deck.fontFamily
                                        font.pixelSize: Deck.fontSizeSmall
                                        color: Deck.muted
                                    }
                                }
                            }

                            Text {
                                text: "Search Domains (Optional)"
                                font.family: Deck.fontFamily
                                font.pixelSize: Deck.fontSizeSmall - 1
                                color: Deck.muted
                            }

                            Rectangle {
                                width: parent.width
                                height: 36
                                radius: Deck.radiusSmall
                                color: Deck.elevated
                                border.width: 1
                                border.color: ip6SearchInput.activeFocus ? Deck.accent : Deck.alpha(Deck.muted, 0.3)

                                TextInput {
                                    id: ip6SearchInput
                                    anchors.fill: parent
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 10
                                    verticalAlignment: TextInput.AlignVCenter
                                    selectByMouse: true
                                    color: Deck.fg
                                    font.family: Deck.fontFamily
                                    font.pixelSize: Deck.fontSizeSmall
                                    clip: true

                                    Text {
                                        visible: ip6SearchInput.text.length === 0 && !ip6SearchInput.activeFocus
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "home.arpa"
                                        font.family: Deck.fontFamily
                                        font.pixelSize: Deck.fontSizeSmall
                                        color: Deck.muted
                                    }
                                }
                            }

                            ToggleSwitch {
                                visible: root.editIp6Method === "auto" || root.editIp6Method === "dhcp"
                                label: "Ignore automatic IPv6 DNS servers"
                                checked: root.editIp6IgnoreAutoDns
                                onToggled: root.editIp6IgnoreAutoDns = !root.editIp6IgnoreAutoDns
                            }
                        }
                    }

                    // ============ GENERAL TAB ============
                    Column {
                        visible: root.editTab === "general"
                        width: parent.width
                        spacing: Deck.space12

                        Text {
                            text: "Connection Name"
                            font.family: Deck.fontFamily
                            font.pixelSize: Deck.fontSizeSmall - 1
                            color: Deck.muted
                        }

                        Rectangle {
                            width: parent.width
                            height: 36
                            radius: Deck.radiusSmall
                            color: Deck.elevated
                            border.width: 1
                            border.color: nameInput.activeFocus ? Deck.accent : Deck.alpha(Deck.muted, 0.3)

                            TextInput {
                                id: nameInput
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 10
                                verticalAlignment: TextInput.AlignVCenter
                                selectByMouse: true
                                color: Deck.fg
                                font.family: Deck.fontFamily
                                font.pixelSize: Deck.fontSizeSmall
                                clip: true
                            }
                        }

                        ToggleSwitch {
                            label: "Connect automatically with priority"
                            checked: root.editAutoconnect
                            onToggled: root.editAutoconnect = !root.editAutoconnect
                        }

                        Text {
                            text: "Metered Connection"
                            font.family: Deck.fontFamily
                            font.pixelSize: Deck.fontSizeSmall
                            font.weight: Font.DemiBold
                            color: Deck.fg
                        }

                        Flow {
                            width: parent.width
                            spacing: Deck.space8

                            Repeater {
                                model: [
                                    { value: "unknown", label: "Automatic" },
                                    { value: "no", label: "No" },
                                    { value: "yes", label: "Yes" }
                                ]

                                ActionButton {
                                    required property var modelData
                                    text: modelData.label
                                    compact: true
                                    variant: root.editMetered === modelData.value ? "accent" : "neutral"
                                    onClicked: root.editMetered = modelData.value
                                }
                            }
                        }

                        Text {
                            text: "MTU (Maximum Transmission Unit)"
                            font.family: Deck.fontFamily
                            font.pixelSize: Deck.fontSizeSmall - 1
                            color: Deck.muted
                        }

                        Rectangle {
                            width: parent.width
                            height: 36
                            radius: Deck.radiusSmall
                            color: Deck.elevated
                            border.width: 1
                            border.color: mtuInput.activeFocus ? Deck.accent : Deck.alpha(Deck.muted, 0.3)

                            TextInput {
                                id: mtuInput
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 10
                                verticalAlignment: TextInput.AlignVCenter
                                selectByMouse: true
                                color: Deck.fg
                                font.family: Deck.fontFamily
                                font.pixelSize: Deck.fontSizeSmall
                                clip: true

                                Text {
                                    visible: mtuInput.text.length === 0 && !mtuInput.activeFocus
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "auto (or 576–9000, e.g. 1500)"
                                    font.family: Deck.fontFamily
                                    font.pixelSize: Deck.fontSizeSmall
                                    color: Deck.muted
                                }
                            }
                        }
                    }
                }
            }

            // ---------------- Error Banner ----------------
            Rectangle {
                visible: NetworkService.profileError.length > 0
                Layout.fillWidth: true
                implicitHeight: profErrTxt.implicitHeight + 14
                radius: Deck.radiusSmall
                color: Deck.alpha(Deck.critical, 0.14)
                border.width: 1
                border.color: Deck.alpha(Deck.critical, 0.5)

                Text {
                    id: profErrTxt
                    anchors.fill: parent
                    anchors.margins: 7
                    text: NetworkService.profileError
                    font.family: Deck.fontFamily
                    font.pixelSize: Deck.fontSizeSmall
                    color: Deck.critical
                    wrapMode: Text.WordWrap
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                color: Deck.alpha(Deck.muted, 0.22)
            }

            // ---------------- Footer ----------------
            RowLayout {
                Layout.fillWidth: true
                spacing: Deck.space8

                ToggleSwitch {
                    label: "Apply immediately"
                    checked: root.editApplyNow
                    enabled: !NetworkService.profileSaving
                    onToggled: root.editApplyNow = !root.editApplyNow
                }

                Item { Layout.fillWidth: true }

                ActionButton {
                    text: "Cancel"
                    compact: true
                    enabled: !NetworkService.profileSaving
                    onClicked: NetworkService.closeProfileEditor()
                }

                ActionButton {
                    text: NetworkService.profileSaving ? "Saving…" : "Save"
                    variant: "accent"
                    compact: true
                    enabled: !NetworkService.profileLoading && !NetworkService.profileSaving && !!NetworkService.activeProfile
                    onClicked: root.submitProfile()
                }
            }
        }
    }
}
