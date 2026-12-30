pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic
import Quickshell
import "theme"
import "services"
import "components"
import "components/ShortcutGrouping.js" as ShortcutGrouping

FloatingWindow {
    id: win

    title: "HyprDeck Keybind Cheatsheet"
    implicitWidth: 960
    implicitHeight: 700
    minimumSize: Qt.size(560, 440)
    color: "transparent"
    visible: Deck.env("START_HIDDEN") !== "1"

    readonly property bool keepAlive: Deck.env("KEEP_ALIVE") === "1"
    readonly property int idleExitSec: {
        var raw = Deck.env("CHEATSHEET_IDLE_EXIT_SEC");
        if (raw === "") return 300;
        var n = parseInt(raw, 10);
        return isNaN(n) ? 300 : Math.max(0, n);
    }
    readonly property bool _canIdleExit: win.keepAlive
        && win.idleExitSec > 0
        && !win.visible
        && !win.reopening

    property bool reopening: false
    property bool pinned: false
    property bool _hasBeenFocused: false
    property string searchText: ""
    property alias rootSurfaceRef: rootSurface
    readonly property bool windowActive: !!(rootSurface.Window && rootSurface.Window.active)
    readonly property bool twoColumnLayout: rootSurface.width >= 760

    readonly property var cheatsheetData: ShortcutGrouping.buildCheatsheetColumns(
        KeybindData.binds,
        win.searchText
    )

    function scrollListBy(deltaY) {
        var maxY = Math.max(0, contentFlick.contentHeight - contentFlick.height);
        var nextY = Math.max(0, Math.min(maxY, contentFlick.contentY + deltaY));
        contentFlick.contentY = nextY;
    }

    function openWindow() {
        focusLossTimer.stop();
        win.reopening = true;
        win.pinned = false;
        win._hasBeenFocused = false;
        win.visible = false;
        reopenTimer.restart();
        if (!KeybindData.loading) {
            KeybindData.reload();
        }
    }

    function closeWindow() {
        reopenTimer.stop();
        focusLossTimer.stop();
        focusInputTimer.stop();
        win.reopening = false;
        win.pinned = false;
        win._hasBeenFocused = false;
        if (win.keepAlive) {
            win.visible = false;
        } else {
            Qt.quit();
        }
    }

    function toggleWindow() {
        if (win.backingWindowVisible) {
            win.closeWindow();
        } else {
            win.openWindow();
        }
    }

    function openHyprDeckKeybinds() {
        var settingsScript = KeybindData.rootPath + "/scripts/hyprdeck-settings";
        win.closeWindow();
        Quickshell.execDetached([settingsScript, "--open", "--page", "keyboard"]);
    }

    onClosed: {
        if (win.reopening) {
            return;
        }
        focusLossTimer.stop();
        win.pinned = false;
        win._hasBeenFocused = false;
        if (win.keepAlive) {
            win.visible = false;
        }
    }

    onVisibleChanged: {
        if (win.visible) {
            Deck.refreshTheme();
            win._hasBeenFocused = false;
            searchInput.text = "";
            win.searchText = "";
            contentFlick.contentY = 0;
            focusInputTimer.restart();
        } else {
            focusLossTimer.stop();
            focusInputTimer.stop();
        }
    }

    onWindowActiveChanged: {
        if (win.windowActive) {
            win._hasBeenFocused = true;
            focusLossTimer.stop();
            searchInput.forceActiveFocus();
        } else if (win.visible && !win.reopening && !win.pinned && win._hasBeenFocused) {
            focusLossTimer.restart();
        }
    }

    onSearchTextChanged: {
        contentFlick.contentY = 0;
    }

    Timer {
        id: reopenTimer
        interval: 16
        repeat: false
        onTriggered: {
            win.visible = true;
            win.reopening = false;
        }
    }

    Timer {
        id: focusInputTimer
        interval: 40
        repeat: false
        onTriggered: {
            if (win.visible) {
                searchInput.forceActiveFocus();
            }
        }
    }

    Timer {
        id: focusLossTimer
        interval: 140
        repeat: false
        onTriggered: {
            if (!win.windowActive && win.visible && !win.reopening && !win.pinned) {
                win.closeWindow();
            }
        }
    }

    Timer {
        id: idleExitTimer
        interval: Math.max(1000, win.idleExitSec * 1000)
        repeat: false
        running: win._canIdleExit
        onTriggered: {
            if (win._canIdleExit) {
                Qt.quit();
            }
        }
    }

    Shortcut {
        sequence: "Escape"
        context: Qt.WindowShortcut
        onActivated: {
            if (searchInput.text.length > 0) {
                searchInput.text = "";
                searchInput.forceActiveFocus();
            } else {
                win.closeWindow();
            }
        }
    }

    Shortcut {
        sequence: "Down"
        context: Qt.WindowShortcut
        onActivated: win.scrollListBy(64)
    }

    Shortcut {
        sequence: "Up"
        context: Qt.WindowShortcut
        onActivated: win.scrollListBy(-64)
    }

    Shortcut {
        sequence: "PgDown"
        context: Qt.WindowShortcut
        onActivated: win.scrollListBy(Math.max(200, contentFlick.height - 80))
    }

    Shortcut {
        sequence: "PgUp"
        context: Qt.WindowShortcut
        onActivated: win.scrollListBy(-Math.max(200, contentFlick.height - 80))
    }

    // Reusable Category Card component with sculpted tactile keycaps
    Component {
        id: categoryCardComponent

        Rectangle {
            id: card
            property var groupData: ({ title: "", icon: "", count: 0, items: [] })
            width: parent ? parent.width : 420
            height: cardCol.implicitHeight
            radius: 12
            color: Deck.alpha(Deck.surface, 0.88)
            border.width: 1
            border.color: Deck.alpha(Deck.fg, 0.09)

            Column {
                id: cardCol
                width: parent.width

                // Category header
                Item {
                    width: parent.width
                    height: 44

                    Row {
                        anchors.left: parent.left
                        anchors.leftMargin: 16
                        anchors.right: cardCountText.left
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 9

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: card.groupData.icon || ""
                            font.family: Deck.iconFontFamily
                            font.pixelSize: 16
                            color: Deck.accent
                        }

                        Text {
                            objectName: "elideOk"
                            anchors.verticalCenter: parent.verticalCenter
                            width: Math.min(implicitWidth, Math.max(40, parent.width - 26))
                            text: card.groupData.title || ""
                            font.family: Deck.headingFontFamily
                            font.pixelSize: 15
                            font.weight: Font.Bold
                            color: Deck.fg
                            elide: Text.ElideRight
                        }
                    }

                    Text {
                        id: cardCountText
                        anchors.right: parent.right
                        anchors.rightMargin: 16
                        anchors.verticalCenter: parent.verticalCenter
                        text: String(card.groupData.count || 0)
                        font.family: Deck.monoFontFamily
                        font.pixelSize: 12
                        font.weight: Font.Medium
                        color: Deck.alpha(Deck.muted, 0.85)
                    }

                    Rectangle {
                        anchors.bottom: parent.bottom
                        anchors.left: parent.left
                        anchors.right: parent.right
                        height: 1
                        color: Deck.alpha(Deck.fg, 0.07)
                    }
                }

                // Display-only shortcut rows
                Repeater {
                    model: card.groupData.items || []

                    delegate: Item {
                        id: rowItem
                        required property var modelData
                        required property int index
                        width: cardCol.width
                        height: 44

                        // Subtle horizontal padding container
                        Item {
                            anchors.fill: parent
                            anchors.leftMargin: 16
                            anchors.rightMargin: 14

                            // Description text (left)
                            Text {
                                objectName: "elideOk"
                                anchors.left: parent.left
                                anchors.right: keyCluster.left
                                anchors.rightMargin: 12
                                anchors.verticalCenter: parent.verticalCenter
                                text: rowItem.modelData.description || ""
                                font.family: Deck.fontFamily
                                font.pixelSize: 15
                                font.weight: Font.Normal
                                color: Deck.alpha(Deck.fg, 0.94)
                                elide: Text.ElideRight
                            }

                            // Sculpted mechanical-style keycap cluster (right)
                            Row {
                                id: keyCluster
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 4

                                Repeater {
                                    model: rowItem.modelData.keys || []

                                    delegate: Row {
                                        id: capRoot
                                        required property var modelData
                                        required property int index
                                        readonly property bool isMod: !!(capRoot.modelData && capRoot.modelData.isModifier)
                                        readonly property string capText: (capRoot.modelData && capRoot.modelData.label) ? String(capRoot.modelData.label) : ""
                                        spacing: 4

                                        Text {
                                            visible: capRoot.index > 0
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: "+"
                                            font.family: Deck.fontFamily
                                            font.pixelSize: 11
                                            font.weight: Font.Medium
                                            color: Deck.alpha(Deck.muted, 0.48)
                                        }

                                        Item {
                                            width: Math.max(28, Math.min(130, capLabel.implicitWidth + 16))
                                            height: 28

                                            // Outer sculpted bevel lip (bottom 2px gives tactile key depth)
                                            Rectangle {
                                                anchors.fill: parent
                                                radius: 6
                                                color: capRoot.isMod
                                                    ? Qt.darker(Deck.accent, 2.2)
                                                    : Qt.darker(Deck.bg, 1.4)
                                                border.width: 1
                                                border.color: capRoot.isMod
                                                    ? Deck.alpha(Deck.accent, 0.55)
                                                    : Deck.alpha(Deck.fg, 0.14)

                                                // Inner elevated key face (opaque-tinted for crisp text contrast)
                                                Rectangle {
                                                    anchors.fill: parent
                                                    anchors.bottomMargin: 2
                                                    radius: 5
                                                    color: capRoot.isMod
                                                        ? Qt.tint(Deck.surface, Deck.alpha(Deck.accent, 0.16))
                                                        : Deck.elevated
                                                    border.width: 1
                                                    border.color: capRoot.isMod
                                                        ? Deck.alpha(Deck.accent, 0.42)
                                                        : Deck.alpha(Deck.fg, 0.14)

                                                    Text {
                                                        id: capLabel
                                                        objectName: "elideOk"
                                                        anchors.centerIn: parent
                                                        width: Math.min(parent.width - 8, implicitWidth)
                                                        text: capRoot.capText
                                                        font.family: Deck.monoFontFamily
                                                        font.pixelSize: 13
                                                        font.weight: Font.DemiBold
                                                        color: capRoot.isMod ? Deck.accent : Deck.fg
                                                        elide: Text.ElideRight
                                                        horizontalAlignment: Text.AlignHCenter
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            // Subtle row divider
                            Rectangle {
                                visible: rowItem.index < ((card.groupData.items ? card.groupData.items.length : 0) - 1)
                                anchors.bottom: parent.bottom
                                anchors.left: parent.left
                                anchors.right: parent.right
                                height: 1
                                color: Deck.alpha(Deck.fg, 0.055)
                            }
                        }
                    }
                }
            }
        }
    }

    // Translucent frosted canvas (Hyprland blurs behind the alpha background while text stays crisp)
    Rectangle {
        id: rootSurface
        anchors.fill: parent
        color: Deck.alpha(Deck.bg, 0.94)

        // Sleek unified header: keyboard emblem + large search bar + count hint + Pin & Gear
        Rectangle {
            id: headerBar
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: 66
            color: Deck.alpha(Deck.surface, 0.78)
            z: 2

            // Keyboard emblem
            Rectangle {
                id: emblemBox
                anchors.left: parent.left
                anchors.leftMargin: 18
                anchors.verticalCenter: parent.verticalCenter
                width: 36
                height: 36
                radius: 9
                color: Deck.alpha(Deck.accent, 0.16)
                border.width: 1
                border.color: Deck.alpha(Deck.accent, 0.32)

                Text {
                    anchors.centerIn: parent
                    text: ""
                    font.family: Deck.iconFontFamily
                    font.pixelSize: 17
                    color: Deck.accent
                }
            }

            // Generous live search input
            Rectangle {
                id: searchBox
                anchors.left: emblemBox.right
                anchors.leftMargin: 12
                anchors.right: headerActions.left
                anchors.rightMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                height: 40
                radius: 9
                color: Deck.alpha(Deck.bg, 0.65)
                border.width: 1
                border.color: searchInput.activeFocus
                    ? Deck.alpha(Deck.accent, 0.72)
                    : Deck.alpha(Deck.fg, 0.12)

                Behavior on border.color {
                    ColorAnimation { duration: 120 }
                }

                Text {
                    id: searchIcon
                    anchors.left: parent.left
                    anchors.leftMargin: 13
                    anchors.verticalCenter: parent.verticalCenter
                    text: ""
                    font.family: Deck.iconFontFamily
                    font.pixelSize: 14
                    color: searchInput.activeFocus ? Deck.accent : Deck.muted
                }

                TextInput {
                    id: searchInput
                    anchors.left: searchIcon.right
                    anchors.leftMargin: 10
                    anchors.right: searchRightTrail.left
                    anchors.rightMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    font.family: Deck.fontFamily
                    font.pixelSize: 15
                    color: Deck.fg
                    selectByMouse: true
                    selectionColor: Deck.alpha(Deck.accent, 0.35)
                    selectedTextColor: Deck.fg
                    clip: true
                    onTextChanged: win.searchText = text

                    Text {
                        objectName: "elideOk"
                        anchors.fill: parent
                        text: "Search shortcuts, apps, or keys..."
                        font.family: Deck.fontFamily
                        font.pixelSize: 15
                        color: Deck.alpha(Deck.muted, 0.65)
                        elide: Text.ElideRight
                        visible: !searchInput.text && !searchInput.inputMethodComposing
                    }
                }

                Row {
                    id: searchRightTrail
                    anchors.right: parent.right
                    anchors.rightMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 8

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        visible: !KeybindData.loading && !KeybindData.error
                        text: win.searchText.trim().length > 0
                            ? (win.cheatsheetData.totalVisible + (win.cheatsheetData.totalVisible === 1 ? " match" : " matches"))
                            : (win.cheatsheetData.totalVisible + " shortcuts")
                        font.family: Deck.monoFontFamily
                        font.pixelSize: 12
                        color: Deck.alpha(Deck.muted, 0.75)
                    }

                    Rectangle {
                        id: clearSearchBtn
                        anchors.verticalCenter: parent.verticalCenter
                        width: 22
                        height: 22
                        radius: 11
                        visible: searchInput.text.length > 0
                        color: clearSearchMouse.containsMouse ? Deck.elevated : Deck.alpha(Deck.muted, 0.16)

                        Text {
                            anchors.centerIn: parent
                            text: ""
                            font.family: Deck.iconFontFamily
                            font.pixelSize: 11
                            color: Deck.fg
                        }

                        MouseArea {
                            id: clearSearchMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                searchInput.text = "";
                                searchInput.forceActiveFocus();
                            }
                        }
                    }
                }
            }

            // Header utility icons: Pin + Gear
            Row {
                id: headerActions
                anchors.right: parent.right
                anchors.rightMargin: 18
                anchors.verticalCenter: parent.verticalCenter
                spacing: 8

                IconButton {
                    id: pinBtn
                    implicitWidth: 36
                    implicitHeight: 36
                    iconText: ""
                    iconPixelSize: 15
                    variant: win.pinned ? "accent" : "subtle"
                    tooltipText: win.pinned ? "Unpin (auto-close when clicking outside)" : "Pin open"
                    onClicked: {
                        win.pinned = !win.pinned;
                        searchInput.forceActiveFocus();
                    }
                }

                IconButton {
                    id: settingsGearBtn
                    implicitWidth: 36
                    implicitHeight: 36
                    iconText: ""
                    iconPixelSize: 16
                    variant: "subtle"
                    tooltipText: "Open Keybinds in HyprDeck Settings"
                    onClicked: win.openHyprDeckKeybinds()
                }
            }

            Rectangle {
                anchors.bottom: parent.bottom
                anchors.left: parent.left
                anchors.right: parent.right
                height: 1
                color: Deck.alpha(Deck.accent, 0.18)
            }
        }

        // Scrollable 2-column category deck
        Item {
            id: bodyArea
            anchors.top: headerBar.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom

            Flickable {
                id: contentFlick
                anchors.fill: parent
                clip: true
                contentWidth: width
                contentHeight: deckContainer.height + 34
                boundsBehavior: Flickable.StopAtBounds
                visible: !KeybindData.loading && !KeybindData.error && win.cheatsheetData.groups.length > 0

                ScrollBar.vertical: ScrollBar {
                    policy: ScrollBar.AsNeeded
                }

                Item {
                    id: deckContainer
                    x: 18
                    y: 16
                    width: Math.max(200, contentFlick.width - 36)
                    height: win.twoColumnLayout
                        ? Math.max(leftColumn.implicitHeight, rightColumn.implicitHeight)
                        : singleColumn.implicitHeight

                    // 2-Column balanced masonry deck (Apps & Launchers top-left, Window Management top-right)
                    Row {
                        visible: win.twoColumnLayout
                        width: parent.width
                        spacing: 16

                        Column {
                            id: leftColumn
                            width: Math.floor((parent.width - 16) / 2)
                            spacing: 14

                            Repeater {
                                model: win.cheatsheetData.leftGroups || []
                                delegate: Loader {
                                    required property var modelData
                                    width: leftColumn.width
                                    sourceComponent: categoryCardComponent
                                    onLoaded: {
                                        if (item) item.groupData = modelData;
                                    }
                                    onModelDataChanged: {
                                        if (item) item.groupData = modelData;
                                    }
                                }
                            }
                        }

                        Column {
                            id: rightColumn
                            width: parent.width - leftColumn.width - 16
                            spacing: 14

                            Repeater {
                                model: win.cheatsheetData.rightGroups || []
                                delegate: Loader {
                                    required property var modelData
                                    width: rightColumn.width
                                    sourceComponent: categoryCardComponent
                                    onLoaded: {
                                        if (item) item.groupData = modelData;
                                    }
                                    onModelDataChanged: {
                                        if (item) item.groupData = modelData;
                                    }
                                }
                            }
                        }
                    }

                    // Responsive 1-column fallback if user resizes window narrow
                    Column {
                        id: singleColumn
                        visible: !win.twoColumnLayout
                        width: parent.width
                        spacing: 14

                        Repeater {
                            model: win.cheatsheetData.groups || []
                            delegate: Loader {
                                required property var modelData
                                width: singleColumn.width
                                sourceComponent: categoryCardComponent
                                onLoaded: {
                                    if (item) item.groupData = modelData;
                                }
                                onModelDataChanged: {
                                    if (item) item.groupData = modelData;
                                }
                            }
                        }
                    }
                }
            }

            // Loading state
            Column {
                anchors.centerIn: parent
                spacing: Deck.space8
                visible: KeybindData.loading

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "Loading shortcuts..."
                    font.family: Deck.fontFamily
                    font.pixelSize: 15
                    color: Deck.muted
                }
            }

            // Error state
            EmptyState {
                anchors.fill: parent
                visible: !KeybindData.loading && KeybindData.error.length > 0
                icon: ""
                title: "Could not load keybindings"
                message: KeybindData.error
            }

            // Empty search state
            EmptyState {
                anchors.fill: parent
                visible: !KeybindData.loading && !KeybindData.error && win.cheatsheetData.groups.length === 0
                icon: ""
                title: win.searchText.trim().length > 0 ? "No matching shortcuts" : "No keybindings found"
                message: win.searchText.trim().length > 0
                    ? "Try another keyword or press Esc to clear search."
                    : "Click the gear icon to configure shortcuts in HyprDeck Settings."
            }
        }
    }
}
