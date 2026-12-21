#!/usr/bin/env python3
"""The folded column out for a look with Settings' "Page makes room for the
sidebar" on: timed frame by frame on heavy pages.

Build first (`./build.sh`), then `python3 Tests/peek_pace.py`. A hidden
probe in a world of its own (split_view.py's harness); Bench "foldframes"
stages its window far off every screen, where it is drawn at the display's
pace and never seen, brings the folded column out and puts it away (View ›
Peek at Sidebar), and times every display frame. The pages are made up
here: one laid out like a code host (a centred grid, a long file list, a
fixed header), one like a video site (a grid of cards that a script lays
out again on every resize), and a plain one.

Per page and way, the medians over the presses: the frames the column moved
on, the gap between two of them (p95 and worst), the sizes WebKit drew the
page at on the way, and when it last drew a new one (ms from the press).
`APP=<path>` times another build; `--json` prints the numbers only; `--off`
times the column coming out over the page, as it does with the switch off;
`--track PATH` writes each frame of one look out and back there.

Checked: the column moves on every frame of its slide (p95 one frame, none
past three but in one press of six), and the page is drawn at no more than
two sizes on the way, the last of them before the column has landed.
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
t = sv.T()
ONLY_JSON = "--json" in sys.argv
# The switch off: the column out over the page as a card, for comparison.
OFF = "--off" in sys.argv
# `--track PATH`: each page's frames of one look out and back written there,
# where the column and the page stood at each (for a chart).
TRACK = sys.argv[sys.argv.index("--track") + 1] if "--track" in sys.argv else None
tracks = {}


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
        at = [ms for ms, w in drawn if abs(w - final) <= 1]
        settled.append(at[-1] if at and abs(drawn[-1][1] - final) <= 1 else -1)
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
        if TRACK:
            b = sv.cmd({"do": "foldframes", "times": 2, "steps": ["peek"], "span": 0.9, "rest": 0.6, "track": True})
            tracks[page] = [{"peeking": p["peeking"], "drawn": p["drawn"],
                             "frames": [{k: f.get(k) for k in ("t", "column", "slot", "page", "pageSize", "pinned")} for f in p["track"]]}
                            for p in b["presses"]]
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
    if TRACK:
        json.dump(tracks, open(TRACK, "w"))
finally:
    if ONLY_JSON:
        print(json.dumps(results))
    t.done(); sv.finish()
sys.exit(1 if t.failed else 0)
