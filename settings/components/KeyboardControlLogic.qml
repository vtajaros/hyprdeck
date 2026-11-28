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
}
