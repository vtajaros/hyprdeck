import QtQuick
import "../theme"

Rectangle {
    id: root

    property string title: ""
    property string titleIcon: ""
    property string subtitle: ""
    property string detailText: ""
    // Array of badge objects: { text, textColor?, bgColor?, borderColor? } or strings
    property var badges: []
    property bool inlineBadges: false
    property bool highlighted: false
    property bool nested: false
    property real cardPadding: Deck.space12
    property real minInfoWidth: 210
    property bool groupActions: true
    property real infoColumnWidth: Deck.defaultDeviceInfoColumnWidth
    property alias actions: actionsFlow.data
    property alias extraContent: extraSlot.data

    TextMetrics {
        id: titleMetrics
        font.family: Deck.headingFontFamily
        font.pixelSize: Deck.fontSize
        font.weight: Font.DemiBold
        text: root.title
    }

    readonly property bool allowSpread: !root.groupActions
    readonly property real naturalInfoWidth: titleMetrics.advanceWidth

    width: parent ? parent.width : implicitWidth
    implicitHeight: innerBox.implicitHeight + (root.cardPadding * 2)
    height: implicitHeight
    radius: Deck.radiusMedium
    color: root.highlighted
        ? Deck.alpha(Deck.accent, root.nested ? 0.08 : 0.06)
        : (root.nested ? Deck.alpha(Deck.bg, 0.35) : Deck.surface)
    border.width: 1
    border.color: root.highlighted ? Deck.accent : Deck.alpha(Deck.muted, 0.18)

    Item {
        id: innerBox
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: root.cardPadding
        anchors.rightMargin: root.cardPadding
        // Vertically centre content when the card is forced taller than its natural height
        y: Math.max(root.cardPadding, Math.round((root.height - innerBox.implicitHeight) / 2))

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
        readonly property bool actionsWrapped: ResponsiveLogic.shouldWrapDeviceActions(
            innerBox.width, root.minInfoWidth, innerBox.actionsNaturalWidth, Deck.space12
        )
        readonly property real inlineActionsWidth: (!actionsWrapped && hasActions)
            ? Math.min(actionsNaturalWidth, innerBox.width)
            : 0
        readonly property real maxInfoWidth: Math.max(0, innerBox.width - innerBox.inlineActionsWidth - (innerBox.hasActions ? Deck.space12 : 0))
        readonly property real headerHeight: actionsWrapped
            ? (infoCol.implicitHeight + (hasActions ? Deck.space8 + actionsFlow.implicitHeight : 0))
            : Math.max(infoCol.implicitHeight, actionsFlow.implicitHeight)
        readonly property bool hasExtra: {
            var _trigger = extraSlot._rev;
            var kids = extraSlot.children;
            for (var i = 0; i < kids.length; i++) {
                if (kids[i] && kids[i].visible) return true;
            }
            return false;
        }

        implicitHeight: headerHeight + (hasExtra ? Deck.space8 + extraSlot.implicitHeight : 0)
        height: implicitHeight

        Column {
            id: infoCol
            x: 0
            y: innerBox.actionsWrapped
                ? 0
                : Math.max(0, Math.round((innerBox.headerHeight - infoCol.implicitHeight) / 2))
            width: (innerBox.actionsWrapped || !innerBox.hasActions)
                ? innerBox.width
                : (root.groupActions
                    ? Math.min(innerBox.maxInfoWidth, Math.max(root.infoColumnWidth, Math.ceil(root.naturalInfoWidth) + 2))
                    : innerBox.maxInfoWidth)
            spacing: Deck.space4

            Flow {
                visible: root.inlineBadges && (root.title.length > 0 || root.titleIcon.length > 0 || (root.badges || []).length > 0)
                width: parent.width
                spacing: 6

                Text {
                    id: inlineTitleIcon
                    visible: root.titleIcon.length > 0
                    height: 20
                    verticalAlignment: Text.AlignVCenter
                    text: root.titleIcon
                    font.family: Deck.iconFontFamily
                    font.pixelSize: Deck.fontSize
                    color: root.highlighted ? Deck.accent : Deck.muted
                }

                Text {
                    objectName: "elideOk"
                    visible: root.title.length > 0
                    width: Math.min(Math.ceil(titleMetrics.advanceWidth) + 2, Math.max(40, infoCol.width - (inlineTitleIcon.visible ? (inlineTitleIcon.implicitWidth + 6) : 0)))
                    height: 20
                    verticalAlignment: Text.AlignVCenter
                    text: root.title
                    font.family: Deck.headingFontFamily
                    font.pixelSize: Deck.fontSize
                    font.weight: Font.DemiBold
                    color: Deck.fg
                    elide: Text.ElideRight
                }

                Repeater {
                    model: root.inlineBadges ? (root.badges || []) : []

                    Rectangle {
                        id: inlineBadgePill
                        required property var modelData
                        readonly property string bText: (typeof modelData === "string")
                            ? modelData
                            : String(modelData && modelData.text ? modelData.text : "")
                        readonly property color bFg: (modelData && modelData.textColor !== undefined)
                            ? modelData.textColor
                            : Deck.fg
                        readonly property color bBg: (modelData && modelData.bgColor !== undefined)
                            ? modelData.bgColor
                            : Deck.elevated
                        readonly property color bBorder: (modelData && modelData.borderColor !== undefined)
                            ? modelData.borderColor
                            : Deck.alpha(Deck.muted, 0.25)

                        TextMetrics {
                            id: inlineBadgeMetrics
                            font.family: Deck.smallFontFamily
                            font.pixelSize: Deck.fontSizeSmall
                            font.weight: Font.Medium
                            text: inlineBadgePill.bText
                        }

                        visible: bText.length > 0
                        width: Math.min(Math.ceil(inlineBadgeMetrics.advanceWidth) + 14, Math.max(28, infoCol.width))
                        height: 20
                        radius: Deck.radiusSmall
                        color: bBg
                        border.width: 1
                        border.color: bBorder

                        Text {
                            objectName: "elideOk"
                            anchors.fill: parent
                            anchors.leftMargin: 7
                            anchors.rightMargin: 7
                            verticalAlignment: Text.AlignVCenter
                            text: inlineBadgePill.bText
                            font.family: Deck.smallFontFamily
                            font.pixelSize: Deck.fontSizeSmall
                            font.weight: Font.Medium
                            color: inlineBadgePill.bFg
                            elide: Text.ElideRight
                        }
                    }
                }
            }

            Text {
                visible: !root.inlineBadges && root.title.length > 0
                width: parent.width
                text: root.title
                font.family: Deck.headingFontFamily
                font.pixelSize: Deck.fontSize
                font.weight: Font.DemiBold
                color: Deck.fg
                wrapMode: Text.WordWrap
            }

            Flow {
                visible: !root.inlineBadges && (root.badges || []).length > 0
                width: parent.width
                spacing: 6

                Repeater {
                    model: !root.inlineBadges ? (root.badges || []) : []

                    Rectangle {
                        id: badgePill
                        required property var modelData
                        readonly property string bText: (typeof modelData === "string")
                            ? modelData
                            : String(modelData && modelData.text ? modelData.text : "")
                        readonly property color bFg: (modelData && modelData.textColor !== undefined)
                            ? modelData.textColor
                            : Deck.fg
                        readonly property color bBg: (modelData && modelData.bgColor !== undefined)
                            ? modelData.bgColor
                            : Deck.elevated
                        readonly property color bBorder: (modelData && modelData.borderColor !== undefined)
                            ? modelData.borderColor
                            : Deck.alpha(Deck.muted, 0.25)

                        TextMetrics {
                            id: badgeMetrics
                            font.family: Deck.smallFontFamily
                            font.pixelSize: Deck.fontSizeSmall
                            font.weight: Font.Medium
                            text: badgePill.bText
                        }

                        visible: bText.length > 0
                        width: Math.min(Math.ceil(badgeMetrics.advanceWidth) + 14, Math.max(28, infoCol.width))
                        height: 20
                        radius: Deck.radiusSmall
                        color: bBg
                        border.width: 1
                        border.color: bBorder

                        Text {
                            id: badgeTxt
                            objectName: "elideOk"
                            anchors.fill: parent
                            anchors.leftMargin: 7
                            anchors.rightMargin: 7
                            verticalAlignment: Text.AlignVCenter
                            text: badgePill.bText
                            font.family: Deck.smallFontFamily
                            font.pixelSize: Deck.fontSizeSmall
                            font.weight: Font.Medium
                            color: badgePill.bFg
                            elide: Text.ElideRight
                        }
                    }
                }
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

            Text {
                objectName: "elideOk"
                visible: root.detailText.length > 0
                width: parent.width
                text: root.detailText
                font.family: Deck.smallFontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.alpha(Deck.muted, 0.85)
                elide: Text.ElideRight
            }
        }

        Flow {
            id: actionsFlow
            property int _rev: 0
            onChildrenChanged: _rev++
            x: innerBox.actionsWrapped
                ? 0
                : (root.groupActions
                    ? (infoCol.width + Deck.space12)
                    : Math.max(0, innerBox.width - width))
            y: innerBox.actionsWrapped
                ? (infoCol.implicitHeight + Deck.space8)
                : Math.max(0, Math.round((innerBox.headerHeight - actionsFlow.implicitHeight) / 2))
            width: innerBox.actionsWrapped ? innerBox.width : innerBox.inlineActionsWidth
            spacing: Deck.space8
        }

        Column {
            id: extraSlot
            property int _rev: 0
            onChildrenChanged: _rev++
            x: 0
            y: innerBox.headerHeight + Deck.space8
            width: innerBox.width
            spacing: Deck.space8
        }
    }
}
