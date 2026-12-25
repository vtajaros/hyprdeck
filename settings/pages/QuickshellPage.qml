pragma ComponentBehavior: Bound
import QtQuick
import "../theme"
import "../shared_components"
import "../components"
import "../services"

Item {
    id: root

    property string activeSubTab: "bar" // "bar" | "ws_clock" | "media_tray" | "popups"
    property string visTarget: "player" // "player" | "bar" | "engine"
    property bool visPlayerAdvanced: false
    property bool visBarAdvanced: false

    onActiveSubTabChanged: if (activeSubTab === "media_tray") QuickshellService.refreshYtCacheSize()
    onVisibleChanged: if (visible && activeSubTab === "media_tray") QuickshellService.refreshYtCacheSize()

    readonly property var subTabs: [
        { id: "bar",        label: "Bar & Dock" },
        { id: "ws_clock",   label: "Workspaces & Clock" },
        { id: "media_tray", label: "Media & Tray" },
        { id: "popups",     label: "Popups & Drawers" }
    ]

    readonly property var visTargets: [
        { id: "player", label: "Player" },
        { id: "bar",    label: "Top Bar" },
        { id: "engine", label: "Engine" }
    ]

    readonly property var visStyleOptionLabels: ({ led: "LED" })
    readonly property var drawerPositions: ["top-center", "bottom-left", "bottom-center", "bottom-right", "left-center", "right-center"]
    readonly property var toastCorners: ["top-left", "top-center", "top-right", "bottom-left", "bottom-center", "bottom-right"]
    readonly property var visStyles: ["wave", "bars", "mirror", "peaks", "led", "line"]

    function opt(id, label, desc, type, extra) {
        return Object.assign({
            id: id,
            label: label,
            description: desc,
            type: type,
            capable: true,
            format_labels: true
        }, extra || {});
    }

    function isOptionEnabled(optId) {
        var barStyle = String(QuickshellService.getField("barStyle") || "floating");
        var wsOn = !!QuickshellService.getField("showWorkspaces");
        var wsStyle = String(QuickshellService.getField("workspaceStyle") || "numbers");
        var clockOn = !!QuickshellService.getField("showClock");

        if (optId === "barEdgeMargin" || optId === "barSideMargin") return barStyle !== "flush";
        if (optId === "barConcaveCorners") return barStyle === "flush";
        if (optId === "popupFuse") return barStyle !== "islands";
        if (optId === "screenFrameThickness") return !!QuickshellService.getField("screenFrame");
        if (optId === "barShadowRange") return !!QuickshellService.getField("barShadow");

        if (optId === "workspaceStyle" || optId === "workspaceCount" || optId === "workspaceShowEmpty" || optId === "workspaceRadius") {
            return wsOn;
        }
        if (optId === "workspaceWidth") {
            return wsOn && (wsStyle === "numbers" || wsStyle === "roman");
        }
        if (optId === "clockTimeFormat" || optId === "clockDateFormat") return clockOn;

        if (optId === "mediaMarqueeWidth") return !!QuickshellService.getField("showMediaPill");
        if (optId === "trayStyle" || optId === "trayIconSize" || optId === "traySpacing") return !!QuickshellService.getField("showTray");

        if (optId.indexOf("barLeft") === 0 && optId !== "barLeftEnabled") {
            return !!QuickshellService.getField("barLeftEnabled");
        }
        if (optId.indexOf("barRight") === 0 && optId !== "barRightEnabled") {
            return !!QuickshellService.getField("barRightEnabled");
        }
        return true;
    }

    // ---------------- Tab 1: Bar & Dock (8 + 8 symmetric) ----------------
    readonly property var barLayoutOpts: [
        opt("barPosition", "Bar Position", "Dock the Quickshell bar at the top, bottom, left, or right edge of the screen.", "enum", { enum_values: ["top", "bottom", "left", "right"] }),
        opt("barStyle", "Bar Shape", "Floating rounded bar, Edge-Flush (Caelestia), or Segmented Islands (Ryoku).", "enum", { enum_values: ["floating", "flush", "islands"] }),
        opt("barHeight", "Bar Height", "Height of the bar in pixels.", "int", { min: 28, max: 52, step: 1 }),
        opt("barEdgeMargin", "Edge Margin", "Gap between the bar and top/bottom screen edge (ignored in Flush mode).", "int", { min: 0, max: 24, step: 1 }),
        opt("barSideMargin", "Side Margin", "Left and right screen margin for the bar (ignored in Flush mode).", "int", { min: 0, max: 48, step: 2 }),
        opt("barOpacity", "Bar Opacity", "Background opacity of the bar surface.", "float", { min: 0.40, max: 1.00, step: 0.02 }),
        opt("barFontSize", "Font Size", "Primary bar label and clock font size in pixels.", "int", { min: 11, max: 16, step: 1 }),
        opt("showArchLogo", "Arch Logo", "Show the Arch Linux logo at the left edge of the bar.", "bool")
    ]

    readonly property var barFrameOpts: [
        opt("barRadius", "Shell Corners", "Unified corner rounding for the bar, screen frame, and all fused drawers & popups.", "int", { min: 0, max: 24, step: 1 }),
        opt("barBorderWidth", "Border Width", "Border thickness around the bar and fused popups.", "int", { min: 0, max: 4, step: 1 }),
        opt("screenFrame", "Screen Frame", "Wrap all 4 screen edges in a Caelestia-style concave frame that encloses desktop windows.", "bool"),
        opt("screenFrameThickness", "Frame Thickness", "Thickness of the enclosing screen-frame rails in pixels.", "int", { min: 4, max: 18, step: 1 }),
        opt("barConcaveCorners", "Concave Frame", "Add Caelestia-style concave screen-frame corners at the ends of an Edge-Flush bar.", "bool"),
        opt("popupFuse", "Fuse Popups", "Grow popup cards seamlessly out of the bar with Caelestia fillets (disabled automatically in Islands mode).", "bool"),
        opt("barShadow", "Drop Shadow", "Draw Hyprland-style drop shadows behind the bar and popup cards.", "bool"),
        opt("barShadowRange", "Shadow Range", "Blur radius of the bar and popup drop shadow in pixels.", "int", { min: 4, max: 36, step: 2 })
    ]

    // ---------------- Tab 2: Workspaces & Clock ----------------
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
            format_labels: false,
            option_labels: { "none": "None" },
            allow_custom: true,
            custom_placeholder: "Custom Qt format (e.g. MM/dd dddd)"
        }),
        opt("showWeekNumbers", "Week Numbers", "Show ISO week numbers in the Calendar popup.", "bool"),
        opt("calendarPopup12h", "Drawer 12h Clock", "Use 12-hour AM/PM clock format inside the Calendar & Weather drawer header.", "bool")
    ]

    readonly property var weatherLeftOpts: [
        opt("weatherLocation", "Location Label", "Display name shown in the Calendar & Weather drawer header.", "string"),
        opt("weatherTimezone", "Timezone", "IANA timezone identifier for hourly forecast alignment (default: Asia/Manila).", "string"),
        opt("weatherPollMinutes", "Poll Interval (min)", "How often the Rust weather daemon polls Open-Meteo in the background.", "int", { min: 15, max: 30, step: 5 })
    ]

    readonly property var weatherRightOpts: [
        opt("weatherLatitude", "Latitude", "Geographic latitude passed to Open-Meteo (default: 14.4297).", "string"),
        opt("weatherLongitude", "Longitude", "Geographic longitude passed to Open-Meteo (default: 120.9367).", "string")
    ]

    // ---------------- Tab 3: Media & Tray ----------------
    readonly property var mediaLeftOpts: [
        opt("showMediaPill", "Show Media Pill", "Display the active media player pill in the top bar.", "bool"),
        opt("mediaMarqueeWidth", "Marquee Width", "Maximum text width of the scrolling media pill in the bar.", "int", { min: 120, max: 360, step: 10 }),
        opt("mediaArtRadius", "Cover Corners", "Corner rounding for album art / video thumbnails in the music popup (0 = sharp rectangle).", "int", { min: 0, max: 16, step: 1 }),
        opt("mediaControlStyle", "Controls Layout", "Playback control layout in the music drawer: horizontal capsule bar or circular iPod click wheel.", "enum", { enum_values: ["capsule", "wheel"] }),
        opt("mediaShaderEffects", "Hardware Shaders", "Enable realistic recessed glass screen and brushed anodized metallic control shaders in the music drawer.", "bool")
    ]

    readonly property var trayRightOpts: [
        opt("showTray", "Show System Tray", "Display Network, Bluetooth, Volume, Battery, and background app tray icons in the bar.", "bool"),
        opt("trayStyle", "Tray Icon Style", "Apply monochrome accent, soft palette tint, or original/neutral colors to all system tray icons.", "enum", { enum_values: ["monochrome", "tinted", "original"] }),
        opt("trayIconSize", "Tray Icon Size", "Base icon size in pixels for Network, Bluetooth, Volume, Battery, and app tray icons.", "int", { min: 14, max: 24, step: 1 }),
        opt("traySpacing", "Tray Spacing", "Spacing between all system tray icons (Network, Bluetooth, Volume, Battery, and app icons).", "int", { min: 0, max: 10, step: 1 }),
        opt("powerButtonStyle", "Power Button Color", "Match the active wallpaper/tray theme or keep the power button crimson red.", "enum", { enum_values: ["theme", "red"] })
    ]

    // Unified Audio Visualizer options
    readonly property var visPlayerEnableOpt: opt("cardEnabled", "Player Visualizer", "Render the Cava spectrum visualizer inside the music player card.", "bool")
    readonly property var visPlayerBasicLeft: [
        opt("cardStyle", "Style", "Visual waveform or bar rendering mode.", "dropdown", { enum_values: root.visStyles, option_labels: root.visStyleOptionLabels, dropdown_width: 156 }),
        opt("cardBars", "Bars", "Number of spectrum bars in the player card.", "int", { min: 16, max: 96, step: 4 })
    ]
    readonly property var visPlayerBasicRight: [
        opt("cardOpacity", "Opacity", "Fill opacity of the player visualizer.", "float", { min: 0.05, max: 0.60, step: 0.01 }),
        opt("cardSensitivity", "Gain (%)", "Amplitude multiplier for the player visualizer.", "int", { min: 50, max: 200, step: 5 })
    ]
    readonly property var visPlayerAdvLeft: [
        opt("cardAlign", "Alignment", "Vertical anchor inside the media player card.", "enum", { enum_values: ["bottom", "top", "center"] }),
        opt("cardChannel", "Channel", "Audio channel mapping.", "enum", { enum_values: ["stereo", "mono", "left", "right"] })
    ]
    readonly property var visPlayerAdvRight: [
        opt("cardReverse", "Flip Frequency", "Reverse low-to-high frequency direction.", "bool"),
        opt("cardInvert", "Invert Vertical", "Flip the visualizer upside down.", "bool"),
        opt("cardSquareBars", "Square Bars", "Use sharp rectangular corners instead of rounded bars.", "bool")
    ]

    readonly property var visBarEnableOpt: opt("barEnabled", "Top Bar Visualizer", "Render the Cava spectrum visualizer behind the bar.", "bool")
    readonly property var visBarZoneOpt: opt("barZone", "Bar Zone", "Where the bar visualizer renders across the bar.", "enum", { enum_values: ["full", "left", "right", "split"] })
    readonly property var visBarBasicLeft: [
        opt("cavaBarStyle", "Style", "Visual waveform or bar rendering mode.", "dropdown", { enum_values: root.visStyles, option_labels: root.visStyleOptionLabels, dropdown_width: 156 }),
        opt("barBars", "Bars", "Number of spectrum bars across the bar.", "int", { min: 16, max: 160, step: 4 })
    ]
    readonly property var visBarBasicRight: [
        opt("cavaBarOpacity", "Opacity", "Fill opacity of the bar visualizer.", "float", { min: 0.05, max: 0.45, step: 0.01 })
    ]
    readonly property var visBarAdvLeft: [
        opt("barAlign", "Alignment", "Vertical anchor inside the bar.", "enum", { enum_values: ["bottom", "top", "center"] }),
        opt("barChannel", "Channel", "Audio channel mapping.", "enum", { enum_values: ["stereo", "mono", "left", "right"] })
    ]
    readonly property var visBarAdvRight: [
        opt("barReverse", "Flip Frequency", "Reverse low-to-high frequency direction.", "bool"),
        opt("barInvert", "Invert Vertical", "Flip the visualizer upside down.", "bool"),
        opt("barSquareBars", "Square Bars", "Use sharp rectangular corners instead of rounded bars.", "bool")
    ]

    readonly property var visBarLeftBasic: [
        opt("barLeftEnabled", "Enable Left Flank", "Render visualizer on the left side when Bar Zone is Split.", "bool"),
        opt("barLeftStyle", "Style", "Left flank rendering mode.", "dropdown", { enum_values: root.visStyles, option_labels: root.visStyleOptionLabels, dropdown_width: 156 }),
        opt("barLeftBars", "Bars", "Number of bars on the left flank.", "int", { min: 8, max: 96, step: 4 }),
        opt("barLeftOpacity", "Opacity", "Fill opacity of the left flank.", "float", { min: 0.05, max: 0.45, step: 0.01 })
    ]
    readonly property var visBarLeftAdv: [
        opt("barLeftAlign", "Alignment", "Vertical anchor for the left flank.", "enum", { enum_values: ["bottom", "top", "center"] }),
        opt("barLeftChannel", "Channel", "Audio channel for the left flank.", "enum", { enum_values: ["stereo", "mono", "left", "right"] }),
        opt("barLeftReverse", "Flip Frequency", "Reverse frequency direction on the left flank.", "bool"),
        opt("barLeftInvert", "Invert Vertical", "Invert the left flank vertically.", "bool"),
        opt("barLeftSquareBars", "Square Bars", "Use sharp rectangular corners instead of rounded bars.", "bool")
    ]

    readonly property var visBarRightBasic: [
        opt("barRightEnabled", "Enable Right Flank", "Render visualizer on the right side when Bar Zone is Split.", "bool"),
        opt("barRightStyle", "Style", "Right flank rendering mode.", "dropdown", { enum_values: root.visStyles, option_labels: root.visStyleOptionLabels, dropdown_width: 156 }),
        opt("barRightBars", "Bars", "Number of bars on the right flank.", "int", { min: 8, max: 96, step: 4 }),
        opt("barRightOpacity", "Opacity", "Fill opacity of the right flank.", "float", { min: 0.05, max: 0.45, step: 0.01 })
    ]
    readonly property var visBarRightAdv: [
        opt("barRightAlign", "Alignment", "Vertical anchor for the right flank.", "enum", { enum_values: ["bottom", "top", "center"] }),
        opt("barRightChannel", "Channel", "Audio channel for the right flank.", "enum", { enum_values: ["stereo", "mono", "left", "right"] }),
        opt("barRightReverse", "Flip Frequency", "Reverse frequency direction on the right flank.", "bool"),
        opt("barRightInvert", "Invert Vertical", "Invert the right flank vertically.", "bool"),
        opt("barRightSquareBars", "Square Bars", "Use sharp rectangular corners instead of rounded bars.", "bool")
    ]

    readonly property var visAudioLeftOpts: [
        opt("allAudio", "Capture All Audio", "React to all PipeWire audio streams instead of only active MPRIS media.", "bool"),
        opt("smooth", "Smooth Motion", "Apply Cava monstercat / integral smoothing for fluid bars.", "bool")
    ]
    readonly property var visAudioRightOpts: [
        opt("sensitivity", "Master Gain (%)", "Global Cava sensitivity percentage.", "int", { min: 50, max: 200, step: 5 }),
        opt("framerate", "Framerate (FPS)", "Cava capture framerate (higher is smoother, 30 FPS saves CPU).", "int", { min: 15, max: 60, step: 5 })
    ]

    // ---------------- Tab 4: Popups & Drawers ----------------
    readonly property var notifLeftOpts: [
        opt("notifOrigin", "Screen Corner", "Corner or edge where notification toasts appear.", "dropdown", { enum_values: root.toastCorners, dropdown_width: 168 }),
        opt("notifTimeout", "Timeout (s)", "Auto-dismiss delay in seconds for normal notifications.", "int", { min: 2, max: 15, step: 1 }),
        opt("notifFlushEdge", "Hide Edge Border", "Remove the outer border side and corner rounding where flush left/right notifications touch the screen edge.", "bool"),
        opt("notifOffsetX", "Horizontal Offset", "Horizontal margin from the screen edge in pixels.", "int", { min: 0, max: 60, step: 2 }),
        opt("notifOffsetY", "Vertical Offset", "Vertical margin from the screen edge (clears the bar) in pixels.", "int", { min: 0, max: 80, step: 2 })
    ]

    readonly property var notifRightOpts: [
        opt("notifRadius", "Corner Radius", "Corner rounding of notification cards.", "int", { min: 0, max: 20, step: 1 }),
        opt("notifFrameWidth", "Border Width", "Border thickness around notification cards.", "int", { min: 0, max: 4, step: 1 }),
        opt("notifTransparency", "Transparency", "Additional transparency percentage on top of Bar Opacity.", "int", { min: 0, max: 40, step: 2 }),
        opt("notifWidth", "Max Width", "Width of notification cards in pixels.", "int", { min: 260, max: 520, step: 10 })
    ]

    readonly property var notifDrawerOpts: [
        opt("notifDrawerPosition", "Drawer Position", "Screen edge where the Super+N notification drawer opens.", "dropdown", { enum_values: root.drawerPositions, dropdown_width: 168 }),
        opt("notifDrawerStyle", "Drawer Style", "Caelestia edge-morph animation or detached floating rounded card.", "enum", { enum_values: ["morph", "floating"] }),
        opt("notifDrawerWidth", "Drawer Width", "Width of the notification drawer in pixels.", "int", { min: 340, max: 560, step: 10 }),
        opt("notifDrawerHeight", "Drawer Height", "Maximum height of the notification drawer in pixels.", "int", { min: 360, max: 680, step: 10 }),
        opt("notifMaxHistory", "History Limit", "Maximum number of persisted recent notifications retained.", "int", { min: 15, max: 100, step: 5 })
    ]

    readonly property var clipDrawerOpts: [
        opt("clipboardPosition", "Drawer Position", "Screen edge where the Super+C clipboard drawer opens.", "dropdown", { enum_values: root.drawerPositions, dropdown_width: 168 }),
        opt("clipboardStyle", "Drawer Style", "Caelestia edge-morph animation or detached floating rounded card.", "enum", { enum_values: ["morph", "floating"] }),
        opt("clipboardWidth", "Drawer Width", "Width of the clipboard drawer in pixels.", "int", { min: 340, max: 560, step: 10 }),
        opt("clipboardHeight", "Drawer Height", "Maximum height of the clipboard drawer in pixels.", "int", { min: 360, max: 680, step: 10 }),
        opt("clipboardMaxItems", "History Limit", "Maximum number of copied text, image, and screenshot entries retained.", "int", { min: 15, max: 100, step: 5 })
    ]

    readonly property real colWidth: viewport.twoColumns
        ? Math.floor((viewport.innerWidth - Deck.space12) / 2)
        : viewport.innerWidth

    // Reusable option list rows (used both inside OptSection and 2-col card interiors)
    component OptRows: Column {
        id: optRowsCol
        property var optionsList: []
        property bool firstDivider: false
        spacing: 0

        Repeater {
            model: optRowsCol.optionsList

            SettingRow {
                required property var modelData
                required property int index
                width: optRowsCol.width
                showCardChrome: false
                showDivider: index > 0 || optRowsCol.firstDivider
                cardPadding: Deck.space8
                option: modelData
                currentValue: QuickshellService.getField(modelData.id)
                modified: QuickshellService.isFieldModified(modelData.id)
                enabled: root.isOptionEnabled(modelData.id)
                onValueEdited: function(optId, nextVal) { QuickshellService.setField(optId, nextVal); }
                onResetRequested: function(optId) { QuickshellService.resetField(optId); }
            }
        }
    }

    // Reusable Option Group Card component
    component OptSection: SectionCard {
        id: optSec
        property var optionsList: []
        width: root.colWidth

        OptRows {
            width: parent.width
            optionsList: optSec.optionsList
        }
    }

    // Reusable 2-column interior split inside full-width cards (Weather, Audio Visualizer)
    component TwoColInterior: Flow {
        id: splitFlow
        property var leftOptions: []
        property var rightOptions: []
        property string leftHeading: ""
        property string rightHeading: ""
        readonly property bool splitActive: viewport.twoColumns
        readonly property real halfWidth: splitActive
            ? Math.floor((width - Deck.space16) / 2)
            : width

        width: parent.width
        spacing: splitActive ? Deck.space16 : 0
        readonly property bool allowSpread: true

        Column {
            width: splitFlow.halfWidth
            spacing: Deck.space4

            Text {
                visible: splitFlow.leftHeading.length > 0
                width: parent.width
                leftPadding: Deck.space8
                text: splitFlow.leftHeading
                font.family: Deck.smallFontFamily
                font.pixelSize: Deck.fontSizeSmall
                font.weight: Font.DemiBold
                color: Deck.accent
            }

            OptRows {
                width: parent.width
                optionsList: splitFlow.leftOptions
            }
        }

        Column {
            width: splitFlow.halfWidth
            spacing: Deck.space4

            Text {
                visible: splitFlow.rightHeading.length > 0
                width: parent.width
                leftPadding: Deck.space8
                topPadding: splitFlow.splitActive ? 0 : Deck.space8
                text: splitFlow.rightHeading
                font.family: Deck.smallFontFamily
                font.pixelSize: Deck.fontSizeSmall
                font.weight: Font.DemiBold
                color: Deck.accent
            }

            OptRows {
                width: parent.width
                firstDivider: !splitFlow.splitActive && splitFlow.rightHeading.length === 0
                optionsList: splitFlow.rightOptions
            }
        }
    }

    PageViewport {
        id: viewport
        anchors.fill: parent
        widthProfile: "grid"
        allowTwoColumns: true

        header: PageHeader {
            icon: "󱔓"
            title: "Quickshell"
            subtitle: "Bar docking, modules, visualizers, popups, and drawers."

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

        // Slim Presets & Profiles Toolbar
        ProfilePresetsBar {
            width: viewport.innerWidth
            showShellPresets: true
        }

        // Sub-Tab Selector Bar (4 tabs)
        SubTabBar {
            width: viewport.innerWidth
            tabs: root.subTabs
            activeTab: root.activeSubTab
            onTabSelected: function(tabId) { root.activeSubTab = tabId; }
        }

        // ---------------- Tab 1: Bar & Dock ----------------
        Flow {
            visible: root.activeSubTab === "bar"
            width: viewport.innerWidth
            spacing: Deck.space12

            OptSection {
                id: barLayoutCard
                height: viewport.twoColumns ? Math.max(implicitHeight, barFrameCard.implicitHeight) : implicitHeight
                title: "Layout & Docking"
                subtitle: "Screen edge position, bar shape, sizing, and opacity."
                optionsList: root.barLayoutOpts
            }

            OptSection {
                id: barFrameCard
                height: viewport.twoColumns ? Math.max(implicitHeight, barLayoutCard.implicitHeight) : implicitHeight
                title: "Frame & Effects"
                subtitle: "Corner rounding, screen rails, fused popups, and shadows."
                optionsList: root.barFrameOpts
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
                subtitle: "Indicator style, persistent count, and capsule sizing."
                optionsList: root.wsLeftOpts
            }

            SectionCard {
                id: clockCard
                width: root.colWidth
                height: viewport.twoColumns ? Math.max(implicitHeight, wsCard.implicitHeight) : implicitHeight
                title: "Calendar & Clock"
                subtitle: "Top bar clock format, calendar weeks, and live preview."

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
                        const idx = norm.indexOf("|");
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

                OptRows {
                    width: parent.width
                    optionsList: root.clockRightOpts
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

            // Full-width Weather card with clean 2-column interior
            SectionCard {
                width: viewport.innerWidth
                title: "Weather"
                subtitle: "Open-Meteo location, coordinates, and background forecast polling."

                TwoColInterior {
                    leftOptions: root.weatherLeftOpts
                    rightOptions: root.weatherRightOpts
                }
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
                height: viewport.twoColumns ? Math.max(implicitHeight, systemTrayCard.implicitHeight) : implicitHeight
                title: "Music Player"
                subtitle: "Bar media pill, cover styling, and playback controls."

                OptRows {
                    width: parent.width
                    optionsList: root.mediaLeftOpts
                }

                Rectangle {
                    width: parent.width
                    height: 1
                    color: Deck.alpha(Deck.muted, 0.14)
                }

                Item {
                    id: cacheRowBox
                    width: parent.width
                    readonly property bool stacked: (cacheLeftRow.implicitWidth + Deck.space12 + clearCacheBtn.implicitWidth) > Math.max(0, width - Deck.space16)
                    implicitHeight: stacked
                        ? (cacheLeftRow.implicitHeight + Deck.space8 + clearCacheBtn.implicitHeight + Deck.space8)
                        : (Math.max(cacheLeftRow.implicitHeight, clearCacheBtn.implicitHeight) + Deck.space8)
                    height: implicitHeight
                    readonly property bool allowSpread: true

                    Row {
                        id: cacheLeftRow
                        x: Deck.space8
                        y: cacheRowBox.stacked
                            ? Deck.space4
                            : Math.max(Deck.space4, Math.round((cacheRowBox.implicitHeight - height) / 2))
                        spacing: Deck.space8

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Preview Cache"
                            font.family: Deck.fontFamily
                            font.pixelSize: Deck.fontSize
                            font.weight: Font.DemiBold
                            color: Deck.fg
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: QuickshellService.ytCacheSizeText
                            font.family: Deck.smallFontFamily
                            font.pixelSize: Deck.fontSizeSmall
                            color: Deck.muted
                        }
                    }

                    ActionButton {
                        id: clearCacheBtn
                        x: cacheRowBox.stacked
                            ? Deck.space8
                            : Math.max(Deck.space8, cacheRowBox.width - width - Deck.space8)
                        y: cacheRowBox.stacked
                            ? (cacheLeftRow.y + cacheLeftRow.implicitHeight + Deck.space8)
                            : Math.max(Deck.space4, Math.round((cacheRowBox.implicitHeight - height) / 2))
                        text: "Clear Cache"
                        compact: true
                        onClicked: QuickshellService.clearYtPreviewCache()
                    }
                }
            }

            OptSection {
                id: systemTrayCard
                height: viewport.twoColumns ? Math.max(implicitHeight, musicPlayerCard.implicitHeight) : implicitHeight
                title: "System Tray"
                subtitle: "Tray icon appearance, sizing, and power button color."
                optionsList: root.trayRightOpts
            }

            // Unified Audio Visualizer card (full-width, zero orphan cards)
            SectionCard {
                id: visualizerCard
                width: viewport.innerWidth
                title: "Audio Visualizer"
                subtitle: "Cava spectrum rendering and PipeWire audio capture."

                headerAction: Rectangle {
                    radius: Deck.radiusSmall
                    color: Deck.bg
                    border.width: 1
                    border.color: Deck.alpha(Deck.muted, 0.22)
                    implicitWidth: visSwitcherRow.implicitWidth + 6
                    implicitHeight: visSwitcherRow.implicitHeight + 6
                    width: implicitWidth
                    height: implicitHeight

                    Row {
                        id: visSwitcherRow
                        x: 3
                        y: 3
                        spacing: 3

                        Repeater {
                            model: root.visTargets

                            Rectangle {
                                id: targetPill
                                required property var modelData
                                readonly property bool selected: root.visTarget === modelData.id
                                readonly property bool activeDot: (modelData.id === "player" && !!QuickshellService.getField("cardEnabled"))
                                    || (modelData.id === "bar" && !!QuickshellService.getField("barEnabled"))

                                implicitWidth: pillRow.implicitWidth + 16
                                width: implicitWidth
                                height: 26
                                radius: Math.max(3, Deck.radiusSmall - 2)
                                color: selected
                                    ? Deck.alpha(Deck.accent, 0.22)
                                    : (pillMa.containsMouse ? Deck.alpha(Deck.muted, 0.14) : "transparent")
                                border.width: (selected || targetPill.activeFocus) ? 1 : 0
                                border.color: selected ? Deck.alpha(Deck.accent, 0.6) : Deck.accent
                                activeFocusOnTab: true

                                Behavior on color { ColorAnimation { duration: 110 } }

                                Keys.onPressed: function(event) {
                                    if (event.key === Qt.Key_Space || event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                                        event.accepted = true;
                                        root.visTarget = targetPill.modelData.id;
                                    }
                                }

                                Row {
                                    id: pillRow
                                    anchors.centerIn: parent
                                    spacing: 5

                                    Rectangle {
                                        visible: targetPill.activeDot
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: 6
                                        height: 6
                                        radius: 3
                                        color: Deck.accent
                                    }

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: targetPill.modelData.label
                                        font.family: Deck.smallFontFamily
                                        font.pixelSize: Deck.fontSizeSmall
                                        font.weight: targetPill.selected ? Font.DemiBold : Font.Normal
                                        color: targetPill.selected ? Deck.accent : Deck.fg
                                    }
                                }

                                MouseArea {
                                    id: pillMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.visTarget = targetPill.modelData.id
                                }
                            }
                        }
                    }
                }

                // Target 1: Player Visualizer
                Column {
                    visible: root.visTarget === "player"
                    width: parent.width
                    spacing: Deck.space8

                    SettingRow {
                        width: parent.width
                        showCardChrome: false
                        showDivider: false
                        cardPadding: Deck.space8
                        option: root.visPlayerEnableOpt
                        currentValue: QuickshellService.getField("cardEnabled")
                        modified: QuickshellService.isFieldModified("cardEnabled")
                        onValueEdited: function(optId, nextVal) { QuickshellService.setField(optId, nextVal); }
                        onResetRequested: function(optId) { QuickshellService.resetField(optId); }
                    }

                    Text {
                        visible: !QuickshellService.getField("cardEnabled")
                        width: parent.width
                        leftPadding: Deck.space8
                        bottomPadding: Deck.space4
                        text: "Disabled. Turn on Player Visualizer to configure style, bars, and opacity."
                        font.family: Deck.smallFontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        color: Deck.muted
                        wrapMode: Text.WordWrap
                    }

                    Column {
                        visible: !!QuickshellService.getField("cardEnabled")
                        width: parent.width
                        spacing: Deck.space8

                        Rectangle {
                            width: parent.width
                            height: 1
                            color: Deck.alpha(Deck.muted, 0.14)
                        }

                        TwoColInterior {
                            leftOptions: root.visPlayerBasicLeft
                            rightOptions: root.visPlayerBasicRight
                        }

                        Item {
                            width: parent.width
                            height: playerAdvBtn.implicitHeight + Deck.space4

                            ActionButton {
                                id: playerAdvBtn
                                anchors.left: parent.left
                                anchors.leftMargin: Deck.space8
                                anchors.verticalCenter: parent.verticalCenter
                                text: root.visPlayerAdvanced ? "Hide Advanced ▴" : "Advanced Settings ▾"
                                compact: true
                                variant: root.visPlayerAdvanced ? "accent" : "neutral"
                                onClicked: root.visPlayerAdvanced = !root.visPlayerAdvanced
                            }
                        }

                        Column {
                            visible: root.visPlayerAdvanced
                            width: parent.width
                            spacing: Deck.space4

                            Rectangle {
                                width: parent.width
                                height: 1
                                color: Deck.alpha(Deck.muted, 0.12)
                            }

                            TwoColInterior {
                                leftOptions: root.visPlayerAdvLeft
                                rightOptions: root.visPlayerAdvRight
                            }
                        }
                    }
                }

                // Target 2: Top Bar Visualizer
                Column {
                    visible: root.visTarget === "bar"
                    width: parent.width
                    spacing: Deck.space8

                    SettingRow {
                        width: parent.width
                        showCardChrome: false
                        showDivider: false
                        cardPadding: Deck.space8
                        option: root.visBarEnableOpt
                        currentValue: QuickshellService.getField("barEnabled")
                        modified: QuickshellService.isFieldModified("barEnabled")
                        onValueEdited: function(optId, nextVal) { QuickshellService.setField(optId, nextVal); }
                        onResetRequested: function(optId) { QuickshellService.resetField(optId); }
                    }

                    Text {
                        visible: !QuickshellService.getField("barEnabled")
                        width: parent.width
                        leftPadding: Deck.space8
                        bottomPadding: Deck.space4
                        text: "Disabled. Turn on Top Bar Visualizer to configure bar zone, style, and bars."
                        font.family: Deck.smallFontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        color: Deck.muted
                        wrapMode: Text.WordWrap
                    }

                    Column {
                        visible: !!QuickshellService.getField("barEnabled")
                        width: parent.width
                        spacing: Deck.space8

                        SettingRow {
                            width: parent.width
                            showCardChrome: false
                            showDivider: true
                            cardPadding: Deck.space8
                            option: root.visBarZoneOpt
                            currentValue: QuickshellService.getField("barZone")
                            modified: QuickshellService.isFieldModified("barZone")
                            onValueEdited: function(optId, nextVal) { QuickshellService.setField(optId, nextVal); }
                            onResetRequested: function(optId) { QuickshellService.resetField(optId); }
                        }

                        Rectangle {
                            width: parent.width
                            height: 1
                            color: Deck.alpha(Deck.muted, 0.14)
                        }

                        // Standard single-zone mode (full / left / right)
                        TwoColInterior {
                            visible: QuickshellService.getField("barZone") !== "split"
                            leftOptions: root.visBarBasicLeft
                            rightOptions: root.visBarBasicRight
                        }

                        // Split mode: Left Flank | Right Flank side-by-side
                        TwoColInterior {
                            visible: QuickshellService.getField("barZone") === "split"
                            leftHeading: "Left Flank"
                            rightHeading: "Right Flank"
                            leftOptions: root.visBarLeftBasic
                            rightOptions: root.visBarRightBasic
                        }

                        Item {
                            width: parent.width
                            height: barAdvBtn.implicitHeight + Deck.space4

                            ActionButton {
                                id: barAdvBtn
                                anchors.left: parent.left
                                anchors.leftMargin: Deck.space8
                                anchors.verticalCenter: parent.verticalCenter
                                text: root.visBarAdvanced ? "Hide Advanced ▴" : "Advanced Settings ▾"
                                compact: true
                                variant: root.visBarAdvanced ? "accent" : "neutral"
                                onClicked: root.visBarAdvanced = !root.visBarAdvanced
                            }
                        }

                        Column {
                            visible: root.visBarAdvanced
                            width: parent.width
                            spacing: Deck.space4

                            Rectangle {
                                width: parent.width
                                height: 1
                                color: Deck.alpha(Deck.muted, 0.12)
                            }

                            TwoColInterior {
                                visible: QuickshellService.getField("barZone") !== "split"
                                leftOptions: root.visBarAdvLeft
                                rightOptions: root.visBarAdvRight
                            }

                            TwoColInterior {
                                visible: QuickshellService.getField("barZone") === "split"
                                leftHeading: "Left Flank"
                                rightHeading: "Right Flank"
                                leftOptions: root.visBarLeftAdv
                                rightOptions: root.visBarRightAdv
                            }
                        }
                    }
                }

                // Target 3: Audio Engine
                TwoColInterior {
                    visible: root.visTarget === "engine"
                    leftOptions: root.visAudioLeftOpts
                    rightOptions: root.visAudioRightOpts
                }
            }
        }

        // ---------------- Tab 4: Popups & Drawers ----------------
        Flow {
            visible: root.activeSubTab === "popups"
            width: viewport.innerWidth
            spacing: Deck.space12

            SectionCard {
                id: notifToastsCard
                width: root.colWidth
                height: viewport.twoColumns ? Math.max(implicitHeight, notifAppearanceCard.implicitHeight) : implicitHeight
                title: "Notification Toasts"
                subtitle: "Toast screen corner, offsets, and dismiss timing."

                headerAction: ActionButton {
                    text: "󰂚 Send Test"
                    variant: "accent"
                    compact: true
                    onClicked: QuickshellService.sendTestNotification()
                }

                OptRows {
                    width: parent.width
                    optionsList: root.notifLeftOpts
                }
            }

            OptSection {
                id: notifAppearanceCard
                height: viewport.twoColumns ? Math.max(implicitHeight, notifToastsCard.implicitHeight) : implicitHeight
                title: "Toast Appearance"
                subtitle: "Corner rounding, border width, transparency, and width."
                optionsList: root.notifRightOpts
            }

            OptSection {
                id: notifDrawerCard
                height: viewport.twoColumns ? Math.max(implicitHeight, clipDrawerCard.implicitHeight) : implicitHeight
                title: "Notification Drawer (Super+N)"
                subtitle: "Edge position, animation style, size, and retained history."
                optionsList: root.notifDrawerOpts
            }

            OptSection {
                id: clipDrawerCard
                height: viewport.twoColumns ? Math.max(implicitHeight, notifDrawerCard.implicitHeight) : implicitHeight
                title: "Clipboard Drawer (Super+C)"
                subtitle: "Edge position, animation style, size, and retained history."
                optionsList: root.clipDrawerOpts
            }
        }
    }
}
