import QtQuick
import "../theme"
import "../shared_components"
import "../components"
import "../services"

Item {
    id: root

    AudioControlLogic {
        id: audioLogic
    }

    property bool showDetails: false
    property bool showInactiveOutputs: false
    property bool showInactiveInputs: false
    readonly property var outputParts: audioLogic.partitionDevices(AudioService.outputs)
    readonly property var inputParts: audioLogic.partitionDevices(AudioService.inputs)

    function volumeIcon(pct, isMuted, isInput) {
        if (isInput) return isMuted ? "󰍭" : "󰍬";
        if (isMuted || pct <= 0) return "󰝟";
        if (pct < 34) return "󰕿";
        if (pct < 67) return "󰖀";
        return "󰕾";
    }

    function appIconFor(appName) {
        var s = String(appName || "").toLowerCase();
        if (s.indexOf("firefox") !== -1 || s.indexOf("zen") !== -1) return "󰈹";
        if (s.indexOf("chrome") !== -1 || s.indexOf("chromium") !== -1 || s.indexOf("brave") !== -1) return "󰊯";
        if (s.indexOf("spotify") !== -1) return "󰓇";
        if (s.indexOf("discord") !== -1 || s.indexOf("vesktop") !== -1) return "󰙯";
        if (s.indexOf("vlc") !== -1) return "󰕼";
        if (s.indexOf("mpv") !== -1) return "󰐹";
        if (s.indexOf("steam") !== -1) return "󰓓";
        return "󰎆";
    }

    component MixerSliderRow: Item {
        id: sliderRoot
        property int value: 0
        property int displayMax: 150
        property real level: 0.0
        property bool showMeter: true
        property bool muted: false
        property bool isInput: false
        property bool interactive: true
        signal liveChanged(int pct)
        signal committed(int pct)
        signal muteToggled()

        property bool dragging: false
        property int dragPct: 0
        property int pendingPct: -1
        readonly property int effectivePct: dragging
            ? dragPct
            : (pendingPct >= 0 ? pendingPct : audioLogic.clampVolume(value, 100))
        readonly property int shownPct: dragging
            ? dragPct
            : (pendingPct >= 0 ? pendingPct : audioLogic.clampVolume(value, displayMax))
        readonly property real ratio: Math.max(0, Math.min(1, effectivePct / 100.0))
        readonly property real effectiveLevel: muted ? 0.0 : Math.max(0, Math.min(1, Number(level) || 0))

        onValueChanged: {
            if (!dragging && pendingPct >= 0) {
                pendingPct = -1;
                pendingResetTimer.stop();
            }
        }

        Timer {
            id: pendingResetTimer
            interval: 400
            repeat: false
            onTriggered: sliderRoot.pendingPct = -1
        }

        height: 28

        // Inline Mute Icon Button (left of slider)
        Rectangle {
            id: muteBtn
            x: 0
            anchors.verticalCenter: parent.verticalCenter
            width: 28
            height: 28
            radius: Deck.radiusSmall
            color: sliderRoot.muted
                ? Deck.alpha(Deck.critical, muteMouse.containsMouse ? 0.26 : 0.16)
                : (muteMouse.containsMouse ? Deck.alpha(Deck.accent, 0.16) : Deck.alpha(Deck.elevated, 0.7))
            border.width: 1
            border.color: sliderRoot.muted
                ? Deck.alpha(Deck.critical, 0.45)
                : (muteMouse.containsMouse ? Deck.alpha(Deck.accent, 0.4) : Deck.alpha(Deck.muted, 0.18))

            Behavior on color { ColorAnimation { duration: 100 } }

            Text {
                anchors.centerIn: parent
                text: root.volumeIcon(sliderRoot.effectivePct, sliderRoot.muted, sliderRoot.isInput)
                font.family: Deck.iconFontFamily
                font.pixelSize: 14
                color: sliderRoot.muted ? Deck.critical : Deck.accent
            }

            MouseArea {
                id: muteMouse
                anchors.fill: parent
                hoverEnabled: true
                enabled: sliderRoot.interactive
                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: sliderRoot.muteToggled()
            }
        }

        // Draggable Track + Knob
        Item {
            id: trackWrap
            x: muteBtn.width + Deck.space12
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(80, parent.width - muteBtn.width - pctLabel.width - (Deck.space12 * 2))
            height: 28

            readonly property int knobSize: 14
            readonly property real travelSpan: Math.max(1, width - knobSize)
            readonly property real knobCenterX: (knobSize / 2) + travelSpan * sliderRoot.ratio

            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                height: (sliderMouse.containsMouse || sliderRoot.dragging) ? 7 : 6
                radius: height / 2
                color: Deck.elevated

                Behavior on height { NumberAnimation { duration: 90 } }

                Rectangle {
                    id: volFill
                    width: Math.max(0, Math.min(parent.width, Math.round(trackWrap.knobCenterX)))
                    height: parent.height
                    radius: parent.radius
                    color: sliderRoot.muted ? Deck.muted : Deck.accent

                    // Live post-fader sound level meter (darker/muted overlay moving inside the accent volume fill)
                    Rectangle {
                        visible: sliderRoot.showMeter && !sliderRoot.muted && sliderRoot.effectiveLevel > 0.005
                        width: Math.max(0, Math.min(parent.width, Math.round(parent.width * sliderRoot.effectiveLevel)))
                        height: parent.height
                        radius: parent.radius
                        color: Deck.alpha(Deck.bg, 0.48)

                        Behavior on width {
                            SmoothedAnimation { duration: 180 }
                        }
                    }
                }
            }

            Rectangle {
                width: trackWrap.knobSize
                height: trackWrap.knobSize
                radius: width / 2
                anchors.verticalCenter: parent.verticalCenter
                x: Math.round(trackWrap.knobCenterX - width / 2)
                color: (sliderMouse.containsMouse || sliderRoot.dragging) ? Deck.fg : Deck.accent
                border.width: 2
                border.color: Deck.bg
                scale: sliderRoot.dragging ? 1.15 : (sliderMouse.containsMouse ? 1.08 : 1.0)

                Behavior on scale { NumberAnimation { duration: 80 } }
            }

            MouseArea {
                id: sliderMouse
                anchors.fill: parent
                hoverEnabled: true
                enabled: sliderRoot.interactive || sliderRoot.dragging
                preventStealing: true
                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor

                function pctFromX(mx) {
                    var r = (mx - trackWrap.knobSize / 2) / trackWrap.travelSpan;
                    return audioLogic.clampVolume(r * 100, 100);
                }

                onPressed: function(mouse) {
                    sliderRoot.dragging = true;
                    sliderRoot.pendingPct = -1;
                    pendingResetTimer.stop();
                    AudioService.pausePolling = true;
                    var nextPct = pctFromX(mouse.x);
                    sliderRoot.dragPct = nextPct;
                    sliderRoot.liveChanged(nextPct);
                }
                onPositionChanged: function(mouse) {
                    if (pressed && sliderRoot.dragging) {
                        var nextPct = pctFromX(mouse.x);
                        if (nextPct !== sliderRoot.dragPct) {
                            sliderRoot.dragPct = nextPct;
                            sliderRoot.liveChanged(nextPct);
                        }
                    }
                }
                onReleased: function(mouse) {
                    if (sliderRoot.dragging) {
                        var finalPct = pctFromX(mouse.x);
                        sliderRoot.dragPct = finalPct;
                        sliderRoot.pendingPct = finalPct;
                        pendingResetTimer.restart();
                        sliderRoot.dragging = false;
                        AudioService.pausePolling = false;
                        sliderRoot.committed(finalPct);
                    }
                }
                onCanceled: {
                    sliderRoot.dragging = false;
                    sliderRoot.pendingPct = -1;
                    pendingResetTimer.stop();
                    AudioService.pausePolling = false;
                    AudioService.reload(true);
                }
                onWheel: function(wheel) {
                    if (wheel.angleDelta.y === 0) return;
                    var step = (wheel.angleDelta.y > 0 ? 1 : -1) * 2;
                    var nextPct = audioLogic.clampVolume(sliderRoot.effectivePct + step, 100);
                    sliderRoot.pendingPct = nextPct;
                    pendingResetTimer.restart();
                    sliderRoot.committed(nextPct);
                }
            }
        }

        // Percentage Readout (right of slider)
        Text {
            id: pctLabel
            x: parent.width - width
            width: 42
            horizontalAlignment: Text.AlignRight
            anchors.verticalCenter: parent.verticalCenter
            text: sliderRoot.shownPct + "%"
            font.family: Deck.monoFontFamily || Deck.fontFamily
            font.pixelSize: Deck.fontSizeSmall
            font.weight: sliderRoot.dragging ? Font.DemiBold : Font.Normal
            color: sliderRoot.dragging ? Deck.accent : (sliderRoot.muted ? Deck.muted : Deck.fg)
        }
    }

    PageViewport {
        id: viewport
        anchors.fill: parent
        widthProfile: "form"

        header: PageHeader {
            icon: "󰕾"
            title: "Audio"
            subtitle: "Output sinks, input sources, default routing, and active playback streams."

            ActionButton {
                text: root.showDetails ? "Details: On" : "Details"
                compact: true
                variant: root.showDetails ? "accent" : "neutral"
                onClicked: root.showDetails = !root.showDetails
            }

            IconButton {
                iconText: "󰑐"
                circular: true
                spinning: AudioService.busy
                tooltipText: AudioService.busy ? "Applying..." : "Refresh"
                implicitWidth: 30
                implicitHeight: 30
                iconPixelSize: 15
                enabled: !AudioService.busy
                onClicked: AudioService.reload(false)
            }
        }

        // Error / daemon absent banner
        Rectangle {
            visible: !AudioService.loading && (!AudioService.available || AudioService.error.length > 0)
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
                text: AudioService.error.length > 0
                    ? AudioService.error
                    : "Audio daemon unavailable (pactl failed)."
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.critical
                wrapMode: Text.WordWrap
            }
        }

        // Empty state when daemon is available but no devices exist
        EmptyState {
            visible: !AudioService.loading && AudioService.available
                && AudioService.outputs.length === 0 && AudioService.inputs.length === 0
            width: viewport.innerWidth
            height: 220
            icon: "󰕾"
            title: "No audio devices found"
            message: "Connect an output or input device and click Refresh."
        }

        // Output Sinks
        SectionCard {
            visible: AudioService.outputs.length > 0 || AudioService.inputs.length > 0 || AudioService.streams.length > 0
            width: viewport.innerWidth
            cardPadding: viewport.cardPadding
            spacing: Deck.space8
            title: "Output Devices (" + AudioService.outputs.length + ")"

            headerAction: ActionButton {
                visible: root.outputParts.inactive.length > 0
                text: root.showInactiveOutputs ? "Hide inactive" : ("Show " + root.outputParts.inactive.length + " inactive")
                compact: true
                variant: root.showInactiveOutputs ? "accent" : "neutral"
                onClicked: root.showInactiveOutputs = !root.showInactiveOutputs
            }

            Repeater {
                model: root.showInactiveOutputs ? AudioService.outputs : root.outputParts.active
                delegate: DeviceCard {
                    id: outCard
                    required property var modelData
                    width: parent.width
                    cardPadding: Deck.space12
                    nested: true
                    groupActions: false
                    inlineBadges: true
                    highlighted: !!outCard.modelData.is_default
                    title: String(outCard.modelData.description || outCard.modelData.name || "Output")
                    badges: [
                        {
                            text: audioLogic.kindLabel(outCard.modelData.kind),
                            textColor: Deck.accent,
                            bgColor: Deck.alpha(Deck.accent, 0.14),
                            borderColor: Deck.alpha(Deck.accent, 0.30)
                        },
                        {
                            text: String(outCard.modelData.running_state || ""),
                            textColor: Deck.muted,
                            bgColor: Deck.elevated
                        }
                    ]
                    detailText: root.showDetails ? String(outCard.modelData.name || "") : ""

                    actions: [
                        ActionButton {
                            text: outCard.modelData.is_default ? "Default" : "Set Default"
                            variant: outCard.modelData.is_default ? "accent" : "neutral"
                            compact: true
                            enabled: !outCard.modelData.is_default && !AudioService.busy
                            onClicked: AudioService.setDefault("sink", outCard.modelData.name)
                        }
                    ]

                    extraContent: [
                        MixerSliderRow {
                            width: parent.width
                            value: Number(outCard.modelData.volume_percent || 0)
                            level: Number((AudioService.sinkLevels && AudioService.sinkLevels[outCard.modelData.name]) || 0)
                            muted: !!outCard.modelData.mute
                            interactive: !AudioService.busy
                            onLiveChanged: function(pct) {
                                AudioService.setVolumeLive("sink", outCard.modelData.name, pct, false);
                            }
                            onCommitted: function(pct) {
                                AudioService.setVolumeLive("sink", outCard.modelData.name, pct, true);
                            }
                            onMuteToggled: AudioService.setMute("sink", outCard.modelData.name, "toggle")
                        },
                        Text {
                            visible: Number(outCard.modelData.balance_diff || 0) > 0
                            width: parent.width
                            text: audioLogic.balanceWarningText(outCard.modelData.balance_diff)
                            font.family: Deck.fontFamily
                            font.pixelSize: Deck.fontSizeSmall
                            color: Deck.warning
                            wrapMode: Text.WordWrap
                        }
                    ]
                }
            }
        }

        // Input Sources
        SectionCard {
            visible: AudioService.outputs.length > 0 || AudioService.inputs.length > 0 || AudioService.streams.length > 0
            width: viewport.innerWidth
            cardPadding: viewport.cardPadding
            spacing: Deck.space8
            title: "Input Devices (" + AudioService.inputs.length + ")"

            headerAction: ActionButton {
                visible: root.inputParts.inactive.length > 0
                text: root.showInactiveInputs ? "Hide inactive" : ("Show " + root.inputParts.inactive.length + " inactive")
                compact: true
                variant: root.showInactiveInputs ? "accent" : "neutral"
                onClicked: root.showInactiveInputs = !root.showInactiveInputs
            }

            Repeater {
                model: root.showInactiveInputs ? AudioService.inputs : root.inputParts.active
                delegate: DeviceCard {
                    id: inCard
                    required property var modelData
                    width: parent.width
                    cardPadding: Deck.space12
                    nested: true
                    groupActions: false
                    inlineBadges: true
                    highlighted: !!inCard.modelData.is_default
                    title: String(inCard.modelData.description || inCard.modelData.name || "Input")
                    badges: [
                        {
                            text: audioLogic.kindLabel(inCard.modelData.kind),
                            textColor: Deck.accent,
                            bgColor: Deck.alpha(Deck.accent, 0.14),
                            borderColor: Deck.alpha(Deck.accent, 0.30)
                        },
                        {
                            text: String(inCard.modelData.running_state || ""),
                            textColor: Deck.muted,
                            bgColor: Deck.elevated
                        }
                    ]
                    detailText: root.showDetails ? String(inCard.modelData.name || "") : ""

                    actions: [
                        ActionButton {
                            text: inCard.modelData.is_default ? "Default" : "Set Default"
                            variant: inCard.modelData.is_default ? "accent" : "neutral"
                            compact: true
                            enabled: !inCard.modelData.is_default && !AudioService.busy
                            onClicked: AudioService.setDefault("source", inCard.modelData.name)
                        }
                    ]

                    extraContent: [
                        MixerSliderRow {
                            width: parent.width
                            value: Number(inCard.modelData.volume_percent || 0)
                            showMeter: AudioService.testingSource === inCard.modelData.name
                            level: showMeter ? Number((AudioService.sourceLevels && AudioService.sourceLevels[inCard.modelData.name]) || 0) : 0
                            muted: !!inCard.modelData.mute
                            isInput: true
                            interactive: !AudioService.busy
                            onLiveChanged: function(pct) {
                                AudioService.setVolumeLive("source", inCard.modelData.name, pct, false);
                            }
                            onCommitted: function(pct) {
                                AudioService.setVolumeLive("source", inCard.modelData.name, pct, true);
                            }
                            onMuteToggled: AudioService.setMute("source", inCard.modelData.name, "toggle")
                        },
                        Row {
                            spacing: Deck.space8
                            ActionButton {
                                readonly property bool isTesting: AudioService.testingSource === inCard.modelData.name
                                text: isTesting ? "Stop Test" : "Test Mic"
                                variant: isTesting ? "accent" : "neutral"
                                compact: true
                                enabled: !inCard.modelData.mute
                                onClicked: AudioService.toggleTestSource(inCard.modelData.name)
                            }
                            Text {
                                visible: AudioService.testingSource === inCard.modelData.name
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Speak into your microphone to test input level..."
                                font.family: Deck.fontFamily
                                font.pixelSize: Deck.fontSizeSmall
                                color: Deck.muted
                            }
                        }
                    ]
                }
            }
        }

        // App Volume Mixer (Per-Application Playback Streams)
        SectionCard {
            visible: AudioService.outputs.length > 0 || AudioService.inputs.length > 0 || AudioService.streams.length > 0
            width: viewport.innerWidth
            cardPadding: viewport.cardPadding
            spacing: Deck.space8
            title: "App Volume Mixer (" + AudioService.streams.length + ")"

            Text {
                visible: AudioService.streams.length === 0
                width: parent.width
                text: "No active applications playing audio."
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.muted
                wrapMode: Text.WordWrap
            }

            Repeater {
                model: AudioService.streams
                delegate: DeviceCard {
                    id: streamRow
                    required property var modelData
                    width: parent.width
                    cardPadding: Deck.space12
                    nested: true
                    groupActions: false
                    inlineBadges: true
                    titleIcon: root.appIconFor(streamRow.modelData.app)
                    title: String(streamRow.modelData.app || "Application")
                    subtitle: String(streamRow.modelData.name || "")
                    detailText: root.showDetails ? ("Sink: " + String(streamRow.modelData.sink || "unknown") + " · #" + String(streamRow.modelData.index)) : ""
                    badges: streamRow.modelData.mute
                        ? [{
                            text: "MUTED",
                            textColor: Deck.critical,
                            bgColor: Deck.alpha(Deck.critical, 0.14),
                            borderColor: Deck.alpha(Deck.critical, 0.35)
                        }]
                        : []

                    extraContent: [
                        MixerSliderRow {
                            width: parent.width
                            value: Number(streamRow.modelData.volume || 0)
                            level: Number((AudioService.streamLevels && AudioService.streamLevels[String(streamRow.modelData.index)]) || 0)
                            muted: !!streamRow.modelData.mute
                            interactive: !AudioService.busy
                            onLiveChanged: function(pct) {
                                AudioService.setStreamVolumeLive(streamRow.modelData.index, pct, false);
                            }
                            onCommitted: function(pct) {
                                AudioService.setStreamVolumeLive(streamRow.modelData.index, pct, true);
                            }
                            onMuteToggled: AudioService.setStreamMute(streamRow.modelData.index, "toggle")
                        }
                    ]
                }
            }
        }
    }
}
