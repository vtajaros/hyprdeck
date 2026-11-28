import QtQuick
import "../theme"
import "../shared_components"

Rectangle {
    id: root

    property var option: ({})
    property var currentValue: ""
    property bool modified: false
    property bool hasOverride: false
    property bool nested: false
    property real maxWidth: 400

    signal valueEdited(string optionId, var newValue)
    signal resetRequested(string optionId)

    readonly property bool allowSpread: true
    readonly property string titleText: (option && option.label) ? String(option.label) : ""
    readonly property string descriptionText: (option && option.description) ? String(option.description) : ""
    readonly property string badgeText: root.modified ? "unsaved" : (root.hasOverride ? "override" : "")
    readonly property color badgeColor: root.modified ? Deck.warning : Deck.accent
    readonly property bool showReset: root.hasOverride || root.modified

    SettingControlLogic {
        id: logic
        optionType: "enum"
    }

    TextMetrics {
        id: titleMetrics
        font.family: Deck.fontFamily
        font.pixelSize: Deck.fontSize
        font.weight: Font.DemiBold
        text: root.titleText
    }

    readonly property real headerExtrasWidth: {
        var w = 0;
        if (root.descriptionText.length > 0) w += 6 + 28;
        if (root.badgeText.length > 0) w += 6 + 8;
        return w;
    }

    readonly property real optsNaturalWidth: {
        var _rev = optsFlow._rev;
        var _sr = root.showReset;
        var _opt = root.option;
        var total = 0;
        var count = 0;
        var kids = optsFlow.children;
        for (var i = 0; i < kids.length; i++) {
            var c = kids[i];
            if (c && c.visible && c.implicitWidth > 0) {
                if (count > 0) total += optsFlow.spacing;
                total += c.implicitWidth;
                count++;
            }
        }
        return total;
    }

    visible: !!(option && option.capable)
    implicitWidth: visible ? Math.min(root.maxWidth, Math.ceil(headerRow.implicitWidth) + 8 + root.optsNaturalWidth + 24) : 0
    width: implicitWidth
    implicitHeight: visible ? Math.max(44, Math.ceil(chipFlow.implicitHeight) + 16) : 0
    height: implicitHeight
    radius: Deck.radiusMedium
    color: root.modified ? Deck.alpha(Deck.accent, 0.08) : (root.nested ? Deck.bg : Deck.surface)
    border.width: 1
    border.color: root.modified ? Deck.alpha(Deck.accent, 0.45) : Deck.alpha(Deck.muted, 0.16)

    Flow {
        id: chipFlow
        x: 12
        y: 8
        width: Math.max(0, root.width - 24)
        spacing: 8

        Row {
            id: headerRow
            height: 28
            spacing: 6

            Text {
                objectName: "elideOk"
                visible: root.titleText.length > 0
                width: Math.min(Math.ceil(titleMetrics.advanceWidth) + 2, Math.max(40, root.maxWidth - 24 - root.headerExtrasWidth))
                height: 28
                verticalAlignment: Text.AlignVCenter
                text: root.titleText
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSize
                font.weight: Font.DemiBold
                color: Deck.fg
                elide: Text.ElideRight
            }

            IconButton {
                visible: root.descriptionText.length > 0
                iconText: "󰋼"
                tooltipText: root.descriptionText
                variant: "subtle"
                interactive: false
                iconPixelSize: 14
            }

            Item {
                visible: root.badgeText.length > 0
                implicitWidth: 8
                implicitHeight: 28
                width: 8
                height: 28

                Rectangle {
                    anchors.centerIn: parent
                    width: 8
                    height: 8
                    radius: 4
                    color: root.badgeColor
                }
            }
        }

        Flow {
            id: optsFlow
            property int _rev: 0
            onChildrenChanged: _rev++
            width: Math.min(root.optsNaturalWidth, Math.max(48, root.maxWidth - 24))
            spacing: 4

            Repeater {
                model: root.option && root.option.enum_values ? root.option.enum_values : []
                delegate: Rectangle {
                    required property string modelData
                    readonly property string valStr: (root.currentValue !== null && root.currentValue !== undefined) ? String(root.currentValue) : ""
                    readonly property bool selected: valStr === modelData

                    TextMetrics {
                        id: enumMetrics
                        font.family: Deck.fontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        text: logic.enumOptionLabel(modelData)
                    }

                    implicitWidth: Math.max(28, Math.ceil(enumMetrics.advanceWidth) + 16)
                    width: Math.min(implicitWidth, Math.max(48, root.maxWidth - 24))
                    height: 28
                    radius: Deck.radiusSmall
                    color: selected ? Deck.alpha(Deck.accent, 0.22) : Deck.elevated
                    border.width: 1
                    border.color: selected ? Deck.accent : Deck.alpha(Deck.muted, 0.25)

                    Text {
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

            IconButton {
                visible: root.showReset
                iconText: "󰕌"
                tooltipText: "Reset to default"
                variant: "subtle"
                iconPixelSize: 14
                onClicked: root.resetRequested(root.option.id)
            }
        }
    }
}
