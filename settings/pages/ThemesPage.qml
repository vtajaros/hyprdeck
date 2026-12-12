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
    property string activeSubTab: "wallpaper" // "wallpaper" | "desktop" | "qt" | "consistency"

    readonly property var subTabs: [
        { id: "wallpaper",   label: "Wallpaper" },
        { id: "desktop",     label: "Desktop Themes" },
        { id: "qt",          label: "Qt6ct" },
        { id: "consistency", label: ThemesService.conflicts.length > 0
            ? ("Consistency (" + ThemesService.conflicts.length + ")")
            : "Consistency" }
    ]

    function _iconDropdownModel() {
        var raw = ThemesService.icons.installed || [];
        var out = [];
        for (var i = 0; i < raw.length; i++) {
            var name = String(raw[i] || "");
            out.push({
                label: name.endsWith("-Dynamic") ? name + " ★" : name,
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

        SubTabBar {
            width: viewport.innerWidth
            tabs: root.subTabs
            activeTab: root.activeSubTab
            onTabSelected: function(tabId) { root.activeSubTab = tabId; }
        }

        EmptyState {
            visible: root.activeSubTab === "consistency" && ThemesService.conflicts.length === 0
            width: viewport.innerWidth
            height: 180
            icon: "󰄬"
            title: "No theme conflicts"
            message: "GTK, icon, cursor, and Qt6ct settings look consistent."
        }

        // Consistency & Conflicts Panel
        SectionCard {
            visible: root.activeSubTab === "consistency" && ThemesService.conflicts.length > 0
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
                                font.family: Deck.monoFontFamily
                                font.pixelSize: Deck.monoFontSize
                                color: Deck.fg
                                clip: true
                            }
                        }
                    }
                }
            }
        }

        // Wallpaper Directory (editable source link for wallpaper picker)
        SectionCard {
            visible: root.activeSubTab === "wallpaper"
            width: viewport.innerWidth
            cardPadding: Deck.space16
            spacing: Deck.space12
            title: "Wallpaper Source"
            subtitle: "Directory scanned by the wallpaper picker."

            headerAction: ActionButton {
                text: ThemesService.pickingFolder ? "Choosing…" : "Select Folder"
                variant: "accent"
                compact: true
                enabled: !ThemesService.busy && !ThemesService.pickingFolder
                onClicked: ThemesService.pickWallpaperFolder()
            }

            Rectangle {
                width: parent.width
                height: wallPathCol.implicitHeight + Deck.space12 * 2
                radius: Deck.radiusSmall
                color: Deck.bg
                border.width: 1
                border.color: Deck.alpha(Deck.muted, 0.22)

                Column {
                    id: wallPathCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: Deck.space12
                    spacing: 4

                    Text {
                        objectName: "elideOk"
                        width: parent.width
                        text: ThemesService.wallpaperDir
                        font.family: Deck.monoFontFamily
                        font.pixelSize: Deck.monoFontSize
                        color: Deck.fg
                        elide: Text.ElideMiddle
                    }

                    Text {
                        objectName: "elideOk"
                        visible: ThemesService.wallpaper.path && String(ThemesService.wallpaper.path).length > 0
                        width: parent.width
                        text: "Active: " + String(ThemesService.wallpaper.path || "")
                        font.family: Deck.smallFontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        color: Deck.muted
                        elide: Text.ElideMiddle
                    }
                }
            }

            Rectangle {
                width: parent.width
                height: Math.round(width * 9 / 16 > 260 ? 260 : width * 9 / 16)
                radius: Deck.radiusSmall
                color: Deck.bg
                border.width: 1
                border.color: Deck.alpha(Deck.muted, 0.22)
                clip: true

                Image {
                    anchors.fill: parent
                    anchors.margins: 1
                    visible: status === Image.Ready
                    source: ThemesService.wallpaper.path ? "file://" + encodeURI(String(ThemesService.wallpaper.path)) : ""
                    fillMode: Image.PreserveAspectFit
                    asynchronous: true
                    cache: false
                    sourceSize.width: 960
                }

                Text {
                    anchors.centerIn: parent
                    visible: !ThemesService.wallpaper.path || !ThemesService.wallpaper.exists
                    text: "No current wallpaper"
                    font.family: Deck.smallFontFamily
                    font.pixelSize: Deck.fontSizeSmall
                    color: Deck.muted
                }
            }
        }

        // Desktop Themes (GTK, Icon, Cursor)
        SectionCard {
            visible: root.activeSubTab === "desktop"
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
                        font.family: Deck.monoFontFamily
                        font.pixelSize: Deck.monoFontSize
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

            Rectangle {
                width: parent.width
                height: 1
                color: Deck.alpha(Deck.muted, 0.14)
            }

            Text {
                text: "Dynamic icon themes (follow wallpaper accent)"
                font.family: Deck.smallFontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.muted
            }

            Repeater {
                model: ThemesService.dynamicCandidates
                delegate: Item {
                    required property var modelData
                    width: parent.width
                    height: 32
                    Text {
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        text: modelData.name
                        font.family: Deck.smallFontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        color: modelData.eligible ? Deck.fg : Deck.muted
                    }
                    Text {
                        anchors.left: parent.left
                        anchors.leftMargin: 220
                        anchors.right: dynBtn.left
                        anchors.rightMargin: Deck.space8
                        anchors.verticalCenter: parent.verticalCenter
                        text: modelData.enabled ? "Dynamic: " + modelData.name + "-Dynamic" : modelData.reason
                        elide: Text.ElideRight
                        font.family: Deck.smallFontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        color: Deck.muted
                    }
                    ActionButton {
                        id: dynBtn
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        visible: modelData.eligible
                        compact: true
                        variant: modelData.enabled ? "default" : "accent"
                        text: modelData.enabled ? "Remove" : "Make dynamic"
                        enabled: !ThemesService.busy
                        onClicked: ThemesService.setDynamicIcons(modelData.name, !modelData.enabled)
                    }
                }
            }

            Rectangle {
                width: parent.width
                height: 1
                color: Deck.alpha(Deck.muted, 0.14)
            }

            Text {
                text: "Icon preview"
                font.family: Deck.smallFontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.muted
            }

            Flow {
                width: parent.width
                spacing: Deck.space12
                Repeater {
                    model: ThemesService.iconPreview
                    delegate: Image {
                        required property var modelData
                        width: 40
                        height: 40
                        source: "file://" + encodeURI(String(modelData.path))
                        sourceSize.width: 80
                        sourceSize.height: 80
                        fillMode: Image.PreserveAspectFit
                        smooth: true
                        asynchronous: true
                    }
                }
            }

            Text {
                visible: ThemesService.iconPreview.length === 0
                text: "No preview available for this icon theme."
                font.family: Deck.smallFontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.muted
            }

            Rectangle {
                width: parent.width
                height: 1
                color: Deck.alpha(Deck.muted, 0.14)
            }

            Text {
                text: "Cursor preview"
                font.family: Deck.smallFontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.muted
            }

            Flow {
                width: parent.width
                spacing: Deck.space8
                Repeater {
                    model: ThemesService.cursorPreview
                    delegate: Rectangle {
                        required property var modelData
                        width: 76
                        height: 76
                        radius: Deck.radiusSmall
                        color: Deck.bg
                        border.width: 1
                        border.color: Deck.alpha(Deck.muted, 0.22)

                        Image {
                            anchors.horizontalCenter: parent.horizontalCenter
                            y: 10
                            width: Math.min(implicitWidth, 40)
                            height: Math.min(implicitHeight, 40)
                            source: "file://" + encodeURI(String(modelData.path))
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            cache: false
                        }
                        Text {
                            anchors.bottom: parent.bottom
                            anchors.bottomMargin: 6
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: modelData.name
                            font.family: Deck.smallFontFamily
                            font.pixelSize: Deck.fontSizeSmall
                            color: Deck.muted
                        }
                    }
                }
            }

            Text {
                visible: ThemesService.cursorPreview.length === 0
                text: "No preview available for this cursor theme."
                font.family: Deck.smallFontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.muted
            }
        }

        // Qt6ct
        SectionCard {
            visible: root.activeSubTab === "qt"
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
