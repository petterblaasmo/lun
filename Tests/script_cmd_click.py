#!/usr/bin/env python3
"""A ⌘-click a script makes, straight after a key you pressed, opens the link
in a new tab (#1220). In a hidden probe.

Build first (`./build.sh`), then `python3 Tests/script_cmd_click.py`.

Vimium's F has you type a link's hint and then ⌘-clicks that link from its
script. Lun opened a new tab for a real ⌘-click only, so the link went
where you were. A page standing in for Vimium:

- a key pressed on it, and its script ⌘-clicks a link: the link opens in a
  new tab, and the page stays where it was;
- with ⇧ as well, the new tab comes to the front;
- the same ⌘-click from a timer, with nothing pressed for seconds: no new
  tab. A page can't open tabs this way on its own.
"""
import http.server
import socketserver
import sys
import threading
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("script-cmd-click")

PAGE = b"""<!doctype html><title>hints</title>
<a id=one href="/one">one</a> <a id=two href="/two">two</a> <a id=three href="/three">three</a>
<script>
function click(id, shift) {
  document.getElementById(id).dispatchEvent(new MouseEvent('click', {
    bubbles: true, cancelable: true, composed: true, view: window, detail: 1, metaKey: true, shiftKey: !!shift }));
}
addEventListener('keydown', e => {
  if (e.key === 'o') click('one');
  if (e.key === 't') click('two', true);
}, true);
// Asked for by the probe, then left to fire on its own, long after any key.
window.later = () => setTimeout(() => click('three'), 7000);
</script>"""


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        body = PAGE if self.path == "/" else b"<!doctype html><title>" + self.path.encode() + b"</title>"
        self.send_response(200); self.send_header("Content-Type", "text/html"); self.end_headers(); self.wfile.write(body)

    def log_message(self, *a): pass


def state(): return sv.sp("state")


def urls(): return [x["url"] for x in state()["tabs"]]


def main():
    t = sv.T()
    server = socketserver.TCPServer(("127.0.0.1", 0), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    base = f"http://127.0.0.1:{server.server_address[1]}"
    try:
        sv.setup(); sv.launch()
        tid = sv.sp("open", url=base + "/")["resultID"]; time.sleep(2)
        sv.sp("select", id=tid); time.sleep(0.5)

        sv.cmd({"do": "key", "id": tid, "text": "o"}); time.sleep(1.5)
        st = state()
        t.ok("a key, then a script's ⌘-click: the link in a new tab",
             any(x["url"] == base + "/one" and x["id"] != tid for x in st["tabs"]), urls())
        t.ok("and the page stays where it was", sv.ev(tid, "location.pathname") == "/", sv.ev(tid, "location.pathname"))
        t.ok("left in front", state()["activeID"] == tid)

        sv.cmd({"do": "key", "id": tid, "text": "t"}); time.sleep(1.5)
        st = state()
        two = next((x for x in st["tabs"] if x["url"] == base + "/two"), None)
        t.ok("with ⇧ as well: a new tab, in front", two is not None and st["activeID"] == two["id"], (urls(), st["activeID"]))

        # A page of its own, so the steps above can't have taken it elsewhere.
        quiet = sv.sp("open", url=base + "/")["resultID"]; time.sleep(2)
        before = len(state()["tabs"])
        sv.ev(quiet, "window.later(), 1")
        time.sleep(10)
        t.ok("a ⌘-click from a timer, nothing pressed: no new tab", len(state()["tabs"]) == before, urls())
    finally:
        t.done(); sv.finish(); server.shutdown()
    return 1 if t.failed else 0


if __name__ == "__main__":
    sys.exit(main())
