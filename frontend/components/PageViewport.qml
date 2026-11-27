import QtQuick
import QtQuick.Controls.Basic
import "../theme"

Item {
    id: root

    property bool allowTwoColumns: false
    property string widthProfile: ""
    property real maxContentWidth: ResponsiveLogic.maxWidthForProfile(root.widthProfile)
    property alias header: headerSlot.data
    property alias contentItem: bodyCol
    property alias verticalFlickable: vFlick
    readonly property bool verticalScrollNeeded: vFlick.contentHeight > vFlick.height + 1
    default property alias content: bodyCol.data

    property string layoutClass: "expanded"
    readonly property bool layoutShort: ResponsiveLogic.isLayoutShort(root.height)
    readonly property int outerMargin: Deck.scaledSpace(Deck.space24, root.layoutClass, root.layoutShort)
    readonly property int sectionSpacing: Deck.scaledSpace(Deck.space12, root.layoutClass, root.layoutShort)
    readonly property int cardPadding: Deck.scaledSpace(Deck.space12, root.layoutClass, root.layoutShort)

    readonly property bool horizontalScrollNeeded: root.width > 0 && (root.width - root.outerMargin * 2) < Deck.minContentScrollWidth
    readonly property real innerWidth: Math.max(
        Deck.minContentScrollWidth,
        Math.min(Math.max(0, root.width - root.outerMargin * 2), root.maxContentWidth)
    )
    readonly property bool twoColumns: root.allowTwoColumns && root.innerWidth >= Deck.twoColumnMinInnerWidth
    readonly property int columnSpacing: Deck.space12
    readonly property real twoColumnCardWidth: root.twoColumns
        ? Math.floor((root.innerWidth - root.columnSpacing) / 2)
        : root.innerWidth

    function _updateLayoutClass() {
        var usable = Math.max(Deck.minContentScrollWidth, root.width - Deck.space24 * 2);
        var next = ResponsiveLogic.computeLayoutClass(usable, root.layoutClass);
        if (next !== root.layoutClass) {
            root.layoutClass = next;
        }
    }

    Component.onCompleted: _updateLayoutClass()
    onWidthChanged: _updateLayoutClass()

    Flickable {
        id: hFlick
        objectName: "horizontalSafetyScroller"
        anchors.fill: parent
        clip: true
        interactive: root.horizontalScrollNeeded
        boundsBehavior: Flickable.StopAtBounds
        contentWidth: Math.max(root.width, root.innerWidth + root.outerMargin * 2)
        contentHeight: root.height

        // Sticky header band spanning the full pane width so wheel scrolling over
        // the header or its side gutters scrolls the page without double-handling vFlick.
        Item {
            id: headerBand
            objectName: "pageViewportHeaderBand"
            x: 0
            y: 0
            width: hFlick.contentWidth
            height: headerSlot.height > 0
                ? (root.outerMargin + headerSlot.height + root.sectionSpacing)
                : root.outerMargin
            z: 2

            WheelHandler {
                target: null
                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                onWheel: function(event) {
                    ResponsiveLogic.scrollFlickableByWheel(vFlick, event);
                }
            }

            Item {
                id: headerWrap
                x: Math.max(root.outerMargin, Math.floor((headerBand.width - width) / 2))
                y: root.outerMargin
                width: root.innerWidth
                height: headerSlot.height

                Column {
                    id: headerSlot
                    anchors.left: parent.left
                    anchors.right: parent.right
                    spacing: root.sectionSpacing
                }
            }
        }

        // Full-width vertical scroller so side gutters, margins, and cards all scroll natively,
        // while keeping stage constrained and centered to innerWidth.
        Flickable {
            id: vFlick
            objectName: "verticalPageScroller"
            x: 0
            y: headerBand.height
            width: hFlick.contentWidth
            height: Math.max(0, hFlick.height - headerBand.height)
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            contentWidth: width
            contentHeight: bodyCol.implicitHeight + root.outerMargin

            ScrollBar.vertical: ScrollBar {
                id: vScrollBar
                visible: root.verticalScrollNeeded
                policy: root.verticalScrollNeeded ? ScrollBar.AlwaysOn : ScrollBar.AlwaysOff
                width: 10
                rightPadding: 2
                topPadding: 4
                bottomPadding: 4

                contentItem: Rectangle {
                    implicitWidth: 6
                    radius: 3
                    color: vScrollBar.pressed
                        ? Deck.accent
                        : (vScrollBar.hovered ? Deck.alpha(Deck.accent, 0.75) : Deck.alpha(Deck.muted, 0.38))
                }

                background: Rectangle {
                    implicitWidth: 10
                    color: "transparent"
                }
            }

            Item {
                id: stage
                objectName: "pageViewportStage"
                x: Math.max(root.outerMargin, Math.floor((vFlick.width - width) / 2))
                y: 0
                width: root.innerWidth
                height: bodyCol.implicitHeight

                Column {
                    id: bodyCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    spacing: root.sectionSpacing
                }
            }
        }
    }
}
