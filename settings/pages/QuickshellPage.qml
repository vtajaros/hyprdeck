import QtQuick
import Quickshell
import "../theme"
import "../shared_components"
import "../components"
import "../services"

Item {
    id: root

    property string activeSubTab: "bar" // "bar" | "ws_clock" | "media_tray" | "clipboard" | "notifications"
    onActiveSubTabChanged: if (activeSubTab === "media_tray") QuickshellService.refreshYtCacheSize()
    onVisibleChanged: if (visible && activeSubTab === "media_tray") QuickshellService.refreshYtCacheSize()

    readonly property var subTabs: [
        { id: "bar",           label: "Bar & Dock" },
        { id: "ws_clock",      label: "Workspaces & Clock" },
        { id: "media_tray",    label: "Media & Tray" },
        { id: "clipboard",     label: "Clipboard" },
        { id: "notifications", label: "Notifications" }
    ]

    function opt(id, label, desc, type, extra) {
        return Object.assign({
            id: id,
            label: label,
            description: desc,
            type: type,
            capable: true
        }, extra || {});
    }

    readonly property var barLeftOpts: [
        opt("barPosition", "Bar Position", "Dock the Quickshell bar at the top, bottom, left, or right edge of the screen.", "placement", { placement_mode: "edges" }),
        opt("barStyle", "Bar Shape", "Floating rounded bar, Edge-Flush (Caelestia), or Segmented Islands (Ryoku).", "enum", { enum_values: ["floating", "flush", "islands"] }),
        opt("showArchLogo", "Arch Logo", "Show the Arch Linux logo at the left edge of the bar.", "bool"),
        opt("barConcaveCorners", "Concave Frame", "Add Caelestia-style concave screen-frame corners at the ends of an Edge-Flush bar.", "bool"),
        opt("screenFrame", "Screen Frame", "Wrap all 4 screen edges in a Caelestia-style concave frame that encloses desktop windows.", "bool"),
        opt("popupFuse", "Fuse Popups", "Grow popup cards seamlessly out of the bar with Caelestia fillets (disabled automatically in Islands mode).", "bool"),
        opt("barShadow", "Drop Shadow", "Draw Hyprland-style drop shadows behind the bar and popup cards.", "bool"),
        opt("barOpacity", "Bar Opacity", "Background opacity of the bar surface.", "float", { min: 0.40, max: 1.00, step: 0.02 }),
        opt("barFontSize", "Font Size", "Primary bar label and clock font size in pixels.", "int", { min: 11, max: 16, step: 1 })
    ]

    readonly property var barRightOpts: [
        opt("barHeight", "Bar Height", "Height of the bar in pixels.", "int", { min: 28, max: 52, step: 1 }),
        opt("barEdgeMargin", "Edge Margin", "Gap between the bar and top/bottom screen edge (ignored in Flush mode).", "int", { min: 0, max: 24, step: 1 }),
        opt("barSideMargin", "Side Margin", "Left and right screen margin for the bar (ignored in Flush mode).", "int", { min: 0, max: 48, step: 2 }),
        opt("barRadius", "Shell Corners", "Unified corner rounding for the bar, screen frame, and all fused drawers & popups.", "int", { min: 0, max: 24, step: 1 }),
        opt("screenFrameThickness", "Frame Thickness", "Thickness of the enclosing screen-frame rails in pixels.", "int", { min: 4, max: 18, step: 1 }),
        opt("barBorderWidth", "Border Width", "Border thickness around the bar and fused popups.", "int", { min: 0, max: 4, step: 1 }),
        opt("barShadowRange", "Shadow Range", "Blur radius of the bar and popup drop shadow in pixels.", "int", { min: 4, max: 36, step: 2 })
    ]

    readonly property var wsLeftOpts: [
        opt("showWorkspaces", "Show Workspaces", "Display workspace indicators on the left side of the bar.", "bool"),
        opt("workspaceStyle", "Indicator Style", "Render workspaces as numbers, dots, pills, or Roman numerals.", "enum", { enum_values: ["numbers", "dots", "pills", "roman"] }),
        opt("workspaceCount", "Workspace Count", "Number of persistent workspaces shown in the bar.", "int", { min: 3, max: 10, step: 1 }),
        opt("workspaceShowEmpty", "Show Empty", "Keep unoccupied workspaces visible in the bar.", "bool"),
        opt("workspaceRadius", "Capsule Radius", "Corner rounding of workspace capsules and pills.", "int", { min: 0, max: 16, step: 1 }),
        opt("workspaceWidth", "Box Width", "Width of number and Roman numeral workspace boxes in pixels.", "int", { min: 16, max: 48, step: 1 })
    ]

    readonly property var clockRightOpts: [
        opt("showClock", "Show Clock", "Display the center clock pill (click opens Calendar).", "bool"),
        opt("clockTimeFormat", "Time Format", "Switch between 24-hour and 12-hour AM/PM clock display.", "enum", { enum_values: ["24h", "12h"] }),
        opt("clockDateFormat", "Date Format", "Date prefix shown before the clock time. Pick a preset or enter a custom Qt format (e.g. MM/dd dddd).", "enum", {
            enum_values: ["ddd, MMM dd", "MMM dd", "ddd dd", "none"],
            allow_custom: true,
            custom_placeholder: "Custom Qt format (e.g. MM/dd dddd)"
        }),
        opt("showWeekNumbers", "Week Numbers", "Show ISO week numbers in the Calendar popup.", "bool"),
        opt("calendarPopup12h", "Drawer 12h Clock", "Use 12-hour AM/PM clock format inside the Calendar & Weather drawer header.", "bool")
    ]

    readonly property var weatherOpts: [
        opt("weatherLocation", "Location Label", "Display name shown in the Calendar & Weather drawer header.", "string"),
        opt("weatherLatitude", "Latitude", "Geographic latitude passed to Open-Meteo (default: 14.4297).", "string"),
        opt("weatherLongitude", "Longitude", "Geographic longitude passed to Open-Meteo (default: 120.9367).", "string"),
        opt("weatherTimezone", "Timezone", "IANA timezone identifier for hourly forecast alignment (default: Asia/Manila).", "string"),
        opt("weatherPollMinutes", "Poll Interval (min)", "How often the Rust weather daemon polls Open-Meteo in the background.", "int", { min: 15, max: 30, step: 5 })
    ]

    readonly property var mediaLeftOpts: [
        opt("showMediaPill", "Show Media Pill", "Display the active media player pill in the top bar.", "bool"),
        opt("mediaMarqueeWidth", "Marquee Width", "Maximum text width of the scrolling media pill in the bar.", "int", { min: 120, max: 360, step: 10 }),
        opt("mediaArtRadius", "Cover Corners", "Corner rounding for album art / video thumbnails in the music popup (0 = sharp rectangle).", "int", { min: 0, max: 16, step: 1 }),
        opt("mediaControlStyle", "Controls Layout", "Playback control layout in the music drawer: horizontal capsule bar or circular iPod click wheel.", "enum", { enum_values: ["capsule", "wheel"] }),
        opt("mediaShaderEffects", "Hardware Shaders", "Enable realistic recessed glass screen and brushed anodized metallic control shaders in the music drawer.", "bool")
    ]

    readonly property var visPlayerOpts: [
        opt("cardEnabled", "Player Visualizer", "Render the Cava spectrum visualizer inside the music player card.", "bool"),
        opt("cardStyle", "Style", "Visual waveform / bar rendering mode.", "enum", { enum_values: ["wave", "bars", "mirror", "peaks", "led", "line"] }),
        opt("cardAlign", "Alignment", "Vertical anchor inside the media player card.", "enum", { enum_values: ["bottom", "top", "center"] }),
        opt("cardChannel", "Channel", "Audio channel mapping.", "enum", { enum_values: ["stereo", "mono", "left", "right"] }),
        opt("cardReverse", "Flip Frequency", "Reverse low-to-high frequency direction.", "bool"),
        opt("cardInvert", "Invert Vertical", "Flip the visualizer upside down.", "bool"),
        opt("cardSquareBars", "Square Bars", "Use sharp rectangular corners instead of rounded bars.", "bool"),
        opt("cardBars", "Bars", "Number of spectrum bars in the player card.", "int", { min: 16, max: 96, step: 4 }),
        opt("cardOpacity", "Opacity", "Fill opacity of the player visualizer.", "float", { min: 0.05, max: 0.60, step: 0.01 }),
        opt("cardSensitivity", "Gain (%)", "Amplitude multiplier for the player visualizer.", "int", { min: 50, max: 200, step: 5 })
    ]

    readonly property var visBarOpts: [
        opt("barEnabled", "Top Bar Visualizer", "Render the Cava spectrum visualizer behind the bar.", "bool"),
        opt("barZone", "Bar Zone", "Where the bar visualizer renders across the bar.", "enum", { enum_values: ["full", "left", "right", "split"] }),
        opt("cavaBarStyle", "Style", "Visual waveform / bar rendering mode.", "enum", { enum_values: ["wave", "bars", "mirror", "peaks", "led", "line"] }),
        opt("barAlign", "Alignment", "Vertical anchor inside the bar.", "enum", { enum_values: ["bottom", "top", "center"] }),
        opt("barChannel", "Channel", "Audio channel mapping.", "enum", { enum_values: ["stereo", "mono", "left", "right"] }),
        opt("barReverse", "Flip Frequency", "Reverse low-to-high frequency direction.", "bool"),
        opt("barInvert", "Invert Vertical", "Flip the visualizer upside down.", "bool"),
        opt("barSquareBars", "Square Bars", "Use sharp rectangular corners instead of rounded bars.", "bool"),
        opt("barBars", "Bars", "Number of spectrum bars across the bar.", "int", { min: 16, max: 160, step: 4 }),
        opt("cavaBarOpacity", "Opacity", "Fill opacity of the bar visualizer.", "float", { min: 0.05, max: 0.45, step: 0.01 })
    ]

    readonly property var visBarLeftOpts: [
        opt("barLeftEnabled", "Enable Left Flank", "Render visualizer on the left side when Bar Zone is Split.", "bool"),
        opt("barLeftStyle", "Style", "Left flank rendering mode.", "enum", { enum_values: ["wave", "bars", "mirror", "peaks", "led", "line"] }),
        opt("barLeftAlign", "Alignment", "Vertical anchor for the left flank.", "enum", { enum_values: ["bottom", "top", "center"] }),
        opt("barLeftChannel", "Channel", "Audio channel for the left flank.", "enum", { enum_values: ["stereo", "mono", "left", "right"] }),
        opt("barLeftReverse", "Flip Frequency", "Reverse frequency direction on the left flank.", "bool"),
        opt("barLeftInvert", "Invert Vertical", "Invert the left flank vertically.", "bool"),
        opt("barLeftSquareBars", "Square Bars", "Use sharp rectangular corners instead of rounded bars.", "bool"),
        opt("barLeftBars", "Bars", "Number of bars on the left flank.", "int", { min: 8, max: 96, step: 4 }),
        opt("barLeftOpacity", "Opacity", "Fill opacity of the left flank.", "float", { min: 0.05, max: 0.45, step: 0.01 })
    ]

    readonly property var visBarRightOpts: [
        opt("barRightEnabled", "Enable Right Flank", "Render visualizer on the right side when Bar Zone is Split.", "bool"),
        opt("barRightStyle", "Style", "Right flank rendering mode.", "enum", { enum_values: ["wave", "bars", "mirror", "peaks", "led", "line"] }),
        opt("barRightAlign", "Alignment", "Vertical anchor for the right flank.", "enum", { enum_values: ["bottom", "top", "center"] }),
        opt("barRightChannel", "Channel", "Audio channel for the right flank.", "enum", { enum_values: ["stereo", "mono", "left", "right"] }),
        opt("barRightReverse", "Flip Frequency", "Reverse frequency direction on the right flank.", "bool"),
        opt("barRightInvert", "Invert Vertical", "Invert the right flank vertically.", "bool"),
        opt("barRightSquareBars", "Square Bars", "Use sharp rectangular corners instead of rounded bars.", "bool"),
        opt("barRightBars", "Bars", "Number of bars on the right flank.", "int", { min: 8, max: 96, step: 4 }),
        opt("barRightOpacity", "Opacity", "Fill opacity of the right flank.", "float", { min: 0.05, max: 0.45, step: 0.01 })
    ]

    readonly property var visAudioOpts: [
        opt("allAudio", "Capture All Audio", "React to all PipeWire audio streams instead of only active MPRIS media.", "bool"),
        opt("sensitivity", "Master Gain (%)", "Global Cava sensitivity percentage.", "int", { min: 50, max: 200, step: 5 }),
        opt("smooth", "Smooth Motion", "Apply Cava monstercat / integral smoothing for fluid bars.", "bool"),
        opt("framerate", "Framerate (FPS)", "Cava capture framerate (higher is smoother, 30 FPS saves CPU).", "int", { min: 15, max: 60, step: 5 })
    ]

    readonly property var trayRightOpts: [
        opt("showTray", "Show System Tray", "Display Network, Bluetooth, Volume, Battery, and background app tray icons in the bar.", "bool"),
        opt("trayStyle", "Tray Icon Style", "Apply monochrome accent, soft palette tint, or original/neutral colors to all system tray icons.", "enum", { enum_values: ["monochrome", "tinted", "original"] }),
        opt("trayIconSize", "Tray Icon Size", "Base icon size in pixels for Network, Bluetooth, Volume, Battery, and app tray icons.", "int", { min: 14, max: 24, step: 1 }),
        opt("traySpacing", "Tray Spacing", "Spacing between all system tray icons (Network, Bluetooth, Volume, Battery, and app icons).", "int", { min: 0, max: 10, step: 1 }),
        opt("powerButtonStyle", "Power Button Color", "Match the active wallpaper/tray theme or keep the power button crimson red.", "enum", { enum_values: ["theme", "red"] })
    ]

    readonly property var clipLeftOpts: [
        opt("clipboardPosition", "Drawer Position", "Screen edge where the Super+C clipboard drawer opens.", "placement", { placement_mode: "clipboard" }),
        opt("clipboardStyle", "Drawer Style", "Caelestia edge-morph animation or detached floating rounded card.", "enum", { enum_values: ["morph", "floating"] })
    ]

    readonly property var clipRightOpts: [
        opt("clipboardWidth", "Drawer Width", "Width of the clipboard drawer in pixels.", "int", { min: 340, max: 560, step: 10 }),
        opt("clipboardHeight", "Drawer Height", "Maximum height of the clipboard drawer in pixels.", "int", { min: 360, max: 680, step: 10 }),
        opt("clipboardMaxItems", "History Limit", "Maximum number of copied text, image, and screenshot entries retained.", "int", { min: 15, max: 100, step: 5 })
    ]

    readonly property var notifLeftOpts: [
        opt("notifOrigin", "Screen Corner", "Corner or edge where notification toasts appear.", "placement", { placement_mode: "corners" }),
        opt("notifOffsetX", "Horizontal Offset", "Horizontal margin from the screen edge in pixels.", "int", { min: 0, max: 60, step: 2 }),
        opt("notifOffsetY", "Vertical Offset", "Vertical margin from the screen edge (clears the bar) in pixels.", "int", { min: 0, max: 80, step: 2 }),
        opt("notifFlushEdge", "Hide Edge Border", "Remove the outer border side and corner rounding where flush left/right notifications touch the screen edge.", "bool"),
        opt("notifTimeout", "Timeout (s)", "Auto-dismiss delay in seconds for normal notifications.", "int", { min: 2, max: 15, step: 1 })
    ]

    readonly property var notifRightOpts: [
        opt("notifRadius", "Corner Radius", "Corner rounding of notification cards.", "int", { min: 0, max: 20, step: 1 }),
        opt("notifFrameWidth", "Border Width", "Border thickness around notification cards.", "int", { min: 0, max: 4, step: 1 }),
        opt("notifTransparency", "Transparency", "Additional transparency percentage on top of Bar Opacity.", "int", { min: 0, max: 40, step: 2 }),
        opt("notifWidth", "Max Width", "Width of notification cards in pixels.", "int", { min: 260, max: 520, step: 10 })
    ]

    readonly property var notifDrawerLeftOpts: [
        opt("notifDrawerPosition", "Drawer Position", "Screen edge where the Super+N notification drawer opens.", "placement", { placement_mode: "clipboard" }),
        opt("notifDrawerStyle", "Drawer Style", "Caelestia edge-morph animation or detached floating rounded card.", "enum", { enum_values: ["morph", "floating"] })
    ]

    readonly property var notifDrawerRightOpts: [
        opt("notifDrawerWidth", "Drawer Width", "Width of the notification drawer in pixels.", "int", { min: 340, max: 560, step: 10 }),
        opt("notifDrawerHeight", "Drawer Height", "Maximum height of the notification drawer in pixels.", "int", { min: 360, max: 680, step: 10 }),
        opt("notifMaxHistory", "History Limit", "Maximum number of persisted recent notifications retained.", "int", { min: 15, max: 100, step: 5 })
    ]

    readonly property real colWidth: viewport.twoColumns
        ? Math.floor((viewport.innerWidth - Deck.space12) / 2)
        : viewport.innerWidth

    PageViewport {
        id: viewport
        anchors.fill: parent
        widthProfile: "grid"
        allowTwoColumns: true

        header: PageHeader {
            icon: "󱔓"
            title: "Quickshell"
            subtitle: "Bar docking, shell look presets, modules, clipboard, and notifications."

            ActionButton {
                visible: QuickshellService.hasActiveProfile
                text: "Delete Profile"
                variant: "danger"
                compact: true
                enabled: !QuickshellService.busy
                onClicked: QuickshellService.requestDeleteActiveProfile()
            }

            ActionButton {
                text: "Reset to Defaults"
                compact: true
                enabled: !QuickshellService.busy
                onClicked: QuickshellService.resetDefaults()
            }
        }

        // Inline backend error banner
        Rectangle {
            visible: QuickshellService.error.length > 0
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
                text: QuickshellService.error
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.critical
                wrapMode: Text.WordWrap
            }
        }

        // Presets & Unified Profiles Toolbar
        ProfilePresetsBar {
            width: viewport.innerWidth
            showShellPresets: true
        }

        // Sub-Tab Selector Bar
        SubTabBar {
            width: viewport.innerWidth
            tabs: root.subTabs
            activeTab: root.activeSubTab
            onTabSelected: function(tabId) { root.activeSubTab = tabId; }
        }

        // Reusable Option Group Card component
        component OptSection: SectionCard {
            property var optionsList: []
            width: root.colWidth

            Repeater {
                model: optionsList

                SettingRow {
                    required property var modelData
                    required property int index
                    width: parent.width
                    showCardChrome: false
                    showDivider: index > 0
                    cardPadding: Deck.space8
                    option: modelData
                    currentValue: QuickshellService.getField(modelData.id)
                    modified: QuickshellService.isFieldModified(modelData.id)
                    onValueEdited: function(optId, nextVal) { QuickshellService.setField(optId, nextVal); }
                    onResetRequested: function(optId) { QuickshellService.resetField(optId); }
                }
            }
        }

        // ---------------- Tab 1: Bar & Dock ----------------
        Flow {
            visible: root.activeSubTab === "bar"
            width: viewport.innerWidth
            spacing: Deck.space12

            OptSection {
                title: "Position & Shape"
                subtitle: "Screen edge docking, bar geometry mode, and opacity."
                optionsList: root.barLeftOpts
            }

            OptSection {
                title: "Dimensions & Corners"
                subtitle: "Height, outer margins, border thickness, and corner rounding."
                optionsList: root.barRightOpts
            }
        }

        // ---------------- Tab 2: Workspaces & Clock ----------------
        Flow {
            visible: root.activeSubTab === "ws_clock"
            width: viewport.innerWidth
            spacing: Deck.space12

            OptSection {
                id: wsCard
                height: viewport.twoColumns ? Math.max(implicitHeight, clockCard.implicitHeight) : implicitHeight
                title: "Workspaces"
                subtitle: "Indicator style, persistent workspace count, and rounding."
                optionsList: root.wsLeftOpts
            }

            SectionCard {
                id: clockCard
                width: root.colWidth
                height: viewport.twoColumns ? Math.max(implicitHeight, wsCard.implicitHeight) : implicitHeight
                title: "Calendar & Clock"
                subtitle: "Top bar clock visibility, time/date format, and calendar weeks."

                property var previewNow: new Date()

                readonly property var previewParts: {
                    var raw = String(QuickshellService.getField("clockDateFormat") || "").trim();
                    var norm = "";
                    if (raw.length > 0 && raw.toLowerCase() !== "none") {
                        norm = raw
                            .replace(/Y{3,4}/g, "yyyy")
                            .replace(/Y{2}/g, "yy")
                            .replace(/D{4}/g, "dddd")
                            .replace(/D{3}/g, "ddd")
                            .replace(/D{2}/g, "dd")
                            .replace(/\|+\s*$/, "")
                            .trim();
                    }
                    var leftFmt = "";
                    var rightFmt = "";
                    if (norm.length > 0) {
                        var idx = norm.indexOf("|");
                        if (idx === -1) {
                            leftFmt = norm;
                        } else {
                            leftFmt = norm.slice(0, idx).trim();
                            rightFmt = norm.slice(idx + 1).trim();
                        }
                    }
                    var timeFmt = (QuickshellService.getField("clockTimeFormat") === "12h") ? "h:mm AP" : "H:mm";
                    return {
                        dayStr: rightFmt.length > 0 ? Qt.formatDateTime(clockCard.previewNow, rightFmt) : "",
                        timeStr: Qt.formatDateTime(clockCard.previewNow, timeFmt),
                        dateStr: leftFmt.length > 0 ? Qt.formatDateTime(clockCard.previewNow, leftFmt) : ""
                    };
                }

                Timer {
                    interval: 30000
                    repeat: true
                    running: root.visible && root.activeSubTab === "ws_clock"
                    onTriggered: clockCard.previewNow = new Date()
                }

                Repeater {
                    model: root.clockRightOpts

                    SettingRow {
                        required property var modelData
                        required property int index
                        width: parent.width
                        showCardChrome: false
                        showDivider: index > 0
                        cardPadding: Deck.space8
                        option: modelData
                        currentValue: QuickshellService.getField(modelData.id)
                        modified: QuickshellService.isFieldModified(modelData.id)
                        onValueEdited: function(optId, nextVal) { QuickshellService.setField(optId, nextVal); }
                        onResetRequested: function(optId) { QuickshellService.resetField(optId); }
                    }
                }

                Rectangle {
                    width: parent.width
                    height: 1
                    color: Deck.alpha(Deck.muted, 0.14)
                }

                Item {
                    width: parent.width
                    height: 30

                    Text {
                        anchors.left: parent.left
                        anchors.leftMargin: Deck.space8
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Bar Preview"
                        font.family: Deck.fontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        color: Deck.muted
                    }

                    Rectangle {
                        anchors.right: parent.right
                        anchors.rightMargin: Deck.space8
                        anchors.verticalCenter: parent.verticalCenter
                        width: (QuickshellService.getField("showClock") ? previewRow.implicitWidth : hiddenPreviewTxt.implicitWidth) + 20
                        height: 26
                        radius: Deck.radiusSmall
                        color: Deck.elevated
                        border.width: 1
                        border.color: QuickshellService.getField("showClock")
                            ? Deck.alpha(Deck.accent, 0.35)
                            : Deck.alpha(Deck.muted, 0.22)

                        Text {
                            id: hiddenPreviewTxt
                            visible: !QuickshellService.getField("showClock")
                            anchors.centerIn: parent
                            text: "Hidden in top bar"
                            font.family: Deck.fontFamily
                            font.pixelSize: Deck.fontSizeSmall
                            color: Deck.muted
                        }

                        Row {
                            id: previewRow
                            visible: QuickshellService.getField("showClock")
                            anchors.centerIn: parent
                            spacing: 7

                            Text {
                                visible: clockCard.previewParts.dayStr.length > 0
                                anchors.verticalCenter: parent.verticalCenter
                                text: clockCard.previewParts.dayStr
                                font.family: Deck.fontFamily
                                font.pixelSize: Deck.fontSizeSmall
                                font.weight: Font.Medium
                                color: Deck.alpha(Deck.accent, 0.78)
                            }

                            Rectangle {
                                visible: clockCard.previewParts.dayStr.length > 0
                                anchors.verticalCenter: parent.verticalCenter
                                width: 1
                                height: 10
                                radius: 0.5
                                color: Deck.alpha(Deck.accent, 0.28)
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: clockCard.previewParts.timeStr
                                font.family: Deck.fontFamily
                                font.pixelSize: Deck.fontSizeSmall
                                font.weight: Font.Bold
                                color: Deck.accent
                            }

                            Rectangle {
                                visible: clockCard.previewParts.dateStr.length > 0
                                anchors.verticalCenter: parent.verticalCenter
                                width: 1
                                height: 10
                                radius: 0.5
                                color: Deck.alpha(Deck.accent, 0.28)
                            }

                            Text {
                                visible: clockCard.previewParts.dateStr.length > 0
                                anchors.verticalCenter: parent.verticalCenter
                                text: clockCard.previewParts.dateStr
                                font.family: Deck.fontFamily
                                font.pixelSize: Deck.fontSizeSmall
                                font.weight: Font.Medium
                                color: Deck.alpha(Deck.accent, 0.78)
                            }
                        }
                    }
                }
            }

            OptSection {
                title: "Weather"
                subtitle: "Open-Meteo coordinates, timezone, location label, and background polling."
                width: viewport.innerWidth
                optionsList: root.weatherOpts
            }
        }

        // ---------------- Tab 3: Media & Tray ----------------
        Flow {
            visible: root.activeSubTab === "media_tray"
            width: viewport.innerWidth
            spacing: Deck.space12

            SectionCard {
                id: musicPlayerCard
                width: root.colWidth
                height: Math.max(implicitHeight, systemTrayCard.implicitHeight)
                title: "Music Player"
                subtitle: "Media pill visibility, marquee width, cover corner radius, and preview cache."

                Repeater {
                    model: root.mediaLeftOpts

                    SettingRow {
                        required property var modelData
                        required property int index
                        width: parent.width
                        showCardChrome: false
                        showDivider: index > 0
                        cardPadding: Deck.space8
                        option: modelData
                        currentValue: QuickshellService.getField(modelData.id)
                        modified: QuickshellService.isFieldModified(modelData.id)
                        onValueEdited: function(optId, nextVal) { QuickshellService.setField(optId, nextVal); }
                        onResetRequested: function(optId) { QuickshellService.resetField(optId); }
                    }
                }

                Item {
                    width: parent.width
                    height: clearCacheRow.implicitHeight

                    Row {
                        id: clearCacheRow
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Deck.space12

                        ActionButton {
                            text: "Clear YT Preview Cache"
                            compact: true
                            onClicked: QuickshellService.clearYtPreviewCache()
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: QuickshellService.ytCacheSizeText
                            font.family: Deck.fontFamily
                            font.pixelSize: Deck.fontSizeSmall
                            color: Deck.muted
                        }
                    }
                }

                Text {
                    width: parent.width
                    text: "Location: " + ((Quickshell.env("XDG_CACHE_HOME") || (Quickshell.env("HOME") + "/.cache")) + "/quickshell/yt-previews")
                    font.family: Deck.fontFamily
                    font.pixelSize: Deck.fontSizeSmall
                    color: Deck.muted
                    elide: Text.ElideMiddle
                }
            }

            OptSection {
                id: systemTrayCard
                height: Math.max(implicitHeight, musicPlayerCard.implicitHeight)
                title: "System Tray"
                subtitle: "Tray icon visibility, color treatment, size, and spacing."
                optionsList: root.trayRightOpts
            }

            OptSection {
                title: "Player Visualizer"
                subtitle: "Cava spectrum style, channel routing, bars, opacity, and gain for the media card."
                optionsList: root.visPlayerOpts
            }

            OptSection {
                title: "Top Bar Visualizer"
                subtitle: "Cava spectrum style, zone, channel routing, bars, and opacity for the top bar."
                optionsList: root.visBarOpts
            }

            OptSection {
                visible: QuickshellService.getField("barZone") === "split"
                title: "Top Bar Split — Left Flank"
                subtitle: "Independent visualizer controls for the left side of the bar."
                optionsList: root.visBarLeftOpts
            }

            OptSection {
                visible: QuickshellService.getField("barZone") === "split"
                title: "Top Bar Split — Right Flank"
                subtitle: "Independent visualizer controls for the right side of the bar."
                optionsList: root.visBarRightOpts
            }

            OptSection {
                title: "Visualizer Audio Engine"
                subtitle: "PipeWire capture source, master sensitivity, smoothing, and framerate."
                optionsList: root.visAudioOpts
            }
        }

        // ---------------- Tab 4: Clipboard ----------------
        Flow {
            visible: root.activeSubTab === "clipboard"
            width: viewport.innerWidth
            spacing: Deck.space12

            OptSection {
                title: "Placement & Style"
                subtitle: "Where the Super+F1 clipboard drawer appears and how it animates."
                optionsList: root.clipLeftOpts
            }

            OptSection {
                title: "Size & History"
                subtitle: "Drawer dimensions and maximum persisted clipboard entries."
                optionsList: root.clipRightOpts
            }
        }

        // ---------------- Tab 5: Notifications (Quickshell) ----------------
        Flow {
            visible: root.activeSubTab === "notifications"
            width: viewport.innerWidth
            spacing: Deck.space12

            SectionCard {
                width: root.colWidth
                title: "Placement & Behavior"
                subtitle: "Notification corner, offsets, edge border, timeout, and live test."

                Repeater {
                    model: root.notifLeftOpts

                    SettingRow {
                        required property var modelData
                        required property int index
                        width: parent.width
                        showCardChrome: false
                        showDivider: index > 0
                        cardPadding: Deck.space8
                        option: modelData
                        currentValue: QuickshellService.getField(modelData.id)
                        modified: QuickshellService.isFieldModified(modelData.id)
                        onValueEdited: function(optId, nextVal) { QuickshellService.setField(optId, nextVal); }
                        onResetRequested: function(optId) { QuickshellService.resetField(optId); }
                    }
                }

                Item {
                    width: parent.width
                    height: 36

                    ActionButton {
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        text: "󰂚 Send Test Notification"
                        variant: "accent"
                        compact: true
                        onClicked: QuickshellService.sendTestNotification()
                    }
                }
            }

            OptSection {
                title: "Appearance"
                subtitle: "Corner radius, border width, transparency, and maximum width."
                optionsList: root.notifRightOpts
            }

            OptSection {
                title: "Notification Drawer (Super+N)"
                subtitle: "Where the notification history drawer appears and how it animates."
                optionsList: root.notifDrawerLeftOpts
            }

            OptSection {
                title: "Drawer Size & History"
                subtitle: "Notification drawer dimensions and maximum retained notifications."
                optionsList: root.notifDrawerRightOpts
            }
        }
    }
}
