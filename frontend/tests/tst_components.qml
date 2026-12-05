import QtQuick
import QtTest
import "../theme"
import "../services"
import "../components"
import "../pages"
import "../components/keymap.js" as KeyMap

Item {
    id: testRoot
    width: 800
    height: 600
    visible: true

    Component {
        id: editDialogComp
        KeybindEditDialog {}
    }

    Component {
        id: confirmDialogComp
        EditConfirmDialog {}
    }

    Component {
        id: recorderComp
        KeybindRecorder {}
    }

    Component {
        id: allKeybindingsComp
        AllKeybindings {}
    }

    Component {
        id: controlRowComp
        ControlRow {
            width: 740
            title: "Dim screen"
            description: "Minutes before dimming."
            ActionButton {
                objectName: "ctrlBtn"
                text: "10 min"
                compact: true
                implicitWidth: 96
            }
        }
    }

    Component {
        id: sectionCardActionComp
        SectionCard {
            width: 740
            title: "Icon Theme"
            subtitle: "Follows wallpaper"
            headerAction: ActionButton {
                objectName: "hdrBtn"
                text: "Show all"
                compact: true
                implicitWidth: 90
            }
        }
    }

    Component {
        id: deviceCardComp
        DeviceCard {
            width: 840
            title: "YSD Speaker"
            subtitle: "Audio"
            actions: [
                ActionButton {
                    objectName: "devBtn"
                    text: "Connect"
                    compact: true
                    implicitWidth: 88
                }
            ]
        }
    }

    Component {
        id: dropdownComp
        DropdownSelect {
            dropdownWidth: 240
            model: [
                { label: "Papirus-Dynamic ★", value: "Papirus-Dynamic" },
                { label: "Adwaita", value: "Adwaita" },
                "Breeze"
            ]
            currentValue: "Papirus-Dynamic"
        }
    }

    Component {
        id: pageViewportComp
        PageViewport {
            width: 760
            height: 300
            maxContentWidth: 400
            header: PageHeader {
                width: 400
                title: "Header"
                subtitle: "Sticky"
            }
            Rectangle {
                width: 400
                height: 800
                color: Deck.surface
            }
        }
    }

    Component {
        id: subTabBarComp
        SubTabBar {
            width: 700
            tabs: [
                { id: "geometry", label: "Window & Geometry" },
                { id: "effects",  label: "Effects & Animations" },
                { id: "fonts",    label: "Fonts" }
            ]
            activeTab: "geometry"
        }
    }

    TestCase {
        id: testCase
        name: "ComponentHeadlessTests"
        when: windowShown

        // 1. Pure-JS argument validation tests
        function test_argument_validation() {
            // Required arg
            var res1 = KeyMap.validateArgument("", { required: true });
            compare(res1.valid, false);
            compare(res1.error, "Argument is required");

            var res2 = KeyMap.validateArgument("   ", { required: true });
            compare(res2.valid, false);

            var res3 = KeyMap.validateArgument("valid-arg", { required: true });
            compare(res3.valid, true);

            // Newline rejection
            var resNl1 = KeyMap.validateArgument("foo\nbar");
            compare(resNl1.valid, false);
            compare(resNl1.error, "Newlines are not allowed in arguments");

            var resNl2 = KeyMap.validateArgument("foo\rbar");
            compare(resNl2.valid, false);

            // Quotes rejection
            var resQ1 = KeyMap.validateArgument('foo"bar', { rejectQuotes: true });
            compare(resQ1.valid, false);
            compare(resQ1.error, "Quotes are not allowed in this argument");

            var resQ2 = KeyMap.validateArgument("foo'bar", { rejectQuotes: true });
            compare(resQ2.valid, false);

            var resQ3 = KeyMap.validateArgument('foo`bar', { rejectQuotes: true });
            compare(resQ3.valid, false);

            var resQ4 = KeyMap.validateArgument("normal-arg", { rejectQuotes: true });
            compare(resQ4.valid, true);
        }

        // 2. Edit mode: review button enable/disable and flags visibility
        function test_edit_dialog_edit_mode() {
            EditService.dialogMode = "edit";
            var dialog = editDialogComp.createObject(testRoot, {
                visible: true,
                mode: "edit",
                bind: {
                    id: "bind_test_1",
                    modifiers: ["SUPER"],
                    key: "Q",
                    submap: "",
                    dispatcher: { path: "killactive", arg_summary: "" },
                    flags: { locked: false, repeating: false },
                    source_file: "hyprland.lua",
                    source_line: 10
                }
            });
            verify(dialog !== null);
            dialog.initFromBind(dialog.bind);

            // In edit mode without any change, canReview must be false
            compare(dialog.canReview, false, "canReview false when unchanged in edit mode");

            // Flags section must NOT be visible in edit mode
            var flagsSec = findChild(dialog, "flagsSection");
            verify(flagsSec !== null, "flagsSection found");
            compare(flagsSec.visible, false, "flagsSection hidden in edit mode");

            // Submap selector must NOT be visible in edit mode
            var submapSec = findChild(dialog, "submapSection");
            verify(submapSec !== null, "submapSection found");
            compare(submapSec.visible, false, "submapSection hidden in edit mode");

            // Change shortcut -> canReview becomes true
            dialog.newKey = "W";
            compare(dialog.hasShortcutChanged, true);
            compare(dialog.canReview, true, "canReview true after key changed");

            // Empty shortcut -> canReview becomes false
            dialog.newKey = "";
            compare(dialog.canReview, false, "canReview false when newKey empty");
            compare(dialog.validationHint, "Select or record a keyboard shortcut");

            // Restore shortcut and change dispatcher -> canReview becomes true
            dialog.newKey = "Q";
            dialog.preserveDispatcher = false;
            dialog.selectedDispatcherId = "exec_cmd";
            compare(dialog.hasDispatcherChanged, true);
            compare(dialog.canReview, true, "canReview true after dispatcher changed");

            // If recorder becomes active, canReview is blocked
            RecorderService.active = true;
            compare(dialog.canReview, false, "canReview false when recorder active");
            RecorderService.active = false;

            dialog.destroy();
        }

        // 3. Add mode: review button rules, validation hints, flags visible
        function test_edit_dialog_add_mode() {
            EditService.dialogMode = "add";
            var dialog = editDialogComp.createObject(testRoot, {
                visible: true,
                mode: "add"
            });
            verify(dialog !== null);
            compare(dialog.isAddMode, true);
            dialog.initAddMode();

            // Flags section must be visible in add mode
            var flagsSec = findChild(dialog, "flagsSection");
            verify(flagsSec !== null, "flagsSection found");
            compare(flagsSec.visible, true, "flagsSection visible in add mode");

            // Initially without key: canReview is false
            dialog.newKey = "";
            compare(dialog.canReview, false);
            compare(dialog.validationHint, "Select or record a keyboard shortcut");

            // Key given, but no dispatcher:
            dialog.newKey = "T";
            dialog.rawExpressionMode = false;
            dialog.selectedDispatcherId = "";
            compare(dialog.canReview, false);
            compare(dialog.validationHint, "Choose an action / dispatcher");

            // Dispatcher selected with required argument:
            dialog.selectedDispatcherId = "exec_cmd";
            dialog.selectedDispatcherLabel = "Launch Application / Command";
            dialog.selectedSchema = [{ name: "command", type: "string", required: true }];
            dialog.selectedArgValue = "";
            compare(dialog.canReview, false);
            compare(dialog.validationHint, "Enter required argument for Launch Application / Command");

            // Required argument filled -> canReview is true, validationHint is empty
            dialog.selectedArgValue = "kitty";
            compare(dialog.canReview, true);
            compare(dialog.validationHint, "");

            // Raw expression mode without text -> canReview false
            dialog.rawExpressionMode = true;
            dialog.rawExpressionText = "";
            compare(dialog.canReview, false);
            compare(dialog.validationHint, "Enter a raw expression");

            // Raw expression mode with text -> canReview true
            dialog.rawExpressionText = 'hl.dispatch("exec", "kitty")';
            compare(dialog.canReview, true);
            compare(dialog.validationHint, "");

            dialog.destroy();
        }

        // 4. Conflict banner visibility
        function test_conflict_banner_visibility() {
            EditService.dialogMode = "add";
            var dialog = editDialogComp.createObject(testRoot, {
                visible: true,
                mode: "add"
            });
            verify(dialog !== null);

            var banner = findChild(dialog, "conflictBanner");
            verify(banner !== null, "conflictBanner found");

            // Initially no conflict
            ConflictCheckService.hasConflicts = false;
            ConflictCheckService.disabledHeld = false;
            compare(banner.visible, false, "conflictBanner hidden when no conflicts");

            // Set hasConflicts = true
            ConflictCheckService.hasConflicts = true;
            compare(banner.visible, true, "conflictBanner visible when hasConflicts is true");

            // Reset
            ConflictCheckService.hasConflicts = false;
            ConflictCheckService.disabledHeld = true;
            compare(banner.visible, true, "conflictBanner visible when disabledHeld is true");

            ConflictCheckService.reset();
            compare(banner.visible, false);

            dialog.destroy();
        }

        // 5. KeybindRecorder: acceptance and leave() calls
        function test_recorder_flow_and_exit_paths() {
            var recorder = recorderComp.createObject(testRoot);
            verify(recorder !== null);

            var leaveCount = 0;
            RecorderService.leaveHandler = function(cb) {
                leaveCount++;
                if (cb) cb({ success: true, submap: "default" });
            };
            RecorderService.statusHandler = function(cb) {
                if (cb) cb({ submap: "default" });
            };

            // Test accepted signal on synthesized key event
            var acceptedReceived = false;
            var capturedMask = 0;
            var capturedK = "";
            var capturedDisp = "";

            recorder.accepted.connect(function(mask, k, disp) {
                acceptedReceived = true;
                capturedMask = mask;
                capturedK = k;
                capturedDisp = disp;
            });

            recorder.open();
            recorder.recorderState = "listening";

            // Synthesize Super+Return key sequence
            var event = {
                modifiers: Qt.MetaModifier,
                key: Qt.Key_Return,
                nativeScanCode: 36,
                accepted: false
            };
            recorder.handleKeyEvent(event);

            compare(recorder.recorderState, "captured");
            compare(recorder.capturedKey, "Return");
            compare(recorder.capturedModmask, 64);

            // Commit captured -> emits accepted and calls leaveAndClose
            var prevLeave = leaveCount;
            recorder.commitCaptured();
            verify(acceptedReceived, "accepted signal emitted");
            compare(capturedK, "Return");
            compare(capturedMask, 64);
            compare(leaveCount, prevLeave + 1, "leave() called on commitCaptured");

            // Exit path 2: cancel via leaveAndClose(true)
            prevLeave = leaveCount;
            var cancelledReceived = false;
            recorder.cancelled.connect(function() {
                cancelledReceived = true;
            });
            recorder.open();
            recorder.leaveAndClose(true);
            verify(cancelledReceived, "cancelled signal emitted");
            compare(leaveCount, prevLeave + 1, "leave() called on cancel");

            // Exit path 3: commitManual
            prevLeave = leaveCount;
            recorder.manualKeyText = "Escape";
            recorder.manualModmask = 0;
            recorder.commitManual();
            compare(leaveCount, prevLeave + 1, "leave() called on commitManual");

            recorder.destroy();
        }

        // 6. EditConfirmDialog instantiation
        function test_confirm_dialog_instantiation() {
            var confirm = confirmDialogComp.createObject(testRoot);
            verify(confirm !== null);
            confirm.destroy();
        }

        // 7. Delete keybind preserves position and clamped index
        function test_delete_keybind_preserves_position() {
            var mockBinds = [];
            for (var i = 0; i < 40; i++) {
                mockBinds.push({
                    id: "b_" + i,
                    modifiers: ["SUPER"],
                    key: "Key" + i,
                    submap: "",
                    category: "Apps",
                    original_line: "bind=SUPER,Key" + i + ",exec,app" + i
                });
            }
            KeybindData.binds = mockBinds;

            var page = allKeybindingsComp.createObject(testRoot, {
                width: 700,
                height: 500
            });
            verify(page !== null);
            tryCompare(page, "initialLoadDone", true);

            var lv = findChild(page, "listView");
            verify(lv !== null, "listView found");

            // Scroll down to index 25
            lv.positionViewAtIndex(25, 0); // ListView.Beginning
            page.selectedIndex = 25;
            page.expandedIndex = 25;

            var beforeY = lv.contentY;
            verify(beforeY > 0, "contentY should be scrolled down");

            // User triggers delete on b_25
            var op = { action: "delete", bindId: "b_25" };
            page.saveScrollPositionForOp(op);
            compare(page.shouldRestorePosition, true);
            compare(page.savedSelectedIndex, 25);
            compare(page.savedScrollY, beforeY);

            // Backend completes delete: remove b_25 from KeybindData.binds
            var updated = mockBinds.slice();
            updated.splice(25, 1);
            KeybindData.binds = updated;

            // Wait for position to restore
            tryCompare(lv, "contentY", beforeY);
            compare(page.shouldRestorePosition, false);
            compare(page.selectedIndex, 25, "selectedIndex remains at 25");
            compare(page.expandedIndex, -1, "expanded row collapsed");
            compare(page.filteredBinds[25].id, "b_26", "item at index 25 is now the successor b_26");

            page.destroy();
            KeybindData.binds = [];
        }

        // 8. ControlRow grouped vs stacked placement and SectionCard headerAction
        function test_control_row_and_section_card_header_action() {
            var row = controlRowComp.createObject(testRoot);
            verify(row !== null);
            wait(10);
            compare(row.stacked, false);
            var btn = findChild(row, "ctrlBtn");
            verify(btn !== null);
            var ptWide = btn.mapToItem(row, 0, 0);
            // cardPadding (12) + labelColumnWidth (260) + space12 (12) = 284
            compare(Math.round(ptWide.x), 284);

            row.width = 300;
            wait(10);
            compare(row.stacked, true);
            var ptNarrow = btn.mapToItem(row, 0, 0);
            compare(Math.round(ptNarrow.x), 12);
            verify(ptNarrow.y > 12);
            row.destroy();

            // descriptionInTooltip + right-aligned controls stay compact single-row when wide, stack when narrow
            var tipRow = controlRowComp.createObject(testRoot, {
                width: 500,
                descriptionInTooltip: true,
                groupControls: false
            });
            verify(tipRow !== null);
            wait(10);
            compare(tipRow.allowSpread, true);
            compare(tipRow.stacked, false);
            var tipBtn = findChild(tipRow, "ctrlBtn");
            verify(tipBtn !== null);
            var ptTipWide = tipBtn.mapToItem(tipRow, 0, 0);
            // Right-aligned inside 500 card with 12px padding -> 500 - 12 - 96 = 392
            compare(Math.round(ptTipWide.x), 392);

            tipRow.width = 240;
            wait(10);
            compare(tipRow.stacked, true);
            var ptTipNarrow = tipBtn.mapToItem(tipRow, 0, 0);
            compare(Math.round(ptTipNarrow.x), 12);
            verify(ptTipNarrow.y > 12);
            tipRow.destroy();

            var card = sectionCardActionComp.createObject(testRoot);
            verify(card !== null);
            wait(10);
            var hbtn = findChild(card, "hdrBtn");
            verify(hbtn !== null);
            hbtn.visible = false;
            wait(10);
            hbtn.visible = true;
            wait(10);
            compare(hbtn.visible, true);
            var hpt = hbtn.mapToItem(card, 0, 0);
            // Right-aligned inside 740 card with 12px padding -> 740 - 12 - 90 = 638
            verify(hpt.x >= 620);
            card.destroy();
        }

        // 9. DeviceCard grouped actions alignment and narrow wrapping
        function test_device_card_grouped_actions() {
            var dc = deviceCardComp.createObject(testRoot);
            verify(dc !== null);
            wait(10);
            var btn = findChild(dc, "devBtn");
            verify(btn !== null);
            var ptShort = btn.mapToItem(dc, 0, 0);
            // cardPadding (12) + defaultDeviceInfoColumnWidth (280) + space12 (12) = 304
            compare(Math.round(ptShort.x), 304);
            compare(Math.round(ptShort.y), Math.round((dc.height - btn.height) / 2));

            dc.subtitle = "Profile: Wired connection 1 · IP: 192.168.1.9/24 · GW: 192.168.1.1\nDNS: 8.8.8.8";
            wait(10);
            compare(Math.round(btn.mapToItem(dc, 0, 0).x), 304);
            compare(Math.round(btn.mapToItem(dc, 0, 0).y), Math.round((dc.height - btn.height) / 2));
            dc.subtitle = "Audio";

            dc.title = "Raptor Lake-P/U/H cAVS Digital Microphone Long Label";
            wait(10);
            var ptLong = btn.mapToItem(dc, 0, 0);
            verify(ptLong.x > 304);
            compare(Math.round(ptLong.y), Math.round((dc.height - btn.height) / 2));

            dc.groupActions = false;
            wait(10);
            var ptRight = btn.mapToItem(dc, 0, 0);
            verify(ptRight.x > 700);
            dc.groupActions = true;

            compare(dc.color, Deck.surface);
            dc.nested = true;
            wait(10);
            compare(dc.color, Deck.alpha(Deck.bg, 0.35));
            dc.nested = false;
            wait(10);
            compare(dc.color, Deck.surface);

            dc.width = 300;
            wait(10);
            var ptNarrow = btn.mapToItem(dc, 0, 0);
            compare(Math.round(ptNarrow.x), 12);
            verify(ptNarrow.y > 12);
            dc.destroy();
        }

        // 10. DropdownSelect model normalization, selection, and popup close
        function test_dropdown_select_model_and_activation() {
            var gotVal = "";
            var gotLbl = "";
            var dd = dropdownComp.createObject(testRoot);
            verify(dd !== null);
            dd.activated.connect(function(v, l) {
                gotVal = v;
                gotLbl = l;
            });
            wait(10);
            compare(dd.normalizedItems.length, 3);
            compare(dd.currentLabel, "Papirus-Dynamic ★");
            compare(dd.popupOpened, false);

            dd.openMenu();
            wait(20);
            compare(dd.popupOpened, true);

            var secondRow = findChild(dd.popupContent, "optRow_1");
            verify(secondRow !== null);
            mouseClick(secondRow);
            wait(20);
            compare(gotVal, "Adwaita");
            compare(gotLbl, "Adwaita");
            compare(dd.popupOpened, false);

            dd.currentValue = "Breeze";
            wait(10);
            compare(dd.currentLabel, "Breeze");
            dd.destroy();
        }

        // 11. PageViewport scrolls from side gutters & header band and shows scrollbar only when needed
        function test_page_viewport_scroll_gutters_and_scrollbar() {
            var vp = pageViewportComp.createObject(testRoot);
            verify(vp !== null);
            wait(20);
            var vf = vp.verticalFlickable;
            verify(vf !== null);
            compare(Math.round(vf.width), 760);
            verify(vp.verticalScrollNeeded, "scrollbar should be needed when overflowing");

            var stage = findChild(vp, "pageViewportStage");
            verify(stage !== null);
            verify(stage.x > 100, "stage centered with >100px left/right gutters: x=" + stage.x);

            // Wheel in left gutter (outside centered stage)
            mouseWheel(vp, 20, 200, 0, -120);
            wait(120);
            verify(vf.contentY > 0, "left gutter wheel scrolls viewport (contentY=" + vf.contentY + ")");

            // Wheel in right gutter (outside centered stage)
            var yAfterLeft = vf.contentY;
            mouseWheel(vp, 740, 200, 0, -120);
            wait(120);
            verify(vf.contentY > yAfterLeft, "right gutter wheel scrolls viewport");

            // Wheel over sticky header band (above vFlick)
            var yAfterRight = vf.contentY;
            mouseWheel(vp, 20, 24, 0, 120);
            wait(100);
            verify(vf.contentY < yAfterRight, "header band wheel scrolls viewport");

            // Shrink content height below viewport height -> scrollbar no longer needed
            vp.height = 1200;
            wait(20);
            compare(vp.verticalScrollNeeded, false);
            vp.destroy();
        }

        // 12. SubTabBar renders tabs, switches activeTab on click, and wraps cleanly when narrow
        function test_sub_tab_bar_selection_and_responsive_wrap() {
            var bar = subTabBarComp.createObject(testRoot);
            verify(bar !== null);
            var clickedId = "";
            bar.tabSelected.connect(function(tabId) {
                clickedId = tabId;
                bar.activeTab = tabId;
            });
            wait(20);
            compare(bar.singleRow, true);
            var wideHeight = bar.height;

            var effectsTab = findChild(bar, "subTab_effects");
            verify(effectsTab !== null);
            mouseClick(effectsTab);
            wait(20);
            compare(clickedId, "effects");
            compare(bar.activeTab, "effects");

            bar.width = 220;
            wait(20);
            compare(bar.singleRow, false);
            verify(bar.height > wideHeight, "narrow SubTabBar should wrap onto multiple rows");
            bar.destroy();
        }
    }
}
