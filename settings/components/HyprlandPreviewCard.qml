import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import "../theme"
import "../shared_components"
import "../services"

Rectangle {
    id: root

    property string section: "appearance" // "appearance" | "desktop"
    property int focusedIndex: 0
    property bool compactHeight: false
    readonly property bool allowSpread: true
    readonly property string wallpaperSymlinkPath: (Quickshell.env("HOME") || "/home/delata") + "/.cache/current_wallpaper"
    readonly property string wallpaperPathFile: (Quickshell.env("HOME") || "/home/delata") + "/.cache/current_wallpaper_path"
    property string _resolvedWallpaperTarget: ""

    function _toFileUrl(absPath) {
        return "file://" + encodeURI(absPath).replace(/#/g, "%23").replace(/\?/g, "%3F");
    }

    function _applyWallpaperTarget(rawTarget) {
        var target = String(rawTarget || "").trim();
        if (target.length === 0) {
            if (root._resolvedWallpaperTarget !== "") {
                root._resolvedWallpaperTarget = "";
                wallImg.source = "";
            }
            return;
        }
        if (target !== root._resolvedWallpaperTarget) {
            root._resolvedWallpaperTarget = target;
            wallImg.source = root._toFileUrl(target);
        }
    }

    function refreshWallpaper() {
        if (!wallProbeProc.running) {
            wallProbeProc.running = true;
        }
    }

    FileView {
        id: wallPathView
        path: root.wallpaperPathFile
        watchChanges: true
        onFileChanged: wallPathView.reload()
        onLoaded: {
            var t = String(wallPathView.text() || "").trim();
            if (t.length > 0) {
                root._applyWallpaperTarget(t);
            } else {
                root.refreshWallpaper();
            }
        }
        onLoadFailed: root.refreshWallpaper()
    }

    Process {
        id: wallProbeProc
        command: ["readlink", "-f", root.wallpaperSymlinkPath]
        stdout: StdioCollector { id: wallProbeOut; waitForEnd: true }
        onExited: (code, status) => {
            if (code !== 0) {
                root._applyWallpaperTarget("");
                return;
            }
            root._applyWallpaperTarget(wallProbeOut.text);
        }
    }

    Timer {
        id: themeSyncDelay
        interval: 120
        repeat: false
        onTriggered: root.refreshWallpaper()
    }

    Connections {
        target: Deck
        function onAccentChanged() {
            if (root.visible) themeSyncDelay.restart();
        }
        function onBgChanged() {
            if (root.visible) themeSyncDelay.restart();
        }
    }

    Component.onCompleted: root.refreshWallpaper()
    onVisibleChanged: {
        if (root.visible) {
            wallPathView.reload();
            root.refreshWallpaper();
        }
    }

    HyprlandPreviewLogic {
        id: previewLogic
    }

    readonly property var _optionsById: {
        var list = SettingsService.options || [];
        var map = {};
        for (var i = 0; i < list.length; i++) {
            var o = list[i];
            if (o && o.id) map[o.id] = o;
        }
        return map;
    }

    function optVal(optId, fallback) {
        var drafts = SettingsService.draftValues;
        var resets = SettingsService.pendingResets;
        var opt = root._optionsById[optId];
        if (resets && resets.hasOwnProperty(optId)) {
            return (opt && opt.live_value !== undefined && opt.live_value !== null) ? opt.live_value : fallback;
        }
        if (drafts && drafts.hasOwnProperty(optId)) {
            return drafts[optId];
        }
        if (opt) {
            var eff = SettingsService.effectiveValue(opt);
            if (eff !== undefined && eff !== null) return eff;
        }
        return fallback;
    }

    readonly property int gapsInRaw: Math.round(Number(optVal("general.gaps_in", 8)))
    readonly property int gapsOutRaw: Math.round(Number(optVal("general.gaps_out", 15)))
    readonly property int borderSizeRaw: Math.round(Number(optVal("general.border_size", 2)))
    readonly property int roundingRaw: Math.round(Number(optVal("decoration.rounding", 10)))
    readonly property real activeOpacity: previewLogic.clamp(optVal("decoration.active_opacity", 1.0), 0.1, 1.0)
    readonly property real inactiveOpacity: previewLogic.clamp(optVal("decoration.inactive_opacity", 0.96), 0.1, 1.0)
    readonly property bool blurEnabled: !!optVal("decoration.blur.enabled", true)
    readonly property real blurSize: Number(optVal("decoration.blur.size", 6))
    readonly property real blurPasses: Number(optVal("decoration.blur.passes", 2))
    readonly property bool shadowEnabled: !!optVal("decoration.shadow.enabled", true)
    readonly property real shadowRange: Number(optVal("decoration.shadow.range", 18))
    readonly property color shadowColor: previewLogic.parseHyprColor(optVal("decoration.shadow.color", "0xee0b0e10"), "#cc000000")
    readonly property bool animEnabled: !!optVal("animations.enabled", true)

    readonly property string layoutName: String(optVal("general.layout", "dwindle"))
    readonly property real mfact: previewLogic.clamp(optVal("master.mfact", 0.55), 0.1, 0.9)
    readonly property int forceSplit: Math.round(Number(optVal("dwindle.force_split", 0)))
    readonly property string newStatus: String(optVal("master.new_status", "slave"))
    readonly property bool animateManualResizes: !!optVal("misc.animate_manual_resizes", false)
    readonly property bool resizeOnBorder: !!optVal("general.resize_on_border", false)

    property var previewWindows: [
        { id: 1, title: "Terminal" },
        { id: 2, title: "Browser" },
        { id: 3, title: "Editor" }
    ]
    property int _nextWinId: 4
    property int _lastSpawnedId: -1
    property real resizeDelta: 0.0
    property bool _isManualResizeTransition: false

    readonly property int activeWindowCount: root.section === "desktop"
        ? Math.max(1, Math.min(5, root.previewWindows.length))
        : 3
    readonly property bool rectPosAnimEnabled: root.animEnabled && (!root._isManualResizeTransition || root.animateManualResizes)

    function openPreviewWindow() {
        var list = root.previewWindows || [];
        if (list.length >= 5) return;
        var paletteTitles = ["Files", "Music", "Monitor", "Notes", "Terminal", "Browser", "Editor"];
        var wid = root._nextWinId;
        root._nextWinId = wid + 1;
        var winObj = { id: wid, title: paletteTitles[(wid - 1) % paletteTitles.length] };
        var next = list.slice();
        var insertFront = (root.layoutName === "master" && root.newStatus === "master")
            || (root.layoutName !== "master" && root.forceSplit === 1);
        root._isManualResizeTransition = false;
        root._lastSpawnedId = wid;
        if (insertFront) {
            next.unshift(winObj);
            root.previewWindows = next;
            root.focusedIndex = 0;
        } else {
            next.push(winObj);
            root.previewWindows = next;
            root.focusedIndex = next.length - 1;
        }
        spawnClearTimer.restart();
    }

    function closePreviewWindow() {
        var list = root.previewWindows || [];
        if (list.length <= 1) return;
        var idx = Math.max(0, Math.min(list.length - 1, root.focusedIndex));
        var next = list.slice();
        next.splice(idx, 1);
        root._isManualResizeTransition = false;
        root.previewWindows = next;
        root.focusedIndex = Math.max(0, Math.min(next.length - 1, idx));
    }

    function cycleTestResize() {
        root._isManualResizeTransition = true;
        if (Math.abs(root.resizeDelta) < 0.01) {
            root.resizeDelta = 0.14;
        } else if (root.resizeDelta > 0) {
            root.resizeDelta = -0.14;
        } else {
            root.resizeDelta = 0.0;
        }
        manualResizeTimer.restart();
    }

    Timer {
        id: spawnClearTimer
        interval: 260
        repeat: false
        onTriggered: root._lastSpawnedId = -1
    }

    Timer {
        id: manualResizeTimer
        interval: 280
        repeat: false
        onTriggered: root._isManualResizeTransition = false
    }

    readonly property int previewGapsIn: Math.max(0, Math.min(18, Math.round(gapsInRaw * 0.5)))
    readonly property int previewGapsOut: Math.max(2, Math.min(24, Math.round(gapsOutRaw * 0.45)))
    readonly property int previewBorderSize: Math.max(0, Math.min(6, borderSizeRaw))
    readonly property int previewRounding: Math.max(0, Math.min(18, Math.round(roundingRaw * 0.65)))
    readonly property real blurStrength: previewLogic.clamp((blurSize * (0.65 + blurPasses * 0.18)) / 22.0, 0.05, 1.0)
    readonly property real shadowBlur: previewLogic.clamp(shadowRange / 36.0, 0.05, 1.0)

    readonly property string summaryText: root.section === "desktop"
        ? (root.layoutName + (root.layoutName === "master"
            ? (" · mfact " + (root.mfact + root.resizeDelta).toFixed(2) + " · new " + root.newStatus)
            : (" · force_split " + root.forceSplit + " · " + root.activeWindowCount + " win")))
        : ("gaps " + root.gapsInRaw + "/" + root.gapsOutRaw
            + " · r" + root.roundingRaw
            + " · b" + root.borderSizeRaw
            + " · " + (root.blurEnabled ? "blur" : "no blur")
            + " · " + (root.shadowEnabled ? "shadow" : "no shadow"))

    readonly property var windowRects: previewLogic.computeWindowRects(
        workspaceArea.width,
        workspaceArea.height,
        root.layoutName,
        root.previewGapsIn,
        root.mfact,
        root.forceSplit,
        root.newStatus,
        root.activeWindowCount,
        root.section === "desktop" ? root.resizeDelta : 0.0
    )

    implicitHeight: cardCol.implicitHeight + Deck.space12 * 2
    height: implicitHeight
    radius: Deck.radiusMedium
    color: Deck.surface
    border.width: 1
    border.color: Deck.alpha(Deck.muted, 0.16)

    Column {
        id: cardCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: Deck.space12
        spacing: Deck.space8

        Item {
            id: previewHeaderBox
            readonly property bool allowSpread: true
            readonly property real rightNaturalWidth: root.section === "desktop"
                ? desktopActionsRow.implicitWidth
                : (cardCol.width >= 480 ? focusHintTxt.implicitWidth : 0)
            readonly property bool headerWrapped: rightNaturalWidth > 0
                && (titleGroupRow.implicitWidth + Deck.space12 + rightNaturalWidth > cardCol.width)

            width: parent.width
            implicitHeight: headerWrapped
                ? (titleGroupRow.height + Deck.space8 + (root.section === "desktop" ? desktopActionsRow.height : 0))
                : Math.max(titleGroupRow.height, root.section === "desktop" ? desktopActionsRow.height : focusHintTxt.implicitHeight)
            height: implicitHeight

            Row {
                id: titleGroupRow
                x: 0
                y: previewHeaderBox.headerWrapped
                    ? 0
                    : Math.max(0, Math.round((previewHeaderBox.height - height) / 2))
                height: 28
                spacing: Deck.space8

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Live Preview"
                    font.family: Deck.fontFamily
                    font.pixelSize: Deck.fontSizeSmall
                    font.weight: Font.DemiBold
                    color: Deck.fg
                }

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.min(summaryTxt.implicitWidth + 12, Math.max(80, cardCol.width - 104))
                    height: 20
                    radius: 4
                    color: Deck.elevated
                    border.width: 1
                    border.color: Deck.alpha(Deck.muted, 0.22)

                    Text {
                        id: summaryTxt
                        objectName: "elideOk"
                        anchors.fill: parent
                        anchors.leftMargin: 6
                        anchors.rightMargin: 6
                        verticalAlignment: Text.AlignVCenter
                        text: root.summaryText
                        font.family: Deck.fontFamily
                        font.pixelSize: 10
                        color: Deck.muted
                        elide: Text.ElideRight
                    }
                }
            }

            Row {
                id: desktopActionsRow
                visible: root.section === "desktop"
                x: previewHeaderBox.headerWrapped ? 0 : Math.max(0, previewHeaderBox.width - width)
                y: previewHeaderBox.headerWrapped
                    ? (titleGroupRow.height + Deck.space8)
                    : Math.max(0, Math.round((previewHeaderBox.height - height) / 2))
                height: 28
                spacing: Deck.space8

                ActionButton {
                    text: "+ Open"
                    compact: true
                    enabled: root.activeWindowCount < 5
                    onClicked: root.openPreviewWindow()
                }

                ActionButton {
                    text: "Close"
                    compact: true
                    enabled: root.activeWindowCount > 1
                    onClicked: root.closePreviewWindow()
                }

                ActionButton {
                    text: "Resize"
                    compact: true
                    variant: Math.abs(root.resizeDelta) > 0.01 ? "accent" : "neutral"
                    onClicked: root.cycleTestResize()
                }
            }

            Text {
                id: focusHintTxt
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                visible: root.section !== "desktop" && cardCol.width >= 480
                text: "Click a window to focus"
                font.family: Deck.fontFamily
                font.pixelSize: 10
                color: Deck.muted
            }
        }

        Rectangle {
            id: stage
            width: parent.width
            height: root.compactHeight
                ? Math.max(168, Math.min(204, Math.round(width * 0.24)))
                : Math.max(200, Math.min(340, Math.round(width * 0.34)))
            radius: Deck.radiusSmall
            clip: true
            color: Deck.bg
            border.width: 1
            border.color: Deck.alpha(Deck.muted, 0.24)

            // Wallpaper backdrop kept as sibling of workspaceArea for ShaderEffectSource
            Item {
                id: wallpaperLayer
                anchors.fill: parent

                Rectangle {
                    anchors.fill: parent
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: Deck.bg }
                        GradientStop { position: 0.55; color: Deck.elevated }
                        GradientStop { position: 1.0; color: Deck.alpha(Deck.accent, 0.28) }
                    }
                }

                Rectangle {
                    width: stage.width * 0.42
                    height: width
                    radius: width / 2
                    x: stage.width * 0.08
                    y: stage.height * 0.12
                    color: Deck.alpha(Deck.accent, 0.24)
                }

                Rectangle {
                    width: stage.width * 0.34
                    height: width
                    radius: width / 2
                    x: stage.width * 0.58
                    y: stage.height * 0.35
                    color: Deck.alpha(Deck.warning, 0.16)
                }

                Image {
                    id: wallImg
                    anchors.fill: parent
                    source: ""
                    cache: true
                    sourceSize.width: 960
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    visible: status === Image.Ready
                }
            }

            // Subtle mini top panel
            Rectangle {
                id: miniBar
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                height: 14
                color: Deck.alpha(Deck.bg, 0.72)

                Row {
                    anchors.left: parent.left
                    anchors.leftMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 4

                    Repeater {
                        model: 3
                        delegate: Rectangle {
                            required property int index
                            width: index === 0 ? 16 : 8
                            height: 6
                            radius: 3
                            color: index === 0 ? Deck.accent : Deck.alpha(Deck.muted, 0.45)
                        }
                    }
                }

                Rectangle {
                    anchors.centerIn: parent
                    width: 28
                    height: 5
                    radius: 2
                    color: Deck.alpha(Deck.fg, 0.45)
                }
            }

            Item {
                id: workspaceArea
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.top: miniBar.bottom
                anchors.leftMargin: root.previewGapsOut
                anchors.rightMargin: root.previewGapsOut
                anchors.bottomMargin: root.previewGapsOut
                anchors.topMargin: root.previewGapsOut

                Repeater {
                    model: 5
                    delegate: Item {
                        id: winFrame
                        required property int index
                        readonly property var winMeta: (root.section === "desktop" && root.previewWindows[index]) ? root.previewWindows[index] : null
                        readonly property int curWinId: winMeta ? winMeta.id : -1
                        property int lastWinId: -1
                        readonly property var rectData: root.windowRects[index] || ({ x: 0, y: 0, width: 80, height: 60, title: "Window", role: "split" })
                        readonly property string displayTitle: {
                            if (root.section === "desktop" && winMeta) {
                                return winMeta.title + ((root.layoutName === "master" && index === 0) ? " (Master)" : "");
                            }
                            return rectData.title;
                        }
                        readonly property bool isFocused: root.focusedIndex === index

                        visible: index < root.activeWindowCount
                        x: rectData.x
                        y: rectData.y
                        width: rectData.width
                        height: rectData.height
                        transformOrigin: Item.Center

                        onCurWinIdChanged: {
                            if (root.section === "desktop" && winMeta && curWinId === root._lastSpawnedId && curWinId !== lastWinId && root.animEnabled) {
                                spawnAnim.restart();
                            }
                            lastWinId = curWinId;
                        }

                        NumberAnimation {
                            id: spawnAnim
                            target: winFrame
                            property: "scale"
                            from: 0.86
                            to: 1.0
                            duration: 210
                            easing.type: Easing.OutBack
                        }

                        Behavior on x {
                            enabled: root.rectPosAnimEnabled
                            NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                        }
                        Behavior on y {
                            enabled: root.rectPosAnimEnabled
                            NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                        }
                        Behavior on width {
                            enabled: root.rectPosAnimEnabled
                            NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                        }
                        Behavior on height {
                            enabled: root.rectPosAnimEnabled
                            NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                        }

                        Rectangle {
                            id: shadowSrc
                            anchors.fill: parent
                            radius: root.previewRounding
                            color: Deck.surface
                            visible: false
                        }

                        MultiEffect {
                            anchors.fill: parent
                            visible: root.shadowEnabled && winFrame.width > 8 && winFrame.height > 8 && stage.width > 8 && stage.height > 8
                            source: shadowSrc
                            shadowEnabled: true
                            shadowColor: root.shadowColor
                            shadowBlur: root.shadowBlur
                            shadowVerticalOffset: 3
                            shadowHorizontalOffset: 0
                        }

                        ShaderEffectSource {
                            id: wallSlice
                            anchors.fill: parent
                            visible: false
                            sourceItem: wallpaperLayer
                            sourceRect: Qt.rect(
                                workspaceArea.x + winFrame.x,
                                workspaceArea.y + winFrame.y,
                                Math.max(1, winFrame.width),
                                Math.max(1, winFrame.height)
                            )
                            live: true
                        }

                        Rectangle {
                            id: blurMask
                            anchors.fill: parent
                            radius: root.previewRounding
                            color: "#ffffff"
                            visible: false
                            layer.enabled: true
                            layer.smooth: true
                        }

                        MultiEffect {
                            anchors.fill: parent
                            visible: root.blurEnabled && winFrame.width > 8 && winFrame.height > 8 && stage.width > 8 && stage.height > 8
                            source: wallSlice
                            blurEnabled: true
                            blurMax: 32
                            blur: root.blurStrength
                            maskEnabled: true
                            maskSource: blurMask
                            maskThresholdMin: 0.5
                            maskSpreadAtMin: 0.5
                            autoPaddingEnabled: false
                        }

                        // Translucent surface; Terminal (index 0) keeps slight base translucency so blur slider is obvious even at opacity=1.0
                        Rectangle {
                            id: winBody
                            anchors.fill: parent
                            radius: root.previewRounding
                            color: winFrame.isFocused ? Deck.surface : Deck.bg
                            opacity: (winFrame.isFocused ? root.activeOpacity : root.inactiveOpacity) * (winFrame.index === 0 ? 0.80 : 0.90)

                            Behavior on opacity {
                                enabled: root.animEnabled
                                NumberAnimation { duration: 150 }
                            }
                        }

                        // Crisp border frame
                        Rectangle {
                            anchors.fill: parent
                            radius: root.previewRounding
                            color: "transparent"
                            border.width: root.previewBorderSize
                            border.color: winFrame.isFocused ? Deck.accent : Deck.alpha(Deck.muted, 0.35)

                            Behavior on border.color {
                                enabled: root.animEnabled
                                ColorAnimation { duration: 150 }
                            }
                        }

                        // Minimal window chrome + skeleton content
                        Item {
                            anchors.fill: parent
                            anchors.margins: 8
                            clip: true

                            Text {
                                id: winTitleTxt
                                objectName: "elideOk"
                                visible: parent.width >= 40 && parent.height >= 16
                                width: parent.width
                                text: winFrame.displayTitle + (winFrame.isFocused && parent.width >= 100 ? " · active" : "")
                                font.family: Deck.fontFamily
                                font.pixelSize: 10
                                font.weight: winFrame.isFocused ? Font.DemiBold : Font.Normal
                                color: winFrame.isFocused ? Deck.accent : Deck.fg
                                elide: Text.ElideRight
                            }

                            Column {
                                visible: parent.height >= 40 && parent.width >= 50
                                anchors.top: winTitleTxt.bottom
                                anchors.topMargin: 6
                                anchors.left: parent.left
                                anchors.right: parent.right
                                spacing: 4

                                Rectangle {
                                    width: Math.min(parent.width, parent.width * 0.78)
                                    height: 4
                                    radius: 2
                                    color: Deck.alpha(winFrame.isFocused ? Deck.accent : Deck.muted, 0.32)
                                }

                                Rectangle {
                                    width: Math.min(parent.width, parent.width * 0.56)
                                    height: 4
                                    radius: 2
                                    color: Deck.alpha(Deck.muted, 0.22)
                                }

                                Rectangle {
                                    visible: parent.parent.height >= 64
                                    width: Math.min(parent.width, parent.width * 0.66)
                                    height: 4
                                    radius: 2
                                    color: Deck.alpha(Deck.muted, 0.18)
                                }
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.focusedIndex = winFrame.index
                        }
                    }
                }

                Rectangle {
                    id: splitDragHandle
                    visible: root.section === "desktop"
                        && root.resizeOnBorder
                        && root.activeWindowCount >= 2
                        && workspaceArea.width > 120
                        && workspaceArea.height > 48
                    readonly property var firstRect: root.windowRects[0] || ({ x: 0, width: 100 })
                    x: firstRect.x + firstRect.width + Math.round(root.previewGapsIn / 2) - Math.round(width / 2)
                    y: 0
                    width: 10
                    height: workspaceArea.height
                    radius: 4
                    color: splitDragMouse.containsMouse || splitDragMouse.pressed ? Deck.alpha(Deck.accent, 0.35) : "transparent"

                    Rectangle {
                        anchors.centerIn: parent
                        width: 2
                        height: Math.min(32, Math.max(12, parent.height * 0.25))
                        radius: 1
                        color: splitDragMouse.containsMouse || splitDragMouse.pressed ? Deck.accent : Deck.alpha(Deck.muted, 0.45)
                    }

                    MouseArea {
                        id: splitDragMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.SplitHCursor
                        property real startSceneX: 0
                        property real startDelta: 0
                        onPressed: function(mouse) {
                            startSceneX = mapToItem(workspaceArea, mouse.x, 0).x;
                            startDelta = root.resizeDelta;
                            root._isManualResizeTransition = true;
                        }
                        onPositionChanged: function(mouse) {
                            if (!pressed || workspaceArea.width <= 0) return;
                            var curX = mapToItem(workspaceArea, mouse.x, 0).x;
                            var dxRatio = (curX - startSceneX) / workspaceArea.width;
                            root.resizeDelta = previewLogic.clamp(startDelta + dxRatio, -0.22, 0.22);
                        }
                        onReleased: manualResizeTimer.restart()
                        onCanceled: manualResizeTimer.restart()
                    }
                }
            }
        }
    }
}
