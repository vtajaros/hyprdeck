.pragma library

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
    var segments = raw.split(/\s*(?:\|\||&&|;)\s*/);
    var target = segments[segments.length - 1].trim();
    var tokens = target.split(/\s+/);
    for (var i = 0; i < tokens.length; i++) {
        var tok = tokens[i].replace(/^['"]|['"]$/g, "");
        if (!tok || tok.indexOf("=") !== -1 || tok.charAt(0) === "-") {
            continue;
        }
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

// =============================================================================
// Cheatsheet-specific classification, keycap formatting, humanization & layout
// =============================================================================

var CHEATSHEET_CATEGORIES = {
    "apps":        { id: "apps",        title: "Apps & Launchers",        icon: "󰀻", order: 10 },
    "windows":     { id: "windows",     title: "Window Management",       icon: "", order: 20 },
    "workspaces":  { id: "workspaces",  title: "Workspaces",              icon: "󰖲", order: 30 },
    "panels":      { id: "panels",      title: "Quick Panels & Shell",    icon: "󱂬", order: 40 },
    "screenshots": { id: "screenshots", title: "Screenshots & Recording", icon: "󰄀", order: 50 },
    "media":       { id: "media",       title: "Media & Brightness",      icon: "󰕾", order: 60 },
    "system":      { id: "system",      title: "System & Session",        icon: "", order: 70 },
    "mouse":       { id: "mouse",       title: "Mouse Actions",           icon: "󰍽", order: 80 }
};

function formatModifierLabel(mod) {
    var u = String(mod || "").trim().toUpperCase();
    if (u === "SUPER" || u === "META" || u === "MOD4") return "Super";
    if (u === "SHIFT") return "Shift";
    if (u === "CTRL" || u === "CONTROL") return "Ctrl";
    if (u === "ALT" || u === "MOD1") return "Alt";
    return _titleCase(u.toLowerCase());
}

function formatKeyLabel(key) {
    if (!key) return "";
    var k = String(key).trim();
    var low = k.toLowerCase();
    var map = {
        "return": "Enter",
        "escape": "Esc",
        "space": "Space",
        "backspace": "Bksp",
        "delete": "Del",
        "insert": "Ins",
        "tab": "Tab",
        "grave": "`",
        "minus": "-",
        "equal": "=",
        "bracketleft": "[",
        "bracketright": "]",
        "backslash": "\\",
        "semicolon": ";",
        "apostrophe": "'",
        "comma": ",",
        "period": ".",
        "slash": "/",
        "left": "←",
        "right": "→",
        "up": "↑",
        "down": "↓",
        "prior": "PgUp",
        "next": "PgDn",
        "home": "Home",
        "end": "End",
        "print": "PrtSc",
        "mouse:272": "LMB",
        "mouse:273": "RMB",
        "mouse:274": "MMB",
        "mouse_down": "Scroll ↓",
        "mouse_up": "Scroll ↑",
        "xf86monbrightnessup": "Bright +",
        "xf86monbrightnessdown": "Bright −",
        "xf86kbdlightonoff": "Kbd Light",
        "xf86kbdbrightnessup": "Kbd +",
        "xf86kbdbrightnessdown": "Kbd −",
        "xf86audioraisevolume": "Vol +",
        "xf86audiolowervolume": "Vol −",
        "xf86audiomute": "Mute",
        "xf86audiomicmute": "Mic Mute",
        "xf86audioplay": "Play",
        "xf86audiopause": "Pause",
        "xf86audionext": "Next",
        "xf86audioprev": "Prev",
        "xf86audiostop": "Stop",
        "xf86touchpadtoggle": "Touchpad",
        "xf86touchpadon": "Touchpad On",
        "xf86touchpadoff": "Touchpad Off",
        "xf86rfkill": "Airplane",
        "xf86wlan": "Wi-Fi",
        "xf86display": "Display",
        "xf86screensaver": "Lock",
        "xf86poweroff": "Power",
        "xf86sleep": "Sleep",
        "xf86calculator": "Calc"
    };
    if (map[low]) return map[low];
    if (k.length === 1) return k.toUpperCase();
    return k;
}

function formatCheatsheetKeys(bind) {
    if (!bind) return [];
    var out = [];
    var mods = bind.modifiers || [];
    for (var i = 0; i < mods.length; i++) {
        var ml = formatModifierLabel(mods[i]);
        if (ml) out.push({ label: ml, isModifier: true });
    }
    var kl = formatKeyLabel(bind.key);
    if (kl) out.push({ label: kl, isModifier: false });
    return out;
}

function humanizeDescription(bind) {
    if (!bind) return "Shortcut";
    var rawDesc = "";
    if (bind.description_effective && bind.description_effective.text) {
        rawDesc = String(bind.description_effective.text).trim();
    } else if (bind.description) {
        rawDesc = String(bind.description).trim();
    }
    var disp = bind.dispatcher ? String(bind.dispatcher.path || "").toLowerCase() : "";
    var arg = bind.dispatcher ? String(bind.dispatcher.arg_summary || "").trim() : "";
    var lowArg = arg.toLowerCase();

    // Respect explicit user sidecar overrides first
    if (bind.description_effective && bind.description_effective.source === "sidecar" && rawDesc.length > 0) {
        return rawDesc;
    }

    // Specific high-clarity cleanups for known exec commands
    if (disp === "exec_cmd" || disp === "exec" || disp === "execr") {
        if (lowArg === "kitty -e nvim" || lowArg.indexOf("kitty -e nvim") !== -1) return "Open Neovim";
        if (lowArg.indexOf("quickshell-lock") !== -1) return "Lock screen";
        if (lowArg.indexOf("power-menu") !== -1) return "Open power menu";
        if (lowArg.indexOf("game-mode") !== -1) return "Toggle Game Mode";
        if (lowArg.indexOf("hyprdeck-cheatsheet") !== -1) return "Show keybind cheatsheet";
        if (lowArg.indexOf("hyprdeck-settings") !== -1) return "Open HyprDeck Settings";
        if (lowArg.indexOf("quickshell ipc call launcher toggle") !== -1) return "App launcher";
        if (lowArg.indexOf("quickshell ipc call tether toggle") !== -1) return "Toggle Tether";
        if (lowArg.indexOf("quickshell ipc call champo toggle") !== -1) return "Toggle Champo";
        if (lowArg.indexOf("quickshell ipc call champo ptttoggle") !== -1) return "Champo push-to-talk";
        if (lowArg.indexOf("quickshell ipc call champo ttsstop") !== -1) return "Stop Champo speech";
        if (lowArg.indexOf("spectacle") !== -1) {
            return rawDesc.replace(/\s*\(Spectacle\)\s*/g, "").replace(/\s+with Spectacle\b/g, "").replace(/\s+Spectacle\b/g, "");
        }
    }

    // Clean any leftover "Run /path/to/script-name ..." fallback
    if (rawDesc.indexOf("Run /") === 0) {
        var tail = rawDesc.slice(4).trim();
        var tokens = tail.split(/\s+/);
        var bin = tokens[0] || "";
        var slash = bin.lastIndexOf("/");
        if (slash !== -1) bin = bin.slice(slash + 1);
        bin = bin.replace(/\.(sh|py)$/, "");
        var nice = _titleCase(bin);
        if (tokens.length > 1) {
            return nice + " (" + tokens.slice(1).join(" ") + ")";
        }
        return nice || rawDesc;
    }

    if (rawDesc.length > 0) return rawDesc;
    return arg ? (disp + " " + arg) : (disp || "Shortcut");
}

function classifyCheatsheetCategory(bind) {
    if (!bind) return CHEATSHEET_CATEGORIES["system"];
    var disp = bind.dispatcher ? String(bind.dispatcher.path || "").toLowerCase() : "";
    var arg = bind.dispatcher ? String(bind.dispatcher.arg_summary || "").trim() : "";
    var lowArg = arg.toLowerCase();
    var cat = String(bind.category || "");
    var keyLow = String(bind.key || "").toLowerCase();
    var keyKind = String(bind.key_kind || "").toLowerCase();

    // 1. Mouse actions
    if (cat === "Mouse" || keyKind.indexOf("mouse") === 0 || keyLow.indexOf("mouse:") === 0 || keyLow.indexOf("mouse_") === 0) {
        return CHEATSHEET_CATEGORIES["mouse"];
    }

    // 2. Workspaces (numbered switch/move, workspace dispatchers)
    if (disp === "focus" && lowArg.indexOf("workspace=") !== -1) {
        return CHEATSHEET_CATEGORIES["workspaces"];
    }
    if (disp === "window.move" && lowArg.indexOf("workspace=") !== -1 && lowArg.indexOf("special:minimized") === -1) {
        return CHEATSHEET_CATEGORIES["workspaces"];
    }
    if (cat === "Workspaces") {
        return CHEATSHEET_CATEGORIES["workspaces"];
    }

    // 3. Window Management (including focus directions, layout togglesplit, minimized special workspace)
    if (disp.indexOf("window.") === 0
        || disp === "layout"
        || (disp === "focus" && lowArg.indexOf("direction=") !== -1)
        || (disp === "workspace.toggle_special" && lowArg.indexOf("minimized") !== -1)
        || cat === "Windows") {
        return CHEATSHEET_CATEGORIES["windows"];
    }

    // 4. Screenshots & Recording
    if (lowArg.indexOf("spectacle") !== -1 || lowArg.indexOf("screenshot-capture") !== -1) {
        return CHEATSHEET_CATEGORIES["screenshots"];
    }

    // 5. System & Session (lock, power menu, restart quickshell, hyprdeck tools)
    if (lowArg.indexOf("quickshell-lock") !== -1
        || lowArg.indexOf("power-menu") !== -1
        || lowArg.indexOf("restart quickshell") !== -1
        || lowArg.indexOf("hyprdeck-settings") !== -1
        || lowArg.indexOf("hyprdeck-cheatsheet") !== -1
        || keyLow === "xf86screensaver") {
        return CHEATSHEET_CATEGORIES["system"];
    }

    // 6. Media & Brightness (OSD hardware keys, playerctl, brightnessctl)
    if (lowArg.indexOf("quickshell ipc call osd") !== -1
        || lowArg.indexOf("playerctl") !== -1
        || lowArg.indexOf("brightnessctl") !== -1
        || keyLow.indexOf("xf86") === 0
        || cat === "Media & Hardware") {
        return CHEATSHEET_CATEGORIES["media"];
    }

    // 7. App launcher goes into Apps & Launchers; other Quickshell popups/drawers go into Quick Panels
    if (lowArg.indexOf("quickshell ipc call launcher") !== -1) {
        return CHEATSHEET_CATEGORIES["apps"];
    }
    if (lowArg.indexOf("quickshell ipc call") !== -1) {
        return CHEATSHEET_CATEGORIES["panels"];
    }

    // 8. Apps & Launchers
    if (cat === "Apps") {
        return CHEATSHEET_CATEGORIES["apps"];
    }

    return CHEATSHEET_CATEGORIES["system"];
}

function _isNumberedWorkspaceBind(bind) {
    if (!bind || !bind.dispatcher) return null;
    var disp = String(bind.dispatcher.path || "").toLowerCase();
    var arg = String(bind.dispatcher.arg_summary || "").toLowerCase();
    var key = String(bind.key || "");
    if (!/^[0-9]$/.test(key)) return null;
    if (disp === "focus" && arg.indexOf("workspace=") !== -1) {
        return "switch";
    }
    if (disp === "window.move" && arg.indexOf("workspace=") !== -1 && arg.indexOf("special:") === -1) {
        return "move";
    }
    return null;
}

function _collapseWorkspaceBinds(binds) {
    var switchBinds = [];
    var moveBinds = [];
    var others = [];

    for (var i = 0; i < binds.length; i++) {
        var b = binds[i];
        var kind = _isNumberedWorkspaceBind(b);
        if (kind === "switch") {
            switchBinds.push(b);
        } else if (kind === "move") {
            moveBinds.push(b);
        } else {
            others.push(b);
        }
    }

    var out = [];
    if (switchBinds.length >= 4) {
        var firstS = switchBinds[0];
        var sKeys = [];
        var sMods = firstS.modifiers || [];
        for (var sm = 0; sm < sMods.length; sm++) {
            sKeys.push({ label: formatModifierLabel(sMods[sm]), isModifier: true });
        }
        sKeys.push({ label: "1–0", isModifier: false });
        var sSearch = "switch workspace 1 2 3 4 5 6 7 8 9 10 0";
        out.push({
            id: "range:ws-switch",
            description: "Switch to workspace 1–10",
            keys: sKeys,
            submap: "",
            searchExtra: sSearch
        });
    } else {
        for (var si = 0; si < switchBinds.length; si++) {
            others.push(switchBinds[si]);
        }
    }

    if (moveBinds.length >= 4) {
        var firstM = moveBinds[0];
        var mKeys = [];
        var mMods = firstM.modifiers || [];
        for (var mm = 0; mm < mMods.length; mm++) {
            mKeys.push({ label: formatModifierLabel(mMods[mm]), isModifier: true });
        }
        mKeys.push({ label: "1–0", isModifier: false });
        var mSearch = "move window workspace 1 2 3 4 5 6 7 8 9 10 0";
        out.push({
            id: "range:ws-move",
            description: "Move window to workspace 1–10",
            keys: mKeys,
            submap: "",
            searchExtra: mSearch
        });
    } else {
        for (var mi = 0; mi < moveBinds.length; mi++) {
            others.push(moveBinds[mi]);
        }
    }

    for (var oi = 0; oi < others.length; oi++) {
        var ob = others[oi];
        out.push({
            id: String(ob.id || ("ws:" + oi)),
            description: humanizeDescription(ob),
            keys: formatCheatsheetKeys(ob),
            submap: String(ob.submap || "").trim(),
            searchExtra: String(ob.key || "") + " " + String((ob.dispatcher && ob.dispatcher.arg_summary) || "")
        });
    }

    return out;
}

function buildCheatsheetColumns(binds, searchText) {
    var list = binds || [];
    var query = String(searchText || "").trim().toLowerCase().replace(/\+/g, " ");
    var tokens = query ? query.split(/\s+/).filter(Boolean) : [];

    var buckets = {};
    for (var i = 0; i < list.length; i++) {
        var b = list[i];
        if (!b) continue;
        var spec = classifyCheatsheetCategory(b);
        if (!buckets[spec.id]) {
            buckets[spec.id] = {
                id: spec.id,
                title: spec.title,
                icon: spec.icon,
                order: spec.order,
                rawBinds: []
            };
        }
        buckets[spec.id].rawBinds.push(b);
    }

    var sortedBuckets = [];
    for (var k in buckets) {
        if (buckets.hasOwnProperty(k)) {
            sortedBuckets.push(buckets[k]);
        }
    }
    sortedBuckets.sort(function(a, b) { return a.order - b.order; });

    var filteredGroups = [];
    var totalVisible = 0;

    for (var g = 0; g < sortedBuckets.length; g++) {
        var bucket = sortedBuckets[g];
        var entries;
        if (bucket.id === "workspaces") {
            entries = _collapseWorkspaceBinds(bucket.rawBinds);
        } else {
            entries = [];
            for (var r = 0; r < bucket.rawBinds.length; r++) {
                var rb = bucket.rawBinds[r];
                var argSum = rb.dispatcher ? (String(rb.dispatcher.path || "") + " " + String(rb.dispatcher.arg_summary || "")) : "";
                var rawDesc = (rb.description_effective && rb.description_effective.text) ? String(rb.description_effective.text) : "";
                entries.push({
                    id: String(rb.id || (bucket.id + ":" + r)),
                    description: humanizeDescription(rb),
                    keys: formatCheatsheetKeys(rb),
                    submap: String(rb.submap || "").trim(),
                    searchExtra: String(rb.key || "") + " " + rawDesc + " " + argSum + " " + String(rb.category || "")
                });
            }
        }

        var matched = [];
        for (var e = 0; e < entries.length; e++) {
            var item = entries[e];
            if (tokens.length > 0) {
                var keyStr = [];
                for (var ki = 0; ki < item.keys.length; ki++) {
                    keyStr.push(item.keys[ki].label);
                }
                var hay = (
                    item.description + " " +
                    keyStr.join(" ") + " " +
                    bucket.title + " " +
                    item.submap + " " +
                    item.searchExtra
                ).toLowerCase();

                var allMatch = true;
                for (var t = 0; t < tokens.length; t++) {
                    if (hay.indexOf(tokens[t]) === -1) {
                        allMatch = false;
                        break;
                    }
                }
                if (!allMatch) continue;
            }
            matched.push(item);
        }

        if (matched.length > 0) {
            filteredGroups.push({
                id: bucket.id,
                title: bucket.title,
                icon: bucket.icon,
                order: bucket.order,
                count: matched.length,
                items: matched
            });
            totalVisible += matched.length;
        }
    }

    // Distribute into balanced Left and Right columns:
    // Keep #1 (Apps & Launchers) at top-left and #2 (Window Management) at top-right when present.
    var leftGroups = [];
    var rightGroups = [];
    var leftWeight = 0;
    var rightWeight = 0;

    function groupWeight(grp) {
        return 2.2 + grp.items.length;
    }

    for (var f = 0; f < filteredGroups.length; f++) {
        var grp = filteredGroups[f];
        if (f === 0) {
            leftGroups.push(grp);
            leftWeight += groupWeight(grp);
        } else if (f === 1) {
            rightGroups.push(grp);
            rightWeight += groupWeight(grp);
        } else if (leftWeight <= rightWeight) {
            leftGroups.push(grp);
            leftWeight += groupWeight(grp);
        } else {
            rightGroups.push(grp);
            rightWeight += groupWeight(grp);
        }
    }

    return {
        groups: filteredGroups,
        leftGroups: leftGroups,
        rightGroups: rightGroups,
        totalVisible: totalVisible
    };
}
