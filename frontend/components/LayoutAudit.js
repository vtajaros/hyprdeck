.pragma library

function _isActionBtn(it) {
    return !!(it && it.compact !== undefined && it.variant !== undefined && it.horizontalPadding !== undefined);
}

function _isIconBtn(it) {
    return !!(it && it.isIconButton === true);
}

function _isTextItem(it) {
    return !!(it && it.contentWidth !== undefined && it.elide !== undefined && it.wrapMode !== undefined && it.maximumLineCount !== undefined);
}

function _isTextInputControl(it) {
    return !!(it && ((it.placeholderText !== undefined && it.background !== undefined) || (it.placeholder !== undefined && it.forceFocus !== undefined)));
}

function _isRawTextInput(it) {
    return !!(it && it.cursorVisible !== undefined && it.selectByMouse !== undefined && it.text !== undefined && !it.readOnly);
}

function _isCompactInteractiveBox(it) {
    if (!it || _isActionBtn(it) || _isTextInputControl(it) || _isRawTextInput(it)) return false;
    if (it.width <= 0 || it.height <= 0) return false;
    // Matches Switches (e.g. 44x24), slider tracks (e.g. 130x6), or small input boxes (130x28)
    if (it.width > 280 || it.height > 44) return false;
    var kids = it.children || [];
    var hasMouse = false;
    for (var i = 0; i < kids.length; i++) {
        var k = kids[i];
        if (!k) continue;
        if (k.acceptedButtons !== undefined && k.pressed !== undefined && k.containsMouse !== undefined) {
            hasMouse = true;
        } else if (_isTextItem(k) || _isRawTextInput(k)) {
            return false;
        }
    }
    return hasMouse;
}

function _isDropdownSelect(it) {
    return !!(it && it.isDropdownSelect === true);
}

function _isInteractiveControl(it) {
    return _isActionBtn(it) || _isIconBtn(it) || _isTextInputControl(it) || _isRawTextInput(it) || _isDropdownSelect(it) || _isCompactInteractiveBox(it);
}

function _isPageViewport(it) {
    return !!(it && it.widthProfile !== undefined && it.maxContentWidth !== undefined && it.innerWidth !== undefined);
}

function _isKeybindRow(it) {
    return !!(it && it.bindData !== undefined && it.toggleExpand !== undefined);
}

function _isCardRectangle(it) {
    if (!it || _isActionBtn(it) || _isTextInputControl(it)) return false;
    if (it.border === undefined || it.border.width === undefined || it.border.width < 1) return false;
    if (it.radius === undefined || it.radius < 4) return false;
    if (it.width < 200 || it.height < 36) return false;
    return true;
}

function _isFlickableOrGrid(it) {
    if (!it) return false;
    if (it.contentWidth !== undefined && it.contentHeight !== undefined && it.interactive !== undefined) return true;
    if (it.columns !== undefined && it.columnSpacing !== undefined && it.rowSpacing !== undefined) return true;
    return false;
}

function _itemLabel(it) {
    if (!it) return "Item";
    if (it.objectName && it.objectName.length > 0) return it.objectName;
    if (_isActionBtn(it)) {
        return "Button(\"" + String(it.text || "") + "\")";
    }
    if (_isIconBtn(it)) {
        return "IconButton(\"" + String(it.tooltipText || it.iconText || "") + "\")";
    }
    if (_isDropdownSelect(it)) {
        return "Dropdown(\"" + String(it.currentLabel || "") + "\")";
    }
    if (it.text !== undefined && String(it.text).length > 0) {
        var s = String(it.text).replace(/\s+/g, " ").trim();
        if (s.length > 28) s = s.slice(0, 28) + "...";
        return "Text(\"" + s + "\")";
    }
    if (it.placeholderText !== undefined && String(it.placeholderText).length > 0) {
        return "TextField(\"" + String(it.placeholderText) + "\")";
    }
    return it.toString().split("(")[0];
}

function _hasHorizontalScrollerAncestor(pageRoot, it) {
    var p = it ? it.parent : null;
    while (p && p !== pageRoot) {
        if (p.objectName === "horizontalSafetyScroller" && pageRoot.width < 320) return true;
        if (p.clip === true && p.contentWidth !== undefined && p.width !== undefined && p.interactive !== undefined && p.contentWidth > p.width) return true;
        p = p.parent;
    }
    return false;
}

