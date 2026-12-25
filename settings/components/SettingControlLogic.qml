import QtQuick

QtObject {
    id: root

    property string optionType: "int"
    property var value: 0
    property real minValue: 0
    property real maxValue: 100
    property real stepValue: 1
    property var optionLabels: ({})
    property bool formatLabels: false

    function clampNumber(raw) {
        var n = Number(raw);
        if (isNaN(n)) return minValue;
        if (n < minValue) n = minValue;
        if (n > maxValue) n = maxValue;
        if (optionType === "int") {
            return Math.round(n);
        }
        return Math.round(n * 10000) / 10000;
    }

    function stepBy(delta) {
        var cur = Number(value);
        if (isNaN(cur)) cur = minValue;
        return clampNumber(cur + delta * stepValue);
    }

    function isValidColor(s) {
        if (typeof s !== "string") return false;
        return /^(0x[0-9a-fA-F]{6,8}|#[0-9a-fA-F]{6,8})$/.test(s.trim());
    }

    function formatDisplay(val) {
        if (val === null || val === undefined) return "";
        if (optionType === "float") {
            return Number(val).toFixed(2);
        }
        return String(val);
    }

    function enumOptionLabel(val) {
        if (val === null || val === undefined || String(val) === "") {
            return "Default";
        }
        var key = String(val);
        if (root.optionLabels && root.optionLabels[key] !== undefined && String(root.optionLabels[key]).length > 0) {
            return String(root.optionLabels[key]);
        }
        if (root.formatLabels) {
            var parts = key.split(/[-_]+/);
            var out = [];
            for (var i = 0; i < parts.length; i++) {
                var p = parts[i];
                if (p.length === 0) continue;
                if (/^[0-9]/.test(p)) {
                    out.push(p);
                } else {
                    out.push(p.charAt(0).toUpperCase() + p.slice(1));
                }
            }
            if (out.length > 0) return out.join(" ");
        }
        return key;
    }

    function dropdownItems(values) {
        var raw = values || [];
        var items = [];
        for (var i = 0; i < raw.length; i++) {
            var entry = raw[i];
            if (entry === null || entry === undefined) continue;
            if (typeof entry === "object") {
                var v = String(entry.value !== undefined ? entry.value : "");
                var l = entry.label !== undefined ? String(entry.label) : enumOptionLabel(v);
                items.push({ value: v, label: l });
            } else {
                var s = String(entry);
                items.push({ value: s, label: enumOptionLabel(s) });
            }
        }
        return items;
    }

    function valuesEqual(optType, a, b) {
        if (a === b) return true;
        if (a === null || a === undefined || b === null || b === undefined) return false;
        var t = String(optType || "");
        if (t === "bool") return Boolean(a) === Boolean(b);
        if (t === "int") return Math.round(Number(a)) === Math.round(Number(b));
        if (t === "float") {
            var na = Number(a);
            var nb = Number(b);
            return isFinite(na) && isFinite(nb) && Math.abs(na - nb) < 1e-6;
        }
        if (t === "color") {
            return String(a).trim().toLowerCase() === String(b).trim().toLowerCase();
        }
        return String(a) === String(b);
    }
}
