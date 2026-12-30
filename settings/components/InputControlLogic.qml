import QtQuick

QtObject {
    id: root

    function _normList(arr, len) {
        var out = [];
        var src = arr || [];
        for (var i = 0; i < src.length; i++) {
            out.push(String(src[i] || "").trim());
        }
        while (len !== undefined && out.length < len) {
            out.push("");
        }
        return out;
    }

    function addLayout(layouts, variants, newLayout, newVariant) {
        var code = String(newLayout || "").trim();
        var lList = _normList(layouts);
        var vList = _normList(variants, lList.length);
        if (code.length === 0) {
            return { layouts: lList, variants: vList };
        }
        lList.push(code);
        vList.push(String(newVariant || "").trim());
        return { layouts: lList, variants: vList };
    }

    function moveLayout(layouts, variants, index, delta) {
        var lList = _normList(layouts);
        var vList = _normList(variants, lList.length);
        var target = index + delta;
        if (index < 0 || index >= lList.length || target < 0 || target >= lList.length) {
            return { layouts: lList, variants: vList };
        }
        var tmpL = lList[index];
        lList[index] = lList[target];
        lList[target] = tmpL;
        var tmpV = vList[index];
        vList[index] = vList[target];
        vList[target] = tmpV;
        return { layouts: lList, variants: vList };
    }

    function removeLayout(layouts, variants, index) {
        var lList = _normList(layouts);
        var vList = _normList(variants, lList.length);
        if (lList.length <= 1 || index < 0 || index >= lList.length) {
            return { layouts: lList, variants: vList };
        }
        lList.splice(index, 1);
        vList.splice(index, 1);
        return { layouts: lList, variants: vList };
    }

    function hasRiskyChanges(draftOptions, draftDevices, catalogOptions) {
        var devs = draftDevices || ({});
        if (Object.keys(devs).length > 0) {
            return true;
        }
        var opts = draftOptions || ({});
        var keys = Object.keys(opts);
        if (keys.length === 0) {
            return false;
        }
        var riskyMap = ({});
        var cat = catalogOptions || [];
        for (var i = 0; i < cat.length; i++) {
            var item = cat[i];
            if (item && item.id) {
                riskyMap[item.id] = !!item.risky;
            }
        }
        for (var j = 0; j < keys.length; j++) {
            if (riskyMap[keys[j]]) {
                return true;
            }
        }
        return false;
    }

    function modalActive(displayCountdown, inputCountdown) {
        return !!displayCountdown || !!inputCountdown;
    }

    function filterDevices(devices, showVirtual) {
        var list = devices || [];
        if (showVirtual) {
            return list.slice();
        }
        var out = [];
        for (var i = 0; i < list.length; i++) {
            var d = list[i];
            if (d && !d.virtual) {
                out.push(d);
            }
        }
        return out;
    }

    function _isPointerCategory(cat) {
        return cat === "mouse" || cat === "touchpad";
    }

    function canDisableDevice(devices, draftDevices, targetName) {
        var list = devices || [];
        var drafts = draftDevices || ({});
        var target = null;
        for (var i = 0; i < list.length; i++) {
            if (list[i] && list[i].name === targetName) {
                target = list[i];
                break;
            }
        }
        if (!target || target.virtual) {
            return true;
        }
        var wantKbd = target.category === "keyboard";
        var wantPtr = _isPointerCategory(target.category);
        if (!wantKbd && !wantPtr) {
            return true;
        }
        var enabledAfter = 0;
        for (var j = 0; j < list.length; j++) {
            var d = list[j];
            if (!d || d.virtual) continue;
            if (wantKbd && d.category !== "keyboard") continue;
            if (wantPtr && !_isPointerCategory(d.category)) continue;
            var ov = drafts[d.name];
            var en = (ov && ov.enabled !== undefined) ? !!ov.enabled : (d.enabled !== false);
            if (d.name === targetName) {
                en = false;
            }
            if (en) {
                enabledAfter++;
            }
        }
        return enabledAfter >= 1;
    }

    function keyboardGroupName() {
        return "Keyboard";
    }

    function mouseGroupName() {
        return "Mouse";
    }

    function touchpadGroupName() {
        return "Touchpad";
    }

    function groupOptions(options, groupName, excludeIds) {
        var all = options || [];
        var excl = excludeIds || [];
        var target = String(groupName || "");
        var out = [];
        for (var i = 0; i < all.length; i++) {
            var o = all[i];
            if (!o || !o.capable) continue;
            if (String(o.group || "") !== target) continue;
            if (excl.indexOf(o.id) !== -1) continue;
            out.push(o);
        }
        return out;
    }

    function commonXkbGroups(groups) {
        var list = groups || [];
        var wanted = ({ "grp": true, "caps": true, "compose": true, "lv3": true, "ctrl": true });
        var out = [];
        for (var i = 0; i < list.length; i++) {
            var g = list[i];
            if (g && wanted[String(g.group || "")]) {
                out.push(g);
            }
        }
        return out;
    }

    function quickRemapGroupDefs() {
        return [
            {
                group: "caps",
                title: "Caps Lock",
                description: "Remap the Caps Lock key.",
                defaultLabel: "Default",
                presets: [
                    { label: "Backspace", value: "caps:backspace" },
                    { label: "Escape", value: "caps:escape" },
                    { label: "Swap with Escape", value: "caps:swapescape" },
                    { label: "Ctrl", value: "caps:ctrl_modifier" },
                    { label: "Disabled", value: "caps:none" }
                ]
            },
            {
                group: "ctrl",
                title: "Ctrl Position",
                description: "Swap or move the Control key.",
                defaultLabel: "Default",
                presets: [
                    { label: "Swap Ctrl & Caps Lock", value: "ctrl:swapcaps" },
                    { label: "Caps Lock as Ctrl", value: "ctrl:nocaps" },
                    { label: "Swap Left Alt & Ctrl", value: "ctrl:swap_lalt_lctl" },
                    { label: "Swap Left Super & Ctrl", value: "ctrl:swap_lwin_lctl" }
                ]
            },
            {
                group: "grp",
                title: "Switch Layout",
                description: "Shortcut to switch keyboard layouts.",
                defaultLabel: "None",
                presets: [
                    { label: "Alt + Shift", value: "grp:alt_shift_toggle" },
                    { label: "Ctrl + Shift", value: "grp:ctrl_shift_toggle" },
                    { label: "Super + Space", value: "grp:win_space_toggle" },
                    { label: "Alt + Space", value: "grp:alt_space_toggle" },
                    { label: "Caps Lock", value: "grp:caps_toggle" }
                ]
            },
            {
                group: "compose",
                title: "Compose Key",
                description: "Key for accented and special characters.",
                defaultLabel: "None",
                presets: [
                    { label: "Right Alt", value: "compose:ralt" },
                    { label: "Menu", value: "compose:menu" },
                    { label: "Right Ctrl", value: "compose:rctrl" },
                    { label: "Right Super", value: "compose:rwin" },
                    { label: "Caps Lock", value: "compose:caps" }
                ]
            }
        ];
    }

    function findXkbGroup(groups, groupId) {
        var list = groups || [];
        var target = String(groupId || "");
        for (var i = 0; i < list.length; i++) {
            var g = list[i];
            if (g && String(g.group || "") === target) {
                return g;
            }
        }
        return null;
    }

    function xkbDropdownModel(groupObj, defaultLabel, presets, currentActive) {
        var out = [{ label: String(defaultLabel || "Default"), value: "" }];
        if (!groupObj) return out;
        var codeSet = _groupOptionCodeSet(groupObj);
        var added = ({});
        var presetList = presets || [];
        if (presetList.length > 0) {
            for (var p = 0; p < presetList.length; p++) {
                var item = presetList[p];
                if (item && item.value && codeSet[String(item.value)]) {
                    out.push({ label: String(item.label || item.value), value: String(item.value) });
                    added[String(item.value)] = true;
                }
            }
            var cur = String(currentActive || "").trim();
            if (cur.length > 0 && codeSet[cur] && !added[cur]) {
                out.push({ label: xkbOptionLabel([groupObj], cur), value: cur });
            }
            return out;
        }
        var opts = groupObj.options || [];
        for (var i = 0; i < opts.length; i++) {
            var o = opts[i];
            if (!o || !o.code) continue;
            var code = String(o.code);
            var desc = String(o.description || code);
            out.push({ label: desc, value: code });
        }
        return out;
    }

    function _groupOptionCodeSet(groupObj) {
        var set = ({});
        if (!groupObj) return set;
        var opts = groupObj.options || [];
        for (var i = 0; i < opts.length; i++) {
            if (opts[i] && opts[i].code) {
                set[String(opts[i].code)] = true;
            }
        }
        return set;
    }

    function activeOptionForGroup(activeOptions, groupObj) {
        var cur = activeOptions || [];
        var codeSet = _groupOptionCodeSet(groupObj);
        for (var i = 0; i < cur.length; i++) {
            var c = String(cur[i] || "").trim();
            if (c.length > 0 && codeSet[c]) {
                return c;
            }
        }
        return "";
    }

    function setGroupOption(activeOptions, groupObj, newCode) {
        var cur = activeOptions || [];
        var codeSet = _groupOptionCodeSet(groupObj);
        var next = [];
        for (var i = 0; i < cur.length; i++) {
            var c = String(cur[i] || "").trim();
            if (c.length > 0 && !codeSet[c]) {
                next.push(c);
            }
        }
        var target = String(newCode || "").trim();
        if (target.length > 0) {
            next.push(target);
        }
        return next;
    }

    function xkbOptionLabel(groups, code) {
        var target = String(code || "").trim();
        if (target.length === 0) return "";
        var list = groups || [];
        for (var i = 0; i < list.length; i++) {
            var opts = (list[i] && list[i].options) ? list[i].options : [];
            for (var j = 0; j < opts.length; j++) {
                if (opts[j] && String(opts[j].code || "") === target) {
                    return String(opts[j].description || target);
                }
            }
        }
        return target;
    }

    function otherXkbGroups(groups) {
        var list = groups || [];
        var quick = quickRemapGroupDefs();
        var quickSet = ({});
        for (var i = 0; i < quick.length; i++) {
            quickSet[quick[i].group] = true;
        }
        var out = [];
        for (var j = 0; j < list.length; j++) {
            var g = list[j];
            if (g && !quickSet[String(g.group || "")]) {
                out.push(g);
            }
        }
        return out;
    }

    function otherActiveXkbOptions(activeOptions, groups) {
        var cur = activeOptions || [];
        var quick = quickRemapGroupDefs();
        var quickActive = ({});
        for (var i = 0; i < quick.length; i++) {
            var g = findXkbGroup(groups, quick[i].group);
            var activeInGroup = activeOptionForGroup(cur, g);
            if (activeInGroup.length > 0) {
                quickActive[activeInGroup] = true;
            }
        }
        var out = [];
        for (var j = 0; j < cur.length; j++) {
            var c = String(cur[j] || "").trim();
            if (c.length > 0 && !quickActive[c]) {
                out.push({ code: c, label: xkbOptionLabel(groups, c) });
            }
        }
        return out;
    }

    function filterXkbOptionGroups(groups, query) {
        var list = groups || [];
        var q = String(query || "").trim().toLowerCase();
        if (q.length === 0) {
            return list;
        }
        var out = [];
        for (var i = 0; i < list.length; i++) {
            var g = list[i];
            if (!g) continue;
            var gText = (String(g.group || "") + " " + String(g.description || "")).toLowerCase();
            var gMatches = gText.indexOf(q) !== -1;
            var opts = g.options || [];
            var matchedOpts = [];
            for (var j = 0; j < opts.length; j++) {
                var o = opts[j];
                if (!o) continue;
                var oText = (String(o.code || "") + " " + String(o.description || "")).toLowerCase();
                if (gMatches || oText.indexOf(q) !== -1) {
                    matchedOpts.push(o);
                }
            }
            if (matchedOpts.length > 0) {
                out.push({
                    group: g.group,
                    description: g.description,
                    options: matchedOpts
                });
            }
        }
        return out;
    }
}
