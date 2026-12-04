import QtQuick
import "../theme"

Item {
    id: root

    property string mode: "corners" // "edges" | "clipboard" | "corners"
    property string value: ""
    signal selected(string nextValue)

    readonly property var zones: {
        if (mode === "edges") {
            return [
                { id: "top",    x: 24,  y: 5,  w: 104, h: 14, r: 4 },
                { id: "bottom", x: 24,  y: 67, w: 104, h: 14, r: 4 },
                { id: "left",   x: 5,   y: 18, w: 14,  h: 50, r: 4 },
                { id: "right",  x: 133, y: 18, w: 14,  h: 50, r: 4 }
            ];
        }
        if (mode === "clipboard" || mode === "drawer") {
            return [
                { id: "top-center",    x: 55,  y: 5,  w: 42, h: 14, r: 4 },
                { id: "bottom-left",   x: 18,  y: 67, w: 34, h: 14, r: 4 },
                { id: "bottom-center", x: 59,  y: 67, w: 34, h: 14, r: 4 },
                { id: "bottom-right",  x: 100, y: 67, w: 34, h: 14, r: 4 },
                { id: "left-center",   x: 5,   y: 24, w: 14, h: 38, r: 4 },
                { id: "right-center",  x: 133, y: 24, w: 14, h: 38, r: 4 }
            ];
        }
        return [
            { id: "top-left",      x: 6,   y: 6,  w: 42, h: 16, r: 4 },
            { id: "top-center",    x: 55,  y: 6,  w: 42, h: 16, r: 4 },
            { id: "top-right",     x: 104, y: 6,  w: 42, h: 16, r: 4 },
            { id: "bottom-left",   x: 6,   y: 64, w: 42, h: 16, r: 4 },
            { id: "bottom-center", x: 55,  y: 64, w: 42, h: 16, r: 4 },
            { id: "bottom-right",  x: 104, y: 64, w: 42, h: 16, r: 4 }
        ];
    }

    implicitWidth: 152
    implicitHeight: 86
    width: implicitWidth
    height: implicitHeight

    Rectangle {
        id: monitorFrame
        anchors.fill: parent
        radius: 8
        color: Deck.bg
        border.width: 1
        border.color: Deck.alpha(Deck.muted, 0.34)

        // Subtle inner desktop inset guide
        Rectangle {
            anchors.fill: parent
            anchors.margins: 22
            radius: 4
            color: Deck.alpha(Deck.surface, 0.55)
            border.width: 1
            border.color: Deck.alpha(Deck.muted, 0.14)
        }

        // Current placement label in the center
        Text {
            anchors.centerIn: parent
            width: parent.width - 48
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            text: root.value
            font.family: Deck.fontFamily
            font.pixelSize: 10
            font.weight: Font.Medium
            color: Deck.muted
        }

        Repeater {
            model: root.zones

            Rectangle {
                id: zoneRect
                required property var modelData
                readonly property bool isActive: root.value === String(modelData.id)

                x: modelData.x
                y: modelData.y
                width: modelData.w
                height: modelData.h
                radius: modelData.r
                color: isActive
                    ? Deck.accent
                    : (zoneMa.containsMouse ? Deck.alpha(Deck.accent, 0.30) : Deck.elevated)
                border.width: 1
                border.color: isActive
                    ? Deck.accent
                    : (zoneMa.containsMouse ? Deck.alpha(Deck.accent, 0.75) : Deck.alpha(Deck.muted, 0.32))

                Behavior on color { ColorAnimation { duration: 110 } }
                Behavior on border.color { ColorAnimation { duration: 110 } }

                Rectangle {
                    anchors.centerIn: parent
                    visible: zoneRect.width >= 24 && zoneRect.height >= 12
                    width: Math.min(18, zoneRect.width - 14)
                    height: 3
                    radius: 1.5
                    color: zoneRect.isActive ? Deck.bg : Deck.alpha(Deck.muted, 0.45)
                }

                MouseArea {
                    id: zoneMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.selected(String(zoneRect.modelData.id))
                }
            }
        }
    }
}
