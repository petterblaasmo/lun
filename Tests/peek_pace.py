#!/usr/bin/env python3
"""The folded column out for a look with Settings' "Page makes room for the
sidebar" on: timed frame by frame on heavy pages.

Build first (`./build.sh`), then `python3 Tests/peek_pace.py`. A hidden
probe in a world of its own (split_view.py's harness); Bench "foldframes"
stages its window far off every screen, where it is drawn at the display's
pace and never seen, brings the folded column out and puts it away (View ›
Show Sidebar Briefly), and times every display frame. The pages are made up
here: one laid out like a code host (a centred grid, a long file list, a
fixed header), one like a video site (a grid of cards that a script lays
out again on every resize), and a plain one.

Per page and way, the medians over the presses: the frames the column moved
on, the gap between two of them (p95 and worst), the sizes WebKit drew the
page at on the way, and when it last drew a new one (ms from the press).
Then the page beside the column, frame by frame, on a look out and away and
on four turned back every 130 ms, with the column on the left and the right.
`APP=<path>` times another build; `--json` prints the numbers only; `--off`
times the column coming out over the page, as it does with the switch off;
`--bars` has the scroll bars take room, as they do with a mouse;
`--track PATH` writes each frame of one look out and back there.

Checked: the column moves on every frame of its slide (p95 one frame, none
past three but in one press of six), and the page is drawn at no more than
two sizes on the way, the last of them before the column has landed. And
that the look is one movement (`continuity`): the page's near edge keeps its
distance to the column's, the page as drawn and its old drawing over it fill
the card from edge to edge, so nothing is bare and nothing of the page goes
further in a frame than the card's own edge does, nor turns round.
"""
import json
import os
import statistics
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

if os.environ.get("APP"):
    sv.APP = os.environ["APP"]
sv.use("peek-pace")
if "--bars" in sys.argv:
    # Scroll bars that take room, as with a mouse: for this copy alone.
    _run = sv.subprocess.run
    sv.subprocess.run = lambda args, *a, **k: _run(
        [*args, "--args", "-AppleShowScrollBars", "Always"] if args[0] == "open" else args, *a, **k)
t = sv.T()
ONLY_JSON = "--json" in sys.argv
# The switch off: the column out over the page as a card, for comparison.
OFF = "--off" in sys.argv
# `--track PATH`: each page's frames of one look out and back written there,
# where the column and the page stood at each (for a chart).
TRACK = sys.argv[sys.argv.index("--track") + 1] if "--track" in sys.argv else None
tracks = {}
# How each look held together (continuity).
kept = {}


def code_page():
    rows = "".join(
        f"<div class=row><span class=ic></span><a href='#'>src/module_{i}/file_{i}.swift</a>"
        f"<span class=msg>fix: keep the {i}th thing where it belongs when the window changes</span>"
        f"<span class=when>{i % 30 + 1} days ago</span></div>" for i in range(1500))
    side = "".join(f"<li><a href='#'>topic-{i}</a> <span class=pill>{i}</span></li>" for i in range(200))
    return f"""<!doctype html><title>code</title><style>
body{{margin:0;font:14px -apple-system,sans-serif;background:#fff;color:#1f2328}}
header{{position:sticky;top:0;height:64px;background:#24292f;display:flex;align-items:center;gap:16px;padding:0 24px;color:#fff}}
header nav{{display:flex;gap:12px;flex:1}} header .search{{flex:0 1 320px;height:28px;border-radius:6px;background:#57606a}}
main{{max-width:1280px;margin:0 auto;padding:24px;display:grid;grid-template-columns:minmax(0,1fr) 296px;gap:24px}}
.row{{display:flex;gap:12px;padding:8px 16px;border-top:1px solid #d0d7de;align-items:baseline}}
.row a{{flex:0 0 30%;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}}
.row .msg{{flex:1;color:#59636e;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}}
.ic{{width:16px;height:16px;background:#54aeff;border-radius:3px}}
aside li{{display:flex;justify-content:space-between;padding:4px 0}} .pill{{background:#ddf4ff;border-radius:9px;padding:0 8px}}
</style><header><b>code</b><nav>{''.join(f'<a style=color:#fff>Link {i}</a>' for i in range(8))}</nav><div class=search></div></header>
<main><section>{rows}</section><aside><ul>{side}</ul></aside></main>"""


