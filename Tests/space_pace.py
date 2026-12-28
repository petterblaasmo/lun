#!/usr/bin/env python3
"""A space swipe and a column scroll, every display frame timed (idea 1051).

Build first (`./build.sh`), then `python3 Tests/space_pace.py [rounds]`. A
hidden probe starts with 3 spaces of 60 tabs, 12 of the first pinned, the
tabs down the side; Bench "paceframes" stages its window far off every
screen (FoldFrames.stage), so it draws at the display's pace and nothing
shows, then swipes from space to space over the column, scrolls the column
with a trackpad stroke and its glide, and with a mouse's notches.

Prints one JSON line of medians for each: the gaps between frames (p95,
max; late: over 13 ms), the main thread's busy time and its longest pass,
the CPU used and the rows built. At 120 Hz a frame is 8.3 ms. The display
sets the pace, not the app: a ProMotion display can run at 60 Hz for a
whole run (gapMedian 16.7), and every other frame then reads as late
whatever the app does; such a run says nothing about the app.

`python3 Tests/space_pace.py --animated [rounds]` times something else: a
space swipe, ⌘S and a Split View made and undone, over a page that stands
still and over one full of transform and scroll-driven animations, in turns.
WebKit runs those in the app's own layers since Safari 27.3, so run it on
27.2 and on 27.3 and compare how far apart the two pages are on each.
"""
import json
import os
import statistics
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("space-pace")
ROUNDS = next((int(a) for a in sys.argv[1:] if a.isdigit()), 6)
IDS = [sv.FIRST_SPACE.upper(), "5E4C0000-0000-4000-8000-0000000010B2", "5E4C0000-0000-4000-8000-0000000010B3"]
KEYS = ("gapMedian", "gapP95", "gapMax", "late", "busyMs", "longestPass", "cpuMs", "rows")


def world():
    os.makedirs(sv.SUPPORT, exist_ok=True)
    json.dump([{"id": i, "name": f"S{n}", "colour": n + 2, "sharesSignIns": True} for n, i in enumerate(IDS)],
              open(f"{sv.SUPPORT}/spaces.json", "w"))
    for n, i in enumerate(IDS):
        tabs = [{"url": f"{sv.BASE}/s{n}-{k}", "title": f"space {n} tab {k} with a longer title"} for k in range(60)]
        json.dump({"tabs": tabs, "active": 30},
                  open(f"{sv.SUPPORT}/" + ("session.json" if n == 0 else f"session-{i}.json"), "w"))


# 150 boxes that move, turn and fade by themselves, 90 rows driven by the
# scroll, and the page scrolling all the while.
ANIMATED = """<!doctype html><title>animated</title><style>
body{margin:0;background:#fff} div{width:60px;height:40px;margin:4px;border-radius:8px;float:left;background:linear-gradient(#58f,#8cf)}
.a{animation:a 1.7s linear infinite alternate} .b{animation:b 2.3s ease-in-out infinite} .c{animation:c 1.1s linear infinite alternate}
.s{float:none;clear:both;width:auto;background:#fb8;animation:s linear both;animation-timeline:view()}
@keyframes a{to{transform:translate(40px,12px) scale(1.15)}} @keyframes b{to{transform:rotate(360deg)}} @keyframes c{to{opacity:.2;transform:scale(.8)}}
@keyframes s{from{transform:translateX(-40%) scale(.7);opacity:.2}to{transform:none;opacity:1}}</style><script>
for (var n = 0; n < 240; n++) document.write('<div class=' + (n < 150 ? 'abc'[n % 3] : 's') + '></div>');
var down = 2; (function go() { scrollBy(0, down); if (scrollY <= 0 || scrollY + innerHeight >= document.body.scrollHeight - 1) down = scrollY <= 0 ? 2 : -2; requestAnimationFrame(go); })();
</script>"""


