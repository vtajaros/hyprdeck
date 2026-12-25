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

    implicitHeight: cardCol.implicitHeight + Deck.space8 * 2
    height: implicitHeight
    radius: Deck.radiusMedium
    color: Deck.alpha(Deck.surface, 0.72)
    border.width: 1
    border.color: Deck.alpha(Deck.muted, 0.12)

    Column {
        id: cardCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.leftMargin: Deck.space12
        anchors.rightMargin: Deck.space12
        anchors.topMargin: Deck.space8
        spacing: Deck.space8

        // Slim toolbar strip: selectors on the left, actions right-aligned when space allows
        Item {
            id: toolbarRow
            width: parent.width
            readonly property bool showDivider: root.showShellPresets && toolbarRow.width >= 520
            readonly property real leftNaturalWidth: (root.showShellPresets ? (presetsRow.implicitWidth + Deck.space12 + (showDivider ? (1 + Deck.space12) : 0)) : 0)
                + profilesRow.implicitWidth
            readonly property real rightNaturalWidth: (updateProfileBtn.visible ? (updateProfileBtn.implicitWidth + Deck.space8) : 0)
                + saveProfileBtn.implicitWidth
            readonly property bool actionsOnSameRow: (leftNaturalWidth + Deck.space12 + rightNaturalWidth) <= toolbarRow.width
            implicitHeight: actionsOnSameRow
                ? Math.max(leftSelectors.implicitHeight, rightActions.implicitHeight)
                : (leftSelectors.implicitHeight + Deck.space8 + rightActions.implicitHeight)
            height: implicitHeight
            readonly property bool allowSpread: true

            Flow {
                id: leftSelectors
                x: 0
                y: toolbarRow.actionsOnSameRow ? Math.max(0, Math.round((toolbarRow.implicitHeight - height) / 2)) : 0
                width: toolbarRow.actionsOnSameRow
                    ? Math.max(0, toolbarRow.width - toolbarRow.rightNaturalWidth - Deck.space12)
                    : toolbarRow.width
                spacing: Deck.space12
                readonly property bool allowSpread: true

                Row {
                    id: presetsRow
                    visible: root.showShellPresets
                    spacing: Deck.space8

                    Text {
                        height: 30
                        verticalAlignment: Text.AlignVCenter
                        text: "Presets"
                        font.family: Deck.smallFontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        font.weight: Font.DemiBold
                        color: Deck.muted
                    }

                    DropdownSelect {
                        width: 156
                        dropdownWidth: 164
                        model: [
                            { value: "default",   label: "Default" },
                            { value: "caelestia", label: "Caelestia" },
                            { value: "omarchy",   label: "Omarchy" },
                            { value: "ryoku",     label: "Ryoku" }
                        ]
                        currentValue: root.isCustomProfileActive ? "" : root.preset
                        placeholder: "Select preset..."
                        fallbackLabel: root.isCustomProfileActive ? "Custom Profile" : "Default"
                        onActivated: function(value) {
                            QuickshellService.applyPreset(value);
                        }
                    }
                }

                Item {
                    visible: toolbarRow.showDivider
                    width: 1
                    height: 30

                    Rectangle {
                        width: 1
                        height: 20
                        anchors.verticalCenter: parent.verticalCenter
                        color: Deck.alpha(Deck.muted, 0.2)
                    }
                }

                Row {
                    id: profilesRow
                    spacing: Deck.space8

                    Text {
                        height: 30
                        verticalAlignment: Text.AlignVCenter
                        text: "Profiles"
                        font.family: Deck.smallFontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        font.weight: Font.DemiBold
                        color: Deck.muted
                    }

                    DropdownSelect {
                        width: 176
                        dropdownWidth: 196
                        readonly property var profileItems: {
                            const list = QuickshellService.customProfiles || [];
                            const out = [];
                            for (let i = 0; i < list.length; i++) {
                                const p = list[i];
                                if (!p) continue;
                                out.push({ value: String(p.id || ""), label: String(p.name || "Profile") });
                            }
                            return out;
                        }
                        model: profileItems
                        currentValue: root.activeProfileId
                        placeholder: profileItems.length > 0 ? "Select profile..." : "None saved"
                        onActivated: function(value) {
                            QuickshellService.applyProfile(value);
                        }
                    }
                }
            }

            Flow {
                id: rightActions
                x: toolbarRow.actionsOnSameRow ? Math.max(0, toolbarRow.width - toolbarRow.rightNaturalWidth) : 0
                y: toolbarRow.actionsOnSameRow
                    ? Math.max(0, Math.round((toolbarRow.implicitHeight - height) / 2))
                    : (leftSelectors.implicitHeight + Deck.space8)
                width: toolbarRow.actionsOnSameRow ? toolbarRow.rightNaturalWidth : toolbarRow.width
                spacing: Deck.space8
                readonly property bool allowSpread: true

                ActionButton {
                    id: updateProfileBtn
                    visible: root.hasActiveProfile
                    text: "Update"
                    compact: true
                    variant: "accent"
                    enabled: !QuickshellService.busy && root.activeProfileName.length > 0
                    onClicked: QuickshellService.saveProfile(root.activeProfileName)
                }

                ActionButton {
                    id: saveProfileBtn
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
