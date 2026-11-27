import QtQuick
import "../theme"
import "../shared_components"
import "../components"
import "../services"

Item {
    id: root

    ThemesControlLogic {
        id: themesLogic
    }

    property bool showAllIcons: false
    property bool showAllCursors: false
    property bool expandConflicts: false

    PageViewport {
        id: viewport
        anchors.fill: parent
        widthProfile: "form"

        header: PageHeader {
            title: "Themes"
            subtitle: "Wallpaper, GTK, icons, cursor, Qt6ct, and consistency checks."

            ActionButton {
                text: "Revert to previous"
                compact: true
                visible: ThemesService.hasSessionChanges
                enabled: !ThemesService.busy
                onClicked: ThemesService.revertToPrevious()
            }

            ActionButton {
                text: ThemesService.busy ? "Applying..." : "Refresh"
                compact: true
                enabled: !ThemesService.busy
                onClicked: ThemesService.reload(false)
            }
        }

        // Error banner
        Rectangle {
            visible: ThemesService.error.length > 0
            width: viewport.innerWidth
            height: errTxt.implicitHeight + 16
            radius: Deck.radiusSmall
            color: Deck.alpha(Deck.critical, 0.14)
            border.width: 1
            border.color: Deck.alpha(Deck.critical, 0.5)

            Text {
                id: errTxt
                anchors.fill: parent
                anchors.margins: 8
                text: ThemesService.error
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.critical
                wrapMode: Text.WordWrap
            }
        }

        // Warning / status banner
        Rectangle {
            visible: ThemesService.warningMessage.length > 0
            width: viewport.innerWidth
            height: warnMsgTxt.implicitHeight + 16
            radius: Deck.radiusSmall
            color: Deck.alpha(Deck.warning, 0.14)
            border.width: 1
            border.color: Deck.alpha(Deck.warning, 0.5)

            Text {
                id: warnMsgTxt
                anchors.fill: parent
                anchors.margins: 8
                text: ThemesService.warningMessage
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.warning
                wrapMode: Text.WordWrap
            }
        }

        // Consistency & Conflicts Panel
        SectionCard {
            visible: ThemesService.conflicts.length > 0
            width: viewport.innerWidth
            cardPadding: Deck.space16
            spacing: Deck.space8
            title: "Consistency & Conflicts (" + ThemesService.conflicts.length + ")"

            headerAction: ActionButton {
                text: root.expandConflicts ? "Hide hints" : "Fix hints"
                compact: true
                variant: root.expandConflicts ? "accent" : "neutral"
                onClicked: root.expandConflicts = !root.expandConflicts
            }

            Repeater {
                model: ThemesService.conflicts
                delegate: Rectangle {
                    id: confCard
                    required property var modelData
                    width: parent.width
                    height: confCol.implicitHeight + 20
                    radius: Deck.radiusSmall
                    color: Deck.alpha(Deck.bg, 0.35)
                    border.width: 1
                    border.color: confCard.modelData.severity === "warning"
                        ? Deck.alpha(Deck.warning, 0.5)
                        : Deck.alpha(Deck.muted, 0.25)

                    Column {
                        id: confCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 10
                        spacing: 4

                        Text {
                            objectName: root.expandConflicts ? "" : "elideOk"
                            text: String(confCard.modelData.explanation || "")
                            font.family: Deck.fontFamily
                            font.pixelSize: Deck.fontSizeSmall
                            font.weight: Font.DemiBold
                            color: confCard.modelData.severity === "warning" ? Deck.warning : Deck.fg
                            width: parent.width
                            elide: root.expandConflicts ? Text.ElideNone : Text.ElideRight
                            maximumLineCount: root.expandConflicts ? 10 : 1
                            wrapMode: root.expandConflicts ? Text.WordWrap : Text.NoWrap
                        }

                        Text {
                            visible: root.expandConflicts && String(confCard.modelData.fix_hint || "").length > 0
                            text: String(confCard.modelData.fix_hint || "")
                            font.family: Deck.fontFamily
                            font.pixelSize: 11
                            color: Deck.muted
                            width: parent.width
                            wrapMode: Text.WordWrap
                        }

                        Rectangle {
                            visible: root.expandConflicts && !!(confCard.modelData.copy_text && String(confCard.modelData.copy_text).length > 0)
                            width: parent.width
                            height: 28
                            radius: 4
                            color: Deck.elevated

                            TextInput {
                                anchors.fill: parent
                                anchors.margins: 6
                                readOnly: true
                                selectByMouse: true
                                text: String(confCard.modelData.copy_text || "")
                                font.family: Deck.fontFamily
                                font.pixelSize: 11
                                color: Deck.fg
                                clip: true
                            }
                        }
                    }
                }
            }
        }

        // Wallpaper (Read-only + Open Picker)
        DeviceCard {
            width: viewport.innerWidth
            cardPadding: viewport.cardPadding
            title: "Wallpaper"
            detailText: ThemesService.wallpaper.path
                ? (String(ThemesService.wallpaper.path) + " (" + String(ThemesService.wallpaper.source || "none") + ")")
                : "No active wallpaper detected."
            actions: [
                ActionButton {
                    text: "Open wallpaper picker"
                    variant: "accent"
                    compact: true
                    enabled: !ThemesService.busy
                    onClicked: ThemesService.openWallpaperPicker()
                }
            ]
        }

        // GTK Theme & Color Scheme
        SectionCard {
            width: viewport.innerWidth
            cardPadding: Deck.space16
            spacing: Deck.space12
            title: "GTK Theme (" + String(ThemesService.gtk.effective_theme || "unset") + ")"
            subtitle: "Color scheme: " + ThemesService.colorScheme

            ChipFlow {
                width: parent.width
                layoutClass: viewport.layoutClass
                layoutShort: viewport.layoutShort
                spacing: 6

                Repeater {
                    model: ThemesService.gtk.installed || []
                    delegate: ActionButton {
                        required property string modelData
                        text: modelData
                        width: Math.min(implicitWidth, parent.width)
                        variant: ThemesService.gtk.gsettings_theme === modelData ? "accent" : "neutral"
                        compact: true
                        enabled: !ThemesService.busy
                        onClicked: ThemesService.setGtkTheme(modelData)
                    }
                }
            }
        }

        // Icon Theme
        SectionCard {
            width: viewport.innerWidth
            cardPadding: Deck.space16
            spacing: Deck.space12
            title: "Icon Theme (" + String(ThemesService.icons.gsettings_theme || "unset") + ")"
            subtitle: themesLogic.iconBadgeText(ThemesService.icons.gsettings_theme)

            headerAction: ActionButton {
                visible: (ThemesService.icons.installed || []).length > themesLogic.visibleThemeChips(ThemesService.icons.installed || [], ThemesService.icons.gsettings_theme, false, 8).length || root.showAllIcons
                text: root.showAllIcons ? "Show less" : ("Show all (" + (ThemesService.icons.installed || []).length + ")")
                compact: true
                variant: root.showAllIcons ? "accent" : "neutral"
                onClicked: root.showAllIcons = !root.showAllIcons
            }

            ChipFlow {
                width: parent.width
                layoutClass: viewport.layoutClass
                layoutShort: viewport.layoutShort
                spacing: 6

                Repeater {
                    model: themesLogic.visibleThemeChips(ThemesService.icons.installed || [], ThemesService.icons.gsettings_theme, root.showAllIcons, 8)
                    delegate: ActionButton {
                        required property string modelData
                        text: modelData === "Papirus-Dynamic" ? "Papirus-Dynamic ★" : modelData
                        width: Math.min(implicitWidth, parent.width)
                        variant: ThemesService.icons.gsettings_theme === modelData ? "accent" : "neutral"
                        compact: true
                        enabled: !ThemesService.busy
                        onClicked: ThemesService.setIconTheme(modelData)
                    }
                }
            }
        }

        // Cursor (live)
        SectionCard {
            width: viewport.innerWidth
            cardPadding: Deck.space16
            spacing: Deck.space12
            title: "Cursor (" + String(ThemesService.cursor.gsettings_theme || "unset") + ", size " + String(ThemesService.cursor.size || 24) + ")"
            subtitle: "Applies live"

            headerAction: [
                ActionButton {
                    text: "-"
                    compact: true
                    implicitWidth: 32
                    enabled: !ThemesService.busy && Number(ThemesService.cursor.size || 24) > 16
                    onClicked: ThemesService.setCursor(
                        ThemesService.cursor.gsettings_theme || "Pop",
                        themesLogic.clampCursorSize(Number(ThemesService.cursor.size || 24) - 4)
                    )
                },
                ActionButton {
                    text: "+"
                    compact: true
                    implicitWidth: 32
                    enabled: !ThemesService.busy && Number(ThemesService.cursor.size || 24) < 64
                    onClicked: ThemesService.setCursor(
                        ThemesService.cursor.gsettings_theme || "Pop",
                        themesLogic.clampCursorSize(Number(ThemesService.cursor.size || 24) + 4)
                    )
                }
            ]

            ChipFlow {
                width: parent.width
                layoutClass: viewport.layoutClass
                layoutShort: viewport.layoutShort
                spacing: 6

                Repeater {
                    model: themesLogic.visibleThemeChips(ThemesService.cursor.installed || [], ThemesService.cursor.gsettings_theme, root.showAllCursors, 8)
                    delegate: ActionButton {
                        required property string modelData
                        text: modelData
                        width: Math.min(implicitWidth, parent.width)
                        variant: ThemesService.cursor.gsettings_theme === modelData ? "accent" : "neutral"
                        compact: true
                        enabled: !ThemesService.busy
                        onClicked: ThemesService.setCursor(modelData, Number(ThemesService.cursor.size || 24))
                    }
                }
            }

            Flow {
                visible: (ThemesService.cursor.installed || []).length > themesLogic.visibleThemeChips(ThemesService.cursor.installed || [], ThemesService.cursor.gsettings_theme, false, 8).length || root.showAllCursors
                width: parent.width

                ActionButton {
                    text: root.showAllCursors ? "Show less" : ("Show all (" + (ThemesService.cursor.installed || []).length + ")")
                    compact: true
                    variant: root.showAllCursors ? "accent" : "neutral"
                    onClicked: root.showAllCursors = !root.showAllCursors
                }
            }
        }

        // Qt6ct
        SectionCard {
            width: viewport.innerWidth
            cardPadding: Deck.space16
            spacing: Deck.space12
            title: "Qt6ct Style (" + String(ThemesService.qt.style || "unset") + ")"
            subtitle: "Qt apps pick this up after restart"

            ChipFlow {
                width: parent.width
                layoutClass: viewport.layoutClass
                layoutShort: viewport.layoutShort
                spacing: 6

                Repeater {
                    model: ThemesService.qt.installed_styles || []
                    delegate: ActionButton {
                        required property string modelData
                        text: modelData
                        width: Math.min(implicitWidth, parent.width)
                        variant: ThemesService.qt.style === modelData ? "accent" : "neutral"
                        compact: true
                        enabled: !ThemesService.busy
                        onClicked: ThemesService.setQt(modelData, null, null)
                    }
                }
            }

            Text {
                width: parent.width
                text: "Qt6ct Color Schemes"
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.muted
                wrapMode: Text.WordWrap
            }

            ChipFlow {
                width: parent.width
                layoutClass: viewport.layoutClass
                layoutShort: viewport.layoutShort
                spacing: 6

                Repeater {
                    model: ThemesService.qt.installed_color_schemes || []
                    delegate: ActionButton {
                        required property var modelData
                        text: String(modelData.name || "")
                        width: Math.min(implicitWidth, parent.width)
                        variant: ThemesService.qt.color_scheme_path === modelData.path ? "accent" : "neutral"
                        compact: true
                        enabled: !ThemesService.busy
                        onClicked: ThemesService.setQt(null, null, modelData.path)
                    }
                }
            }
        }
    }
}
