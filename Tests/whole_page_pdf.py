#!/usr/bin/env python3
"""The whole of a page that scrolls inside a box, in a hidden probe: Export
as PDF… and Capture's Whole Page (PDFUnclip.swift), and Capture's Frame
(CaptureFrame.swift).

Build first (`./build.sh`), then `python3 Tests/whole_page_pdf.py [SHOTS_DIR]`.
Made-up pages with a red block at the very end of what scrolls: in the
picture's last rows, all of it came along. Each page is asked afterwards
whether it is as it was: every style attribute, and where it was scrolled to.
"""
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("whole-page-pdf")
t = sv.T()
shots = Path(sys.argv[1]) if len(sys.argv) > 1 else None
out = Path(tempfile.mkdtemp(prefix="lun-whole-page-"))

FOOT = "<div id=foot style='height:200px;background:rgb(200,20,20);color:#fff'>The end</div>"
LINES = "".join(f"<p>Paragraph {n}: a line of a made-up statement.</p>" for n in range(120))
CSS = "<style>html,body{margin:0;font:14px/1.5 -apple-system}</style>"
PAGES = {
    # A mail reader: a list beside the mail, the mail the larger of the two.
    "mail": CSS + "<style>body{height:100vh;overflow:hidden;display:flex}#list{width:260px;overflow-y:auto}"
            "#main{flex:1;overflow-y:auto;padding:20px}</style>"
            "<div id=list>" + "".join(f"<p>Mail {n}</p>" for n in range(900)) + "</div><div id=main>" + LINES + FOOT + "</div>",
    # A statement: all of it fixed over the window.
    "fixed": CSS + "<style>#main{position:fixed;inset:0;overflow:auto}</style><div id=main>" + LINES + FOOT + "</div>",
    # A list laid out by hand, each row where it says.
    "laid": CSS + "<style>#main{height:100vh;overflow:auto;position:relative}#main div{position:absolute;left:0;right:0}</style>"
            "<div id=main>" + "".join(f"<div style='top:{n * 40}px;height:40px'>Row {n}</div>" for n in range(100))
            + FOOT.replace("height:200px", "top:4000px;height:200px") + "</div>",
    # The box in a component's shadow root.
    "shadow": CSS + "<x-app></x-app><script>customElements.define('x-app', class extends HTMLElement { connectedCallback() {"
              "this.attachShadow({mode:'open'}).innerHTML = `<style>:host{display:block;height:100vh}"
              "#main{height:100%;overflow:auto}</style><div id=main>" + LINES + FOOT + "</div>`; } })</script>",
    # The body is what scrolls, html being held to the window.
    "body": CSS + "<style>html{height:100%;overflow:hidden}body{height:100%;overflow:auto}</style>"
            "<script>document.body.id='main'</script>" + LINES + FOOT,
    "bodyfixed": CSS + "<style>html{overflow:hidden}body{position:fixed;inset:0;overflow-y:scroll}</style>"
                 "<script>document.body.id='main'</script>" + LINES + FOOT,
    # It scrolls a little, and a box in it has the page.
    "little": CSS + "<style>html{height:100%;overflow:hidden}body{height:100%;overflow:auto}#main{height:calc(100% + 20px);overflow:auto}</style>"
              "<div id=main>" + LINES + FOOT + "</div>",
    # Every part laid out from the window's edges, a bar along the bottom one.
    "edges": CSS + "<style>#top{position:absolute;top:0;left:0;right:0;height:60px;background:#cde}"
             "#main{position:absolute;top:60px;bottom:40px;left:0;right:0;overflow:auto}"
             "#bar{position:absolute;bottom:0;left:0;right:0;height:40px;background:rgb(20,140,40)}</style>"
             "<div id=top>Top</div><div id=main>" + LINES + FOOT + "</div><div id=bar>Bottom bar</div>",
    # The same in a view of its own over the window, and the bar held to it.
    "view": CSS + "<style>#view{position:fixed;inset:0}#main{position:absolute;top:0;bottom:40px;left:0;right:0;overflow:auto}"
            "#bar{position:absolute;bottom:0;left:0;right:0;height:40px;background:rgb(20,140,40)}</style>"
            "<div id=view><div id=main>" + LINES + FOOT + "</div><div id=bar>Bottom bar</div></div>",
    "bar": CSS + "<style>body{height:100vh;overflow:hidden}#main{height:calc(100% - 40px);overflow:auto}"
           "#bar{position:fixed;bottom:0;left:0;right:0;height:40px;background:rgb(20,140,40)}</style>"
           "<div id=main>" + LINES + FOOT + "</div><div id=bar>Bottom bar</div>",
    # A page of its own length with a box in it: neither is touched.
    "page": CSS + "<div id=main style='height:400px;overflow:auto;background:#eee'>" + LINES + "</div>" + LINES + FOOT,
    # Shorter than the window, and nothing scrolls.
    "short": CSS + "<div id=main>One line.</div>" + FOOT,
    # Something worth framing, in colours of its own.
    "card": CSS + "<style>body{background:#f6f3ec}#card{margin:60px auto;width:420px;padding:28px;background:#fff;border-radius:14px;"
            "border:1px solid #e6e0d2}h1{font:600 26px/1.2 ui-serif,Georgia}</style><title>Fjord Weekly</title>"
            "<div id=card><h1>Low tide at Hvaler</h1><p>The islands are a different place in December. We walked the outer "
            "path from the lighthouse and met one dog, two swans and no people.</p><p style='color:#8a8272'>Fjord Weekly, No. 41</p></div>",
}
plain = sv.H.do_GET


