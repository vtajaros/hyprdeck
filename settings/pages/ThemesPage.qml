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

    property bool expandConflicts: false

    function _iconDropdownModel() {
        var raw = ThemesService.icons.installed || [];
        var out = [];
        for (var i = 0; i < raw.length; i++) {
            var name = String(raw[i] || "");
            out.push({
                label: name === "Papirus-Dynamic" ? "Papirus-Dynamic ★" : name,
                value: name
            });
        }
        return out;
    }

    function _qtColorSchemeModel() {
        var raw = ThemesService.qt.installed_color_schemes || [];
        var out = [];
        var i = 0;
        var item = null;
        for (i = 0; i < raw.length; i++) {
            item = raw[i];
            if (!item) continue;
            out.push({
                label: String(item.name || ""),
                value: String(item.path || "")
            });
        }
        return out;
    }

    function _qtColorSchemeBase(raw) {
        var s = String(raw || "").trim();
        var parts = [];
        if (s.length === 0) return "";
        parts = s.split("/");
        return String(parts[parts.length - 1] || "").replace(/\.(conf|colors)$/i, "");
    }

    function _qtColorSchemeCurrentValue() {
        var cur = String(ThemesService.qt.color_scheme_path || "");
        var list = ThemesService.qt.installed_color_schemes || [];
        var curBase = "";
        var i = 0;
        var item = null;
        for (i = 0; i < list.length; i++) {
            item = list[i];
            if (item && String(item.path || "") === cur) return cur;
        }
        curBase = _qtColorSchemeBase(cur).toLowerCase();
        if (curBase.length > 0) {
            for (i = 0; i < list.length; i++) {
                item = list[i];
                if (item && _qtColorSchemeBase(item.path || item.name || "").toLowerCase() === curBase) {
                    return String(item.path || "");
                }
            }
        }
        return cur;
    }

    PageViewport {
        id: viewport
        anchors.fill: parent
        widthProfile: "form"

        header: PageHeader {
            icon: "󰏘"
            title: "Themes"
            subtitle: "Wallpaper, GTK, icons, cursor, Qt6ct, and consistency checks."

            ActionButton {
                text: "Revert to previous"
                compact: true
                visible: ThemesService.hasSessionChanges
                enabled: !ThemesService.busy
                onClicked: ThemesService.revertToPrevious()
            }

            IconButton {
                iconText: "󰑐"
                circular: true
                spinning: ThemesService.busy
                tooltipText: ThemesService.busy ? "Applying..." : "Refresh"
                implicitWidth: 30
                implicitHeight: 30
                iconPixelSize: 15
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

        // Desktop Themes (GTK, Icon, Cursor)
        SectionCard {
            width: viewport.innerWidth
            cardPadding: Deck.space16
            spacing: Deck.space12
            title: "Desktop Themes"
            subtitle: "Color scheme: " + ThemesService.colorScheme

            ControlRow {
                id: gtkRow
                width: parent.width
                showCardChrome: false
                cardPadding: 0
                labelColumnWidth: 260
                groupControls: true
                title: "GTK Theme"
                description: "Effective: " + String(ThemesService.gtk.effective_theme || "unset")

                DropdownSelect {
                    width: gtkRow.stacked ? gtkRow.contentInnerWidth : 260
                    model: ThemesService.gtk.installed || []
                    currentValue: String(ThemesService.gtk.gsettings_theme || ThemesService.gtk.effective_theme || "")
                    enabled: !ThemesService.busy
                    onActivated: function(val) {
                        ThemesService.setGtkTheme(val);
                    }
                }
            }

            Rectangle {
                width: parent.width
                height: 1
                color: Deck.alpha(Deck.muted, 0.14)
            }

            ControlRow {
                id: iconRow
                width: parent.width
                showCardChrome: false
                cardPadding: 0
                labelColumnWidth: 260
                groupControls: true
                title: "Icon Theme"
                description: themesLogic.iconBadgeText(ThemesService.icons.gsettings_theme)

                DropdownSelect {
                    width: iconRow.stacked ? iconRow.contentInnerWidth : 260
                    model: root._iconDropdownModel()
                    currentValue: String(ThemesService.icons.gsettings_theme || "")
                    enabled: !ThemesService.busy
                    onActivated: function(val) {
                        ThemesService.setIconTheme(val);
                    }
                }
            }

            Rectangle {
                width: parent.width
                height: 1
                color: Deck.alpha(Deck.muted, 0.14)
            }

            ControlRow {
                id: cursorRow
                width: parent.width
                showCardChrome: false
                cardPadding: 0
                labelColumnWidth: 260
                groupControls: true
                title: "Cursor Theme"
                description: "Applies live"

                DropdownSelect {
                    width: cursorRow.stacked ? cursorRow.contentInnerWidth : 260
                    model: ThemesService.cursor.installed || []
                    currentValue: String(ThemesService.cursor.gsettings_theme || "")
                    enabled: !ThemesService.busy
                    onActivated: function(val) {
                        ThemesService.setCursor(val, Number(ThemesService.cursor.size || 24));
                    }
                }
            }

            ControlRow {
                width: parent.width
                showCardChrome: false
                cardPadding: 0
                labelColumnWidth: 260
                groupControls: true
                title: "Cursor Size"
                description: "Pointer size in pixels (16–64)"

                ActionButton {
                    text: "-"
                    compact: true
                    implicitWidth: 30
                    enabled: !ThemesService.busy && Number(ThemesService.cursor.size || 24) > 16
                    onClicked: ThemesService.setCursor(
                        ThemesService.cursor.gsettings_theme || "Pop",
                        themesLogic.clampCursorSize(Number(ThemesService.cursor.size || 24) - 4)
                    )
                }

                Rectangle {
                    width: 68
                    height: 28
                    radius: Deck.radiusSmall
                    color: Deck.bg
                    border.width: 1
                    border.color: Deck.alpha(Deck.muted, 0.3)

                    Text {
                        anchors.centerIn: parent
                        text: String(ThemesService.cursor.size || 24) + " px"
                        font.family: Deck.fontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        color: Deck.fg
                    }
                }

                ActionButton {
                    text: "+"
                    compact: true
                    implicitWidth: 30
                    enabled: !ThemesService.busy && Number(ThemesService.cursor.size || 24) < 64
                    onClicked: ThemesService.setCursor(
                        ThemesService.cursor.gsettings_theme || "Pop",
                        themesLogic.clampCursorSize(Number(ThemesService.cursor.size || 24) + 4)
                    )
                }
            }
        }

        // Qt6ct
        SectionCard {
            width: viewport.innerWidth
            cardPadding: Deck.space16
            spacing: Deck.space12
            title: "Qt6ct"
            subtitle: "Qt apps pick changes up after restart"

            ControlRow {
                id: qtStyleRow
                width: parent.width
                showCardChrome: false
                cardPadding: 0
                labelColumnWidth: 260
                groupControls: true
                title: "Widget Style"

                DropdownSelect {
                    width: qtStyleRow.stacked ? qtStyleRow.contentInnerWidth : 260
                    model: ThemesService.qt.installed_styles || []
                    currentValue: String(ThemesService.qt.style || "")
                    enabled: !ThemesService.busy
                    onActivated: function(val) {
                        ThemesService.setQt(val, null, null);
                    }
                }
            }

            Rectangle {
                width: parent.width
                height: 1
                color: Deck.alpha(Deck.muted, 0.14)
            }

            ControlRow {
                id: qtColorRow
                width: parent.width
                showCardChrome: false
                cardPadding: 0
                labelColumnWidth: 260
                groupControls: true
                title: "Color Scheme"

                DropdownSelect {
                    width: qtColorRow.stacked ? qtColorRow.contentInnerWidth : 260
                    model: root._qtColorSchemeModel()
                    currentValue: root._qtColorSchemeCurrentValue()
                    fallbackLabel: root._qtColorSchemeBase(ThemesService.qt.color_scheme_path)
                    enabled: !ThemesService.busy
                    onActivated: function(val) {
                        ThemesService.setQt(null, null, val);
                    }
                }
            }
        }
    }
}
