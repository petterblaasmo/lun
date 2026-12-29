#!/usr/bin/env python3
"""Vimium's find mode (/, a word, Enter, n and N) finds and marks words in
the page (#1960, upstream Search #2910), in a hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/extension_find_frame.py`.
It needs the network once, for Vimium's package from the Chrome Web Store.

Vimium's find bar is a page of its own framed in the website, in a shadow
root. Unlike its Vomnibar (extension_frame_focus.py), the content script
never focuses the frame: the bar's page focuses its own box, which Chrome
lets through and WebKit turns down, so everything typed went to the site.
And on Enter the content script blurs the bar, where WebKit drops the
site's selection and Chrome keeps it, so the match was no longer marked.

Checked, with a small extension that does the same and then with Vimium:
- what is typed after the bar opens lands in its box, and the word is
  selected in the site;
- Enter leaves the bar with the word still selected, and the site isn't
  told of a selection that didn't change;
- a frame asking for the focus of something hidden doesn't take the keys;
- Vimium's n and N go from match to match, round the end, to one off
  screen too, and Escape leaves.
"""
import json
import shutil
import sys
import tempfile
import threading
import time
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("ext-find-frame")
work = Path(tempfile.mkdtemp(prefix="lun-find-frame-"))
VIMIUM = "dbepggeogbaibhgnhhndojpepiihcmeb"

FINDER = {
    "manifest.json": json.dumps({
        "manifest_version": 3, "name": "Finder", "version": "1.0",
        "content_scripts": [{"matches": ["<all_urls>"], "js": ["content.js"], "run_at": "document_idle"}],
        "web_accessible_resources": [{"resources": ["bar.html", "hidden.html", "bar.js"], "matches": ["<all_urls>"]}],
    }),
    # ; opens the bar, ' a frame that focuses a box nobody can see.
    "content.js": """
const say = (k, v) => document.documentElement.setAttribute('data-' + k, v);
let port;
const open = (page) => {
  const host = document.createElement('div');
  const frame = document.createElement('iframe');
  host.attachShadow({ mode: 'open' }).appendChild(frame);
  frame.src = chrome.runtime.getURL(page);
  frame.style.cssText = 'position:fixed;top:40px;left:40px;width:400px;height:80px;border:0';
  document.documentElement.appendChild(host);
  frame.addEventListener('load', () => {
    const channel = new MessageChannel();
    port = channel.port1;
    port.onmessage = ({ data }) => {
      if (data.ready) say('open', page);
      if (data.query !== undefined) {
        say('query', data.query);
        const text = document.getElementById('a').firstChild, at = text.data.indexOf(data.query);
        const range = document.createRange();
        range.setStart(text, at); range.setEnd(text, at + data.query.length);
        getSelection().removeAllRanges(); getSelection().addRange(range);
      }
      if (data.enter) {
        window.focus();
        setTimeout(() => {
          say('changes', '0');
          document.addEventListener('selectionchange', () => say('changes', '1'), true);
          document.activeElement.blur();
          say('left', '1');
        }, 100);
      }
    };
    frame.contentWindow.postMessage('open', chrome.runtime.getURL(''), [channel.port2]);
  });
};
window.addEventListener('keydown', (e) => {
  if (e.key === ';') { e.preventDefault(); open('bar.html'); }
  else if (e.key === "'") { e.preventDefault(); open('hidden.html'); }
  else say('site', (document.documentElement.getAttribute('data-site') || '') + e.key);
}, true);
say('ready', '1');
""",
    "bar.html": "<!doctype html><body><span id=box contenteditable=plaintext-only></span><script src=bar.js></script>",
    "hidden.html": "<!doctype html><body><input id=box style='display:none'><script src=bar.js></script>",
    "bar.js": """
const box = document.getElementById('box');
window.addEventListener('message', (e) => {
  if (e.data !== 'open') return;
  const port = e.ports[0];
  box.addEventListener('input', () => port.postMessage({ query: box.textContent }));
  document.addEventListener('keydown', (e) => {
    if (e.key === 'Enter') { e.preventDefault(); box.blur(); port.postMessage({ enter: true }); }
  });
  setTimeout(() => { box.focus(); port.postMessage({ ready: true }); }, 20);
});
""",
}

PAGE = (b"<!doctype html><title>walrus</title><p id=a>first walrus here</p><p>nothing</p>"
        b"<p id=b>second walrus and a <a id=link href='#x'>walrus link</a></p>"
        b"<div style='height:3000px'></div><p id=c>last walrus far down</p>")

STATE = """(() => {
  const s = getSelection(), n = s.anchorNode, r = s.rangeCount ? s.getRangeAt(0).getBoundingClientRect() : null;
  const frame = [...document.querySelectorAll('.vimium-reset')].map((e) => e.shadowRoot?.querySelector('iframe')).find(Boolean);
  return JSON.stringify({ text: String(s), at: n ? (n.nodeType === 3 ? n.parentElement : n).id : '',
    seen: !!r && r.top >= 0 && r.bottom <= innerHeight, marked: document.body.classList.contains('vimium-find-mode'),
    bar: !!frame && getComputedStyle(frame).display !== 'none', active: document.activeElement.id });
})()"""

CODES = {"/": 44, ";": 41, "'": 39, "w": 13, "a": 0, "l": 37, "r": 15, "u": 32, "s": 1, "n": 45, "N": 45, "\r": 36, "\x1b": 53}


class Site(BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200); self.send_header("Content-Type", "text/html"); self.send_header("Content-Length", str(len(PAGE)))
        self.end_headers(); self.wfile.write(PAGE)

    def log_message(self, *a): pass


