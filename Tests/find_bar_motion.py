#!/usr/bin/env python3
"""⌘F's bar, the accounts under a sign-in box and Apple Passwords' code card
come in and go out (SlidingHost), followed frame by frame in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/find_bar_motion.py`. Bench
"slideframes" stages the window far off every screen, presses the keys on the
app as a whole and says, at every display frame, where the bar is as Core
Animation shows it, how much it shows, what a press on it lands on and who
has the keys. LUN_APP runs another build; `python3 Tests/find_bar_motion.py
FOLDER` also saves the bar coming in and going out, light and dark, a run to
each picture. `--trace` prints every frame.

Before: the bar was there in one frame and gone in the next.
"""
import json
import os
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

if os.environ.get("LUN_APP"):
    sv.APP = os.environ["LUN_APP"]
sv.use("find-motion")
ARGS = [a for a in sys.argv[1:] if not a.startswith("--")]
SHOTS = Path(ARGS[0]).resolve() if ARGS else None
TRACE = "--trace" in sys.argv

ARTICLE = """<!doctype html><meta charset=utf-8><title>Orchids at home</title><style>
:root{color-scheme:light dark}body{margin:0;font:17px/1.6 -apple-system;background:light-dark(#fff,#1c1c1e);color:light-dark(#222,#ddd)}
main{max-width:640px;margin:56px auto;padding:0 32px}h1{font-size:32px;line-height:1.2}</style>
<main><h1>Orchids at home</h1><p>An orchid asks for less than people think: light without sun, a pot that
drains, and water once a week. Most of them die of kindness.</p><p>Put the orchid by a window that faces east.
When the roots are silver it is thirsty, and when they are green it has had enough.</p>
<p>After the flowers fall, cut the stem above the second knot. A new one comes in the spring.</p></main>""".encode()


class Page(BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(ARTICLE)))
        self.end_headers()
        self.wfile.write(ARTICLE)

    def log_message(self, *a): pass


def run(acts, span=0.9, **more):
    """⌘F is pressed twice. The page has it first and WebKit hands it back
    unused, but never in a window that is hidden: there the first is taken to
    be the page's, and the second is Lun's (PressAgain)."""
    acts = [a for act in acts for a in ([act, [act[0] + 1, act[1]]] if act[1] == "find" else [act])]
    return sv.cmd({"do": "slideframes", "acts": acts, "span": span, **more})["frames"]


def show(name, frames):
    if not TRACE: return
    print(f"-- {name}")
    for f in frames:
        print(f"{f['t']:7.1f} ms  y {f.get('offset', '-'):>7}  opacity {f.get('opacity', '-'):>5}  at {f.get('place')}  "
              f"press {f.get('press', '-'):<12} keys {f['keys']:<6} field {f.get('field', '')!r} open {f['finding']}")


def up(frames): return [f for f in frames if f["hosts"] and "offset" in f]


