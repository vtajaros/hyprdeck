import QtQuick
import "../theme"

Rectangle {
    id: root

    property string title: ""
    property string description: ""
    property string badgeText: ""
    property color badgeColor: Deck.accent
    property color badgeBgColor: Deck.alpha(Deck.accent, 0.18)
    property bool badgeAsDot: false
    property bool highlighted: false
    property bool showCardChrome: true
    property bool showDivider: false
    property bool descriptionInTooltip: false
    property real cardPadding: Deck.space12
    property real minLabelWidth: 200
    property real labelColumnWidth: Deck.defaultLabelColumnWidth
    property bool groupControls: true
    property real controlsNaturalWidthOverride: -1
    default property alias controls: controlsFlow.data

    readonly property bool allowSpread: !root.groupControls
    readonly property bool stacked: inner.stacked
    readonly property real contentInnerWidth: inner.width
    readonly property real controlsColWidth: inner.controlsColWidth
    readonly property real inlineControlsBudget: Math.max(0, inner.width - root.tooltipLeftNaturalWidth - Deck.space12)

    TextMetrics {
        id: labelMetrics
        font.family: Deck.fontFamily
        font.pixelSize: Deck.fontSize
        font.weight: Font.DemiBold
        text: root.title
    }

    TextMetrics {
        id: badgeMetrics
        font.family: Deck.fontFamily
        font.pixelSize: 10
        text: root.badgeText
    }

    readonly property real tooltipLeftNaturalWidth: {
        var w = root.title.length > 0 ? (Math.ceil(labelMetrics.advanceWidth) + 2) : 0;
        if (root.description.length > 0) {
            w += (w > 0 ? 4 : 0) + 28;
        }
        if (root.badgeText.length > 0) {
            w += (w > 0 ? 6 : 0) + (root.badgeAsDot ? 8 : (Math.ceil(badgeMetrics.advanceWidth) + 10));
        }
        return w;
    }

    width: parent ? parent.width : implicitWidth
    implicitHeight: visible ? (inner.implicitHeight + root.cardPadding * 2) : 0
    height: implicitHeight
    radius: root.showCardChrome ? Deck.radiusMedium : (root.highlighted ? Deck.radiusSmall : 0)
    color: root.showCardChrome
        ? (root.highlighted ? Deck.alpha(Deck.accent, 0.08) : Deck.surface)
        : (root.highlighted ? Deck.alpha(Deck.accent, 0.08) : "transparent")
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

        readonly property bool stacked: root.descriptionInTooltip
            ? ((root.tooltipLeftNaturalWidth + Deck.space12 + inner.controlsNaturalWidth) > inner.width)
            : ResponsiveLogic.shouldStackSettingRow(
                inner.width, root.minLabelWidth, inner.controlsNaturalWidth, Deck.space12
            )
        readonly property real controlsColWidth: stacked
            ? inner.width
            : Math.min(
                root.descriptionInTooltip ? inner.measuredControlsWidth : inner.controlsNaturalWidth,
                Math.max(0, inner.width)
            )
        readonly property real maxLeftWidth: Math.max(0, inner.width - controlsColWidth - Deck.space12)
        readonly property real headerBlockHeight: root.descriptionInTooltip ? tooltipLeftFlow.implicitHeight : leftCol.implicitHeight
        readonly property real inlineRowHeight: Math.max(headerBlockHeight, controlsFlow.implicitHeight)

        implicitHeight: stacked
            ? (headerBlockHeight + Deck.space8 + controlsFlow.implicitHeight)
            : inlineRowHeight
        height: implicitHeight

        // Compact inline left block when descriptionInTooltip is enabled: Title + [ⓘ] + optional badge
        Flow {
            id: tooltipLeftFlow
            visible: root.descriptionInTooltip
            x: 0
            y: inner.stacked ? 0 : Math.max(0, Math.round((inner.inlineRowHeight - height) / 2))
            width: inner.stacked
                ? inner.width
                : (root.groupControls
                    ? Math.min(root.labelColumnWidth, inner.maxLeftWidth)
                    : Math.min(root.tooltipLeftNaturalWidth, inner.maxLeftWidth))
            spacing: 4

            Text {
                objectName: "elideOk"
                visible: root.title.length > 0
                width: Math.min(Math.ceil(labelMetrics.advanceWidth) + 2, Math.max(40, tooltipLeftFlow.width))
                height: 28
                verticalAlignment: Text.AlignVCenter
                text: root.title
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSize
                font.weight: Font.DemiBold
                color: Deck.fg
                elide: Text.ElideRight
            }

            IconButton {
                visible: root.description.length > 0
                iconText: "󰋼"
                tooltipText: root.description
                variant: "subtle"
                interactive: false
                iconPixelSize: 14
            }

            Item {
                visible: root.badgeText.length > 0 && !root.badgeAsDot
                width: tipBadgePill.width
                height: 28

                Rectangle {
                    id: tipBadgePill
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.ceil(badgeMetrics.advanceWidth) + 10
                    height: 20
                    radius: 4
                    color: root.badgeBgColor

                    Text {
                        anchors.centerIn: parent
                        text: root.badgeText
                        font.family: Deck.fontFamily
                        font.pixelSize: 10
                        color: root.badgeColor
                    }
                }
            }

            Item {
                visible: root.badgeText.length > 0 && root.badgeAsDot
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

        Column {
            id: leftCol
            visible: !root.descriptionInTooltip
            x: 0
            y: inner.stacked ? 0 : Math.max(0, Math.round((inner.inlineRowHeight - height) / 2))
            width: inner.stacked
                ? inner.width
                : (root.groupControls
                    ? Math.min(root.labelColumnWidth, inner.maxLeftWidth)
                    : inner.maxLeftWidth)
            spacing: 3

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
                        font.family: Deck.smallFontFamily
                        font.pixelSize: 10
                        color: root.badgeColor
                    }
                }
            }

            Text {
                visible: root.description.length > 0
                width: parent.width
                text: root.description
                font.family: Deck.smallFontFamily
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
                    ? (tooltipLeftFlow.visible ? tooltipLeftFlow.width : leftCol.width) + Deck.space12
                    : Math.max(0, inner.width - width))
            y: inner.stacked
                ? (inner.headerBlockHeight + Deck.space8)
                : Math.max(0, Math.round((inner.inlineRowHeight - height) / 2))
            width: inner.controlsColWidth
            spacing: Deck.space8
        }
    }
}
