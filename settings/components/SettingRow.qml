import QtQuick
import "../theme"
import "../shared_components"

ControlRow {
    id: root

    property var option: ({})
    property var currentValue: null
    property bool modified: false
    property bool hasOverride: false

    signal valueEdited(string optionId, var newValue)
    signal resetRequested(string optionId)

    readonly property string optType: option && option.type ? option.type : "string"
    readonly property bool showReset: root.hasOverride || root.modified
    readonly property real resetSlotWidth: Deck.space8 + 28
    readonly property real enumNaturalWidth: {
        var total = 0;
        var count = 0;
        var kids = enumFlow.children;
        for (var i = 0; i < kids.length; i++) {
            var c = kids[i];
            if (c && c.visible && c.implicitWidth > 0) {
                if (count > 0) total += enumFlow.spacing;
                total += c.implicitWidth;
                count++;
            }
        }
        return total;
    }
    readonly property real computedControlsWidth: {
        var resetSlotW = root.resetSlotWidth;
        if (root.optType === "bool") {
            return 44 + resetSlotW;
        }
        if (root.optType === "int" || root.optType === "float") {
            // min 64 slider + 28 '-' + 48 box + 28 '+' + 3*4 spacing = 180
            return 180 + resetSlotW;
        }
        if (root.optType === "enum") {
            var baseW = (root.option && root.option.allow_custom) ? Math.max(enumNaturalWidth, 200) : enumNaturalWidth;
            return baseW + resetSlotW;
        }
        if (root.optType === "dropdown") {
            var ddW = (root.option && root.option.dropdown_width) ? Number(root.option.dropdown_width) : 168;
            return ddW + resetSlotW;
        }
        var swatchW = root.optType === "color" ? 30 : 0;
        return swatchW + 120 + resetSlotW;
    }

    visible: !!(option && option.capable)
    title: root.option && root.option.label ? root.option.label : ""
    description: root.option && root.option.description ? root.option.description : ""
    badgeText: root.modified ? "unsaved" : (root.hasOverride ? "override" : "")
    badgeColor: root.modified ? Deck.warning : Deck.accent
    badgeBgColor: root.modified ? Deck.alpha(Deck.warning, 0.22) : Deck.alpha(Deck.accent, 0.18)
    badgeAsDot: true
    highlighted: root.modified
    descriptionInTooltip: true
    labelColumnWidth: 320
    minLabelWidth: 200
    groupControls: false
    controlsNaturalWidthOverride: root.computedControlsWidth

    opacity: root.enabled ? 1 : 0.45

    SettingControlLogic {
        id: logic
        optionType: root.optType
        value: root.currentValue
        minValue: root.option && root.option.min !== undefined ? Number(root.option.min) : 0
        maxValue: root.option && root.option.max !== undefined ? Number(root.option.max) : 100
        stepValue: root.option && root.option.step !== undefined ? Number(root.option.step) : 1
        optionLabels: (root.option && root.option.option_labels) ? root.option.option_labels : ({})
        formatLabels: !!(root.option && root.option.format_labels)
    }

    // BOOL: Switch
    ToggleSwitch {
        visible: root.optType === "bool"
        label: ""
        checked: !!root.currentValue
        onToggled: root.valueEdited(root.option.id, !root.currentValue)
    }

    // INT / FLOAT: Dynamic slider track + stepper + numeric readout
    Row {
        visible: root.optType === "int" || root.optType === "float"
        spacing: 4

        Rectangle {
            id: track
            width: root.stacked
                ? Math.max(72, Math.min(260, root.contentInnerWidth - 116 - root.resetSlotWidth))
                : Math.max(64, Math.min(260, root.inlineControlsBudget - 116 - root.resetSlotWidth))
            height: 6
            radius: 3
            anchors.verticalCenter: parent.verticalCenter
            color: Deck.elevated

            readonly property real ratio: {
                var span = logic.maxValue - logic.minValue;
                if (span <= 0) return 0;
                var r = (Number(root.currentValue) - logic.minValue) / span;
                return Math.max(0, Math.min(1, r));
            }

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
                function applyX(mx) {
                    var r = Math.max(0, Math.min(1, mx / track.width));
                    var raw = logic.minValue + r * (logic.maxValue - logic.minValue);
                    var snapped = Math.round((raw - logic.minValue) / logic.stepValue) * logic.stepValue + logic.minValue;
                    root.valueEdited(root.option.id, logic.clampNumber(snapped));
                }
                onPressed: function(mouse) { applyX(mouse.x); }
                onPositionChanged: function(mouse) {
                    if (pressed) applyX(mouse.x);
                }
            }
        }

        ActionButton {
            text: "-"
            compact: true
            implicitWidth: 28
            onClicked: root.valueEdited(root.option.id, logic.stepBy(-1))
        }

        Rectangle {
            width: 48
            height: 28
            radius: Deck.radiusSmall
            color: Deck.bg
            border.width: 1
            border.color: Deck.alpha(Deck.muted, 0.3)

            Text {
                anchors.centerIn: parent
                text: logic.formatDisplay(root.currentValue)
                font.family: Deck.monoFontFamily
                font.pixelSize: Deck.monoFontSize
                color: Deck.fg
            }
        }

        ActionButton {
            text: "+"
            compact: true
            implicitWidth: 28
            onClicked: root.valueEdited(root.option.id, logic.stepBy(1))
        }
    }

    // ENUM: Pill selector (wraps cleanly when narrow) + optional custom text input
    Column {
        id: enumColumn
        visible: root.optType === "enum"
        readonly property bool allowCustom: !!(root.option && root.option.allow_custom)
        readonly property real targetWidth: Math.max(root.enumNaturalWidth, allowCustom ? 200 : 0)
        width: root.stacked
            ? Math.min(targetWidth, root.contentInnerWidth)
            : targetWidth
        spacing: 6

        Flow {
            id: enumFlow
            width: parent.width
            spacing: 4

            Repeater {
                model: root.option && root.option.enum_values ? root.option.enum_values : []
                delegate: Rectangle {
                    required property string modelData
                    readonly property bool selected: String(root.currentValue) === modelData

                    TextMetrics {
                        id: enumMetrics
                        font.family: Deck.fontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        text: logic.enumOptionLabel(modelData)
                    }

                    implicitWidth: Math.ceil(enumMetrics.advanceWidth) + 16
                    width: Math.min(implicitWidth, Math.max(48, root.contentInnerWidth))
                    height: 28
                    radius: Deck.radiusSmall
                    color: selected ? Deck.alpha(Deck.accent, 0.22) : Deck.elevated
                    border.width: 1
                    border.color: selected ? Deck.accent : Deck.alpha(Deck.muted, 0.25)

                    Text {
                        id: enumTxt
                        objectName: "elideOk"
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        verticalAlignment: Text.AlignVCenter
                        horizontalAlignment: Text.AlignHCenter
                        text: logic.enumOptionLabel(modelData)
                        font.family: Deck.fontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        color: selected ? Deck.accent : Deck.fg
                        elide: Text.ElideRight
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.valueEdited(root.option.id, modelData)
                    }
                }
            }
        }

        Rectangle {
            visible: enumColumn.allowCustom
            width: Math.min(parent.width, 240)
            height: 28
            radius: Deck.radiusSmall
            color: Deck.bg
            border.width: 1
            border.color: customEnumInput.activeFocus ? Deck.accent : Deck.alpha(Deck.muted, 0.3)

            Text {
                anchors.fill: parent
                anchors.leftMargin: 8
                anchors.rightMargin: 8
                verticalAlignment: Text.AlignVCenter
                text: (root.option && root.option.custom_placeholder) ? String(root.option.custom_placeholder) : "Custom..."
                font.family: Deck.monoFontFamily
                font.pixelSize: Deck.monoFontSize
                color: Deck.alpha(Deck.muted, 0.6)
                elide: Text.ElideRight
                visible: customEnumInput.text.length === 0
            }

            TextInput {
                id: customEnumInput
                anchors.fill: parent
                anchors.leftMargin: 8
                anchors.rightMargin: 8
                clip: true
                selectByMouse: true
                verticalAlignment: TextInput.AlignVCenter
                font.family: Deck.monoFontFamily
                font.pixelSize: Deck.monoFontSize
                color: Deck.fg
                text: String(root.currentValue !== null && root.currentValue !== undefined ? root.currentValue : "")
                onEditingFinished: {
                    var trimmed = text.trim();
                    var cur = String(root.currentValue !== null && root.currentValue !== undefined ? root.currentValue : "");
                    if (trimmed !== cur) {
                        root.valueEdited(root.option.id, trimmed);
                    }
                }

                Connections {
                    target: root
                    function onCurrentValueChanged() {
                        if (!customEnumInput.activeFocus) {
                            var s = String(root.currentValue !== null && root.currentValue !== undefined ? root.currentValue : "");
                            if (customEnumInput.text !== s) customEnumInput.text = s;
                        }
                    }
                }
            }
        }
    }

    // DROPDOWN: Clean single-row dropdown selector
    DropdownSelect {
        visible: root.optType === "dropdown"
        readonly property real targetW: (root.option && root.option.dropdown_width)
            ? Number(root.option.dropdown_width) : 168
        dropdownWidth: root.stacked
            ? Math.min(targetW, Math.max(120, root.contentInnerWidth - root.resetSlotWidth))
            : targetW
        width: dropdownWidth
        model: root.optType === "dropdown"
            ? logic.dropdownItems(root.option && root.option.enum_values ? root.option.enum_values : [])
            : []
        currentValue: String(root.currentValue !== null && root.currentValue !== undefined ? root.currentValue : "")
        placeholder: (root.option && root.option.placeholder) ? String(root.option.placeholder) : "Select..."
        onActivated: function(nextVal) { root.valueEdited(root.option.id, nextVal); }
    }

    // COLOR / STRING: Hex input + swatch
    Row {
        visible: root.optType === "color" || root.optType === "string"
        spacing: 6

        Rectangle {
            visible: root.optType === "color"
            width: 24
            height: 24
            radius: 4
            anchors.verticalCenter: parent.verticalCenter
            border.width: 1
            border.color: Deck.alpha(Deck.muted, 0.4)
            color: {
                var s = String(root.currentValue || "");
                if (s.indexOf("0x") === 0 && s.length === 10) {
                    return "#" + s.slice(4);
                }
                if (s.indexOf("#") === 0) return s;
                return Deck.elevated;
            }
        }

        Rectangle {
            width: Math.max(96, Math.min(root.optType === "string" ? 240 : 180, (root.stacked ? root.contentInnerWidth : root.inlineControlsBudget) - (root.optType === "color" ? 30 : 0) - root.resetSlotWidth))
            height: 28
            radius: Deck.radiusSmall
            color: Deck.bg
            border.width: 1
            border.color: colorInput.activeFocus ? Deck.accent : Deck.alpha(Deck.muted, 0.3)

            TextInput {
                id: colorInput
                anchors.fill: parent
                anchors.leftMargin: 8
                anchors.rightMargin: 8
                clip: true
                selectByMouse: true
                verticalAlignment: TextInput.AlignVCenter
                font.family: Deck.monoFontFamily
                font.pixelSize: Deck.monoFontSize
                color: Deck.fg
                text: String(root.currentValue !== null && root.currentValue !== undefined ? root.currentValue : "")
                onEditingFinished: {
                    if (root.optType !== "color" || logic.isValidColor(text)) {
                        root.valueEdited(root.option.id, text.trim());
                    }
                }

                Connections {
                    target: root
                    function onCurrentValueChanged() {
                        if (!colorInput.activeFocus) {
                            var s = String(root.currentValue !== null && root.currentValue !== undefined ? root.currentValue : "");
                            if (colorInput.text !== s) colorInput.text = s;
                        }
                    }
                }
            }
        }
    }

    // Reserve the 28px undo slot so stepping/toggling controls never shift under the cursor
    Item {
        width: 28
        height: 28

        IconButton {
            id: resetBtn
            visible: root.showReset
            iconText: "󰕌"
            tooltipText: "Reset to default"
            variant: "subtle"
            iconPixelSize: 14
            onClicked: root.resetRequested(root.option.id)
        }
    }
}
