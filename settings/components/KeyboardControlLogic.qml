import QtQuick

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

    function _titleCase(name) {
        if (!name || name.length === 0) {
            return "";
        }
        var parts = String(name).split(/[-_\s]+/);
        var out = [];
        for (var i = 0; i < parts.length; i++) {
            var p = parts[i];
            if (p.length === 0) {
                continue;
            }
            out.push(p.charAt(0).toUpperCase() + p.slice(1));
        }
        return out.join(" ");
    }

    function extractExecKey(bind) {
        if (!bind || !bind.dispatcher) {
            return "";
        }
        var disp = String(bind.dispatcher.path || "").toLowerCase();
        if (disp !== "exec_cmd" && disp !== "exec" && disp !== "execr") {
            return "";
        }
        var raw = String(bind.dispatcher.arg_summary || "").trim();
        if (!raw) {
            return "";
        }
        var low = raw.toLowerCase();
        if (low.indexOf("spectacle") !== -1) {
            return "spectacle";
        }
        if (low.indexOf("quickshell") !== -1) {
            return "quickshell";
        }
        if (low.indexOf("playerctl") !== -1) {
            return "playerctl";
        }
        if (low.indexOf("brightnessctl") !== -1) {
            return "brightnessctl";
        }
        // Handle simple chained commands like `pkill -x foo || foo -b 5` by inspecting last branch
        var segments = raw.split(/\s*(?:\|\||&&|;)\s*/);
        var target = segments[segments.length - 1].trim();
        var tokens = target.split(/\s+/);
        for (var i = 0; i < tokens.length; i++) {
            var tok = tokens[i].replace(/^['"]|['"]$/g, "");
            if (!tok || tok.indexOf("=") !== -1 || tok.charAt(0) === "-") {
                continue;
            }
            // Strip directory prefix
            var slash = tok.lastIndexOf("/");
            if (slash !== -1) {
                tok = tok.slice(slash + 1);
            }
            tok = tok.toLowerCase();
            if (tok === "env" || tok === "uwsm" || tok === "app" || tok === "sh" || tok === "bash" || tok === "systemctl") {
                continue;
            }
            return tok;
        }
        return "";
    }

    function groupShortcuts(binds) {
        var list = binds || [];
        var knownSpecs = {
            "spectacle": { id: "tool:spectacle", title: "Spectacle & Screenshots", order: 10 },
            "quickshell": { id: "tool:quickshell", title: "Quickshell & OSD", order: 15 },
            "playerctl": { id: "tool:playerctl", title: "Media Playback", order: 20 },
            "brightnessctl": { id: "tool:brightnessctl", title: "Brightness Controls", order: 25 }
        };

        var execCounts = {};
        for (var i = 0; i < list.length; i++) {
            var ek = extractExecKey(list[i]);
            if (ek && !knownSpecs[ek]) {
                execCounts[ek] = (execCounts[ek] || 0) + 1;
            }
        }

        var buckets = {};
        function ensureBucket(id, title, order) {
            if (!buckets[id]) {
                buckets[id] = { id: id, title: title, order: order, binds: [] };
            }
            return buckets[id];
        }

        for (var j = 0; j < list.length; j++) {
            var b = list[j];
            var execKey = extractExecKey(b);
            var cat = String(b && b.category ? b.category : "");

            if (execKey && knownSpecs[execKey]) {
                var spec = knownSpecs[execKey];
                ensureBucket(spec.id, spec.title, spec.order).binds.push(b);
            } else if (execKey && (execCounts[execKey] || 0) >= 3) {
                var nice = _titleCase(execKey);
                ensureBucket("app:" + execKey, nice, 30).binds.push(b);
            } else if (cat === "Apps") {
                ensureBucket("app_launchers", "App Launchers", 40).binds.push(b);
            } else if (cat === "Media & Hardware") {
                ensureBucket("media_hardware", "Media & Hardware", 50).binds.push(b);
            } else if (cat === "Windows") {
                ensureBucket("windows", "Window Management", 60).binds.push(b);
            } else if (cat === "Workspaces") {
                ensureBucket("workspaces", "Workspaces", 70).binds.push(b);
            } else if (cat === "System") {
                ensureBucket("system", "System & Session", 80).binds.push(b);
            } else if (cat === "Mouse") {
                ensureBucket("mouse", "Mouse Actions", 90).binds.push(b);
            } else {
                var otherTitle = cat.length > 0 ? cat : "Other Shortcuts";
                ensureBucket("cat:" + otherTitle, otherTitle, 100).binds.push(b);
            }
        }

        var groups = [];
        for (var key in buckets) {
            if (buckets.hasOwnProperty(key)) {
                groups.push(buckets[key]);
            }
        }
        groups.sort(function(a, b) {
            if (a.order !== b.order) {
                return a.order - b.order;
            }
            return a.title.localeCompare(b.title);
        });
        return groups;
    }

    function _normalizeModSet(modifiers) {
        var mods = modifiers || [];
        var has = {};
        for (var i = 0; i < mods.length; i++) {
            var m = String(mods[i] || "").toUpperCase();
            if (m) has[m] = true;
        }
        return has;
    }

    function _isLeftHandKey(keyStr) {
        var k = String(keyStr || "").toLowerCase();
        var leftKeys = {
            "grave": true, "asciitilde": true,
            "1": true, "2": true, "3": true, "4": true, "5": true,
            "q": true, "w": true, "e": true, "r": true, "t": true,
            "a": true, "s": true, "d": true, "f": true, "g": true,
            "z": true, "x": true, "c": true, "v": true, "b": true,
            "escape": true, "tab": true, "caps_lock": true, "space": true,
            "f1": true, "f2": true, "f3": true, "f4": true, "f5": true
        };
        return !!leftKeys[k];
    }

    function _isHardwareOrMouseBind(bind) {
        if (!bind) return false;
        if (String(bind.key_kind || "").toLowerCase() === "mouse") return true;
        var k = String(bind.key || "").toLowerCase();
        return k.indexOf("xf86") === 0 || k.indexOf("mouse:") === 0 || k.indexOf("mouse_") === 0;
    }

    function classifyPlacement(bind) {
        if (_isHardwareOrMouseBind(bind)) {
            return { id: "place:media_mouse", title: "Mouse & Hardware Keys", order: 90 };
        }
        var mods = _normalizeModSet(bind ? bind.modifiers : []);
        var hasSuper = !!mods["SUPER"];
        var hasShift = !!mods["SHIFT"];
        var hasCtrl = !!mods["CTRL"] || !!mods["CONTROL"];
        var hasAlt = !!mods["ALT"];
        var isLeft = _isLeftHandKey(bind ? bind.key : "");

        if (hasSuper) {
            if (isLeft) {
                if (!hasShift && !hasCtrl && !hasAlt) {
                    return { id: "place:lh_super", title: "Left Hand — SUPER", order: 10 };
                }
                if (hasShift && !hasCtrl && !hasAlt) {
                    return { id: "place:lh_super_shift", title: "Left Hand — SUPER + SHIFT", order: 20 };
                }
                return { id: "place:lh_super_other", title: "Left Hand — SUPER + CTRL / ALT", order: 30 };
            } else {
                if (!hasShift && !hasCtrl && !hasAlt) {
                    return { id: "place:rh_super", title: "Right Hand / Nav — SUPER", order: 40 };
                }
                if (hasShift && !hasCtrl && !hasAlt) {
                    return { id: "place:rh_super_shift", title: "Right Hand / Nav — SUPER + SHIFT", order: 50 };
                }
                return { id: "place:rh_super_other", title: "Right Hand / Nav — SUPER + CTRL / ALT", order: 60 };
            }
        }
        if (hasAlt) {
            return { id: "place:alt", title: "ALT Combinations", order: 70 };
        }
        return { id: "place:other_mods", title: "Other / Unmodified Keys", order: 80 };
    }

    function groupShortcutsByPlacement(binds) {
        var list = binds || [];
        var buckets = {};
        for (var i = 0; i < list.length; i++) {
            var b = list[i];
            var spec = classifyPlacement(b);
            if (!buckets[spec.id]) {
                buckets[spec.id] = { id: spec.id, title: spec.title, order: spec.order, binds: [] };
            }
            buckets[spec.id].binds.push(b);
        }
        var groups = [];
        for (var key in buckets) {
            if (buckets.hasOwnProperty(key)) {
                groups.push(buckets[key]);
            }
        }
        groups.sort(function(a, b) {
            if (a.order !== b.order) {
                return a.order - b.order;
            }
            return a.title.localeCompare(b.title);
        });
        return groups;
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
