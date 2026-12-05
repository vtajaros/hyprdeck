import QtQuick
import "../theme"

Item {
    id: root
    objectName: "pageHeader"

    property string icon: ""
    property string title: ""
    property string subtitle: ""
    property real spacing: Deck.space12
    default property alias actions: actionsFlow.data

    readonly property real iconOffset: root.icon.length > 0 ? (32 + 10) : 0

    TextMetrics {
        id: titleMetrics
        font.family: Deck.headingFontFamily
        font.pixelSize: Deck.fontSizeTitle
        font.weight: Font.Bold
        text: root.title
    }

    readonly property real actionsNaturalWidth: {
        var _trigger = actionsFlow._rev;
        var total = 0;
        var count = 0;
        var kids = actionsFlow.children;
        for (var i = 0; i < kids.length; i++) {
            var c = kids[i];
            if (c && c.visible && c.implicitWidth > 0) {
                if (count > 0) total += actionsFlow.spacing;
                total += c.implicitWidth;
                count++;
            }
        }
        return total;
    }

    readonly property bool hasActions: actionsNaturalWidth > 0
    readonly property bool wrapped: ResponsiveLogic.shouldWrapHeaderActions(
        root.width, titleMetrics.advanceWidth + root.iconOffset, root.actionsNaturalWidth, root.spacing
    )
    readonly property real inlineActionsWidth: (!root.wrapped && root.hasActions)
        ? Math.min(root.actionsNaturalWidth, root.width)
        : 0
    readonly property real _leftBlockHeight: Math.max(titleCol.implicitHeight, root.icon.length > 0 ? 32 : 0)
    readonly property real _rowMaxHeight: Math.max(_leftBlockHeight, actionsFlow.implicitHeight)

    width: parent ? parent.width : implicitWidth
    implicitWidth: Math.max(titleCol.implicitWidth + root.iconOffset + (hasActions ? root.spacing + actionsNaturalWidth : 0), 200)
    implicitHeight: root.wrapped
        ? (_leftBlockHeight + (root.hasActions ? Deck.space8 + actionsFlow.implicitHeight : 0))
        : root._rowMaxHeight
    height: implicitHeight

    Rectangle {
        id: iconBadge
        visible: root.icon.length > 0
        x: 0
        y: root.wrapped ? 0 : Math.max(0, Math.round((root._rowMaxHeight - height) / 2))
        width: 32
        height: 32
        radius: 8
        color: Deck.alpha(Deck.accent, 0.15)
        border.width: 1
        border.color: Deck.alpha(Deck.accent, 0.55)

        Text {
            anchors.centerIn: parent
            text: root.icon
            font.family: Deck.iconFontFamily
            font.pixelSize: 16
            color: Deck.accent
        }
    }

    Column {
        id: titleCol
        x: root.iconOffset
        y: root.wrapped
            ? Math.max(0, Math.round((root._leftBlockHeight - height) / 2))
            : Math.max(0, Math.round((root._rowMaxHeight - height) / 2))
        width: Math.max(0, (root.wrapped
            ? root.width
            : (root.width - root.inlineActionsWidth - (root.hasActions ? root.spacing : 0))) - root.iconOffset)
        spacing: 4

        Text {
            id: titleTxt
            width: parent.width
            text: root.title
            font.family: Deck.headingFontFamily
            font.pixelSize: Deck.fontSizeTitle
            font.weight: Font.Bold
            color: Deck.fg
            wrapMode: Text.WordWrap
        }

        Text {
            id: subtitleTxt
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
        id: actionsFlow
        property int _rev: 0
        onChildrenChanged: _rev++
        x: root.wrapped ? 0 : Math.max(0, root.width - width)
        y: root.wrapped
            ? (root._leftBlockHeight + Deck.space8)
            : Math.max(0, Math.round((root._rowMaxHeight - height) / 2))
        width: root.wrapped ? root.width : root.inlineActionsWidth
        spacing: Deck.space8
    }
}