def main():
    t = sv.T()
    server = ThreadingHTTPServer(("127.0.0.1", 0), Page)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    try:
        sv.setup(sidebar=True, splitView=True)
        sv.launch()
        sv.cmd({"do": "resize", "width": 1100, "height": 700, "steps": 1})
        tab = sv.sp("open", url=f"http://127.0.0.1:{server.server_port}/")["resultID"]
        sv.sp("select", id=tab)
        time.sleep(1.5)
        for warm in range(2): run([[0, "find"], [300, "esc"]], reduceMotion=False, lowPower=False)
        if SHOTS: return pictures()

        # In, and a letter typed on the first frame after ⌘F.
        frames = run([[0, "find"], [34, "type:o"]])
        show("⌘F, then a letter 34 ms later", frames)
        seen = up(frames)
        t.ok("in: from 12 over its place, clear", seen[0]["offset"] <= -8 and seen[0]["opacity"] <= 0.4, seen[0])
        t.ok("in: never under its place by more than a hair", max(f["offset"] for f in seen) < 0.2, max(f["offset"] for f in seen))
        t.ok("in: there, whole", seen[-1]["offset"] == 0 and seen[-1]["opacity"] == 1, seen[-1])
        rest = seen[-1]["place"]
        t.ok("in: comes down from above, on the screen too", seen[0]["place"][1] < rest[1], (seen[0]["place"], rest))
        t.ok("the bar has the keys from its first frame", seen[0]["keys"] == "bar", seen[0]["keys"])
        t.ok("the letter typed straight after is in the field", seen[-1]["field"] == "o" and seen[-1]["needle"] == "o", seen[-1])

        # Out: the page has the keys, the bar keeps its words and takes no press.
        frames = run([[0, "esc"]])
        show("Esc", frames)
        going = [f for f in up(frames) if not f["finding"]]
        t.ok("out: seen going", len(going) >= 5, len(going))
        t.ok("out: up and away", going[-1]["offset"] < -5 and going[-1]["opacity"] < 0.3, going[-1])
        t.ok("out: the page has the keys all the way", all(f["keys"] == "page" for f in going), [f["keys"] for f in going])
        t.ok("out: a press goes to the page", all(f["press"] != "bar" for f in going), [f["press"] for f in going])
        t.ok("out: it keeps the word it had", all(f["field"] == "o" for f in going), [f["field"] for f in going])
        t.ok("out: accessibility doesn't find it", all(f["unheard"] for f in going))
        gone = next((f["t"] for f in frames if f["t"] > going[0]["t"] and not f["hosts"]), None)
        t.ok("out: gone within a fifth of a second", gone is not None and gone - going[0]["t"] < 200, gone)
        t.ok("out: the next search starts empty", frames[-1]["needle"] == "", frames[-1]["needle"])

        # Letters typed during the fade are the page's.
        run([[0, "find"], [100, "type:orchid"]])
        frames = run([[0, "esc"], [50, "type:x"]])
        t.ok("a letter typed as it fades isn't the bar's", frames[-1]["needle"] == "" and all(f.get("field", "orchid") == "orchid" for f in up(frames)), frames[-1])

        # ⌘F, Esc, ⌘F: it turns round from where it is.
        frames = run([[0, "find"], [120, "esc"], [190, "find"], [230, "type:y"]], span=1.2)
        show("⌘F, Esc at 120 ms, ⌘F at 190 ms", frames)
        seen = up(frames)
        first = frames.index(seen[0])
        t.ok("fast: one bar, never away in between", all(f["hosts"] == 1 for f in frames[first:]), [f["hosts"] for f in frames[first:]])
        steps = [abs(b["offset"] - a["offset"]) for a, b in zip(seen, seen[1:])]
        jumps = [abs(b["opacity"] - a["opacity"]) for a, b in zip(seen, seen[1:])]
        t.ok("fast: no jump from one frame to the next", max(steps) < 4 and max(jumps) < 0.45, (max(steps), max(jumps)))
        t.ok("fast: it had started out", min(f["opacity"] for f in seen if 130 < f["t"] < 260) < 0.9, [f["opacity"] for f in seen])
        t.ok("fast: there at the end, whole, with the keys", seen[-1]["offset"] == 0 and seen[-1]["opacity"] == 1 and seen[-1]["keys"] == "bar"
             and seen[-1]["press"] == "bar" and seen[-1]["field"] == "y", seen[-1])

        # The window resized as it comes in: over the page's corner all the way.
        run([[0, "esc"]])
        frames = run([[0, "find"], [80, "resize:-200"]])
        show("⌘F, the window 200 narrower at 80 ms", frames)
        seen = up(frames)
        right = [f["place"][0] + f["place"][2] for f in seen]
        t.ok("resized on the way: moved with the page's corner, once", abs((right[0] - right[-1]) - 200) < 1 and len({round(r) for r in right}) == 2, sorted({round(r) for r in right}))
        t.ok("resized on the way: the slide goes on", seen[-1]["offset"] == 0 and any(f["offset"] < -0.5 for f in seen if f["place"][0] < seen[0]["place"][0] - 100), seen[-1])
        run([[0, "resize:200"], [50, "esc"]])

        # Low Power Mode: a short ease-out. Reduced: at once.
        frames = up(run([[0, "find"]], lowPower=True))
        show("⌘F in Low Power Mode", frames)
        t.ok("Low Power Mode: in place within 0.16 s and a frame or two", next(f["t"] for f in frames if f["opacity"] == 1) - frames[0]["t"] < 200)
        run([[0, "esc"]], lowPower=False)
        for name, how in [("Reduce Motion", {"reduceMotion": True}), ("Reduce animations", {"reduceMotion": False, "instant": True})]:
            frames = run([[0, "find"], [300, "esc"]], **how)
            t.ok(f"{name}: there and gone at once", {(f["offset"], f["opacity"]) for f in up(frames)} == {(0, 1)}, up(frames)[:2])
        run([], instant=False)

        # What hangs from a box: 4 points, .14 s in and .12 s out.
        sv.cmd({"do": "appleoffer", "asks": True})
        for host, show_it, drop in [("AccountHost", "offer", "drop"), ("PairingHost", "pair", "cancel")]:
            frames = run([[0, show_it], [350, drop]], host=host)
            show(host, frames)
            seen = up(frames)
            at_rest = [f for f in seen if 250 < f["t"] < 340]
            t.ok(f"{host}: in from 4 over its place", seen[0]["offset"] <= -2 and seen[0]["opacity"] < 0.5, seen[0])
            t.ok(f"{host}: there, takes a press", at_rest and all(f["offset"] == 0 and f["opacity"] == 1 and f["press"] == "bar" for f in at_rest), at_rest[:1])
            going = [f for f in seen if f.get("unheard")]
            t.ok(f"{host}: fades away, taking none", len(going) >= 4 and going[-1]["opacity"] < 0.35 and all(f["press"] != "bar" for f in going), going[-1:])
            t.ok(f"{host}: gone", frames[-1]["hosts"] == 0, frames[-1])
            # Reduce Motion: there at once, and a fade in place.
            still = run([[0, show_it], [350, drop]], host=host, reduceMotion=True)
            t.ok(f"{host}: under Reduce Motion nothing travels, the fade stays",
                 all(f["offset"] == 0 for f in up(still)) and any(0 < f["opacity"] < 1 for f in up(still) if f.get("unheard")), up(still)[-1:])
            run([], reduceMotion=False)
    finally:
        t.done(); sv.finish(); server.shutdown()
    sys.exit(1 if t.failed else 0)


def pictures():
    """The bar's corner of the window at moments of the way in and out, one
    run to each, with what the trace said it was at then."""
    SHOTS.mkdir(parents=True, exist_ok=True)
    said = {}
    for look in ["light", "dark"]:
        subprocess.run(["defaults", "write", sv.SUITE, "look", "-string", look]); time.sleep(2.5)
        for way, before, act, moments in [("in", [[0, "esc"]], "find", [20, 50, 85, 130, 260]),
                                          ("out", [[0, "find"], [60, "type:orchid"]], "esc", [5, 40, 75, 110, 200])]:
            for at in moments:
                run(before, span=0.9, settle=0.1)
                path = SHOTS / f"{look}-{way}-{at:03d}.png"
                frames = run([[0, act]], span=0.7, settle=0.2,
                             picture={"at": at, "path": str(path), "box": [640, 0, 460, 170]})
                drawn = next((f for f in frames if "pictured" in f), {})
                said[path.name] = {k: drawn.get(k) for k in ["t", "offset", "opacity", "hosts", "pictured"]}
    (SHOTS / "said.json").write_text(json.dumps(said, indent=1))
    print(json.dumps(said, indent=1))


if __name__ == "__main__":
    main()
