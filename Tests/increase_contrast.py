#!/usr/bin/env python3
"""The Mac's Increase Contrast past the tabs' titles (Contrast, in
Design.swift), turned on and off again under a window already drawn, in a
hidden probe.

Build first (`./build.sh`), then `python3 Tests/increase_contrast.py
[SHOTS_DIR]` (needs Pillow and numpy). split_view.py's harness in a world of
its own: started hidden, nothing shown, everything removed afterwards. The
Mac's own setting is never touched: the bench's `ui` with "contrast" turns
it for the probe's process alone, by the way System Settings' switch comes
in (Contrast.pretend).

Two things are pictured, light and dark: the column beside a page, and a
section of Settings. Each three times: off, on, and off again. Checked:

- the third is the first, pixel for pixel: nothing stays as it was on;
- on, the lines between Settings' rows are 3:1 against what they lie on,
  where they were under 2:1;
- on, words a step back (the titles of tabs at rest, the line under a
  setting's name) stand off their ground at least a quarter more;
- on, a switch turned off is 3:1 against its row, and its knob against it;
- on, a line runs round Settings' page, as round a web page, and round the
  tab in front where the column has no grey to lift it from.

With SHOTS_DIR the pictures are kept there.
"""
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

try:
    import numpy as np
    from PIL import Image
except ImportError:
    sys.exit("increase_contrast needs Pillow and numpy (python3 -m pip install pillow numpy)")

sv.use("increase-contrast")
t = sv.T()
KEEP = len(sys.argv) > 1
OUT = Path(sys.argv[1] if KEEP else Path(sv.SUPPORT) / "pictures").resolve()

# Settings' sections, in the order they are looked through for a switch.
SECTIONS = ["general", "appearance", "tabs", "browsing", "privacy"]


# --- reading a picture

def luminance(a):
    c = a / 255.0
    c = np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)
    return c @ np.array([0.2126, 0.7152, 0.0722])


def ratio(a, b):
    """WCAG's contrast of two luminances."""
    return (np.maximum(a, b) + 0.05) / (np.minimum(a, b) + 0.05)


def flat(a, x0, x1):
    """Which rows of pixels are one colour all the way from x0 to x1."""
    strip = a[:, x0:x1]
    return (strip.max(axis=1) - strip.min(axis=1)).max(axis=1) <= 2


