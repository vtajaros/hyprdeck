import QtQuick
import QtQuick.Controls.Basic
import "../theme"
import "../shared_components"
import "../components"
import "../services"
import "../keybind_studio/pages" as StudioPages
import "../keybind_studio/services" as StudioServices
import "../keybind_studio/components" as StudioComponents

Item {
    id: root

    property string activeTab: "all" // "all" | "conflicts" | "disabled" | "backups" | "settings"
    property string groupMode: "category" // "category" | "placement"
    property bool suggestionsExpanded: true
    property string searchText: ""
    property string selectedCategory: "All"
    property string selectedSubmap: "All"
    property int expandedIndex: -1
    property int selectedIndex: 0
    property var expandedGroupIds: ({})
    property string expandedBindId: ""

    KeyboardControlLogic {
        id: kbLogic
    }

    readonly property var filteredBinds: StudioServices.KeybindData.filter(
        root.searchText,
        root.selectedCategory,
        root.selectedSubmap
    )

    readonly property bool hasActiveFilter: root.searchText.trim().length > 0
        || root.selectedCategory !== "All"
        || root.selectedSubmap !== "All"

    readonly property var groupedBinds: root.groupMode === "placement"
        ? kbLogic.groupShortcutsByPlacement(root.filteredBinds)
        : kbLogic.groupShortcuts(root.filteredBinds)

    readonly property var unmappedSuggestions: kbLogic.suggestUnmappedCombos(
        StudioServices.KeybindData.binds,
        root.selectedSubmap
    )

    readonly property bool allGroupsExpanded: {
        if (!groupedBinds || groupedBinds.length === 0) return false;
        for (var i = 0; i < groupedBinds.length; i++) {
            if (!isGroupExpanded(groupedBinds[i].id)) return false;
        }
        return true;
    }

    function isGroupExpanded(groupId) {
        var val = root.expandedGroupIds[groupId];
        if (val !== undefined) return !!val;
        return root.hasActiveFilter;
    }

    function toggleGroupExpanded(groupId) {
        var copy = Object.assign({}, root.expandedGroupIds);
        copy[groupId] = !root.isGroupExpanded(groupId);
        root.expandedGroupIds = copy;
    }

    function setAllGroupsExpanded(expanded) {
        var copy = {};
        var list = root.groupedBinds || [];
        for (var i = 0; i < list.length; i++) {
            copy[list[i].id] = expanded;
        }
        root.expandedGroupIds = copy;
    }

    function resetGroupUiState() {
        root.expandedIndex = -1;
        root.expandedBindId = "";
        root.expandedGroupIds = ({});
    }

    PageViewport {
        id: viewport
        anchors.fill: parent
        widthProfile: "grid"
        allowTwoColumns: true

        readonly property string rowLayoutClass: ResponsiveLogic.computeLayoutClass(
            viewport.innerWidth,
            viewport.layoutClass
        )

        header: [
            PageHeader {
                width: viewport.innerWidth
                icon: "󰌌"
                title: "Keyboard Shortcuts"
                subtitle: "Inspect, search, record, and edit Hyprland keybindings."

                IconButton {
                    iconText: "󰑐"
                    circular: true
                    spinning: StudioServices.KeybindData.loading
                    tooltipText: StudioServices.KeybindData.loading ? "Refreshing..." : "Refresh"
                    implicitWidth: 30
                    implicitHeight: 30
                    iconPixelSize: 15
                    enabled: !StudioServices.KeybindData.loading
                    onClicked: StudioServices.KeybindData.reload()
                }
            },

            ChipFlow {
                width: viewport.innerWidth
                layoutClass: viewport.layoutClass
                layoutShort: viewport.layoutShort
                spacing: 6

                ActionButton {
                    text: "All Keybindings (" + (StudioServices.KeybindData.binds ? StudioServices.KeybindData.binds.length : 0) + ")"
                    compact: true
                    variant: root.activeTab === "all" ? "accent" : "neutral"
                    onClicked: root.activeTab = "all"
                }

                ActionButton {
                    text: "Conflicts (" + (StudioServices.KeybindData.conflicts ? StudioServices.KeybindData.conflicts.length : 0) + ")"
                    compact: true
                    variant: root.activeTab === "conflicts" ? "accent" : "neutral"
                    onClicked: root.activeTab = "conflicts"
                }

                ActionButton {
                    text: "Disabled (" + (StudioServices.KeybindData.disabledBinds ? StudioServices.KeybindData.disabledBinds.length : 0) + ")"
                    compact: true
                    variant: root.activeTab === "disabled" ? "accent" : "neutral"
                    onClicked: root.activeTab = "disabled"
                }

                ActionButton {
                    text: "Backups (" + (StudioServices.EditService.backups ? StudioServices.EditService.backups.length : 0) + ")"
                    compact: true
                    variant: root.activeTab === "backups" ? "accent" : "neutral"
                    onClicked: root.activeTab = "backups"
                }

                ActionButton {
                    text: "Studio Settings"
                    compact: true
                    variant: root.activeTab === "settings" ? "accent" : "neutral"
                    onClicked: root.activeTab = "settings"
                }
            }
        ]

        // All Keybindings Tab (smart collapsible groups + 2-column grid of compact shortcut cards)
        Column {
            visible: root.activeTab === "all"
            width: viewport.innerWidth
            spacing: viewport.sectionSpacing

            // Search + Expand/Collapse + Add Keybind + Category Chips Card
            SectionCard {
                width: parent.width
                cardPadding: Deck.space12
                spacing: Deck.space12

                Item {
                    id: searchRow
                    width: parent.width
                    readonly property bool stacked: width < 560
                    readonly property real actionsW: (toggleAllBtn.visible ? (toggleAllBtn.width + Deck.space8) : 0) + addBindBtn.width
                    readonly property real actionsH: Math.max(toggleAllBtn.visible ? toggleAllBtn.height : 0, addBindBtn.height)
                    implicitHeight: stacked
                        ? (bindSearch.height + Deck.space8 + actionsH)
                        : Math.max(bindSearch.height, actionsH)
                    height: implicitHeight

                    SearchField {
                        id: bindSearch
                        x: 0
                        y: searchRow.stacked ? 0 : Math.round((searchRow.implicitHeight - height) / 2)
                        width: searchRow.stacked
                            ? searchRow.width
                            : Math.max(160, searchRow.width - searchRow.actionsW - Deck.space12)
                        placeholder: "Search keybindings (e.g. 'super enter', 'workspace', 'kitty')..."
                        onTextChanged: {
                            if (root.searchText !== text) {
                                root.resetGroupUiState();
                                root.searchText = text;
                            }
                        }
                        onCleared: {
                            root.resetGroupUiState();
                            root.searchText = "";
                        }
                    }

                    Connections {
                        target: root
                        function onSearchTextChanged() {
                            if (bindSearch.text !== root.searchText) {
                                bindSearch.text = root.searchText;
                            }
                        }
                    }

                    Flow {
                        id: actionsFlow
                        x: searchRow.stacked ? 0 : Math.max(0, searchRow.width - width)
                        y: searchRow.stacked
                            ? (bindSearch.height + Deck.space8)
                            : Math.round((searchRow.implicitHeight - height) / 2)
                        width: searchRow.stacked ? searchRow.width : searchRow.actionsW
                        spacing: Deck.space8

                        ActionButton {
                            id: toggleAllBtn
                            visible: root.groupedBinds && root.groupedBinds.length > 0
                            text: root.allGroupsExpanded ? "Collapse All" : "Expand All"
                            onClicked: root.setAllGroupsExpanded(!root.allGroupsExpanded)
                        }

                        ActionButton {
                            id: addBindBtn
                            variant: "accent"
                            iconText: ""
                            text: "Add Keybind"
                            onClicked: StudioServices.EditService.requestAdd()
                        }
                    }
                }

                StudioComponents.CategoryChips {
                    width: parent.width
                    categories: StudioServices.KeybindData.categories
                    totalCount: StudioServices.KeybindData.binds ? StudioServices.KeybindData.binds.length : 0
                    selectedCategory: root.selectedCategory
                    onCategorySelected: function(cat) {
                        root.resetGroupUiState();
                        root.selectedCategory = cat;
                    }
                }

                // Group mode + Submap selector + count row
                Flow {
                    width: parent.width
                    spacing: 8

                    Text {
                        text: "Group:"
                        font.family: Deck.fontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        color: Deck.muted
                    }

                    Repeater {
                        model: [
                            { id: "category", label: "By Category" },
                            { id: "placement", label: "By Placement" }
                        ]
                        delegate: Rectangle {
                            id: groupModeChip
                            required property var modelData
                            height: 20
                            width: grpModeTxt.implicitWidth + 12
                            radius: 4
                            color: root.groupMode === groupModeChip.modelData.id ? Deck.accent : Deck.elevated
                            border.width: 1
                            border.color: Deck.alpha(Deck.muted, 0.25)

                            Text {
                                id: grpModeTxt
                                anchors.centerIn: parent
                                text: groupModeChip.modelData.label
                                font.family: Deck.fontFamily
                                font.pixelSize: 10
                                font.weight: root.groupMode === groupModeChip.modelData.id ? Font.DemiBold : Font.Normal
                                color: root.groupMode === groupModeChip.modelData.id ? Deck.bg : Deck.fg
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (root.groupMode !== groupModeChip.modelData.id) {
                                        root.resetGroupUiState();
                                        root.groupMode = groupModeChip.modelData.id;
                                    }
                                }
                            }
                        }
                    }

                    Text {
                        text: "|"
                        font.family: Deck.fontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        color: Deck.alpha(Deck.muted, 0.45)
                    }

                    Text {
                        text: (StudioServices.KeybindData.submaps && StudioServices.KeybindData.submaps.length > 0)
                            ? "Submap:"
                            : "No submaps in this config"
                        font.family: Deck.fontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        color: Deck.muted
                    }

                    Repeater {
                        model: (StudioServices.KeybindData.submaps && StudioServices.KeybindData.submaps.length > 0)
                            ? ["All"].concat(StudioServices.KeybindData.submaps)
                            : []
                        delegate: Rectangle {
                            required property string modelData
                            height: 20
                            width: subTxt.implicitWidth + 10
                            radius: 4
                            color: root.selectedSubmap === modelData ? Deck.accent : Deck.elevated
                            border.width: 1
                            border.color: Deck.alpha(Deck.muted, 0.25)

                            Text {
                                id: subTxt
                                anchors.centerIn: parent
                                text: modelData
                                font.family: Deck.fontFamily
                                font.pixelSize: 10
                                color: root.selectedSubmap === modelData ? Deck.bg : Deck.fg
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.resetGroupUiState();
                                    root.selectedSubmap = modelData;
                                }
                            }
                        }
                    }

                    Text {
                        text: "•  " + root.filteredBinds.length + " of " + (StudioServices.KeybindData.binds ? StudioServices.KeybindData.binds.length : 0) + " keybindings"
                            + (root.groupedBinds && root.groupedBinds.length > 0 ? (" in " + root.groupedBinds.length + " groups") : "")
                        font.family: Deck.fontFamily
                        font.pixelSize: Deck.fontSizeSmall
                        color: Deck.muted
                    }
                }
            }

            // Loading state
            SectionCard {
                visible: StudioServices.KeybindData.loading && (!StudioServices.KeybindData.binds || StudioServices.KeybindData.binds.length === 0)
                width: parent.width
                cardPadding: Deck.space24
                spacing: Deck.space8

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "Scanning keybindings..."
                    font.family: Deck.fontFamily
                    font.pixelSize: Deck.fontSize
                    color: Deck.muted
                }
            }

            // Error state
            EmptyState {
                visible: !StudioServices.KeybindData.loading && StudioServices.KeybindData.error.length > 0
                width: parent.width
                height: 220
                icon: ""
                title: "Failed to scan configuration"
                message: StudioServices.KeybindData.error
                buttonText: "Retry Scan"
                onButtonClicked: StudioServices.KeybindData.reload()
            }

            // Empty search state
            EmptyState {
                visible: (!StudioServices.KeybindData.loading || (StudioServices.KeybindData.binds && StudioServices.KeybindData.binds.length > 0))
                    && !StudioServices.KeybindData.error
                    && root.filteredBinds.length === 0
                width: parent.width
                height: 220
                icon: ""
                title: "No keybindings match your search"
                message: "Try searching for another key, description, or action."
                buttonText: root.hasActiveFilter ? "Clear Filters" : ""
                onButtonClicked: {
                    root.resetGroupUiState();
                    root.searchText = "";
                    root.selectedCategory = "All";
                    root.selectedSubmap = "All";
                }
            }

            // Collapsible app/category groups (always full-width so headers never jump on expand)
            Column {
                id: groupsFlow
                readonly property bool allowSpread: true
                width: parent.width
                spacing: Deck.space12

                Repeater {
                    model: (!StudioServices.KeybindData.error && root.groupedBinds) ? root.groupedBinds : []
                    delegate: SectionCard {
                        id: groupCard
                        required property var modelData
                        readonly property bool groupExpanded: root.isGroupExpanded(modelData.id)

                        width: groupsFlow.width
                        cardPadding: Deck.space12
                        spacing: Deck.space12
                        clickableHeader: true
                        title: modelData.title
                        subtitle: modelData.binds.length === 1 ? "1 shortcut" : (modelData.binds.length + " shortcuts")
                        onHeaderClicked: root.toggleGroupExpanded(modelData.id)

                        headerAction: IconButton {
                            iconText: groupCard.groupExpanded ? "󰅃" : "󰅀"
                            iconPixelSize: 18
                            implicitWidth: 32
                            implicitHeight: 28
                            tooltipText: groupCard.groupExpanded ? "Collapse group" : "Expand group"
                            onClicked: root.toggleGroupExpanded(groupCard.modelData.id)
                        }

                        Flow {
                            id: groupFlow
                            readonly property bool allowSpread: true
                            visible: groupCard.groupExpanded
                            width: parent.width
                            spacing: Deck.space12

                            readonly property bool twoCol: width >= 740
                            readonly property real colWidth: twoCol
                                ? Math.floor((width - spacing) / 2)
                                : width

                            Repeater {
                                model: groupCard.groupExpanded ? groupCard.modelData.binds : []
                                delegate: StudioComponents.KeybindRow {
                                    required property var modelData
                                    required property int index
                                    width: groupFlow.colWidth
                                    compactGrid: true
                                    layoutClass: viewport.rowLayoutClass
                                    bindData: modelData
                                    isSelected: root.expandedBindId === String(modelData.id)
                                    isExpanded: root.expandedBindId === String(modelData.id)
                                    onToggleExpand: {
                                        var bid = String(modelData.id);
                                        root.expandedBindId = (root.expandedBindId === bid) ? "" : bid;
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // Suggested Unmapped Combinations (shown in Placement mode)
            SectionCard {
                id: suggestionsCard
                visible: root.groupMode === "placement"
                    && !StudioServices.KeybindData.error
                    && (!StudioServices.KeybindData.loading || (StudioServices.KeybindData.binds && StudioServices.KeybindData.binds.length > 0))
                width: parent.width
                cardPadding: Deck.space12
                spacing: Deck.space12
                clickableHeader: true
                title: "Unmapped Left-Hand Combinations"
                subtitle: "Click any available shortcut to bind it"
                onHeaderClicked: root.suggestionsExpanded = !root.suggestionsExpanded

                headerAction: IconButton {
                    iconText: root.suggestionsExpanded ? "󰅃" : "󰅀"
                    iconPixelSize: 18
                    implicitWidth: 32
                    implicitHeight: 28
                    tooltipText: root.suggestionsExpanded ? "Collapse suggestions" : "Expand suggestions"
                    onClicked: root.suggestionsExpanded = !root.suggestionsExpanded
                }

                Column {
                    visible: root.suggestionsExpanded
                    width: parent.width
                    spacing: Deck.space12

                    Repeater {
                        model: root.unmappedSuggestions || []
                        delegate: Column {
                            id: tierColumn
                            required property var modelData
                            width: parent.width
                            spacing: 6

                            Text {
                                text: tierColumn.modelData.title + " (" + tierColumn.modelData.items.length + " free)"
                                font.family: Deck.fontFamily
                                font.pixelSize: Deck.fontSizeSmall
                                font.weight: Font.DemiBold
                                color: Deck.muted
                            }

                            Flow {
                                width: parent.width
                                spacing: 6
                                visible: tierColumn.modelData.items.length > 0

                                Repeater {
                                    model: tierColumn.modelData.items
                                    delegate: Rectangle {
                                        id: suggestionChip
                                        required property var modelData
                                        height: 24
                                        width: chipTxt.implicitWidth + 16
                                        radius: Deck.radiusSmall
                                        color: chipMouse.containsMouse ? Deck.alpha(Deck.accent, 0.22) : Deck.elevated
                                        border.width: 1
                                        border.color: chipMouse.containsMouse ? Deck.accent : Deck.alpha(Deck.muted, 0.3)

                                        Text {
                                            id: chipTxt
                                            anchors.centerIn: parent
                                            text: "+ " + suggestionChip.modelData.label
                                            font.family: Deck.fontFamily
                                            font.pixelSize: 11
                                            font.weight: Font.Medium
                                            color: chipMouse.containsMouse ? Deck.accent : Deck.fg
                                        }

                                        MouseArea {
                                            id: chipMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: StudioServices.EditService.requestAdd(suggestionChip.modelData.mods, suggestionChip.modelData.key)
                                        }
                                    }
                                }
                            }

                            Text {
                                visible: tierColumn.modelData.items.length === 0
                                text: "All common left-hand keys in this tier are mapped."
                                font.family: Deck.fontFamily
                                font.pixelSize: Deck.fontSizeSmall
                                font.italic: true
                                color: Deck.muted
                            }
                        }
                    }
                }
            }

            // Companion file warning footer
            Rectangle {
                readonly property bool showBanner: (StudioServices.EditService.companionWarning.length > 0) || StudioServices.KeybindData.hasCompanionConf
                visible: showBanner && !StudioServices.KeybindData.error
                width: parent.width
                height: Math.max(28, companionTxt.implicitHeight + 10)
                radius: Deck.radiusSmall
                color: Deck.alpha(Deck.muted, 0.12)
                border.width: 1
                border.color: Deck.alpha(Deck.muted, 0.25)

                Text {
                    id: companionTxt
                    anchors.fill: parent
                    anchors.margins: 8
                    wrapMode: Text.WordWrap
                    text: "hyprland.conf is not modified by HyprDeck"
                    font.family: Deck.fontFamily
                    font.pixelSize: Deck.fontSizeSmall
                    color: Deck.muted
                    font.italic: true
                }
            }
        }

        // Embedded Keybind Studio Sub-pages (Conflicts / Disabled / Backups / Settings)
        Item {
            id: hksContent
            visible: root.activeTab !== "all"
            width: viewport.innerWidth
            height: Math.max(420, viewport.verticalFlickable.height - viewport.outerMargin)
            clip: true

            StudioPages.Conflicts {
                id: conflictsPage
                anchors.fill: parent
                visible: root.activeTab === "conflicts"
                onRequestShowInList: function(query) {
                    root.resetGroupUiState();
                    root.searchText = query || "";
                    root.selectedCategory = "All";
                    root.selectedSubmap = "All";
                    root.activeTab = "all";
                }
                onRequestClose: root.activeTab = "all"
            }

            StudioPages.Disabled {
                id: disabledPage
                anchors.fill: parent
                visible: root.activeTab === "disabled"
            }

            StudioPages.Backups {
                id: backupsPage
                anchors.fill: parent
                visible: root.activeTab === "backups"
            }

            StudioPages.Settings {
                id: settingsPage
                anchors.fill: parent
                visible: root.activeTab === "settings"
            }
        }
    }

    // Floating Toast Notification for Keybind Studio edits
    Rectangle {
        id: toastBox
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 16
        height: 38
        width: toastRow.implicitWidth + 28
        radius: 19
        color: Deck.elevated
        border.width: 1
        border.color: Deck.alpha(Deck.accent, 0.5)
        visible: StudioServices.EditService.toastVisible
        z: 99

        Row {
            id: toastRow
            anchors.centerIn: parent
            spacing: 12

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: ""
                font.family: Deck.iconFontFamily
                font.pixelSize: 12
                color: Deck.accent
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: StudioServices.EditService.toastMessage
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSizeSmall
                font.weight: Font.DemiBold
                color: Deck.fg
            }

            ActionButton {
                visible: StudioServices.EditService.canUndo
                text: "Undo"
                compact: true
                onClicked: StudioServices.EditService.requestRestoreLatest()
            }

            ActionButton {
                text: "✕"
                compact: true
                onClicked: StudioServices.EditService.hideToast()
            }
        }
    }

    // Keybind Edit Dialog Modal Overlay
    StudioComponents.KeybindEditDialog {
        id: editDialog
        anchors.fill: parent
        visible: StudioServices.EditService.editDialogOpen
        z: 90
    }

    // Confirmation Dialog Modal Overlay
    StudioComponents.EditConfirmDialog {
        id: confirmDialog
        anchors.fill: parent
        visible: StudioServices.EditService.dialogOpen
        z: 100
    }
}
