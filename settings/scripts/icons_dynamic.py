#!/usr/bin/env python3
"""Make single-accent icon themes follow the wallpaper accent (<Theme>-Dynamic).

  icons-dynamic list [--json]     installed themes + eligibility / dynamic state
  icons-dynamic add <theme>       enable + build <theme>-Dynamic
  icons-dynamic remove <theme>    disable + delete <theme>-Dynamic
  icons-dynamic sync [--force]    rebuild all enabled themes for the current accent

Only themes whose saturated colours sit in one hue family are eligible
(Papirus keeps its dedicated matugen-icons-sync).
"""
import colorsys, json, os, re, shutil, subprocess, sys, tempfile
from pathlib import Path

HOME = Path.home()
ROOTS = [HOME / ".local/share/icons", HOME / ".icons", Path("/usr/share/icons"), Path("/usr/local/share/icons")]
DEST_ROOT = HOME / ".local/share/icons"
COLORS = HOME / ".config/quickshell/theme/colors.json"
ENABLED = HOME / ".config/hyprdeck/dynamic-icon-themes"
CACHE = HOME / ".cache/icons-dynamic"
HEX = re.compile(r"#([0-9a-fA-F]{6}|[0-9a-fA-F]{3})\b")
SKIP_PREFIX = ("Papirus", "hicolor", "default", "locolor")
SAT_MIN, VAL_MIN, SINGLE_SHARE = 0.25, 0.20, 0.75


def find_theme(name):
    for r in ROOTS:
        if (r / name / "index.theme").is_file():
            return r / name
    return None


def candidates():
    seen, out = set(), []
    for r in ROOTS:
        if not r.is_dir():
            continue
        for d in sorted(r.iterdir()):
            n = d.name
            if n in seen or n.startswith(".") or not (d / "index.theme").is_file():
                continue
            if "Directories=" not in (d / "index.theme").read_text(encoding="utf-8", errors="ignore"):
                continue
            seen.add(n)
            out.append(n)
    return out


def hex_to_rgb(h):
    h = h.lstrip("#")
    if len(h) == 3:
        h = "".join(c * 2 for c in h)
    return int(h[0:2], 16) / 255, int(h[2:4], 16) / 255, int(h[4:6], 16) / 255


def svg_files(root, limit=None):
    n = 0
    for dp, _, fs in os.walk(root):
        for f in fs:
            if f.endswith(".svg"):
                p = os.path.join(dp, f)
                if not os.path.islink(p):
                    yield p
                    n += 1
                    if limit and n >= limit:
                        return


def analyze(name):
    """-> {'eligible': bool, 'reason': str, 'hue': float|None}"""
    src = find_theme(name)
    if not src:
        return {"eligible": False, "reason": "not found", "hue": None}
    files = list(svg_files(src))
    if not files:
        return {"eligible": False, "reason": "no SVG icons", "hue": None}
    step = max(1, len(files) // 500)
    bins = [0.0] * 36
    for p in files[::step]:
        try:
            txt = open(p, encoding="utf-8", errors="ignore").read()
        except OSError:
            continue
        for m in HEX.finditer(txt):
            r, g, b = hex_to_rgb(m.group(0))
            h, s, v = colorsys.rgb_to_hsv(r, g, b)
            if s >= SAT_MIN and v >= VAL_MIN:
                bins[int(h * 36) % 36] += s * v
    total = sum(bins)
    if total < 5:
        return {"eligible": False, "reason": "monochrome (nothing to recolor)", "hue": None}
    best, best_i = 0, 0
    for i in range(36):
        w = sum(bins[(i + k) % 36] for k in range(-3, 4))
        if w > best:
            best, best_i = w, i
    share = best / total
    if share < SINGLE_SHARE:
        return {"eligible": False, "reason": "multi-colour (%d%% in main hue)" % int(share * 100), "hue": None}
    # circular weighted mean around best bin
    import math
    sx = sy = 0.0
    for k in range(-3, 4):
        i = (best_i + k) % 36
        a = (i + 0.5) / 36 * 2 * math.pi
        sx += bins[i] * math.cos(a)
        sy += bins[i] * math.sin(a)
    hue = (math.atan2(sy, sx) / (2 * math.pi)) % 1.0
    return {"eligible": True, "reason": "single accent", "hue": hue}


def read_accent():
    try:
        a = json.loads(COLORS.read_text()).get("accent", "")
        if re.fullmatch(r"#[0-9a-fA-F]{6}", a.strip()):
            return a.strip().lower()
    except Exception:
        pass
    sys.exit("no accent in %s" % COLORS)


def recolor_text(txt, delta, acc_s):
    def sub(m):
        r, g, b = hex_to_rgb(m.group(0))
        h, s, v = colorsys.rgb_to_hsv(r, g, b)
        if s < SAT_MIN or v < VAL_MIN:
            return m.group(0)
        h = (h + delta) % 1.0
        r, g, b = colorsys.hsv_to_rgb(h, s, v)
        return "#%02x%02x%02x" % (round(r * 255), round(g * 255), round(b * 255))
    return HEX.sub(sub, txt)


def atomic_write(path, data):
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path))
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write(data)
    os.replace(tmp, path)


