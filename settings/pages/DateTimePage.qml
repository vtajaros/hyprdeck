pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import "../theme"
import "../shared_components"
import "../services"

Item {
    id: root

    property var nowDate: new Date()

    signal navigateRequested(string pageId, string subTab)

    Timer {
        interval: 1000
        repeat: true
        running: root.visible
        onTriggered: root.nowDate = new Date()
    }

    readonly property var timezoneItems: {
        const list = DateTimeService.timezones || [];
        const out = [];
        for (let i = 0; i < list.length; i++) {
            const tz = String(list[i]);
            out.push({ value: tz, label: tz });
        }
        return out;
    }

    readonly property var localeItems: {
        const list = DateTimeService.locales || [];
        const out = [];
        for (let i = 0; i < list.length; i++) {
            const loc = String(list[i]);
            out.push({ value: loc, label: loc });
        }
        return out;
    }

    PageViewport {
        id: viewport
        anchors.fill: parent
        widthProfile: "form"

        header: PageHeader {
            icon: "󰋼"
            title: "System"
            subtitle: "System clock synchronization, timezone, and locale settings."

            IconButton {
                iconText: "󰑐"
                circular: true
                spinning: DateTimeService.loading || DateTimeService.busy
                tooltipText: (DateTimeService.loading || DateTimeService.busy) ? "Refreshing..." : "Refresh"
                implicitWidth: 30
                implicitHeight: 30
                iconPixelSize: 15
                enabled: !DateTimeService.busy
                onClicked: DateTimeService.reload()
            }
        }

        SubTabBar {
            width: viewport.innerWidth
            tabs: [
                { id: "overview",    label: "Overview" },
                { id: "datetime",    label: "Date & Time" },
                { id: "backups",     label: "Backups" },
                { id: "diagnostics", label: "Diagnostics & Logs" }
            ]
            activeTab: "datetime"
            onTabSelected: function(tabId) {
                if (tabId === "overview" || tabId === "diagnostics") root.navigateRequested("sysinfo", tabId);
                else if (tabId === "backups") root.navigateRequested("backups", "");
            }
        }

        // Error banner
        Rectangle {
            visible: DateTimeService.error.length > 0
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
                text: DateTimeService.error
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.critical
                wrapMode: Text.WordWrap
            }
        }

        // Status banner
        Rectangle {
            visible: DateTimeService.statusMessage.length > 0 && DateTimeService.error.length === 0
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
                text: DateTimeService.statusMessage
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.accent
                wrapMode: Text.WordWrap
            }
        }

        // Clock & NTP Sync Card
        SectionCard {
            width: viewport.innerWidth
            cardPadding: viewport.cardPadding
            spacing: Deck.space12
            title: "Clock & Synchronization"
            subtitle: "Current local time and automatic network time sync (NTP)."

            // Live clock banner
            Rectangle {
                width: parent.width
                height: clockCol.implicitHeight + Deck.space16
                radius: Deck.radiusSmall
                color: Deck.elevated
                border.width: 1
                border.color: Deck.alpha(Deck.muted, 0.18)

                Column {
                    id: clockCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: Deck.space16
                    anchors.rightMargin: Deck.space16
                    spacing: 4

                    Text {
                        text: Qt.formatDateTime(root.nowDate, "hh:mm:ss AP")
                        font.family: Deck.headingFontFamily
                        font.pixelSize: Math.max(22, Deck.headingFontSize + 6)
                        font.weight: Font.Bold
                        color: Deck.accent
                    }

                    Text {
                        text: Qt.formatDateTime(root.nowDate, "dddd, MMMM d, yyyy") + (DateTimeService.timezone.length > 0 ? (" · " + DateTimeService.timezone) : "")
                        font.family: Deck.fontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        color: Deck.fg
                        wrapMode: Text.WordWrap
                        width: parent.width
                    }
                }
            }

            ControlRow {
                width: parent.width
                showCardChrome: false
                cardPadding: Deck.space8
                title: "Automatic Time Sync (NTP)"
                description: DateTimeService.ntpSynced
                    ? "System clock is synchronized with network time servers."
                    : "Synchronize clock automatically over the network."
                badgeText: DateTimeService.ntpSynced ? "Synced" : (DateTimeService.ntpEnabled ? "Syncing" : "Manual")
                badgeColor: DateTimeService.ntpSynced ? Deck.accent : Deck.muted
                badgeBgColor: DateTimeService.ntpSynced ? Deck.alpha(Deck.accent, 0.16) : Deck.elevated

                ToggleSwitch {
                    checked: DateTimeService.ntpEnabled
                    enabled: DateTimeService.available && !DateTimeService.busy
                    onToggled: DateTimeService.setNtpEnabled(!DateTimeService.ntpEnabled)
                }
            }
        }

        // Region & Timezone Card
        SectionCard {
            width: viewport.innerWidth
            cardPadding: viewport.cardPadding
            spacing: Deck.space8
            title: "Region & Timezone"
            subtitle: "System timezone, language, and regional formatting."

            ControlRow {
                width: parent.width
                showCardChrome: false
                cardPadding: Deck.space8
                title: "Timezone"
                description: DateTimeService.timezone.length > 0
                    ? ("Active timezone: " + DateTimeService.timezone)
                    : "Choose your system timezone."

                DropdownSelect {
                    dropdownWidth: 260
                    width: 260
                    searchable: true
                    searchPlaceholder: "Search timezone (e.g. Asia/Manila)..."
                    maxVisibleItems: 8
                    model: root.timezoneItems
                    currentValue: DateTimeService.timezone
                    placeholder: "Select timezone..."
                    enabled: DateTimeService.available && root.timezoneItems.length > 0 && !DateTimeService.busy
                    onActivated: function(val) {
                        if (val !== DateTimeService.timezone) {
                            DateTimeService.setTimezone(val);
                        }
                    }
                }
            }

            Rectangle {
                width: parent.width
                height: 1
                color: Deck.alpha(Deck.muted, 0.14)
            }

            ControlRow {
                width: parent.width
                showCardChrome: false
                cardPadding: Deck.space8
                title: "System Locale (LANG)"
                description: "Choose from installed locales (applies to new sessions)."

                DropdownSelect {
                    dropdownWidth: 260
                    width: 260
                    model: root.localeItems
                    currentValue: DateTimeService.locale
                    placeholder: "Select locale..."
                    enabled: DateTimeService.available && root.localeItems.length > 0 && !DateTimeService.busy
                    onActivated: function(val) {
                        if (val !== DateTimeService.locale) {
                            DateTimeService.setLocale(val);
                        }
                    }
                }
            }
        }
    }
}
