.pragma library

var EXPECTED_KEYS = [
    "bg",
    "surface",
    "elevated",
    "fg",
    "muted",
    "accent",
    "secondary",
    "warning",
    "critical"
];

function evaluateThemeText(rawText, lastAppliedRaw) {
    if (rawText === undefined || rawText === null) {
        return { changed: false, valid: false, palette: null, reason: "empty" };
    }
    var raw = String(rawText);
    if (raw.trim().length === 0) {
        return { changed: false, valid: false, palette: null, reason: "empty" };
    }
    if (lastAppliedRaw !== undefined && lastAppliedRaw !== null && raw === String(lastAppliedRaw)) {
        return { changed: false, valid: true, palette: null, reason: "unchanged" };
    }
    var trimmed = raw.trim();
    if (trimmed.charAt(0) !== "{") {
        return { changed: true, valid: false, palette: null, reason: "invalid_json" };
    }
    var data = null;
    try {
        data = JSON.parse(trimmed);
    } catch (e) {
        return { changed: true, valid: false, palette: null, reason: "invalid_json" };
    }
    if (!data || typeof data !== "object" || Array.isArray(data)) {
        return { changed: true, valid: false, palette: null, reason: "invalid_object" };
    }
    var palette = {};
    for (var i = 0; i < EXPECTED_KEYS.length; i++) {
        var k = EXPECTED_KEYS[i];
        var v = data[k];
        if (typeof v !== "string" || v.trim().length === 0) {
            return { changed: true, valid: false, palette: null, reason: "missing_key:" + k };
        }
        palette[k] = v.trim();
    }
    return { changed: true, valid: true, palette: palette, reason: "ok" };
}

function clampFontSize(v, minPx, maxPx, fallback) {
    var lo = Number(minPx);
    var hi = Number(maxPx);
    var defVal = (fallback !== undefined && fallback !== null && isFinite(Number(fallback)))
        ? Math.round(Number(fallback))
        : Math.round((lo + hi) / 2);
    var n = Number(v);
    if (v === undefined || v === null || v === "" || !isFinite(n)) {
        return Math.max(lo, Math.min(hi, defVal));
    }
    return Math.max(lo, Math.min(hi, Math.round(n)));
}

function clampBaseFontSize(v, fallback) {
    return clampFontSize(v, 10, 18, fallback !== undefined ? fallback : 13);
}

function _pickFontFamily(val, fallback) {
    return (typeof val === "string" && val.trim().length > 0) ? val.trim() : fallback;
}

function evaluateUiSettingsText(rawText, prevRaw, defaultFamily, defaultBaseSize) {
    if (rawText === undefined || rawText === null) {
        return { changed: false, valid: false, settings: null, reason: "empty" };
    }
    var raw = String(rawText);
    if (raw.trim().length === 0) {
        return { changed: false, valid: false, settings: null, reason: "empty" };
    }
    if (prevRaw !== undefined && prevRaw !== null && raw === String(prevRaw)) {
        return { changed: false, valid: true, settings: null, reason: "unchanged" };
    }
    var trimmed = raw.trim();
    if (trimmed.charAt(0) !== "{") {
        return { changed: true, valid: false, settings: null, reason: "invalid_json" };
    }
    var data = null;
    try {
        data = JSON.parse(trimmed);
    } catch (e) {
        return { changed: true, valid: false, settings: null, reason: "invalid_json" };
    }
    if (!data || typeof data !== "object" || Array.isArray(data)) {
        return { changed: true, valid: false, settings: null, reason: "invalid_json" };
    }
    var defFam = _pickFontFamily(defaultFamily, "JetBrainsMono Nerd Font");
    var fam = _pickFontFamily(data.fontFamily, defFam);
    var sz = clampBaseFontSize(data.baseFontSize, defaultBaseSize);
    var headingFam = _pickFontFamily(data.headingFontFamily, fam);
    var headingSz = clampFontSize(data.headingFontSize, 12, 26, sz + 5);
    var smallFam = _pickFontFamily(data.smallFontFamily, fam);
    var smallSz = clampFontSize(data.smallFontSize, 9, 16, Math.max(9, sz - 2));
    var monoFam = _pickFontFamily(data.monoFontFamily, defFam);
    var monoSz = clampFontSize(data.monoFontSize, 9, 18, Math.max(9, sz - 1));
    return {
        changed: true,
        valid: true,
        settings: {
            fontFamily: fam,
            baseFontSize: sz,
            headingFontFamily: headingFam,
            headingFontSize: headingSz,
            smallFontFamily: smallFam,
            smallFontSize: smallSz,
            monoFontFamily: monoFam,
            monoFontSize: monoSz
        },
        reason: "ok"
    };
}

function parseFontList(rawText, ensureList) {
    var seen = {};
    var out = [];
    var lines = String(rawText || "").split(/\r?\n/);
    for (var i = 0; i < lines.length; i++) {
        var name = String(lines[i] || "").trim();
        if (name.length === 0) continue;
        if (!seen[name]) {
            seen[name] = true;
            out.push(name);
        }
    }
    var extras = Array.isArray(ensureList) ? ensureList : [];
    for (var j = 0; j < extras.length; j++) {
        var extra = String(extras[j] || "").trim();
        if (extra.length === 0) continue;
        if (!seen[extra]) {
            seen[extra] = true;
            out.push(extra);
        }
    }
    out.sort(function(a, b) {
        return a.toLowerCase().localeCompare(b.toLowerCase());
    });
    return out;
}

function filterFontList(fonts, query) {
    var list = Array.isArray(fonts) ? fonts : [];
    var q = String(query || "").trim().toLowerCase();
    if (q.length === 0) return list;
    var out = [];
    for (var i = 0; i < list.length; i++) {
        var name = String(list[i] || "");
        if (name.toLowerCase().indexOf(q) !== -1) {
            out.push(name);
        }
    }
    return out;
}
