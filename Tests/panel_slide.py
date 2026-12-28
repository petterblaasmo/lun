#!/usr/bin/env python3
"""The side panel sliding in and out, the page beside it going along.

Build first (`./build.sh`), then `python3 Tests/panel_slide.py`. A hidden
probe in a world of its own (split_view.py's harness); Bench "foldframes"
stages its window far off every screen and records, at every display frame,
where the page is cut and where the panel's own page is drawn.

Before: the page was at its new width from one frame to the next, and the
panel faded in beside it over a fifth of a second. Now the panel comes from
its edge on ⌘S's motion and the page gives it the room as it comes, both one
motion: the space between them is the card's gap, or the hairline of a page
edge to edge, at every frame. A page that does 120 ms of work on every
resize is laid out at its new size once, after one try a few points off that
tells it is slow, or two: PageRide asks for two late ones, as under ⌘S.
The panel's own page never changes size. Such a page making room for itself shows its own colour
where it hasn't drawn yet, as under ⌘S, so only a quick one is asked to fill
its card all the way.
"""
import os, sys, time, json, threading
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402
import subprocess
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler

sv.use("panel-slide")


class Pages(BaseHTTPRequestHandler):
    def do_GET(self):
        work = 120 if self.path.startswith("/busy") else 0
        rows = "".join(f"<p style='margin:0;padding:8px'>Line {i}</p>" for i in range(80))
        body = (f"<!doctype html><meta charset=utf-8><title>{self.path[1:]}</title>"
                "<script>window.sizes=[innerWidth];addEventListener('resize',()=>{sizes.push(innerWidth);"
                f"const t=performance.now();while(performance.now()-t<{work}){{}}}})</script>"
                "<body style='margin:0;font:16px -apple-system'>"
                "<header style='position:fixed;top:0;left:0;right:0;height:56px;background:#246'></header>"
                f"<main style='margin:70px auto 0;max-width:600px'>{rows}</main>").encode()
        self.send_response(200); self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)

    def log_message(self, *a): pass


