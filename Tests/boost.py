#!/usr/bin/env python3
"""Boost: a site's colour, font, text size and CSS, worn by its pages.

Build first (`./build.sh debug`), then `python3 Tests/boost.py`. It uses the
split suite's harness: started hidden in a world of its own, no window shown
or brought forward, everything removed afterwards.

A local page made like a real one: a fixed header, paragraphs, lists in
lists, an icon font on an <i> and on a span, code, and enough below to
scroll. The Boost is changed through the bench (`boost`), as its panel
changes it, and the page is asked what it computes. Checked: each control
changes the computed style it should and nothing else; the header stays
fixed while the page scrolls under a colour and brightness; a click goes
through the layers to the page; icons and code keep their faces; a reload
wears it all from the start; Reset takes it all off; the button's state.
"""
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("boost")

PAGE = b"""<!doctype html><title>boosted</title>
<style>
  @font-face { font-family: ProbeIcons; src: local(Menlo); }
  body { margin: 0; font: 16px/1.5 Georgia, serif; color: rgb(20, 20, 20); background: #fff; }
  header { position: fixed; top: 0; left: 0; right: 0; height: 48px; background: #222; color: #fff; z-index: 10; }
  main { padding: 64px 24px; }
  .fa { font-family: ProbeIcons; }
  p.px { font-size: 18px; }
</style>
<header id=head>Header <i id=icon class="fa fa-star"></i></header>
<main>
  <h1 id=title>A page</h1>
  <p id=para>Some text <span id=inner>inside</span> and <span id=glyph class="material-icons">home</span>.</p>
  <p id=px class=px>Eighteen pixels.</p>
  <ul><li id=outer>Outer<ul><li id=nested>Nested</li></ul></li></ul>
  <pre><code id=code>let x = 1</code></pre>
  <div style="height: 4000px"></div>
</main>"""


class Page(BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(PAGE)))
        self.end_headers()
        self.wfile.write(PAGE)

    def log_message(self, *a):
        pass


server = ThreadingHTTPServer(("127.0.0.1", 0), Page)
threading.Thread(target=server.serve_forever, daemon=True).start()
URL = f"http://127.0.0.1:{server.server_port}/boosted"
HOST = "127.0.0.1"


def boost(**f):
    return sv.cmd({"do": "boost", "host": HOST, **f})


def style(id, sel, prop, pseudo="null"):
    return sv.ev(id, f"getComputedStyle(document.querySelector('{sel}'), {pseudo}).getPropertyValue('{prop}')")


def after(id, prop):
    return style(id, "html", prop, "'::after'")


def before(id, prop):
    return style(id, "html", prop, "'::before'")


def header_top(id):
    return sv.ev(id, "window.scrollTo(0, 1500); document.getElementById('head').getBoundingClientRect().top")


def snapshot(id):
    return {
        "after": after(id, "content"), "before": before(id, "content"),
        "font": style(id, "#para", "font-family"), "zoom": style(id, "#para", "zoom"),
        "color": style(id, "#para", "color"), "sheet": sv.ev(id, "(document.getElementById('office-style') || {}).textContent || ''"),
    }


