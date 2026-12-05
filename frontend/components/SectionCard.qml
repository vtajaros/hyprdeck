import QtQuick
import "../theme"

Rectangle {
    id: root

    property string title: ""
    property string subtitle: ""
    property bool highlighted: false
    property bool clickableHeader: false
    property real cardPadding: Deck.space12
    property alias spacing: innerCol.spacing
    property alias headerAction: headerActionFlow.data
    default property alias content: innerCol.data

    signal headerClicked()

    width: parent ? parent.width : implicitWidth
    implicitHeight: innerCol.implicitHeight + (root.cardPadding * 2)
    height: implicitHeight
    radius: Deck.radiusMedium
    color: Deck.surface
    border.width: 1
    border.color: root.highlighted ? Deck.accent : Deck.alpha(Deck.muted, 0.18)

    TextMetrics {
        id: titleMetrics
        font.family: Deck.headingFontFamily
        font.pixelSize: Deck.sectionTitleFontSize
        font.weight: Font.DemiBold
        text: root.title
    }

    Column {
        id: innerCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: root.cardPadding
        spacing: Deck.space8

        Item {
            id: headerBox
            objectName: "sectionCardHeader"

            readonly property real actionsNaturalWidth: {
                var _trigger = headerActionFlow._rev;
                var total = 0;
                var count = 0;
                var kids = headerActionFlow.children;
                for (var i = 0; i < kids.length; i++) {
                    var c = kids[i];
                    if (c && c.visible) {
                        var cw = c.implicitWidth > 0 ? c.implicitWidth : c.width;
                        if (cw > 0) {
                            if (count > 0) total += headerActionFlow.spacing;
                            total += cw;
                            count++;
                        }
                    }
                }
                return total;
            }
            readonly property bool hasTitleBlock: root.title.length > 0 || root.subtitle.length > 0
            readonly property bool hasActions: actionsNaturalWidth > 0
            readonly property bool wrapped: hasActions && hasTitleBlock && ResponsiveLogic.shouldWrapHeaderActions(
                headerBox.width, titleMetrics.advanceWidth, actionsNaturalWidth, Deck.space12
            )
            readonly property real inlineActionsWidth: (!wrapped && hasActions)
                ? Math.min(actionsNaturalWidth, headerBox.width)
                : 0
            readonly property real rowMaxHeight: Math.max(
                hasTitleBlock ? headerTextCol.implicitHeight : 0,
                hasActions ? headerActionFlow.implicitHeight : 0
            )

            visible: hasTitleBlock || headerActionFlow.children.length > 0
            width: parent.width
            implicitHeight: (hasTitleBlock || hasActions)
                ? (wrapped
                    ? (headerTextCol.implicitHeight + Deck.space8 + headerActionFlow.implicitHeight)
                    : rowMaxHeight)
                : 0
            height: implicitHeight

            MouseArea {
                anchors.fill: parent
                enabled: root.clickableHeader
                cursorShape: root.clickableHeader ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: root.headerClicked()
            }

            Column {
                id: headerTextCol
                visible: headerBox.hasTitleBlock
                x: 0
                y: headerBox.wrapped ? 0 : Math.max(0, Math.round((headerBox.rowMaxHeight - height) / 2))
                width: headerBox.wrapped
                    ? headerBox.width
                    : Math.max(0, headerBox.width - headerBox.inlineActionsWidth - (headerBox.hasActions ? Deck.space12 : 0))
                spacing: 2

                Text {
                    id: titleTxt
                    visible: root.title.length > 0
                    width: parent.width
                    text: root.title
                    font.family: Deck.headingFontFamily
                    font.pixelSize: Deck.sectionTitleFontSize
                    font.weight: Font.DemiBold
                    color: Deck.fg
                    wrapMode: Text.WordWrap
                }

                Text {
                    visible: root.subtitle.length > 0
                    width: parent.width
                    text: root.subtitle
                    font.family: Deck.smallFontFamily
                    font.pixelSize: Deck.fontSizeSmall
                    color: Deck.muted
                    wrapMode: Text.WordWrap
                }
            }

            Flow {
                id: headerActionFlow
                property int _rev: 0
                onChildrenChanged: _rev++
                x: headerBox.wrapped ? 0 : Math.max(0, headerBox.width - width)
                y: headerBox.wrapped
                    ? (headerBox.hasTitleBlock ? headerTextCol.implicitHeight + Deck.space8 : 0)
                    : Math.max(0, Math.round((headerBox.rowMaxHeight - height) / 2))
                width: headerBox.wrapped ? headerBox.width : headerBox.inlineActionsWidth
                spacing: Deck.space8
            }
        }
    }
}