function _insideVerticalScrollView(pageRoot, it) {
    var p = it ? it.parent : null;
    while (p && p !== pageRoot) {
        if (p.contentWidth !== undefined && p.contentHeight !== undefined && p.interactive !== undefined) return true;
        p = p.parent;
    }
    return false;
}

function _clippedBoundsInScrollView(pageRoot, it, y1, y2) {
    var cy1 = y1;
    var cy2 = y2;
    var p = it ? it.parent : null;
    while (p && p !== pageRoot) {
        if (p.clip === true && p.contentWidth !== undefined && p.contentHeight !== undefined && p.interactive !== undefined) {
            var svPt = p.mapToItem(pageRoot, 0, 0);
            cy1 = Math.max(cy1, svPt.y);
            cy2 = Math.min(cy2, svPt.y + p.height);
        }
        p = p.parent;
    }
    return { y1: cy1, y2: cy2 };
}

function _isDescendant(anc, node) {
    var p = node ? node.parent : null;
    while (p) {
        if (p === anc) return true;
        p = p.parent;
    }
    return false;
}

function auditItem(pageRoot, textEnums, opts) {
    if (!pageRoot) return { ok: false, error: "no active page", violations: [], warnings: [] };
    var options = opts || {};
    var expectedMax = Number(options.expectedMaxWidth || 0);
    var checkProfile = !!options.checkProfile;
    var stretchThreshold = (options.stretchThreshold !== undefined) ? Number(options.stretchThreshold) : (checkProfile ? 300 : 0);

    var noWrapVal = (textEnums && textEnums.noWrap !== undefined) ? textEnums.noWrap : 0;
    var elideNoneVal = (textEnums && textEnums.elideNone !== undefined) ? textEnums.elideNone : 3;
    var violations = [];
    var warnings = [];
    var overlapLeaves = [];

    function _collectRowLeaves(node, outTexts, outCtrls) {
        if (!node || !node.visible || node.opacity <= 0.01) return;
        if (node.objectName === "pageHeader" || node.objectName === "sectionCardHeader" || _isKeybindRow(node)) return;
        if (_isInteractiveControl(node)) {
            var cpt = node.mapToItem(pageRoot, 0, 0);
            outCtrls.push({
                node: node,
                label: _itemLabel(node),
                x1: cpt.x,
                x2: cpt.x + node.width,
                y1: cpt.y,
                y2: cpt.y + node.height
            });
            return;
        }
        if (_isTextItem(node) && String(node.text || "").trim().length > 0) {
            var tpt = node.mapToItem(pageRoot, 0, 0);
            var renderedW = Math.min(node.width, Math.max(0, node.contentWidth || 0));
            outTexts.push({
                node: node,
                label: _itemLabel(node),
                x1: tpt.x,
                x2: tpt.x + renderedW,
                y1: tpt.y,
                y2: tpt.y + node.height
            });
            return;
        }
        var kids = node.children || [];
        for (var i = 0; i < kids.length; i++) {
            _collectRowLeaves(kids[i], outTexts, outCtrls);
        }
    }

    function _isRowCandidate(node) {
        if (!node || !node.visible || node.opacity <= 0.01) return false;
        if (node.allowSpread === true) return false;
        if (node.width < 200 || node.height < 20 || node.height > 200) return false;
        if (node.objectName === "pageHeader" || node.objectName === "sectionCardHeader" || _isKeybindRow(node)) return false;
        if (_isFlickableOrGrid(node) || _isInteractiveControl(node) || _isTextItem(node)) return false;
        var ts = [];
        var cs = [];
        _collectRowLeaves(node, ts, cs);
        if (ts.length === 0 || cs.length === 0) return false;
        var minCtrlX = cs[0].x1;
        for (var i = 1; i < cs.length; i++) {
            if (cs[i].x1 < minCtrlX) minCtrlX = cs[i].x1;
        }
        for (var j = 0; j < ts.length; j++) {
            if (ts[j].x2 <= minCtrlX + 2) return true;
        }
        return false;
    }

    function _walk(node, path, inOpaque, activeLimit, inStretchSkip) {
        if (!node || !node.visible || node.opacity <= 0.01) return;
        if (node.width <= 0 && node.height <= 0 && node !== pageRoot) return;
        var label = _itemLabel(node);
        var curPath = path ? (path + "/" + label) : label;
        var isBtn = _isActionBtn(node);
        var isIconBtn = _isIconBtn(node);
        var isIn = _isTextInputControl(node);
        var isDd = _isDropdownSelect(node);
        var isTxt = _isTextItem(node);
        var isOpaqueControl = isBtn || isIconBtn || isIn || isDd;

        var nodeLimit = activeLimit;
        if (_isPageViewport(node)) {
            var prof = String(node.widthProfile || "").trim();
            if (checkProfile && prof.length === 0) {
                warnings.push({
                    type: "missing_width_profile",
                    item: label,
                    path: curPath,
                    detail: "widthProfile is empty (legacy maxContentWidth=" + Math.round(node.maxContentWidth) + ")"
                });
            }
            if (expectedMax > 0) {
                nodeLimit = expectedMax;
            } else if (prof.length > 0) {
                nodeLimit = Number(node.maxContentWidth || 0);
            }
        }

        if (nodeLimit > 0 && node.objectName === "pageViewportStage" && node.width > (nodeLimit + 2)) {
            violations.push({
                type: "stage_too_wide",
                item: "pageViewportStage",
                path: curPath,
                detail: "stage width=" + Math.round(node.width) + "px > max=" + Math.round(nodeLimit) + "px"
            });
        }

        if (nodeLimit > 0 && _isCardRectangle(node) && node.width > (nodeLimit + 2)) {
            violations.push({
                type: "card_too_wide",
                item: label,
                path: curPath,
                detail: "card width=" + Math.round(node.width) + "px > max=" + Math.round(nodeLimit) + "px"
            });
        }

        var skipStretch = inStretchSkip || node.allowSpread === true || node.objectName === "pageHeader" || node.objectName === "sectionCardHeader" || _isKeybindRow(node);
        if (stretchThreshold > 0 && !skipStretch && _isRowCandidate(node)) {
            // Check whether any direct/nested proper child is itself a row candidate (so we only inspect leaf rows)
            var hasSubRow = false;
            var stack = [];
            var directKids = node.children || [];
            for (var sk = 0; sk < directKids.length; sk++) stack.push(directKids[sk]);
            while (stack.length > 0 && !hasSubRow) {
                var sub = stack.pop();
                if (!sub || !sub.visible || sub.opacity <= 0.01) continue;
                if (_isRowCandidate(sub)) {
                    hasSubRow = true;
                    break;
                }
                if (!_isInteractiveControl(sub) && !_isTextItem(sub)) {
                    var subKids = sub.children || [];
                    for (var sj = 0; sj < subKids.length; sj++) stack.push(subKids[sj]);
                }
            }

            if (!hasSubRow) {
                var rowTexts = [];
                var rowCtrls = [];
                _collectRowLeaves(node, rowTexts, rowCtrls);
                // Sort controls left-to-right so we measure against the leftmost control on each horizontal band
                rowCtrls.sort(function(a, b) { return a.x1 - b.x1; });
                var flaggedRow = false;
                for (var ci = 0; ci < rowCtrls.length && !flaggedRow; ci++) {
                    var ctrl = rowCtrls[ci];
                    var maxLeftEdge = -1;
                    var leftItem = null;
                    for (var ti = 0; ti < rowTexts.length; ti++) {
                        var t = rowTexts[ti];
                        // Must be strictly to the left of the control and on the same horizontal band (+/- 6px tolerance)
                        if (t.x2 > ctrl.x1 + 2) continue;
                        var yOv = Math.min(t.y2, ctrl.y2) - Math.max(t.y1, ctrl.y1);
                        if (yOv < -6) continue;
                        if (t.x2 > maxLeftEdge) {
                            maxLeftEdge = t.x2;
                            leftItem = t;
                        }
                    }
                    if (leftItem !== null && maxLeftEdge >= 0) {
                        var gap = ctrl.x1 - maxLeftEdge;
                        if (gap > stretchThreshold) {
                            // Verify no other text or control lies horizontally between maxLeftEdge and ctrl.x1 in that band
                            var blocked = false;
                            for (var bi = 0; bi < rowTexts.length && !blocked; bi++) {
                                var bt = rowTexts[bi];
                                var btOv = Math.min(bt.y2, ctrl.y2) - Math.max(bt.y1, ctrl.y1);
                                if (btOv >= -6 && bt.x1 > maxLeftEdge + 2 && bt.x2 < ctrl.x1 - 2) {
                                    blocked = true;
                                }
                            }
                            for (var bc = 0; bc < rowCtrls.length && !blocked; bc++) {
                                if (bc === ci) continue;
                                var bctrl = rowCtrls[bc];
                                var bcOv = Math.min(bctrl.y2, ctrl.y2) - Math.max(bctrl.y1, ctrl.y1);
                                if (bcOv >= -6 && bctrl.x1 > maxLeftEdge + 2 && bctrl.x2 < ctrl.x1 - 2) {
                                    blocked = true;
                                }
                            }
                            if (!blocked) {
                                violations.push({
                                    type: "row_overstretched",
                                    item: leftItem.label + " -> " + ctrl.label,
                                    path: curPath,
                                    detail: "gap=" + Math.round(gap) + "px > " + Math.round(stretchThreshold) + "px"
                                });
                                flaggedRow = true;
                            }
                        }
                    }
                }
            }
        }

        if (isOpaqueControl || isTxt) {
            var pt = node.mapToItem(pageRoot, 0, 0);
            var horizOk = _hasHorizontalScrollerAncestor(pageRoot, node);
            if (!horizOk && (pt.x < -2 || (pt.x + node.width) > (pageRoot.width + 2))) {
                violations.push({
                    type: "out_of_bounds",
                    item: label,
                    path: curPath,
                    detail: "x=" + Math.round(pt.x) + ".." + Math.round(pt.x + node.width) + " vs viewport 0.." + Math.round(pageRoot.width)
                });
            }
            if (!_insideVerticalScrollView(pageRoot, node) && (pt.y < -2 || (pt.y + node.height) > (pageRoot.height + 2))) {
                violations.push({
                    type: "out_of_bounds",
                    item: label,
                    path: curPath,
                    detail: "y=" + Math.round(pt.y) + ".." + Math.round(pt.y + node.height) + " vs viewport 0.." + Math.round(pageRoot.height)
                });
            }
            if (isOpaqueControl && (node.width < 28 || node.height < 24)) {
                violations.push({
                    type: "control_too_small",
                    item: label,
                    path: curPath,
                    detail: Math.round(node.width) + "x" + Math.round(node.height) + " < 28x24"
                });
            }
            if (isTxt && String(node.text || "").length > 0) {
                var isNoWrap = (node.wrapMode === noWrapVal);
                var isNoElide = (node.elide === elideNoneVal);
                var txtCw = node.contentWidth;
                var txtW = node.width;
                if (isNoWrap && isNoElide && txtCw > (txtW + 2)) {
                    violations.push({
                        type: "text_clipped",
                        item: label,
                        path: curPath,
                        detail: "contentWidth=" + Math.round(txtCw) + " > width=" + Math.round(txtW)
                    });
                } else if (!isNoElide && node.truncated === true && !(node.objectName && node.objectName.indexOf("elideOk") !== -1)) {
                    violations.push({
                        type: "text_clipped",
                        item: label,
                        path: curPath,
                        detail: "elided without elideOk mark (contentWidth=" + Math.round(txtCw) + " vs width=" + Math.round(txtW) + ")"
                    });
                }
            }
            if (!inOpaque && (isOpaqueControl || isTxt)) {
                var cb = _clippedBoundsInScrollView(pageRoot, node, pt.y, pt.y + node.height);
                if (cb.y2 - cb.y1 > 1) {
                    overlapLeaves.push({ node: node, label: label, path: curPath, x1: pt.x, y1: cb.y1, x2: pt.x + node.width, y2: cb.y2 });
                }
            }
        }

        var childOpaque = inOpaque || isOpaqueControl;
        var kids = node.children || [];
        for (var c = 0; c < kids.length; c++) {
            _walk(kids[c], curPath, childOpaque, nodeLimit, skipStretch);
        }
    }

    _walk(pageRoot, "", false, expectedMax, false);

    for (var a = 0; a < overlapLeaves.length; a++) {
        var la = overlapLeaves[a];
        for (var b = a + 1; b < overlapLeaves.length; b++) {
            var lb = overlapLeaves[b];
            if (_isDescendant(la.node, lb.node) || _isDescendant(lb.node, la.node)) continue;
            var ox = Math.min(la.x2, lb.x2) - Math.max(la.x1, lb.x1);
            var oy = Math.min(la.y2, lb.y2) - Math.max(la.y1, lb.y1);
            if (ox > 2 && oy > 2) {
                violations.push({
                    type: "overlap",
                    item: la.label + " <-> " + lb.label,
                    path: la.path + " | " + lb.path,
                    detail: "overlap=" + Math.round(ox) + "x" + Math.round(oy)
                });
            }
        }
    }

    return { ok: true, count: violations.length, violations: violations, warnings: warnings };
}
