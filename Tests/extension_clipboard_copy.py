#!/usr/bin/env python3
"""Vimium's yy puts the page's address on the clipboard (#1358, upstream
Search #2311), in a hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/extension_clipboard_copy.py`.
It needs the network once, for Vimium's package from the Chrome Web Store.

Vimium copies from a page of its own framed in the website (its HUD): the
content script hears y y and posts the address to the frame, which calls
navigator.clipboard.writeText a moment later. Chrome lets a focused page
write; WebKit wants a key or click in that very frame first, so it turned
the copy down and nothing reached the clipboard. Lun now writes the text
itself when WebKit turns down an extension page's writeText, but only
within seconds of a real key or click, or for an extension with
clipboardWrite (ExtensionClipboard.swift).

A test run writes to a pasteboard of its own (ExtensionClipboard.board),
never the one you copy with. The general one is only watched: its change
count must not move.

Checked:
- a website's own writeText with no key or click writes nothing;
- an extension page's writeText with no key or click, from an extension
  without clipboardWrite, writes nothing;
- Vimium hears y y, and the page's address is on the clipboard.
"""
import json
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("ext-clipboard-copy")
work = Path(tempfile.mkdtemp(prefix="lun-clipboard-copy-"))
VIMIUM = "dbepggeogbaibhgnhhndojpepiihcmeb"
BOARD = "com.lunbrowser.lun.extension-clipboard-test"
HUD = "[...document.querySelectorAll('.vimium-reset')].some((e) => !!e.shadowRoot?.querySelector('iframe'))"

COPIER = {
    "manifest.json": json.dumps({
        "manifest_version": 3, "name": "Copier", "version": "1.0",
        "description": "A page that copies as it loads, with no key or click.",
    }),
    "page.html": "<!doctype html><title>copier</title><script src=page.js></script>",
    "page.js": """
setTimeout(() => navigator.clipboard.writeText('copier-without-input')
  .then(() => document.documentElement.dataset.result = 'wrote',
        (e) => document.documentElement.dataset.result = 'refused ' + e.name), 300);
""",
}


class Site(BaseHTTPRequestHandler):
    """A website that copies as it loads, with no key or click."""
    def do_GET(self):
        body = (b"<!doctype html><title>webcopy</title><script>setTimeout(() => navigator.clipboard.writeText('web-page-copy')"
                b".then(() => document.documentElement.dataset.result = 'wrote',"
                b" (e) => document.documentElement.dataset.result = 'refused ' + e.name), 300)</script>")
        self.send_response(200); self.send_header("Content-Type", "text/html"); self.send_header("Content-Length", str(len(body)))
        self.end_headers(); self.wfile.write(body)

    def log_message(self, *a): pass


def board(name=None):
    """A pasteboard's change count and, for the test one only, its text."""
    pick = f'$.NSPasteboard.pasteboardWithName("{name}")' if name else "$.NSPasteboard.generalPasteboard"
    text = "ObjC.unwrap(b.stringForType($.NSPasteboardTypeString)) || ''" if name else "''"
    js = f'ObjC.import("AppKit"); var b = {pick}; JSON.stringify({{count: b.changeCount, text: {text}}})'
    out = subprocess.run(["osascript", "-l", "JavaScript", "-e", js], capture_output=True, text=True).stdout
    return json.loads(out or "{}")


def clear_test_board():
    subprocess.run(["osascript", "-l", "JavaScript", "-e",
                    f'ObjC.import("AppKit"); $.NSPasteboard.pasteboardWithName("{BOARD}").clearContents; 1'],
                   capture_output=True)


def attr(tab, name):
    return sv.cmd({"do": "eval", "id": tab, "js": f"document.documentElement.dataset.{name} || ''"}).get("value") or ""


def loaded(name, within=40):
    for _ in range(within * 4):
        found = [x for x in sv.cmd({"do": "extensions"})["extensions"] if x["name"] == name and x["loaded"]]
        if found: return found[0]
        time.sleep(0.25)
    return None


def has_keys(tab):
    return next((x for x in sv.sp("state")["tabs"] if x["id"] == tab), {}).get("hasKeys") is True


def press(code, ch):
    sv.cmd({"do": "press", "code": code, "chars": ch, "mods": []})
    time.sleep(0.25)


def main():
    t = sv.T()
    crx = work / f"{VIMIUM}.crx"
    url = ("https://clients2.google.com/service/update2/crx?response=redirect&prodversion=131.0"
           f"&acceptformat=crx2,crx3&x=id%3D{VIMIUM}%26uc")
    with urllib.request.urlopen(url, timeout=60) as r: crx.write_bytes(r.read())
    copier = work / "copier"
    copier.mkdir()
    for name, body in COPIER.items(): (copier / name).write_text(body)
    site = ThreadingHTTPServer(("127.0.0.1", 0), Site)
    threading.Thread(target=site.serve_forever, daemon=True).start()
    clear_test_board()
    general = board()["count"]
    try:
        sv.setup()
        sv.launch()
        sv.cmd({"do": "ext-answer", "answer": "yes"})

        web = sv.sp("open", url=f"http://127.0.0.1:{site.server_port}/webcopy")["resultID"]
        time.sleep(2)
        t.ok("a website's copy with no key or click is refused", attr(web, "result").startswith("refused"), attr(web, "result"))
        t.ok("  and writes nothing", board(BOARD).get("text") == "", board(BOARD))

        sv.cmd({"do": "ext-folder", "path": str(copier), "yes": True})
        ext = loaded("Copier")
        t.ok("the copier extension loads", ext is not None)
        if ext:
            page = sv.cmd({"do": "ext-page", "id": ext["id"], "path": "page.html"})["id"]
            time.sleep(2)
            t.ok("an extension page's copy with no key or click is refused (no clipboardWrite)",
                 attr(page, "result").startswith("refused"), attr(page, "result"))
            t.ok("  and writes nothing", board(BOARD).get("text") == "", board(BOARD))

        sv.cmd({"do": "ext-crx", "path": str(crx), "id": VIMIUM})
        vimium = loaded("Vimium")
        t.ok("Vimium loads from its store package", vimium is not None)
        if not vimium: return t
        address = f"{sv.BASE}/site"
        tab = sv.page("site")
        time.sleep(2)
        # A page opened the moment Vimium has loaded can come up without it,
        # and y y then fails for a reason that isn't the clipboard: such a
        # page is loaded again. Its frame in the page says it heard y y.
        heard, text = False, ""
        for attempt in range(4):
            if attempt:
                sv.ev(tab, "location.reload();1")
                time.sleep(3)
            sv.cmd({"do": "click", "id": tab, "selector": "body"})
            time.sleep(0.4)
            if not has_keys(tab):
                sv.cmd({"do": "key", "id": tab, "text": ""})
            press(16, "y"); press(16, "y")
            time.sleep(2.5)
            text = board(BOARD).get("text") or ""
            heard = sv.ev(tab, HUD) is True
            if heard: break
        t.ok(f"Vimium hears y y (page load {attempt + 1})", heard)
        t.ok("Vimium's y y puts the page's address on the clipboard", text == address, repr(text))
    finally:
        sv.finish()
        site.shutdown()
        t.ok("the clipboard you copy with was never touched", board()["count"] == general)
        clear_test_board()
        shutil.rmtree(work, ignore_errors=True)
    return t


if __name__ == "__main__":
    t = main()
    t.done()
    sys.exit(1 if t.failed else 0)
