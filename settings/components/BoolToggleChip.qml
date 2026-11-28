import QtQuick
import "../theme"
import "../shared_components"

Rectangle {
    id: root

    property var option: ({})
    property bool currentValue: false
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

    TextMetrics {
        id: titleMetrics
        font.family: Deck.fontFamily
        font.pixelSize: Deck.fontSize
        font.weight: Font.DemiBold
        text: root.titleText
    }

    readonly property real nonTitleRowWidth: {
        var w = 6 + 44; // spacing + ToggleSwitch
        if (root.descriptionText.length > 0) {
            w += 6 + 28;
        }
        if (root.badgeText.length > 0) {
            w += 6 + 8;
        }
        if (root.showReset) {
            w += 6 + 28;
        }
        return w;
    }
    readonly property real maxTitleWidth: Math.max(40, root.maxWidth - 24 - root.nonTitleRowWidth)

    visible: !!(option && option.capable)
    implicitWidth: visible ? Math.min(root.maxWidth, contentRow.implicitWidth + 24) : 0
    width: implicitWidth
    implicitHeight: visible ? 44 : 0
    height: implicitHeight
    radius: Deck.radiusMedium
    color: root.modified ? Deck.alpha(Deck.accent, 0.08) : (root.nested ? Deck.bg : Deck.surface)
    border.width: 1
    border.color: root.modified ? Deck.alpha(Deck.accent, 0.45) : Deck.alpha(Deck.muted, 0.16)

    Row {
        id: contentRow
        anchors.left: parent.left
        anchors.leftMargin: 12
        anchors.verticalCenter: parent.verticalCenter
        spacing: 6

        Text {
            objectName: "elideOk"
            visible: root.titleText.length > 0
            width: Math.min(Math.ceil(titleMetrics.advanceWidth) + 2, root.maxTitleWidth)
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

        ToggleSwitch {
            label: ""
            checked: !!root.currentValue
            onToggled: root.valueEdited(root.option.id, !root.currentValue)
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