def served(handler):
    body = PAGES.get(handler.path.strip("/"))
    if body is None:
        return plain(handler)
    body = ("<!doctype html><meta charset=utf-8>" + body).encode()
    handler.send_response(200)
    handler.send_header("Content-Type", "text/html")
    handler.send_header("Content-Length", str(len(body)))
    handler.end_headers()
    handler.wfile.write(body)


sv.H.do_GET = served


def pixel(png, right, bottom):
    """The colour so many pixels in from a picture's right and bottom edges,
    read from a BMP sips makes (rows stored bottom first unless its height
    is negative), as capture.py reads one."""
    bmp = f"{png}.bmp"
    subprocess.run(["sips", "-s", "format", "bmp", str(png), "--out", bmp], capture_output=True)
    data = open(bmp, "rb").read()
    offset = struct.unpack_from("<I", data, 10)[0]
    width, height = struct.unpack_from("<ii", data, 18)
    size = struct.unpack_from("<H", data, 28)[0] // 8
    row = (width * size + 3) & ~3
    stored = bottom if height > 0 else abs(height) - 1 - bottom
    b, g, r = data[offset + row * stored + (width - 1 - right) * size:][:3]
    return r, g, b


def red(p): return p[0] > 170 and p[1] < 70 and p[2] < 70
def green(p): return p[0] < 90 and p[1] > 110 and p[2] < 100


# What stands above and below the box, so many points of it.
ROUND = {"edges": (60, 40), "view": (0, 40), "bar": (0, 40)}


STATE = ("(function(){var r=document.querySelector('x-app');r=r?r.shadowRoot:document;var m=r.getElementById('main');"
         "return JSON.stringify([m.scrollTop,window.scrollY,m.getAttribute('style'),document.body.getAttribute('style'),"
         "document.documentElement.getAttribute('style'),m.clientHeight])})()")
# As long as the box says it is, with what the page has above it (nothing here).
LONG = ("(function(){var r=document.querySelector('x-app');return (r?r.shadowRoot:document).getElementById('main').scrollHeight})()")

