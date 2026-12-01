#!/usr/bin/env python3
"""Boost: a site's colour, dark, font, size, case and CSS, worn by its pages.

Build first (`./build.sh debug`), then `python3 Tests/boost.py [--heavy]`.
It uses the split suite's harness: started hidden in a world of its own, no
window shown or brought forward, everything removed afterwards.

A local page made like a real one: a fixed header, a link, paragraphs,
lists in lists, an icon font on an <i> and on a span, code, a box coloured
through a var() (only known on the element, so recoloured by the relative
colour's maths in CSS; every other by the script's), one coloured in its
style attribute, one coloured by a sheet from another origin (which
can't be read, so its colours are read off the element), and enough below
to scroll. The Boost is changed through the bench (`boost`), as its panel
changes it, and the page is asked what it computes.

Checked: the pad's colour takes the ground, the writing, a border, the
link, the style attribute's and the unreadable sheet's colours to what
Zen's maths says (as Lun's Swift port of it answers, `recolour`), and an
element added later too; a preview (a drag) changes the page and keeps
nothing; dark darkens; each face tile changes the computed font and icons
and code keep theirs; size and case apply; off takes everything off and
leaves nothing on the page, not a mark; on again, all of it back; a reload
wears it from the start; Reset takes it off. `--heavy` also times the
colour on a page of 6,000 elements and 600 coloured rules, and a 240-move
drag of the pad (Bench paceframes, kind boost).
"""
import json
import math
import re
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("boost")
HEAVY = "--heavy" in sys.argv
# `--shots DIR`: the page before, with the pad's colour, and dark too.
SHOTS = sys.argv[sys.argv.index("--shots") + 1] if "--shots" in sys.argv else None


def shot(id, name):
    if not SHOTS:
        return
    sv.ev(id, "window.scrollTo(0, 0); 0")
    time.sleep(0.3)
    sv.cmd({"do": "shot", "id": id, "path": f"{SHOTS}/{name}.png", "width": 900})


class Other(BaseHTTPRequestHandler):
    """Another origin's sheet: the page can't read its rules."""
    def do_GET(self):
        body = b".cross { background-color: rgb(200, 30, 30); color: rgb(250, 240, 230); }"
        self.send_response(200)
        self.send_header("Content-Type", "text/css")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a):
        pass


other = ThreadingHTTPServer(("127.0.0.1", 0), Other)
threading.Thread(target=other.serve_forever, daemon=True).start()

PAGE = f"""<!doctype html><title>boosted</title>
<link rel=stylesheet href="http://localhost:{other.server_port}/cross.css">
<style>
  @font-face {{ font-family: ProbeIcons; src: local(Menlo); }}
  body {{ margin: 0; font: 16px/1.5 Georgia, serif; color: rgb(51, 51, 51); background: #fff; }}
  header {{ position: fixed; top: 0; left: 0; right: 0; height: 48px; background: #222; color: #fff; z-index: 10; }}
  main {{ padding: 64px 24px; }}
  .fa {{ font-family: ProbeIcons; }}
  .card {{ border: 2px solid rgb(30, 144, 255); padding: 8px; }}
  :root {{ --brand: rgb(250, 240, 230); }}
  #brand {{ background-color: var(--brand); }}
  p.px {{ font-size: 18px; }}
</style>
<header id=head>Header <i id=icon class="fa fa-star"></i></header>
<main>
  <h1 id=title>A page</h1>
  <p id=para>Some text <span id=inner>inside</span> and <span id=glyph class="material-icons">home</span>.</p>
  <p id=px class=px>Eighteen pixels. <a id=link href="#x">A link</a></p>
  <div id=card class=card>A card</div>
  <div id=brand>A brand colour, through a var()</div>
  <div id=inline style="background-color: rgb(0, 200, 100); color: rgb(0, 0, 0)">Inline</div>
  <div id=cross class=cross>From another site's sheet</div>
  <ul><li id=outer>Outer<ul><li id=nested>Nested</li></ul></li></ul>
  <pre><code id=code>let x = 1</code></pre>
  <div style="height: 4000px"></div>
</main>""".encode()