server = ThreadingHTTPServer(("127.0.0.1", 0), Pages)
threading.Thread(target=server.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{server.server_port}"
SITE = f"{BASE}/panel"
t = sv.T()


def press(steps, **f):
    return sv.cmd({"do": "foldframes", "times": len(steps), "steps": steps, "site": SITE, "track": True,
                   "span": f.pop("span", 0.7), "rest": 0.6, **f})["presses"]


def edges(frame, right):
    """The page's edge on the panel's side, and the panel's on the page's."""
    slots, panel = frame.get("slots") or [], frame.get("panel")
    if not slots or not panel: return None
    if right: return slots[0][0], panel[0] + panel[2]
    return slots[-1][0] + slots[-1][2], panel[0]


def smooth(name, p, right=False, gap=8, busy=True, opening=True, laid=None):
    """One press: the page's edge and the panel's one motion. laid: the
    heavy page's own word for its widths, where another is the one in front."""
    laid = laid or p["pageWidths"]
    track = p["track"]
    both = [(f["t"], *edges(f, right)) for f in track if edges(f, right)]
    t.ok(f"{name}: page and panel seen as they move", len(both) >= 10, len(both))
    if len(both) < 10: return
    page = [(f["slots"][0][0] if right else f["slots"][-1][0] + f["slots"][-1][2]) for f in track if f.get("slots")]
    widths = sorted(set(page))
    t.ok(f"{name}: the page's edge is carried, not moved in a jump", len(widths) >= 10, widths[:4])
    # Opening on the left, the page's edge goes in; on the right, out.
    way = -1 if opening != right else 1
    back = [(a, b) for a, b in zip(page, page[1:]) if (b - a) * way < -0.6]
    t.ok(f"{name}: one way all the way", not back, back[:4])
    apart = [(at, round(abs(q - e), 1)) for at, e, q in both if abs(abs(q - e) - gap) > 1]
    t.ok(f"{name}: never more than a point apart from the panel", not apart, apart[:6])
    sizes = {tuple(f["panelSize"]) for f in track if f.get("panelSize")}
    t.ok(f"{name}: the panel's own page keeps its size", len(sizes) == 1, sizes)
    if busy: t.ok(f"{name}: the heavy page is laid out once, after a try or two", len(laid) <= 4, laid)
    bare = [(f["t"], f["drawing"], f["slot"]) for f in track if f.get("drawing") and f.get("slot")
            and (f["drawing"][0] > f["slot"][0] + 3 or f["drawing"][1] < f["slot"][0] + f["slot"][2] - 3)]
    if opening or not busy: t.ok(f"{name}: no bare strip in the page's card", len(bare) <= 2, bare[:3])
    print(f"      page's edge {page[0]} to {page[-1]} over {len(widths)} places, first moved at {p['firstMs']} ms, last at {p['lastMs']} ms")


def start(url, **prefs):
    sv.setup(sidebar=prefs.pop("sidebar", True))
    for key, value in prefs.items():
        subprocess.run(["defaults", "write", sv.SUITE, key.replace("_", "."), "-string", value])
    os.makedirs(sv.SUPPORT, exist_ok=True)
    json.dump({"tabs": [{"url": f"{BASE}/{url}", "title": url}, {"url": f"{BASE}/other", "title": "other"}], "active": 0},
              open(f"{sv.SUPPORT}/session.json", "w"))
    sv.launch()
    sv.cmd({"do": "resize", "width": 1280, "height": 760, "steps": 1})
    time.sleep(2)
    # Staged, and once each way for WebKit to have its processes.
    sv.cmd({"do": "foldframes", "times": 2, "steps": ["panel"], "site": SITE, "rest": 1.2})


try:
    start("busy")
    a, b = press(["panel", "panel"])
    smooth("a card, opening", a)
    smooth("a card, closing", b, opening=False)

    # Closed and opened again a tenth of a second on, and the other way.
    a, b = press(["panel+panel", "panel"])
    end = [f for f in a["track"] if f.get("slots")][-1]
    t.ok("opened and closed at once: the page has its room back", abs(sum(end["slots"][-1][::2]) - 1272) <= 1, end["slots"])
    t.ok("…and nothing is left of the panel", not end.get("panel"), end.get("panel"))
    smooth("opened after that", b)
    a, _ = press(["panel+panel", "panel"])
    end = [f for f in a["track"] if f.get("slots")][-1]
    t.ok("closed and opened at once: it is up, a gap from the page", edges(end, False) and abs(edges(end, False)[1] - edges(end, False)[0] - 8) <= 1, end.get("slots"))
    t.ok("…its page the panel's own size", len({tuple(f["panelSize"]) for f in a["track"] if f.get("panelSize")}) == 1)

    # ⌘S while the panel is on its way, then the panel edge to edge.
    a = press(["panel+fold"])[0]
    pairs = [edges(f, False) for f in a["track"] if edges(f, False)]
    # The gap goes from the card's 8 to a hairline on ⌘S's own curve. For the
    # few frames after ⌘S the panel follows the page's edge a frame late: up
    # to 13.5 points measured, never over the page.
    apart = [round(q - e, 1) for e, q in pairs if not 0 <= q - e <= 15]
    t.ok("⌘S on the way: the page never runs into the panel or away from it", len(pairs) >= 10 and not apart, apart[:6])
    end = [f for f in a["track"] if f.get("slots")][-1]
    t.ok("…and both rest where they belong", abs(end["slots"][0][0]) <= 1 and abs(edges(end, False)[1] - edges(end, False)[0] - 1) <= 1, end["slots"])
    b, a = press(["panel", "panel"])
    smooth("the sidebar hidden, closing", b, gap=1, opening=False)
    smooth("the sidebar hidden, opening", a, gap=1)
    sv.cmd({"do": "foldframes", "times": 1, "steps": ["fold"]})

    # Another tab in front on the way: a cut to its page, the panel going on.
    a = press(["panel+tab"])[0]
    end = [f for f in a["track"] if f.get("slots")][-1]
    t.ok("another tab on the way: the panel gone, the page as wide as its room", not end.get("panel") and abs(sum(end["slots"][-1][::2]) - 1272) <= 1, (end.get("panel"), end["slots"]))

    # Two pages in Split View: the one beside the panel, the busy one, gives
    # the room.
    tabs = [x["id"] for x in sv.sp("state")["tabs"]]
    sv.sp("pair", id=tabs[1], **{"with": tabs[0]}, side="right"); time.sleep(1)
    laid = []
    for _ in range(2):
        sv.ev(tabs[0], "sizes=[innerWidth]")
        laid.append((press(["panel"])[0], sv.ev(tabs[0], "sizes")))
    (a, there), (b, back) = laid
    t.ok("Split View: two pages", all(len(f["slots"]) == 2 for f in a["track"] if f.get("slots")))
    smooth("Split View, opening", a, laid=there)
    smooth("Split View, closing", b, opening=False, laid=back)

    # Reduce Motion, as it was: the page its room at once, the panel in its
    # place. (That it fades there is SwiftUI's own and not in the layers.)
    a = press(["panel"], reduceMotion=True)[0]
    page = sorted({f["slots"][-1][0] + f["slots"][-1][2] for f in a["track"] if f.get("slots")})
    at = {f["panel"][0] for f in a["track"] if f.get("panel")}
    t.ok("Reduce Motion: the page its room at once", len(page) <= 2, page)
    t.ok("Reduce Motion: the panel in its place from the start", len(at) == 1, at)
    sv.quit()

    start("busy", sidebar_position="right")
    a, b = press(["panel", "panel"])
    smooth("the sidebar on the right, opening", a, right=True)
    smooth("the sidebar on the right, closing", b, right=True, opening=False)
    sv.quit()

    start("quick", sidebar=False)
    a, b = press(["panel", "panel"])
    smooth("tabs across the top, a quick page, opening", a, busy=False)
    smooth("tabs across the top, a quick page, closing", b, busy=False, opening=False)
    t.ok("…laid out as it goes", len(a["pageWidths"]) >= 5, a["pageWidths"])
finally:
    t.done(); sv.finish()
sys.exit(1 if t.failed else 0)
