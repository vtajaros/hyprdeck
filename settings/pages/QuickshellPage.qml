import QtQuick
import "../theme"
import "../shared_components"
import "../components"
import "../services"

Item {
    id: root

    property string activeSubTab: "bar" // "bar" | "ws_clock" | "media_tray" | "clipboard" | "notifications"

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
        opt("barRadius", "Bar Corners", "Corner rounding of the bar/islands, or concave screen-frame corner radius in Flush mode.", "int", { min: 0, max: 24, step: 1 }),
        opt("screenFrameThickness", "Frame Thickness", "Thickness of the enclosing screen-frame rails in pixels.", "int", { min: 4, max: 18, step: 1 }),
        opt("barBorderWidth", "Border Width", "Border thickness around the bar and fused popups.", "int", { min: 0, max: 4, step: 1 }),
        opt("barShadowRange", "Shadow Range", "Blur radius of the bar and popup drop shadow in pixels.", "int", { min: 4, max: 36, step: 2 }),
        opt("popupRadius", "Popup Corners", "Outer corner rounding for popup cards and clipboard drawer.", "int", { min: 0, max: 20, step: 1 })
    ]

    readonly property var wsLeftOpts: [
        opt("showWorkspaces", "Show Workspaces", "Display workspace indicators on the left side of the bar.", "bool"),
        opt("workspaceStyle", "Indicator Style", "Render workspaces as numbers, dots, pills, or Roman numerals.", "enum", { enum_values: ["numbers", "dots", "pills", "roman"] }),
        opt("workspaceCount", "Workspace Count", "Number of persistent workspaces shown in the bar.", "int", { min: 3, max: 10, step: 1 }),
        opt("workspaceShowEmpty", "Show Empty", "Keep unoccupied workspaces visible in the bar.", "bool"),
        opt("workspaceRadius", "Capsule Radius", "Corner rounding of workspace capsules and pills.", "int", { min: 0, max: 16, step: 1 })
    ]

    readonly property var clockRightOpts: [
        opt("showClock", "Show Clock", "Display the center clock pill (click opens Calendar).", "bool"),
        opt("clockTimeFormat", "Time Format", "Switch between 24-hour and 12-hour AM/PM clock display.", "enum", { enum_values: ["24h", "12h"] }),
        opt("clockDateFormat", "Date Format", "Date prefix shown before the clock time.", "enum", { enum_values: ["ddd, MMM dd", "MMM dd", "ddd dd", "none"] }),
        opt("showWeekNumbers", "Week Numbers", "Show ISO week numbers in the Calendar popup.", "bool")
    ]

    readonly property var mediaLeftOpts: [
        opt("showMediaPill", "Show Media Pill", "Display the active media player pill in the top bar.", "bool"),
        opt("mediaMarqueeWidth", "Marquee Width", "Maximum text width of the scrolling media pill in the bar.", "int", { min: 120, max: 360, step: 10 }),
        opt("mediaArtRadius", "Cover Corners", "Corner rounding for album art / video thumbnails in the music popup (0 = sharp rectangle).", "int", { min: 0, max: 16, step: 1 }),
        opt("cardEnabled", "Player Visualizer", "Show the Cava spectrum visualizer inside the music player popup.", "bool"),
        opt("barEnabled", "Bar Visualizer", "Show the Cava spectrum visualizer behind the bar.", "bool"),
        opt("barZone", "Bar Vis Zone", "Where the bar visualizer renders across the bar.", "enum", { enum_values: ["full", "left", "right", "split"] })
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

        // Top Live Bar Preview + Presets
        QuickshellPreviewCard {
            width: viewport.innerWidth
        }

        // Sub-Tab Selector Bar
        Rectangle {
            width: viewport.innerWidth
            height: 36
            radius: Deck.radiusMedium
            color: Deck.surface
            border.width: 1
            border.color: Deck.alpha(Deck.muted, 0.18)

            Row {
                anchors.fill: parent
                anchors.margins: 4
                spacing: 4

                Repeater {
                    model: root.subTabs

                    Rectangle {
                        id: tabRect
                        required property var modelData
                        readonly property bool selected: root.activeSubTab === modelData.id

                        width: Math.floor((parent.width - (root.subTabs.length - 1) * 4) / root.subTabs.length)
                        height: parent.height
                        radius: Deck.radiusSmall
                        color: selected
                            ? Deck.alpha(Deck.accent, 0.22)
                            : (tabMa.containsMouse ? Deck.alpha(Deck.muted, 0.14) : "transparent")
                        border.width: selected ? 1 : 0
                        border.color: Deck.alpha(Deck.accent, 0.55)

                        Behavior on color { ColorAnimation { duration: 110 } }

                        Text {
                            anchors.fill: parent
                            anchors.leftMargin: 6
                            anchors.rightMargin: 6
                            verticalAlignment: Text.AlignVCenter
                            horizontalAlignment: Text.AlignHCenter
                            text: tabRect.modelData.label
                            font.family: Deck.fontFamily
                            font.pixelSize: Deck.fontSizeSmall
                            font.weight: tabRect.selected ? Font.DemiBold : Font.Normal
                            color: tabRect.selected ? Deck.accent : Deck.fg
                            elide: Text.ElideRight
                        }

                        MouseArea {
                            id: tabMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.activeSubTab = tabRect.modelData.id
                        }
                    }
                }
            }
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
                title: "Workspaces"
                subtitle: "Indicator style, persistent workspace count, and rounding."
                optionsList: root.wsLeftOpts
            }

            OptSection {
                title: "Calendar & Clock"
                subtitle: "Top bar clock visibility, time/date format, and calendar weeks."
                optionsList: root.clockRightOpts
            }
        }

        // ---------------- Tab 3: Media & Tray ----------------
        Flow {
            visible: root.activeSubTab === "media_tray"
            width: viewport.innerWidth
            spacing: Deck.space12

            OptSection {
                title: "Music Player & Visualizer"
                subtitle: "Media pill width, cover shape, and Cava visualizer toggles."
                optionsList: root.mediaLeftOpts
            }

            OptSection {
                title: "System Tray"
                subtitle: "Tray icon visibility, color treatment, size, and spacing."
                optionsList: root.trayRightOpts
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
