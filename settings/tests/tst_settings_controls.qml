import QtQuick
import QtTest
import "../components"
import "../shared_components"
import "../theme"
import "../components/GlobalSearchIndex.js" as GlobalSearchIndex

TestCase {
    id: tc
    name: "tst_settings_controls"

    CloseGuard {
        id: guard
        recorderActive: false
        editDialogOpen: false
        dialogOpen: false
    }

    SettingControlLogic {
        id: boolLogic
        optionType: "bool"
        value: true
    }

    SettingControlLogic {
        id: enumLogic
        optionType: "enum"
    }

    SettingControlLogic {
        id: intLogic
        optionType: "int"
        value: 8
        minValue: 0
        maxValue: 50
        stepValue: 1
    }

    SettingControlLogic {
        id: floatLogic
        optionType: "float"
        value: 0.95
        minValue: 0.1
        maxValue: 1.0
        stepValue: 0.05
    }

    SettingControlLogic {
        id: colorLogic
        optionType: "color"
        value: "0xee0b0e10"
    }

    SettingRow {
        id: fadedSettingRow
        option: ({ id: "decoration.blur.size", label: "Blur Size", type: "int", capable: true })
        enabled: false
    }

    DisplayControlLogic {
        id: dispLogic
    }

    InputControlLogic {
        id: inputLogic
    }

    AudioControlLogic {
        id: audioLogic
    }

    BluetoothControlLogic {
        id: btLogic
    }

    NetworkControlLogic {
        id: netLogic
    }

    ThemesControlLogic {
        id: themesLogic
    }

    PowerControlLogic {
        id: pwrLogic
    }

    KeyboardControlLogic {
        id: kbLogic
    }

    function test_close_guard_blocks_when_prompt_open() {
        guard.dialogOpen = false;
        verify(guard.closeAllowed);
        guard.dialogOpen = true;
        verify(!guard.closeAllowed);
        guard.dialogOpen = false;
    }

    function test_int_clamping_and_step() {
        compare(intLogic.clampNumber(-5), 0);
        compare(intLogic.clampNumber(100), 50);
        compare(intLogic.clampNumber(12.4), 12);
    }

    function test_float_clamping() {
        compare(floatLogic.clampNumber(0.0), 0.1);
        compare(floatLogic.clampNumber(1.5), 1.0);
        verify(Math.abs(floatLogic.clampNumber(0.55) - 0.55) < 0.001);
    }

    function test_color_validation() {
        verify(colorLogic.isValidColor("0xee0b0e10"));
        verify(colorLogic.isValidColor("#0b0e10"));
        verify(!colorLogic.isValidColor("not-a-color"));
    }

    function test_display_clean_scale_and_warning() {
        verify(dispLogic.isCleanScale(1920, 1200, 1.0));
        verify(dispLogic.isCleanScale(1920, 1200, 1.25));
        verify(dispLogic.isCleanScale(1920, 1200, 1.5));
        verify(dispLogic.isCleanScale(1920, 1200, 2.0));
        verify(!dispLogic.isCleanScale(1920, 1200, 1.75));
        verify(!dispLogic.isCleanScale(1920, 1200, 1.33));
        compare(dispLogic.scaleWarningText(1920, 1200, 1.25), "");
        compare(dispLogic.scaleWarningText(1920, 1200, 1.75), "fractional: may blur");
    }

    function test_display_brightness_floor() {
        compare(dispLogic.clampBrightness(0), 5);
        compare(dispLogic.clampBrightness(4), 5);
        compare(dispLogic.clampBrightness(-10), 5);
        compare(dispLogic.clampBrightness(5), 5);
        compare(dispLogic.clampBrightness(68), 68);
        compare(dispLogic.clampBrightness(140), 100);
    }

    function test_display_last_output_guard() {
        var single = [{ name: "eDP-1", disabled: false }];
        verify(!dispLogic.canDisableOutput(single, {}, "eDP-1"));

        var dual = [{ name: "eDP-1", disabled: false }, { name: "HDMI-A-1", disabled: false }];
        verify(dispLogic.canDisableOutput(dual, {}, "HDMI-A-1"));
        verify(!dispLogic.canDisableOutput(dual, { "HDMI-A-1": { disabled: true } }, "eDP-1"));
    }

    function test_display_transform_labels() {
        compare(dispLogic.transformLabel(0), "Normal");
        compare(dispLogic.transformLabel(1), "90°");
        compare(dispLogic.transformLabel(3), "270°");
        compare(dispLogic.transformLabel(7), "Flipped 270°");
    }

    function test_input_layout_list_operations() {
        var r1 = inputLogic.addLayout(["us"], ["intl"], "de", "nodeadkeys");
        compare(r1.layouts.join(","), "us,de");
        compare(r1.variants.join(","), "intl,nodeadkeys");

        var r2 = inputLogic.moveLayout(r1.layouts, r1.variants, 1, -1);
        compare(r2.layouts.join(","), "de,us");
        compare(r2.variants.join(","), "nodeadkeys,intl");

        var r3 = inputLogic.removeLayout(r2.layouts, r2.variants, 0);
        compare(r3.layouts.join(","), "us");
        compare(r3.variants.join(","), "intl");

        // Cannot remove the last remaining layout
        var r4 = inputLogic.removeLayout(r3.layouts, r3.variants, 0);
        compare(r4.layouts.join(","), "us");
    }

    function test_input_risky_detection_and_modal_state() {
        var catalog = [
            { id: "input.repeat_rate", risky: false },
            { id: "input.kb_layout", risky: true },
            { id: "input.sensitivity", risky: true }
        ];
        verify(!inputLogic.hasRiskyChanges({ "input.repeat_rate": 35 }, {}, catalog));
        verify(inputLogic.hasRiskyChanges({ "input.kb_layout": "de" }, {}, catalog));
        verify(inputLogic.hasRiskyChanges({}, { "at-translated-set-2-keyboard": { enabled: false } }, catalog));
        verify(inputLogic.modalActive(true, false));
        verify(inputLogic.modalActive(false, true));
        verify(!inputLogic.modalActive(false, false));
    }

    function test_input_virtual_device_filtering_and_last_device_guard() {
        var devs = [
            { name: "at-translated-set-2-keyboard", category: "keyboard", virtual: false, enabled: true },
            { name: "fcitx5-virtual-kbd", category: "keyboard", virtual: true, enabled: true },
            { name: "elan-touchpad", category: "touchpad", virtual: false, enabled: true }
        ];
        compare(inputLogic.filterDevices(devs, false).length, 2);
        compare(inputLogic.filterDevices(devs, true).length, 3);
        verify(!inputLogic.canDisableDevice(devs, {}, "at-translated-set-2-keyboard"));
        verify(!inputLogic.canDisableDevice(devs, {}, "elan-touchpad"));
        verify(inputLogic.canDisableDevice(devs, {}, "fcitx5-virtual-kbd"));
    }

    function test_audio_volume_clamping_and_labels() {
        compare(audioLogic.clampVolume(-5, 100), 0);
        compare(audioLogic.clampVolume(120, 100), 100);
        compare(audioLogic.clampVolume(120, 150), 120);
        compare(audioLogic.clampVolume(200, 200), 150);
        compare(audioLogic.kindLabel("bluez"), "Bluetooth");
        compare(audioLogic.kindLabel("hdmi"), "HDMI");
        compare(audioLogic.kindLabel("alsa"), "ALSA");
        compare(audioLogic.kindLabel("other"), "Other");
        compare(audioLogic.muteLabel(true), "Muted");
        compare(audioLogic.muteLabel(false), "Mute");
        compare(audioLogic.balanceWarningText(0), "");
        compare(audioLogic.balanceWarningText(12), "L/R diff: 12%");
    }

    function test_bluetooth_filters_and_destructive_confirm() {
        var devs = [
            { address: "D4:50:8A:CA:53:FF", alias: "YSD Speaker", paired: true, connected: true, is_default_sink: true },
            { address: "11:22:33:44:55:66", alias: "Keychron K2", paired: true, connected: false, is_default_sink: false },
            { address: "AA:BB:CC:DD:EE:FF", alias: "Nearby Buds", paired: false, connected: false, is_default_sink: false, rssi: -58 }
        ];
        var safety = {
            disconnecting_default_audio: true,
            default_audio_name: "YSD Speaker",
            powering_off_disconnects: true,
            connected_names: ["YSD Speaker"]
        };
        compare(btLogic.pairedDevices(devs).length, 2);
        compare(btLogic.discoveredDevices(devs).length, 1);
        verify(btLogic.needsConfirm("power_off", null, safety));
        verify(btLogic.destructiveConsequence("power_off", null, safety).indexOf("YSD Speaker") >= 0);
        verify(btLogic.needsConfirm("disconnect", devs[0], safety));
        verify(!btLogic.needsConfirm("disconnect", devs[1], safety));
        verify(btLogic.needsConfirm("remove", devs[1], safety));
        compare(btLogic.rssiLabel(-58), "-58 dBm");
        compare(btLogic.rssiLabel(null), "");
        compare(btLogic.adapterSubtitle({ alias: "arch-del", address: "88:F4:DA:1B:CB:45" }, false), "Adapter: arch-del");
        compare(btLogic.adapterSubtitle({ alias: "arch-del", address: "88:F4:DA:1B:CB:45" }, true), "Adapter: arch-del (88:F4:DA:1B:CB:45)");
        compare(btLogic.pairedDeviceSubtitle({ address: "D4:50:8A:CA:53:FF", is_audio: true }, false), "Audio");
        compare(btLogic.pairedDeviceSubtitle({ address: "D4:50:8A:CA:53:FF", is_audio: true }, true), "Audio · D4:50:8A:CA:53:FF");
        compare(btLogic.discoveredDeviceSubtitle({ address: "AA:BB:CC:DD:EE:FF", rssi: -58 }, false), "-58 dBm");
        compare(btLogic.discoveredDeviceSubtitle({ address: "AA:BB:CC:DD:EE:FF", rssi: -58 }, true), "-58 dBm · AA:BB:CC:DD:EE:FF");
    }

    function test_network_connectivity_and_destructive_confirm() {
        compare(netLogic.connectivityLabel("full"), "Online");
        compare(netLogic.connectivityLabel("none"), "Offline");
        var safetyCut = { wifi_off_would_cut_session: true };
        verify(netLogic.needsConfirm("wifi_off", null, safetyCut));
        verify(netLogic.destructiveConsequence("wifi_off", null, safetyCut).indexOf("only active connection") >= 0);

        var devCut = { name: "wlp0s20f3", would_cut_current_session: true };
        var devSafe = { name: "enp62s0", would_cut_current_session: false };
        verify(netLogic.needsConfirm("disconnect", devCut, {}));
        verify(!netLogic.needsConfirm("disconnect", devSafe, {}));

        var connCut = { name: "EWAKWI-FI_5G", would_cut_current_session: true };
        verify(netLogic.destructiveConsequence("forget", connCut, {}).indexOf("only active connection") >= 0);
        compare(netLogic.wifiStateBanner(false, true, {}), "NetworkManager is unavailable.");
        compare(netLogic.wifiStateBanner(true, false, {}), "No Wi-Fi device found.");
    }

    function test_themes_scope_labels_and_cursor_clamp() {
        compare(themesLogic.applyScopeLabel("live"), "Applies live");
        compare(themesLogic.applyScopeLabel("new_apps"), "Applies to new apps (restart apps to pick up)");
        compare(themesLogic.applyScopeLabel("next_login"), "Requires re-login (overridden by GTK_THEME env)");
        compare(themesLogic.iconBadgeText("Papirus-Dynamic"), "Follows wallpaper (recommended)");
        compare(themesLogic.iconBadgeText("Papirus-Dark"), "Resets on next wallpaper change");
        compare(themesLogic.clampCursorSize(8), 16);
        compare(themesLogic.clampCursorSize(100), 64);
        compare(themesLogic.clampCursorSize(32), 32);
        verify(themesLogic.hasConflict([{ id: "gtk_theme_env_override" }], "gtk_theme_env_override"));
        verify(!themesLogic.hasConflict([], "gtk_theme_env_override"));
    }

    function test_power_minutes_ordering_and_turbo_confirm() {
        compare(pwrLogic.secToMin(300), 5);
        compare(pwrLogic.secToMin(0), 1);
        compare(pwrLogic.secToMin(100000), 1440);
        compare(pwrLogic.minToSec(10), 600);
        compare(pwrLogic.minToSec(0.5), 30);
        compare(pwrLogic.minToSec(0), 30);
        compare(pwrLogic.minToSec(2000), 86400);
        compare(pwrLogic.validateIdleOrder(300, 600, 900), "");
        verify(pwrLogic.validateIdleOrder(600, 600, 900).length > 0);
        verify(pwrLogic.validateIdleOrder(300, 900, 900).length > 0);
        verify(pwrLogic.validateIdleOrder(10, 600, 900).length > 0);
        verify(pwrLogic.validateIdleOrder(300, 600, 90000).length > 0);
        compare(pwrLogic.roleLabel("dim"), "Dim screen");
        compare(pwrLogic.roleLabel("lock"), "Lock session");
        compare(pwrLogic.roleLabel("dpms"), "Turn off display");
        compare(pwrLogic.roleLabel("suspend"), "Suspend");
        compare(pwrLogic.roleLabel("other"), "Custom listener");
        compare(pwrLogic.eppLabel("balance_performance"), "Balanced");
        verify(pwrLogic.needsTurboConfirm(false));
        verify(!pwrLogic.needsTurboConfirm(true));
        var txt = pwrLogic.formatCopyAllText({ hostname: "arch-del", os_name: "Arch Linux" });
        verify(txt.indexOf("Hostname: arch-del") >= 0);
        verify(txt.indexOf("Machine ID") < 0);
    }

    function test_keyboard_status_and_button_labels() {
        compare(kbLogic.statusText(false, false, false), "Keybind Studio launcher script not found");
        compare(kbLogic.statusText(false, true, true), "Keybind Studio launcher script not found");
        compare(kbLogic.statusText(true, false, false), "Not currently running (launches on demand)");
        compare(kbLogic.statusText(true, true, false), "Background daemon running (window closed)");
        compare(kbLogic.statusText(true, true, true), "Keybind Studio is open");
        compare(kbLogic.statusText(true, false, null), "Not currently running (launches on demand)");

        compare(kbLogic.windowStateBadge(false, false), "Closed");
        compare(kbLogic.windowStateBadge(true, false), "Standby");
        compare(kbLogic.windowStateBadge(true, true), "Open");

        compare(kbLogic.buttonLabel(false, false), "Open Keybind Studio");
        compare(kbLogic.buttonLabel(false, null), "Open Keybind Studio");
        compare(kbLogic.buttonLabel(false, true), "Focus Keybind Studio");
        compare(kbLogic.buttonLabel(true, false), "Opening...");
        compare(kbLogic.buttonLabel(true, true), "Opening...");
    }

    function test_input_group_options_mouse_and_touchpad() {
        var sampleOpts = [
            { id: "input.kb_layout", group: "Keyboard", capable: true },
            { id: "input.repeat_rate", group: "Keyboard", capable: true },
            { id: "input.follow_mouse", group: "Mouse", capable: true },
            { id: "input.sensitivity", group: "Mouse", capable: true },
            { id: "input.touchpad.natural_scroll", group: "Touchpad", capable: true },
            { id: "input.touchpad.tap_to_click", group: "Touchpad", capable: false }
        ];
        var mouseOpts = inputLogic.groupOptions(sampleOpts, inputLogic.mouseGroupName(), []);
        compare(mouseOpts.length, 2);
        compare(mouseOpts[0].id, "input.follow_mouse");

        var tpOpts = inputLogic.groupOptions(sampleOpts, inputLogic.touchpadGroupName(), []);
        compare(tpOpts.length, 1);
        compare(tpOpts[0].id, "input.touchpad.natural_scroll");

        var kbOpts = inputLogic.groupOptions(sampleOpts, inputLogic.keyboardGroupName(), ["input.kb_layout"]);
        compare(kbOpts.length, 1);
        compare(kbOpts[0].id, "input.repeat_rate");
    }

    function test_network_rescan_on_show_logic() {
        // Trigger on show when empty or stale (> 30s)
        verify(netLogic.shouldAutoRescanOnShow(true, true, true, true, false, false, false, 0, 100000, 105000, 30000));
        verify(netLogic.shouldAutoRescanOnShow(true, true, true, true, false, false, false, 5, 0, 105000, 30000));
        verify(netLogic.shouldAutoRescanOnShow(true, true, true, true, false, false, false, 5, 100000, 131000, 30000));
        // Skip when recent (<= 30s) and non-empty
        verify(!netLogic.shouldAutoRescanOnShow(true, true, true, true, false, false, false, 5, 100000, 120000, 30000));
        // Skip when not visible, unavailable, no wifi, wifi off, busy, scanning, or loading
        verify(!netLogic.shouldAutoRescanOnShow(false, true, true, true, false, false, false, 0, 0, 100000, 30000));
        verify(!netLogic.shouldAutoRescanOnShow(true, false, true, true, false, false, false, 0, 0, 100000, 30000));
        verify(!netLogic.shouldAutoRescanOnShow(true, true, false, true, false, false, false, 0, 0, 100000, 30000));
        verify(!netLogic.shouldAutoRescanOnShow(true, true, true, false, false, false, false, 0, 0, 100000, 30000));
        verify(!netLogic.shouldAutoRescanOnShow(true, true, true, true, true, false, false, 0, 0, 100000, 30000));
        verify(!netLogic.shouldAutoRescanOnShow(true, true, true, true, false, true, false, 0, 0, 100000, 30000));
        verify(!netLogic.shouldAutoRescanOnShow(true, true, true, true, false, false, true, 0, 0, 100000, 30000));
    }

    function test_setting_control_enum_label_default() {
        compare(enumLogic.enumOptionLabel(""), "Default");
        compare(enumLogic.enumOptionLabel(null), "Default");
        compare(enumLogic.enumOptionLabel("flat"), "flat");
        compare(enumLogic.enumOptionLabel("adaptive"), "adaptive");

        enumLogic.formatLabels = true;
        enumLogic.optionLabels = { led: "LED" };
        compare(enumLogic.enumOptionLabel("bottom-left"), "Bottom Left");
        compare(enumLogic.enumOptionLabel("floating"), "Floating");
        compare(enumLogic.enumOptionLabel("led"), "LED");
        compare(enumLogic.enumOptionLabel("24h"), "24h");

        var dd = enumLogic.dropdownItems(["top-left", "bottom-center", "led"]);
        compare(dd.length, 3);
        compare(dd[0].value, "top-left");
        compare(dd[0].label, "Top Left");
        compare(dd[1].value, "bottom-center");
        compare(dd[1].label, "Bottom Center");
        compare(dd[2].value, "led");
        compare(dd[2].label, "LED");

        enumLogic.formatLabels = false;
        enumLogic.optionLabels = ({});
    }

    function test_disabled_setting_row_is_faded() {
        compare(fadedSettingRow.enabled, false);
        compare(fadedSettingRow.opacity, 0.45);
        fadedSettingRow.enabled = true;
        compare(fadedSettingRow.opacity, 1);
        fadedSettingRow.enabled = false;
    }

    function test_input_xkb_search_and_common_filter() {
        var groups = [
            { group: "grp", description: "Switching to another layout", options: [
                { code: "grp:alt_shift_toggle", description: "Alt+Shift" },
                { code: "grp:win_space_toggle", description: "Win+Space" }
            ] },
            { group: "caps", description: "Caps Lock behavior", options: [
                { code: "caps:escape", description: "Make Caps Lock an additional Esc" }
            ] },
            { group: "keypad", description: "Numeric keypad", options: [
                { code: "keypad:pointerkeys", description: "Mouse keys" }
            ] }
        ];
        var common = inputLogic.commonXkbGroups(groups);
        compare(common.length, 2);
        compare(common[0].group, "grp");
        compare(common[1].group, "caps");

        var filtered = inputLogic.filterXkbOptionGroups(groups, "esc");
        compare(filtered.length, 1);
        compare(filtered[0].group, "caps");
        compare(filtered[0].options.length, 1);
        compare(filtered[0].options[0].code, "caps:escape");
    }

    function test_input_xkb_quick_remap_helpers() {
        var groups = [
            { group: "caps", description: "Caps Lock behavior", options: [
                { code: "caps:backspace", description: "Make Caps Lock an additional Backspace" },
                { code: "caps:escape", description: "Make Caps Lock an additional Esc" }
            ] },
            { group: "ctrl", description: "Ctrl position", options: [
                { code: "ctrl:nocaps", description: "Caps Lock as Ctrl" }
            ] },
            { group: "terminate", description: "Key sequence to kill the X server", options: [
                { code: "terminate:ctrl_alt_bksp", description: "Ctrl+Alt+Backspace" }
            ] }
        ];

        var capsGrp = inputLogic.findXkbGroup(groups, "caps");
        verify(capsGrp !== null);

        var capsDef = inputLogic.quickRemapGroupDefs()[0];
        var model = inputLogic.xkbDropdownModel(capsGrp, capsDef.defaultLabel, capsDef.presets, "");
        compare(model.length, 3);
        compare(model[0].value, "");
        compare(model[0].label, "Default");
        compare(model[1].value, "caps:backspace");
        compare(model[1].label, "Backspace");
        compare(model[2].value, "caps:escape");
        compare(model[2].label, "Escape");

        var active = ["caps:escape", "terminate:ctrl_alt_bksp"];
        compare(inputLogic.activeOptionForGroup(active, capsGrp), "caps:escape");

        // Replacing caps option keeps unrelated options intact
        var replaced = inputLogic.setGroupOption(active, capsGrp, "caps:backspace");
        compare(replaced.join(","), "terminate:ctrl_alt_bksp,caps:backspace");

        // Setting default ("") clears only the caps group
        var cleared = inputLogic.setGroupOption(replaced, capsGrp, "");
        compare(cleared.join(","), "terminate:ctrl_alt_bksp");

        // Other groups & other active options
        var others = inputLogic.otherXkbGroups(groups);
        compare(others.length, 1);
        compare(others[0].group, "terminate");

        var extraActive = inputLogic.otherActiveXkbOptions(replaced, groups);
        compare(extraActive.length, 1);
        compare(extraActive[0].code, "terminate:ctrl_alt_bksp");
        compare(extraActive[0].label, "Ctrl+Alt+Backspace");
    }

    function test_audio_partition_active_and_inactive() {
        var devs = [
            { name: "sink1", is_default: true, running_state: "SUSPENDED" },
            { name: "sink2", is_default: false, running_state: "RUNNING" },
            { name: "sink3", is_default: false, running_state: "SUSPENDED" },
            { name: "sink4", is_default: false, running_state: "IDLE" }
        ];
        var part = audioLogic.partitionDevices(devs);
        compare(part.active.length, 3);
        compare(part.active[0].name, "sink1");
        compare(part.active[1].name, "sink2");
        compare(part.active[2].name, "sink4");
        compare(part.inactive.length, 1);
        compare(part.inactive[0].name, "sink3");
    }

    function test_network_dedupe_saved_connections() {
        var devices = [
            { name: "wlp0s20f3", type: "wifi", state: "connected", is_active: true, active_connection: "HomeWiFi", ip4_address: "192.168.1.3/24", ip4_gateway: "192.168.1.1", ip4_dns: ["8.8.8.8"], mac: "AA:BB:CC:DD:EE:FF" },
            { name: "enp62s0", type: "ethernet", state: "disconnected", is_active: false, active_connection: "" }
        ];
        var conns = [
            { uuid: "u0", name: "lo", type: "loopback", active: true },
            { uuid: "u1", name: "HomeWiFi", type: "802-11-wireless", ssid: "HomeWiFi", active: true },
            { uuid: "u2", name: "OfficeWiFi", type: "802-11-wireless", ssid: "OfficeWiFi", active: false },
            { uuid: "u3", name: "Wired connection 1", type: "802-3-ethernet", active: false }
        ];
        var saved = netLogic.savedConnectionsExcludingActiveDevices(conns, devices);
        compare(saved.length, 2);
        compare(saved[0].uuid, "u2");
        compare(saved[1].uuid, "u3");

        var savedWithLo = netLogic.savedConnectionsExcludingActiveDevices(conns, devices, true);
        compare(savedWithLo.length, 3);
        compare(savedWithLo[0].uuid, "u0");

        compare(netLogic.deviceFriendlyName(devices[0]), "Wi-Fi");
        compare(netLogic.deviceFriendlyName(devices[1]), "Ethernet");
        compare(netLogic.deviceStateLabel(devices[0]), "Active");
        compare(netLogic.deviceStateLabel(devices[1]), "Disconnected");
        compare(netLogic.deviceSummarySubtitle(devices[0]), "HomeWiFi");
        compare(netLogic.deviceSummarySubtitle(devices[1]), "Disconnected");
        verify(netLogic.deviceTechnicalDetails(devices[0]).indexOf("wlp0s20f3") >= 0);
        verify(netLogic.deviceTechnicalDetails(devices[0]).indexOf("192.168.1.3/24") >= 0);
        verify(netLogic.deviceTechnicalDetails(devices[0]).indexOf("8.8.8.8") >= 0);

        compare(netLogic.activeWifiDevice(devices).name, "wlp0s20f3");
        compare(netLogic.findSavedConnectionForSsid(conns, "OfficeWiFi").uuid, "u2");
        compare(netLogic.findSavedConnectionForSsid(conns, "Missing"), null);
    }

    function test_themes_chip_truncation_with_current() {
        var items = ["A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "CurTheme"];
        var collapsed = themesLogic.visibleThemeChips(items, "CurTheme", false, 8);
        compare(collapsed.length, 9);
        compare(collapsed[0], "CurTheme");
        compare(collapsed[1], "A");
        compare(collapsed[8], "H");

        var expanded = themesLogic.visibleThemeChips(items, "CurTheme", true, 8);
        compare(expanded.length, 11);
    }

    function test_responsive_layout_class_boundaries_and_hysteresis() {
        compare(ResponsiveLogic.computeLayoutClass(350, ""), "compact");
        compare(ResponsiveLogic.computeLayoutClass(439, ""), "compact");
        compare(ResponsiveLogic.computeLayoutClass(440, ""), "medium");
        compare(ResponsiveLogic.computeLayoutClass(679, ""), "medium");
        compare(ResponsiveLogic.computeLayoutClass(680, ""), "wide");
        compare(ResponsiveLogic.computeLayoutClass(819, ""), "wide");
        compare(ResponsiveLogic.computeLayoutClass(820, ""), "expanded");
        compare(ResponsiveLogic.computeLayoutClass(939, ""), "expanded");
        compare(ResponsiveLogic.computeLayoutClass(940, ""), "xl");
        compare(ResponsiveLogic.computeLayoutClass(1224, ""), "xl");

        // +/- 24px hysteresis around 440, 680, 820, 940
        compare(ResponsiveLogic.computeLayoutClass(455, "compact"), "compact");
        compare(ResponsiveLogic.computeLayoutClass(464, "compact"), "medium");
        compare(ResponsiveLogic.computeLayoutClass(425, "medium"), "medium");
        compare(ResponsiveLogic.computeLayoutClass(415, "medium"), "compact");

        compare(ResponsiveLogic.computeLayoutClass(695, "medium"), "medium");
        compare(ResponsiveLogic.computeLayoutClass(704, "medium"), "wide");
        compare(ResponsiveLogic.computeLayoutClass(660, "wide"), "wide");
        compare(ResponsiveLogic.computeLayoutClass(655, "wide"), "medium");

        compare(ResponsiveLogic.computeLayoutClass(835, "wide"), "wide");
        compare(ResponsiveLogic.computeLayoutClass(844, "wide"), "expanded");
        compare(ResponsiveLogic.computeLayoutClass(800, "expanded"), "expanded");
        compare(ResponsiveLogic.computeLayoutClass(795, "expanded"), "wide");

        compare(ResponsiveLogic.computeLayoutClass(955, "expanded"), "expanded");
        compare(ResponsiveLogic.computeLayoutClass(964, "expanded"), "xl");
        compare(ResponsiveLogic.computeLayoutClass(920, "xl"), "xl");
        compare(ResponsiveLogic.computeLayoutClass(915, "xl"), "expanded");

        // Sweep oscillation around 940: once xl, oscillating 920..960 never flaps
        var cls = ResponsiveLogic.computeLayoutClass(1224, "");
        compare(cls, "xl");
        var sweep = [960, 935, 920, 945, 918, 955];
        for (var i = 0; i < sweep.length; i++) {
            cls = ResponsiveLogic.computeLayoutClass(sweep[i], cls);
            compare(cls, "xl");
        }
    }

    function test_responsive_sidebar_modes_and_short_viewport() {
        compare(ResponsiveLogic.sidebarModeForWindowWidth(1880), "full");
        compare(ResponsiveLogic.sidebarModeForWindowWidth(1502), "full");
        compare(ResponsiveLogic.sidebarModeForWindowWidth(1100), "full");
        compare(ResponsiveLogic.sidebarModeForWindowWidth(1099), "narrow");
        compare(ResponsiveLogic.sidebarModeForWindowWidth(930), "narrow");
        compare(ResponsiveLogic.sidebarModeForWindowWidth(760), "narrow");
        compare(ResponsiveLogic.sidebarModeForWindowWidth(759), "rail");
        compare(ResponsiveLogic.sidebarModeForWindowWidth(741), "rail");
        compare(ResponsiveLogic.sidebarModeForWindowWidth(455), "rail");

        // +/- 24px hysteresis around 760 and 1100
        compare(ResponsiveLogic.sidebarModeForWindowWidth(775, "rail"), "rail");
        compare(ResponsiveLogic.sidebarModeForWindowWidth(784, "rail"), "narrow");
        compare(ResponsiveLogic.sidebarModeForWindowWidth(741, "narrow"), "narrow");
        compare(ResponsiveLogic.sidebarModeForWindowWidth(735, "narrow"), "rail");

        compare(ResponsiveLogic.sidebarModeForWindowWidth(1115, "narrow"), "narrow");
        compare(ResponsiveLogic.sidebarModeForWindowWidth(1124, "narrow"), "full");
        compare(ResponsiveLogic.sidebarModeForWindowWidth(1080, "full"), "full");
        compare(ResponsiveLogic.sidebarModeForWindowWidth(1075, "full"), "narrow");

        // Half-tile oscillation around 741..775 stays "rail" with zero flapping
        var mode = ResponsiveLogic.sidebarModeForWindowWidth(741, "");
        compare(mode, "rail");
        var halfSweep = [741, 755, 765, 775, 760, 745];
        for (var j = 0; j < halfSweep.length; j++) {
            mode = ResponsiveLogic.sidebarModeForWindowWidth(halfSweep[j], mode);
            compare(mode, "rail");
        }

        compare(ResponsiveLogic.maxWidthForProfile("form"), 740);
        compare(ResponsiveLogic.maxWidthForProfile("list"), 840);
        compare(ResponsiveLogic.maxWidthForProfile("dense"), 800);
        compare(ResponsiveLogic.maxWidthForProfile("grid"), 1020);
        compare(ResponsiveLogic.maxWidthForProfile(""), 1100);
        compare(ResponsiveLogic.maxWidthForProfile("unknown"), 1100);

        compare(ResponsiveLogic.sidebarWidthForMode("full"), 256);
        compare(ResponsiveLogic.sidebarWidthForMode("narrow"), 216);
        compare(ResponsiveLogic.sidebarWidthForMode("rail"), 64);

        compare(ResponsiveLogic.isLayoutShort(560), true);
        compare(ResponsiveLogic.isLayoutShort(639), true);
        compare(ResponsiveLogic.isLayoutShort(640), false);
        compare(ResponsiveLogic.isLayoutShort(738), false);
    }

    function test_responsive_header_and_setting_row_wrap_decisions() {
        // Header actions wrap when min(title, 180) + spacing + actions exceeds availableWidth
        compare(ResponsiveLogic.shouldWrapHeaderActions(700, 120, 220, 12), false);
        compare(ResponsiveLogic.shouldWrapHeaderActions(400, 120, 220, 12), true);
        compare(ResponsiveLogic.shouldWrapHeaderActions(500, 120, 0, 12), false);

        // SettingRow stacking
        compare(ResponsiveLogic.shouldStackSettingRow(680, 220, 352, 12), false);
        compare(ResponsiveLogic.shouldStackSettingRow(500, 220, 352, 12), true);

        // DeviceCard actions wrap
        compare(ResponsiveLogic.shouldWrapDeviceActions(680, 240, 210, 12), false);
        compare(ResponsiveLogic.shouldWrapDeviceActions(420, 240, 210, 12), true);
    }

    function test_keybind_row_and_dialog_responsive_decisions() {
        compare(ResponsiveLogic.keybindRowModeForClass("compact"), "stacked");
        compare(ResponsiveLogic.keybindRowModeForClass("medium"), "two-line");
        compare(ResponsiveLogic.keybindRowModeForClass("cozy"), "two-line");
        compare(ResponsiveLogic.keybindRowModeForClass("wide"), "columns");
        compare(ResponsiveLogic.keybindRowModeForClass("expanded"), "columns");
        compare(ResponsiveLogic.keybindRowModeForClass("xl"), "columns");

        compare(ResponsiveLogic.keybindActionsCollapsed("compact"), true);
        compare(ResponsiveLogic.keybindActionsCollapsed("medium"), true);
        compare(ResponsiveLogic.keybindActionsCollapsed("wide"), false);
        compare(ResponsiveLogic.keybindActionsCollapsed("expanded"), false);
        compare(ResponsiveLogic.keybindActionsCollapsed("xl"), false);

        var c1 = ResponsiveLogic.clampDialogSize(640, 580, 1000, 700);
        compare(c1.width, 640);
        compare(c1.height, 580);

        var c2 = ResponsiveLogic.clampDialogSize(640, 580, 455, 560);
        compare(c2.width, 431);
        compare(c2.height, 536);
    }

    BackupsLogic {
        id: backupsLogic
    }

    function test_backups_logic_grouping_and_decisions() {
        var sample = [
            { id: "qt1", file_name: "qt6ct.conf", created_at: "2026-11-16T08:00:00Z", available: true, is_current: false, reason: "edit", size: 120 },
            { id: "hl1", file_name: "hyprland.lua", created_at: "2026-11-16T09:00:00Z", available: true, is_current: false, reason: "edit", size: 2048 },
            { id: "hl2", file_name: "hyprland.lua", created_at: "2026-11-16T10:00:00Z", available: true, is_current: true, reason: "pre-restore", size: 2050 }
        ];
        var filters = backupsLogic.extractFileFilters(sample);
        compare(filters[0], "All");
        compare(filters[1], "hyprland.lua");
        compare(filters[2], "qt6ct.conf");

        var sorted = backupsLogic.groupAndSortBackups(sample, "All");
        compare(sorted.length, 3);
        compare(sorted[0].id, "hl2");
        compare(sorted[1].id, "hl1");
        compare(sorted[2].id, "qt1");

        var onlyQt = backupsLogic.groupAndSortBackups(sample, "qt6ct.conf");
        compare(onlyQt.length, 1);
        compare(onlyQt[0].id, "qt1");

        compare(backupsLogic.reasonLabel("pre-restore"), "Pre-restore");
        compare(backupsLogic.reasonLabel("edit"), "Edit");
        compare(backupsLogic.reasonLabel("other"), "Other");

        compare(backupsLogic.canRestore(sorted[0], false), false); // is_current
        compare(backupsLogic.canRestore(sorted[1], false), true);
        compare(backupsLogic.canRestore(sorted[1], true), false); // busy
        compare(backupsLogic.canRestore({ available: false, is_current: false }, false), false);

        compare(backupsLogic.layoutMode(1020), "split");
        compare(backupsLogic.layoutMode(900), "split");
        compare(backupsLogic.layoutMode(700), "stacked");
        compare(backupsLogic.layoutMode(637), "stacked");
        compare(backupsLogic.layoutMode(500), "compact");

        compare(backupsLogic.classifyDiffLine("+added"), "add");
        compare(backupsLogic.classifyDiffLine("-removed"), "remove");
        compare(backupsLogic.classifyDiffLine("@@ -1,2 +1,2 @@"), "hunk");
        compare(backupsLogic.classifyDiffLine("+++ b/file"), "meta");
        compare(backupsLogic.classifyDiffLine(" context"), "context");
    }

    HyprlandPreviewLogic {
        id: previewLogic
    }

    function test_hyprland_preview_color_and_layout() {
        compare(previewLogic.parseHyprColor("0xee0b0e10", "#cc000000"), "#ee0b0e10");
        compare(previewLogic.parseHyprColor("0x1A2B3C", "#cc000000"), "#1a2b3c");
        compare(previewLogic.parseHyprColor("rgba(112233aa)", "#cc000000"), "#aa112233");
        compare(previewLogic.parseHyprColor("#AABBCC", "#cc000000"), "#aabbcc");
        compare(previewLogic.parseHyprColor("invalid", "#cc000000"), "#cc000000");

        var dw = previewLogic.computeWindowRects(400, 160, "dwindle", 8, 0.55, 0, "slave");
        compare(dw.length, 3);
        compare(dw[0].x, 0);
        compare(dw[0].height, 160);
        verify(dw[1].x >= dw[0].x + dw[0].width + 8);
        compare(dw[1].x, dw[2].x);
        verify(dw[2].y >= dw[1].y + dw[1].height + 8);

        var fs = previewLogic.computeWindowRects(400, 160, "dwindle", 8, 0.55, 1, "slave");
        compare(fs.length, 3);
        compare(fs[0].x, 0);
        compare(fs[1].x, 0);
        compare(fs[2].height, 160);

        var msLow = previewLogic.computeWindowRects(400, 160, "master", 6, 0.35, 0, "master");
        var msHigh = previewLogic.computeWindowRects(400, 160, "master", 6, 0.70, 0, "inherit");
        compare(msLow.length, 3);
        compare(msHigh.length, 3);
        verify(msHigh[0].width > msLow[0].width);
        compare(msLow[0].title, "New Master");
        compare(msHigh[1].title, "Inherit 1");

        // Variable window counts (1..5) and resizeDelta
        var one = previewLogic.computeWindowRects(400, 200, "dwindle", 8, 0.55, 0, "slave", 1, 0);
        compare(one.length, 1);
        compare(one[0].width, 400);
        compare(one[0].height, 200);

        for (var cnt = 2; cnt <= 5; cnt++) {
            var dRects = previewLogic.computeWindowRects(420, 220, "dwindle", 6, 0.55, cnt % 2, "slave", cnt, 0.14);
            var mRects = previewLogic.computeWindowRects(420, 220, "master", 6, 0.55, 0, "slave", cnt, -0.14);
            compare(dRects.length, cnt);
            compare(mRects.length, cnt);
            for (var ri = 0; ri < cnt; ri++) {
                verify(dRects[ri].width > 0 && dRects[ri].height > 0);
                verify(mRects[ri].width > 0 && mRects[ri].height > 0);
                for (var rj = ri + 1; rj < cnt; rj++) {
                    var dDisjoint = (dRects[ri].x + dRects[ri].width <= dRects[rj].x)
                        || (dRects[rj].x + dRects[rj].width <= dRects[ri].x)
                        || (dRects[ri].y + dRects[ri].height <= dRects[rj].y)
                        || (dRects[rj].y + dRects[rj].height <= dRects[ri].y);
                    var mDisjoint = (mRects[ri].x + mRects[ri].width <= mRects[rj].x)
                        || (mRects[rj].x + mRects[rj].width <= mRects[ri].x)
                        || (mRects[ri].y + mRects[ri].height <= mRects[rj].y)
                        || (mRects[rj].y + mRects[rj].height <= mRects[ri].y);
                    verify(dDisjoint);
                    verify(mDisjoint);
                }
            }
        }
    }

    function test_setting_control_values_equal() {
        verify(floatLogic.valuesEqual("float", 0.94 + 0.06, 1.0));
        verify(floatLogic.valuesEqual("float", 0.9600001, 0.96));
        verify(!floatLogic.valuesEqual("float", 0.95, 0.96));
        verify(intLogic.valuesEqual("int", 8, 8.0));
        verify(!intLogic.valuesEqual("int", 8, 9));
        verify(boolLogic.valuesEqual("bool", true, 1));
        verify(!boolLogic.valuesEqual("bool", true, false));
        verify(colorLogic.valuesEqual("color", "0xEE0B0E10", " 0xee0b0e10 "));
        verify(!colorLogic.valuesEqual("color", "0xee0b0e10", "0xff000000"));
        verify(enumLogic.valuesEqual("enum", "master", "master"));
        verify(!enumLogic.valuesEqual("enum", "master", "dwindle"));
    }

    function test_display_control_scale_and_dropdown_helpers() {
        compare(dispLogic.clampScale(0.1), 0.5);
        compare(dispLogic.clampScale(4.5), 3.0);
        compare(dispLogic.clampScale(1.27), 1.25);
        compare(dispLogic.clampScale(1.28), 1.3);

        compare(dispLogic.formatScale(1.0), "1x");
        compare(dispLogic.formatScale(1.25), "1.25x");
        compare(dispLogic.formatScale(1.5), "1.5x");

        var tOpts = dispLogic.transformOptions();
        compare(tOpts.length, 8);
        compare(tOpts[0].value, "0");
        compare(tOpts[0].label, "Normal");
        compare(tOpts[7].value, "7");
        compare(tOpts[7].label, "Flipped 270°");

        var mOpts = dispLogic.modeOptions(["1920x1200@60.00Hz", "2560x1440@144.00Hz"]);
        compare(mOpts.length, 2);
        compare(mOpts[0].value, "1920x1200@60.00");
        compare(mOpts[0].label, "1920x1200@60.00Hz");
        compare(mOpts[1].value, "2560x1440@144.00");

        var mirOpts = dispLogic.mirrorOptions([{ name: "eDP-1" }, { name: "HDMI-A-1" }], "eDP-1");
        compare(mirOpts.length, 2);
        compare(mirOpts[0].value, "none");
        compare(mirOpts[1].value, "HDMI-A-1");
    }

    function test_keyboard_control_grouping() {
        var sampleBinds = [
            { id: "1", category: "Apps", dispatcher: { path: "exec_cmd", arg_summary: "/usr/local/bin/spectacle-hypr --region" } },
            { id: "2", category: "Media & Hardware", dispatcher: { path: "exec_cmd", arg_summary: "grim -g \"$(slurp)\" - | spectacle --edit-nonexistent" } },
            { id: "3", category: "Media & Hardware", dispatcher: { path: "exec_cmd", arg_summary: "quickshell ipc call launcher toggle" } },
            { id: "4", category: "Media & Hardware", dispatcher: { path: "exec_cmd", arg_summary: "playerctl play-pause" } },
            { id: "5", category: "Apps", dispatcher: { path: "exec_cmd", arg_summary: "kitty" } },
            { id: "6", category: "Apps", dispatcher: { path: "exec_cmd", arg_summary: "kitty -e htop" } },
            { id: "7", category: "Apps", dispatcher: { path: "exec_cmd", arg_summary: "kitty --title float" } },
            { id: "8", category: "Apps", dispatcher: { path: "exec_cmd", arg_summary: "firefox" } },
            { id: "9", category: "Windows", dispatcher: { path: "killactive", arg_summary: "" } },
            { id: "10", category: "Workspaces", dispatcher: { path: "workspace", arg_summary: "1" } },
            { id: "11", category: "System", dispatcher: { path: "exec_cmd", arg_summary: "pkill -x wlogout || wlogout -b 5" } }
        ];

        compare(kbLogic.extractExecKey(sampleBinds[0]), "spectacle");
        compare(kbLogic.extractExecKey(sampleBinds[1]), "spectacle");
        compare(kbLogic.extractExecKey(sampleBinds[10]), "wlogout");

        var groups = kbLogic.groupShortcuts(sampleBinds);
        var byId = {};
        for (var i = 0; i < groups.length; i++) {
            byId[groups[i].id] = groups[i];
        }

        compare(byId["tool:spectacle"].title, "Spectacle & Screenshots");
        compare(byId["tool:spectacle"].binds.length, 2);
        compare(byId["tool:quickshell"].binds.length, 1);
        compare(byId["tool:playerctl"].binds.length, 1);
        compare(byId["app:kitty"].title, "Kitty");
        compare(byId["app:kitty"].binds.length, 3);
        compare(byId["app_launchers"].binds.length, 1);
        compare(byId["windows"].binds.length, 1);
        compare(byId["workspaces"].binds.length, 1);
        compare(byId["system"].binds.length, 1);
    }

    function test_keyboard_placement_grouping_and_suggestions() {
        var binds = [
            { modifiers: ["SUPER"], key: "Q", key_kind: "keysym", submap: "" },
            { modifiers: ["SUPER"], key: "V", key_kind: "keysym", submap: "" },
            { modifiers: ["SUPER", "SHIFT"], key: "S", key_kind: "keysym", submap: "" },
            { modifiers: ["SUPER"], key: "M", key_kind: "keysym", submap: "" },
            { modifiers: ["SUPER", "SHIFT"], key: "P", key_kind: "keysym", submap: "" },
            { modifiers: ["ALT"], key: "Tab", key_kind: "keysym", submap: "" },
            { modifiers: [], key: "XF86AudioMute", key_kind: "keysym", submap: "" }
        ];

        var groups = kbLogic.groupShortcutsByPlacement(binds);
        var byId = {};
        for (var i = 0; i < groups.length; i++) {
            byId[groups[i].id] = groups[i];
        }

        compare(byId["place:lh_super"].binds.length, 2);
        compare(byId["place:lh_super_shift"].binds.length, 1);
        compare(byId["place:rh_super"].binds.length, 1);
        compare(byId["place:rh_super_shift"].binds.length, 1);
        compare(byId["place:alt"].binds.length, 1);
        compare(byId["place:media_mouse"].binds.length, 1);

        var suggestions = kbLogic.suggestUnmappedCombos(binds, "All");
        compare(suggestions.length, 3);
        compare(suggestions[0].id, "lh_super");
        compare(suggestions[1].id, "lh_super_shift");

        var superKeys = suggestions[0].items.map(function(x) { return x.key; });
        compare(superKeys.indexOf("Q"), -1);
        compare(superKeys.indexOf("V"), -1);
        verify(superKeys.indexOf("G") !== -1);
        verify(superKeys.indexOf("R") !== -1);

        var superShiftKeys = suggestions[1].items.map(function(x) { return x.key; });
        compare(superShiftKeys.indexOf("S"), -1);
        verify(superShiftKeys.indexOf("T") !== -1);
    }

    function test_display_clean_scale_stops_and_contrast() {
        var dims = dispLogic.parseModeDimensions("2560x1440@144.00Hz", 1920, 1200);
        compare(dims.width, 2560);
        compare(dims.height, 1440);

        var dimsFallback = dispLogic.parseModeDimensions("", 1920, 1200);
        compare(dimsFallback.width, 1920);
        compare(dimsFallback.height, 1200);

        var stops1200 = dispLogic.supportedScaleStops(1920, 1200, [], 1.25);
        compare(stops1200, [1, 1.25, 1.5, 1.6, 2, 2.5, 3]);

        var stops1440 = dispLogic.supportedScaleStops(2560, 1440, [], 1.0);
        compare(stops1440, [1, 1.25, 1.6, 2, 2.5]);

        compare(dispLogic.scaleStopIndex(stops1200, 1.5), 2);
        compare(dispLogic.nearestScaleStopIndex(stops1200, 0.0), 0);
        compare(dispLogic.nearestScaleStopIndex(stops1200, 1.0), 6);
        compare(dispLogic.nearestScaleStopIndex(stops1200, 0.34), 2);

        compare(Qt.colorEqual(Deck.contrastOn("#b8cfa6"), Deck.bg), true);
        compare(Qt.colorEqual(Deck.contrastOn("#1f3a60"), Deck.fg), true);
    }

    function test_power_epp_slider_and_lid_dropdown() {
        var epps = ["default", "performance", "balance_performance", "balance_power", "power"];
        compare(pwrLogic.eppShortLabel("performance"), "Perf");
        compare(pwrLogic.eppShortLabel("balance_performance"), "Bal");
        compare(pwrLogic.eppShortLabel("balance_power"), "Saver");
        compare(pwrLogic.eppShortLabel("power"), "Max");
        compare(pwrLogic.eppShortLabel("default"), "Def");

        compare(pwrLogic.eppStopIndex(epps, "performance"), 1);
        compare(pwrLogic.eppStopIndex(epps, "power"), 4);
        compare(pwrLogic.eppStopIndex(epps, "unknown"), 0);

        compare(pwrLogic.nearestEppIndex(epps, -0.2), 0);
        compare(pwrLogic.nearestEppIndex(epps, 0.25), 1);
        compare(pwrLogic.nearestEppIndex(epps, 0.5), 2);
        compare(pwrLogic.nearestEppIndex(epps, 1.4), 4);

        var lidOpts = pwrLogic.lidActionOptions();
        compare(lidOpts.length, 3);
        compare(lidOpts[0].value, "suspend");
        compare(lidOpts[0].label, "Sleep");
        compare(lidOpts[1].value, "lock");
        compare(lidOpts[1].label, "Lock");
        compare(lidOpts[2].value, "ignore");
        compare(lidOpts[2].label, "Do Nothing");
    }

    function test_global_search_index_matches_pages_keywords_and_options() {
        let empty = GlobalSearchIndex.searchAll("   ", []);
        compare(empty.pages.length, 0);
        compare(empty.options.length, 0);

        let wifi = GlobalSearchIndex.searchAll("hotspot qr", []);
        verify(wifi.pages.length >= 1);
        compare(wifi.pages[0].pageId, "network");

        let userHits = GlobalSearchIndex.searchAll("sudo password", []);
        verify(userHits.pages.length >= 1);
        compare(userHits.pages[0].pageId, "user");

        let sampleOpts = [
            { id: "general.gaps_in", label: "Inner Gaps", description: "Spacing between tiled windows", group: "Gaps", section: "desktop" },
            { id: "decoration.rounding", label: "Corner Rounding", description: "Window corner radius", group: "Corners", section: "appearance" }
        ];
        let borderRes = GlobalSearchIndex.searchAll("rounding", sampleOpts);
        compare(borderRes.options.length, 1);
        compare(borderRes.options[0].id, "decoration.rounding");
    }
}