def heavy_page():
    """6,000 elements, 600 rules each setting a colour, a ground and a
    border, as a big news front page has."""
    rules = "".join(
        f".c{i} {{ color: rgb({i % 200}, {(i * 7) % 200}, {(i * 13) % 200}); background-color: rgb({255 - i % 40}, {250 - i % 30}, {245 - i % 20}); "
        f"border-bottom: 1px solid rgb({100 + i % 100}, 120, 140); }}\n" for i in range(600))
    items = "".join(f"<div class='c{i % 600}'><span>Item {i}</span> <a href='#'>link</a> <b>bold</b></div>" for i in range(2000))
    return f"<!doctype html><title>heavy</title><style>body {{ background: #fafafa; color: #222 }}\n{rules}</style><main>{items}</main>".encode()


HEAVY_PAGE = heavy_page() if HEAVY else b""


class Page(BaseHTTPRequestHandler):
    def do_GET(self):
        body = HEAVY_PAGE if self.path.startswith("/heavy") else PAGE
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a):
        pass


server = ThreadingHTTPServer(("127.0.0.1", 0), Page)
threading.Thread(target=server.serve_forever, daemon=True).start()
URL = f"http://127.0.0.1:{server.server_port}/boosted"
HOST = "127.0.0.1"

COLOUR = {"hue": 320, "saturation": 0.7, "brightness": 0.55, "contrast": 0.6, "turn": 40}
OTHER = {"hue": 140, "saturation": 0.8, "brightness": 0.5, "contrast": 0.8, "turn": 0}


def boost(**f):
    return sv.cmd({"do": "boost", "host": HOST, **f})


def search(id, js):
    """In Lun's own world, where its page scripts live."""
    return sv.cmd({"do": "eval", "id": id, "js": js, "world": "search"}).get("value")


def style(id, sel, prop, pseudo="null"):
    return sv.ev(id, f"getComputedStyle(document.querySelector('{sel}'), {pseudo}).getPropertyValue('{prop}')")


# MARK: - colours as the browser computes them


def srgb(text):
    """A computed colour as 0-255 sRGB channels: rgb(), oklab() or oklch()."""
    text = (text or "").strip()
    nums = [float(x) for x in re.findall(r"-?[\d.]+(?:e-?\d+)?", text)]
    if text.startswith("rgb"):
        return [round(x) for x in nums[:3]]
    if text.startswith("oklch"):
        L, C, H = nums[:3]
        a, b = C * math.cos(math.radians(H)), C * math.sin(math.radians(H))
    elif text.startswith("oklab"):
        L, a, b = nums[:3]
    else:
        return None
    l_ = L + 0.3963377774 * a + 0.2158037573 * b
    m_ = L - 0.1055613458 * a - 0.0638541728 * b
    s_ = L - 0.0894841775 * a - 1.2914855480 * b
    l, m, s = l_ ** 3, m_ ** 3, s_ ** 3
    lin = (4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
           -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
           -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s)

    def enc(c):
        c = max(0.0, c)
        v = 12.92 * c if c <= 0.0031308 else 1.055 * c ** (1 / 2.4) - 0.055
        return round(min(1.0, max(0.0, v)) * 255)
    return [enc(c) for c in lin]


def hexes(*rgbs):
    return ["#%02x%02x%02x" % tuple(c) for c in rgbs]


def near(got, want, by=3):
    return got is not None and want is not None and all(abs(g - w) <= by for g, w in zip(got, want))


def lightness(rgb):
    lin = [((c / 255 + 0.055) / 1.055) ** 2.4 if c / 255 > 0.04045 else c / 255 / 12.92 for c in rgb]
    return 0.2126 * lin[0] + 0.7152 * lin[1] + 0.0722 * lin[2]


PARTS = {  # element, property, the site's own colour
    "ground": ("body", "background-color", [255, 255, 255]),
    "writing": ("#para", "color", [51, 51, 51]),
    "header": ("#head", "background-color", [34, 34, 34]),
    "border": ("#card", "border-top-color", [30, 144, 255]),
    "a var() (the relative colour)": ("#brand", "background-color", [250, 240, 230]),
    "style attribute": ("#inline", "background-color", [0, 200, 100]),
    "another site's sheet": ("#cross", "background-color", [200, 30, 30]),
    "another site's writing": ("#cross", "color", [250, 240, 230]),
}


