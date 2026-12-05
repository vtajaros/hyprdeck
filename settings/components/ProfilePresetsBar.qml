import QtQuick
import "../theme"
import "../shared_components"
import "../services"

Rectangle {
    id: root

    property bool showShellPresets: true
    readonly property bool allowSpread: true

    readonly property var cfg: QuickshellService.draftConfig || QuickshellService.defaultConfig
    readonly property string preset: String(cfg.preset || "default")
    readonly property bool isCustomProfileActive: root.preset.indexOf("profile:") === 0
    readonly property string activeProfileId: root.isCustomProfileActive ? root.preset : QuickshellService.activeProfileId
    readonly property string activeProfileName: activeProfileId !== "" ? QuickshellService.profileNameForId(activeProfileId) : ""
    readonly property bool hasActiveProfile: activeProfileId !== "" && activeProfileName !== ""

    property bool saveProfileOpen: false
    property string profileNameDraft: ""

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

        // Row 1: Built-in Shell Presets (when showShellPresets) + Save/Update controls
        Flow {
            visible: root.showShellPresets
            width: parent.width
            spacing: Deck.space8
            readonly property bool allowSpread: true

            Text {
                height: 28
                verticalAlignment: Text.AlignVCenter
                text: "Presets:"
                font.family: Deck.smallFontFamily
                font.pixelSize: Deck.fontSizeSmall
                font.weight: Font.DemiBold
                color: Deck.muted
            }

            Repeater {
                model: [
                    { id: "default",   label: "Default" },
                    { id: "caelestia", label: "Caelestia" },
                    { id: "omarchy",   label: "Omarchy" },
                    { id: "ryoku",     label: "Ryoku" }
                ]

                ActionButton {
                    required property var modelData
                    text: modelData.label
                    compact: true
                    variant: (root.preset === modelData.id) ? "accent" : "neutral"
                    onClicked: QuickshellService.applyPreset(modelData.id)
                }
            }

            ActionButton {
                visible: root.hasActiveProfile
                text: "Update"
                compact: true
                variant: "accent"
                enabled: !QuickshellService.busy && root.activeProfileName.length > 0
                onClicked: QuickshellService.saveProfile(root.activeProfileName)
            }

            ActionButton {
                text: root.saveProfileOpen ? "Close" : "+ Save Profile"
                compact: true
                variant: root.saveProfileOpen ? "neutral" : (root.hasActiveProfile ? "neutral" : "accent")
                onClicked: {
                    root.saveProfileOpen = !root.saveProfileOpen;
                    if (root.saveProfileOpen) {
                        root.profileNameDraft = root.hasActiveProfile ? "" : QuickshellService.profileNameForId(root.preset);
                        profileNameInput.text = root.profileNameDraft;
                        profileNameInput.forceActiveFocus();
                    }
                }
            }
        }

        // Row 2 (or sole row on Appearance): Saved Unified Profiles
        Flow {
            visible: !root.showShellPresets || (Array.isArray(QuickshellService.customProfiles) && QuickshellService.customProfiles.length > 0)
            width: parent.width
            spacing: 6
            readonly property bool allowSpread: true

            Text {
                height: 28
                verticalAlignment: Text.AlignVCenter
                text: "Saved Profiles:"
                font.family: Deck.smallFontFamily
                font.pixelSize: Deck.fontSizeSmall
                font.weight: Font.DemiBold
                color: Deck.muted
            }

            Text {
                visible: !root.showShellPresets && (!Array.isArray(QuickshellService.customProfiles) || QuickshellService.customProfiles.length === 0)
                height: 28
                verticalAlignment: Text.AlignVCenter
                text: "None yet"
                font.family: Deck.smallFontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.alpha(Deck.muted, 0.7)
            }

            Repeater {
                model: QuickshellService.customProfiles

                Rectangle {
                    id: profChip
                    required property var modelData
                    readonly property bool isActive: root.activeProfileId === modelData.id

                    width: Math.min(cardCol.width, profRow.implicitWidth + 14)
                    height: 28
                    radius: Deck.radiusSmall
                    color: isActive
                        ? Deck.alpha(Deck.accent, 0.22)
                        : (profMa.containsMouse ? Deck.alpha(Deck.muted, 0.16) : Deck.elevated)
                    border.width: 1
                    border.color: isActive ? Deck.accent : Deck.alpha(Deck.muted, 0.28)

                    MouseArea {
                        id: profMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: QuickshellService.applyProfile(profChip.modelData.id)
                    }

                    Text {
                        id: profRow
                        objectName: "elideOk"
                        anchors.centerIn: parent
                        width: Math.min(implicitWidth, Math.max(40, cardCol.width - 24))
                        text: String(profChip.modelData.name || "Profile")
                        font.family: Deck.smallFontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        font.weight: profChip.isActive ? Font.DemiBold : Font.Normal
                        color: profChip.isActive ? Deck.accent : Deck.fg
                        elide: Text.ElideRight
                    }
                }
            }

            ActionButton {
                visible: !root.showShellPresets && root.hasActiveProfile
                text: "Update"
                compact: true
                variant: "accent"
                enabled: !QuickshellService.busy && root.activeProfileName.length > 0
                onClicked: QuickshellService.saveProfile(root.activeProfileName)
            }

            ActionButton {
                visible: !root.showShellPresets
                text: root.saveProfileOpen ? "Close" : "+ Save Profile"
                compact: true
                variant: root.saveProfileOpen ? "neutral" : (root.hasActiveProfile ? "neutral" : "accent")
                onClicked: {
                    root.saveProfileOpen = !root.saveProfileOpen;
                    if (root.saveProfileOpen) {
                        root.profileNameDraft = root.hasActiveProfile ? "" : QuickshellService.profileNameForId(root.preset);
                        profileNameInput.text = root.profileNameDraft;
                        profileNameInput.forceActiveFocus();
                    }
                }
            }
        }

        // Inline Save Profile Input Bar (captures Quickshell + Window Appearance + UI Fonts)
        Rectangle {
            visible: root.saveProfileOpen
            width: parent.width
            height: saveFlow.implicitHeight + 12
            radius: Deck.radiusSmall
            color: Deck.elevated
            border.width: 1
            border.color: Deck.alpha(Deck.accent, 0.35)

            Flow {
                id: saveFlow
                x: 8
                y: 6
                width: Math.max(40, parent.width - 16)
                spacing: Deck.space8
                readonly property bool allowSpread: true

                Text {
                    height: 28
                    verticalAlignment: Text.AlignVCenter
                    text: "Profile Name:"
                    font.family: Deck.smallFontFamily
                    font.pixelSize: Deck.fontSizeSmall
                    color: Deck.muted
                }

                Rectangle {
                    width: saveFlow.width < 460
                        ? saveFlow.width
                        : Math.max(140, saveFlow.width - 280)
                    height: 28
                    radius: Deck.radiusSmall
                    color: Deck.bg
                    border.width: 1
                    border.color: profileNameInput.activeFocus ? Deck.accent : Deck.alpha(Deck.muted, 0.3)

                    Text {
                        objectName: "elideOk"
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        verticalAlignment: Text.AlignVCenter
                        text: "e.g. Minimal Top Rice (saves shell, appearance & fonts)"
                        font.family: Deck.smallFontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        color: Deck.alpha(Deck.muted, 0.55)
                        elide: Text.ElideRight
                        visible: profileNameInput.text.length === 0
                    }

                    TextInput {
                        id: profileNameInput
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        verticalAlignment: TextInput.AlignVCenter
                        font.family: Deck.fontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        color: Deck.fg
                        clip: true
                        onTextChanged: root.profileNameDraft = text
                        Keys.onReturnPressed: {
                            if (QuickshellService.saveProfile(profileNameInput.text)) {
                                root.saveProfileOpen = false;
                            }
                        }
                        Keys.onEnterPressed: {
                            if (QuickshellService.saveProfile(profileNameInput.text)) {
                                root.saveProfileOpen = false;
                            }
                        }
                        Keys.onEscapePressed: root.saveProfileOpen = false
                    }
                }

                ActionButton {
                    text: "Save"
                    compact: true
                    variant: "accent"
                    enabled: root.profileNameDraft.trim().length > 0 && !QuickshellService.busy
                    onClicked: {
                        if (QuickshellService.saveProfile(profileNameInput.text)) {
                            root.saveProfileOpen = false;
                        }
                    }
                }

                ActionButton {
                    text: "Cancel"
                    compact: true
                    variant: "neutral"
                    onClicked: root.saveProfileOpen = false
                }
            }
        }
    }
}