def press(keys, wait=0.25):
    for ch in keys:
        sv.cmd({"do": "press", "code": CODES[ch], "chars": ch, "mods": ["shift"] if ch == "N" else []})
        time.sleep(wait)


def attr(tab, name): return sv.ev(tab, f"document.documentElement.getAttribute('data-{name}') || ''")


def state(tab): return json.loads(sv.ev(tab, STATE))


def until(what, within=8):
    end = time.time() + within
    while time.time() < end:
        if what(): return True
        time.sleep(0.2)
    return False


def loaded(name):
    return until(lambda: any(x["name"] == name and x["loaded"] for x in sv.cmd({"do": "extensions"})["extensions"]), 40)


def keys_to(tab):
    sv.cmd({"do": "click", "id": tab, "selector": "body"})
    time.sleep(0.4)
    if not next((x for x in sv.sp("state")["tabs"] if x["id"] == tab), {}).get("hasKeys"):
        sv.cmd({"do": "key", "id": tab, "text": ""})
    sv.ev(tab, "getSelection().removeAllRanges(); scrollTo(0, 0); 1")


def finder(t, address):
    folder = work / "finder"
    folder.mkdir()
    for name, body in FINDER.items(): (folder / name).write_text(body)
    sv.cmd({"do": "ext-folder", "path": str(folder), "yes": True})
    t.ok("the small extension loads", loaded("Finder"))
    tab = sv.sp("open", url=address)["resultID"]
    t.ok("  and runs on the page", until(lambda: attr(tab, "ready") == "1"))
    keys_to(tab)
    press("'")
    t.ok("a frame focusing a hidden box opens", until(lambda: attr(tab, "open") == "hidden.html"))
    time.sleep(0.4)
    press("wa")
    t.ok("  and the keys stay with the site", attr(tab, "site") == "wa", attr(tab, "site"))
    press(";")
    t.ok("the find bar opens", until(lambda: attr(tab, "open") == "bar.html"))
    time.sleep(0.4)
    press("walrus")
    t.ok("what is typed lands in its box", attr(tab, "query") == "walrus", attr(tab, "query"))
    t.ok("  and none of it in the site", attr(tab, "site") == "wa", attr(tab, "site"))
    t.ok("  and the word is selected", state(tab)["text"] == "walrus", state(tab))
    press("\r", 0.8)
    t.ok("Enter leaves the bar", attr(tab, "left") == "1")
    t.ok("  with the word still selected", state(tab)["text"] == "walrus", state(tab))
    t.ok("  and no selectionchange for it", attr(tab, "changes") == "0", attr(tab, "changes"))


def vimium(t, address):
    crx = work / f"{VIMIUM}.crx"
    url = ("https://clients2.google.com/service/update2/crx?response=redirect&prodversion=131.0"
           f"&acceptformat=crx2,crx3&x=id%3D{VIMIUM}%26uc")
    with urllib.request.urlopen(url, timeout=60) as r: crx.write_bytes(r.read())
    sv.cmd({"do": "ext-crx", "path": str(crx), "id": VIMIUM})
    t.ok("Vimium loads from its store package", loaded("Vimium"))
    tab = sv.sp("open", url=address)["resultID"]
    time.sleep(2)
    # A hidden page draws nothing, and Vimium waits for a drawn one.
    staged = work / "staged"
    staged.mkdir()
    sv.cmd({"do": "layershot", "path": str(staged / "a.png"), "stage": True, "frames": 1})
    # A page opened the moment Vimium has loaded can come up without it.
    for _ in range(4):
        keys_to(tab)
        press("/")
        if until(lambda: state(tab)["bar"], 3): break
        sv.ev(tab, "location.reload(); 1")
        time.sleep(3)
    t.ok("/ opens Vimium's find bar", state(tab)["bar"])
    time.sleep(0.5)

    def found(what, at, active=None):
        s = state(tab)
        good = s["text"] == "walrus" and s["at"] == at and s["seen"] and s["marked"] and (active is None or s["active"] == active)
        t.ok(what, good, s)
    press("walrus")
    time.sleep(0.3)
    found("a word typed is found and marked", "a")
    press("\r", 1)
    found("Enter leaves it marked", "a")
    t.ok("  and closes the bar", not state(tab)["bar"], state(tab))
    for what, key, at in [("n goes to the next", "n", "b"), ("n again, to one in a link", "n", "link"),
                          ("n again, to one off screen", "n", "c"), ("n goes round to the first", "n", "a"),
                          ("N goes back round to the last", "N", "c"), ("N again, to the one before", "N", "link")]:
        press(key, 0.6)
        found(what, at)
    press("/", 1)
    press("wal")
    t.ok("/ again finds anew", state(tab)["text"] == "wal", state(tab))
    press("\x1b", 1)
    s = state(tab)
    t.ok("Escape leaves, on the link that was found", not s["bar"] and s["active"] == "link" and s["text"] == "wal" and not s["marked"], s)


def main():
    t = sv.T()
    site = ThreadingHTTPServer(("127.0.0.1", 0), Site)
    threading.Thread(target=site.serve_forever, daemon=True).start()
    address = f"http://127.0.0.1:{site.server_port}/"
    try:
        sv.setup()
        sv.launch()
        sv.cmd({"do": "ext-answer", "answer": "yes"})
        finder(t, address)
        vimium(t, address)
    finally:
        sv.finish()
        site.shutdown()
        shutil.rmtree(work, ignore_errors=True)
    return t


if __name__ == "__main__":
    t = main()
    t.done()
    sys.exit(1 if t.failed else 0)
