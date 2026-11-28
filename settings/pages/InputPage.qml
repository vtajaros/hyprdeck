import QtQuick
import QtQuick.Controls
import "../theme"
import "../shared_components"
import "../components"
import "../services"

Item {
    id: root

    property string activeTab: "keyboard" // "keyboard" | "mouse" | "touchpad" | "devices"
    property bool showVirtualDevices: false
    property bool xkbExpanded: false
    property bool xkbShowAllGroups: false
    property string xkbQuery: ""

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
        widthProfile: root.activeTab === "keyboard" ? "form" : "grid"
        allowTwoColumns: true

        header: PageHeader {
            icon: "󰌌"
            title: "Input"
            subtitle: "Keyboard layouts, XKB options, mouse, touchpad, and per-device rules."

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
        ChipFlow {
            width: viewport.innerWidth
            layoutClass: viewport.layoutClass
            layoutShort: viewport.layoutShort
            spacing: Deck.space8

            Repeater {
                model: [
                    { id: "keyboard", label: "Keyboard" },
                    { id: "mouse", label: "Mouse" },
                    { id: "touchpad", label: "Touchpad" },
                    { id: "devices", label: "Devices" }
                ]
                delegate: ActionButton {
                    required property var modelData
                    text: modelData.label
                    compact: true
                    variant: root.activeTab === modelData.id ? "accent" : "neutral"
                    onClicked: root.activeTab = modelData.id
                }
            }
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

            // Collapsed-by-default Advanced: XKB Options
            SectionCard {
                visible: (InputService.xkb.option_groups || []).length > 0
                width: parent.width
                cardPadding: Deck.space12
                spacing: Deck.space8
                title: "Advanced: XKB options (" + root._parseCsv(InputService.effectiveOptionValue("input.kb_options") || "").length + " selected)"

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

                    // Selected row
                    Column {
                        width: parent.width
                        spacing: 4
                        visible: root._parseCsv(InputService.effectiveOptionValue("input.kb_options") || "").length > 0

                        Text {
                            text: "Selected"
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
                                model: root._parseCsv(InputService.effectiveOptionValue("input.kb_options") || "")
                                delegate: ActionButton {
                                    required property string modelData
                                    text: modelData + " ✕"
                                    compact: true
                                    width: Math.min(implicitWidth, xkbCol.width)
                                    variant: "accent"
                                    onClicked: root._toggleXkbOption(modelData, [])
                                }
                            }
                        }
                    }

                    // Search + Common/All toggle
                    Flow {
                        readonly property bool stacked: xkbCol.width < 380
                        width: xkbCol.width
                        spacing: Deck.space8

                        TextField {
                            id: xkbSearchField
                            width: (parent.stacked || !xkbAllBtn.visible)
                                ? xkbCol.width
                                : Math.max(120, xkbCol.width - xkbAllBtn.width - Deck.space8)
                            height: 28
                            placeholderText: "Search XKB options..."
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
                            text: root.xkbQuery
                            onTextChanged: root.xkbQuery = text
                            background: Rectangle {
                                radius: Deck.radiusSmall
                                color: Deck.bg
                                border.width: 1
                                border.color: parent.activeFocus ? Deck.accent : Deck.alpha(Deck.muted, 0.3)
                            }
                        }

                        ActionButton {
                            id: xkbAllBtn
                            visible: root.xkbQuery.trim().length === 0
                            text: root.xkbShowAllGroups ? "Common only" : "All groups"
                            compact: true
                            variant: root.xkbShowAllGroups ? "accent" : "neutral"
                            onClicked: root.xkbShowAllGroups = !root.xkbShowAllGroups
                        }
                    }

                    Repeater {
                        model: {
                            var groups = InputService.xkb.option_groups || [];
                            if (root.xkbQuery.trim().length > 0) {
                                return inputLogic.filterXkbOptionGroups(groups, root.xkbQuery);
                            }
                            return root.xkbShowAllGroups ? groups : inputLogic.commonXkbGroups(groups);
                        }
                        delegate: Column {
                            required property var modelData
                            width: xkbCol.width
                            spacing: 4

                            Text {
                                width: parent.width
                                text: modelData.description || modelData.group || ""
                                font.family: Deck.fontFamily
                                font.pixelSize: Deck.fontSizeSmall
                                font.weight: Font.Medium
                                color: Deck.accent
                                wrapMode: Text.WordWrap
                            }

                            ChipFlow {
                                id: xkbFlow
                                width: parent.width
                                layoutClass: viewport.layoutClass
                                layoutShort: viewport.layoutShort
                                spacing: 6

                                Repeater {
                                    model: modelData.options || []
                                    delegate: ActionButton {
                                        required property var modelData
                                        readonly property string optCode: String(modelData.code || "")
                                        readonly property string optLabel: String(modelData.description || modelData.code || "")
                                        text: optLabel
                                        compact: true
                                        width: Math.min(implicitWidth, xkbFlow.width)
                                        variant: root._hasXkbOption(optCode) ? "accent" : "neutral"
                                        onClicked: root._toggleXkbOption(optCode, [])
                                    }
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

            Flow {
                id: mouseColumns
                readonly property var leftOpts: root._partitionMouseOptions(false)
                readonly property var rightOpts: root._partitionMouseOptions(true)
                readonly property bool bothCols: leftOpts.length > 0 && rightOpts.length > 0
                visible: leftOpts.length > 0 || rightOpts.length > 0
                width: parent.width
                spacing: viewport.twoColumns ? viewport.columnSpacing : Deck.space12
                readonly property bool allowSpread: true

                InputOptionCard {
                    id: mouseLeftCard
                    visible: mouseColumns.leftOpts.length > 0
                    width: (viewport.twoColumns && mouseColumns.bothCols) ? viewport.twoColumnCardWidth : mouseColumns.width
                    height: (viewport.twoColumns && mouseColumns.bothCols)
                        ? Math.max(mouseLeftCard.implicitHeight, mouseRightCard.implicitHeight)
                        : implicitHeight
                    title: "Tracking & Speed"
                    subtitle: "Acceleration curve, pointer sensitivity, scroll speed, and focus."
                    options: mouseColumns.leftOpts
                    resetToLive: false
                }

                InputOptionCard {
                    id: mouseRightCard
                    visible: mouseColumns.rightOpts.length > 0
                    width: (viewport.twoColumns && mouseColumns.bothCols) ? viewport.twoColumnCardWidth : mouseColumns.width
                    height: (viewport.twoColumns && mouseColumns.bothCols)
                        ? Math.max(mouseLeftCard.implicitHeight, mouseRightCard.implicitHeight)
                        : implicitHeight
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

            Flow {
                id: touchpadColumns
                readonly property var leftOpts: root._partitionTouchpadOptions(true)
                readonly property var rightOpts: root._partitionTouchpadOptions(false)
                readonly property bool bothCols: leftOpts.length > 0 && rightOpts.length > 0
                visible: leftOpts.length > 0 || rightOpts.length > 0
                width: parent.width
                spacing: viewport.twoColumns ? viewport.columnSpacing : Deck.space12
                readonly property bool allowSpread: true

                InputOptionCard {
                    id: tpLeftCard
                    visible: touchpadColumns.leftOpts.length > 0
                    width: (viewport.twoColumns && touchpadColumns.bothCols) ? viewport.twoColumnCardWidth : touchpadColumns.width
                    height: (viewport.twoColumns && touchpadColumns.bothCols)
                        ? Math.max(tpLeftCard.implicitHeight, tpRightCard.implicitHeight)
                        : implicitHeight
                    title: "Scroll & Drag"
                    subtitle: "Scroll speed, drag lock, and natural scrolling."
                    options: touchpadColumns.leftOpts
                    resetToLive: false
                }

                InputOptionCard {
                    id: tpRightCard
                    visible: touchpadColumns.rightOpts.length > 0
                    width: (viewport.twoColumns && touchpadColumns.bothCols) ? viewport.twoColumnCardWidth : touchpadColumns.width
                    height: (viewport.twoColumns && touchpadColumns.bothCols)
                        ? Math.max(tpLeftCard.implicitHeight, tpRightCard.implicitHeight)
                        : implicitHeight
                    title: "Tapping & Palm Rejection"
                    subtitle: "Tap gestures, clickfinger modes, and typing guard."
                    options: touchpadColumns.rightOpts
                    resetToLive: false
                }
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

            Flow {
                id: inputDevFlow
                width: parent.width
                spacing: Deck.space8
                readonly property bool allowSpread: true
                readonly property bool twoCol: width >= 740
                readonly property real cardW: twoCol ? Math.floor((width - Deck.space8) / 2) : width

                Repeater {
                    model: inputLogic.filterDevices(InputService.devices, root.showVirtualDevices)
                    delegate: DeviceCard {
                        required property var modelData
                        width: inputDevFlow.cardW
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