def rules(a, x0, x1, scale):
    """The lines a point thick or less that run from x0 to x1, as rows of
    pixels: one colour, with one other colour both over and under it."""
    level = flat(a, x0, x1)
    colour = a[:, (x0 + x1) // 2]
    near = lambda p, q: abs(p - q).max() <= 2
    found = []
    for y in range(2, len(a) - 4):
        for thick in range(1, max(1, round(scale)) + 1):
            over, under = y - 1, y + thick
            if level[over:under + 1].all() and near(colour[over], colour[under]) \
                    and all(near(colour[k], colour[y]) for k in range(y, under)) and not near(colour[y], colour[over]):
                found.append(y)
    return found


def words(a, l, x0, x1, y0, y1, scale):
    """The lines of words from x0 to x1 and y0 to y1, as rows of pixels: the
    runs that aren't one colour, a small letter's height or more."""
    level = flat(a, x0, x1)
    found, start = [], None
    for y in range(y0, y1 + 1):
        busy = y < y1 and not level[y]
        if busy and start is None: start = y
        if not busy and start is not None:
            if y - start >= 5 * scale: found.append((start, y))
            start = None
    return found


def strength(l, x0, x1, band):
    """How far the strongest pixel in a line of words is from its ground."""
    part = l[band[0]:band[1], x0:x1]
    ground = np.median(part)
    return float(ratio(part, ground).max())


# --- taking one

def picture(name):
    path = OUT / f"{name}.png"
    a = sv.cmd({"do": "picture", "path": str(path)})
    return np.asarray(Image.open(path).convert("RGB"), dtype=np.int16), a["pixels"][0] / a["points"][0]


def settled(name, like=None):
    """A picture once two in a row are the same, or once it is `like`."""
    last, scale = picture(name)
    for _ in range(8):
        if like is not None and np.array_equal(last, like): break
        time.sleep(0.4)
        now, scale = picture(name)
        if like is None and np.array_equal(now, last): break
        last = now
    return last, scale


def three(name):
    """Off, on, and off again."""
    contrast(False)
    off, scale = settled(f"{name}-1-off")
    contrast(True)
    on, _ = settled(f"{name}-2-on")
    contrast(False)
    again, _ = settled(f"{name}-3-off-again", like=off)
    differ = int((off != again).any(axis=2).sum()) if off.shape == again.shape else -1
    t.ok(f"{name}: off again, every pixel as it was", differ == 0, f"{differ} pixels differ")
    t.ok(f"{name}: on, it isn't the same picture", off.shape == on.shape and (off != on).any())
    return off, on, scale


def contrast(on):
    sv.cmd({"do": "ui", "contrast": on}); time.sleep(0.6)


def quieter(name, off, on, x0, x1, y0, y1, scale, least):
    """The words a step back in `off`, by their contrast, and theirs `on`."""
    was, now = luminance(off), luminance(on)
    seen = [(b, strength(was, x0, x1, b), strength(now, x0, x1, b)) for b in words(off, was, x0, x1, y0, y1, scale)]
    quiet = [(b, round(p, 2), round(q, 2)) for b, p, q in seen if 3 < p < 9.5]
    t.ok(f"{name}: words a step back are found", len(quiet) >= least, seen)
    t.ok(f"{name}: …and stand off a quarter more", quiet and all(q >= p * 1.25 for _, p, q in quiet), quiet)


def find_switch():
    """The first switch turned off, in pixels, in a section where two lines
    or more run between the rows: where VoiceOver finds it."""
    seen = []
    for section in SECTIONS:
        sv.cmd({"do": "ui", "show": f"search://settings/{section}"}); time.sleep(0.8)
        now, scale = settled("switch"); (OUT / "switch.png").unlink()
        for one in sv.cmd({"do": "spoken"})["heard"]:
            # What takes the press is 6 points wider than the switch all round.
            if one["subrole"] != "AXToggle" or one["value"] != "Off" or not one["enabled"] or not one["frame"]: continue
            x, y, wide, high = one["frame"]
            box = [int(v * scale) for v in (x + 6, y + 6, x + wide - 6, y + high - 6)]
            if box[3] > len(now): continue
            lines = len(rules(now, *beside(box, scale), scale))
            seen.append((section, one["label"], one["frame"], lines))
            if lines >= 2: return f"{section}: {one['label']}", box, seen
    return None, None, seen


def beside(box, scale):
    """Between a row's name and its switch, where only what runs the row's
    whole width is."""
    return int(box[0] - 160 * scale), int(box[0] - 40 * scale)


def front(name):
    """How tall the edge at the left of the tab in front is, in points, in
    the column on its own, which is white: off, then on."""
    tall = []
    for on in (False, True):
        contrast(on)
        path = OUT / f"{name}-{'on' if on else 'off'}.png"
        sv.cmd({"do": "column", "path": str(path), "height": 600})
        image = Image.open(path).convert("RGB")
        scale = image.height / 600
        l = luminance(np.asarray(image, dtype=np.int16))
        # From 4 to 12 points in: a row starts at 8, its icon at 15 or more.
        part = l[:, int(4 * scale):int(12 * scale)]
        tall.append(int((ratio(part, l[2, 2]).max(axis=1) >= 2.9).sum() / scale))
    contrast(False)
    return tall


def main():
    try:
        sv.setup(sidebar=True); sv.launch()
        # After setup, which clears the world the pictures are kept in.
        OUT.mkdir(parents=True, exist_ok=True)
        sv.page("one"); sv.page("two"); sv.page("three")
        time.sleep(1)
        pane = sv.sp("state")["paneFrames"][0]
        for look in ["light", "dark"]:
            sv.cmd({"do": "ui", "look": look}); time.sleep(1)
            off, on, scale = three(f"column-{look}")
            # The titles alone, between a row's icon and its cross.
            quieter(f"column-{look}", off, on, int(44 * scale), int((pane["x"] - 44) * scale),
                    int(60 * scale), int((pane["y"] + pane["height"] - 60) * scale), scale, 2)
            tall = front(f"front-{look}")
            t.ok(f"column-{look}: on white, the tab in front has an edge of its own only then", tall[0] == 0 and 24 <= tall[1] <= 34, tall)

        sv.cmd({"do": "ui", "look": "light", "settings": True}); time.sleep(1)
        id, box, seen = find_switch()
        t.ok("Settings: a switch is found on the screen", box is not None, seen)
        for look in ["light", "dark"] if box else []:
            sv.cmd({"do": "ui", "look": look}); time.sleep(1)
            off, on, scale = three(f"settings-{look}")
            was, now = luminance(off), luminance(on)
            left, top, right, bottom = box
            x0, x1 = beside(box, scale)
            lines = rules(off, x0, x1, scale)
            mid = (x0 + x1) // 2
            pairs = [(y, round(float(ratio(was[y, mid], was[y - 1, mid])), 2), round(float(ratio(now[y, mid], now[y - 1, mid])), 2)) for y in lines]
            t.ok(f"settings-{look}: lines between the rows are found", len(pairs) >= 2, pairs)
            # 2.9: the window's own colours, to eight bits.
            t.ok(f"settings-{look}: …under 2:1 off, 3:1 on", pairs and all(p < 2 and q >= 2.9 for _, p, q in pairs), pairs)

            # The words are from the card's left edge, past a row's icon, to
            # well before its switch; the edge is where the ground just
            # under a line, over any word, stops.
            if lines:
                y, edge = lines[0] + round(scale) + 2, mid
                while edge > 0 and abs(off[y, edge] - off[y, mid]).max() <= 2: edge -= 1
                quieter(f"settings-{look}", off, on, int(edge + 42 * scale), x1, int(40 * scale), off.shape[0] - int(20 * scale), scale, 2)

            # The page's left edge, over the window's grey beside it, half
            # way down; and its top edge, half way across.
            x, y = round(pane["x"] * scale), round(pane["y"] * scale)
            down, across = y + round(pane["height"] * scale / 2), x + round(pane["width"] * scale / 2)
            edge = [round(float(ratio(now[down, x - 2:x + 3], now[down, x - 6]).max()), 2),
                    round(float(ratio(now[y - 2:y + 3, across], now[y - 6, across]).max()), 2)]
            t.ok(f"settings-{look}: a line runs round the page, 3:1", min(edge) >= 2.9, edge)

            y, wide = (top + bottom) // 2, right - left
            knob, track, row = int(left + wide * 0.28), int(left + wide * 0.75), int(left - 6 * scale)
            marks = {k: (round(float(ratio(l[y, track], l[y, row])), 2), round(float(ratio(l[y, knob], l[y, track])), 2))
                     for k, l in [("off", was), ("on", now)]}
            t.ok(f"settings-{look}: a switch turned off ({id}), 3:1 on its row", marks["off"][0] < 2.5 and marks["on"][0] >= 2.9, marks)
            t.ok(f"settings-{look}: …and its knob on it", marks["on"][1] >= 2.9, marks)
    finally:
        t.done(); sv.finish()
    sys.exit(1 if t.failed else 0)


main()
