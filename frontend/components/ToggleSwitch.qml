import QtQuick
import QtQuick.Controls.Basic
import "../theme"

Item {
    id: root

    property string label: ""
    property string labelFontFamily: Deck.fontFamily
    property int labelPixelSize: Deck.fontSizeSmall
    property bool checked: false
    property string tooltipText: ""
    signal toggled()

    implicitWidth: row.implicitWidth
    implicitHeight: 28
    width: implicitWidth
    height: implicitHeight
    opacity: root.enabled ? 1.0 : 0.45
    activeFocusOnTab: root.enabled

    Behavior on opacity { NumberAnimation { duration: 100 } }

    TextMetrics {
        id: tipMetrics
        font.family: Deck.fontFamily
        font.pixelSize: Deck.fontSizeSmall
        text: root.tooltipText
    }

    Row {
        id: row
        height: 28
        spacing: Deck.space8

        Text {
            visible: root.label.length > 0
            anchors.verticalCenter: parent.verticalCenter
            text: root.label
            font.family: root.labelFontFamily
            font.pixelSize: root.labelPixelSize
            font.weight: Font.DemiBold
            color: root.checked ? Deck.fg : Deck.muted
        }

        Rectangle {
            id: pill
            anchors.verticalCenter: parent.verticalCenter
            width: 44
            height: 24
            radius: 12
            color: root.checked ? Deck.accent : Deck.elevated
            border.width: 1
            border.color: root.activeFocus
                ? Deck.accent
                : (root.checked ? Deck.accent : Deck.alpha(Deck.muted, 0.4))
            Behavior on color { ColorAnimation { duration: 110 } }

            Rectangle {
                width: 18
                height: 18
                radius: 9
                anchors.verticalCenter: parent.verticalCenter
                x: root.checked ? parent.width - width - 3 : 3
                color: root.checked ? Deck.contrastOn(Deck.accent) : Deck.fg
                Behavior on x { NumberAnimation { duration: 110 } }
                Behavior on color { ColorAnimation { duration: 110 } }
            }
        }
    }

    Keys.onPressed: function(event) {
        if (!root.enabled) return;
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
            root.toggled();
            event.accepted = true;
        }
    }

    MouseArea {
        id: mouseArea
        anchors.fill: parent
        hoverEnabled: true
        enabled: root.enabled
        cursorShape: root.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: {
            root.forceActiveFocus();
            root.toggled();
        }
    }

    ToolTip {
        id: tip
        visible: mouseArea.containsMouse && root.tooltipText.length > 0
        delay: 180
        text: root.tooltipText

        background: Rectangle {
            color: Deck.elevated
            radius: Deck.radiusSmall
            border.width: 1
            border.color: Deck.alpha(Deck.accent, 0.45)
        }

        contentItem: Text {
            width: Math.min(Math.ceil(tipMetrics.advanceWidth) + 2, 260)
            text: tip.text
            font.family: Deck.fontFamily
            font.pixelSize: Deck.fontSizeSmall
            color: Deck.fg
            wrapMode: Text.WordWrap
        }
    }
}
