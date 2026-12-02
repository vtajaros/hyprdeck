import QtQuick
import "../theme"
import "../shared_components"
import "../components"
import "../services"

Item {
    id: root

    DisplayControlLogic {
        id: dispLogic
    }

    function _normMode(m) {
        var s = String(m || "").trim();
        if (s.toLowerCase().slice(-2) === "hz") {
            return s.slice(0, -2).trim();
        }
        return s;
    }

    function _hasDraftField(outName, fieldName) {
        var d = DisplayService.draftOutputs ? DisplayService.draftOutputs[outName] : null;
        return !!(d && d.hasOwnProperty(fieldName));
    }

    PageViewport {
        id: viewport
        anchors.fill: parent
        widthProfile: "form"

        header: PageHeader {
            icon: "󰍹"
            title: "Display"
            subtitle: "Monitors, resolution, scale, rotation, VRR, and backlight brightness."

            IconButton {
                iconText: "󰑐"
                circular: true
                spinning: DisplayService.loading || DisplayService.busy
                tooltipText: (DisplayService.loading || DisplayService.busy) ? "Refreshing..." : "Refresh"
                implicitWidth: 30
                implicitHeight: 30
                iconPixelSize: 15
                enabled: !DisplayService.busy && !DisplayService.countdownActive
                onClicked: DisplayService.reload()
            }

            ActionButton {
                text: "Discard"
                compact: true
                visible: DisplayService.hasDraftChanges
                enabled: !DisplayService.busy && !DisplayService.countdownActive
                onClicked: DisplayService.discardDrafts()
            }

            ActionButton {
                text: DisplayService.busy ? "Applying..." : "Apply"
                variant: "accent"
                compact: true
                enabled: DisplayService.hasDraftChanges
                    && !DisplayService.busy
                    && !DisplayService.countdownActive
                    && DisplayService.includeInstalled
                onClicked: DisplayService.applyChanges(null)
            }
        }

        // Inline include-missing warning
        Rectangle {
            visible: !DisplayService.loading && !DisplayService.includeInstalled
            width: viewport.innerWidth
            height: incWarnTxt.implicitHeight + 16
            radius: Deck.radiusSmall
            color: Deck.alpha(Deck.warning, 0.14)
            border.width: 1
            border.color: Deck.alpha(Deck.warning, 0.5)

            Text {
                id: incWarnTxt
                anchors.fill: parent
                anchors.margins: 8
                text: "Include block not installed in hyprland.lua. Applying display rules requires running: python3 -m backend.cli overrides install-include --apply --scan-sha256 <sha>"
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.warning
                wrapMode: Text.WordWrap
            }
        }

        // Inline backend error banner
        Rectangle {
            visible: DisplayService.error.length > 0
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
                text: DisplayService.error
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.critical
                wrapMode: Text.WordWrap
            }
        }

        // Backlight Brightness Card
        ControlRow {
            id: briRow
            visible: !!(DisplayService.brightness && DisplayService.brightness.available)
            width: viewport.innerWidth
            cardPadding: Deck.space12
            descriptionInTooltip: true
            groupControls: false
            badgeAsDot: true
            controlsNaturalWidthOverride: 224
            title: "Display Brightness"
            description: "Device: " + (DisplayService.brightness.device || "backlight") + " (5% minimum floor)"

            Row {
                id: briControls
                spacing: 4

                Rectangle {
                    id: briTrack
                    width: briRow.stacked
                        ? Math.min(220, Math.max(80, briRow.contentInnerWidth - 124))
                        : Math.min(220, Math.max(100, briRow.inlineControlsBudget - 124))
                    height: 6
                    radius: 3
                    anchors.verticalCenter: parent.verticalCenter
                    color: Deck.elevated

                    readonly property int pct: dispLogic.clampBrightness(DisplayService.brightness ? DisplayService.brightness.percent : 100)
                    readonly property real ratio: Math.max(0, Math.min(1, (pct - 5) / 95.0))

                    Rectangle {
                        width: parent.width * parent.ratio
                        height: parent.height
                        radius: 3
                        color: Deck.accent
                    }

                    Rectangle {
                        width: 14
                        height: 14
                        radius: 7
                        anchors.verticalCenter: parent.verticalCenter
                        x: Math.max(0, Math.min(parent.width - width, parent.width * parent.ratio - width / 2))
                        color: Deck.fg
                        border.width: 1
                        border.color: Deck.accent
                    }

                    MouseArea {
                        anchors.fill: parent
                        anchors.margins: -6
                        cursorShape: Qt.PointingHandCursor
                        function applyBriX(mx) {
                            var r = Math.max(0, Math.min(1, mx / briTrack.width));
                            var val = dispLogic.clampBrightness(5 + r * 95);
                            DisplayService.setBrightness(val);
                        }
                        onPressed: function(mouse) { applyBriX(mouse.x); }
                        onPositionChanged: function(mouse) {
                            if (pressed) applyBriX(mouse.x);
                        }
                    }
                }

                ActionButton {
                    text: "-"
                    compact: true
                    implicitWidth: 28
                    onClicked: DisplayService.setBrightness(dispLogic.clampBrightness(briTrack.pct - 5))
                }

                Rectangle {
                    width: 52
                    height: 28
                    radius: Deck.radiusSmall
                    color: Deck.bg
                    border.width: 1
                    border.color: Deck.alpha(Deck.muted, 0.3)

                    Text {
                        anchors.centerIn: parent
                        text: briTrack.pct + "%"
                        font.family: Deck.fontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        color: Deck.fg
                    }
                }

                ActionButton {
                    text: "+"
                    compact: true
                    implicitWidth: 28
                    onClicked: DisplayService.setBrightness(dispLogic.clampBrightness(briTrack.pct + 5))
                }
            }
        }

        // Empty state
        EmptyState {
            visible: !DisplayService.loading && DisplayService.outputs.length === 0
            width: viewport.innerWidth
            height: 220
            title: "No monitors detected"
            message: DisplayService.error.length > 0 ? DisplayService.error : "hyprctl monitors all returned no outputs."
        }

        // Monitor Output Cards
        Repeater {
            model: DisplayService.outputs

            delegate: SectionCard {
                id: outputCard
                required property var modelData
                readonly property var outData: modelData
                readonly property string outName: outData ? String(outData.name || "") : ""
                readonly property bool effDisabled: !!DisplayService.effectiveField(outData, "disabled")
                readonly property string effMode: String(DisplayService.effectiveField(outData, "mode") || DisplayService.effectiveField(outData, "current_mode") || "")
                readonly property real effScale: Number(DisplayService.effectiveField(outData, "scale") || 1.0)
                readonly property int effTransform: Number(DisplayService.effectiveField(outData, "transform") || 0)
                readonly property int effVrr: Number(DisplayService.effectiveField(outData, "vrr") || 0)
                readonly property string effPosition: String(DisplayService.effectiveField(outData, "position") || "0x0")
                readonly property string effMirror: String(DisplayService.effectiveField(outData, "mirror_of") || "none")
                readonly property bool canToggleDisable: dispLogic.canDisableOutput(DisplayService.outputs, DisplayService.draftOutputs, outName)
                readonly property string scaleWarn: dispLogic.scaleWarningText(outData ? outData.width : 0, outData ? outData.height : 0, effScale)

                width: viewport.innerWidth
                cardPadding: Deck.space12
                spacing: Deck.space12
                highlighted: DisplayService.draftOutputs.hasOwnProperty(outName)
                title: outputCard.outName + " · " + (outputCard.outData && outputCard.outData.hdr_capable
                    ? "HDR supported"
                    : ("SDR (" + (outputCard.outData ? outputCard.outData.color_management_preset : "srgb") + ")"))
                subtitle: outputCard.outData && outputCard.outData.description ? String(outputCard.outData.description) : "Connected display"

                headerAction: Row {
                    id: outHeaderRight
                    spacing: 8
                    height: 28

                    Text {
                        visible: !outputCard.canToggleDisable && !outputCard.effDisabled
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Last active monitor"
                        font.family: Deck.fontFamily
                        font.pixelSize: 10
                        color: Deck.muted
                    }

                    ToggleSwitch {
                        label: ""
                        checked: !outputCard.effDisabled
                        enabled: outputCard.effDisabled || outputCard.canToggleDisable
                        onToggled: DisplayService.setOutputDraft(outputCard.outName, "disabled", !outputCard.effDisabled)
                    }
                }

                // Controls body when output is enabled
                Column {
                    visible: !outputCard.effDisabled
                    width: parent.width
                    spacing: 2

                    // 1. Resolution & Refresh Rate
                    ControlRow {
                        id: modeRow
                        readonly property var modesList: (outputCard.outData && outputCard.outData.available_modes) ? outputCard.outData.available_modes : []
                        readonly property bool singleMode: modesList.length <= 1
                        readonly property bool isModified: root._hasDraftField(outputCard.outName, "mode")

                        width: parent.width
                        showCardChrome: false
                        showDivider: false
                        cardPadding: 6
                        descriptionInTooltip: true
                        groupControls: false
                        badgeAsDot: true
                        badgeText: isModified ? "unsaved" : ""
                        badgeColor: Deck.warning
                        highlighted: isModified
                        title: "Resolution & Refresh Rate"
                        description: "Active display mode and refresh rate."
                        controlsNaturalWidthOverride: singleMode ? Math.min(singleModeTxt.implicitWidth + 16, 210) : 210

                        Rectangle {
                            visible: modeRow.singleMode
                            width: Math.min(Math.max(48, singleModeTxt.implicitWidth + 16), modeRow.contentInnerWidth)
                            height: 28
                            radius: Deck.radiusSmall
                            color: Deck.alpha(Deck.accent, 0.16)
                            border.width: 1
                            border.color: Deck.alpha(Deck.accent, 0.45)

                            Text {
                                id: singleModeTxt
                                objectName: "elideOk"
                                anchors.fill: parent
                                anchors.leftMargin: 8
                                anchors.rightMargin: 8
                                verticalAlignment: Text.AlignVCenter
                                horizontalAlignment: Text.AlignHCenter
                                text: outputCard.effMode || "Auto"
                                font.family: Deck.fontFamily
                                font.pixelSize: Deck.fontSizeSmall
                                color: Deck.accent
                                elide: Text.ElideRight
                            }
                        }

                        DropdownSelect {
                            visible: !modeRow.singleMode
                            model: dispLogic.modeOptions(modeRow.modesList)
                            currentValue: root._normMode(outputCard.effMode)
                            dropdownWidth: Math.min(210, modeRow.stacked ? modeRow.contentInnerWidth : 210)
                            onActivated: function(val, lbl) {
                                DisplayService.setOutputDraft(outputCard.outName, "mode", val);
                            }
                        }
                    }

                    // 2. Scale (Discord-style stepped clean-scale tick slider)
                    Column {
                        id: scaleSection
                        readonly property bool isModified: root._hasDraftField(outputCard.outName, "scale")
                        readonly property var effDims: dispLogic.parseModeDimensions(
                            outputCard.effMode,
                            outputCard.outData ? outputCard.outData.width : 0,
                            outputCard.outData ? outputCard.outData.height : 0
                        )
                        readonly property var stops: dispLogic.supportedScaleStops(
                            effDims.width,
                            effDims.height,
                            outputCard.outData ? outputCard.outData.scale_options : [],
                            outputCard.effScale
                        )
                        readonly property int activeIdx: dispLogic.scaleStopIndex(stops, outputCard.effScale)
                        readonly property real activeRatio: stops.length > 1 ? (activeIdx / (stops.length - 1)) : 0

                        width: parent.width
                        spacing: 4

                        Rectangle {
                            width: parent.width
                            height: 1
                            color: Deck.alpha(Deck.muted, 0.16)
                        }

                        Rectangle {
                            width: parent.width
                            implicitHeight: scaleInnerCol.implicitHeight + 12
                            height: implicitHeight
                            radius: Deck.radiusSmall
                            color: scaleSection.isModified ? Deck.alpha(Deck.accent, 0.08) : "transparent"
                            border.width: scaleSection.isModified ? 1 : 0
                            border.color: scaleSection.isModified ? Deck.alpha(Deck.accent, 0.35) : "transparent"

                            Column {
                                id: scaleInnerCol
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.margins: 6
                                spacing: 4

                                Item {
                                    readonly property bool allowSpread: true
                                    width: parent.width
                                    height: Math.max(28, scaleTitleRow.implicitHeight)

                                    Row {
                                        id: scaleTitleRow
                                        x: 0
                                        anchors.verticalCenter: parent.verticalCenter
                                        spacing: 6

                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: "Scale"
                                            font.family: Deck.fontFamily
                                            font.pixelSize: Deck.fontSize
                                            font.weight: Font.DemiBold
                                            color: Deck.fg
                                        }

                                        IconButton {
                                            iconText: "󰋼"
                                            tooltipText: outputCard.scaleWarn.length > 0
                                                ? ("Crisp scaling factors supported for this resolution (" + outputCard.scaleWarn + ").")
                                                : "Crisp scaling factors supported for this resolution."
                                            variant: "subtle"
                                            interactive: false
                                            iconPixelSize: 14
                                        }

                                        Rectangle {
                                            visible: scaleSection.isModified
                                            width: 8
                                            height: 8
                                            radius: 4
                                            anchors.verticalCenter: parent.verticalCenter
                                            color: Deck.warning
                                        }
                                    }

                                    Text {
                                        id: logicalResText
                                        anchors.right: parent.right
                                        anchors.verticalCenter: parent.verticalCenter
                                        visible: scaleSection.effDims.width > 0 && scaleSection.effDims.height > 0
                                            && parent.width >= (scaleTitleRow.implicitWidth + implicitWidth + 16)
                                        text: Math.round(scaleSection.effDims.width / Math.max(0.1, outputCard.effScale))
                                            + "×" + Math.round(scaleSection.effDims.height / Math.max(0.1, outputCard.effScale))
                                        font.family: Deck.fontFamily
                                        font.pixelSize: Deck.fontSizeSmall
                                        color: Deck.muted
                                    }
                                }

                                Item {
                                    id: scaleSliderBox
                                    readonly property bool allowSpread: true
                                    width: parent.width
                                    height: 50

                                    readonly property real padX: Math.min(20, Math.round(width * 0.06))
                                    readonly property real trackW: Math.max(80, width - padX * 2)
                                    readonly property real trackY: 34

                                    // Base track
                                    Rectangle {
                                        x: scaleSliderBox.padX
                                        y: scaleSliderBox.trackY
                                        width: scaleSliderBox.trackW
                                        height: 4
                                        radius: 2
                                        color: Deck.elevated
                                    }

                                    // Active track fill
                                    Rectangle {
                                        x: scaleSliderBox.padX
                                        y: scaleSliderBox.trackY
                                        width: Math.round(scaleSliderBox.trackW * scaleSection.activeRatio)
                                        height: 4
                                        radius: 2
                                        color: outputCard.scaleWarn.length > 0 ? Deck.warning : Deck.accent
                                    }

                                    // Discrete Discord-style ticks + labels
                                    Repeater {
                                        model: scaleSection.stops

                                        Item {
                                            id: stopItem
                                            required property var modelData
                                            required property int index

                                            readonly property int count: scaleSection.stops.length
                                            readonly property real ratio: count > 1 ? (index / (count - 1)) : 0
                                            readonly property real cx: scaleSliderBox.padX + scaleSliderBox.trackW * ratio
                                            readonly property bool isActive: index === scaleSection.activeIdx

                                            width: Math.max(12, stopLabel.implicitWidth)
                                            height: scaleSliderBox.height
                                            x: Math.max(0, Math.min(scaleSliderBox.width - width, Math.round(cx - width / 2)))
                                            y: 0

                                            Text {
                                                id: stopLabel
                                                anchors.top: parent.top
                                                anchors.topMargin: 4
                                                anchors.horizontalCenter: parent.horizontalCenter
                                                text: dispLogic.formatScale(stopItem.modelData)
                                                font.family: Deck.fontFamily
                                                font.pixelSize: Deck.fontSizeSmall
                                                font.weight: stopItem.isActive ? Font.Bold : Font.Normal
                                                color: stopItem.isActive
                                                    ? (outputCard.scaleWarn.length > 0 ? Deck.warning : Deck.fg)
                                                    : Deck.muted
                                            }

                                            Rectangle {
                                                width: 2
                                                height: 12
                                                radius: 1
                                                x: Math.round(stopItem.cx - stopItem.x - 1)
                                                y: scaleSliderBox.trackY - 4
                                                color: stopItem.index <= scaleSection.activeIdx
                                                    ? (outputCard.scaleWarn.length > 0 ? Deck.warning : Deck.accent)
                                                    : Deck.alpha(Deck.muted, 0.45)
                                            }
                                        }
                                    }

                                    // Snapped thumb knob
                                    Rectangle {
                                        id: scaleThumb
                                        z: 2
                                        width: 16
                                        height: 16
                                        radius: 8
                                        x: Math.round(scaleSliderBox.padX + scaleSliderBox.trackW * scaleSection.activeRatio - width / 2)
                                        y: Math.round(scaleSliderBox.trackY + 2 - height / 2)
                                        color: Deck.fg
                                        border.width: 2
                                        border.color: outputCard.scaleWarn.length > 0 ? Deck.warning : Deck.accent

                                        Behavior on x {
                                            NumberAnimation { duration: 90; easing.type: Easing.OutCubic }
                                        }
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        function applyScaleAt(mx) {
                                            var r = (mx - scaleSliderBox.padX) / scaleSliderBox.trackW;
                                            var idx = dispLogic.nearestScaleStopIndex(scaleSection.stops, r);
                                            if (idx >= 0 && idx < scaleSection.stops.length) {
                                                DisplayService.setOutputDraft(
                                                    outputCard.outName,
                                                    "scale",
                                                    scaleSection.stops[idx]
                                                );
                                            }
                                        }
                                        onPressed: function(mouse) { applyScaleAt(mouse.x); }
                                        onPositionChanged: function(mouse) {
                                            if (pressed) applyScaleAt(mouse.x);
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // 3. Rotation Dropdown
                    ControlRow {
                        id: rotRow
                        readonly property bool isModified: root._hasDraftField(outputCard.outName, "transform")

                        width: parent.width
                        showCardChrome: false
                        showDivider: true
                        cardPadding: 6
                        descriptionInTooltip: true
                        groupControls: false
                        badgeAsDot: true
                        badgeText: isModified ? "unsaved" : ""
                        badgeColor: Deck.warning
                        highlighted: isModified
                        title: "Rotation"
                        description: "Screen orientation and flip."
                        controlsNaturalWidthOverride: 170

                        DropdownSelect {
                            model: dispLogic.transformOptions()
                            currentValue: String(outputCard.effTransform)
                            dropdownWidth: Math.min(170, rotRow.stacked ? rotRow.contentInnerWidth : 170)
                            onActivated: function(val, lbl) {
                                DisplayService.setOutputDraft(outputCard.outName, "transform", parseInt(val, 10));
                            }
                        }
                    }

                    // 4. Variable Refresh Rate (VRR)
                    ControlRow {
                        id: vrrRow
                        readonly property bool vrrCapable: !!(outputCard.outData && outputCard.outData.vrr_capable)
                        readonly property bool isModified: root._hasDraftField(outputCard.outName, "vrr")

                        visible: vrrCapable
                        width: parent.width
                        showCardChrome: false
                        showDivider: true
                        cardPadding: 6
                        descriptionInTooltip: true
                        groupControls: false
                        badgeAsDot: true
                        badgeText: isModified ? "unsaved" : ""
                        badgeColor: Deck.warning
                        highlighted: isModified
                        title: "Variable Refresh Rate (VRR)"
                        description: "Adaptive sync mode for this panel."
                        controlsNaturalWidthOverride: vrrSegRow.implicitWidth

                        Row {
                            id: vrrSegRow
                            spacing: 4

                            Repeater {
                                model: [
                                    { val: 0, label: "Off" },
                                    { val: 1, label: "On" },
                                    { val: 2, label: "Fullscreen" }
                                ]
                                delegate: Rectangle {
                                    required property var modelData
                                    readonly property bool selected: outputCard.effVrr === modelData.val
                                    width: Math.max(28, vrrTxt.implicitWidth + 16)
                                    height: 28
                                    radius: Deck.radiusSmall
                                    color: selected ? Deck.alpha(Deck.accent, 0.22) : Deck.elevated
                                    border.width: 1
                                    border.color: selected ? Deck.accent : Deck.alpha(Deck.muted, 0.25)

                                    Text {
                                        id: vrrTxt
                                        anchors.centerIn: parent
                                        text: modelData.label
                                        font.family: Deck.fontFamily
                                        font.pixelSize: Deck.fontSizeSmall
                                        color: selected ? Deck.accent : Deck.fg
                                    }
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: DisplayService.setOutputDraft(outputCard.outName, "vrr", modelData.val)
                                    }
                                }
                            }
                        }
                    }

                    // 5. Multi-monitor Position & Mirror (hidden in single-monitor setup)
                    ControlRow {
                        id: posRow
                        readonly property bool isModified: root._hasDraftField(outputCard.outName, "position")

                        visible: DisplayService.outputs.length > 1
                        width: parent.width
                        showCardChrome: false
                        showDivider: true
                        cardPadding: 6
                        descriptionInTooltip: true
                        groupControls: false
                        badgeAsDot: true
                        badgeText: isModified ? "unsaved" : ""
                        badgeColor: Deck.warning
                        highlighted: isModified
                        title: "Position"
                        description: "Monitor origin coordinates in XxY format (e.g. 1920x0)."
                        controlsNaturalWidthOverride: 130

                        Rectangle {
                            width: Math.min(130, posRow.contentInnerWidth)
                            height: 28
                            radius: Deck.radiusSmall
                            color: Deck.bg
                            border.width: 1
                            border.color: posInput.activeFocus ? Deck.accent : Deck.alpha(Deck.muted, 0.3)

                            TextInput {
                                id: posInput
                                anchors.fill: parent
                                anchors.leftMargin: 8
                                anchors.rightMargin: 8
                                verticalAlignment: TextInput.AlignVCenter
                                font.family: Deck.fontFamily
                                font.pixelSize: Deck.fontSizeSmall
                                color: Deck.fg
                                text: outputCard.effPosition
                                onEditingFinished: DisplayService.setOutputDraft(outputCard.outName, "position", text.trim())

                                Connections {
                                    target: outputCard
                                    function onEffPositionChanged() {
                                        if (!posInput.activeFocus && posInput.text !== outputCard.effPosition) {
                                            posInput.text = outputCard.effPosition;
                                        }
                                    }
                                }
                            }
                        }
                    }

                    ControlRow {
                        id: mirrorRow
                        readonly property bool isModified: root._hasDraftField(outputCard.outName, "mirror_of")

                        visible: DisplayService.outputs.length > 1
                        width: parent.width
                        showCardChrome: false
                        showDivider: true
                        cardPadding: 6
                        descriptionInTooltip: true
                        groupControls: false
                        badgeAsDot: true
                        badgeText: isModified ? "unsaved" : ""
                        badgeColor: Deck.warning
                        highlighted: isModified
                        title: "Mirror Display"
                        description: "Duplicate the contents of another connected monitor."
                        controlsNaturalWidthOverride: 170

                        DropdownSelect {
                            model: dispLogic.mirrorOptions(DisplayService.outputs, outputCard.outName)
                            currentValue: outputCard.effMirror.length > 0 ? outputCard.effMirror : "none"
                            dropdownWidth: Math.min(170, mirrorRow.stacked ? mirrorRow.contentInnerWidth : 170)
                            onActivated: function(val, lbl) {
                                DisplayService.setOutputDraft(outputCard.outName, "mirror_of", val);
                            }
                        }
                    }
                }
            }
        }
    }
}
