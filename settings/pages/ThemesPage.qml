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
    property bool conflictsDismissed: false
    property string activeSubTab: "wallpaper" // "wallpaper" | "desktop" | "qt"

    readonly property var subTabs: [
        { id: "wallpaper",   label: "Wallpaper" },
        { id: "desktop",     label: "Desktop Themes" },
        { id: "qt",          label: "Qt6ct" }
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
            subtitle: "Wallpaper, GTK, icons, cursor, and Qt6ct settings."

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

        // Compact inline consistency banner (only on Desktop Themes / Qt6ct when conflicts exist)
        Rectangle {
            visible: (root.activeSubTab === "desktop" || root.activeSubTab === "qt")
                && ThemesService.conflicts.length > 0
                && !root.conflictsDismissed
            width: viewport.innerWidth
            height: conflictBannerCol.implicitHeight + 20
            radius: Deck.radiusSmall
            color: Deck.alpha(Deck.warning, 0.1)
            border.width: 1
            border.color: Deck.alpha(Deck.warning, 0.35)

            Column {
                id: conflictBannerCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 10
                spacing: Deck.space8

                Item {
                    width: parent.width
                    height: Math.max(conflictSummaryTxt.implicitHeight, conflictBannerActions.implicitHeight)
                    readonly property bool allowSpread: true

                    Row {
                        id: conflictBannerActions
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Deck.space4

                        ActionButton {
                            text: root.expandConflicts ? "Hide" : "Details"
                            compact: true
                            variant: root.expandConflicts ? "accent" : "neutral"
                            onClicked: root.expandConflicts = !root.expandConflicts
                        }

                        IconButton {
                            iconText: "󰅖"
                            variant: "subtle"
                            implicitWidth: 28
                            implicitHeight: 28
                            iconPixelSize: 13
                            tooltipText: "Dismiss notice"
                            onClicked: root.conflictsDismissed = true
                        }
                    }

                    Text {
                        id: conflictSummaryTxt
                        objectName: "elideOk"
                        anchors.left: parent.left
                        anchors.right: conflictBannerActions.left
                        anchors.rightMargin: Deck.space8
                        anchors.verticalCenter: parent.verticalCenter
                        text: ThemesService.conflicts.length === 1
                            ? String(ThemesService.conflicts[0].explanation || "1 theme consistency notice.")
                            : (ThemesService.conflicts.length + " theme consistency notices detected.")
                        font.family: Deck.fontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        font.weight: Font.Medium
                        color: Deck.warning
                        elide: Text.ElideRight
                    }
                }

                Column {
                    visible: root.expandConflicts
                    width: parent.width
                    spacing: Deck.space8

                    Repeater {
                        model: ThemesService.conflicts
                        delegate: Rectangle {
                            id: confCard
                            required property var modelData
                            width: parent.width
                            height: confCol.implicitHeight + 16
                            radius: Deck.radiusSmall
                            color: Deck.alpha(Deck.bg, 0.45)
                            border.width: 1
                            border.color: confCard.modelData.severity === "warning"
                                ? Deck.alpha(Deck.warning, 0.45)
                                : Deck.alpha(Deck.muted, 0.25)

                            Column {
                                id: confCol
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.margins: 8
                                spacing: 4

                                Text {
                                    text: String(confCard.modelData.explanation || "")
                                    font.family: Deck.fontFamily
                                    font.pixelSize: Deck.fontSizeSmall
                                    font.weight: Font.DemiBold
                                    color: confCard.modelData.severity === "warning" ? Deck.warning : Deck.fg
                                    width: parent.width
                                    wrapMode: Text.WordWrap
                                }

                                Text {
                                    visible: String(confCard.modelData.fix_hint || "").length > 0
                                    text: String(confCard.modelData.fix_hint || "")
                                    font.family: Deck.fontFamily
                                    font.pixelSize: 11
                                    color: Deck.muted
                                    width: parent.width
                                    wrapMode: Text.WordWrap
                                }

                                Rectangle {
                                    visible: !!(confCard.modelData.copy_text && String(confCard.modelData.copy_text).length > 0)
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
            }
        }

        // Wallpaper Directory (editable source link for wallpaper picker)
        SectionCard {
            id: wallpaperSourceCard
            visible: root.activeSubTab === "wallpaper"
            width: viewport.innerWidth
            cardPadding: Deck.space16
            spacing: Deck.space12
            title: "Wallpaper Source"
            subtitle: "Directory scanned by the wallpaper picker."

            readonly property bool hasActiveWallpaper: !!(ThemesService.wallpaper
                && ThemesService.wallpaper.path
                && String(ThemesService.wallpaper.path).length > 0
                && ThemesService.wallpaper.exists)
            property bool wallPathCopied: false

            Timer {
                id: copyFeedbackTimer
                interval: 1500
                repeat: false
                onTriggered: wallpaperSourceCard.wallPathCopied = false
            }

            Connections {
                target: ThemesService
                function onWallpaperDirChanged() {
                    wallDirInput.text = ThemesService.wallpaperDir;
                }
            }

            Column {
                width: parent.width
                spacing: Deck.space8

                // Editable source folder path bar with inline Browse & Open Folder actions
                Rectangle {
                    id: wallDirInputBox
                    width: parent.width
                    height: 36
                    radius: Deck.radiusSmall
                    color: Deck.bg
                    border.width: 1
                    border.color: {
                        if (ThemesService.wallpaperDirError.length > 0) return Deck.critical;
                        if (wallDirInput.activeFocus) return Deck.accent;
                        return Deck.alpha(Deck.muted, 0.25);
                    }
                    Behavior on border.color { ColorAnimation { duration: 120 } }

                    Row {
                        id: wallDirActions
                        anchors.right: parent.right
                        anchors.rightMargin: Deck.space4
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Deck.space4

                        IconButton {
                            visible: wallDirInput.isDirty
                            implicitWidth: 28
                            implicitHeight: 28
                            iconPixelSize: 14
                            variant: "accent"
                            iconText: "󰄬"
                            tooltipText: "Save wallpaper folder"
                            enabled: !ThemesService.busy && wallDirInput.text.trim().length > 0
                            onClicked: ThemesService.setWallpaperDir(wallDirInput.text)
                        }

                        IconButton {
                            implicitWidth: 28
                            implicitHeight: 28
                            iconPixelSize: 14
                            variant: "subtle"
                            iconText: "󰉋"
                            tooltipText: ThemesService.pickingFolder ? "Choosing folder…" : "Change folder location"
                            enabled: !ThemesService.busy && !ThemesService.pickingFolder
                            onClicked: ThemesService.pickWallpaperFolder()
                        }

                        IconButton {
                            implicitWidth: 28
                            implicitHeight: 28
                            iconPixelSize: 14
                            variant: "subtle"
                            iconText: "󰏌"
                            tooltipText: "Open folder in file manager"
                            enabled: String(ThemesService.wallpaperDir || "").length > 0
                            onClicked: ThemesService.openWallpaperFolder()
                        }
                    }

                    TextInput {
                        id: wallDirInput
                        readonly property bool isDirty: text.trim() !== String(ThemesService.wallpaperDir || "").trim()
                        anchors.left: parent.left
                        anchors.leftMargin: Deck.space12
                        anchors.right: wallDirActions.left
                        anchors.rightMargin: Deck.space8
                        anchors.top: parent.top
                        anchors.bottom: parent.bottom
                        verticalAlignment: Text.AlignVCenter
                        font.family: Deck.monoFontFamily
                        font.pixelSize: Deck.monoFontSize
                        color: Deck.fg
                        selectionColor: Deck.alpha(Deck.accent, 0.35)
                        selectedTextColor: Deck.fg
                        selectByMouse: true
                        clip: true

                        Component.onCompleted: text = ThemesService.wallpaperDir

                        onTextEdited: ThemesService.clearWallpaperDirError()

                        Keys.onReturnPressed: {
                            if (isDirty && text.trim().length > 0) {
                                ThemesService.setWallpaperDir(text);
                            }
                        }
                        Keys.onEnterPressed: {
                            if (isDirty && text.trim().length > 0) {
                                ThemesService.setWallpaperDir(text);
                            }
                        }
                        Keys.onEscapePressed: {
                            text = ThemesService.wallpaperDir;
                            ThemesService.clearWallpaperDirError();
                            focus = false;
                        }
                    }
                }

                // Inline validation error for invalid folder paths
                Text {
                    visible: ThemesService.wallpaperDirError.length > 0
                    width: parent.width
                    text: ThemesService.wallpaperDirError
                    font.family: Deck.smallFontFamily
                    font.pixelSize: Deck.fontSizeSmall
                    color: Deck.critical
                    wrapMode: Text.Wrap
                }

                // Current wallpaper location + metadata + quick actions
                Item {
                    width: parent.width
                    height: 24
                    readonly property bool allowSpread: true

                    Row {
                        id: activeWallMetaRow
                        visible: wallpaperSourceCard.hasActiveWallpaper
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Deck.space4

                        Text {
                            visible: wallPreviewBox.metaLabel.length > 0
                            anchors.verticalCenter: parent.verticalCenter
                            text: wallPreviewBox.metaLabel
                            font.family: Deck.monoFontFamily
                            font.pixelSize: Deck.fontSizeSmall
                            color: Deck.alpha(Deck.muted, 0.85)
                            rightPadding: Deck.space4
                            onVisibleChanged: activeWallMetaRow.forceLayout()
                            onTextChanged: activeWallMetaRow.forceLayout()
                        }

                        IconButton {
                            implicitWidth: 28
                            implicitHeight: 24
                            iconPixelSize: 13
                            variant: wallpaperSourceCard.wallPathCopied ? "accent" : "subtle"
                            iconText: wallpaperSourceCard.wallPathCopied ? "󰄬" : "󰆏"
                            tooltipText: wallpaperSourceCard.wallPathCopied ? "Copied path" : "Copy wallpaper path"
                            onClicked: {
                                ThemesService.copyWallpaperPath();
                                wallpaperSourceCard.wallPathCopied = true;
                                copyFeedbackTimer.restart();
                            }
                        }

                        IconButton {
                            implicitWidth: 28
                            implicitHeight: 24
                            iconPixelSize: 13
                            variant: "subtle"
                            iconText: "󰝰"
                            tooltipText: "Reveal in file manager"
                            onClicked: ThemesService.revealWallpaperFile()
                        }
                    }

                    Text {
                        objectName: "elideOk"
                        anchors.left: parent.left
                        anchors.right: activeWallMetaRow.visible ? activeWallMetaRow.left : parent.right
                        anchors.rightMargin: activeWallMetaRow.visible ? Deck.space8 : 0
                        anchors.verticalCenter: parent.verticalCenter
                        text: wallpaperSourceCard.hasActiveWallpaper
                            ? String(ThemesService.wallpaper.path)
                            : "No active wallpaper"
                        font.family: Deck.smallFontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        color: Deck.muted
                        elide: Text.ElideMiddle
                    }
                }
            }

            // Centered true-ratio wallpaper preview (uncropped, clickable)
            Rectangle {
                id: wallPreviewBox
                visible: wallpaperSourceCard.hasActiveWallpaper || ThemesService.wallFxPreviewPhase !== "idle"
                anchors.horizontalCenter: parent.horizontalCenter

                readonly property real maxPreviewW: Math.min(parent.width, 480)
                readonly property real maxPreviewH: 260
                readonly property int natW: wallPreviewImg.status === Image.Ready ? wallPreviewImg.implicitWidth : 0
                readonly property int natH: wallPreviewImg.status === Image.Ready ? wallPreviewImg.implicitHeight : 0
                readonly property real fitScale: (natW > 0 && natH > 0)
                    ? Math.min((maxPreviewW - 2) / natW, (maxPreviewH - 2) / natH)
                    : 0
                readonly property string metaLabel: (natW > 0 && natH > 0)
                    ? (natW + "×" + natH + " · " + _formatAspectRatio(natW, natH))
                    : ""

                width: (natW > 0 && natH > 0)
                    ? Math.max(48, Math.round(natW * fitScale) + 2)
                    : Math.min(parent.width, 320)
                height: (natW > 0 && natH > 0)
                    ? Math.max(48, Math.round(natH * fitScale) + 2)
                    : 180
                radius: Deck.radiusSmall
                color: Deck.bg
                border.width: 1
                border.color: previewMouseArea.containsMouse ? Deck.accent : Deck.alpha(Deck.muted, 0.25)
                clip: true

                Behavior on border.color { ColorAnimation { duration: 120 } }

                function _gcd(a, b) {
                    a = Math.abs(Math.round(a));
                    b = Math.abs(Math.round(b));
                    while (b !== 0) {
                        const t = b;
                        b = a % b;
                        a = t;
                    }
                    return a || 1;
                }

                function _formatAspectRatio(w, h) {
                    if (w <= 0 || h <= 0) return "";
                    const ratio = w / h;
                    const common = [
                        [16, 9], [16, 10], [21, 9], [32, 9],
                        [4, 3], [3, 2], [5, 4], [1, 1],
                        [9, 16], [10, 16], [2, 3], [3, 4], [4, 5]
                    ];
                    for (let i = 0; i < common.length; i++) {
                        const c = common[i];
                        const cr = c[0] / c[1];
                        if (Math.abs(ratio - cr) / cr < 0.015) {
                            return c[0] + ":" + c[1];
                        }
                    }
                    const g = _gcd(w, h);
                    const rw = Math.round(w / g);
                    const rh = Math.round(h / g);
                    if (rw <= 32 && rh <= 32) {
                        return rw + ":" + rh;
                    }
                    return ratio >= 1 ? (ratio.toFixed(2) + ":1") : ("1:" + (1 / ratio).toFixed(2));
                }

                function _encodePath(p) {
                    if (!p) return "";
                    return "file://" + String(p).split("/").map(function(seg) {
                        return encodeURIComponent(seg);
                    }).join("/");
                }

                function _cropRect(img) {
                    var iw = Math.max(img.implicitWidth, 1);
                    var ih = Math.max(img.implicitHeight, 1);
                    var bw = Math.max(wallPreviewBox.width - 2, 1);
                    var bh = Math.max(wallPreviewBox.height - 2, 1);
                    var s = Math.max(bw / iw, bh / ih);
                    var w = bw / (iw * s);
                    var h = bh / (ih * s);
                    return Qt.vector4d((1.0 - w) * 0.5, (1.0 - h) * 0.5, w, h);
                }

                Image {
                    id: wallPreviewImg
                    anchors.fill: parent
                    anchors.margins: 1
                    visible: status === Image.Ready && ThemesService.wallFxPreviewPhase === "idle"
                    source: wallpaperSourceCard.hasActiveWallpaper
                        ? wallPreviewBox._encodePath(ThemesService.wallpaper.path)
                        : ""
                    fillMode: Image.PreserveAspectFit
                    smooth: true
                    mipmap: true
                    asynchronous: true
                    cache: false
                }

                Image {
                    id: previewOldImg
                    visible: false
                    asynchronous: true
                    cache: true
                    source: ThemesService.wallFxPreviewPhase !== "idle" ? wallPreviewBox._encodePath(ThemesService.wallFxPreviewOldPath) : ""
                    sourceSize.width: 960
                }

                Image {
                    id: previewNewImg
                    visible: false
                    asynchronous: true
                    cache: true
                    source: ThemesService.wallFxPreviewPhase !== "idle" ? wallPreviewBox._encodePath(ThemesService.wallFxPreviewNewPath) : ""
                    sourceSize.width: 960
                }

                ShaderEffect {
                    id: previewFxShader
                    anchors.fill: parent
                    anchors.margins: 1
                    visible: ThemesService.wallFxPreviewPhase !== "idle"
                        && previewOldImg.status === Image.Ready
                        && previewNewImg.status === Image.Ready

                    property var oldTex: ThemesService.wallFxPreviewPhase === "backward" ? previewNewImg : previewOldImg
                    property var newTex: ThemesService.wallFxPreviewPhase === "backward" ? previewOldImg : previewNewImg
                    property real t: ThemesService.wallFxPreviewT
                    property real kind: ThemesService.wallFxPreviewKindIndex
                    property real dir: ThemesService.wallFxPreviewDirIndex
                    property real sw: Math.max(width, 1)
                    property real sh: Math.max(height, 1)
                    property real _pad0: 0.0
                    property real _pad1: 0.0
                    property vector4d cropOld: wallPreviewBox._cropRect(oldTex)
                    property vector4d cropNew: wallPreviewBox._cropRect(newTex)

                    fragmentShader: ThemesService.wallFxShaderUrl
                }

                MouseArea {
                    id: previewMouseArea
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: wallpaperSourceCard.hasActiveWallpaper && ThemesService.wallFxPreviewPhase === "idle"
                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: ThemesService.openWallpaperImage()
                }
            }
        }

        // Wallpaper Transitions (per-animation toggles + 1-click live preview)
        SectionCard {
            visible: root.activeSubTab === "wallpaper"
            width: viewport.innerWidth
            cardPadding: Deck.space16
            spacing: Deck.space4
            title: "Wallpaper Transitions"
            subtitle: "Enable or disable GPU transition animations played when switching wallpapers."

            headerAction: ToggleSwitch {
                label: ThemesService.wallFxEnabled ? "Enabled" : "Off"
                checked: ThemesService.wallFxEnabled
                onToggled: ThemesService.setWallFxEnabled(!ThemesService.wallFxEnabled)
            }

            Repeater {
                model: ThemesService.wallFxTransitions
                delegate: ControlRow {
                    id: fxRow
                    required property var modelData
                    required property int index
                    showCardChrome: false
                    showDivider: index > 0
                    groupControls: false
                    cardPadding: Deck.space8
                    title: String(fxRow.modelData.label || "")
                    description: String(fxRow.modelData.description || "")
                    opacity: ThemesService.wallFxEnabled ? 1.0 : 0.45

                    ActionButton {
                        text: ThemesService.wallFxPreviewing === fxRow.modelData.id ? "Playing…" : "Preview"
                        compact: true
                        variant: ThemesService.wallFxPreviewing === fxRow.modelData.id ? "accent" : "neutral"
                        enabled: ThemesService.wallFxEnabled && ThemesService.wallFxPreviewing.length === 0
                        onClicked: ThemesService.previewWallFxTransition(fxRow.modelData.id)
                    }

                    ToggleSwitch {
                        checked: ThemesService.isWallFxTransitionEnabled(fxRow.modelData.id)
                        enabled: ThemesService.wallFxEnabled
                        onToggled: ThemesService.toggleWallFxTransition(fxRow.modelData.id)
                    }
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

                Column {
                    width: iconRow.stacked ? iconRow.contentInnerWidth : 260
                    spacing: Deck.space8

                    DropdownSelect {
                        width: parent.width
                        model: root._iconDropdownModel()
                        currentValue: String(ThemesService.icons.gsettings_theme || "")
                        enabled: !ThemesService.busy
                        onActivated: function(val) {
                            ThemesService.setIconTheme(val);
                        }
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

                Column {
                    width: cursorRow.stacked ? cursorRow.contentInnerWidth : 260
                    spacing: Deck.space8

                    DropdownSelect {
                        width: parent.width
                        model: ThemesService.cursor.installed || []
                        currentValue: String(ThemesService.cursor.gsettings_theme || "")
                        enabled: !ThemesService.busy
                        onActivated: function(val) {
                            ThemesService.setCursor(val, Number(ThemesService.cursor.size || 24));
                        }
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
                            delegate: Item {
                                id: cursorPreviewItem
                                required property var modelData
                                width: 76
                                height: 52

                                Column {
                                    anchors.centerIn: parent
                                    spacing: 2

                                    Image {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        width: Math.min(implicitWidth, 32)
                                        height: Math.min(implicitHeight, 32)
                                        source: "file://" + encodeURI(String(cursorPreviewItem.modelData.path))
                                        fillMode: Image.PreserveAspectFit
                                        smooth: true
                                        cache: false
                                    }

                                    Text {
                                        width: 76
                                        text: cursorPreviewItem.modelData.name
                                        horizontalAlignment: Text.AlignHCenter
                                        elide: Text.ElideRight
                                        font.family: Deck.smallFontFamily
                                        font.pixelSize: Deck.fontSizeSmall
                                        color: Deck.muted
                                    }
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