def animated():
    """Each motion over each page: a table, and the numbers as a line of JSON."""
    from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
    import threading

    class Pages(BaseHTTPRequestHandler):
        def do_GET(self):
            body = (ANIMATED if self.path == "/animated" else "<!doctype html><title>still</title><p>still").encode()
            self.send_response(200); self.send_header("Content-Type", "text/html"); self.send_header("Content-Length", str(len(body)))
            self.end_headers(); self.wfile.write(body)
        def log_message(self, *a): pass
    server = ThreadingHTTPServer(("127.0.0.1", 0), Pages); threading.Thread(target=server.serve_forever, daemon=True).start()
    swipe = lambda dx: sv.cmd({"do": "paceframes", "kind": "swipe", "tail": 1.2, "dx": dx})
    runs = {}
    for turn, look in enumerate(["warm", "still", "animated", "animated", "still"]):
        for dx in (-240, 240):  # the page in front of both spaces
            sv.cmd({"do": "go", "id": sv.sp("state")["activeID"], "url": f"http://127.0.0.1:{server.server_port}/{look}"}); time.sleep(1)
            swipe(dx); time.sleep(0.4)
        front, beside = sv.sp("state")["activeID"], sv.sp("state")["tabs"][0]["id"]
        going = sv.ev(front, "document.getAnimations().filter(a => a.playState === 'running').length")
        if (look == "animated") != (going > 100): raise RuntimeError(f"{going} animations run on the {look} page")
        for r in range(2 if look == "warm" else ROUNDS):
            took = {"swipe": swipe(-240 if r % 2 == 0 else 240)}; time.sleep(0.3)
            press = sv.cmd({"do": "foldframes", "times": 2})["presses"]
            took["fold"] = {"gapP95": max(p["tickP95"] for p in press), "gapMax": max(p["tickWorst"] for p in press),
                            **{k: sum(p[k] for p in press) / 2 for k in ("busyMs", "cpuMs")}, "longestPass": max(p["longestPass"] for p in press)}
            if r % 2 == 0: swipe(240); time.sleep(0.3)  # back where the pair is made
            pair = {"do": "split", "action": "pair", "id": beside, "with": front, "side": "right"}
            for name, inner in (("split", pair), ("apart", {"do": "split", "action": "detach", "id": beside})):
                took[name] = sv.cmd({"do": "paceframes", "kind": "do", "inner": inner, "tail": 0.6}); time.sleep(0.3)
            sv.sp("select", id=front); time.sleep(0.3)
            if look != "warm":
                for name, a in took.items(): runs.setdefault(name, {}).setdefault(look, []).append(a)
    keys = ("gapP95", "gapMax", "busyMs", "longestPass", "cpuMs")
    out = {name: {look: {k: med(rs, k) for k in keys} for look, rs in looks.items()} for name, looks in runs.items()}
    print(f"{'ms, still / animated':22}" + "".join(f"{k:>16}" for k in keys))
    for name, looks in out.items():
        print(f"{name:22}" + "".join(f"{looks['still'][k]:>8} /{looks['animated'][k]:>6}" for k in keys))
    print(json.dumps(out))


def med(rs, k): return round(statistics.median(r[k] for r in rs), 1)


try:
    sv.setup(sidebar=True, spaces=True, **({"splitView": True} if "--animated" in sys.argv else {}))
    world()
    sv.launch()
    sv.cmd({"do": "resize", "width": 1280, "height": 820, "steps": 1})
    time.sleep(2)
    if "--animated" in sys.argv:
        animated()
        sys.exit()
    tabs = sv.sp("state")["tabs"]
    for x in tabs[:12]:
        sv.cmd({"do": "pin", "id": x["id"]})
    time.sleep(1.5)
    out = {"pins": sum(1 for x in sv.sp("state")["tabs"] if x.get("staysReason") == "pinned"), "tabs": len(tabs)}
    # Warmed up: the first swipes build what every later one reuses.
    for dx in (-240, 240):
        sv.cmd({"do": "paceframes", "kind": "swipe", "tail": 1.2, "dx": dx}); time.sleep(0.5)
    swipes, strokes, notches = [], [], []
    for r in range(ROUNDS):
        a = sv.cmd({"do": "paceframes", "kind": "swipe", "tail": 1.2, "dx": -240 if r % 2 == 0 else 240})
        if not a["landed"]:
            raise RuntimeError(f"a swipe didn't land: {a}")
        swipes.append(a); time.sleep(0.4)
    for r in range(ROUNDS):
        strokes.append(sv.cmd({"do": "paceframes", "kind": "scroll", "dy": -14 if r % 2 == 0 else 14, "steps": 40, "glide": 50}))
        time.sleep(0.4)
    for r in range(ROUNDS):
        notches.append(sv.cmd({"do": "paceframes", "kind": "scroll", "wheel": True, "dy": -40 if r % 2 == 0 else 40,
                               "steps": 30, "every": 1 / 60}))
        time.sleep(0.4)
    for name, rs in (("swipe", swipes), ("scroll", strokes), ("wheel", notches)):
        out[name] = {k: med(rs, k) for k in KEYS}
    out["hz"] = swipes[0]["hz"]
    # Each stroke moved the column, there and back.
    out["scrolled"] = [round(a["offsetTo"] - a["offsetFrom"]) for a in strokes]
    print(json.dumps(out))
finally:
    sv.finish()
