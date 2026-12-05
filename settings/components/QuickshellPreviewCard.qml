import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import Quickshell
import Quickshell.Io
import "../theme"
import "../shared_components"
import "../services"

Rectangle {
    id: root

    readonly property bool allowSpread: true
    readonly property var cfg: QuickshellService.draftConfig || QuickshellService.defaultConfig

    readonly property string preset: String(cfg.preset || "default")
    readonly property string barPos: String(cfg.barPosition || "top")
    readonly property bool isVertical: barPos === "left" || barPos === "right"
    readonly property bool isBottom: barPos === "bottom"
    readonly property bool isLeft: barPos === "left"
    readonly property bool isRight: barPos === "right"
    readonly property string barStyle: String(cfg.barStyle || "floating")
    readonly property int barHeight: Number(cfg.barHeight || 38)
    readonly property int edgeMargin: barStyle === "flush" ? 0 : Number(cfg.barEdgeMargin || 0)
    readonly property int sideMargin: barStyle === "flush" ? 0 : Number(cfg.barSideMargin || 0)
    readonly property int barRadius: Number(cfg.barRadius || 0)
    readonly property bool concaveCorners: Boolean(cfg.barConcaveCorners)
    readonly property bool screenFrame: Boolean(cfg.screenFrame)
    readonly property int screenFrameThickness: Number(cfg.screenFrameThickness !== undefined ? cfg.screenFrameThickness : 10)
    readonly property int barBorder: Number(cfg.barBorderWidth !== undefined ? cfg.barBorderWidth : 2)
    readonly property real barOpacity: Number(cfg.barOpacity !== undefined ? cfg.barOpacity : 0.88)

    readonly property bool showWorkspaces: cfg.showWorkspaces !== false
    readonly property string wsStyle: String(cfg.workspaceStyle || "numbers")
    readonly property int wsCount: Number(cfg.workspaceCount || 5)
    readonly property bool showClock: cfg.showClock !== false
    readonly property bool showMedia: cfg.showMediaPill !== false
    readonly property bool showTray: cfg.showTray !== false
    readonly property string clipPos: String(cfg.clipboardPosition || "bottom-center")
    readonly property string clipStyle: String(cfg.clipboardStyle || "morph")
    readonly property string notifOrigin: String(cfg.notifOrigin || "bottom-left")
    readonly property string notifDrawerPos: String(cfg.notifDrawerPosition || "bottom-left")
    readonly property string notifDrawerStyle: String(cfg.notifDrawerStyle || "morph")
    readonly property int notifRadius: Number(cfg.notifRadius !== undefined ? cfg.notifRadius : 8)

    readonly property string summaryText: (barPos + " · " + barStyle + " · " + barHeight + "px · r" + barRadius)
    readonly property bool isCustomProfileActive: root.preset.indexOf("profile:") === 0
    readonly property string activeProfileId: root.isCustomProfileActive ? root.preset : QuickshellService.activeProfileId
    readonly property string activeProfileName: activeProfileId !== "" ? QuickshellService.profileNameForId(activeProfileId) : ""
    readonly property bool hasActiveProfile: activeProfileId !== "" && activeProfileName !== ""

    function hyprOptVal(optId, fallback) {
        var opt = SettingsService.optionById(optId);
        var drafts = SettingsService.drafts;
        if (drafts && drafts.hasOwnProperty(optId)) {
            return drafts[optId];
        }
        if (opt) {
            var eff = SettingsService.effectiveValue(opt);
            if (eff !== undefined && eff !== null) return eff;
        }
        return fallback;
    }

    function _clampReal(v, lo, hi) {
        var n = Number(v);
        if (isNaN(n)) return lo;
        return Math.max(lo, Math.min(hi, n));
    }

    readonly property int hyprGapsIn: Math.max(0, Math.min(18, Math.round(Number(hyprOptVal("general.gaps_in", 8)) * 0.5)))
    readonly property int hyprGapsOut: Math.max(2, Math.min(20, Math.round(Number(hyprOptVal("general.gaps_out", 15)) * 0.45)))
    readonly property int hyprBorder: Math.max(0, Math.min(4, Math.round(Number(hyprOptVal("general.border_size", 2)))))
    readonly property int hyprRounding: Math.max(0, Math.min(18, Math.round(Number(hyprOptVal("decoration.rounding", 10)) * 0.65)))
    readonly property real hyprActiveOpacity: _clampReal(hyprOptVal("decoration.active_opacity", 1.0), 0.1, 1.0)
    readonly property real hyprInactiveOpacity: _clampReal(hyprOptVal("decoration.inactive_opacity", 0.96), 0.1, 1.0)

    readonly property string wallpaperPathFile: (Quickshell.env("HOME") || "/home/delata") + "/.cache/current_wallpaper_path"
    property string _wallTarget: ""
    property bool saveProfileOpen: false
    property string profileNameDraft: ""

    function _toFileUrl(absPath) {
        return "file://" + encodeURI(absPath).replace(/#/g, "%23").replace(/\?/g, "%3F");
    }

    FileView {
        id: wallPathView
        path: root.wallpaperPathFile
        watchChanges: true
        onFileChanged: wallPathView.reload()
        onLoaded: {
            var t = String(wallPathView.text() || "").trim();
            if (t.length > 0 && t !== root._wallTarget) {
                root._wallTarget = t;
                wallImg.source = root._toFileUrl(t);
            }
        }
    }

    onVisibleChanged: if (visible) wallPathView.reload()

    implicitHeight: cardCol.implicitHeight + Deck.space12 * 2
    height: implicitHeight
    radius: Deck.radiusMedium
    color: Deck.surface
    border.width: 1
    border.color: Deck.alpha(Deck.muted, 0.16)

    Column {
        id: cardCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: Deck.space12
        spacing: Deck.space8

        // Header + One-Click Shell Presets
        Item {
            id: headerBox
            readonly property real rightW: presetsRow.implicitWidth
            readonly property bool wrapped: (titleRow.implicitWidth + Deck.space12 + rightW > cardCol.width)

            width: parent.width
            implicitHeight: wrapped
                ? (titleRow.height + Deck.space8 + presetsRow.height)
                : Math.max(titleRow.height, presetsRow.height)
            height: implicitHeight

            Row {
                id: titleRow
                x: 0
                y: headerBox.wrapped ? 0 : Math.max(0, Math.round((headerBox.height - height) / 2))
                height: 28
                spacing: Deck.space8

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Live Bar Preview"
                    font.family: Deck.fontFamily
                    font.pixelSize: Deck.fontSizeSmall
                    font.weight: Font.DemiBold
                    color: Deck.fg
                }

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.min(summaryTxt.implicitWidth + 12, Math.max(80, cardCol.width - 140))
                    height: 20
                    radius: 4
                    color: Deck.elevated
                    border.width: 1
                    border.color: Deck.alpha(Deck.muted, 0.22)

                    Text {
                        id: summaryTxt
                        anchors.fill: parent
                        anchors.leftMargin: 6
                        anchors.rightMargin: 6
                        verticalAlignment: Text.AlignVCenter
                        text: root.summaryText
                        font.family: Deck.fontFamily
                        font.pixelSize: 10
                        color: Deck.muted
                        elide: Text.ElideRight
                    }
                }
            }

            Row {
                id: presetsRow
                x: headerBox.wrapped ? 0 : Math.max(0, headerBox.width - width)
                y: headerBox.wrapped ? (titleRow.height + Deck.space8) : Math.max(0, Math.round((headerBox.height - height) / 2))
                height: 28
                spacing: Deck.space8

                Repeater {
                    model: [
                        { id: "default",   label: "Default" },
                        { id: "caelestia", label: "Caelestia" },
                        { id: "omarchy",   label: "Omarchy" },
                        { id: "ryoku",     label: "Ryoku" }
                    ]

                    ActionButton {
                        required property var modelData
                        text: modelData.label
                        compact: true
                        variant: (root.preset === modelData.id) ? "accent" : "neutral"
                        onClicked: QuickshellService.applyPreset(modelData.id)
                    }
                }

                ActionButton {
                    visible: root.hasActiveProfile
                    text: "Update"
                    compact: true
                    variant: "accent"
                    enabled: !QuickshellService.busy && root.activeProfileName.length > 0
                    onClicked: QuickshellService.saveProfile(root.activeProfileName)
                }

                ActionButton {
                    text: root.saveProfileOpen ? "Close" : "+ Save Profile"
                    compact: true
                    variant: root.saveProfileOpen ? "neutral" : (root.hasActiveProfile ? "neutral" : "accent")
                    onClicked: {
                        root.saveProfileOpen = !root.saveProfileOpen;
                        if (root.saveProfileOpen) {
                            root.profileNameDraft = root.hasActiveProfile ? "" : QuickshellService.profileNameForId(root.preset);
                            profileNameInput.text = root.profileNameDraft;
                            profileNameInput.forceActiveFocus();
                        }
                    }
                }
            }
        }

        // Inline Save Profile Input Bar
        Rectangle {
            visible: root.saveProfileOpen
            width: parent.width
            height: 40
            radius: Deck.radiusSmall
            color: Deck.elevated
            border.width: 1
            border.color: Deck.alpha(Deck.accent, 0.35)

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 8
                anchors.rightMargin: 8
                spacing: Deck.space8

                Text {
                    Layout.alignment: Qt.AlignVCenter
                    text: "Profile Name:"
                    font.family: Deck.fontFamily
                    font.pixelSize: Deck.fontSizeSmall
                    color: Deck.muted
                }

                Rectangle {
                    Layout.alignment: Qt.AlignVCenter
                    Layout.fillWidth: true
                    Layout.minimumWidth: 100
                    height: 28
                    radius: Deck.radiusSmall
                    color: Deck.bg
                    border.width: 1
                    border.color: profileNameInput.activeFocus ? Deck.accent : Deck.alpha(Deck.muted, 0.3)

                    Text {
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        verticalAlignment: Text.AlignVCenter
                        text: "e.g. Minimal Top Rice"
                        font.family: Deck.fontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        color: Deck.alpha(Deck.muted, 0.55)
                        visible: profileNameInput.text.length === 0
                    }

                    TextInput {
                        id: profileNameInput
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        verticalAlignment: TextInput.AlignVCenter
                        font.family: Deck.fontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        color: Deck.fg
                        clip: true
                        onTextChanged: root.profileNameDraft = text
                        Keys.onReturnPressed: {
                            if (QuickshellService.saveProfile(profileNameInput.text)) {
                                root.saveProfileOpen = false;
                            }
                        }
                        Keys.onEnterPressed: {
                            if (QuickshellService.saveProfile(profileNameInput.text)) {
                                root.saveProfileOpen = false;
                            }
                        }
                        Keys.onEscapePressed: root.saveProfileOpen = false
                    }
                }

                ActionButton {
                    Layout.alignment: Qt.AlignVCenter
                    text: "Save"
                    compact: true
                    variant: "accent"
                    enabled: root.profileNameDraft.trim().length > 0 && !QuickshellService.busy
                    onClicked: {
                        if (QuickshellService.saveProfile(profileNameInput.text)) {
                            root.saveProfileOpen = false;
                        }
                    }
                }

                ActionButton {
                    Layout.alignment: Qt.AlignVCenter
                    text: "Cancel"
                    compact: true
                    variant: "neutral"
                    onClicked: root.saveProfileOpen = false
                }
            }
        }

        // Saved Custom Rice Profile Chips
        Flow {
            visible: Array.isArray(QuickshellService.customProfiles) && QuickshellService.customProfiles.length > 0
            width: parent.width
            spacing: 6

            Text {
                height: 26
                verticalAlignment: Text.AlignVCenter
                text: "Saved:"
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.muted
            }

            Repeater {
                model: QuickshellService.customProfiles

                Rectangle {
                    id: profChip
                    required property var modelData
                    readonly property bool isActive: root.activeProfileId === modelData.id

                    width: profRow.implicitWidth + 14
                    height: 26
                    radius: Deck.radiusSmall
                    color: isActive
                        ? Deck.alpha(Deck.accent, 0.22)
                        : (profMa.containsMouse ? Deck.alpha(Deck.muted, 0.16) : Deck.elevated)
                    border.width: 1
                    border.color: isActive ? Deck.accent : Deck.alpha(Deck.muted, 0.28)

                    MouseArea {
                        id: profMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: QuickshellService.applyProfile(profChip.modelData.id)
                    }

                    Row {
                        id: profRow
                        anchors.centerIn: parent
                        spacing: 6

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: String(profChip.modelData.name || "Profile")
                            font.family: Deck.fontFamily
                            font.pixelSize: Deck.fontSizeSmall
                            font.weight: profChip.isActive ? Font.DemiBold : Font.Normal
                            color: profChip.isActive ? Deck.accent : Deck.fg
                        }

                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 16
                            height: 16
                            radius: 4
                            color: delMa.containsMouse ? Deck.alpha(Deck.critical, 0.25) : "transparent"

                            Text {
                                anchors.centerIn: parent
                                text: "×"
                                font.family: Deck.fontFamily
                                font.pixelSize: 12
                                font.weight: Font.Bold
                                color: delMa.containsMouse ? Deck.critical : Deck.muted
                            }

                            MouseArea {
                                id: delMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: function(mouse) {
                                    mouse.accepted = true;
                                    QuickshellService.deleteProfile(profChip.modelData.id);
                                }
                            }
                        }
                    }
                }
            }
        }

        // Miniature Desktop Canvas
        Rectangle {
            id: desktopCanvas
            width: parent.width
            height: 142
            radius: Deck.radiusSmall
            color: Deck.bg
            border.width: 1
            border.color: Deck.alpha(Deck.muted, 0.24)
            clip: true

            Image {
                id: wallImg
                anchors.fill: parent
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                opacity: 0.45
            }

            Rectangle {
                anchors.fill: parent
                gradient: Gradient {
                    GradientStop { position: 0.0; color: Deck.alpha(Deck.bg, 0.45) }
                    GradientStop { position: 1.0; color: Deck.alpha(Deck.bg, 0.65) }
                }
            }

            readonly property real previewBarThick: Math.max(18, Math.round(root.barHeight * 0.60))
            readonly property real previewEdgeM: Math.round(root.edgeMargin * 0.65)
            readonly property real previewSideM: Math.round(root.sideMargin * 0.65)
            readonly property real previewRadius: Math.min(previewBarThick / 2, Math.round(root.barRadius * 0.72))
            readonly property bool isFlush: root.barStyle === "flush"
            readonly property bool isIslands: root.barStyle === "islands"
            readonly property bool frameFusesBar: root.screenFrame && isFlush
            readonly property real previewFrameT: root.screenFrame ? Math.max(4, Math.round(root.screenFrameThickness * 0.6)) : 0
            readonly property real previewFrameEdgeExtra: (root.screenFrame && !frameFusesBar) ? previewFrameT : 0
            readonly property real previewEffectiveEdgeM: previewEdgeM + previewFrameEdgeExtra
            readonly property real previewEffectiveSideM: previewSideM + previewFrameEdgeExtra
            readonly property real flushR: (isFlush && root.concaveCorners && !frameFusesBar) ? Math.max(0, Math.min(14, Math.round(root.barRadius * 0.7))) : 0

            readonly property real pFrameInLeft: (frameFusesBar && root.isLeft) ? previewBarThick : previewFrameT
            readonly property real pFrameInRight: (frameFusesBar && root.isRight) ? previewBarThick : previewFrameT
            readonly property real pFrameInTop: (frameFusesBar && !root.isVertical && !root.isBottom) ? previewBarThick : previewFrameT
            readonly property real pFrameInBottom: (frameFusesBar && root.isBottom) ? previewBarThick : previewFrameT
            readonly property real pFrameInW: Math.max(4, desktopCanvas.width - pFrameInLeft - pFrameInRight)
            readonly property real pFrameInH: Math.max(4, desktopCanvas.height - pFrameInTop - pFrameInBottom)
            readonly property real pFrameInR: Math.max(0, Math.min(14, Math.round(root.barRadius * 0.7), Math.min(pFrameInW, pFrameInH) * 0.25))

            // Subtle mock tiled windows in workspace background (mirrors Hyprland appearance settings)
            Item {
                anchors.fill: parent
                anchors.topMargin: root.isVertical ? (previewFrameT + root.hyprGapsOut) : (root.isBottom ? (previewFrameT + root.hyprGapsOut) : (desktopCanvas.previewBarThick + desktopCanvas.previewEffectiveEdgeM + root.hyprGapsOut))
                anchors.bottomMargin: root.isVertical ? (previewFrameT + root.hyprGapsOut) : (root.isBottom ? (desktopCanvas.previewBarThick + desktopCanvas.previewEffectiveEdgeM + root.hyprGapsOut) : (previewFrameT + root.hyprGapsOut))
                anchors.leftMargin: root.isLeft ? (desktopCanvas.previewBarThick + desktopCanvas.previewEffectiveEdgeM + root.hyprGapsOut) : (previewFrameT + root.hyprGapsOut)
                anchors.rightMargin: root.isRight ? (desktopCanvas.previewBarThick + desktopCanvas.previewEffectiveEdgeM + root.hyprGapsOut) : (previewFrameT + root.hyprGapsOut)

                Row {
                    anchors.fill: parent
                    spacing: root.hyprGapsIn

                    Rectangle {
                        width: (parent.width - root.hyprGapsIn) * 0.56
                        height: parent.height
                        radius: root.hyprRounding
                        color: Deck.alpha(Deck.surface, 0.55)
                        opacity: root.hyprActiveOpacity
                        border.width: root.hyprBorder
                        border.color: Deck.alpha(Deck.accent, 0.45)
                    }

                    Rectangle {
                        width: (parent.width - root.hyprGapsIn) * 0.44
                        height: parent.height
                        radius: root.hyprRounding
                        color: Deck.alpha(Deck.surface, 0.40)
                        opacity: root.hyprInactiveOpacity
                        border.width: root.hyprBorder
                        border.color: Deck.alpha(Deck.muted, 0.25)
                    }
                }
            }

            // Miniature Bar
            Item {
                id: miniBar
                x: root.isVertical
                    ? (root.isRight ? (parent.width - width - desktopCanvas.previewEffectiveEdgeM) : desktopCanvas.previewEffectiveEdgeM)
                    : desktopCanvas.previewEffectiveSideM
                y: root.isVertical
                    ? desktopCanvas.previewEffectiveSideM
                    : (root.isBottom ? (parent.height - height - desktopCanvas.previewEffectiveEdgeM) : desktopCanvas.previewEffectiveEdgeM)
                width: root.isVertical
                    ? desktopCanvas.previewBarThick
                    : Math.max(40, parent.width - desktopCanvas.previewEffectiveSideM * 2)
                height: root.isVertical
                    ? Math.max(40, parent.height - desktopCanvas.previewEffectiveSideM * 2)
                    : desktopCanvas.previewBarThick

                Rectangle {
                    anchors.fill: parent
                    color: desktopCanvas.isIslands ? "transparent" : Deck.alpha(Deck.bg, root.barOpacity)
                    radius: (desktopCanvas.isFlush || desktopCanvas.isIslands) ? 0 : desktopCanvas.previewRadius
                    border.width: (desktopCanvas.isFlush || desktopCanvas.isIslands) ? 0 : Math.min(2, root.barBorder)
                    border.color: Deck.accent
                }

                // Flush inner edge line (explicit x/y, never using undefined anchors)
                Rectangle {
                    visible: desktopCanvas.isFlush && root.barBorder > 0
                    x: root.isVertical ? (root.isLeft ? parent.width - width : 0) : 0
                    y: root.isVertical ? 0 : (root.isBottom ? 0 : parent.height - height)
                    width: root.isVertical ? Math.max(1, Math.min(2, root.barBorder)) : parent.width
                    height: root.isVertical ? parent.height : Math.max(1, Math.min(2, root.barBorder))
                    color: Deck.accent
                }

                // Horizontal Islands
                Rectangle {
                    visible: !root.isVertical && desktopCanvas.isIslands
                    x: 0; y: 0; width: miniLeftH.width + 14; height: parent.height
                    radius: desktopCanvas.previewRadius
                    color: Deck.alpha(Deck.bg, root.barOpacity)
                    border.width: Math.min(2, root.barBorder); border.color: Deck.accent
                }
                Rectangle {
                    visible: !root.isVertical && desktopCanvas.isIslands && root.showClock
                    anchors.centerIn: parent; width: miniCenterH.width + 14; height: parent.height
                    radius: desktopCanvas.previewRadius
                    color: Deck.alpha(Deck.bg, root.barOpacity)
                    border.width: Math.min(2, root.barBorder); border.color: Deck.accent
                }
                Rectangle {
                    visible: !root.isVertical && desktopCanvas.isIslands
                    x: parent.width - width; y: 0; width: miniRightH.width + 14; height: parent.height
                    radius: desktopCanvas.previewRadius
                    color: Deck.alpha(Deck.bg, root.barOpacity)
                    border.width: Math.min(2, root.barBorder); border.color: Deck.accent
                }

                // Vertical Islands
                Rectangle {
                    visible: root.isVertical && desktopCanvas.isIslands
                    x: 0; y: 0; width: parent.width; height: miniTopV.height + 12
                    radius: desktopCanvas.previewRadius
                    color: Deck.alpha(Deck.bg, root.barOpacity)
                    border.width: Math.min(2, root.barBorder); border.color: Deck.accent
                }
                Rectangle {
                    visible: root.isVertical && desktopCanvas.isIslands && root.showClock
                    anchors.centerIn: parent; width: parent.width; height: miniCenterV.height + 10
                    radius: desktopCanvas.previewRadius
                    color: Deck.alpha(Deck.bg, root.barOpacity)
                    border.width: Math.min(2, root.barBorder); border.color: Deck.accent
                }
                Rectangle {
                    visible: root.isVertical && desktopCanvas.isIslands
                    x: 0; y: parent.height - height; width: parent.width; height: miniBotV.height + 12
                    radius: desktopCanvas.previewRadius
                    color: Deck.alpha(Deck.bg, root.barOpacity)
                    border.width: Math.min(2, root.barBorder); border.color: Deck.accent
                }

                // Horizontal content
                Row {
                    id: miniLeftH
                    visible: !root.isVertical
                    anchors.left: parent.left; anchors.leftMargin: 7; anchors.verticalCenter: parent.verticalCenter
                    spacing: 5
                    Text { anchors.verticalCenter: parent.verticalCenter; text: "󰣇"; font.family: Deck.iconFontFamily; font.pixelSize: 12; color: Deck.accent }
                    Row {
                        visible: root.showWorkspaces; anchors.verticalCenter: parent.verticalCenter; spacing: 3
                        Repeater {
                            model: Math.min(6, root.wsCount)
                            Rectangle {
                                required property int index
                                readonly property bool isAct: index === 0
                                width: (root.wsStyle === "dots" || root.wsStyle === "pills") ? (isAct ? 14 : 6) : 12
                                height: (root.wsStyle === "dots" || root.wsStyle === "pills") ? 6 : 12
                                radius: 3
                                color: isAct ? Deck.accent : Deck.alpha(Deck.muted, 0.35)
                            }
                        }
                    }
                }
                Rectangle {
                    id: miniCenterH
                    visible: !root.isVertical && root.showClock
                    anchors.centerIn: parent; width: miniClockHTxt.implicitWidth + 10; height: parent.height - 6; radius: 4
                    color: Deck.alpha(Deck.accent, 0.14)
                    Text {
                        id: miniClockHTxt; anchors.centerIn: parent
                        text: String(root.cfg.clockTimeFormat || "24h") === "12h" ? "3:30 PM" : "15:30"
                        font.family: Deck.fontFamily; font.pixelSize: 9; font.weight: Font.DemiBold; color: Deck.accent
                    }
                }
                Row {
                    id: miniRightH
                    visible: !root.isVertical
                    anchors.right: parent.right; anchors.rightMargin: 7; anchors.verticalCenter: parent.verticalCenter
                    spacing: 5
                    Rectangle {
                        visible: root.showMedia; anchors.verticalCenter: parent.verticalCenter; width: 46; height: parent.height - 8; radius: 4
                        color: Deck.alpha(Deck.accent, 0.14)
                        Text { anchors.centerIn: parent; text: "󰎆 Track"; font.family: Deck.iconFontFamily; font.pixelSize: 8; color: Deck.accent }
                    }
                    Text { visible: root.showTray; anchors.verticalCenter: parent.verticalCenter; text: "󰖩 󰂯 󰕾"; font.family: Deck.iconFontFamily; font.pixelSize: 9; color: Deck.fg }
                    Text { visible: root.showTray; anchors.verticalCenter: parent.verticalCenter; text: "• •"; font.family: Deck.fontFamily; font.pixelSize: 9; color: Deck.accent }
                }

                // Vertical content
                Column {
                    id: miniTopV
                    visible: root.isVertical
                    anchors.top: parent.top; anchors.topMargin: 6; anchors.horizontalCenter: parent.horizontalCenter
                    spacing: 4
                    Text { anchors.horizontalCenter: parent.horizontalCenter; text: "󰣇"; font.family: Deck.iconFontFamily; font.pixelSize: 12; color: Deck.accent }
                    Column {
                        visible: root.showWorkspaces; anchors.horizontalCenter: parent.horizontalCenter; spacing: 3
                        Repeater {
                            model: Math.min(5, root.wsCount)
                            Rectangle {
                                required property int index
                                readonly property bool isAct: index === 0
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: isAct ? 10 : 6; height: 6; radius: 3
                                color: isAct ? Deck.accent : Deck.alpha(Deck.muted, 0.35)
                            }
                        }
                    }
                }
                Rectangle {
                    id: miniCenterV
                    visible: root.isVertical && root.showClock
                    anchors.centerIn: parent; width: parent.width - 6; height: 22; radius: 4
                    color: Deck.alpha(Deck.accent, 0.14)
                    Text {
                        anchors.centerIn: parent; text: "15\n30"; lineHeight: 0.9; horizontalAlignment: Text.AlignHCenter
                        font.family: Deck.fontFamily; font.pixelSize: 8; font.weight: Font.DemiBold; color: Deck.accent
                    }
                }
                Column {
                    id: miniBotV
                    visible: root.isVertical
                    anchors.bottom: parent.bottom; anchors.bottomMargin: 6; anchors.horizontalCenter: parent.horizontalCenter
                    spacing: 3
                    Text { visible: root.showMedia; anchors.horizontalCenter: parent.horizontalCenter; text: "󰎆"; font.family: Deck.iconFontFamily; font.pixelSize: 9; color: Deck.accent }
                    Text { visible: root.showTray; anchors.horizontalCenter: parent.horizontalCenter; text: "󰖩"; font.family: Deck.iconFontFamily; font.pixelSize: 9; color: Deck.fg }
                    Text { visible: root.showTray; anchors.horizontalCenter: parent.horizontalCenter; text: "󰕾"; font.family: Deck.iconFontFamily; font.pixelSize: 9; color: Deck.fg }
                }
            }

            // Miniature Caelestia Enclosing Screen Frame
            Shape {
                visible: root.screenFrame && desktopCanvas.pFrameInR > 0
                preferredRendererType: Shape.CurveRenderer
                anchors.fill: parent

                ShapePath {
                    fillRule: ShapePath.OddEvenFill
                    strokeColor: "transparent"
                    fillColor: Deck.alpha(Deck.bg, root.barOpacity)

                    startX: 0; startY: 0
                    PathLine { x: desktopCanvas.width; y: 0 }
                    PathLine { x: desktopCanvas.width; y: desktopCanvas.height }
                    PathLine { x: 0; y: desktopCanvas.height }
                    PathLine { x: 0; y: 0 }

                    PathMove { x: desktopCanvas.pFrameInLeft + desktopCanvas.pFrameInR; y: desktopCanvas.pFrameInTop }
                    PathLine { x: desktopCanvas.pFrameInLeft + desktopCanvas.pFrameInW - desktopCanvas.pFrameInR; y: desktopCanvas.pFrameInTop }
                    PathArc {
                        x: desktopCanvas.pFrameInLeft + desktopCanvas.pFrameInW
                        y: desktopCanvas.pFrameInTop + desktopCanvas.pFrameInR
                        radiusX: desktopCanvas.pFrameInR; radiusY: desktopCanvas.pFrameInR
                        direction: PathArc.Clockwise
                    }
                    PathLine { x: desktopCanvas.pFrameInLeft + desktopCanvas.pFrameInW; y: desktopCanvas.pFrameInTop + desktopCanvas.pFrameInH - desktopCanvas.pFrameInR }
                    PathArc {
                        x: desktopCanvas.pFrameInLeft + desktopCanvas.pFrameInW - desktopCanvas.pFrameInR
                        y: desktopCanvas.pFrameInTop + desktopCanvas.pFrameInH
                        radiusX: desktopCanvas.pFrameInR; radiusY: desktopCanvas.pFrameInR
                        direction: PathArc.Clockwise
                    }
                    PathLine { x: desktopCanvas.pFrameInLeft + desktopCanvas.pFrameInR; y: desktopCanvas.pFrameInTop + desktopCanvas.pFrameInH }
                    PathArc {
                        x: desktopCanvas.pFrameInLeft
                        y: desktopCanvas.pFrameInTop + desktopCanvas.pFrameInH - desktopCanvas.pFrameInR
                        radiusX: desktopCanvas.pFrameInR; radiusY: desktopCanvas.pFrameInR
                        direction: PathArc.Clockwise
                    }
                    PathLine { x: desktopCanvas.pFrameInLeft; y: desktopCanvas.pFrameInTop + desktopCanvas.pFrameInR }
                    PathArc {
                        x: desktopCanvas.pFrameInLeft + desktopCanvas.pFrameInR
                        y: desktopCanvas.pFrameInTop
                        radiusX: desktopCanvas.pFrameInR; radiusY: desktopCanvas.pFrameInR
                        direction: PathArc.Clockwise
                    }
                }

                ShapePath {
                    fillColor: "transparent"
                    strokeColor: root.barBorder > 0 ? Deck.alpha(Deck.accent, 0.45) : "transparent"
                    strokeWidth: Math.max(1, Math.min(2, root.barBorder))

                    startX: desktopCanvas.pFrameInLeft + desktopCanvas.pFrameInR; startY: desktopCanvas.pFrameInTop
                    PathLine { x: desktopCanvas.pFrameInLeft + desktopCanvas.pFrameInW - desktopCanvas.pFrameInR; y: desktopCanvas.pFrameInTop }
                    PathArc {
                        x: desktopCanvas.pFrameInLeft + desktopCanvas.pFrameInW
                        y: desktopCanvas.pFrameInTop + desktopCanvas.pFrameInR
                        radiusX: desktopCanvas.pFrameInR; radiusY: desktopCanvas.pFrameInR
                        direction: PathArc.Clockwise
                    }
                    PathLine { x: desktopCanvas.pFrameInLeft + desktopCanvas.pFrameInW; y: desktopCanvas.pFrameInTop + desktopCanvas.pFrameInH - desktopCanvas.pFrameInR }
                    PathArc {
                        x: desktopCanvas.pFrameInLeft + desktopCanvas.pFrameInW - desktopCanvas.pFrameInR
                        y: desktopCanvas.pFrameInTop + desktopCanvas.pFrameInH
                        radiusX: desktopCanvas.pFrameInR; radiusY: desktopCanvas.pFrameInR
                        direction: PathArc.Clockwise
                    }
                    PathLine { x: desktopCanvas.pFrameInLeft + desktopCanvas.pFrameInR; y: desktopCanvas.pFrameInTop + desktopCanvas.pFrameInH }
                    PathArc {
                        x: desktopCanvas.pFrameInLeft
                        y: desktopCanvas.pFrameInTop + desktopCanvas.pFrameInH - desktopCanvas.pFrameInR
                        radiusX: desktopCanvas.pFrameInR; radiusY: desktopCanvas.pFrameInR
                        direction: PathArc.Clockwise
                    }
                    PathLine { x: desktopCanvas.pFrameInLeft; y: desktopCanvas.pFrameInTop + desktopCanvas.pFrameInR }
                    PathArc {
                        x: desktopCanvas.pFrameInLeft + desktopCanvas.pFrameInR
                        y: desktopCanvas.pFrameInTop
                        radiusX: desktopCanvas.pFrameInR; radiusY: desktopCanvas.pFrameInR
                        direction: PathArc.Clockwise
                    }
                }
            }

            // Miniature concave corners for Flush mode (when Screen Frame is off)
            Repeater {
                model: [
                    { cornerType: "tl", show: !root.isVertical && !root.isBottom, px: 0, py: miniBar.height },
                    { cornerType: "tr", show: !root.isVertical && !root.isBottom, px: desktopCanvas.width - desktopCanvas.flushR, py: miniBar.height },
                    { cornerType: "bl", show: root.isBottom, px: 0, py: desktopCanvas.height - miniBar.height - desktopCanvas.flushR },
                    { cornerType: "br", show: root.isBottom, px: desktopCanvas.width - desktopCanvas.flushR, py: desktopCanvas.height - miniBar.height - desktopCanvas.flushR },
                    { cornerType: "tl", show: root.isLeft, px: miniBar.width, py: 0 },
                    { cornerType: "bl", show: root.isLeft, px: miniBar.width, py: desktopCanvas.height - desktopCanvas.flushR },
                    { cornerType: "tr", show: root.isRight, px: desktopCanvas.width - miniBar.width - desktopCanvas.flushR, py: 0 },
                    { cornerType: "br", show: root.isRight, px: desktopCanvas.width - miniBar.width - desktopCanvas.flushR, py: desktopCanvas.height - desktopCanvas.flushR }
                ]

                Item {
                    id: mfc
                    required property var modelData
                    x: modelData.px
                    y: modelData.py
                    width: desktopCanvas.flushR
                    height: desktopCanvas.flushR
                    visible: desktopCanvas.isFlush && desktopCanvas.flushR > 0 && modelData.show

                    Shape {
                        preferredRendererType: Shape.CurveRenderer
                        anchors.fill: parent
                        ShapePath {
                            strokeColor: "transparent"
                            fillColor: Deck.alpha(Deck.bg, root.barOpacity)
                            startX: (mfc.modelData.cornerType === "tl" || mfc.modelData.cornerType === "bl") ? 0 : mfc.width
                            startY: (mfc.modelData.cornerType === "tl" || mfc.modelData.cornerType === "tr") ? 0 : mfc.height
                            PathLine {
                                x: (mfc.modelData.cornerType === "tl" || mfc.modelData.cornerType === "bl") ? mfc.width : 0
                                y: (mfc.modelData.cornerType === "tl" || mfc.modelData.cornerType === "tr") ? 0 : mfc.height
                            }
                            PathArc {
                                x: (mfc.modelData.cornerType === "tl" || mfc.modelData.cornerType === "bl") ? 0 : mfc.width
                                y: (mfc.modelData.cornerType === "tl" || mfc.modelData.cornerType === "tr") ? mfc.height : 0
                                radiusX: mfc.width; radiusY: mfc.height
                                direction: (mfc.modelData.cornerType === "tl" || mfc.modelData.cornerType === "br") ? PathArc.Counterclockwise : PathArc.Clockwise
                            }
                        }
                    }
                }
            }

            // Miniature Notification Toast, Notification Drawer & Clipboard indicators
            Rectangle {
                width: 36; height: 14
                radius: Math.min(7, Math.round(root.notifRadius * 0.45))
                color: Deck.alpha(Deck.elevated, 0.92)
                border.width: 1; border.color: Deck.alpha(Deck.accent, 0.55)
                x: {
                    var padL = (root.isLeft ? (miniBar.width + desktopCanvas.previewEffectiveEdgeM) : desktopCanvas.previewFrameT) + 6;
                    var padR = (root.isRight ? (miniBar.width + desktopCanvas.previewEffectiveEdgeM) : desktopCanvas.previewFrameT) + 6;
                    if (root.notifOrigin.indexOf("left") !== -1) return padL;
                    if (root.notifOrigin.indexOf("center") !== -1) return Math.round((parent.width - width) / 2);
                    return parent.width - width - padR;
                }
                y: {
                    var padT = (!root.isVertical && !root.isBottom ? (miniBar.height + desktopCanvas.previewEffectiveEdgeM) : desktopCanvas.previewFrameT) + 6;
                    var padB = (root.isBottom ? (miniBar.height + desktopCanvas.previewEffectiveEdgeM) : desktopCanvas.previewFrameT) + 6;
                    if (root.notifOrigin.indexOf("top") !== -1) return padT;
                    return parent.height - height - padB;
                }
                Text { anchors.centerIn: parent; text: "󰂚"; font.family: Deck.iconFontFamily; font.pixelSize: 8; color: Deck.accent }
            }

            Rectangle {
                width: 46; height: 14; radius: 4
                color: Deck.alpha(Deck.accent, 0.22)
                border.width: 1; border.color: Deck.accent
                x: {
                    var padL = (root.isLeft ? (miniBar.width + desktopCanvas.previewEffectiveEdgeM) : desktopCanvas.previewFrameT) + 6;
                    var padR = (root.isRight ? (miniBar.width + desktopCanvas.previewEffectiveEdgeM) : desktopCanvas.previewFrameT) + 6;
                    if (root.clipPos === "left-center") return padL - 4;
                    if (root.clipPos === "right-center") return parent.width - width - padR + 4;
                    if (root.clipPos === "bottom-left") return padL;
                    if (root.clipPos === "bottom-right") return parent.width - width - padR;
                    return Math.round((parent.width - width) / 2);
                }
                y: {
                    var padT = (!root.isVertical && !root.isBottom ? (miniBar.height + desktopCanvas.previewEffectiveEdgeM) : desktopCanvas.previewFrameT) + 2;
                    var padB = (root.isBottom ? (miniBar.height + desktopCanvas.previewEffectiveEdgeM) : desktopCanvas.previewFrameT) + 2;
                    if (root.clipPos === "left-center" || root.clipPos === "right-center") {
                        return Math.round((parent.height - height) / 2);
                    }
                    if (root.clipPos === "top-center") return padT;
                    return parent.height - height - padB;
                }
                Text { anchors.centerIn: parent; text: "󰅍 " + root.clipStyle; font.family: Deck.iconFontFamily; font.pixelSize: 8; color: Deck.accent }
            }

            Rectangle {
                width: 44; height: 14; radius: 4
                color: Deck.alpha(Deck.accent, 0.14)
                border.width: 1; border.color: Deck.alpha(Deck.accent, 0.75)
                x: {
                    var padL = (root.isLeft ? (miniBar.width + desktopCanvas.previewEffectiveEdgeM) : desktopCanvas.previewFrameT) + 6;
                    var padR = (root.isRight ? (miniBar.width + desktopCanvas.previewEffectiveEdgeM) : desktopCanvas.previewFrameT) + 6;
                    if (root.notifDrawerPos === "left-center") return padL - 4;
                    if (root.notifDrawerPos === "right-center") return parent.width - width - padR + 4;
                    if (root.notifDrawerPos === "bottom-left") return padL;
                    if (root.notifDrawerPos === "bottom-right") return parent.width - width - padR;
                    return Math.round((parent.width - width) / 2);
                }
                y: {
                    var padT = (!root.isVertical && !root.isBottom ? (miniBar.height + desktopCanvas.previewEffectiveEdgeM) : desktopCanvas.previewFrameT) + 2;
                    var padB = (root.isBottom ? (miniBar.height + desktopCanvas.previewEffectiveEdgeM) : desktopCanvas.previewFrameT) + 2;
                    if (root.notifDrawerPos === "left-center" || root.notifDrawerPos === "right-center") {
                        return Math.round((parent.height - height) / 2);
                    }
                    if (root.notifDrawerPos === "top-center") return padT;
                    return parent.height - height - padB;
                }
                Text { anchors.centerIn: parent; text: "󰂛 " + root.notifDrawerStyle; font.family: Deck.iconFontFamily; font.pixelSize: 8; color: Deck.accent }
            }
        }
    }
}
