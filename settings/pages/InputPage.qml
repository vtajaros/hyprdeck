import QtQuick
import QtQuick.Controls
import "../theme"
import "../shared_components"
import "../components"
import "../services"

Item {
    id: root

    property string activeTab: "mouse" // "mouse" | "touchpad" | "gestures" | "keyboard" | "devices"
    property bool showVirtualDevices: false
    property bool xkbExpanded: false
    property string xkbExtraGroup: ""

    InputControlLogic {
        id: inputLogic
    }

    function _parseCsv(raw) {
        var s = String(raw || "").trim();
        if (s.length === 0) return [];
        var parts = s.split(",");
        var out = [];
        for (var i = 0; i < parts.length; i++) {
            out.push(parts[i].trim());
        }
        return out;
    }

    function _keyboardLayouts() {
        var arr = _parseCsv(InputService.effectiveOptionValue("input.kb_layout") || "us");
        return arr.length > 0 ? arr : ["us"];
    }

    function _keyboardVariants() {
        var layouts = _keyboardLayouts();
        var vars = _parseCsv(InputService.effectiveOptionValue("input.kb_variant") || "");
        while (vars.length < layouts.length) vars.push("");
        return vars.slice(0, layouts.length);
    }

    function _setLayoutPair(layouts, variants) {
        InputService.setOptionDraft("input.kb_layout", layouts.join(","));
        var hasVar = false;
        for (var i = 0; i < variants.length; i++) {
            if (String(variants[i] || "").trim().length > 0) {
                hasVar = true;
                break;
            }
        }
        InputService.setOptionDraft("input.kb_variant", hasVar ? variants.join(",") : "");
    }

    function _activeXkbOptions() {
        var arr = _parseCsv(InputService.effectiveOptionValue("input.kb_options") || "");
        var out = [];
        for (var i = 0; i < arr.length; i++) {
            if (arr[i].length > 0) out.push(arr[i]);
        }
        return out;
    }

    function _hasXkbOption(optId) {
        return _activeXkbOptions().indexOf(optId) !== -1;
    }

    function _toggleXkbOption(optId, exclusiveGroupIds) {
        var cur = _activeXkbOptions();
        var idx = cur.indexOf(optId);
        var next = [];
        if (idx !== -1) {
            for (var i = 0; i < cur.length; i++) {
                if (cur[i] !== optId) next.push(cur[i]);
            }
        } else {
            var excl = exclusiveGroupIds || [];
            for (var j = 0; j < cur.length; j++) {
                if (excl.indexOf(cur[j]) === -1) next.push(cur[j]);
            }
            next.push(optId);
        }
        InputService.setOptionDraft("input.kb_options", next.join(","));
    }

    function _setXkbGroupOption(groupObj, newCode) {
        var next = inputLogic.setGroupOption(_activeXkbOptions(), groupObj, newCode);
        InputService.setOptionDraft("input.kb_options", next.join(","));
    }

    function _xkbExtraCategoryModel() {
        var groups = InputService.xkb.option_groups || [];
        var out = [];
        for (var i = 0; i < groups.length; i++) {
            var g = groups[i];
            if (!g) continue;
            var gid = String(g.group || "");
            out.push({ label: String(g.description || gid), value: gid });
        }
        return out;
    }

    function _selectedExtraXkbGroupObj() {
        var groups = InputService.xkb.option_groups || [];
        if (groups.length === 0) return null;
        if (root.xkbExtraGroup.length > 0) {
            var found = inputLogic.findXkbGroup(groups, root.xkbExtraGroup);
            if (found) return found;
        }
        return groups[0];
    }

    function _xkbExtraOptionModel() {
        var grp = _selectedExtraXkbGroupObj();
        if (!grp) return [];
        var opts = grp.options || [];
        var active = _activeXkbOptions();
        var out = [];
        for (var i = 0; i < opts.length; i++) {
            var o = opts[i];
            if (!o || !o.code) continue;
            var code = String(o.code);
            var desc = String(o.description || code);
            var isOn = active.indexOf(code) !== -1;
            out.push({ label: (isOn ? "✓ " : "") + desc, value: code });
        }
        return out;
    }

    function _groupOptions(groupName, excludeIds) {
        return inputLogic.groupOptions(InputService.options, groupName, excludeIds);
    }

    function _orderedInputOptions(opts) {
        var list = opts || [];
        var enums = [];
        var sliders = [];
        var bools = [];
        for (var i = 0; i < list.length; i++) {
            var o = list[i];
            if (!o) continue;
            if (o.type === "enum") enums.push(o);
            else if (o.type === "bool") bools.push(o);
            else sliders.push(o);
        }
        return enums.concat(sliders).concat(bools);
    }

    function _partitionMouseOptions(wantBools) {
        var list = _groupOptions(inputLogic.mouseGroupName(), []);
        var out = [];
        for (var i = 0; i < list.length; i++) {
            var o = list[i];
            if (!o) continue;
            if ((o.type === "bool") === wantBools) out.push(o);
        }
        return _orderedInputOptions(out);
    }

    function _partitionTouchpadOptions(wantLeft) {
        var list = _groupOptions(inputLogic.touchpadGroupName(), []);
        var out = [];
        for (var i = 0; i < list.length; i++) {
            var o = list[i];
            if (!o) continue;
            var isLeft = (o.type !== "bool") || (o.id === "input.touchpad.natural_scroll");
            if (isLeft === wantLeft) out.push(o);
        }
        return _orderedInputOptions(out);
    }

    component InputOptionCard: SectionCard {
        id: optCard
        property var options: []
        property bool resetToLive: false

        cardPadding: viewport.cardPadding
        spacing: 2

        function _resetOption(optionId) {
            var o = InputService.findOption(optionId);
            if (!o) return;
            if (optCard.resetToLive) {
                var baseVal = o.live_value !== undefined ? o.live_value : o.effective_value;
                if (baseVal !== undefined) InputService.setOptionDraft(optionId, baseVal);
            } else {
                InputService.setOptionDraft(optionId, o.default);
            }
        }

        Repeater {
            model: optCard.options
            delegate: SettingRow {
                required property var modelData
                required property int index
                width: parent.width
                showCardChrome: false
                showDivider: index > 0
                cardPadding: 4
                option: modelData
                currentValue: InputService.effectiveOptionValue(modelData.id)
                modified: InputService.draftOptions.hasOwnProperty(modelData.id)
                hasOverride: !!modelData.has_override
                onValueEdited: function(optionId, newValue) {
                    InputService.setOptionDraft(optionId, newValue);
                }
                onResetRequested: function(optionId) {
                    optCard._resetOption(optionId);
                }
            }
        }
    }

    function _hiddenVirtualCount() {
        var all = InputService.devices || [];
        var n = 0;
        for (var i = 0; i < all.length; i++) {
            if (all[i] && all[i].virtual) n++;
        }
        return n;
    }

    PageViewport {
        id: viewport
        anchors.fill: parent
        widthProfile: "form"
        allowTwoColumns: false

        header: PageHeader {
            icon: "󰌌"
            title: "Input"
            subtitle: "Mouse, touchpad, keyboard layouts, XKB options, and per-device rules."

            IconButton {
                iconText: "󰑐"
                circular: true
                spinning: InputService.loading || InputService.busy
                tooltipText: (InputService.loading || InputService.busy) ? "Refreshing..." : "Refresh"
                implicitWidth: 30
                implicitHeight: 30
                iconPixelSize: 15
                enabled: !InputService.busy && !InputService.countdownActive
                onClicked: InputService.reload()
            }

            ActionButton {
                text: "Discard"
                compact: true
                visible: InputService.hasDraftChanges
                enabled: !InputService.busy && !InputService.countdownActive
                onClicked: InputService.discardDrafts()
            }

            ActionButton {
                text: InputService.busy ? "Applying..." : "Apply"
                variant: "accent"
                compact: true
                enabled: InputService.hasDraftChanges
                    && !InputService.busy
                    && !InputService.countdownActive
                    && InputService.includeInstalled
                onClicked: InputService.applyChanges(null)
            }
        }

        // Sub-tabs
        SubTabBar {
            width: viewport.innerWidth
            tabs: [
                { id: "mouse",    label: "Mouse" },
                { id: "touchpad", label: "Touchpad" },
                { id: "gestures", label: "Gestures" },
                { id: "keyboard", label: "Keyboard" },
                { id: "devices",  label: "Devices" }
            ]
            activeTab: root.activeTab
            onTabSelected: function(tabId) { root.activeTab = tabId; }
        }

        // Include missing warning
        Rectangle {
            visible: !InputService.loading && !InputService.includeInstalled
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
                text: "Include block not installed in hyprland.lua. Apply requires installing overrides include first."
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.warning
                wrapMode: Text.WordWrap
            }
        }

        // Error banner
        Rectangle {
            visible: InputService.error.length > 0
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
                text: InputService.error
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.critical
                wrapMode: Text.WordWrap
            }
        }

        // Non-blocking warnings banner
        Rectangle {
            visible: InputService.warningsText.length > 0
            width: viewport.innerWidth
            height: warnTxt.implicitHeight + 16
            radius: Deck.radiusSmall
            color: Deck.alpha(Deck.warning, 0.14)
            border.width: 1
            border.color: Deck.alpha(Deck.warning, 0.5)

            Text {
                id: warnTxt
                anchors.fill: parent
                anchors.margins: 8
                text: InputService.warningsText
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.warning
                wrapMode: Text.WordWrap
            }
        }

        // Status banner
        Rectangle {
            visible: InputService.statusMessage.length > 0 && InputService.error.length === 0
            width: viewport.innerWidth
            height: statusTxt.implicitHeight + 14
            radius: Deck.radiusSmall
            color: Deck.alpha(Deck.accent, 0.12)
            border.width: 1
            border.color: Deck.alpha(Deck.accent, 0.4)

            Text {
                id: statusTxt
                anchors.fill: parent
                anchors.margins: 7
                text: InputService.statusMessage
                font.family: Deck.fontFamily
                font.pixelSize: Deck.fontSizeSmall
                color: Deck.accent
                wrapMode: Text.WordWrap
            }
        }

        // KEYBOARD TAB
        Column {
            id: kbCol
            visible: root.activeTab === "keyboard"
            width: viewport.innerWidth
            spacing: Deck.space12

            // Layouts & Variants Card
            SectionCard {
                id: kbLayoutsCard
                width: parent.width
                cardPadding: viewport.cardPadding
                spacing: Deck.space8
                title: "Keyboard Layouts & Variants"
                subtitle: "Active layouts, optional variants, and priority order."

                Column {
                    id: layoutCol
                    width: parent.width
                    spacing: Deck.space8

                    Repeater {
                        model: root._keyboardLayouts()
                        delegate: Flow {
                            required property string modelData
                            required property int index
                            readonly property real btnsWidth: 30 * 3 + 16
                            readonly property bool stacked: layoutCol.width < 360
                            readonly property real variantW: stacked
                                ? Math.max(80, layoutCol.width - 22 - 64 - 16)
                                : Math.max(80, layoutCol.width - 22 - 64 - btnsWidth - 32)

                            width: layoutCol.width
                            spacing: Deck.space8

                            Text {
                                width: 22
                                height: 28
                                verticalAlignment: Text.AlignVCenter
                                text: (index + 1) + "."
                                font.family: Deck.fontFamily
                                font.pixelSize: Deck.fontSizeSmall
                                color: Deck.muted
                            }

                            Rectangle {
                                width: 64
                                height: 28
                                radius: Deck.radiusSmall
                                color: Deck.elevated
                                border.width: 1
                                border.color: Deck.alpha(Deck.accent, 0.35)

                                Text {
                                    objectName: "elideOk"
                                    anchors.centerIn: parent
                                    width: Math.min(implicitWidth, parent.width - 8)
                                    horizontalAlignment: Text.AlignHCenter
                                    text: modelData
                                    font.family: Deck.fontFamily
                                    font.pixelSize: Deck.fontSizeSmall
                                    font.weight: Font.Medium
                                    color: Deck.fg
                                    elide: Text.ElideRight
                                }
                            }

                            TextField {
                                width: parent.variantW
                                height: 28
                                placeholderText: "variant (optional)"
                                placeholderTextColor: Deck.alpha(Deck.muted, 0.6)
                                text: root._keyboardVariants()[index] || ""
                                font.family: Deck.fontFamily
                                font.pixelSize: Deck.fontSizeSmall
                                color: Deck.fg
                                verticalAlignment: TextInput.AlignVCenter
                                selectByMouse: true
                                selectionColor: Deck.alpha(Deck.accent, 0.35)
                                selectedTextColor: Deck.fg
                                leftPadding: 8
                                rightPadding: 8
                                background: Rectangle {
                                    radius: Deck.radiusSmall
                                    color: Deck.bg
                                    border.width: 1
                                    border.color: parent.activeFocus ? Deck.accent : Deck.alpha(Deck.muted, 0.3)
                                }
                                onEditingFinished: {
                                    var ls = root._keyboardLayouts();
                                    var vs = root._keyboardVariants();
                                    vs[index] = text.trim();
                                    root._setLayoutPair(ls, vs);
                                }
                            }

                            ActionButton {
                                text: "↑"
                                compact: true
                                implicitWidth: 30
                                enabled: index > 0
                                onClicked: {
                                    var r = inputLogic.moveLayout(root._keyboardLayouts(), root._keyboardVariants(), index, -1);
                                    root._setLayoutPair(r.layouts, r.variants);
                                }
                            }

                            ActionButton {
                                text: "↓"
                                compact: true
                                implicitWidth: 30
                                enabled: index < root._keyboardLayouts().length - 1
                                onClicked: {
                                    var r = inputLogic.moveLayout(root._keyboardLayouts(), root._keyboardVariants(), index, 1);
                                    root._setLayoutPair(r.layouts, r.variants);
                                }
                            }

                            ActionButton {
                                text: "✕"
                                compact: true
                                implicitWidth: 30
                                variant: "danger"
                                enabled: root._keyboardLayouts().length > 1
                                onClicked: {
                                    var r = inputLogic.removeLayout(root._keyboardLayouts(), root._keyboardVariants(), index);
                                    root._setLayoutPair(r.layouts, r.variants);
                                }
                            }
                        }
                    }

                    // Add layout row
                    Flow {
                        readonly property bool stackedBtn: layoutCol.width < 420
                        readonly property real fieldPairWidth: stackedBtn
                            ? layoutCol.width
                            : Math.max(200, layoutCol.width - addLayoutBtn.width - Deck.space8)
                        readonly property real eachInputW: Math.max(90, Math.floor((fieldPairWidth - Deck.space8) / 2))

                        width: layoutCol.width
                        spacing: Deck.space8

                        TextField {
                            id: addLayoutInput
                            width: parent.eachInputW
                            height: 28
                            placeholderText: "code (e.g. de)"
                            placeholderTextColor: Deck.alpha(Deck.muted, 0.6)
                            font.family: Deck.fontFamily
                            font.pixelSize: Deck.fontSizeSmall
                            color: Deck.fg
                            verticalAlignment: TextInput.AlignVCenter
                            selectByMouse: true
                            selectionColor: Deck.alpha(Deck.accent, 0.35)
                            selectedTextColor: Deck.fg
                            leftPadding: 8
                            rightPadding: 8
                            background: Rectangle {
                                radius: Deck.radiusSmall
                                color: Deck.bg
                                border.width: 1
                                border.color: parent.activeFocus ? Deck.accent : Deck.alpha(Deck.muted, 0.3)
                            }
                        }

                        TextField {
                            id: addVariantInput
                            width: parent.eachInputW
                            height: 28
                            placeholderText: "variant (optional)"
                            placeholderTextColor: Deck.alpha(Deck.muted, 0.6)
                            font.family: Deck.fontFamily
                            font.pixelSize: Deck.fontSizeSmall
                            color: Deck.fg
                            verticalAlignment: TextInput.AlignVCenter
                            selectByMouse: true
                            selectionColor: Deck.alpha(Deck.accent, 0.35)
                            selectedTextColor: Deck.fg
                            leftPadding: 8
                            rightPadding: 8
                            background: Rectangle {
                                radius: Deck.radiusSmall
                                color: Deck.bg
                                border.width: 1
                                border.color: parent.activeFocus ? Deck.accent : Deck.alpha(Deck.muted, 0.3)
                            }
                        }

                        ActionButton {
                            id: addLayoutBtn
                            text: "Add layout"
                            compact: true
                            enabled: addLayoutInput.text.trim().length > 0
                            onClicked: {
                                var r = inputLogic.addLayout(
                                    root._keyboardLayouts(),
                                    root._keyboardVariants(),
                                    addLayoutInput.text,
                                    addVariantInput.text
                                );
                                root._setLayoutPair(r.layouts, r.variants);
                                addLayoutInput.text = "";
                                addVariantInput.text = "";
                            }
                        }
                    }
                }
            }

            // Key Remapping (common XKB remaps as clean searchable dropdowns)
            SectionCard {
                id: kbRemapCard
                visible: (InputService.xkb.option_groups || []).length > 0
                width: parent.width
                cardPadding: viewport.cardPadding
                spacing: 2
                title: "Key Remapping"
                subtitle: "Common key remaps powered by XKB."

                Repeater {
                    model: inputLogic.quickRemapGroupDefs()
                    delegate: ControlRow {
                        id: remapRow
                        required property var modelData
                        required property int index
                        readonly property var groupObj: inputLogic.findXkbGroup(InputService.xkb.option_groups || [], modelData.group)
                        readonly property string currentOpt: inputLogic.activeOptionForGroup(root._activeXkbOptions(), groupObj)

                        visible: groupObj !== null
                        width: parent.width
                        showCardChrome: false
                        showDivider: index > 0
                        cardPadding: 4
                        title: modelData.title
                        description: modelData.description
                        highlighted: currentOpt.length > 0
                        controlsNaturalWidthOverride: 240

                        DropdownSelect {
                            width: remapRow.stacked ? remapRow.contentInnerWidth : 240
                            dropdownWidth: 240
                            searchable: false
                            maxVisibleItems: 8
                            model: inputLogic.xkbDropdownModel(
                                remapRow.groupObj,
                                remapRow.modelData.defaultLabel,
                                remapRow.modelData.presets,
                                remapRow.currentOpt
                            )
                            currentValue: remapRow.currentOpt
                            onActivated: function(val) {
                                root._setXkbGroupOption(remapRow.groupObj, val);
                            }
                        }
                    }
                }
            }

            // Remaining Keyboard catalog options
            InputOptionCard {
                id: kbRepeatCard
                visible: options.length > 0
                width: parent.width
                title: "Repeat & Startup"
                subtitle: "Key repeat timing and initial lock state."
                options: root._orderedInputOptions(root._groupOptions(inputLogic.keyboardGroupName(), ["input.kb_layout", "input.kb_variant", "input.kb_options"]))
                resetToLive: true
            }

            // Collapsed-by-default More XKB Options (compact category + option pickers)
            SectionCard {
                id: kbExtraXkbCard
                readonly property var extraActive: inputLogic.otherActiveXkbOptions(root._activeXkbOptions(), InputService.xkb.option_groups || [])
                visible: inputLogic.otherXkbGroups(InputService.xkb.option_groups || []).length > 0
                width: parent.width
                cardPadding: viewport.cardPadding
                spacing: Deck.space8
                title: extraActive.length > 0
                    ? ("More XKB Options (" + extraActive.length + " active)")
                    : "More XKB Options"
                subtitle: "Additional XKB rules beyond the common remaps above."

                headerAction: ActionButton {
                    text: root.xkbExpanded ? "Hide" : "Show"
                    compact: true
                    onClicked: root.xkbExpanded = !root.xkbExpanded
                }

                Column {
                    id: xkbCol
                    visible: root.xkbExpanded
                    width: parent.width
                    spacing: Deck.space8

                    // Active extra options as removable chips
                    Column {
                        width: parent.width
                        spacing: 4
                        visible: kbExtraXkbCard.extraActive.length > 0

                        Text {
                            text: "Active"
                            font.family: Deck.fontFamily
                            font.pixelSize: Deck.fontSizeSmall
                            font.weight: Font.Medium
                            color: Deck.accent
                        }

                        ChipFlow {
                            width: parent.width
                            layoutClass: viewport.layoutClass
                            layoutShort: viewport.layoutShort
                            spacing: 6

                            Repeater {
                                model: kbExtraXkbCard.extraActive
                                delegate: ActionButton {
                                    required property var modelData
                                    text: String(modelData.label || modelData.code) + " ✕"
                                    compact: true
                                    width: Math.min(implicitWidth, xkbCol.width)
                                    variant: "accent"
                                    onClicked: root._toggleXkbOption(String(modelData.code || ""), [])
                                }
                            }
                        }
                    }

                    ControlRow {
                        id: extraCatRow
                        width: parent.width
                        showCardChrome: false
                        cardPadding: 4
                        title: "Category"
                        description: "Choose an XKB option group to browse."
                        controlsNaturalWidthOverride: 280

                        DropdownSelect {
                            width: extraCatRow.stacked ? extraCatRow.contentInnerWidth : 280
                            dropdownWidth: 280
                            searchable: true
                            searchPlaceholder: "Search categories..."
                            maxVisibleItems: 8
                            model: root._xkbExtraCategoryModel()
                            currentValue: {
                                var g = root._selectedExtraXkbGroupObj();
                                return g ? String(g.group || "") : "";
                            }
                            onActivated: function(val) {
                                root.xkbExtraGroup = val;
                            }
                        }
                    }

                    ControlRow {
                        id: extraOptRow
                        width: parent.width
                        showCardChrome: false
                        showDivider: true
                        cardPadding: 4
                        title: "Toggle option"
                        description: "Select an option to enable or disable it."
                        controlsNaturalWidthOverride: 280

                        DropdownSelect {
                            width: extraOptRow.stacked ? extraOptRow.contentInnerWidth : 280
                            dropdownWidth: 280
                            searchable: true
                            searchPlaceholder: "Search options..."
                            maxVisibleItems: 8
                            placeholder: "Choose an option to toggle..."
                            model: root._xkbExtraOptionModel()
                            currentValue: ""
                            onActivated: function(val) {
                                if (String(val || "").length > 0) {
                                    root._toggleXkbOption(val, []);
                                }
                            }
                        }
                    }
                }
            }

            // Test box
            SectionCard {
                width: parent.width
                cardPadding: Deck.space12
                spacing: Deck.space8
                title: "Keyboard Test Area"

                TextField {
                    width: parent.width
                    height: 32
                    placeholderText: "Type here to test layout..."
                    placeholderTextColor: Deck.alpha(Deck.muted, 0.6)
                    font.family: Deck.fontFamily
                    font.pixelSize: Deck.fontSize
                    color: Deck.fg
                    verticalAlignment: TextInput.AlignVCenter
                    selectByMouse: true
                    selectionColor: Deck.alpha(Deck.accent, 0.35)
                    selectedTextColor: Deck.fg
                    leftPadding: 8
                    rightPadding: 8
                    background: Rectangle {
                        radius: Deck.radiusSmall
                        color: Deck.bg
                        border.width: 1
                        border.color: parent.activeFocus ? Deck.accent : Deck.alpha(Deck.muted, 0.3)
                    }
                }
            }
        }

        // MOUSE TAB
        Column {
            width: viewport.innerWidth
            spacing: Deck.space8
            visible: root.activeTab === "mouse"

            EmptyState {
                visible: !InputService.loading && root._groupOptions(inputLogic.mouseGroupName(), []).length === 0
                width: parent.width
                height: 180
                icon: "󰍽"
                title: "Mouse options unavailable"
                message: "No capable mouse options were detected for this session."
            }

            Column {
                id: mouseColumns
                readonly property var leftOpts: root._partitionMouseOptions(false)
                readonly property var rightOpts: root._partitionMouseOptions(true)
                visible: leftOpts.length > 0 || rightOpts.length > 0
                width: parent.width
                spacing: Deck.space12

                InputOptionCard {
                    id: mouseLeftCard
                    visible: mouseColumns.leftOpts.length > 0
                    width: mouseColumns.width
                    title: "Tracking & Speed"
                    subtitle: "Acceleration curve, pointer sensitivity, scroll speed, and focus."
                    options: mouseColumns.leftOpts
                    resetToLive: false
                }

                InputOptionCard {
                    id: mouseRightCard
                    visible: mouseColumns.rightOpts.length > 0
                    width: mouseColumns.width
                    title: "Buttons & Behavior"
                    subtitle: "Raw input, handedness, and scroll direction."
                    options: mouseColumns.rightOpts
                    resetToLive: false
                }
            }
        }

        // TOUCHPAD TAB
        Column {
            width: viewport.innerWidth
            spacing: Deck.space8
            visible: root.activeTab === "touchpad"

            EmptyState {
                visible: !InputService.loading && root._groupOptions(inputLogic.touchpadGroupName(), []).length === 0
                width: parent.width
                height: 180
                icon: "󰟸"
                title: "Touchpad options unavailable"
                message: "No capable touchpad options were detected for this session."
            }

            Column {
                id: touchpadColumns
                readonly property var leftOpts: root._partitionTouchpadOptions(true)
                readonly property var rightOpts: root._partitionTouchpadOptions(false)
                visible: leftOpts.length > 0 || rightOpts.length > 0
                width: parent.width
                spacing: Deck.space12

                InputOptionCard {
                    id: tpLeftCard
                    visible: touchpadColumns.leftOpts.length > 0
                    width: touchpadColumns.width
                    title: "Scroll & Drag"
                    subtitle: "Scroll speed, drag lock, and natural scrolling."
                    options: touchpadColumns.leftOpts
                    resetToLive: false
                }

                InputOptionCard {
                    id: tpRightCard
                    visible: touchpadColumns.rightOpts.length > 0
                    width: touchpadColumns.width
                    title: "Tapping & Palm Rejection"
                    subtitle: "Tap gestures, clickfinger modes, and typing guard."
                    options: touchpadColumns.rightOpts
                    resetToLive: false
                }
            }
        }

        // GESTURES TAB
        Column {
            id: gesturesTabCol
            readonly property var gestureOpts: root._orderedInputOptions(root._groupOptions("Gestures", []))
            width: viewport.innerWidth
            spacing: Deck.space12
            visible: root.activeTab === "gestures"

            EmptyState {
                visible: !InputService.loading && gesturesTabCol.gestureOpts.length === 0
                width: parent.width
                height: 180
                icon: "󰟸"
                title: "Gesture options unavailable"
                message: "No capable Hyprland gesture options were detected for this session."
            }

            InputOptionCard {
                visible: gesturesTabCol.gestureOpts.length > 0
                width: parent.width
                title: "Workspace Swipe Gestures"
                subtitle: "Trackpad swipe distance, speed threshold, cancel ratio, and direction."
                options: gesturesTabCol.gestureOpts
                resetToLive: false
            }
        }

        // DEVICES TAB
        SectionCard {
            visible: root.activeTab === "devices"
            width: viewport.innerWidth
            cardPadding: viewport.cardPadding
            spacing: Deck.space8
            title: "Input Devices (" + inputLogic.filterDevices(InputService.devices, root.showVirtualDevices).length + ")"

            headerAction: ActionButton {
                visible: root._hiddenVirtualCount() > 0 || root.showVirtualDevices
                text: root.showVirtualDevices
                    ? "Hide virtual"
                    : ("Show virtual (" + root._hiddenVirtualCount() + ")")
                compact: true
                variant: root.showVirtualDevices ? "accent" : "neutral"
                onClicked: root.showVirtualDevices = !root.showVirtualDevices
            }

            Column {
                id: inputDevFlow
                width: parent.width
                spacing: Deck.space8

                Repeater {
                    model: inputLogic.filterDevices(InputService.devices, root.showVirtualDevices)
                    delegate: DeviceCard {
                        required property var modelData
                        width: inputDevFlow.width
                        cardPadding: Deck.space8
                        nested: true
                        inlineBadges: true
                        groupActions: false
                        minInfoWidth: 160
                        highlighted: InputService.draftDevices.hasOwnProperty(modelData.name)
                        title: String(modelData.name || "")
                        badges: [
                            {
                                text: "[" + (modelData.category || "other") + (modelData.virtual ? ", virtual" : "") + "]",
                                textColor: Deck.muted,
                                bgColor: Deck.elevated
                            }
                        ]

                        actions: [
                            ActionButton {
                                visible: InputService.draftDevices.hasOwnProperty(modelData.name)
                                text: "Discard"
                                compact: true
                                onClicked: InputService.clearDeviceDraft(modelData.name)
                            },
                            ActionButton {
                                property bool curNat: !!InputService.effectiveDeviceField(modelData, "natural_scroll")
                                visible: modelData.category === "mouse" || modelData.category === "touchpad"
                                text: "Natural scroll: " + (curNat ? "On" : "Off")
                                compact: true
                                variant: curNat ? "accent" : "neutral"
                                onClicked: InputService.setDeviceDraft(modelData.name, "natural_scroll", !curNat)
                            },
                            ActionButton {
                                property bool curEnabled: InputService.effectiveDeviceField(modelData, "enabled") !== false
                                property bool canDisable: inputLogic.canDisableDevice(InputService.devices, InputService.draftDevices, modelData.name)
                                text: curEnabled ? "Enabled" : "Disabled"
                                compact: true
                                variant: curEnabled ? "accent" : "danger"
                                enabled: !curEnabled || canDisable
                                onClicked: InputService.setDeviceDraft(modelData.name, "enabled", !curEnabled)
                            }
                        ]
                    }
                }
            }
        }
    }
}
