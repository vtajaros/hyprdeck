pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import "../theme"
import "../shared_components"
import "../services"

Item {
    id: root

    property bool passwordModalOpen: false
    property string currentPwDraft: ""
    property string newPwDraft: ""
    property string confirmPwDraft: ""
    property bool showPasswords: false
    property string passwordError: ""
    property string lockPreviewMode: "typing" // "idle" | "typing"
    property bool helperCmdCopied: false
    property var nowDate: new Date()

    function format12Hour(d) {
        var h24 = d.getHours();
        var h12 = h24 % 12;
        if (h12 === 0) h12 = 12;
        var mins = d.getMinutes();
        return h12 + ":" + (mins < 10 ? "0" + mins : String(mins));
    }

    function formatPeriod(d) {
        return d.getHours() >= 12 ? "PM" : "AM";
    }

    readonly property string wallpaperUrl: Deck.cacheDir.length > 0
        ? ("file://" + encodeURI(Deck.cacheDir + "/current_wallpaper").replace(/#/g, "%23").replace(/\?/g, "%3F"))
        : ""

    function openPasswordModal() {
        root.currentPwDraft = "";
        root.newPwDraft = "";
        root.confirmPwDraft = "";
        root.passwordError = "";
        root.showPasswords = false;
        root.passwordModalOpen = true;
    }

    function closePasswordModal() {
        root.currentPwDraft = "";
        root.newPwDraft = "";
        root.confirmPwDraft = "";
        root.passwordError = "";
        root.passwordModalOpen = false;
    }

    function handleEscape() {
        if (root.passwordModalOpen) {
            root.closePasswordModal();
            return true;
        }
        return false;
    }

    function submitPasswordChange() {
        if (root.currentPwDraft.length === 0) {
            root.passwordError = "Enter your current password.";
            return;
        }
        if (root.newPwDraft.length < 4) {
            root.passwordError = "New password must be at least 4 characters.";
            return;
        }
        if (root.newPwDraft !== root.confirmPwDraft) {
            root.passwordError = "New password and confirmation do not match.";
            return;
        }
        root.passwordError = "";
        UserService.changePassword(root.currentPwDraft, root.newPwDraft);
    }

    TextEdit {
        id: copyBuffer
        visible: false
    }

    Timer {
        id: copiedResetTimer
        interval: 2200
        repeat: false
        onTriggered: root.helperCmdCopied = false
    }

    Timer {
        interval: 15000
        running: root.visible
        repeat: true
        onTriggered: root.nowDate = new Date()
    }

    Connections {
        target: UserService
        function onPasswordChangeSucceeded() { root.closePasswordModal(); }
        function onPasswordChangeFailed(message) { root.passwordError = String(message || "Password change failed."); }
    }

    readonly property var accountDetails: [
        { label: "Login username", value: UserService.username || "—", mono: true },
        { label: "Privileges", value: UserService.isSudoer ? "Administrator (wheel)" : "Standard user", mono: false },
        { label: "Login shell", value: UserService.shell || "—", mono: true },
        { label: "UID / GID", value: String(UserService.uid) + " / " + String(UserService.gid), mono: true },
        { label: "Home directory", value: UserService.home || "—", mono: true },
        { label: "Boot login", value: UserService.autologinTty1 ? "Autologin → Lockscreen" : "Manual login", mono: false }
    ]

    PageViewport {
        id: viewport
        anchors.fill: parent
        widthProfile: "form"

        header: PageHeader {
            icon: "󰀄"
            title: "User & Account"
            subtitle: "Profile, device name, password, and lockscreen appearance."

            IconButton {
                iconText: "󰑐"
                circular: true
                spinning: UserService.loading
                tooltipText: "Refresh"
                implicitWidth: 30
                implicitHeight: 30
                iconPixelSize: 15
                enabled: !UserService.loading && !UserService.busy
                onClicked: UserService.reload()
            }
        }

        // Inline feedback banner (errors or save confirmations)
        Rectangle {
            readonly property string effectiveError: UserService.error.length > 0
                ? UserService.error
                : UserService.hostnameValidationError
            visible: effectiveError.length > 0 || UserService.statusMessage.length > 0
            width: viewport.innerWidth
            height: feedbackTxt.implicitHeight + Deck.space16
            radius: Deck.radiusSmall
            color: effectiveError.length > 0
                ? Deck.alpha(Deck.critical, 0.14)
                : Deck.alpha(Deck.accent, 0.14)
            border.width: 1
            border.color: effectiveError.length > 0
                ? Deck.alpha(Deck.critical, 0.5)
                : Deck.alpha(Deck.accent, 0.5)

            Text {
                id: feedbackTxt
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Deck.space12
                anchors.rightMargin: Deck.space12
                text: parent.effectiveError.length > 0 ? parent.effectiveError : UserService.statusMessage
                font.family: Deck.smallFontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: parent.effectiveError.length > 0 ? Deck.critical : Deck.accent
                wrapMode: Text.WordWrap
            }
        }

        // =====================================================================
        // Card 1: Unified Profile & Identity Hero
        // =====================================================================
        SectionCard {
            width: viewport.innerWidth
            cardPadding: Deck.space16
            spacing: Deck.space12

            Item {
                id: heroRow
                width: parent.width
                readonly property bool stacked: width < 480
                implicitHeight: stacked
                    ? (avatarWrap.height + Deck.space12 + heroTextCol.implicitHeight + Deck.space12 + heroBtns.implicitHeight)
                    : Math.max(avatarWrap.height, Math.max(heroTextCol.implicitHeight, heroBtns.implicitHeight))
                height: implicitHeight

                // Clickable circular avatar with subtle hover camera overlay
                Item {
                    id: avatarWrap
                    width: 68
                    height: 68
                    x: heroRow.stacked ? Math.round((heroRow.width - width) / 2) : 0
                    y: heroRow.stacked ? 0 : Math.round((heroRow.height - height) / 2)

                    Rectangle {
                        anchors.fill: parent
                        radius: width / 2
                        color: Deck.alpha(Deck.accent, 0.16)
                        border.width: 2
                        border.color: avatarMouse.containsMouse
                            ? Deck.accent
                            : Deck.alpha(Deck.accent, 0.55)

                        Text {
                            visible: heroAvatarImg.status !== Image.Ready
                            anchors.centerIn: parent
                            text: UserService.effectiveInitials
                            font.family: Deck.headingFontFamily
                            font.pixelSize: 24
                            font.weight: Font.Bold
                            color: Deck.accent
                        }
                    }

                    Item {
                        id: heroAvatarMask
                        anchors.fill: parent
                        anchors.margins: 2
                        visible: false
                        layer.enabled: true
                        layer.smooth: true
                        layer.samples: 4
                        layer.textureSize: Qt.size(Math.round(width * 2), Math.round(height * 2))

                        Rectangle {
                            anchors.fill: parent
                            radius: width / 2
                            antialiasing: true
                            color: "#ffffff"
                        }
                    }

                    Image {
                        id: heroAvatarImg
                        anchors.fill: parent
                        anchors.margins: 2
                        source: UserService.effectiveAvatarUrl
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        cache: false
                        smooth: true
                        mipmap: true
                        antialiasing: true
                        visible: status === Image.Ready
                        layer.enabled: true
                        layer.smooth: true
                        layer.mipmap: true
                        layer.samples: 4
                        layer.textureSize: Qt.size(Math.round(width * 2), Math.round(height * 2))
                        layer.effect: MultiEffect {
                            maskEnabled: true
                            maskSource: heroAvatarMask
                            maskThresholdMin: 0.0
                            maskSpreadAtMin: 1.0
                        }
                    }

                    Rectangle {
                        anchors.fill: parent
                        anchors.margins: 2
                        radius: width / 2
                        color: Qt.rgba(0, 0, 0, 0.52)
                        opacity: avatarMouse.containsMouse ? 1.0 : 0.0
                        Behavior on opacity { NumberAnimation { duration: 120 } }

                        Text {
                            anchors.centerIn: parent
                            text: "󰄀"
                            font.family: Deck.iconFontFamily
                            font.pixelSize: 20
                            color: "#ffffff"
                        }
                    }

                    MouseArea {
                        id: avatarMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        enabled: !UserService.busy && !UserService.pickingAvatar
                        onClicked: UserService.pickAvatar()
                    }
                }

                Column {
                    id: heroTextCol
                    readonly property real colCap: Math.min(200, Math.max(120, heroRow.width - avatarWrap.width - Deck.space16 - heroBtns.implicitWidth - Deck.space16))
                    x: heroRow.stacked ? 0 : (avatarWrap.width + Deck.space16)
                    y: heroRow.stacked
                        ? (avatarWrap.height + Deck.space12)
                        : Math.max(0, Math.round((heroRow.height - implicitHeight) / 2))
                    width: heroRow.stacked ? heroRow.width : colCap
                    spacing: 3

                    Text {
                        width: parent.width
                        text: UserService.effectiveDisplayName.trim().length > 0
                            ? UserService.effectiveDisplayName.trim()
                            : (UserService.username || "User")
                        font.family: Deck.headingFontFamily
                        font.pixelSize: Deck.fontSizeLarge + 2
                        font.weight: Font.Bold
                        color: Deck.fg
                        horizontalAlignment: heroRow.stacked ? Text.AlignHCenter : Text.AlignLeft
                        elide: Text.ElideRight
                    }

                    Text {
                        width: parent.width
                        text: "@" + (UserService.username || "user")
                            + (UserService.effectiveHostname.trim().length > 0
                                ? (" on " + UserService.effectiveHostname.trim())
                                : "")
                        font.family: Deck.smallFontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        color: Deck.muted
                        horizontalAlignment: heroRow.stacked ? Text.AlignHCenter : Text.AlignLeft
                        elide: Text.ElideRight
                    }
                }

                Row {
                    id: heroBtns
                    x: heroRow.stacked
                        ? Math.max(0, Math.round((heroRow.width - implicitWidth) / 2))
                        : (heroTextCol.x + heroTextCol.width + Deck.space16)
                    y: heroRow.stacked
                        ? (heroTextCol.y + heroTextCol.implicitHeight + Deck.space12)
                        : Math.max(0, Math.round((heroRow.height - implicitHeight) / 2))
                    spacing: Deck.space8

                    ActionButton {
                        text: UserService.pickingAvatar ? "Opening..." : "Change photo"
                        variant: "secondary"
                        compact: true
                        enabled: !UserService.busy && !UserService.pickingAvatar
                        onClicked: UserService.pickAvatar()
                    }

                    ActionButton {
                        visible: UserService.effectiveHasAvatar
                        text: "Remove"
                        variant: "secondary"
                        compact: true
                        enabled: !UserService.busy
                        onClicked: UserService.stageRemoveAvatar()
                    }
                }
            }

            Rectangle {
                width: parent.width
                height: 1
                color: Deck.alpha(Deck.muted, 0.14)
            }

            ControlRow {
                width: parent.width
                showCardChrome: false
                title: "Display name"
                description: "Shown on your lockscreen, login screen, and desktop profile."

                Rectangle {
                    width: Math.min(260, Math.max(160, viewport.innerWidth - 320))
                    height: 32
                    radius: Deck.radiusSmall
                    color: Deck.bg
                    border.width: 1
                    border.color: displayNameInput.activeFocus
                        ? Deck.accent
                        : (UserService._displayNameDirty ? Deck.alpha(Deck.accent, 0.6) : Deck.alpha(Deck.muted, 0.28))

                    TextInput {
                        id: displayNameInput
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        verticalAlignment: TextInput.AlignVCenter
                        color: Deck.fg
                        font.family: Deck.fontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        clip: true
                        selectByMouse: true
                        text: UserService.effectiveDisplayName
                        onTextEdited: UserService.setDraftDisplayName(text)

                        Text {
                            visible: displayNameInput.text.length === 0 && !displayNameInput.activeFocus
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Add a full name..."
                            font.family: Deck.fontFamily
                            font.pixelSize: Deck.fontSizeSmall
                            color: Deck.alpha(Deck.muted, 0.6)
                        }
                    }
                }
            }

            ControlRow {
                width: parent.width
                showCardChrome: false
                showDivider: true
                title: "Device name"
                description: "Hostname shown across your local network and terminal prompt."

                Rectangle {
                    width: Math.min(260, Math.max(160, viewport.innerWidth - 320))
                    height: 32
                    radius: Deck.radiusSmall
                    color: Deck.bg
                    border.width: 1
                    border.color: hostnameInput.activeFocus
                        ? Deck.accent
                        : (UserService._hostnameDirty ? Deck.alpha(Deck.accent, 0.6) : Deck.alpha(Deck.muted, 0.28))

                    TextInput {
                        id: hostnameInput
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        verticalAlignment: TextInput.AlignVCenter
                        color: Deck.fg
                        font.family: Deck.monoFontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        clip: true
                        selectByMouse: true
                        text: UserService.effectiveHostname
                        onTextEdited: UserService.setDraftHostname(text)
                    }
                }
            }
        }

        // =====================================================================
        // Card 2: Security & Lockscreen + Interactive Mini Lockscreen Preview
        // =====================================================================
        SectionCard {
            width: viewport.innerWidth
            title: "Security & Lockscreen"
            cardPadding: Deck.space16
            spacing: Deck.space12

            Item {
                id: secSplit
                width: parent.width
                readonly property bool sideBySide: width >= 560
                readonly property real previewW: sideBySide ? Math.min(276, Math.round(width * 0.43)) : width
                readonly property real controlsW: sideBySide ? (width - previewW - Deck.space16) : width

                implicitHeight: sideBySide
                    ? Math.max(secControlsCol.implicitHeight, lockPreviewFrame.height)
                    : (lockPreviewFrame.height + Deck.space16 + secControlsCol.implicitHeight)
                height: implicitHeight

                // Interactive Live Mini Lockscreen Preview
                Rectangle {
                    id: lockPreviewFrame
                    x: secSplit.sideBySide ? (secSplit.controlsW + Deck.space16) : 0
                    y: 0
                    width: secSplit.previewW
                    height: 176
                    radius: Deck.radius
                    color: Deck.bg
                    border.width: 1
                    border.color: Deck.alpha(Deck.muted, 0.28)
                    clip: true

                    readonly property bool isTypingMode: root.lockPreviewMode === "typing"
                    readonly property bool showProfileInPreview: UserService.effectiveLockscreenAlwaysShow || isTypingMode

                    Image {
                        id: previewWall
                        anchors.fill: parent
                        source: root.wallpaperUrl
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        smooth: true
                        visible: status === Image.Ready
                        layer.enabled: true
                        layer.effect: MultiEffect {
                            blurEnabled: true
                            blur: 0.45
                            blurMax: 24
                        }
                    }

                    // Soft dark scrim for legible clock & profile preview
                    Rectangle {
                        anchors.fill: parent
                        color: Qt.rgba(0.05, 0.05, 0.07, previewWall.status === Image.Ready ? 0.42 : 0.92)
                    }

                    // Idle / Typing interactive mode toggle pill
                    Rectangle {
                        z: 5
                        anchors.top: parent.top
                        anchors.right: parent.right
                        anchors.margins: 8
                        height: 22
                        width: modeToggleRow.implicitWidth + 4
                        radius: 11
                        color: Qt.rgba(0, 0, 0, 0.48)
                        border.width: 1
                        border.color: Qt.rgba(1, 1, 1, 0.16)

                        Row {
                            id: modeToggleRow
                            anchors.centerIn: parent
                            spacing: 2

                            Repeater {
                                model: [
                                    { id: "idle", label: "Idle" },
                                    { id: "typing", label: "Typing" }
                                ]
                                delegate: Rectangle {
                                    id: modePill
                                    required property var modelData
                                    readonly property bool active: root.lockPreviewMode === String(modePill.modelData.id)
                                    width: modeLbl.implicitWidth + 12
                                    height: 18
                                    radius: 9
                                    color: active ? Deck.accent : "transparent"

                                    Text {
                                        id: modeLbl
                                        anchors.centerIn: parent
                                        text: String(modePill.modelData.label)
                                        font.family: Deck.smallFontFamily
                                        font.pixelSize: 10
                                        font.weight: active ? Font.DemiBold : Font.Normal
                                        color: active ? Deck.contrastOn(Deck.accent) : Qt.rgba(1, 1, 1, 0.82)
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.lockPreviewMode = String(modePill.modelData.id)
                                    }
                                }
                            }
                        }
                    }

                    // Miniature 12-hour Lockscreen Clock + Day/Date (hides cleanly in Typing mode)
                    Item {
                        id: miniClockBlock
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.verticalCenterOffset: lockPreviewFrame.isTypingMode
                            ? -38
                            : (lockPreviewFrame.showProfileInPreview ? -46 : -4)
                        width: Math.max(miniClockDigits.implicitWidth + miniClockPeriod.implicitWidth * 2 + 12, miniDateText.implicitWidth + 8)
                        height: miniClockDigits.implicitHeight + miniDateText.implicitHeight + 2
                        opacity: lockPreviewFrame.isTypingMode ? 0.0 : 1.0
                        Behavior on anchors.verticalCenterOffset { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                        Behavior on opacity { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }

                        Text {
                            id: miniClockDigits
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.top: parent.top
                            text: root.format12Hour(root.nowDate)
                            color: "#ffffff"
                            font.family: Deck.headingFontFamily
                            font.pixelSize: 34
                            font.weight: Font.DemiBold
                            font.letterSpacing: -0.8
                        }

                        Text {
                            id: miniClockPeriod
                            anchors.left: miniClockDigits.right
                            anchors.leftMargin: 3
                            anchors.baseline: miniClockDigits.baseline
                            anchors.baselineOffset: -2
                            text: root.formatPeriod(root.nowDate)
                            color: Qt.rgba(1, 1, 1, 0.72)
                            font.family: Deck.smallFontFamily
                            font.pixelSize: 9
                            font.weight: Font.Medium
                        }

                        Text {
                            id: miniDateText
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.top: miniClockDigits.bottom
                            anchors.topMargin: 1
                            text: Qt.formatDateTime(root.nowDate, "dddd, MMMM d")
                            color: Qt.rgba(1, 1, 1, 0.88)
                            font.family: Deck.smallFontFamily
                            font.pixelSize: 9
                            font.weight: Font.Medium
                        }
                    }

                    // Miniature Frameless Avatar + Display Name
                    Column {
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.verticalCenterOffset: lockPreviewFrame.isTypingMode ? -18 : 26
                        spacing: 5
                        opacity: lockPreviewFrame.showProfileInPreview ? 1.0 : 0.0
                        Behavior on opacity { NumberAnimation { duration: 140 } }
                        Behavior on anchors.verticalCenterOffset { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }

                        Item {
                            width: 48
                            height: 48
                            anchors.horizontalCenter: parent.horizontalCenter

                            // Subtle wallpaper-accent ambient glow (no stroke)
                            Rectangle {
                                anchors.centerIn: parent
                                width: parent.width + 8
                                height: parent.height + 8
                                radius: width / 2
                                color: Deck.alpha(Deck.accent, 0.30)
                                layer.enabled: true
                                layer.effect: MultiEffect {
                                    blurEnabled: true
                                    blur: 0.85
                                    blurMax: 16
                                }
                            }

                            // Soft elevation drop shadow (inset 1px so no backing edge peeks out)
                            Rectangle {
                                anchors.fill: parent
                                anchors.margins: 1
                                radius: width / 2
                                color: Qt.rgba(0, 0, 0, 0.45)
                                layer.enabled: true
                                layer.effect: MultiEffect {
                                    shadowEnabled: true
                                    shadowColor: Qt.rgba(0, 0, 0, 0.62)
                                    shadowBlur: 0.55
                                    shadowVerticalOffset: 3
                                }
                            }

                            Rectangle {
                                visible: miniAvatarImg.status !== Image.Ready
                                anchors.fill: parent
                                radius: width / 2
                                color: Qt.rgba(0, 0, 0, 0.56)

                                Text {
                                    anchors.centerIn: parent
                                    text: UserService.effectiveInitials
                                    color: "#ffffff"
                                    font.family: Deck.headingFontFamily
                                    font.pixelSize: 15
                                    font.weight: Font.DemiBold
                                }
                            }

                            Item {
                                id: miniAvatarMask
                                anchors.fill: parent
                                visible: false
                                layer.enabled: true
                                layer.smooth: true
                                layer.samples: 4
                                layer.textureSize: Qt.size(Math.round(width * 2), Math.round(height * 2))
                                Rectangle {
                                    anchors.fill: parent
                                    radius: width / 2
                                    antialiasing: true
                                    color: "#ffffff"
                                }
                            }

                            Image {
                                id: miniAvatarImg
                                anchors.fill: parent
                                source: UserService.effectiveAvatarUrl
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                                cache: false
                                smooth: true
                                mipmap: true
                                antialiasing: true
                                visible: status === Image.Ready
                                layer.enabled: true
                                layer.smooth: true
                                layer.mipmap: true
                                layer.samples: 4
                                layer.textureSize: Qt.size(Math.round(width * 2), Math.round(height * 2))
                                layer.effect: MultiEffect {
                                    maskEnabled: true
                                    maskSource: miniAvatarMask
                                    maskThresholdMin: 0.0
                                    maskSpreadAtMin: 1.0
                                }
                            }
                        }

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: UserService.effectiveDisplayName.trim().length > 0
                                ? UserService.effectiveDisplayName.trim()
                                : (UserService.username || "user")
                            color: "#ffffff"
                            font.family: Deck.smallFontFamily
                            font.pixelSize: 11
                            font.weight: Font.Medium
                            elide: Text.ElideRight
                        }
                    }

                    // Miniature frosted password pill (centered below avatar in Typing mode)
                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 28
                        width: 128
                        height: 22
                        radius: 6
                        color: Qt.rgba(0.1, 0.1, 0.12, 0.72)
                        border.width: 1
                        border.color: Qt.rgba(1, 1, 1, 0.16)
                        opacity: lockPreviewFrame.isTypingMode ? 1.0 : 0.0
                        Behavior on opacity { NumberAnimation { duration: 140 } }

                        Rectangle {
                            anchors.bottom: parent.bottom
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: parent.width * 0.48
                            height: 1.5
                            radius: 1
                            color: Deck.accent
                        }

                        Text {
                            anchors.centerIn: parent
                            text: "••••••••"
                            color: "#ffffff"
                            font.pixelSize: 11
                            font.letterSpacing: 2
                        }
                    }

                    // Miniature bottom-right utility buttons (virtual keyboard + power)
                    Row {
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        anchors.rightMargin: 8
                        anchors.bottomMargin: 8
                        spacing: 5
                        opacity: lockPreviewFrame.isTypingMode ? 0.9 : 0.55
                        Behavior on opacity { NumberAnimation { duration: 140 } }

                        Rectangle {
                            width: 18
                            height: 18
                            radius: 9
                            color: Qt.rgba(0, 0, 0, 0.48)
                            border.width: 1
                            border.color: Qt.rgba(1, 1, 1, 0.16)

                            Text {
                                anchors.centerIn: parent
                                text: "󰌌"
                                font.family: Deck.iconFontFamily
                                font.pixelSize: 9
                                color: "#ffffff"
                            }
                        }

                        Rectangle {
                            width: 18
                            height: 18
                            radius: 9
                            color: Qt.rgba(0, 0, 0, 0.48)
                            border.width: 1
                            border.color: Qt.rgba(1, 1, 1, 0.16)

                            Text {
                                anchors.centerIn: parent
                                text: "󰐥"
                                font.family: Deck.iconFontFamily
                                font.pixelSize: 9
                                color: "#ffffff"
                            }
                        }
                    }
                }

                // Left Security & Lockscreen Controls
                Column {
                    id: secControlsCol
                    x: 0
                    y: secSplit.sideBySide ? 0 : (lockPreviewFrame.height + Deck.space16)
                    width: secSplit.controlsW
                    spacing: Deck.space12

                    Item {
                        width: parent.width
                        implicitHeight: Math.max(pwLabelCol.implicitHeight, changePwBtn.implicitHeight)
                        height: implicitHeight

                        Column {
                            id: pwLabelCol
                            anchors.left: parent.left
                            anchors.right: changePwBtn.left
                            anchors.rightMargin: Deck.space12
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 2

                            Text {
                                width: parent.width
                                text: "Login & sudo password"
                                font.family: Deck.fontFamily
                                font.pixelSize: Deck.fontSize
                                font.weight: Font.Medium
                                color: Deck.fg
                                wrapMode: Text.WordWrap
                            }

                            Text {
                                width: parent.width
                                text: "Unlocks your screen, login, and administrator privileges."
                                font.family: Deck.smallFontFamily
                                font.pixelSize: Deck.fontSizeSmall
                                color: Deck.muted
                                wrapMode: Text.WordWrap
                            }
                        }

                        ActionButton {
                            id: changePwBtn
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Change..."
                            variant: "secondary"
                            compact: true
                            enabled: !UserService.busy
                            onClicked: root.openPasswordModal()
                        }
                    }

                    Rectangle {
                        width: parent.width
                        height: 1
                        color: Deck.alpha(Deck.muted, 0.14)
                    }

                    Item {
                        width: parent.width
                        implicitHeight: Math.max(lockLabelCol.implicitHeight, lockToggle.implicitHeight)
                        height: implicitHeight

                        Column {
                            id: lockLabelCol
                            anchors.left: parent.left
                            anchors.right: lockToggle.left
                            anchors.rightMargin: Deck.space12
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 2

                            Text {
                                width: parent.width
                                text: "Always show on lockscreen"
                                font.family: Deck.fontFamily
                                font.pixelSize: Deck.fontSize
                                font.weight: Font.Medium
                                color: Deck.fg
                                wrapMode: Text.WordWrap
                            }

                            Text {
                                width: parent.width
                                text: UserService.effectiveLockscreenAlwaysShow
                                    ? "Avatar and name stay visible below the clock."
                                    : "Hidden at rest; appears when you start typing."
                                font.family: Deck.smallFontFamily
                                font.pixelSize: Deck.fontSizeSmall
                                color: Deck.muted
                                wrapMode: Text.WordWrap
                            }
                        }

                        ToggleSwitch {
                            id: lockToggle
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            checked: UserService.effectiveLockscreenAlwaysShow
                            enabled: !UserService.busy
                            onToggled: UserService.setDraftLockscreenAlwaysShow(!UserService.effectiveLockscreenAlwaysShow)
                        }
                    }

                    // Compact one-line helper status row (only shown when priv-helper is not installed)
                    Rectangle {
                        visible: !UserService.privHelperInstalled
                        width: parent.width
                        height: Math.max(36, helperRowText.implicitHeight + 14)
                        radius: Deck.radiusSmall
                        color: Deck.alpha(Deck.warning, 0.08)
                        border.width: 1
                        border.color: Deck.alpha(Deck.warning, 0.32)

                        Text {
                            id: helperRowText
                            anchors.left: parent.left
                            anchors.right: copyHelperBtn.left
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.leftMargin: 10
                            anchors.rightMargin: 8
                            text: "Privileged helper not installed yet"
                            font.family: Deck.smallFontFamily
                            font.pixelSize: Deck.fontSizeSmall
                            color: Deck.warning
                            elide: Text.ElideRight
                        }

                        ActionButton {
                            id: copyHelperBtn
                            anchors.right: parent.right
                            anchors.rightMargin: 6
                            anchors.verticalCenter: parent.verticalCenter
                            text: root.helperCmdCopied ? "Copied" : "Copy setup"
                            variant: "secondary"
                            compact: true
                            onClicked: {
                                copyBuffer.text = "cd " + Deck.rootPath + " && ./scripts/install-priv-helper";
                                copyBuffer.selectAll();
                                copyBuffer.copy();
                                root.helperCmdCopied = true;
                                copiedResetTimer.restart();
                            }
                        }
                    }
                }
            }
        }

        // =====================================================================
        // Card 3: Compact 2-Column Account Details Grid
        // =====================================================================
        SectionCard {
            width: viewport.innerWidth
            title: "Account Details"
            cardPadding: Deck.space16
            spacing: 0

            Grid {
                id: detailsGrid
                width: parent.width
                columns: width >= 480 ? 2 : 1
                columnSpacing: Deck.space16
                rowSpacing: Deck.space12

                Repeater {
                    model: root.accountDetails
                    delegate: Column {
                        id: detailCell
                        required property var modelData
                        width: detailsGrid.columns === 2
                            ? Math.floor((detailsGrid.width - detailsGrid.columnSpacing) / 2)
                            : detailsGrid.width
                        spacing: 2

                        Text {
                            width: parent.width
                            text: String(detailCell.modelData.label || "")
                            font.family: Deck.smallFontFamily
                            font.pixelSize: Deck.fontSizeSmall
                            color: Deck.muted
                            elide: Text.ElideRight
                        }

                        Text {
                            width: parent.width
                            text: String(detailCell.modelData.value || "")
                            font.family: detailCell.modelData.mono ? Deck.monoFontFamily : Deck.fontFamily
                            font.pixelSize: Deck.fontSizeSmall
                            color: Deck.fg
                            elide: Text.ElideRight
                        }
                    }
                }
            }
        }
    }

    // Clamped Change Password Modal
    Rectangle {
        visible: root.passwordModalOpen
        anchors.fill: parent
        z: 100
        color: Qt.rgba(0, 0, 0, 0.62)

        MouseArea {
            anchors.fill: parent
            onClicked: {
                if (!UserService.busy) root.closePasswordModal();
            }
        }

        Rectangle {
            anchors.centerIn: parent
            width: Math.min(440, Math.max(280, parent.width - 32))
            height: Math.min(parent.height - 32, pwModalCol.implicitHeight + Deck.space16 * 2)
            radius: Deck.radius
            color: Deck.surface
            border.width: 1
            border.color: Deck.alpha(Deck.accent, 0.5)
            clip: true

            MouseArea { anchors.fill: parent }

            Flickable {
                anchors.fill: parent
                anchors.margins: Deck.space16
                contentWidth: width
                contentHeight: pwModalCol.implicitHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds

                Column {
                    id: pwModalCol
                    width: parent.width
                    spacing: Deck.space12

                Text {
                    width: parent.width
                    text: "Change login & sudo password"
                    font.family: Deck.headingFontFamily
                    font.pixelSize: Deck.fontSizeLarge
                    font.weight: Font.Bold
                    color: Deck.fg
                    wrapMode: Text.WordWrap
                }

                Text {
                    width: parent.width
                    text: "Updates your account password for @" + (UserService.username || "user") + "."
                    font.family: Deck.smallFontFamily
                    font.pixelSize: Deck.fontSizeSmall
                    color: Deck.muted
                    wrapMode: Text.WordWrap
                }

                Column {
                    width: parent.width
                    spacing: 4
                    Text {
                        text: "Current password"
                        font.family: Deck.smallFontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        color: Deck.muted
                    }
                    Rectangle {
                        width: parent.width
                        height: 34
                        radius: Deck.radiusSmall
                        color: Deck.bg
                        border.width: 1
                        border.color: curPwField.activeFocus ? Deck.accent : Deck.alpha(Deck.muted, 0.3)

                        TextInput {
                            id: curPwField
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            verticalAlignment: TextInput.AlignVCenter
                            echoMode: root.showPasswords ? TextInput.Normal : TextInput.Password
                            color: Deck.fg
                            font.family: Deck.fontFamily
                            font.pixelSize: Deck.fontSizeSmall
                            clip: true
                            text: root.currentPwDraft
                            onTextEdited: root.currentPwDraft = text
                        }
                    }
                }

                Column {
                    width: parent.width
                    spacing: 4
                    Text {
                        text: "New password"
                        font.family: Deck.smallFontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        color: Deck.muted
                    }
                    Rectangle {
                        width: parent.width
                        height: 34
                        radius: Deck.radiusSmall
                        color: Deck.bg
                        border.width: 1
                        border.color: newPwField.activeFocus ? Deck.accent : Deck.alpha(Deck.muted, 0.3)

                        TextInput {
                            id: newPwField
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            verticalAlignment: TextInput.AlignVCenter
                            echoMode: root.showPasswords ? TextInput.Normal : TextInput.Password
                            color: Deck.fg
                            font.family: Deck.fontFamily
                            font.pixelSize: Deck.fontSizeSmall
                            clip: true
                            text: root.newPwDraft
                            onTextEdited: root.newPwDraft = text
                        }
                    }
                }

                Column {
                    width: parent.width
                    spacing: 4
                    Text {
                        text: "Confirm new password"
                        font.family: Deck.smallFontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        color: Deck.muted
                    }
                    Rectangle {
                        width: parent.width
                        height: 34
                        radius: Deck.radiusSmall
                        color: Deck.bg
                        border.width: 1
                        border.color: confirmPwField.activeFocus ? Deck.accent : Deck.alpha(Deck.muted, 0.3)

                        TextInput {
                            id: confirmPwField
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            verticalAlignment: TextInput.AlignVCenter
                            echoMode: root.showPasswords ? TextInput.Normal : TextInput.Password
                            color: Deck.fg
                            font.family: Deck.fontFamily
                            font.pixelSize: Deck.fontSizeSmall
                            clip: true
                            text: root.confirmPwDraft
                            onTextEdited: root.confirmPwDraft = text
                            onAccepted: root.submitPasswordChange()
                        }
                    }
                }

                Row {
                    spacing: Deck.space8
                    ToggleSwitch {
                        checked: root.showPasswords
                        onToggled: root.showPasswords = !root.showPasswords
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Show passwords"
                        font.family: Deck.smallFontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        color: Deck.muted
                    }
                }

                Text {
                    visible: root.passwordError.length > 0
                    width: parent.width
                    text: root.passwordError
                    font.family: Deck.smallFontFamily
                    font.pixelSize: Deck.fontSizeSmall
                    color: Deck.critical
                    wrapMode: Text.WordWrap
                }

                Row {
                    anchors.right: parent.right
                    spacing: Deck.space8

                    ActionButton {
                        text: "Cancel"
                        variant: "secondary"
                        compact: true
                        enabled: !UserService.busy
                        onClicked: root.closePasswordModal()
                    }

                    ActionButton {
                        text: UserService.busy ? "Updating..." : "Update password"
                        variant: "accent"
                        compact: true
                        enabled: !UserService.busy
                            && root.currentPwDraft.length > 0
                            && root.newPwDraft.length >= 4
                            && root.newPwDraft === root.confirmPwDraft
                        onClicked: root.submitPasswordChange()
                    }
                }
                }
            }
        }
    }
}
