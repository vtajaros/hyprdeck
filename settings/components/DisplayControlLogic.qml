import QtQuick

QtObject {
    id: root

    readonly property var transformLabels: [
        "Normal",
        "90°",
        "180°",
        "270°",
        "Flipped",
        "Flipped 90°",
        "Flipped 180°",
        "Flipped 270°"
    ]

    readonly property var candidateScales: [1.0, 1.25, 1.5, 1.6, 1.75, 2.0, 2.25, 2.5, 3.0]

    function parseModeDimensions(modeStr, fallbackW, fallbackH) {
        var fw = Math.round(Number(fallbackW) || 0);
        var fh = Math.round(Number(fallbackH) || 0);
        var s = String(modeStr || "").trim();
        var m = /^(\d+)x(\d+)/.exec(s);
        if (m) {
            var mw = parseInt(m[1], 10);
            var mh = parseInt(m[2], 10);
            if (mw > 0 && mh > 0) {
                return { width: mw, height: mh };
            }
        }
        return { width: fw, height: fh };
    }

    function supportedScaleStops(width, height, scaleOptions, currentScale) {
        var w = Math.round(Number(width) || 0);
        var h = Math.round(Number(height) || 0);
        var stops = [];
        function addUnique(val) {
            var v = Math.round(Number(val) * 100) / 100;
            if (!isFinite(v) || v <= 0) return;
            for (var k = 0; k < stops.length; k++) {
                if (Math.abs(stops[k] - v) < 0.001) return;
            }
            stops.push(v);
        }

        if (w > 0 && h > 0) {
            for (var i = 0; i < candidateScales.length; i++) {
                var c = candidateScales[i];
                if (isCleanScale(w, h, c)) {
                    addUnique(c);
                }
            }
            var opts = scaleOptions || [];
            for (var j = 0; j < opts.length; j++) {
                var o = opts[j];
                if (!o) continue;
                var os = Number(o.scale);
                if (isFinite(os) && os >= 1.0 && isCleanScale(w, h, os)) {
                    addUnique(os);
                }
            }
        }

        if (stops.length < 2) {
            var fallback = [1.0, 1.25, 1.5, 2.0];
            for (var f = 0; f < fallback.length; f++) {
                addUnique(fallback[f]);
            }
        }

        var cur = Number(currentScale);
        if (isFinite(cur) && cur > 0) {
            addUnique(cur);
        }

        stops.sort(function(a, b) { return a - b; });
        return stops;
    }

    function scaleStopIndex(stops, value) {
        var list = stops || [];
        if (list.length === 0) return 0;
        var target = Number(value);
        if (!isFinite(target) || target <= 0) return 0;
        var bestIdx = 0;
        var bestDiff = Math.abs(list[0] - target);
        for (var i = 1; i < list.length; i++) {
            var d = Math.abs(list[i] - target);
            if (d < bestDiff) {
                bestDiff = d;
                bestIdx = i;
            }
        }
        return bestIdx;
    }

    function nearestScaleStopIndex(stops, ratio) {
        var list = stops || [];
        if (list.length <= 1) return 0;
        var r = Number(ratio);
        if (!isFinite(r)) r = 0;
        r = Math.max(0, Math.min(1, r));
        return Math.round(r * (list.length - 1));
    }

    function isCleanScale(width, height, scale) {
        var w = Math.round(Number(width) || 0);
        var h = Math.round(Number(height) || 0);
        var s = Number(scale) || 0;
        if (w <= 0 || h <= 0 || s <= 0) {
            return false;
        }
        var denom = Math.round(s * 10000);
        if (denom <= 0) {
            return false;
        }
        return ((w * 10000) % denom === 0) && ((h * 10000) % denom === 0);
    }

    function scaleWarningText(width, height, scale) {
        return isCleanScale(width, height, scale) ? "" : "fractional: may blur";
    }

    function clampBrightness(pct) {
        var n = Math.round(Number(pct) || 0);
        return Math.max(5, Math.min(100, n));
    }

    function canDisableOutput(outputs, draftOutputs, targetName) {
        var list = outputs || [];
        var drafts = draftOutputs || ({});
        var enabledAfter = 0;
        var targetCurrentlyDisabled = false;
        for (var i = 0; i < list.length; i++) {
            var o = list[i];
            if (!o || !o.name) continue;
            var d = drafts[o.name];
            var isDisabled = (d && d.disabled !== undefined) ? !!d.disabled : !!o.disabled;
            if (o.name === targetName) {
                targetCurrentlyDisabled = isDisabled;
                isDisabled = true;
            }
            if (!isDisabled) {
                enabledAfter++;
            }
        }
        if (targetCurrentlyDisabled) {
            return true;
        }
        return enabledAfter >= 1;
    }

    function transformLabel(t) {
        var idx = Math.round(Number(t) || 0);
        if (idx < 0 || idx >= transformLabels.length) {
            return "Normal";
        }
        return transformLabels[idx];
    }

    function clampScale(raw) {
        var n = Number(raw);
        if (!isFinite(n) || n <= 0) {
            return 1.0;
        }
        var clamped = Math.max(0.5, Math.min(3.0, n));
        return Math.round(Math.round(clamped * 20) / 20 * 100) / 100;
    }

    function formatScale(raw) {
        var n = Math.round(Number(raw || 1.0) * 100) / 100;
        if (!isFinite(n) || n <= 0) {
            n = 1.0;
        }
        return String(n) + "x";
    }

    function transformOptions() {
        var out = [];
        for (var i = 0; i < transformLabels.length; i++) {
            out.push({ value: String(i), label: transformLabels[i] });
        }
        return out;
    }

    function modeOptions(availableModes) {
        var list = availableModes || [];
        var out = [];
        for (var i = 0; i < list.length; i++) {
            var lbl = String(list[i] || "").trim();
            if (lbl.length === 0) continue;
            var val = lbl.toLowerCase().slice(-2) === "hz" ? lbl.slice(0, -2).trim() : lbl;
            out.push({ value: val, label: lbl });
        }
        return out;
    }

    function mirrorOptions(outputs, selfName) {
        var out = [{ value: "none", label: "None" }];
        var list = outputs || [];
        for (var i = 0; i < list.length; i++) {
            var o = list[i];
            if (!o || !o.name) continue;
            var n = String(o.name);
            if (n !== selfName) {
                out.push({ value: n, label: n });
            }
        }
        return out;
    }
}