def snapshot(id):
    return {
        "colours": {k: style(id, sel, prop) for k, (sel, prop, _) in PARTS.items()},
        "font": style(id, "#para", "font-family"), "zoom": style(id, "#para", "zoom"),
        "case": style(id, "#para", "text-transform"), "filter": style(id, "html", "filter"),
        "sheet": sv.ev(id, "(document.getElementById('office-style') || {}).textContent || ''"),
        "marks": sv.ev(id, "document.querySelectorAll('[data-office-boost-paint], [data-office-boost-style]').length"),
        "props": sv.ev(id, "[].filter.call(document.querySelectorAll('*'), function (e) { return /--office-boost/.test(e.getAttribute('style') || ''); }).length"),
        "adopted": search(id, "document.adoptedStyleSheets.filter(function (s) { var m = window.__officeEngineSheets; return m && m.get(s) === 'office-boost'; }).length"),
    }


def recoloured(id, colour=None):
    """Each part of the page as computed, against Zen's maths in Swift."""
    want = boost(recolour=hexes(*[p[2] for p in PARTS.values()]))["recoloured"]
    if colour is not None:
        want = boost(colour=colour, recolour=hexes(*[p[2] for p in PARTS.values()]))["recoloured"]
    out = {}
    for (name, (sel, prop, _)), hexed in zip(PARTS.items(), want):
        expected = [int(hexed[i:i + 2], 16) for i in (1, 3, 5)]
        out[name] = (srgb(style(id, sel, prop)), expected)
    return out


def settle(id, within=4.0):
    """Until the twins are made and the elements painted."""
    until = time.time() + within
    while time.time() < until:
        s = search(id, "window.__officeBoost ? window.__officeBoost.state() : null")
        if s and s.get("shown") and s.get("colours") and s["colours"].get("twins", 0) > 0:
            time.sleep(0.4)
            return s
        time.sleep(0.15)
    return search(id, "window.__officeBoost ? window.__officeBoost.state() : null")