def video_page():
    cards = "".join(
        f"<div class=card><div class=thumb style='background:hsl({i * 37 % 360},60%,70%)'></div>"
        f"<div class=meta><div class=av></div><div><b>A made-up video number {i} with a long title that wraps</b>"
        f"<p>Channel {i % 17} · {i * 13 % 900}K views</p></div></div></div>" for i in range(240))
    return f"""<!doctype html><title>video</title><style>
body{{margin:0;font:14px -apple-system,sans-serif;background:#0f0f0f;color:#f1f1f1}}
header{{position:fixed;top:0;left:0;right:0;height:56px;background:#0f0f0f;display:flex;align-items:center;justify-content:space-between;padding:0 16px;z-index:2}}
header .search{{width:40%;height:36px;border-radius:18px;border:1px solid #333}}
#grid{{padding:72px 24px;display:grid;grid-template-columns:repeat(var(--n,4),1fr);gap:16px}}
.thumb{{aspect-ratio:16/9;border-radius:12px}} .meta{{display:flex;gap:12px;padding-top:12px}}
.av{{flex:0 0 36px;height:36px;border-radius:50%;background:#555}} p{{color:#aaa;margin:4px 0}}
</style><header><b>video</b><div class=search></div><span>menu</span></header><div id=grid>{cards}</div>
<script>
// As a video site does: the number of columns worked out again on every
// resize, reading the layout back as it goes.
const grid = document.getElementById('grid');
new ResizeObserver(() => {{
  const n = Math.max(1, Math.min(6, Math.floor(grid.clientWidth / 320)));
  grid.style.setProperty('--n', n);
  for (const c of grid.children) c.getBoundingClientRect();
}}).observe(grid);
</script>"""


PAGES = {"/code": code_page().encode(), "/video": video_page().encode(),
         "/plain": b"<!doctype html><title>plain</title><p>plain"}
_get = sv.H.do_GET


def do_GET(self):
    body = PAGES.get(self.path)
    if body is None:
        return _get(self)
    self.send_response(200); self.send_header("Content-Type", "text/html")
    self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)


sv.H.do_GET = do_GET


def continuity(press, right):
    """One look's frames: how far the page's near edge strays from the
    column's; the most that is bare of either drawing, or past the card;
    how much further than the card's near edge the drawing's near edge,
    middle or far edge goes in one frame; and the steps the middle took back.
    In points. Middle and edges are where the page's own are drawn, by
    WebKit's layers, so a page put at its new place at once shows."""
    frames = [f for f in press["track"] if f.get("drawing") and f.get("slot") and f.get("column") is not None]
    if len(frames) < 3:
        return None
    apart, bare, ahead, back = [], 0, 0, 0
    marks = []
    for f in frames:
        near, far = f["slot"][0], f["slot"][0] + f["slot"][2]
        apart.append(f["column"] - far if right else near - f["column"])
        spans = [f["drawing"]] + ([f["old"][:2]] if f.get("old") else [])
        bare = max([bare] + [max(abs(a - near), abs(b - far)) for a, b in spans])
        a, b = f["drawing"]
        marks.append((far if right else near, a, (a + b) / 2, b))
    way = marks[-1][2] - marks[0][2]
    for one, two in zip(marks, marks[1:]):
        edge = abs(two[0] - one[0])
        ahead = max([ahead] + [abs(y - x) - edge for x, y in zip(one[1:], two[1:])])
        if (two[2] - one[2]) * way < 0 and abs(two[2] - one[2]) > 1:
            back += 1
    middle = statistics.median(apart)
    return {"went": round(abs(marks[-1][0] - marks[0][0])), "apart": round(max(abs(a - middle) for a in apart), 1), "bare": round(bare, 1),
            "ahead": round(ahead, 1), "back": back, "old": sum(1 for f in frames if f.get("old")), "frames": len(frames)}


def looks(page, side):
    """A look out and away, and four turned back on the way."""
    ask = {"do": "foldframes", "steps": ["peek"], "track": True}
    whole = sv.cmd({**ask, "times": 2, "span": 0.6, "rest": 0.3})["presses"]
    for _ in range(3):
        turned = sv.cmd({**ask, "times": 4, "span": 0.13, "rest": 0})["presses"]
        # A Mac busy with something else gives too few frames to tell by.
        if all(continuity(p, side == "right") for p in turned):
            break
        time.sleep(1)
    for what, presses in (("whole", whole), ("turned back", turned)):
        for n, press in enumerate(presses):
            c = continuity(press, side == "right")
            say = f"{page}, column {side}, {what} {n + 1}, {'out' if press['peeking'] else 'away'}"
            if not ONLY_JSON:
                print("  ", say, c)
            kept.setdefault(page, {}).setdefault(side, []).append({"look": what, "out": press["peeking"], **(c or {})})
            t.ok(f"{say}: one movement",
                 c is not None and c["apart"] <= 1.5 and c["bare"] <= 1.5 and c["ahead"] <= 1.5
                 and c["old"] > 0 and (what != "whole" or c["back"] == 0 and c["went"] > 200), c)
    time.sleep(0.6)
    return whole


def med(xs):
    return statistics.median(xs) if xs else 0


