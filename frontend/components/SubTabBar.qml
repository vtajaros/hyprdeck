import QtQuick
import "../theme"

Rectangle {
    id: root

    property var tabs: [] // Array of { id: string, label: string }
    property string activeTab: ""
    readonly property bool allowSpread: true
    signal tabSelected(string tabId)

    FontMetrics {
        id: fm
        font.family: Deck.smallFontFamily
        font.pixelSize: Deck.fontSizeSmall
        font.weight: Font.DemiBold
    }

    readonly property int tabCount: (root.tabs && root.tabs.length) ? root.tabs.length : 0
    readonly property real innerW: Math.max(0, root.width - 8)
    readonly property real maxTabNaturalW: {
        var list = root.tabs || [];
        var maxW = 0;
        for (var i = 0; i < list.length; i++) {
            var item = list[i];
            var lbl = item && item.label ? String(item.label) : "";
            var w = Math.ceil(fm.advanceWidth(lbl)) + 20;
            if (w > maxW) maxW = w;
        }
        return maxW;
    }
    readonly property real equalTabW: root.tabCount > 0
        ? Math.floor((root.innerW - Math.max(0, root.tabCount - 1) * 4) / root.tabCount)
        : root.innerW
    readonly property bool singleRow: root.tabCount <= 1
        || (root.equalTabW >= root.maxTabNaturalW && root.equalTabW >= 48)

    implicitWidth: Math.max(120, root.tabCount * 96 + 8)
    implicitHeight: tabFlow.implicitHeight + 8
    width: parent ? parent.width : implicitWidth
    height: implicitHeight
    radius: Deck.radiusMedium
    color: Deck.surface
    border.width: 1
    border.color: Deck.alpha(Deck.muted, 0.18)

    Flow {
        id: tabFlow
        x: 4
        y: 4
        width: root.innerW
        spacing: 4

        Repeater {
            model: root.tabs

            Rectangle {
                id: tabRect
                required property var modelData
                readonly property string tabId: modelData && modelData.id ? String(modelData.id) : ""
                objectName: "subTab_" + tabId
                readonly property string tabLabel: modelData && modelData.label ? String(modelData.label) : ""
                readonly property bool selected: root.activeTab === tabRect.tabId
                readonly property real naturalW: Math.ceil(fm.advanceWidth(tabRect.tabLabel)) + 20

                width: root.singleRow
                    ? Math.max(1, root.equalTabW)
                    : Math.min(Math.max(1, root.innerW), Math.max(64, tabRect.naturalW))
                height: Math.max(28, Deck.fontSizeSmall + 16)
                radius: Deck.radiusSmall
                color: tabRect.selected
                    ? Deck.alpha(Deck.accent, 0.22)
                    : (tabMa.containsMouse ? Deck.alpha(Deck.muted, 0.14) : "transparent")
                border.width: tabRect.selected ? 1 : 0
                border.color: Deck.alpha(Deck.accent, 0.55)

                Behavior on color { ColorAnimation { duration: 110 } }

                Text {
                    objectName: "elideOk"
                    anchors.fill: parent
                    anchors.leftMargin: 6
                    anchors.rightMargin: 6
                    verticalAlignment: Text.AlignVCenter
                    horizontalAlignment: Text.AlignHCenter
                    text: tabRect.tabLabel
                    font.family: Deck.smallFontFamily
                    font.pixelSize: Deck.fontSizeSmall
                    font.weight: tabRect.selected ? Font.DemiBold : Font.Normal
                    color: tabRect.selected ? Deck.accent : Deck.fg
                    elide: Text.ElideRight
                }

                MouseArea {
                    id: tabMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.tabSelected(tabRect.tabId)
                }
            }
        }
    }
}