def main():
    t = sv.T()
    try:
        sv.setup()
        sv.launch()
        a = sv.sp("open", url=URL)["resultID"]
        time.sleep(1.5)
        plain = snapshot(a)
        t.ok("before: the site's own colours, face, size and case",
             all(near(srgb(plain["colours"][k]), p[2], 1) for k, p in PARTS.items())
             and "Georgia" in plain["font"] and plain["zoom"] in ("1", "normal", "") and plain["case"] == "none", plain)
        shot(a, "page-before")
        state = boost()
        t.ok("before: the button is there for the site, quiet", state["door"] == HOST and not state["strong"] and state["count"] == 0, state)

        # MARK: colour
        boost(colour=COLOUR)
        s = settle(a)
        t.ok("colour: the page script is on, its twins made", s and s["shown"] and s["colours"]["twins"] > 0, s)
        got = recoloured(a)
        for name, (have, want) in got.items():
            t.ok(f"colour: {name} as Zen's maths takes it", near(have, want), (have, want))
        t.ok("colour: the link too (the browser's own blue)",
             srgb(style(a, "#link", "color")) != [0, 0, 238] and style(a, "#link", "color").startswith("oklab"), style(a, "#link", "color"))
        t.ok("colour: the button stands out now", boost()["strong"])
        shot(a, "page-colour")
        hit = sv.ev(a, "window.scrollTo(0, 0); var r = document.getElementById('para').getBoundingClientRect(); "
                       "(document.elementFromPoint(r.left + 5, r.top + 5) || {}).id")
        t.ok("colour: no layer over the page, clicks reach it", hit == "para", hit)
        sv.ev(a, "window.scrollTo(0, 1500); 0")
        t.ok("colour: the fixed header stays put", sv.ev(a, "document.getElementById('head').getBoundingClientRect().top") == 0)

        # Something added after: a rule's twin colours it, and a style
        # attribute's is read as it comes.
        sv.ev(a, "var d = document.createElement('div'); d.id = 'late'; d.className = 'card'; "
                 "d.style.color = 'rgb(200, 30, 30)'; d.textContent = 'Late'; document.querySelector('main').prepend(d); 0")
        time.sleep(0.6)
        late = boost(recolour=["#1e90ff", "#c81e1e"])["recoloured"]
        t.ok("colour: an element added later, its border",
             near(srgb(style(a, "#late", "border-top-color")), [int(late[0][i:i + 2], 16) for i in (1, 3, 5)]), style(a, "#late", "border-top-color"))
        t.ok("colour: and its style attribute's writing",
             near(srgb(style(a, "#late", "color")), [int(late[1][i:i + 2], 16) for i in (1, 3, 5)]), style(a, "#late", "color"))

        # A drag: on the page as it moves, kept nowhere.
        before = srgb(style(a, "body", "background-color"))
        state = boost(preview=OTHER)
        time.sleep(0.5)
        moved = srgb(style(a, "body", "background-color"))
        t.ok("drag: the page follows", moved != before, (before, moved))
        t.ok("drag: nothing kept", abs(state["colour"]["hue"] - COLOUR["hue"]) < 1e-6, state["colour"])
        boost(preview=COLOUR)
        time.sleep(0.5)
        t.ok("drag: let go where it started, the page as it was", near(srgb(style(a, "body", "background-color")), before, 1))

        # MARK: dark
        boost(dark=True)
        time.sleep(2.5)
        ground = srgb(style(a, "body", "background-color"))
        filt = style(a, "html", "filter")
        darkened = (ground and lightness(ground) < 0.12) or "invert" in filt
        t.ok("dark: the site is darkened (Darken This Site, for this site)", darkened, (ground, filt))
        t.ok("dark: whatever Settings say (Darken This Site is off here)", boost()["darkens"])
        shot(a, "page-colour-dark")
        boost(dark=False)
        time.sleep(1.5)
        t.ok("dark: off again, light", lightness(srgb(style(a, "body", "background-color"))) > 0.5 and "invert" not in style(a, "html", "filter"))

        # MARK: faces
        for face, word in [("georgia", "Georgia"), ("futura", "Futura"), ("serif", "ui-serif"), ("mono", "ui-monospace"), ("snell", "Snell Roundhand")]:
            boost(font=face)
            time.sleep(0.4)
            t.ok(f"face: {face}", word in style(a, "#para", "font-family"), style(a, "#para", "font-family"))
        t.ok("face: a span in it too", "Snell" in style(a, "#inner", "font-family"))
        t.ok("face: an <i> icon keeps its icon face", style(a, "#icon", "font-family") == "ProbeIcons", style(a, "#icon", "font-family"))
        t.ok("face: code keeps its own", "Snell" not in style(a, "#code", "font-family"), style(a, "#code", "font-family"))

        # MARK: size and case
        boost(size=125)
        time.sleep(0.4)
        t.ok("size: a paragraph at 125%", style(a, "#para", "zoom") == "1.25", style(a, "#para", "zoom"))
        t.ok("size: a list in a list is not grown twice", style(a, "#nested", "zoom") in ("1", "normal"), style(a, "#nested", "zoom"))
        boost(case="uppercase")
        time.sleep(0.4)
        t.ok("case: capitals", style(a, "#para", "text-transform") == "uppercase")
        t.ok("case: icons keep their ligature's letters", style(a, "#glyph", "text-transform") == "none", style(a, "#glyph", "text-transform"))

        # Your CSS, last.
        boost(css="#title { letter-spacing: 3px !important; }")
        time.sleep(0.4)
        t.ok("css: worn", style(a, "#title", "letter-spacing") == "3px", style(a, "#title", "letter-spacing"))

        # MARK: off
        boost(off=True)
        time.sleep(1.0)
        off = snapshot(a)
        off["colours"].pop("another site's sheet")  # compared below
        t.ok("off: the site's own colours",
             all(near(srgb(off["colours"][k]), PARTS[k][2], 1) for k in off["colours"]), off["colours"])
        t.ok("off: the site's own face, size and case",
             off["font"] == plain["font"] and off["zoom"] == plain["zoom"] and off["case"] == plain["case"], off)
        t.ok("off: nothing left behind: no sheet, no mark, no property",
             off["sheet"] == "" and off["marks"] == 0 and off["props"] == 0 and off["adopted"] == 0, off)
        t.ok("off: kept", boost()["font"] == "snell" and boost()["off"])
        boost(off=False)
        settle(a)
        t.ok("on again: all of it back",
             "Snell" in style(a, "#para", "font-family") and near(*recoloured(a)["ground"]) and near(*recoloured(a)["another site's sheet"]))

        # A reload wears it from the start.
        sv.cmd({"do": "go", "id": a, "url": URL})
        time.sleep(1.5)
        settle(a)
        got = recoloured(a)
        t.ok("reload: all of it from the start",
             all(near(*got[k]) for k in got) and style(a, "#para", "zoom") == "1.25" and "Snell" in style(a, "#para", "font-family"), got)

        # The panel: up at a section, and away.
        state = boost(open="zap")
        t.ok("⇧⌘U's way in: Boost at Zap", state["open"] == HOST and state["section"] == "zap", state)
        state = boost(open="")
        t.ok("put away", state["open"] == "", state)

        # Reset.
        state = boost(reset=True)
        time.sleep(1.0)
        now = snapshot(a)
        t.ok("reset: forgotten", not state["boosted"] and state["css"] == "" and not state["strong"], state)
        t.ok("reset: the page as the site made it, nothing left",
             all(near(srgb(now["colours"][k]), PARTS[k][2], 1) for k in now["colours"])
             and now["font"] == plain["font"] and now["zoom"] == plain["zoom"] and now["marks"] == 0 and now["props"] == 0
             and now["adopted"] == 0, now)

        if HEAVY:
            heavy(t)
    finally:
        sv.finish()
        server.shutdown()
        other.shutdown()
    t.done()
    sys.exit(1 if t.failed else 0)