def summary(presses, final, hz):
    """The medians of `presses` (one way): `final` is the page's width at
    the end of that way."""
    out = {"presses": len(presses)}
    out["moved"] = med([p["moved"] for p in presses])
    out["p95"] = med([p["p95"] for p in presses])
    out["worst"] = max(p["worst"] for p in presses)
    out["firstMove"] = med([p["firstMs"] for p in presses])
    out["lastMove"] = med([p["lastMs"] for p in presses])
    # Display frames the column skipped between its first move and its last.
    out["missed"] = med([max(0, round((p["lastMs"] - p["firstMs"]) / (1000 / hz)) + 1 - p["moved"]) for p in presses])
    out["longestPass"] = max(p["longestPass"] for p in presses)
    sizes, settled = [], []
    for p in presses:
        drawn = p.get("drawn", [])
        # The sizes drawn after the press, the one it started at left out.
        sizes.append(max(0, len(drawn) - 1))
        # Short of the page by a scroll bar that takes room.
        short = 18 if "--bars" in sys.argv else 1
        at = [ms for ms, w in drawn if abs(w - final) <= short]
        settled.append(at[-1] if at and abs(drawn[-1][1] - final) <= short else -1)
    out["sizes"] = med(sizes)
    out["finalMs"] = med(settled)
    out["busyMs"] = med([p["busyMs"] for p in presses])
    return out


results = {}
try:
    sv.setup(sidebar=True)
    import subprocess
    subprocess.run(["defaults", "write", sv.SUITE, "layout.cards", "-bool", "true"])
    subprocess.run(["defaults", "write", sv.SUITE, "sidebar.makesRoom", "-bool", "false" if OFF else "true"])
    os.makedirs(sv.SUPPORT, exist_ok=True)
    tabs = [{"url": f"{sv.BASE}/tab-{i}", "title": f"tab {i}"} for i in range(10)]
    tabs += [{"url": f"{sv.BASE}/{p}", "title": p} for p in ("plain", "code", "video")]
    json.dump({"tabs": tabs, "active": len(tabs) - 1}, open(f"{sv.SUPPORT}/session.json", "w"))
    sv.launch()
    sv.cmd({"do": "resize", "width": 1280, "height": 820, "steps": 1})
    time.sleep(2)
    sv.cmd({"do": "foldframes", "times": 3, "rest": 0.8})  # staged, warmed up, and folded
    ids = {x["url"]: x["id"] for x in sv.sp("state")["tabs"]}
    for page in ("plain", "code", "video"):
        sv.cmd({"do": "select", "id": ids[f"{sv.BASE}/{page}"]})
        time.sleep(1.5)
        a = sv.cmd({"do": "foldframes", "times": 12, "steps": ["peek"], "span": 0.9, "rest": 0.6})
        presses = a["presses"]
        frame = 1000 / (a["hz"] or 60)
        out = [p for p in presses if p["peeking"]]
        back = [p for p in presses if not p["peeking"]]
        wide = max(w for p in presses for w in p["pageWidths"])
        narrow = min(w for p in presses for w in p["pageWidths"])
        results[page] = {"hz": a["hz"], "out": summary(out, narrow, a["hz"] or 60), "away": summary(back, wide, a["hz"] or 60),
                         "widths": [wide, narrow]}
        if not ONLY_JSON:
            print(page, json.dumps(results[page]))
        whole = [] if OFF else looks(page, "left")
        if TRACK:
            tracks[page] = [{"peeking": p["peeking"], "drawn": p["drawn"],
                             "frames": [{k: f.get(k) for k in ("t", "column", "slot", "drawing", "old", "page", "pageSize")} for f in p["track"]]}
                            for p in whole]
        t.ok(f"{page}: staged off every screen", a["frame"][0] <= -10000, a["frame"])
        worst = sorted(p["worst"] for p in presses)
        t.ok(f"{page}: no gap past three frames, but in one press", worst[-2] <= 3 * frame + 1, (worst, frame))
        for way in ("out", "away"):
            r = results[page][way]
            t.ok(f"{page}, {way}: one frame between the column's frames", r["p95"] <= frame + 1, r["p95"])
            t.ok(f"{page}, {way}: two sizes drawn on the way at most", r["sizes"] <= 2, r["sizes"])
            t.ok(f"{page}, {way}: its last size drawn before the column landed",
                 0 <= r["finalMs"] <= r["lastMove"] + frame, (r["finalMs"], r["lastMove"]))
    sv.quit()
    if not OFF:
        # The column on the right: the page's far edge is the one that goes.
        subprocess.run(["defaults", "write", sv.SUITE, "sidebar.position", "-string", "right"])
        sv.launch()
        sv.cmd({"do": "resize", "width": 1280, "height": 820, "steps": 1})
        time.sleep(1.5)
        sv.cmd({"do": "foldframes", "times": 1, "rest": 0.8})
        if not sv.cmd({"do": "probe"})["folded"]:
            sv.cmd({"do": "foldframes", "times": 1, "rest": 0.8})
        ids = {x["url"]: x["id"] for x in sv.sp("state")["tabs"]}
        for page in ("code", "video"):
            sv.cmd({"do": "select", "id": ids[f"{sv.BASE}/{page}"]})
            time.sleep(1.5)
            looks(page, "right")
        sv.quit()
    if TRACK:
        json.dump(tracks, open(TRACK, "w"))
finally:
    if ONLY_JSON:
        print(json.dumps({**results, "continuity": kept}))
    t.done(); sv.finish()
sys.exit(1 if t.failed else 0)
