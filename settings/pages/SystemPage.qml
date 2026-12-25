pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import "../theme"
import "../shared_components"
import "../components"
import "../services"

Item {
    id: root

    PowerControlLogic {
        id: pwrLogic
    }

    property string activeSubTab: "overview" // "overview" | "diagnostics"
    property string logFilter: "all"         // "all" | "quickshell" | "hyprland" | "errors"
    property bool copiedNotice: false

    signal navigateRequested(string pageId, string subTab)

    onActiveSubTabChanged: {
        if (activeSubTab === "diagnostics" && !SystemService.diagAvailable && !SystemService.diagLoading) {
            SystemService.reloadDiagnostics();
        }
    }

    readonly property var subTabs: [
        { id: "overview",    label: "Overview" },
        { id: "datetime",    label: "Date & Time" },
        { id: "backups",     label: "Backups" },
        { id: "diagnostics", label: "Diagnostics & Logs" }
    ]

    // Hidden TextEdit used for pure Qt clipboard copy without external processes
    TextEdit {
        id: copyBuffer
        visible: false
    }

    Timer {
        id: copyResetTimer
        interval: 2000
        repeat: false
        onTriggered: root.copiedNotice = false
    }

    readonly property var infoRows: {
        const inf = SystemService.info || ({});
        const rows = [];
        const pushRow = function(label, val) {
            if (val !== undefined && val !== null && String(val).length > 0) {
                rows.push({ label: label, value: String(val) });
            }
        };
        pushRow("Hostname", inf.hostname);
        pushRow("Operating System", inf.os_name);
        pushRow("OS Age", inf.os_age);
        pushRow("Kernel", inf.kernel);
        pushRow("Hardware", inf.vendor_model);
        pushRow("Processor", inf.cpu_model ? (inf.cpu_model + (inf.cpu_cores ? (" (" + inf.cpu_cores + " threads)") : "")) : null);
        if (inf.ram_used && inf.ram_total) {
            pushRow("Memory", inf.ram_used + " / " + inf.ram_total);
        }
        if (inf.disk_root_used && inf.disk_root_total) {
            pushRow("Root Filesystem (/)", inf.disk_root_used + " / " + inf.disk_root_total + (inf.disk_root_percent ? (" (" + inf.disk_root_percent + ")") : ""));
        }
        pushRow("GPU", inf.gpu);
        pushRow("Uptime", inf.uptime);
        pushRow("Hyprland", inf.hyprland_version);
        pushRow("Quickshell", inf.quickshell_version);
        return rows;
    }

    readonly property var filteredLogs: {
        const lines = SystemService.recentLogs || [];
        const mode = root.logFilter;
        if (mode === "all") return lines;
        return lines.filter(function(line) {
            const low = String(line || "").toLowerCase();
            if (mode === "quickshell") return low.indexOf("quickshell") !== -1 || low.indexOf("hyprdeck") !== -1;
            if (mode === "hyprland") return low.indexOf("hypr") !== -1;
            if (mode === "errors") return low.indexOf("err") !== -1 || low.indexOf("warn") !== -1 || low.indexOf("fail") !== -1 || low.indexOf("crit") !== -1;
            return true;
        });
    }

    PageViewport {
        id: viewport
        anchors.fill: parent
        widthProfile: "form"

        header: PageHeader {
            icon: "󰋼"
            title: "System"
            subtitle: root.activeSubTab === "overview"
                ? "Hardware, OS, and compositor summary (privacy-safe; IDs omitted)."
                : "Hyprland config errors, failed systemd units, and recent session logs."

            ActionButton {
                text: root.copiedNotice ? "Copied" : (root.activeSubTab === "overview" ? "Copy all" : "Copy logs")
                variant: "accent"
                compact: true
                enabled: root.activeSubTab === "overview"
                    ? (SystemService.available && root.infoRows.length > 0)
                    : (root.filteredLogs.length > 0)
                onClicked: {
                    copyBuffer.text = root.activeSubTab === "overview"
                        ? pwrLogic.formatCopyAllText(SystemService.info)
                        : root.filteredLogs.join("\n");
                    copyBuffer.selectAll();
                    copyBuffer.copy();
                    root.copiedNotice = true;
                    copyResetTimer.restart();
                }
            }

            IconButton {
                iconText: "󰑐"
                circular: true
                spinning: root.activeSubTab === "overview" ? SystemService.loading : SystemService.diagLoading
                tooltipText: "Refresh"
                implicitWidth: 30
                implicitHeight: 30
                iconPixelSize: 15
                enabled: root.activeSubTab === "overview" ? !SystemService.loading : !SystemService.diagLoading
                onClicked: {
                    if (root.activeSubTab === "overview") SystemService.reload();
                    else SystemService.reloadDiagnostics();
                }
            }
        }

        SubTabBar {
            width: viewport.innerWidth
            tabs: root.subTabs
            activeTab: root.activeSubTab
            onTabSelected: function(tabId) {
                if (tabId === "datetime") root.navigateRequested("datetime", "");
                else if (tabId === "backups") root.navigateRequested("backups", "");
                else root.activeSubTab = tabId;
            }
        }

        // ---------------- Tab 1: Overview ----------------
        EmptyState {
            visible: root.activeSubTab === "overview" && !SystemService.loading && !SystemService.available
            width: viewport.innerWidth
            height: 220
            icon: "󰋼"
            title: "System info unavailable"
            message: SystemService.error || "Unable to read system information."
        }

        SectionCard {
            visible: root.activeSubTab === "overview" && SystemService.available
            width: viewport.innerWidth
            cardPadding: Deck.space16
            spacing: 0

            Repeater {
                model: root.infoRows
                delegate: Item {
                    id: infoRow
                    required property var modelData
                    required property int index
                    readonly property real innerW: Math.max(0, width)
                    readonly property bool stacked: innerW < 440

                    width: parent.width
                    height: rowContent.implicitHeight + 16

                    Rectangle {
                        visible: infoRow.index > 0
                        anchors.top: parent.top
                        anchors.left: parent.left
                        anchors.right: parent.right
                        height: 1
                        color: Deck.alpha(Deck.muted, 0.14)
                    }

                    Item {
                        id: rowContent
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        implicitHeight: infoRow.stacked
                            ? (lblTxt.implicitHeight + 4 + valTxt.implicitHeight)
                            : Math.max(lblTxt.implicitHeight, valTxt.implicitHeight)
                        height: implicitHeight

                        Text {
                            id: lblTxt
                            x: 0
                            y: 0
                            width: infoRow.stacked ? infoRow.innerW : 170
                            text: String(infoRow.modelData.label || "")
                            font.family: Deck.fontFamily
                            font.pixelSize: Deck.fontSizeSmall
                            font.weight: Font.DemiBold
                            color: Deck.muted
                            wrapMode: Text.WordWrap
                        }

                        Text {
                            id: valTxt
                            x: infoRow.stacked ? 0 : 182
                            y: infoRow.stacked ? (lblTxt.implicitHeight + 4) : 0
                            width: infoRow.stacked ? infoRow.innerW : Math.max(0, infoRow.innerW - 182)
                            text: String(infoRow.modelData.value || "")
                            font.family: Deck.fontFamily
                            font.pixelSize: Deck.fontSizeSmall
                            color: Deck.fg
                            wrapMode: Text.WrapAnywhere
                        }
                    }
                }
            }
        }

        // ---------------- Tab 2: Diagnostics & Logs ----------------
        Column {
            visible: root.activeSubTab === "diagnostics"
            width: viewport.innerWidth
            spacing: Deck.space12

            // Hyprland Config Health Card
            SectionCard {
                width: parent.width
                cardPadding: viewport.cardPadding
                spacing: Deck.space8
                title: "Hyprland Config Errors (" + (SystemService.hyprlandErrors || []).length + ")"
                subtitle: (SystemService.hyprlandErrors || []).length === 0
                    ? "No active Hyprland configuration errors."
                    : "Errors reported by hyprctl configerrors."

                Repeater {
                    model: SystemService.hyprlandErrors || []
                    delegate: Rectangle {
                        required property string modelData
                        width: parent.width
                        height: errLineTxt.implicitHeight + 12
                        radius: Deck.radiusSmall
                        color: Deck.alpha(Deck.critical, 0.12)
                        border.width: 1
                        border.color: Deck.alpha(Deck.critical, 0.4)

                        Text {
                            id: errLineTxt
                            anchors.fill: parent
                            anchors.margins: 6
                            text: modelData
                            font.family: Deck.monoFontFamily
                            font.pixelSize: Deck.fontSizeSmall
                            color: Deck.critical
                            wrapMode: Text.WrapAnywhere
                        }
                    }
                }
            }

            // Failed Systemd Units Card
            SectionCard {
                width: parent.width
                cardPadding: viewport.cardPadding
                spacing: Deck.space8
                title: "Failed Systemd Units (" + (SystemService.failedUnits || []).length + ")"
                subtitle: (SystemService.failedUnits || []).length === 0
                    ? "All user and system services are healthy."
                    : "Units currently in a failed state."

                Repeater {
                    model: SystemService.failedUnits || []
                    delegate: DeviceCard {
                        id: failCard
                        required property var modelData
                        width: parent.width
                        cardPadding: Deck.space12
                        nested: true
                        inlineBadges: true
                        groupActions: false
                        title: String(failCard.modelData.unit || "")
                        subtitle: String(failCard.modelData.description || "")
                        badges: [
                            {
                                text: String(failCard.modelData.scope || "user"),
                                textColor: Deck.muted,
                                bgColor: Deck.elevated
                            },
                            {
                                text: String(failCard.modelData.state || "failed"),
                                textColor: Deck.critical,
                                bgColor: Deck.alpha(Deck.critical, 0.16),
                                borderColor: Deck.alpha(Deck.critical, 0.45)
                            }
                        ]
                        actions: [
                            ActionButton {
                                visible: failCard.modelData.scope === "user"
                                text: "Restart"
                                compact: true
                                enabled: !StartupService.busy
                                onClicked: {
                                    StartupService.runServiceAction(failCard.modelData.unit, "restart");
                                    SystemService.reloadDiagnostics();
                                }
                            }
                        ]
                    }
                }
            }

            // Recent Session Logs Card
            SectionCard {
                width: parent.width
                cardPadding: viewport.cardPadding
                spacing: Deck.space8
                title: "Recent Session Logs (" + root.filteredLogs.length + ")"
                subtitle: "Latest entries from journalctl --user."

                headerAction: Row {
                    spacing: 4

                    Repeater {
                        model: [
                            { id: "all",        label: "All" },
                            { id: "quickshell", label: "Quickshell" },
                            { id: "hyprland",   label: "Hyprland" },
                            { id: "errors",     label: "Errors" }
                        ]
                        delegate: ActionButton {
                            required property var modelData
                            text: modelData.label
                            compact: true
                            variant: root.logFilter === modelData.id ? "accent" : "neutral"
                            onClicked: root.logFilter = modelData.id
                        }
                    }
                }

                Rectangle {
                    width: parent.width
                    height: 260
                    radius: Deck.radiusSmall
                    color: Deck.bg
                    border.width: 1
                    border.color: Deck.alpha(Deck.muted, 0.22)
                    clip: true

                    Text {
                        visible: root.filteredLogs.length === 0
                        anchors.centerIn: parent
                        text: SystemService.diagLoading ? "Loading logs..." : "No log entries match this filter."
                        font.family: Deck.smallFontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        color: Deck.muted
                    }

                    ListView {
                        visible: root.filteredLogs.length > 0
                        anchors.fill: parent
                        anchors.margins: 8
                        clip: true
                        model: root.filteredLogs
                        spacing: 3
                        boundsBehavior: Flickable.StopAtBounds
                        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                        delegate: Text {
                            required property string modelData
                            width: ListView.view ? ListView.view.width - 10 : parent.width
                            text: modelData
                            font.family: Deck.monoFontFamily
                            font.pixelSize: Math.max(10, Deck.fontSizeSmall - 1)
                            color: {
                                const low = modelData.toLowerCase();
                                if (low.indexOf("err") !== -1 || low.indexOf("crit") !== -1 || low.indexOf("fail") !== -1) return Deck.critical;
                                if (low.indexOf("warn") !== -1) return Deck.warning;
                                return Deck.fg;
                            }
                            wrapMode: Text.WrapAnywhere
                        }
                    }
                }
            }
        }
    }
}
