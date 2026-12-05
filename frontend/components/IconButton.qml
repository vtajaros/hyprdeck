import QtQuick
import QtQuick.Controls.Basic
import "../theme"

Rectangle {
    id: root

    property string iconText: ""
    property string tooltipText: ""
    property string variant: "neutral" // "neutral" | "accent" | "danger" | "subtle"
    property bool circular: false
    property bool spinning: false
    property bool interactive: true
    property int iconPixelSize: 14
    readonly property bool isIconButton: true
    signal clicked()

    implicitWidth: 28
    implicitHeight: 28
    width: implicitWidth
    height: implicitHeight
    radius: root.circular ? Math.round(height / 2) : Math.max(4, Deck.radius - 2)
    border.width: root.variant === "subtle" ? 0 : 1
    clip: false

    opacity: root.enabled ? 1.0 : 0.4
    Behavior on opacity { NumberAnimation { duration: 100 } }

    activeFocusOnTab: root.interactive && root.enabled

    readonly property bool isHovered: mouseArea.containsMouse && root.enabled
    readonly property bool isPressed: root.interactive && mouseArea.pressed && root.enabled

    color: {
        if (root.variant === "accent") {
            if (isPressed) return Deck.alpha(Deck.accent, 0.38);
            if (isHovered) return Deck.alpha(Deck.accent, 0.25);
            return Deck.alpha(Deck.accent, 0.15);
        }
        if (root.variant === "danger") {
            if (isPressed) return Deck.alpha(Deck.critical, 0.38);
            if (isHovered) return Deck.alpha(Deck.critical, 0.25);
            return Deck.alpha(Deck.critical, 0.15);
        }
        if (root.variant === "subtle") {
            if (isPressed) return Deck.alpha(Deck.accent, 0.22);
            if (isHovered) return Deck.alpha(Deck.muted, 0.16);
            return "transparent";
        }
        if (isPressed) return Qt.darker(Deck.elevated, 1.25);
        if (isHovered) return Qt.lighter(Deck.elevated, 1.2);
        return Deck.elevated;
    }

    border.color: {
        if (root.variant === "subtle") return "transparent";
        if (root.activeFocus) {
            return (root.variant === "danger") ? Deck.critical : Deck.accent;
        }
        if (root.variant === "accent") {
            return isHovered ? Deck.accent : Deck.alpha(Deck.accent, 0.45);
        }
        if (root.variant === "danger") {
            return isHovered ? Deck.critical : Deck.alpha(Deck.critical, 0.45);
        }
        return isHovered ? Deck.alpha(Deck.muted, 0.5) : Deck.alpha(Deck.muted, 0.28);
    }

    readonly property color contentColor: {
        if (root.variant === "accent") return Deck.accent;
        if (root.variant === "danger") return Deck.critical;
        if (root.variant === "subtle") return isHovered ? Deck.fg : Deck.muted;
        return isHovered ? Deck.fg : Deck.alpha(Deck.fg, 0.9);
    }

    Behavior on color { ColorAnimation { duration: 100 } }
    Behavior on border.color { ColorAnimation { duration: 100 } }

    TextMetrics {
        id: tipMetrics
        font.family: Deck.fontFamily
        font.pixelSize: Deck.fontSizeSmall
        text: root.tooltipText
    }

    Text {
        id: iconTxt
        anchors.centerIn: parent
        text: root.iconText
        font.family: Deck.iconFontFamily
        font.pixelSize: root.iconPixelSize
        color: root.contentColor
        transformOrigin: Item.Center

        NumberAnimation on rotation {
            from: 0
            to: 360
            duration: 900
            loops: Animation.Infinite
            running: root.spinning && root.visible
        }
    }

    onSpinningChanged: {
        if (!root.spinning) {
            iconTxt.rotation = 0;
        }
    }

    Keys.onPressed: function(event) {
        if (!root.interactive || !root.enabled) return;
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
            root.clicked();
            event.accepted = true;
        }
    }

    MouseArea {
        id: mouseArea
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: root.interactive ? Qt.LeftButton : Qt.NoButton
        cursorShape: (root.interactive && root.enabled) ? Qt.PointingHandCursor : Qt.ArrowCursor
        enabled: root.enabled
        onClicked: {
            if (!root.interactive || !root.enabled) return;
            root.forceActiveFocus();
            root.clicked();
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
