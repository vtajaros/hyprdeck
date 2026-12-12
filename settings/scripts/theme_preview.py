#!/usr/bin/env python3
"""Theme preview helper (stdlib only).

  theme_preview.py icons  <theme>   -> JSON [{name, path}]
  theme_preview.py cursor <theme> [size] -> JSON [{name, path}]  (PNG renders)
"""
import json, os, struct, sys, zlib, configparser

HOME = os.path.expanduser("~")
ICON_ROOTS = [HOME + "/.local/share/icons", HOME + "/.icons", "/usr/share/icons", "/usr/local/share/icons"]
SAMPLE_ICONS = ["folder", "user-home", "text-x-generic", "image-x-generic", "audio-x-generic",
                "utilities-terminal", "web-browser", "preferences-system"]
SAMPLE_CURSORS = [("Default", ["left_ptr", "default", "arrow"]),
                  ("Link", ["pointer", "hand2", "hand1", "pointing_hand"]),
                  ("Text", ["text", "xterm", "ibeam"]),
                  ("Help", ["help", "question_arrow", "whats_this"]),
                  ("Busy", ["progress", "left_ptr_watch", "wait", "watch"]),
                  ("Blocked", ["not-allowed", "crossed_circle", "forbidden", "circle"]),
                  ("Move", ["move", "all-scroll", "fleur", "size_all"]),
                  ("Resize", ["ew-resize", "sb_h_double_arrow", "h_double_arrow", "size_hor"])]


def theme_dirs(theme):
    return [os.path.join(r, theme) for r in ICON_ROOTS if os.path.isdir(os.path.join(r, theme))]


def chain(theme, seen=None):
    seen = seen if seen is not None else []
    if theme in seen:
        return seen
    seen.append(theme)
    for d in theme_dirs(theme):
        for fn in ("index.theme", "cursor.theme"):
            p = os.path.join(d, fn)
            if os.path.isfile(p):
                cp = configparser.RawConfigParser(strict=False)
                try:
                    cp.read(p, encoding="utf-8")
                    inh = cp.get("Icon Theme", "Inherits", fallback="")
                except Exception:
                    inh = ""
                for t in [x.strip() for x in inh.split(",") if x.strip()]:
                    chain(t, seen)
    return seen


def size_key(s):
    import re
    if s == "scalable":
        return 1
    m = re.match(r"(\d+)", s)
    n = int(m.group(1)) if m else 9999
    return abs(n - 48) + 2


def find_icon(theme_chain, name):
    for t in theme_chain + ["hicolor"]:
        for d in theme_dirs(t):
            try:
                subs = sorted(os.listdir(d), key=size_key)
            except OSError:
                continue
            for a in subs:
                ad = os.path.join(d, a)
                if not os.path.isdir(ad):
                    continue
                try:
                    bs = sorted(os.listdir(ad), key=size_key)
                except OSError:
                    continue
                for b in bs:
                    if "symbolic" in a or "symbolic" in b:
                        continue
                    for ext in ("svg", "png"):
                        p = os.path.join(ad, b, name + "." + ext)
                        if os.path.exists(p):
                            return os.path.realpath(p)
    return None


def cmd_icons(theme):
    ch = chain(theme)
    out = []
    for n in SAMPLE_ICONS:
        p = find_icon(ch, n)
        if p:
            out.append({"name": n, "path": p})
    print(json.dumps(out))


def find_cursor_file(ch, names):
    for t in ch:
        for d in theme_dirs(t):
            for n in names:
                p = os.path.join(d, "cursors", n)
                if os.path.exists(p):
                    return os.path.realpath(p)
    return None


def read_xcursor(path, want):
    with open(path, "rb") as f:
        data = f.read()
    if data[:4] != b"Xcur":
        return None
    _, _, ntoc = struct.unpack_from("<III", data, 4)
    best = None
    for i in range(ntoc):
        typ, sub, pos = struct.unpack_from("<III", data, 16 + i * 12)
        if typ != 0xFFFD0002:
            continue
        score = abs(sub - want)
        if best is None or score < best[0]:
            best = (score, pos)  # first frame at best nominal size
    if best is None:
        return None
    pos = best[1]
    _, _, _, _, w, h, xh, yh, _ = struct.unpack_from("<IIIIIIIII", data, pos)
    px = struct.unpack_from("<%dI" % (w * h), data, pos + 36)
    return w, h, px


def write_png(path, w, h, px):
    raw = bytearray()
    for y in range(h):
        raw.append(0)
        for x in range(w):
            v = px[y * w + x]
            a, r, g, b = v >> 24, (v >> 16) & 255, (v >> 8) & 255, v & 255
            if 0 < a < 255:
                r, g, b = min(255, r * 255 // a), min(255, g * 255 // a), min(255, b * 255 // a)
            raw += bytes((r, g, b, a))

    def chunk(t, d):
        c = struct.pack(">I", len(d)) + t + d
        return c + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)) \
        + chunk(b"IDAT", zlib.compress(bytes(raw), 6)) + chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(png)


def cmd_cursor(theme, size):
    ch = chain(theme)
    cache = os.path.join(os.environ.get("XDG_CACHE_HOME", HOME + "/.cache"), "hyprdeck", "cursor-preview", theme, str(size))
    os.makedirs(cache, exist_ok=True)
    out = []
    for label, names in SAMPLE_CURSORS:
        src = find_cursor_file(ch, names)
        if not src:
            continue
        try:
            img = read_xcursor(src, size)
            if not img:
                continue
            dst = os.path.join(cache, label.lower() + ".png")
            write_png(dst, *img)
            out.append({"name": label, "path": dst})
        except Exception:
            continue
    print(json.dumps(out))


if __name__ == "__main__":
    try:
        if sys.argv[1] == "icons":
            cmd_icons(sys.argv[2])
        elif sys.argv[1] == "cursor":
            cmd_cursor(sys.argv[2], int(sys.argv[3]) if len(sys.argv) > 3 else 24)
        else:
            print("[]")
    except Exception:
        print("[]")
