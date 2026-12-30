import QtQuick
import "../shared_components/ShortcutGrouping.js" as ShortcutGrouping

QtObject {
    id: root

    function statusText(available, hksRunning, hksWindowOpen) {
        if (!available) {
            return "Keybind Studio launcher script not found";
        }
        if (hksWindowOpen === true) {
            return "Keybind Studio is open";
        }
        if (hksRunning) {
            return "Background daemon running (window closed)";
        }
        return "Not currently running (launches on demand)";
    }

    function windowStateBadge(hksRunning, hksWindowOpen) {
        if (hksWindowOpen === true) {
            return "Open";
        }
        if (hksRunning) {
            return "Standby";
        }
        return "Closed";
    }

    function buttonLabel(busy, hksWindowOpen) {
        if (busy) {
            return "Opening...";
        }
        if (hksWindowOpen === true) {
            return "Focus Keybind Studio";
        }
        return "Open Keybind Studio";
    }

    function extractExecKey(bind) {
        return ShortcutGrouping.extractExecKey(bind);
    }

    function groupShortcuts(binds) {
        return ShortcutGrouping.groupShortcuts(binds);
    }

    function classifyPlacement(bind) {
        return ShortcutGrouping.classifyPlacement(bind);
    }

    function groupShortcutsByPlacement(binds) {
        return ShortcutGrouping.groupShortcutsByPlacement(binds);
    }

    function _comboSignature(modifiers, keyStr) {
        var normMods = [];
        var mods = modifiers || [];
        for (var i = 0; i < mods.length; i++) {
            var m = String(mods[i] || "").toUpperCase();
            if (m === "CONTROL") m = "CTRL";
            if (m) normMods.push(m);
        }
        normMods.sort();
        return normMods.join("+") + "::" + String(keyStr || "").toLowerCase();
    }

    function suggestUnmappedCombos(allBinds, submapFilter) {
        var list = allBinds || [];
        var targetSubmap = (submapFilter && submapFilter !== "All") ? submapFilter : "";
        var used = {};
        for (var i = 0; i < list.length; i++) {
            var b = list[i];
            if (!b) continue;
            var bSub = String(b.submap || "");
            if (bSub !== targetSubmap) continue;
            used[_comboSignature(b.modifiers, b.key)] = true;
        }

        var leftHandKeys = [
            "R", "T", "G", "Tab",
            "Q", "W", "E", "A", "S", "D", "F",
            "Z", "X", "C", "V", "B",
            "grave", "Space", "Escape",
            "F1", "F2", "F3", "F4", "F5",
            "1", "2", "3", "4", "5"
        ];

        var tiers = [
            { id: "lh_super", title: "Left Hand — SUPER", mods: ["SUPER"], keys: leftHandKeys },
            { id: "lh_super_shift", title: "Left Hand — SUPER + SHIFT", mods: ["SUPER", "SHIFT"], keys: leftHandKeys },
            { id: "lh_super_ctrl", title: "Left Hand — SUPER + CTRL", mods: ["SUPER", "CTRL"], keys: ["Q", "W", "E", "R", "T", "A", "S", "D", "F", "G", "Z", "X", "C", "V", "B"] }
        ];

        var results = [];
        for (var t = 0; t < tiers.length; t++) {
            var tier = tiers[t];
            var items = [];
            for (var k = 0; k < tier.keys.length; k++) {
                var keyName = tier.keys[k];
                if (!used[_comboSignature(tier.mods, keyName)]) {
                    items.push({
                        mods: tier.mods,
                        key: keyName,
                        label: tier.mods.join(" + ") + " + " + (keyName === "grave" ? "~" : keyName)
                    });
                }
            }
            results.push({
                id: tier.id,
                title: tier.title,
                items: items
            });
        }
        return results;
    }
}