def main():
    t = sv.T()
    try:
        sv.setup()
        sv.launch()
        a = sv.sp("open", url=URL)["resultID"]
        time.sleep(1.2)
        plain = snapshot(a)
        t.ok("before: no layers, the site's face, no zoom", plain["after"] in ("none", "normal", "") and "Georgia" in plain["font"]
             and plain["zoom"] in ("1", "normal", ""), plain)
        state = boost()
        t.ok("before: the button is there for the site, quiet", state["door"] == HOST and not state["strong"] and state["count"] == 0, state)

        # Colour: a pale wash multiplied over the page, from a fixed layer.
        state = boost(tint="Blue")
        time.sleep(0.6)
        t.ok("colour: the layer is there", after(a, "position") == "fixed" and after(a, "mix-blend-mode") == "multiply",
             (after(a, "position"), after(a, "mix-blend-mode")))
        t.ok("colour: in the wash's colour", after(a, "background-color").startswith("rgb("), after(a, "background-color"))
        t.ok("colour: clicks go through it", after(a, "pointer-events") == "none")
        t.ok("colour: the button stands out now", state["strong"] and state["boosted"], state)
        hit = sv.ev(a, "window.scrollTo(0, 0); var r = document.getElementById('para').getBoundingClientRect(); "
                       "(document.elementFromPoint(r.left + 5, r.top + 5) || {}).id")
        t.ok("colour: what is under the pointer is the page", hit == "para", hit)
        t.ok("colour: the text's own colour is untouched", style(a, "#para", "color") == plain["color"])

        # Brightness and contrast: a backdrop filter, from a fixed layer.
        boost(brightness=1.2, contrast=0.9)
        time.sleep(0.6)
        filt = before(a, "backdrop-filter") or before(a, "-webkit-backdrop-filter")
        t.ok("brightness and contrast: the filter is there", "brightness(1.2)" in filt and "contrast(0.9)" in filt, filt)
        t.ok("brightness and contrast: the page itself is unfiltered", style(a, "html", "filter") == "none")
        t.ok("the fixed header stays put as the page scrolls under the layers", header_top(a) == 0, header_top(a))

        # What a filter on html would have done instead, said for the PR.
        sv.ev(a, "var f = document.createElement('style'); f.id = 'probe-filter'; "
                 "f.textContent = 'html { filter: brightness(1.2) }'; document.head.appendChild(f); 0")
        time.sleep(0.3)
        print(f"  note  with filter on html instead, the header's top after scrolling: {header_top(a)}")
        sv.ev(a, "document.getElementById('probe-filter').remove(); 0")

        # Font: forced on text, left on icons and code.
        boost(font="serif")
        time.sleep(0.6)
        t.ok("font: the paragraph is in the Mac's serif", "ui-serif" in style(a, "#para", "font-family"), style(a, "#para", "font-family"))
        t.ok("font: a span in it too", "ui-serif" in style(a, "#inner", "font-family"))
        t.ok("font: an <i> icon keeps its icon face", style(a, "#icon", "font-family") == "ProbeIcons", style(a, "#icon", "font-family"))
        t.ok("font: code keeps its own", "ui-serif" not in style(a, "#code", "font-family"), style(a, "#code", "font-family"))
        boost(font="mono")
        time.sleep(0.6)
        t.ok("font: mono", "ui-monospace" in style(a, "#para", "font-family"))

        # Text size: the outermost text blocks zoomed, never twice.
        boost(size=1)
        time.sleep(0.6)
        t.ok("size: a paragraph at 110%", style(a, "#para", "zoom") == "1.1", style(a, "#para", "zoom"))
        t.ok("size: a paragraph in pixels too", style(a, "#px", "zoom") == "1.1")
        t.ok("size: the outer list item", style(a, "#outer", "zoom") == "1.1")
        t.ok("size: a list in a list is not grown twice", style(a, "#nested", "zoom") in ("1", "normal"), style(a, "#nested", "zoom"))

        # Your CSS, last.
        boost(css="#para { color: rgb(1, 2, 3) !important; }")
        time.sleep(0.6)
        t.ok("css: worn", style(a, "#para", "color") == "rgb(1, 2, 3)", style(a, "#para", "color"))
        t.ok("css: one sheet, last in the document",
             sv.ev(a, "document.querySelectorAll('#office-style').length") == 1
             and sv.ev(a, "document.documentElement.lastElementChild.id") == "office-style")

        # A reload wears it from the start.
        sv.cmd({"do": "go", "id": a, "url": URL})
        time.sleep(1.2)
        t.ok("reload: all of it from the start",
             after(a, "mix-blend-mode") == "multiply" and "ui-monospace" in style(a, "#para", "font-family")
             and style(a, "#para", "zoom") == "1.1" and style(a, "#para", "color") == "rgb(1, 2, 3)")

        # The panel: up at a section, and away.
        state = boost(open="zap")
        t.ok("⇧⌘U's way in: Boost at Zap", state["open"] == HOST and state["section"] == "zap", state)
        state = boost(open="")
        t.ok("put away", state["open"] == "", state)

        # Reset this site.
        state = boost(reset=True)
        time.sleep(0.6)
        now = snapshot(a)
        t.ok("reset: forgotten", not state["boosted"] and state["css"] == "" and not state["strong"], state)
        t.ok("reset: the page as the site made it",
             now["after"] == plain["after"] and now["before"] == plain["before"] and now["font"] == plain["font"]
             and now["zoom"] == plain["zoom"] and now["color"] == plain["color"] and now["sheet"] == "", now)
        sv.cmd({"do": "go", "id": a, "url": URL})
        time.sleep(1.2)
        t.ok("reset: and after a reload", snapshot(a) == plain, snapshot(a))
    finally:
        sv.finish()
        server.shutdown()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
