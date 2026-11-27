import QtQuick
import "../theme"

Rectangle {
    id: root

    property string title: ""
    property string description: ""
    property string badgeText: ""
    property color badgeColor: Deck.accent
    property color badgeBgColor: Deck.alpha(Deck.accent, 0.18)
    property bool highlighted: false
    property bool showCardChrome: true
    property bool showDivider: false
    property real cardPadding: Deck.space12
    property real minLabelWidth: 200
    property real labelColumnWidth: Deck.defaultLabelColumnWidth
    property bool groupControls: true
    property real controlsNaturalWidthOverride: -1
    default property alias controls: controlsFlow.data

    readonly property bool stacked: inner.stacked
    readonly property real contentInnerWidth: inner.width
    readonly property real controlsColWidth: inner.controlsColWidth

    width: parent ? parent.width : implicitWidth
    implicitHeight: visible ? (inner.implicitHeight + root.cardPadding * 2) : 0
    height: implicitHeight
    radius: root.showCardChrome ? Deck.radiusMedium : 0
    color: root.showCardChrome
        ? (root.highlighted ? Deck.alpha(Deck.accent, 0.08) : Deck.surface)
        : "transparent"
    border.width: root.showCardChrome ? 1 : 0
    border.color: root.showCardChrome
        ? (root.highlighted ? Deck.alpha(Deck.accent, 0.45) : Deck.alpha(Deck.muted, 0.16))
        : "transparent"

    Rectangle {
        visible: !root.showCardChrome && root.showDivider
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: 1
        color: Deck.alpha(Deck.muted, 0.14)
    }

    Item {
        id: inner
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: root.cardPadding

        readonly property real measuredControlsWidth: {
            var _trigger = controlsFlow._rev;
            var total = 0;
            var count = 0;
            var kids = controlsFlow.children;
            for (var i = 0; i < kids.length; i++) {
                var c = kids[i];
                if (c && c.visible) {
                    var cw = c.implicitWidth > 0 ? c.implicitWidth : c.width;
                    if (cw > 0) {
                        if (count > 0) total += controlsFlow.spacing;
                        total += cw;
                        count++;
                    }
                }
            }
            return total;
        }

        readonly property real controlsNaturalWidth: root.controlsNaturalWidthOverride >= 0
            ? root.controlsNaturalWidthOverride
            : measuredControlsWidth

        readonly property bool stacked: ResponsiveLogic.shouldStackSettingRow(
            inner.width, root.minLabelWidth, inner.controlsNaturalWidth, Deck.space12
        )
        readonly property real controlsColWidth: stacked
            ? inner.width
            : Math.min(inner.controlsNaturalWidth, Math.max(0, inner.width))
        readonly property real maxLeftWidth: Math.max(0, inner.width - controlsColWidth - Deck.space12)
        readonly property real inlineRowHeight: Math.max(leftCol.implicitHeight, controlsFlow.implicitHeight)

        implicitHeight: stacked
            ? (leftCol.implicitHeight + Deck.space8 + controlsFlow.implicitHeight)
            : inlineRowHeight
        height: implicitHeight

        Column {
            id: leftCol
            x: 0
            y: inner.stacked ? 0 : Math.max(0, Math.round((inner.inlineRowHeight - height) / 2))
            width: inner.stacked
                ? inner.width
                : (root.groupControls
                    ? Math.min(root.labelColumnWidth, inner.maxLeftWidth)
                    : inner.maxLeftWidth)
            spacing: 3

            TextMetrics {
                id: labelMetrics
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSize
                font.weight: Font.DemiBold
                text: root.title
            }

            Flow {
                visible: root.title.length > 0 || root.badgeText.length > 0
                width: parent.width
                spacing: 8

                Text {
                    id: rowLabelTxt
                    objectName: "elideOk"
                    visible: root.title.length > 0
                    width: Math.min(Math.ceil(labelMetrics.advanceWidth) + 2, Math.max(40, leftCol.width))
                    text: root.title
                    font.family: Deck.fontFamily
                    font.pixelSize: Deck.fontSize
                    font.weight: Font.DemiBold
                    color: Deck.fg
                    elide: Text.ElideRight
                }

                Rectangle {
                    visible: root.badgeText.length > 0
                    width: badgeLabelTxt.implicitWidth + 10
                    height: 16
                    radius: 4
                    color: root.badgeBgColor

                    Text {
                        id: badgeLabelTxt
                        anchors.centerIn: parent
                        text: root.badgeText
                        font.family: Deck.fontFamily
                        font.pixelSize: 10
                        color: root.badgeColor
                    }
                }
            }

            Text {
                visible: root.description.length > 0
                width: parent.width
                text: root.description
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.muted
                wrapMode: Text.WordWrap
            }
        }

        Flow {
            id: controlsFlow
            property int _rev: 0
            onChildrenChanged: _rev++
            x: inner.stacked
                ? 0
                : (root.groupControls
                    ? (leftCol.width + Deck.space12)
                    : Math.max(0, inner.width - width))
            y: inner.stacked
                ? (leftCol.implicitHeight + Deck.space8)
                : Math.max(0, Math.round((inner.inlineRowHeight - height) / 2))
            width: inner.controlsColWidth
            spacing: Deck.space8
        }
    }
}
