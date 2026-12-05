import QtQuick
import QtQuick.Controls.Basic
import "../theme"
import "../theme/ThemeLogic.js" as ThemeLogic
import "../shared_components"
import "../services"

Rectangle {
    id: root

    property bool open: false
    property string mode: "general" // "general" | "heading" | "small" | "mono" | "all"
    property string roleTitle: "General"
    property string draftFamily: Deck.defaultFontFamily
    property int draftSize: 13
    property int minSize: 10
    property int maxSize: 18

    readonly property var filteredFonts: ThemeLogic.filterFontList(
        FontService.installedFonts,
        fontSearch.text
    )

    function openForRole(roleId) {
        var r = String(roleId || "general");
        root.mode = r;
        if (r === "heading") {
            root.roleTitle = "Headings";
            root.draftFamily = Deck.headingFontFamily;
            root.minSize = 12;
            root.maxSize = 26;
            root.draftSize = Deck.headingFontSize;
        } else if (r === "small") {
            root.roleTitle = "Small";
            root.draftFamily = Deck.smallFontFamily;
            root.minSize = 9;
            root.maxSize = 16;
            root.draftSize = Deck.smallFontSize;
        } else if (r === "mono") {
            root.roleTitle = "Fixed Width";
            root.draftFamily = Deck.monoFontFamily;
            root.minSize = 9;
            root.maxSize = 18;
            root.draftSize = Deck.monoFontSize;
        } else if (r === "all") {
            root.roleTitle = "All Fonts";
            root.draftFamily = Deck.fontFamily;
            root.minSize = 10;
            root.maxSize = 18;
            root.draftSize = Deck.baseFontSize;
        } else {
            root.mode = "general";
            root.roleTitle = "General";
            root.draftFamily = Deck.fontFamily;
            root.minSize = 10;
            root.maxSize = 18;
            root.draftSize = Deck.baseFontSize;
        }
        fontSearch.text = "";
        FontService.ensureLoaded();
        root.open = true;
        dialogBox.forceActiveFocus();
    }

    function close() {
        root.open = false;
    }

    function applySelection() {
        if (root.mode === "all") {
            Deck.setAllFonts(root.draftFamily, root.draftSize);
        } else {
            Deck.setRoleFont(root.mode, root.draftFamily, root.draftSize);
        }
        root.close();
    }

    visible: root.open
    color: Deck.alpha(Deck.bg, 0.72)

    MouseArea {
        anchors.fill: parent
        onClicked: root.close()
    }

    Rectangle {
        id: dialogBox
        anchors.centerIn: parent
        width: Math.min(540, parent.width - Deck.space24)
        height: Math.min(560, parent.height - Deck.space24)
        radius: Deck.radius
        color: Deck.surface
        border.width: 1
        border.color: Deck.accent
        focus: root.open

        Keys.onEscapePressed: function(event) {
            root.close();
            event.accepted = true;
        }

        // Eat clicks inside the dialog so backdrop MouseArea does not close it
        MouseArea {
            anchors.fill: parent
        }

        Column {
            id: dialogCol
            anchors.fill: parent
            anchors.margins: Deck.space16
            spacing: Deck.space12

            // Header
            Item {
                width: parent.width
                height: Math.max(30, headerTitleCol.implicitHeight)

                Column {
                    id: headerTitleCol
                    anchors.left: parent.left
                    anchors.right: headerBtns.left
                    anchors.rightMargin: Deck.space8
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 2

                    Text {
                        objectName: "elideOk"
                        width: parent.width
                        text: root.mode === "all"
                            ? "Adjust All Fonts"
                            : ("Choose " + root.roleTitle + " Font")
                        font.family: Deck.headingFontFamily
                        font.pixelSize: Deck.fontSizeLarge
                        font.weight: Font.Bold
                        color: Deck.fg
                        elide: Text.ElideRight
                    }

                    Text {
                        objectName: "elideOk"
                        width: parent.width
                        text: FontService.loading
                            ? "Scanning installed system fonts..."
                            : (root.filteredFonts.length + " of " + FontService.installedFonts.length + " installed families")
                        font.family: Deck.smallFontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        color: Deck.muted
                        elide: Text.ElideRight
                    }
                }

                Row {
                    id: headerBtns
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Deck.space8

                    IconButton {
                        iconText: "󰑐"
                        circular: true
                        spinning: FontService.loading
                        tooltipText: FontService.loading ? "Scanning..." : "Rescan fonts"
                        implicitWidth: 30
                        implicitHeight: 30
                        iconPixelSize: 15
                        enabled: !FontService.loading
                        onClicked: FontService.reload()
                    }

                    IconButton {
                        iconText: "󰅖"
                        circular: true
                        tooltipText: "Close"
                        implicitWidth: 30
                        implicitHeight: 30
                        iconPixelSize: 15
                        onClicked: root.close()
                    }
                }
            }

            SearchField {
                id: fontSearch
                width: parent.width
                placeholder: "Search installed font families..."
            }

            Rectangle {
                visible: FontService.error.length > 0
                width: parent.width
                height: errTxt.implicitHeight + 12
                radius: Deck.radiusSmall
                color: Deck.alpha(Deck.warning, 0.14)
                border.width: 1
                border.color: Deck.alpha(Deck.warning, 0.45)

                Text {
                    id: errTxt
                    anchors.fill: parent
                    anchors.margins: 6
                    text: FontService.error
                    font.family: Deck.smallFontFamily
                    font.pixelSize: Deck.fontSizeSmall
                    color: Deck.warning
                    wrapMode: Text.WordWrap
                }
            }

            // Font family list
            Rectangle {
                width: parent.width
                height: Math.max(120, dialogCol.height - 255 - (FontService.error.length > 0 ? (errTxt.implicitHeight + 24) : 0))
                radius: Deck.radiusSmall
                color: Deck.bg
                border.width: 1
                border.color: Deck.alpha(Deck.muted, 0.2)

                EmptyState {
                    visible: !FontService.loading && root.filteredFonts.length === 0
                    anchors.fill: parent
                    title: "No matching fonts"
                    message: "Try a different font family name."
                }

                ListView {
                    id: fontList
                    visible: root.filteredFonts.length > 0
                    anchors.fill: parent
                    anchors.margins: 6
                    clip: true
                    spacing: 4
                    boundsBehavior: Flickable.StopAtBounds
                    model: root.filteredFonts

                    ScrollBar.vertical: ScrollBar {
                        policy: fontList.contentHeight > fontList.height ? ScrollBar.AlwaysOn : ScrollBar.AsNeeded
                        width: 8
                        contentItem: Rectangle {
                            implicitWidth: 6
                            radius: 3
                            color: Deck.alpha(Deck.muted, 0.45)
                        }
                        background: Rectangle {
                            implicitWidth: 8
                            color: "transparent"
                        }
                    }

                    delegate: Rectangle {
                        id: fontDelegate
                        required property string modelData
                        readonly property bool isSelected: root.draftFamily === modelData
                        readonly property bool allowSpread: true

                        width: Math.max(80, fontList.width - 12)
                        height: 36
                        radius: Deck.radiusSmall
                        color: isSelected
                            ? Deck.alpha(Deck.accent, 0.20)
                            : (fontMa.containsMouse ? Deck.elevated : Deck.alpha(Deck.surface, 0.55))
                        border.width: 1
                        border.color: isSelected
                            ? Deck.accent
                            : (fontMa.containsMouse ? Deck.alpha(Deck.muted, 0.35) : Deck.alpha(Deck.muted, 0.14))

                        Behavior on color { ColorAnimation { duration: 90 } }

                        Text {
                            objectName: "elideOk"
                            anchors.left: parent.left
                            anchors.leftMargin: Deck.space12
                            anchors.right: sampleTxt.visible ? sampleTxt.left : parent.right
                            anchors.rightMargin: Deck.space12
                            anchors.verticalCenter: parent.verticalCenter
                            text: fontDelegate.modelData
                            font.family: fontDelegate.modelData
                            font.pixelSize: Deck.fontSize
                            font.weight: fontDelegate.isSelected ? Font.DemiBold : Font.Normal
                            color: fontDelegate.isSelected ? Deck.accent : Deck.fg
                            elide: Text.ElideRight
                        }

                        Text {
                            id: sampleTxt
                            visible: fontDelegate.width >= 320
                            anchors.right: parent.right
                            anchors.rightMargin: Deck.space12
                            anchors.verticalCenter: parent.verticalCenter
                            text: fontDelegate.isSelected ? "Selected · Aa 0123" : "Aa Bb 0123"
                            font.family: fontDelegate.modelData
                            font.pixelSize: Deck.fontSizeSmall
                            font.weight: fontDelegate.isSelected ? Font.DemiBold : Font.Normal
                            color: fontDelegate.isSelected ? Deck.accent : Deck.muted
                        }

                        MouseArea {
                            id: fontMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.draftFamily = fontDelegate.modelData
                            onDoubleClicked: {
                                root.draftFamily = fontDelegate.modelData;
                                root.applySelection();
                            }
                        }
                    }
                }
            }

            // Size selector row
            Item {
                width: parent.width
                height: 32

                Text {
                    id: sizeLbl
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.mode === "all" ? "Base Size:" : "Size:"
                    font.family: Deck.fontFamily
                    font.pixelSize: Deck.fontSize
                    font.weight: Font.DemiBold
                    color: Deck.fg
                }

                Row {
                    id: sizeControls
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 6

                    Rectangle {
                        id: sizeTrack
                        width: Math.max(64, Math.min(200, dialogCol.width - sizeLbl.implicitWidth - 136))
                        height: 6
                        radius: 3
                        anchors.verticalCenter: parent.verticalCenter
                        color: Deck.elevated

                        readonly property real ratio: {
                            var span = root.maxSize - root.minSize;
                            if (span <= 0) return 0;
                            return Math.max(0, Math.min(1, (root.draftSize - root.minSize) / span));
                        }

                        Rectangle {
                            width: parent.width * parent.ratio
                            height: parent.height
                            radius: 3
                            color: Deck.accent
                        }

                        Rectangle {
                            width: 14
                            height: 14
                            radius: 7
                            anchors.verticalCenter: parent.verticalCenter
                            x: Math.max(0, Math.min(parent.width - width, parent.width * parent.ratio - width / 2))
                            color: Deck.fg
                            border.width: 1
                            border.color: Deck.accent
                        }

                        MouseArea {
                            anchors.fill: parent
                            anchors.margins: -6
                            cursorShape: Qt.PointingHandCursor
                            function applyX(mx) {
                                var r = Math.max(0, Math.min(1, mx / sizeTrack.width));
                                var raw = root.minSize + r * (root.maxSize - root.minSize);
                                root.draftSize = ThemeLogic.clampFontSize(raw, root.minSize, root.maxSize, root.draftSize);
                            }
                            onPressed: function(mouse) { applyX(mouse.x); }
                            onPositionChanged: function(mouse) {
                                if (pressed) applyX(mouse.x);
                            }
                        }
                    }

                    ActionButton {
                        text: "-"
                        compact: true
                        implicitWidth: 28
                        enabled: root.draftSize > root.minSize
                        onClicked: root.draftSize = Math.max(root.minSize, root.draftSize - 1)
                    }

                    Rectangle {
                        width: 48
                        height: 28
                        radius: Deck.radiusSmall
                        color: Deck.bg
                        border.width: 1
                        border.color: Deck.alpha(Deck.muted, 0.3)

                        Text {
                            anchors.centerIn: parent
                            text: root.draftSize + " px"
                            font.family: Deck.monoFontFamily
                            font.pixelSize: Deck.monoFontSize
                            color: Deck.fg
                        }
                    }

                    ActionButton {
                        text: "+"
                        compact: true
                        implicitWidth: 28
                        enabled: root.draftSize < root.maxSize
                        onClicked: root.draftSize = Math.min(root.maxSize, root.draftSize + 1)
                    }
                }
            }

            // Compact Sample Box
            Rectangle {
                width: parent.width
                height: 44
                radius: Deck.radiusSmall
                color: Deck.bg
                border.width: 1
                border.color: Deck.alpha(Deck.muted, 0.22)

                Text {
                    objectName: "elideOk"
                    anchors.fill: parent
                    anchors.leftMargin: Deck.space12
                    anchors.rightMargin: Deck.space12
                    verticalAlignment: Text.AlignVCenter
                    text: "The quick brown fox jumps over the lazy dog — 0123456789"
                    font.family: root.draftFamily
                    font.pixelSize: root.draftSize
                    font.weight: root.mode === "heading" ? Font.Bold : Font.Normal
                    color: Deck.fg
                    elide: Text.ElideRight
                }
            }

            // Footer actions
            Flow {
                width: parent.width
                layoutDirection: Qt.RightToLeft
                spacing: Deck.space8

                ActionButton {
                    text: "Apply"
                    variant: "accent"
                    compact: true
                    onClicked: root.applySelection()
                }

                ActionButton {
                    text: "Cancel"
                    compact: true
                    onClicked: root.close()
                }
            }
        }
    }
}
