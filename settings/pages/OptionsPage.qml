import QtQuick
import "../theme"
import "../shared_components"
import "../components"
import "../services"

Item {
    id: root

    property string section: "appearance" // "appearance" | "desktop"
    property string pageTitle: ""
    property string searchQuery: ""
    property string activeSubTab: "effects" // "effects" | "fonts"
    readonly property bool fontPickerOpen: fontPickerModal.open

    readonly property var appearanceSubTabs: [
        { id: "effects",  label: "Effects & Animations" },
        { id: "fonts",    label: "Fonts" }
    ]

    readonly property var filteredOptions: {
        var all = SettingsService.options || [];
        var q = (root.searchQuery || "").trim().toLowerCase();
        var out = [];
        for (var i = 0; i < all.length; i++) {
            var o = all[i];
            if (!o || !o.capable) continue;
            if (q.length > 0) {
                var hay = ((o.label || "") + " " + (o.description || "") + " " + (o.group || "") + " " + (o.id || "")).toLowerCase();
                if (hay.indexOf(q) !== -1) out.push(o);
            } else if (o.section === root.section) {
                out.push(o);
            }
        }
        return out;
    }

    readonly property bool isSearching: root.searchQuery.trim().length > 0
    readonly property bool useTwoColumns: viewport.twoColumns && !root.isSearching
    readonly property bool useGroupedView: !root.isSearching && (root.section === "appearance" || root.section === "desktop")
    readonly property bool showFontsTab: !root.isSearching && root.section === "appearance" && root.activeSubTab === "fonts"
    readonly property bool showLeftGroup: root.useGroupedView && (root.section === "desktop" || root.activeSubTab === "effects")
    readonly property bool showRightGroup: root.useGroupedView && (root.section === "desktop" || root.activeSubTab === "effects")
    readonly property var enumOptions: {
        var opts = root.filteredOptions || [];
        var out = [];
        for (var i = 0; i < opts.length; i++) {
            if (opts[i] && opts[i].type === "enum") out.push(opts[i]);
        }
        return out;
    }
    readonly property var boolOptions: {
        var opts = root.filteredOptions || [];
        var out = [];
        for (var i = 0; i < opts.length; i++) {
            if (opts[i] && opts[i].type === "bool") out.push(opts[i]);
        }
        return out;
    }
    readonly property var nonChipOptions: {
        var opts = root.filteredOptions || [];
        var out = [];
        for (var i = 0; i < opts.length; i++) {
            if (opts[i] && opts[i].type !== "bool" && opts[i].type !== "enum") out.push(opts[i]);
        }
        return out;
    }
    function _isLayoutGroup(grp) {
        return grp === "Window Layout" || grp === "Dwindle Layout" || grp === "Master Layout";
    }
    function _isAppearanceGeometryGroup(grp) {
        return grp === "Gaps & Borders" || grp === "Decoration";
    }
    function _orderedDesktopOptions(opts, wantLayout) {
        var list = opts || [];
        var enums = [];
        var sliders = [];
        var bools = [];
        for (var i = 0; i < list.length; i++) {
            var o = list[i];
            if (!o) continue;
            if (_isLayoutGroup(o.group) !== wantLayout) continue;
            if (o.type === "enum") enums.push(o);
            else if (o.type === "bool") bools.push(o);
            else sliders.push(o);
        }
        return enums.concat(sliders).concat(bools);
    }
    function _appearanceSideOptions(opts, wantGeometry) {
        var list = opts || [];
        var out = [];
        for (var i = 0; i < list.length; i++) {
            var o = list[i];
            if (!o) continue;
            if (_isAppearanceGeometryGroup(o.group) === wantGeometry) out.push(o);
        }
        return out;
    }
    function _optionControlsEnabled(option) {
        var optionId = option && option.id ? String(option.id) : "";
        var dependencyId = "";
        if (optionId.indexOf("decoration.blur.") === 0 && optionId !== "decoration.blur.enabled") {
            dependencyId = "decoration.blur.enabled";
        } else if (optionId.indexOf("decoration.shadow.") === 0 && optionId !== "decoration.shadow.enabled") {
            dependencyId = "decoration.shadow.enabled";
        }
        if (dependencyId.length === 0) return true;
        var dependency = SettingsService.findOption(dependencyId);
        return !dependency || !!SettingsService.effectiveValue(dependency);
    }
    readonly property var groupedLeftOptions: root.section === "appearance"
        ? _appearanceSideOptions(root.filteredOptions, true)
        : _orderedDesktopOptions(root.filteredOptions, true)
    readonly property var groupedRightOptions: root.section === "appearance"
        ? _appearanceSideOptions(root.filteredOptions, false)
        : _orderedDesktopOptions(root.filteredOptions, false)
    readonly property var optionRows: {
        var opts = root.nonChipOptions || [];
        var rows = [];
        if (root.useTwoColumns) {
            for (var i = 0; i < opts.length; i += 2) {
                rows.push({
                    left: opts[i],
                    right: (i + 1 < opts.length) ? opts[i + 1] : null
                });
            }
        } else {
            for (var j = 0; j < opts.length; j++) {
                rows.push({ left: opts[j], right: null });
            }
        }
        return rows;
    }

    PageViewport {
        id: viewport
        anchors.fill: parent
        widthProfile: "grid"
        allowTwoColumns: true

        header: PageHeader {
            icon: root.isSearching ? "󰍉" : (root.section === "appearance" ? "󰃟" : "󰖲")
            title: root.searchQuery.trim().length > 0
                ? ("Search Results (" + root.filteredOptions.length + ")")
                : root.pageTitle
            subtitle: root.searchQuery.trim().length > 0
                ? "Matching options across all Hyprland settings."
                : (root.section === "appearance"
                    ? "Gaps, borders, rounding, blur, shadows, animations, and UI fonts."
                    : "Tiling layouts, dwindle/master behavior, misc flags, and cursor.")

            ActionButton {
                id: resetSectionBtn
                visible: root.searchQuery.trim().length === 0
                text: root.showFontsTab ? "Reset Fonts" : "Reset to Defaults"
                variant: "accent"
                compact: true
                enabled: root.showFontsTab
                    ? !Deck.isTypographyDefault
                    : (!SettingsService.busy && SettingsService.includeInstalled)
                onClicked: {
                    if (root.showFontsTab) {
                        Deck.resetTypography();
                    } else {
                        SettingsService.resetSection(root.section);
                    }
                }
            }
        }

        // Inline include-missing warning
        Rectangle {
            visible: !SettingsService.loading && !SettingsService.includeInstalled
            width: viewport.innerWidth
            height: incWarnTxt.implicitHeight + 16
            radius: Deck.radiusSmall
            color: Deck.alpha(Deck.warning, 0.14)
            border.width: 1
            border.color: Deck.alpha(Deck.warning, 0.5)

            Text {
                id: incWarnTxt
                anchors.fill: parent
                anchors.margins: 8
                text: "Include block not installed in hyprland.lua. Live preview works, but Save/Reset require running: hyprdeck-cli overrides install-include --apply --scan-sha256 <sha>"
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.warning
                wrapMode: Text.WordWrap
            }
        }

        // Inline backend error banner
        Rectangle {
            visible: SettingsService.error.length > 0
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
                text: SettingsService.error
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.critical
                wrapMode: Text.WordWrap
            }
        }

        SubTabBar {
            visible: !root.isSearching && root.section === "appearance"
            width: viewport.innerWidth
            tabs: root.appearanceSubTabs
            activeTab: root.activeSubTab
            onTabSelected: function(tabId) { root.activeSubTab = tabId; }
        }

        EmptyState {
            visible: !SettingsService.loading && root.filteredOptions.length === 0 && !root.showFontsTab
            width: viewport.innerWidth
            height: 220
            title: "No matching options"
            message: "Try a different search query."
        }

        HyprlandPreviewCard {
            visible: !root.isSearching && ((root.section === "appearance" && !root.showFontsTab) || root.section === "desktop")
            section: root.section
            compactHeight: viewport.layoutShort
            width: viewport.innerWidth
        }

        FontSettingsPanel {
            visible: root.showFontsTab
            width: viewport.innerWidth
            onChooseFontRequested: function(roleId) {
                fontPickerModal.openForRole(roleId);
            }
        }

        Flow {
            visible: !root.useGroupedView && root.enumOptions.length > 0
            width: viewport.innerWidth
            spacing: Deck.space8
            readonly property bool allowSpread: true

            Repeater {
                model: root.enumOptions
                delegate: EnumOptionChip {
                    required property var modelData
                    option: modelData
                    maxWidth: viewport.innerWidth
                    currentValue: SettingsService.effectiveValue(modelData)
                    modified: SettingsService.isOptionModified(modelData)
                    hasOverride: SettingsService.hasOverride(modelData)
                    onValueEdited: function(optionId, newValue) {
                        SettingsService.setDraft(optionId, newValue);
                    }
                    onResetRequested: function(optionId) {
                        SettingsService.markReset(optionId);
                    }
                }
            }
        }

        Flow {
            visible: !root.useGroupedView && root.boolOptions.length > 0
            width: viewport.innerWidth
            spacing: Deck.space8
            readonly property bool allowSpread: true

            Repeater {
                model: root.boolOptions
                delegate: BoolToggleChip {
                    required property var modelData
                    option: modelData
                    maxWidth: viewport.innerWidth
                    currentValue: !!SettingsService.effectiveValue(modelData)
                    modified: SettingsService.isOptionModified(modelData)
                    hasOverride: SettingsService.hasOverride(modelData)
                    onValueEdited: function(optionId, newValue) {
                        SettingsService.setDraft(optionId, newValue);
                    }
                    onResetRequested: function(optionId) {
                        SettingsService.markReset(optionId);
                    }
                }
            }
        }

        Column {
            visible: !root.useGroupedView && root.nonChipOptions.length > 0
            width: viewport.innerWidth
            spacing: viewport.sectionSpacing

            Repeater {
                model: root.optionRows
                delegate: Row {
                    id: optRowPair
                    required property var modelData
                    readonly property bool allowSpread: true
                    readonly property bool hasRight: !!(modelData && modelData.right)
                    readonly property real pairHeight: hasRight
                        ? Math.max(leftOpt.implicitHeight, rightOpt.implicitHeight)
                        : leftOpt.implicitHeight
                    width: parent.width
                    spacing: root.useTwoColumns ? viewport.columnSpacing : 0

                    SettingRow {
                        id: leftOpt
                        width: root.useTwoColumns ? viewport.twoColumnCardWidth : parent.width
                        height: root.useTwoColumns ? optRowPair.pairHeight : implicitHeight
                        option: optRowPair.modelData.left
                        currentValue: SettingsService.effectiveValue(optRowPair.modelData.left)
                        modified: SettingsService.isOptionModified(optRowPair.modelData.left)
                        hasOverride: SettingsService.hasOverride(optRowPair.modelData.left)
                        enabled: root._optionControlsEnabled(optRowPair.modelData.left)
                        onValueEdited: function(optionId, newValue) {
                            SettingsService.setDraft(optionId, newValue);
                        }
                        onResetRequested: function(optionId) {
                            SettingsService.markReset(optionId);
                        }
                    }

                    SettingRow {
                        id: rightOpt
                        visible: root.useTwoColumns && optRowPair.hasRight
                        width: viewport.twoColumnCardWidth
                        height: optRowPair.pairHeight
                        option: optRowPair.hasRight ? optRowPair.modelData.right : ({})
                        currentValue: optRowPair.hasRight ? SettingsService.effectiveValue(optRowPair.modelData.right) : null
                        modified: optRowPair.hasRight ? SettingsService.isOptionModified(optRowPair.modelData.right) : false
                        hasOverride: optRowPair.hasRight ? SettingsService.hasOverride(optRowPair.modelData.right) : false
                        enabled: !optRowPair.hasRight || root._optionControlsEnabled(optRowPair.modelData.right)
                        onValueEdited: function(optionId, newValue) {
                            SettingsService.setDraft(optionId, newValue);
                        }
                        onResetRequested: function(optionId) {
                            SettingsService.markReset(optionId);
                        }
                    }
                }
            }
        }

        // Appearance & Desktop Behavior (two grouped SectionCards side-by-side when wide, stacked when narrow)
        Flow {
            id: groupedColumns
            visible: root.useGroupedView && root.filteredOptions.length > 0 && !root.showFontsTab
            width: viewport.innerWidth
            spacing: root.useTwoColumns ? viewport.columnSpacing : viewport.sectionSpacing
            readonly property bool allowSpread: true

            SectionCard {
                id: leftGroupCard
                visible: root.showLeftGroup
                title: root.section === "appearance" ? "Window & Geometry" : "Layout & Tiling"
                subtitle: root.section === "appearance"
                    ? "Gaps, borders, corner rounding, and window opacity."
                    : "Tiling algorithm, split behavior, and window rules."
                width: root.useTwoColumns ? viewport.twoColumnCardWidth : viewport.innerWidth
                height: root.useTwoColumns ? Math.max(leftGroupCard.implicitHeight, rightGroupCard.implicitHeight) : implicitHeight
                cardPadding: viewport.cardPadding
                spacing: 2

                Repeater {
                    model: root.groupedLeftOptions
                    delegate: SettingRow {
                        required property var modelData
                        required property int index
                        width: parent.width
                        showCardChrome: false
                        showDivider: index > 0
                        cardPadding: 4
                        option: modelData
                        currentValue: SettingsService.effectiveValue(modelData)
                        modified: SettingsService.isOptionModified(modelData)
                        hasOverride: SettingsService.hasOverride(modelData)
                        enabled: root._optionControlsEnabled(modelData)
                        onValueEdited: function(optionId, newValue) {
                            SettingsService.setDraft(optionId, newValue);
                        }
                        onResetRequested: function(optionId) {
                            SettingsService.markReset(optionId);
                        }
                    }
                }
            }

            SectionCard {
                id: rightGroupCard
                visible: root.showRightGroup
                title: root.section === "appearance" ? "Effects & Animations" : "Behavior & Cursor"
                subtitle: root.section === "appearance"
                    ? "Background blur, drop shadows, and motion."
                    : "Focus, animations, display wake, and cursor hiding."
                width: root.useTwoColumns ? viewport.twoColumnCardWidth : viewport.innerWidth
                height: root.useTwoColumns ? Math.max(leftGroupCard.implicitHeight, rightGroupCard.implicitHeight) : implicitHeight
                cardPadding: viewport.cardPadding
                spacing: 2

                Repeater {
                    model: root.groupedRightOptions
                    delegate: SettingRow {
                        required property var modelData
                        required property int index
                        width: parent.width
                        showCardChrome: false
                        showDivider: index > 0
                        cardPadding: 4
                        option: modelData
                        currentValue: SettingsService.effectiveValue(modelData)
                        modified: SettingsService.isOptionModified(modelData)
                        hasOverride: SettingsService.hasOverride(modelData)
                        enabled: root._optionControlsEnabled(modelData)
                        onValueEdited: function(optionId, newValue) {
                            SettingsService.setDraft(optionId, newValue);
                        }
                        onResetRequested: function(optionId) {
                            SettingsService.markReset(optionId);
                        }
                    }
                }
            }
        }
    }

    FontPickerModal {
        id: fontPickerModal
        anchors.fill: parent
        z: 50
    }
}
