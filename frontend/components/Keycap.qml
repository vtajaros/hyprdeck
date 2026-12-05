import QtQuick
import "../theme"

Rectangle {
    id: root

    property string text: ""
    property bool active: false
    readonly property bool isModifier: ["SUPER", "SHIFT", "CTRL", "ALT", "MOD2", "MOD3", "MOD5"].indexOf(text.toUpperCase()) !== -1

    implicitWidth: Math.min(280, Math.max(26, label.implicitWidth + 14))
    implicitHeight: 24
    radius: 5
    color: active
        ? Deck.alpha(Deck.accent, 0.30)
        : (isModifier ? Deck.alpha(Deck.accent, 0.18) : Deck.alpha(Deck.accent, 0.10))

    border.width: 1
    border.color: active
        ? Deck.accent
        : (isModifier ? Deck.alpha(Deck.accent, 0.48) : Deck.alpha(Deck.accent, 0.32))

    Text {
        id: label
        objectName: "elideOk"
        anchors.centerIn: parent
        width: Math.min(parent.width - 8, implicitWidth)
        text: root.text
        font.family: Deck.monoFontFamily
        font.pixelSize: Deck.monoFontSize
        font.weight: Font.DemiBold
        color: Deck.accent
        elide: Text.ElideRight
        horizontalAlignment: Text.AlignHCenter
    }
}