def build(name, accent, force=False):
    info = analyze(name)
    if not info["eligible"]:
        print("skip %s: %s" % (name, info["reason"]), file=sys.stderr)
        return False
    CACHE.mkdir(parents=True, exist_ok=True)
    stamp = CACHE / (name + ".accent")
    dest = DEST_ROOT / (name + "-Dynamic")
    if not force and dest.is_dir() and stamp.is_file() and stamp.read_text().strip() == accent:
        return True
    src = find_theme(name)
    r, g, b = hex_to_rgb(accent)
    ah, asat, _ = colorsys.rgb_to_hsv(r, g, b)
    delta = (ah - info["hue"]) % 1.0
    if not dest.is_dir():
        shutil.copytree(src, dest, symlinks=True)
        idx = dest / "index.theme"
        txt = idx.read_text(encoding="utf-8", errors="ignore")
        txt = re.sub(r"(?m)^Name=.*$", "Name=%s-Dynamic" % name, txt, count=1)
        m = re.search(r"(?m)^Inherits=(.*)$", txt)
        if m:
            txt = txt.replace(m.group(0), "Inherits=%s,%s" % (name, m.group(1)), 1)
        else:
            txt = re.sub(r"(?m)^(Name=.*)$", r"\1\nInherits=%s" % name, txt, count=1)
        idx.write_text(txt, encoding="utf-8")
    for p in svg_files(src):
        rel = os.path.relpath(p, src)
        d = dest / rel
        try:
            txt = open(p, encoding="utf-8", errors="ignore").read()
            new = recolor_text(txt, delta, asat)
            if not d.exists() or d.is_symlink() or d.read_text(encoding="utf-8", errors="ignore") != new:
                if d.is_symlink():
                    d.unlink()
                d.parent.mkdir(parents=True, exist_ok=True)
                atomic_write(str(d), new)
        except OSError:
            continue
    subprocess.run(["gtk-update-icon-cache", "-f", "-t", str(dest)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False)
    stamp.write_text(accent)
    print("%s-Dynamic: accent %s" % (name, accent))
    return True


def enabled():
    try:
        return [l.strip() for l in ENABLED.read_text().splitlines() if l.strip()]
    except OSError:
        return []


def save_enabled(lst):
    ENABLED.parent.mkdir(parents=True, exist_ok=True)
    ENABLED.write_text("\n".join(sorted(set(lst))) + ("\n" if lst else ""))


def cmd_list(as_json):
    en = set(enabled())
    rows = []
    for n in candidates():
        if n.endswith("-Dynamic") or n.startswith(SKIP_PREFIX):
            continue
        a = analyze(n)
        rows.append({"name": n, "eligible": a["eligible"], "reason": a["reason"], "enabled": n in en})
    if as_json:
        print(json.dumps(rows))
    else:
        for r in rows:
            print("%-24s %-8s %s" % (r["name"], "ON" if r["enabled"] else ("eligible" if r["eligible"] else "-"), r["reason"]))


def main():
    a = sys.argv[1:]
    if not a:
        print(__doc__); return 1
    cmd = a[0]
    if cmd == "list":
        cmd_list("--json" in a)
    elif cmd == "add" and len(a) > 1:
        name = a[1].removesuffix("-Dynamic")
        if not build(name, read_accent(), force=True):
            return 1
        save_enabled(enabled() + [name])
    elif cmd == "remove" and len(a) > 1:
        name = a[1].removesuffix("-Dynamic")
        save_enabled([x for x in enabled() if x != name])
        shutil.rmtree(DEST_ROOT / (name + "-Dynamic"), ignore_errors=True)
        try: (CACHE / (name + ".accent")).unlink()
        except OSError: pass
    elif cmd == "sync":
        acc = read_accent()
        for n in enabled():
            build(n, acc, force="--force" in a)
    else:
        print(__doc__); return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