try:
    sv.setup(); sv.launch()
    sv.cmd({"do": "ui", "captures": True})
    for name, whole in [("mail", True), ("fixed", True), ("laid", True), ("shadow", True), ("body", True), ("bodyfixed", True),
                        ("little", True), ("edges", True), ("view", True), ("bar", True), ("page", True), ("short", True)]:
        tab = sv.page(name)
        sv.ev(tab, "(function(){var r=document.querySelector('x-app');(r?r.shadowRoot:document).getElementById('main').scrollTo(0,300);return 1})()")
        before = sv.ev(tab, STATE)
        long = float(sv.ev(tab, LONG))
        file = out / f"{name}.pdf"
        made = sv.cmd({"do": "pdf", "path": str(file)})
        boxes = [float(n) for n in re.findall(rb"/MediaBox\s*\[\s*0 0 [\d.]+ ([\d.]+)", file.read_bytes())] if file.exists() else []
        after = sv.ev(tab, STATE)
        t.ok(f"{name}: the page is as it was after the PDF", before == after, (before, after))
        window = sv.ev(tab, "innerHeight")
        shot = sv.cmd({"do": "snap", "id": tab, "mode": "page", "path": str(out / f"{name}.png")})
        high = (shot.get("points") or [0, 0])[1]
        t.ok(f"{name}: the PDF and the picture are one length", bool(boxes) and abs(max(boxes) - high) <= 2, (made, boxes, high))
        if name == "short":
            t.ok("short: no longer than the window", high <= float(window) + 2, (high, window))
            continue
        t.ok(f"{name}: longer than the window", high > float(window) * 2, (high, window))
        if name != "page":
            t.ok(f"{name}: as long as its box is, and no longer", abs(high - long - sum(ROUND.get(name, (0, 0)))) <= 2, (high, long))
        png, scale, under = out / f"{name}.png", shot["width"] / shot["points"][0], ROUND.get(name, (0, 0))[1]
        if under:
            subprocess.run(["sips", "-s", "format", "png", str(file), "--out", str(out / f"{name}-pdf.png")], capture_output=True)
            for kind, picture, each in [("picture", png, scale), ("PDF", out / f"{name}-pdf.png", 1)]:
                spot = pixel(picture, 40, int(under / 2 * each))
                t.ok(f"{name}: the bar is along the bottom of the {kind}", green(spot), spot)
        spot = pixel(png, 40, int(under * scale) + 60)
        t.ok(f"{name}: its last block is at its end", red(spot), spot)
        t.ok(f"{name}: the page is as it was after the picture", before == sv.ev(tab, STATE), before)
        if name == "page":
            t.ok("page: the box in it is left alone", high < 120 * 40 + 400 + 200, high)

    card = sv.page("card")
    for mode, more in [("page", {}), ("element", {"x": 0, "y": 0}), ("area", {"x": 100, "y": 60, "w": 300, "h": 160})]:
        if mode == "element":
            x, y = map(float, sv.ev(card, "(function(){var r=document.getElementById('card').getBoundingClientRect();return (r.left+6)+' '+(r.top+6)})()").split())
            more = {"x": x, "y": y}
        bare = sv.cmd({"do": "snap", "id": card, "mode": mode, **more, "path": str(out / f"card-{mode}.png")})
        framed = sv.cmd({"do": "snap", "id": card, "mode": mode, "framed": True, **more, "path": str(out / f"card-{mode}-framed.png")})
        (w, h), (fw, fh) = bare["points"], framed["points"]
        margin = (fw - w) / 2
        t.ok(f"framed {mode}: room all the way round", 36 <= margin <= 96 and fw - w == fh - h or mode == "page", (bare, framed))
        t.ok(f"framed {mode}: as sharp", abs(framed["width"] / fw - bare["width"] / w) < 0.01, (bare, framed))
    for name in ("page", "fixed"):
        tab = sv.page(name)
        framed = sv.cmd({"do": "snap", "id": tab, "mode": "page", "framed": True, "path": str(out / f"{name}-framed.png")})
        t.ok(f"framed, {name}: what is in sight, not the whole", framed["points"][1] < float(sv.ev(tab, "innerHeight")) + 200, framed)

    # The bar: as it comes up, and with Frame lit.
    sv.sp("select", id=card)
    sv.cmd({"do": "snap", "id": card, "mode": "start"})
    time.sleep(0.4)
    if shots:
        shots.mkdir(parents=True, exist_ok=True)
        sv.cmd({"do": "shot", "id": card, "path": str(shots / "bar.png")})
        for file in out.glob("*.png"): (shots / file.name).write_bytes(file.read_bytes())
        for file in out.glob("*.pdf"): (shots / file.name).write_bytes(file.read_bytes())
    sv.cmd({"do": "snap", "id": card, "mode": "stop"})
finally:
    t.done(); sv.finish()
    shutil.rmtree(out, ignore_errors=True)
sys.exit(1 if t.failed else 0)