def heavy(t):
    """The colour on a heavy page: how long the twins take, and what a drag
    costs the page (its style worked out again for each move) and the app
    (Bench paceframes, kind boost)."""
    h = sv.sp("open", url=f"http://127.0.0.1:{server.server_port}/heavy")["resultID"]
    time.sleep(2.5)
    count = sv.ev(h, "document.querySelectorAll('*').length")
    sv.cmd({"do": "select", "id": h})
    boost(colour=COLOUR)
    s = settle(h, within=10)
    took = s["colours"]["took"] if s and s.get("colours") else {}
    print(f"  heavy  {count} elements; twins {s['colours']['twins'] if s else '?'} rules, "
          f"{s['colours']['text'] if s else '?'} characters; twinning {took.get('twins')} ms, paint {took.get('paint')} ms")
    t.ok("heavy: recoloured", s and s["shown"] and s["colours"]["twins"] >= 600, s)
    runs = []
    for _ in range(3):
        runs.append(sv.cmd({"do": "paceframes", "kind": "boost", "steps": 240, "tail": 0.6}))
        time.sleep(0.8)
    page = search(h, "window.__officeBoost.state()")
    keys = ("passMedian", "passP95", "gapP95", "late", "busyMs", "cpuMs", "stepMedianMs")
    row = {k: sorted(r.get(k, 0) for r in runs)[1] for k in keys}
    row["hz"] = runs[0].get("hz")
    row["bodies"] = runs[-1].get("bodies")
    row["pageWrites"] = page["writes"]
    row["pageWriteMedianMs"] = page["writeMedian"]
    row["pageWriteP95Ms"] = page["writeP95"]
    print("  drag", json.dumps(row))
    t.ok("heavy: a drag draws the pad, not the panel", (row["bodies"] or {}).get("boostpanel", 0) <= 2, row["bodies"])
    t.ok("heavy: the page restyles at most once a frame", page["writes"] <= 3 * 241 + 3, page["writes"])


if __name__ == "__main__":
    main()
