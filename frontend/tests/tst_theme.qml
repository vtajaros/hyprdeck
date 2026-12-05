import QtQuick
import QtTest
import "../theme/ThemeLogic.js" as ThemeLogic

TestCase {
    id: tc
    name: "ThemeLogicTests"

    readonly property string validRawA: JSON.stringify({
        bg: "#111413",
        surface: "#1e201f",
        elevated: "#282a2a",
        fg: "#e2e3e1",
        muted: "#c0c8c5",
        accent: "#9fd0c5",
        secondary: "#b7cbc5",
        warning: "#d79921",
        critical: "#ffb4ab"
    })

    readonly property string validRawB: JSON.stringify({
        bg: "#201010",
        surface: "#2a1818",
        elevated: "#342020",
        fg: "#f0e0e0",
        muted: "#b09090",
        accent: "#ff8888",
        secondary: "#cc9999",
        warning: "#e0a020",
        critical: "#ff4444"
    })

    function test_valid_file_applies_all_keys() {
        var res = ThemeLogic.evaluateThemeText(validRawA, "");
        verify(res.changed);
        verify(res.valid);
        verify(res.palette !== null);
        compare(res.reason, "ok");
        compare(res.palette.bg, "#111413");
        compare(res.palette.accent, "#9fd0c5");
        compare(res.palette.critical, "#ffb4ab");
    }

    function test_missing_key_is_rejected() {
        var partial = JSON.stringify({
            bg: "#111413",
            surface: "#1e201f",
            elevated: "#282a2a",
            fg: "#e2e3e1",
            muted: "#c0c8c5",
            secondary: "#b7cbc5",
            warning: "#d79921",
            critical: "#ffb4ab"
        });
        var res = ThemeLogic.evaluateThemeText(partial, validRawA);
        verify(res.changed);
        verify(!res.valid);
        compare(res.palette, null);
        compare(res.reason, "missing_key:accent");
    }

    function test_invalid_json_is_rejected() {
        var res = ThemeLogic.evaluateThemeText("{\"bg\": \"#111413\",", validRawA);
        verify(res.changed);
        verify(!res.valid);
        compare(res.palette, null);
        compare(res.reason, "invalid_json");

        var resArr = ThemeLogic.evaluateThemeText("[1, 2, 3]", validRawA);
        verify(resArr.changed);
        verify(!resArr.valid);
        compare(resArr.palette, null);
        compare(resArr.reason, "invalid_json");
    }

    function test_empty_file_is_rejected_without_churn() {
        var resEmpty = ThemeLogic.evaluateThemeText("", validRawA);
        verify(!resEmpty.changed);
        verify(!resEmpty.valid);
        compare(resEmpty.palette, null);
        compare(resEmpty.reason, "empty");

        var resWs = ThemeLogic.evaluateThemeText("   \n\t ", validRawA);
        verify(!resWs.changed);
        verify(!resWs.valid);
        compare(resWs.palette, null);
        compare(resWs.reason, "empty");
    }

    function test_identical_content_is_noop() {
        var res = ThemeLogic.evaluateThemeText(validRawA, validRawA);
        verify(!res.changed);
        verify(res.valid);
        compare(res.palette, null);
        compare(res.reason, "unchanged");
    }

    function test_changed_content_triggers_update() {
        var res = ThemeLogic.evaluateThemeText(validRawB, validRawA);
        verify(res.changed);
        verify(res.valid);
        verify(res.palette !== null);
        compare(res.reason, "ok");
        compare(res.palette.bg, "#201010");
        compare(res.palette.accent, "#ff8888");
    }

    function test_clamp_base_font_size() {
        compare(ThemeLogic.clampBaseFontSize(13, 13), 13);
        compare(ThemeLogic.clampBaseFontSize(6, 13), 10);
        compare(ThemeLogic.clampBaseFontSize(30, 13), 18);
        compare(ThemeLogic.clampBaseFontSize(14.6, 13), 15);
        compare(ThemeLogic.clampBaseFontSize("not-a-number", 13), 13);
        compare(ThemeLogic.clampBaseFontSize(undefined, 14), 14);
    }

    function test_evaluate_ui_settings_text() {
        var emptyRes = ThemeLogic.evaluateUiSettingsText("  ", "", "JetBrainsMono Nerd Font", 13);
        verify(!emptyRes.changed);
        verify(!emptyRes.valid);
        compare(emptyRes.reason, "empty");

        var raw = JSON.stringify({ fontFamily: "Inter", baseFontSize: 15 });
        var okRes = ThemeLogic.evaluateUiSettingsText(raw, "", "JetBrainsMono Nerd Font", 13);
        verify(okRes.changed);
        verify(okRes.valid);
        compare(okRes.reason, "ok");
        compare(okRes.settings.fontFamily, "Inter");
        compare(okRes.settings.baseFontSize, 15);
        // Backward compatibility: per-role defaults derive from general font & size
        compare(okRes.settings.headingFontFamily, "Inter");
        compare(okRes.settings.headingFontSize, 20);
        compare(okRes.settings.smallFontFamily, "Inter");
        compare(okRes.settings.smallFontSize, 13);
        compare(okRes.settings.monoFontFamily, "JetBrainsMono Nerd Font");
        compare(okRes.settings.monoFontSize, 14);

        var rolesRaw = JSON.stringify({
            fontFamily: "Inter",
            baseFontSize: 14,
            headingFontFamily: "Adwaita Sans",
            headingFontSize: 99,
            smallFontFamily: "DejaVu Sans",
            smallFontSize: 3,
            monoFontFamily: "Hack",
            monoFontSize: 12
        });
        var rolesRes = ThemeLogic.evaluateUiSettingsText(rolesRaw, "", "JetBrainsMono Nerd Font", 13);
        verify(rolesRes.valid);
        compare(rolesRes.settings.headingFontFamily, "Adwaita Sans");
        compare(rolesRes.settings.headingFontSize, 26);
        compare(rolesRes.settings.smallFontFamily, "DejaVu Sans");
        compare(rolesRes.settings.smallFontSize, 9);
        compare(rolesRes.settings.monoFontFamily, "Hack");
        compare(rolesRes.settings.monoFontSize, 12);

        var sameRes = ThemeLogic.evaluateUiSettingsText(raw, raw, "JetBrainsMono Nerd Font", 13);
        verify(!sameRes.changed);
        verify(sameRes.valid);
        compare(sameRes.reason, "unchanged");

        var badJson = ThemeLogic.evaluateUiSettingsText("{bad", raw, "JetBrainsMono Nerd Font", 13);
        verify(badJson.changed);
        verify(!badJson.valid);
        compare(badJson.reason, "invalid_json");

        var clamped = ThemeLogic.evaluateUiSettingsText(
            JSON.stringify({ fontFamily: "", baseFontSize: 99 }),
            "",
            "JetBrainsMono Nerd Font",
            13
        );
        verify(clamped.valid);
        compare(clamped.settings.fontFamily, "JetBrainsMono Nerd Font");
        compare(clamped.settings.baseFontSize, 18);
    }

    function test_parse_and_filter_font_list() {
        var parsed = ThemeLogic.parseFontList(
            "Inter\n  DejaVu Sans  \nInter\n\nAdwaita Sans\n",
            ["JetBrainsMono Nerd Font", "Inter"]
        );
        compare(parsed.length, 4);
        compare(parsed[0], "Adwaita Sans");
        compare(parsed[1], "DejaVu Sans");
        compare(parsed[2], "Inter");
        compare(parsed[3], "JetBrainsMono Nerd Font");

        var allFonts = ThemeLogic.filterFontList(parsed, "   ");
        compare(allFonts.length, 4);

        var filtered = ThemeLogic.filterFontList(parsed, "nerd");
        compare(filtered.length, 1);
        compare(filtered[0], "JetBrainsMono Nerd Font");
    }
}
