pragma ComponentBehavior: Bound
import QtQuick
import "../theme"
import "../shared_components"
import "../components"
import "../services"
import "../components/GlobalSearchIndex.js" as GlobalSearchIndex

Item {
    id: root

    property string query: ""
    signal openResult(string pageId, string subTab)

    readonly property var results: GlobalSearchIndex.searchAll(root.query, SettingsService.options)
    readonly property var pageMatches: results.pages || []
    readonly property var optionMatches: results.options || []
    readonly property int totalCount: pageMatches.length + optionMatches.length

    PageViewport {
        id: viewport
        anchors.fill: parent
        widthProfile: "list"

        header: PageHeader {
            icon: "󰍉"
            title: "Search Results"
            subtitle: root.totalCount > 0
                ? (root.totalCount + " match" + (root.totalCount === 1 ? "" : "es") + " for \"" + root.query.trim() + "\"")
                : ("No settings match \"" + root.query.trim() + "\"")
        }

        EmptyState {
            visible: root.totalCount === 0
            width: viewport.innerWidth
            height: 220
            icon: "󰍉"
            title: "No matching settings"
            message: "Try searching by page or topic (e.g., wifi, hotspot, display, password, avatar, sleep, shortcuts, borders)."
        }

        SectionCard {
            visible: root.pageMatches.length > 0
            width: viewport.innerWidth
            title: "Pages & Sections"
            subtitle: "Jump directly to a settings page or sub-tab."
            spacing: Deck.space8

            Repeater {
                model: root.pageMatches
                delegate: Rectangle {
                    id: pageHitCard
                    required property var modelData
                    width: parent ? parent.width : 0
                    height: Math.max(54, hitRow.implicitHeight + Deck.space16)
                    radius: Deck.radiusSmall
                    color: hitMouse.containsMouse ? Deck.alpha(Deck.accent, 0.14) : Deck.elevated
                    border.width: 1
                    border.color: hitMouse.containsMouse ? Deck.alpha(Deck.accent, 0.55) : Deck.alpha(Deck.muted, 0.18)

                    Row {
                        id: hitRow
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: Deck.space12
                        anchors.rightMargin: Deck.space12
                        spacing: Deck.space12

                        Rectangle {
                            width: 34
                            height: 34
                            radius: 8
                            anchors.verticalCenter: parent.verticalCenter
                            color: Deck.alpha(Deck.accent, 0.16)

                            Text {
                                anchors.centerIn: parent
                                text: String(pageHitCard.modelData.icon || "")
                                font.family: Deck.iconFontFamily
                                font.pixelSize: 16
                                color: Deck.accent
                            }
                        }

                        Column {
                            width: Math.max(0, hitRow.width - 34 - 24 - Deck.space12 * 2)
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 2

                            Row {
                                width: parent.width
                                spacing: Deck.space8

                                Text {
                                    text: String(pageHitCard.modelData.title || "")
                                    font.family: Deck.fontFamily
                                    font.pixelSize: Deck.fontSize
                                    font.weight: Font.DemiBold
                                    color: Deck.fg
                                    elide: Text.ElideRight
                                }

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "· " + String(pageHitCard.modelData.section || "")
                                    font.family: Deck.smallFontFamily
                                    font.pixelSize: Deck.fontSizeSmall
                                    color: Deck.muted
                                }
                            }

                            Text {
                                width: parent.width
                                text: String(pageHitCard.modelData.subtitle || "")
                                font.family: Deck.smallFontFamily
                                font.pixelSize: Deck.fontSizeSmall
                                color: Deck.muted
                                wrapMode: Text.WordWrap
                            }
                        }

                        Text {
                            width: 16
                            anchors.verticalCenter: parent.verticalCenter
                            text: "󰅂"
                            font.family: Deck.iconFontFamily
                            font.pixelSize: 16
                            color: hitMouse.containsMouse ? Deck.accent : Deck.muted
                        }
                    }

                    MouseArea {
                        id: hitMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.openResult(
                            String(pageHitCard.modelData.pageId || "appearance"),
                            String(pageHitCard.modelData.subTab || "")
                        )
                    }
                }
            }
        }

        SectionCard {
            visible: root.optionMatches.length > 0
            width: viewport.innerWidth
            title: "Hyprland Options"
            subtitle: "Edit matching Appearance & Desktop Behavior options inline."
            spacing: Deck.space8

            Repeater {
                model: root.optionMatches
                delegate: SettingRow {
                    id: optRow
                    required property var modelData
                    width: parent ? parent.width : 0
                    option: optRow.modelData
                    currentValue: SettingsService.effectiveValue(optRow.modelData)
                    modified: SettingsService.isOptionModified(optRow.modelData)
                    hasOverride: SettingsService.hasOverride(optRow.modelData)
                    enabled: !SettingsService.busy
                    onValueEdited: function(optId, nextVal) {
                        SettingsService.setDraft(optId, nextVal);
                    }
                    onResetRequested: function(optId) {
                        SettingsService.markReset(optId);
                    }
                }
            }
        }
    }
}
