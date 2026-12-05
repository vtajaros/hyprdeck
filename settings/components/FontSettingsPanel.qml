import QtQuick
import "../theme"
import "../shared_components"

Column {
    id: root

    signal chooseFontRequested(string roleId)

    width: parent ? parent.width : 600
    spacing: Deck.space12

    component FontRoleRow: ControlRow {
        id: roleRow
        property string roleId: "general"
        property string familyValue: Deck.defaultFontFamily
        property int sizeValue: 13
        property bool boldSample: false

        width: parent.width
        showCardChrome: false
        cardPadding: 0
        labelColumnWidth: 220
        minLabelWidth: 150
        groupControls: false
        controlsNaturalWidthOverride: 270

        Row {
            spacing: Deck.space8

            Rectangle {
                readonly property real budget: Math.min(270, roleRow.stacked ? roleRow.contentInnerWidth : roleRow.inlineControlsBudget)
                width: Math.min(168, Math.max(72, budget - chooseBtn.implicitWidth - Deck.space8))
                height: 28
                radius: Deck.radiusSmall
                color: Deck.bg
                border.width: 1
                border.color: Deck.alpha(Deck.muted, 0.28)

                Text {
                    objectName: "elideOk"
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    verticalAlignment: Text.AlignVCenter
                    horizontalAlignment: Text.AlignHCenter
                    text: roleRow.familyValue + " " + roleRow.sizeValue + "px"
                    font.family: roleRow.familyValue
                    font.pixelSize: Deck.fontSizeSmall
                    font.weight: roleRow.boldSample ? Font.DemiBold : Font.Normal
                    color: Deck.fg
                    elide: Text.ElideRight
                }
            }

            ActionButton {
                id: chooseBtn
                text: "Choose..."
                compact: true
                onClicked: root.chooseFontRequested(roleRow.roleId)
            }
        }
    }

    // 1. KDE-style Per-Role Fonts Card
    SectionCard {
        width: root.width
        cardPadding: Deck.space16
        spacing: Deck.space8
        title: "Interface Fonts"
        subtitle: "Customize font family and size per UI role. Click Choose to browse installed fonts."

        headerAction: ActionButton {
            text: "Adjust All Fonts..."
            compact: true
            onClicked: root.chooseFontRequested("all")
        }

        FontRoleRow {
            roleId: "general"
            title: "General"
            description: "Body text, sidebar items, and option labels"
            familyValue: Deck.fontFamily
            sizeValue: Deck.baseFontSize
        }

        Rectangle {
            width: parent.width
            height: 1
            color: Deck.alpha(Deck.muted, 0.14)
        }

        FontRoleRow {
            roleId: "heading"
            title: "Headings"
            description: "Page headers, section titles, and dialogs"
            familyValue: Deck.headingFontFamily
            sizeValue: Deck.headingFontSize
            boldSample: true
        }

        Rectangle {
            width: parent.width
            height: 1
            color: Deck.alpha(Deck.muted, 0.14)
        }

        FontRoleRow {
            roleId: "small"
            title: "Small"
            description: "Subtitles, hints, tab labels, and buttons"
            familyValue: Deck.smallFontFamily
            sizeValue: Deck.smallFontSize
        }

        Rectangle {
            width: parent.width
            height: 1
            color: Deck.alpha(Deck.muted, 0.14)
        }

        FontRoleRow {
            roleId: "mono"
            title: "Fixed Width"
            description: "Numeric readouts, keycaps, and code values"
            familyValue: Deck.monoFontFamily
            sizeValue: Deck.monoFontSize
        }
    }

    // 2. Live Preview of All 4 Roles
    SectionCard {
        width: root.width
        cardPadding: Deck.space16
        spacing: Deck.space8
        title: "Live Preview"
        subtitle: "How your heading, general, small, and fixed-width fonts work together."

        Rectangle {
            width: parent.width
            height: previewCol.implicitHeight + Deck.space16 * 2
            radius: Deck.radiusSmall
            color: Deck.bg
            border.width: 1
            border.color: Deck.alpha(Deck.muted, 0.2)

            Column {
                id: previewCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Deck.space16
                spacing: Deck.space8

                Text {
                    width: parent.width
                    text: "HyprDeck Settings"
                    font.family: Deck.headingFontFamily
                    font.pixelSize: Deck.fontSizeTitle
                    font.weight: Font.Bold
                    color: Deck.fg
                    wrapMode: Text.WordWrap
                }

                Text {
                    width: parent.width
                    text: "Window appearance, shell bars, and input devices."
                    font.family: Deck.fontFamily
                    font.pixelSize: Deck.fontSize
                    color: Deck.fg
                    wrapMode: Text.WordWrap
                }

                Flow {
                    width: parent.width
                    spacing: Deck.space8
                    readonly property bool allowSpread: true

                    Text {
                        text: "Icons stay crisp via Nerd Font fallback:"
                        font.family: Deck.smallFontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        color: Deck.muted
                    }

                    Text {
                        text: "󰃟  󰌌  󰕾  󰂯  󰖩  󰏘  󰁹"
                        font.family: Deck.iconFontFamily
                        font.pixelSize: Deck.fontSizeMedium
                        color: Deck.accent
                    }
                }

                Text {
                    width: parent.width
                    text: "1920x1200@60.00  ·  gaps_in = 8  ·  SUPER + F1"
                    font.family: Deck.monoFontFamily
                    font.pixelSize: Deck.monoFontSize
                    color: Deck.accent
                    wrapMode: Text.WordWrap
                }
            }
        }
    }
}
