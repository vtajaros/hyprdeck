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

        // Two distinct areas: Built-in Shell Presets dropdown | Saved Profiles dropdown + actions
        Flow {
            width: parent.width
            spacing: Deck.space12
            readonly property bool allowSpread: true

            // Area 1: Built-in Shell Presets
            Row {
                visible: root.showShellPresets
                spacing: Deck.space8

                Text {
                    height: 30
                    verticalAlignment: Text.AlignVCenter
                    text: "Presets:"
                    font.family: Deck.smallFontFamily
                    font.pixelSize: Deck.fontSizeSmall
                    font.weight: Font.DemiBold
                    color: Deck.muted
                }

                DropdownSelect {
                    width: 170
                    dropdownWidth: 180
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

            // Subtle divider between Presets and Saved Profiles
            Item {
                visible: root.showShellPresets
                width: 1
                height: 30

                Rectangle {
                    width: 1
                    height: 24
                    anchors.verticalCenter: parent.verticalCenter
                    color: Deck.alpha(Deck.muted, 0.22)
                }
            }

            // Area 2: Saved Unified Profiles
            Flow {
                spacing: Deck.space8
                readonly property bool allowSpread: true

                Text {
                    height: 30
                    verticalAlignment: Text.AlignVCenter
                    text: "Saved Profiles:"
                    font.family: Deck.smallFontFamily
                    font.pixelSize: Deck.fontSizeSmall
                    font.weight: Font.DemiBold
                    color: Deck.muted
                }

                DropdownSelect {
                    width: 190
                    dropdownWidth: 210
                    readonly property var profileItems: {
                        var list = QuickshellService.customProfiles || [];
                        var out = [];
                        for (var i = 0; i < list.length; i++) {
                            var p = list[i];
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
