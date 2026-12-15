#!/usr/bin/env python3
"""A view a site takes off its page can go (issue 1565), in a hidden probe.

Build first (`./build.sh debug`), then `python3 Tests/page_views_let_go.py`.
Lun's own scripts in the page look at the field you type in (PageDrafts)
and the boxes under a sideways swipe (Swipe.watch). A site that swaps its
views without loading a page left the old one in memory for as long as
either was still held. Each page here keeps only a WeakRef to its view,
takes the view off the page, makes enough garbage for WebKit to collect,
and says whether the view is gone.

A draft is still a draft meanwhile: the tab stays awake for one on the
page, and not for one that went with its view. And a tab put to sleep still
wakes with its sessionStorage and its place, whose script is no longer kept
(that it goes is KeptSessionScriptTests' to say).
"""
import sys
import threading
import time
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("page-views-let-go")

HEAD = "<!doctype html><meta charset=utf-8><style>body{margin:0;font:14px system-ui}</style>"
# VIEWS of them, since WebKit may take an address left on the stack for a
# view still in use: one or two kept says nothing, all of them does.
VIEWS = 10
SCRIPT = """<script>
var refs = [], at = 0;
function show() {
  var view = document.createElement('main');
  view.innerHTML = VIEW;
  refs.push(new WeakRef(view));
  document.getElementById('stage').replaceChildren(view);
}
function clear() { document.getElementById('stage').replaceChildren(); }
function held() { return refs.filter(function (r) { return r.deref(); }).length; }
function type(selector) {
  document.querySelector(selector).focus();
  document.execCommand('insertText', false, 'draft');
}
async function collect() {
  window.collected = false;
  for (var i = 0; i < 40; i++) {
    var rubbish = [];
    for (var j = 0; j < 200000; j++) rubbish.push({ j: j, s: [j] });
    await new Promise(function (done) { setTimeout(done, 20); });
  }
  window.collected = true;
}
show();
</script>"""
PAGES = {
    "/editor": HEAD + "<title>editor</title><div id=stage></div><textarea></textarea>"
    + SCRIPT.replace("VIEW", "'<div contenteditable style=\"height:200px\"></div>'"),
    "/kept": HEAD + "<title>kept</title><div id=box style='overflow:auto;height:100vh'><div style='height:9000px'>long</div></div>",
    "/strip": HEAD + "<title>strip</title><div id=stage></div>"
    + SCRIPT.replace("VIEW", "'<div style=\"overflow-x:auto;width:100vw;height:100vh\"><div style=\"width:6000px;height:100%\"></div></div>'"),
}


class H(BaseHTTPRequestHandler):
    def do_GET(self):
        body = PAGES.get(self.path, HEAD).encode()
        self.send_response(200); self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)

    def log_message(self, *a): pass


srv = ThreadingHTTPServer(("127.0.0.1", 0), H); threading.Thread(target=srv.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{srv.server_port}"


def opened(path):
    # An ordinary tab: one of the bench's own never sleeps.
    tab = sv.sp("open", url=BASE + path)["resultID"]
    sv.cmd({"do": "wait", "id": tab, "seconds": 10}); time.sleep(0.5)
    return tab


def held(tab):
    """How many views are still in memory once WebKit has collected."""
    sv.ev(tab, "collect(); 0")
    end = time.time() + 60
    while time.time() < end and not sv.ev(tab, "window.collected"): time.sleep(0.2)
    return sv.ev(tab, "held()")


def awake(tab):
    """What keeps it awake, or "asleep": asked with another tab in front,
    since the one on screen never sleeps."""
    if tab in sv.sp("state")["visibleIDs"]: opened("/front")
    return sv.sp("sleep", id=tab)["sleepResult"]


def main():
    t = sv.T()
    try:
        sv.setup(); sv.launch()
        sv.cmd({"do": "ui", "swipepages": True})

        idle = opened("/editor")
        for _ in range(VIEWS - 1): sv.ev(idle, "show(); 0")
        sv.ev(idle, "clear(); 0")
        got = held(idle)
        t.ok("views nobody touched are collected (the measure works)", got <= 2, f"{got} of {VIEWS} held")

        editor = opened("/editor")
        sv.ev(editor, "type('[contenteditable]'); 0")
        for _ in range(VIEWS - 1): sv.ev(editor, "show(); type('[contenteditable]'); 0")
        said = awake(editor)
        t.ok("a draft on the page keeps the tab awake", said == "holding something typed", said)
        sv.ev(editor, "type('textarea'); clear(); 0")
        # One view is let go when the next field is typed in, so only the
        # last was ever kept: the textarea is what had it held for good.
        got = held(editor)
        print(f"    editors typed in, then replaced: {got} of {VIEWS} held")
        last = sv.ev(editor, "!!refs[refs.length - 1].deref()")
        t.ok("the last editor typed in is gone", last is False, last)
        said = awake(editor)
        t.ok("the other draft still keeps it awake", said == "holding something typed", said)
        sv.ev(editor, "document.querySelector('textarea').value = ''; 0")
        said = awake(editor)
        t.ok("with both gone it sleeps", said == "asleep", said)

        kept = opened("/kept")
        sv.ev(kept, "sessionStorage.setItem('step', 'review'); document.getElementById('box').scrollTop = 4000; 0")
        said = awake(kept)
        t.ok("a page with sessionStorage sleeps", said == "asleep", said)
        sv.sp("select", id=kept); sv.cmd({"do": "wait", "id": kept, "seconds": 10}); time.sleep(1.5)
        got = [sv.ev(kept, "sessionStorage.getItem('step')"), sv.ev(kept, "document.getElementById('box').scrollTop")]
        t.ok("and wakes with it, where it was", got == ["review", 4000], got)

        strip = opened("/strip")
        said = sv.cmd({"do": "wheel", "id": strip, "dx": 300, "dy": 0, "steps": 10, "ms": 300})
        time.sleep(1)
        sv.ev(strip, "clear(); 0")
        got = held(strip)
        t.ok("a box swiped at its edge is gone once off the page", got == 0, f"{got} held, {said}")
    finally:
        t.done(); sv.finish(); srv.shutdown()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
