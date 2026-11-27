pragma Singleton
import QtQuick
import "../theme"

QtObject {
    id: root

    function maxWidthForProfile(profile) {
        if (profile === "form")
            return Deck.contentWidthForm;
        if (profile === "list")
            return Deck.contentWidthList;
        if (profile === "dense")
            return Deck.contentWidthDense;
        if (profile === "grid")
            return Deck.contentWidthGrid;
        return Deck.contentMaxWidth;
    }

    // Breakpoint thresholds with +/- 24px hysteresis band around 440, 680, 820, 940.
    function computeLayoutClass(width, prevClass) {
        var w = Number(width);
        if (isNaN(w) || w <= 0) {
            if (prevClass === "compact" || prevClass === "medium" || prevClass === "wide" || prevClass === "expanded" || prevClass === "xl")
                return prevClass;
            return "compact";
        }
        var hyst = 24;
        if (prevClass === "compact") {
            if (w < 440 + hyst)
                return "compact";
        } else if (prevClass === "medium") {
            if (w >= 440 - hyst && w < 680 + hyst)
                return "medium";
        } else if (prevClass === "wide") {
            if (w >= 680 - hyst && w < 820 + hyst)
                return "wide";
        } else if (prevClass === "expanded") {
            if (w >= 820 - hyst && w < 940 + hyst)
                return "expanded";
        } else if (prevClass === "xl") {
            if (w >= 940 - hyst)
                return "xl";
        }

        if (w < 440)
            return "compact";
        if (w < 680)
            return "medium";
        if (w < 820)
            return "wide";
        if (w < 940)
            return "expanded";
        return "xl";
    }

    function isLayoutShort(height) {
        var h = Number(height);
        if (isNaN(h) || h <= 0)
            return false;
        return h < 640;
    }

    function sidebarModeForWindowWidth(winWidth, prevMode) {
        var w = Number(winWidth);
        if (isNaN(w) || w <= 0) {
            if (prevMode === "rail" || prevMode === "narrow" || prevMode === "full")
                return prevMode;
            return "rail";
        }
        var hyst = 24;
        if (prevMode === "rail") {
            if (w < Deck.sidebarCompactThreshold + hyst)
                return "rail";
        } else if (prevMode === "narrow") {
            if (w >= Deck.sidebarCompactThreshold - hyst && w < Deck.sidebarFullThreshold + hyst)
                return "narrow";
        } else if (prevMode === "full") {
            if (w >= Deck.sidebarFullThreshold - hyst)
                return "full";
        }

        if (w >= Deck.sidebarFullThreshold)
            return "full";
        if (w >= Deck.sidebarCompactThreshold)
            return "narrow";
        return "rail";
    }

    function sidebarWidthForMode(mode) {
        if (mode === "rail")
            return Deck.sidebarRailWidth;
        if (mode === "narrow")
            return Deck.sidebarNarrowWidth;
        return Deck.sidebarFullWidth;
    }

    function shouldWrapHeaderActions(availableWidth, titleWidth, actionsWidth, spacing) {
        var avail = Number(availableWidth);
        var actW = Number(actionsWidth);
        if (isNaN(actW) || actW <= 0)
            return false;
        if (isNaN(avail) || avail <= 0)
            return true;
        var gap = (spacing !== undefined && !isNaN(Number(spacing))) ? Number(spacing) : Deck.space12;
        var titleW = (!isNaN(Number(titleWidth))) ? Number(titleWidth) : 0;
        var minLeft = Math.max(titleW, 180);
        return (minLeft + gap + actW) > avail;
    }

    function shouldStackSettingRow(availableWidth, labelMinWidth, controlsWidth, spacing) {
        var avail = Number(availableWidth);
        var ctrlW = Number(controlsWidth);
        if (isNaN(ctrlW) || ctrlW <= 0)
            return false;
        if (isNaN(avail) || avail <= 0)
            return true;
        var gap = (spacing !== undefined && !isNaN(Number(spacing))) ? Number(spacing) : Deck.space12;
        var minLeft = (labelMinWidth !== undefined && !isNaN(Number(labelMinWidth))) ? Number(labelMinWidth) : 200;
        return (minLeft + gap + ctrlW) > avail;
    }

    function shouldWrapDeviceActions(availableWidth, infoMinWidth, actionsWidth, spacing) {
        var avail = Number(availableWidth);
        var actW = Number(actionsWidth);
        if (isNaN(actW) || actW <= 0)
            return false;
        if (isNaN(avail) || avail <= 0)
            return true;
        var gap = (spacing !== undefined && !isNaN(Number(spacing))) ? Number(spacing) : Deck.space12;
        var minLeft = (infoMinWidth !== undefined && !isNaN(Number(infoMinWidth))) ? Number(infoMinWidth) : 220;
        return (minLeft + gap + actW) > avail;
    }

    function keybindRowModeForClass(layoutClass) {
        if (layoutClass === "compact")
            return "stacked";
        if (layoutClass === "medium" || layoutClass === "cozy")
            return "two-line";
        return "columns";
    }

    function keybindActionsCollapsed(layoutClass) {
        return layoutClass === "compact" || layoutClass === "medium" || layoutClass === "cozy";
    }

    function clampDialogSize(preferredW, preferredH, viewportW, viewportH) {
        var pw = Number(preferredW) || 520;
        var ph = Number(preferredH) || 480;
        var vw = Number(viewportW) || pw;
        var vh = Number(viewportH) || ph;
        var maxW = Math.max(240, vw - 24);
        var maxH = Math.max(200, vh - 24);
        return {
            width: Math.min(pw, maxW),
            height: Math.min(ph, maxH)
        };
    }

    function scrollFlickableByWheel(flick, event) {
        if (!flick || !event) {
            if (event)
                event.accepted = false;
            return false;
        }
        var maxY = Math.max(0, flick.contentHeight - flick.height);
        if (maxY <= 0) {
            event.accepted = false;
            return false;
        }
        var dy = 0;
        if (event.pixelDelta && event.pixelDelta.y !== 0) {
            dy = event.pixelDelta.y;
        } else if (event.angleDelta && event.angleDelta.y !== 0) {
            dy = (event.angleDelta.y / 120.0) * 72;
        }
        if (dy === 0) {
            event.accepted = false;
            return false;
        }
        var nextY = Math.max(0, Math.min(maxY, flick.contentY - dy));
        if (Math.abs(nextY - flick.contentY) > 0.1) {
            flick.contentY = nextY;
            event.accepted = true;
            return true;
        }
        event.accepted = false;
        return false;
    }
}
