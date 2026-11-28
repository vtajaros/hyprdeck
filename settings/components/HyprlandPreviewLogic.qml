import QtQuick

QtObject {
    id: logic

    function clamp(val, lo, hi) {
        var n = Number(val);
        if (!isFinite(n)) return lo;
        return Math.max(lo, Math.min(hi, n));
    }

    function parseHyprColor(raw, fallback) {
        var fb = fallback !== undefined ? String(fallback) : "#cc000000";
        var s = String(raw === null || raw === undefined ? "" : raw).trim();
        if (s.length === 0) return fb;

        var hex0x = /^0x([0-9a-fA-F]{6}|[0-9a-fA-F]{8})$/.exec(s);
        if (hex0x) {
            return "#" + hex0x[1].toLowerCase();
        }

        var rgbaHex = /^rgba\(\s*([0-9a-fA-F]{2})([0-9a-fA-F]{2})([0-9a-fA-F]{2})([0-9a-fA-F]{2})\s*\)$/i.exec(s);
        if (rgbaHex) {
            return "#" + rgbaHex[4].toLowerCase() + rgbaHex[1].toLowerCase() + rgbaHex[2].toLowerCase() + rgbaHex[3].toLowerCase();
        }

        var hashHex = /^#([0-9a-fA-F]{6}|[0-9a-fA-F]{8})$/.exec(s);
        if (hashHex) {
            return "#" + hashHex[1].toLowerCase();
        }

        return fb;
    }

    function computeWindowRects(areaW, areaH, layout, gapsIn, mfact, forceSplit, newStatus, winCount, resizeDelta) {
        var w = Math.max(120, Math.round(Number(areaW) || 0));
        var h = Math.max(80, Math.round(Number(areaH) || 0));
        var maxGap = Math.floor(Math.min(w, h) * 0.18);
        var g = Math.max(0, Math.min(Math.round(Number(gapsIn) || 0), maxGap));
        var count = Math.max(1, Math.min(5, Math.round(Number(winCount === undefined ? 3 : winCount) || 3)));
        var delta = clamp(resizeDelta === undefined ? 0 : resizeDelta, -0.22, 0.22);

        if (count === 1) {
            return [{ x: 0, y: 0, width: w, height: h, title: "Terminal", role: "primary" }];
        }

        var mode = String(layout || "dwindle").toLowerCase();

        if (mode === "master") {
            var baseRatio = clamp(mfact === undefined || mfact === null ? 0.55 : mfact, 0.18, 0.82);
            var ratio = clamp(baseRatio + delta, 0.18, 0.82);
            var masterW = Math.max(40, Math.min(w - g - 40, Math.round((w - g) * ratio)));
            var stackW = Math.max(40, w - g - masterW);
            var ns = String(newStatus || "slave").toLowerCase();
            var masterTitle = ns === "master" ? "New Master" : "Master";
            var slaveRole = ns === "inherit" ? "Inherit" : "Slave";

            var outMaster = [
                { x: 0, y: 0, width: masterW, height: h, title: masterTitle, role: "master" }
            ];
            var stackCount = count - 1;
            var totalGaps = g * (stackCount - 1);
            var availStackH = Math.max(stackCount * 20, h - totalGaps);
            var curY = 0;
            for (var s = 0; s < stackCount; s++) {
                var remaining = stackCount - s;
                var cellH = (s === stackCount - 1)
                    ? Math.max(20, h - curY)
                    : Math.max(20, Math.floor((availStackH - (curY - s * g)) / remaining));
                outMaster.push({
                    x: masterW + g,
                    y: curY,
                    width: stackW,
                    height: cellH,
                    title: slaveRole + " " + (s + 1),
                    role: "slave"
                });
                curY += cellH + g;
            }
            return outMaster;
        }

        // Dwindle tiling (supports 2..5 panes)
        var dRatio = clamp(0.5 + delta, 0.22, 0.78);
        var leftW = Math.max(40, Math.min(w - g - 40, Math.round((w - g) * dRatio)));
        var rightW = Math.max(40, w - g - leftW);
        var topH = Math.max(24, Math.floor((h - g) / 2));
        var botH = Math.max(24, h - g - topH);
        var fs = Number(forceSplit);

        if (count === 2) {
            return [
                { x: 0, y: 0, width: leftW, height: h, title: "Terminal", role: "primary" },
                { x: leftW + g, y: 0, width: rightW, height: h, title: "Browser", role: "split" }
            ];
        }

        if (fs === 1) {
            if (count === 3) {
                return [
                    { x: 0, y: 0, width: leftW, height: topH, title: "Terminal", role: "split" },
                    { x: 0, y: topH + g, width: leftW, height: botH, title: "Browser", role: "split" },
                    { x: leftW + g, y: 0, width: rightW, height: h, title: "Editor", role: "primary" }
                ];
            }
            var q1W = Math.max(28, Math.floor((leftW - g) / 2));
            var q2W = Math.max(28, leftW - g - q1W);
            var outFs1 = [
                { x: 0, y: 0, width: leftW, height: topH, title: "Terminal", role: "split" },
                { x: 0, y: topH + g, width: q1W, height: botH, title: "Browser", role: "split" },
                { x: q1W + g, y: topH + g, width: q2W, height: botH, title: "Editor", role: "split" },
                { x: leftW + g, y: 0, width: rightW, height: h, title: "Files", role: "primary" }
            ];
            if (count === 4) return outFs1;
            var bSub1 = Math.max(16, Math.floor((botH - g) / 2));
            var bSub2 = Math.max(16, botH - g - bSub1);
            outFs1[2].height = bSub1;
            outFs1.push({ x: q1W + g, y: topH + g + bSub1 + g, width: q2W, height: bSub2, title: "Music", role: "split" });
            return outFs1;
        }

        if (count === 3) {
            return [
                { x: 0, y: 0, width: leftW, height: h, title: "Terminal", role: "primary" },
                { x: leftW + g, y: 0, width: rightW, height: topH, title: "Browser", role: "split" },
                { x: leftW + g, y: topH + g, width: rightW, height: botH, title: "Editor", role: "split" }
            ];
        }

        var rq1W = Math.max(28, Math.floor((rightW - g) / 2));
        var rq2W = Math.max(28, rightW - g - rq1W);
        var outDw = [
            { x: 0, y: 0, width: leftW, height: h, title: "Terminal", role: "primary" },
            { x: leftW + g, y: 0, width: rightW, height: topH, title: "Browser", role: "split" },
            { x: leftW + g, y: topH + g, width: rq1W, height: botH, title: "Editor", role: "split" },
            { x: leftW + g + rq1W + g, y: topH + g, width: rq2W, height: botH, title: "Files", role: "split" }
        ];
        if (count === 4) return outDw;
        var rbSub1 = Math.max(16, Math.floor((botH - g) / 2));
        var rbSub2 = Math.max(16, botH - g - rbSub1);
        outDw[3].height = rbSub1;
        outDw.push({ x: leftW + g + rq1W + g, y: topH + g + rbSub1 + g, width: rq2W, height: rbSub2, title: "Music", role: "split" });
        return outDw;
    }
}
