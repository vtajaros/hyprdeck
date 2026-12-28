import QtQuick
import QtQuick.Controls
import "../theme"

Item {
    id: root

    readonly property bool isDropdownSelect: true

    property var model: []
    property string currentValue: ""
    property string fallbackLabel: ""
    property string placeholder: "Select..."
    property real dropdownWidth: 260
    property int maxVisibleItems: 8
    property bool searchable: false
    property string searchPlaceholder: "Search..."
    property string _searchText: ""
    readonly property alias popupOpened: menuPopup.opened
    readonly property alias popupContent: listView

    signal activated(string value, string label)

    readonly property var normalizedItems: {
        var raw = root.model || [];
        var out = [];
        var i = 0;
        var entry = null;
        for (i = 0; i < raw.length; i++) {
            entry = raw[i];
            if (entry === null || entry === undefined) continue;
            if (typeof entry === "object") {
                var valStr = String(entry.value !== undefined ? entry.value : (entry.label || ""));
                var lblStr = String(entry.label !== undefined ? entry.label : valStr);
                out.push({ label: lblStr, value: valStr });
            } else {
                var s = String(entry);
                out.push({ label: s, value: s });
            }
        }
        return out;
    }

    readonly property var filteredItems: {
        var items = root.normalizedItems;
        if (!root.searchable) return items;
        var q = root._searchText.trim().toLowerCase();
        if (q.length === 0) return items;
        var out = [];
        for (var i = 0; i < items.length; i++) {
            var it = items[i];
            if (it.label.toLowerCase().indexOf(q) !== -1 || it.value.toLowerCase().indexOf(q) !== -1) {
                out.push(it);
            }
        }
        return out;
    }

    readonly property string currentLabel: {
        var cur = String(root.currentValue || "");
        var items = root.normalizedItems;
        for (var i = 0; i < items.length; i++) {
            if (items[i].value === cur) return items[i].label;
        }
        return root.fallbackLabel.length > 0
            ? root.fallbackLabel
            : (cur.length > 0 ? cur : root.placeholder);
    }

    function openMenu() {
        var items = root.normalizedItems;
        if (items.length === 0) return;
        root._searchText = "";
        var searchExtra = root.searchable ? 38 : 0;
        var menuH = Math.min(items.length, root.maxVisibleItems) * 30 + 10 + searchExtra;
        var winItem = root;
        while (winItem && winItem.parent) {
            winItem = winItem.parent;
        }
        var winH = (winItem && winItem.height > 0) ? winItem.height : 800;
        var bottomY = root.mapToItem(null, 0, root.height).y;
        menuPopup.y = (bottomY + menuH + 12 > winH) ? (-menuH - 4) : (root.height + 4);
        menuPopup.open();
        if (root.searchable) {
            Qt.callLater(function() {
                if (menuPopup.opened) {
                    searchInput.forceActiveFocus();
                }
            });
        }
    }

    function closeMenu() {
        menuPopup.close();
    }

    implicitWidth: root.dropdownWidth
    implicitHeight: 30
    width: implicitWidth
    height: implicitHeight
    activeFocusOnTab: root.enabled
    opacity: root.enabled ? 1.0 : 0.45

    Behavior on opacity { NumberAnimation { duration: 100 } }

    Keys.onPressed: function(event) {
        if (!root.enabled) return;
        if (event.key === Qt.Key_Space || event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Down) {
            event.accepted = true;
            if (menuPopup.opened) {
                root.closeMenu();
            } else {
                root.openMenu();
            }
        }
    }

    Rectangle {
        id: triggerBox
        anchors.fill: parent
        radius: Deck.radiusSmall
        color: menuPopup.opened
            ? Deck.elevated
            : (triggerMa.containsMouse && root.enabled ? Deck.alpha(Deck.elevated, 0.9) : Deck.bg)
        border.width: 1
        border.color: (menuPopup.opened || root.activeFocus) ? Deck.accent : Deck.alpha(Deck.muted, 0.35)

        Behavior on color { ColorAnimation { duration: 100 } }
        Behavior on border.color { ColorAnimation { duration: 100 } }

        Text {
            id: selectedTxt
            objectName: "elideOk"
            anchors.left: parent.left
            anchors.right: chevronTxt.left
            anchors.leftMargin: 10
            anchors.rightMargin: 6
            anchors.verticalCenter: parent.verticalCenter
            text: root.currentLabel
            font.family: Deck.fontFamily
            font.pixelSize: Deck.fontSizeSmall
            font.weight: Font.Medium
            color: String(root.currentValue || "").length > 0 ? Deck.fg : Deck.muted
            elide: Text.ElideRight
        }

        Text {
            id: chevronTxt
            anchors.right: parent.right
            anchors.rightMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            text: menuPopup.opened ? "▴" : "▾"
            font.family: Deck.fontFamily
            font.pixelSize: Deck.fontSizeSmall
            color: Deck.muted
        }

        MouseArea {
            id: triggerMa
            anchors.fill: parent
            hoverEnabled: true
            enabled: root.enabled
            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: {
                if (menuPopup.opened) {
                    root.closeMenu();
                } else {
                    root.openMenu();
                }
            }
        }
    }

    Popup {
        id: menuPopup
        x: 0
        y: root.height + 4
        width: root.width
        padding: 4
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutsideParent
        onClosed: root._searchText = ""

        background: Rectangle {
            radius: Deck.radiusMedium
            color: Deck.elevated
            border.width: 1
            border.color: Deck.alpha(Deck.accent, 0.45)
        }

        contentItem: Column {
            width: Math.max(0, root.width - 8)
            spacing: root.searchable ? 4 : 0

            TextField {
                id: searchInput
                visible: root.searchable
                width: parent.width
                height: 30
                text: root._searchText
                onTextChanged: root._searchText = text
                placeholderText: root.searchPlaceholder
                placeholderTextColor: Deck.alpha(Deck.muted, 0.65)
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.fg
                leftPadding: 8
                rightPadding: 8
                verticalAlignment: TextInput.AlignVCenter
                Keys.onEscapePressed: menuPopup.close()
                background: Rectangle {
                    radius: Deck.radiusSmall
                    color: Deck.bg
                    border.width: 1
                    border.color: searchInput.activeFocus ? Deck.accent : Deck.alpha(Deck.muted, 0.3)
                }
            }

            Text {
                visible: root.searchable && root.filteredItems.length === 0
                width: parent.width
                height: 30
                verticalAlignment: Text.AlignVCenter
                horizontalAlignment: Text.AlignHCenter
                text: "No matching options"
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.muted
            }

            ListView {
                id: listView
                width: parent.width
                implicitWidth: Math.max(0, root.width - 8)
                implicitHeight: Math.min(contentHeight, root.maxVisibleItems * 30)
                height: implicitHeight
                visible: root.filteredItems.length > 0
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                model: root.filteredItems

                ScrollBar.vertical: ScrollBar {
                    policy: listView.contentHeight > listView.height ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff
                }

                delegate: Rectangle {
                    id: optRow
                    required property var modelData
                    required property int index
                    objectName: "optRow_" + index
                    readonly property bool isCurrent: optRow.modelData.value === String(root.currentValue || "")

                    width: listView.width
                    height: 30
                    radius: Deck.radiusSmall
                    color: optMa.containsMouse
                        ? Deck.alpha(Deck.accent, 0.18)
                        : (optRow.isCurrent ? Deck.alpha(Deck.accent, 0.1) : "transparent")

                    Row {
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        spacing: 6

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 14
                            text: optRow.isCurrent ? "✓" : ""
                            font.family: Deck.fontFamily
                            font.pixelSize: Deck.fontSizeSmall
                            font.weight: Font.Bold
                            color: Deck.accent
                        }

                        Text {
                            objectName: "elideOk"
                            anchors.verticalCenter: parent.verticalCenter
                            width: Math.max(0, parent.width - 20)
                            text: optRow.modelData.label
                            font.family: Deck.fontFamily
                            font.pixelSize: Deck.fontSizeSmall
                            font.weight: optRow.isCurrent ? Font.DemiBold : Font.Normal
                            color: optRow.isCurrent ? Deck.accent : Deck.fg
                            elide: Text.ElideRight
                        }
                    }

                    MouseArea {
                        id: optMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            var val = optRow.modelData.value;
                            var lbl = optRow.modelData.label;
                            menuPopup.close();
                            root.activated(val, lbl);
                        }
                    }
                }
            }
        }
    }
}
