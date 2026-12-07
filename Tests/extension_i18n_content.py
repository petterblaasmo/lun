#!/usr/bin/env python3
"""A content script that reads chrome.i18n.getMessage loose gets its text,
and one that makes a mouse event as Chrome's extensions do sends it (#1221).

Build first (`./build.sh`), then `python3 Tests/extension_i18n_content.py`.
It runs a copy of build/Lun.app under a bundle id of its own, hidden, in a
world of its own with split_view.py's harness; the copy, its WebKit folders
and the world are removed afterwards.

WebKit's getMessage answers null when called off its object, as in
`const t = chrome.i18n.getMessage; t("key")`. The shim binds it, but only
in the part of itself extension pages and workers run, not in the part
content scripts get. Vimium C reads every string that way in its content
script, among them the pattern it rewrites its own style sheet with: empty,
it matched between every character, the sheet came out unreadable, and its
link hints had no style and did nothing. A small extension's content script
here reads its strings the same way.

Vimium C's Chrome build also makes an InputDeviceCapabilities, which WebKit
never had, for every mouse event it sends: a hint picked threw before its
click, silently. The content script here makes one too.
"""
import http.server
import json
import shutil
import socketserver
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("bug-i18n-content")
BUNDLE = "com.lunbrowser.lun.i18ncontent"
work = Path(tempfile.mkdtemp(prefix="search-i18ncontent-"))
READ = """
const own = chrome.i18n.getMessage, theirs = (globalThis.browser || chrome).i18n.getMessage;
const language = chrome.i18n.getUILanguage;
document.documentElement.dataset.read = JSON.stringify({
  loose: own("hello"), looseBrowser: theirs("hello"), pattern: own("pattern"),
  bound: chrome.i18n.getMessage("hello"), empty: own(""), language: language(),
  clicked: (() => {
    try {
      // As Vimium C's Chrome build makes each mouse event it sends.
      const caps = new InputDeviceCapabilities({ firesTouchEvents: false });
      let got = false;
      document.body.addEventListener("click", () => { got = true; }, { once: true });
      document.body.dispatchEvent(new MouseEvent("click", { bubbles: true, sourceCapabilities: caps }));
      return got;
    } catch (e) { return String(e); }
  })(),
});
"""
FILES = {
    "manifest.json": json.dumps({
        "manifest_version": 3, "name": "Loose strings", "version": "1.0", "default_locale": "en",
        "host_permissions": ["http://127.0.0.1/*"],
        "content_scripts": [{"matches": ["http://127.0.0.1/*"], "js": ["read.js"], "run_at": "document_end"}],
    }),
    "_locales/en/messages.json": json.dumps({
        "hello": {"message": "Hello from the extension"},
        "pattern": {"message": "0\\.01|/\\*!DPI\\*/[\\d.]+"},
    }),
    "read.js": READ,
}


class Page(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.end_headers()
        self.wfile.write(b"<!doctype html><title>page</title><p>a page")

    def log_message(self, *a):
        pass


def probe_copy():
    app = work / "Lun.app"
    shutil.copytree(Path(sv.ROOT, "build", "Lun.app"), app, symlinks=True)
    subprocess.run(["/usr/libexec/PlistBuddy", "-c", f"Set :CFBundleIdentifier {BUNDLE}", str(app / "Contents/Info.plist")], check=True)
    (app / "Contents/embedded.provisionprofile").unlink(missing_ok=True)
    subprocess.run(["codesign", "-f", "-s", "-", "--entitlements", str(Path(sv.ROOT, "Search.entitlements")), "--deep", str(app)],
                   check=True, capture_output=True)
    return str(app)


def main():
    t = sv.T()
    folder = work / "ext"
    for name, body in FILES.items():
        (folder / name).parent.mkdir(parents=True, exist_ok=True)
        (folder / name).write_text(body)
    server = socketserver.TCPServer(("127.0.0.1", 0), Page)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    sv.APP = probe_copy()
    try:
        sv.setup()
        sv.launch()
        sv.cmd({"do": "ext-folder", "path": str(folder), "yes": True})
        ext = None
        for _ in range(60):
            ext = next((x for x in sv.cmd({"do": "extensions"})["extensions"] if x["name"] == "Loose strings" and x["loaded"]), None)
            if ext:
                break
            time.sleep(0.25)
        t.ok("the extension loads", ext is not None)
        if not ext:
            return t
        tid = sv.sp("open", url=f"http://127.0.0.1:{server.server_address[1]}/")["resultID"]
        read = None
        for _ in range(40):
            read = json.loads(sv.ev(tid, "document.documentElement.dataset.read || 'null'") or "null")
            if read:
                break
            time.sleep(0.25)
        # A function that answers undefined leaves its key out of the JSON.
        t.ok("the content script ran", read is not None)
        if not read:
            return t
        t.ok("a loose chrome.i18n.getMessage answers in a content script", read.get("loose") == "Hello from the extension", read)
        t.ok("…and a loose browser.i18n.getMessage", read.get("looseBrowser") == "Hello from the extension", read)
        t.ok("…a pattern, as Vimium C reads its own", read.get("pattern") == "0\\.01|/\\*!DPI\\*/[\\d.]+", read)
        t.ok("…as one called on its object does", read.get("bound") == "Hello from the extension", read)
        t.ok("getMessage(\"\") is \"\", as in Chrome", read.get("empty") == "", read)
        t.ok("a loose getUILanguage answers", bool(read.get("language")), read)
        t.ok("a click made with InputDeviceCapabilities, as Vimium C makes one, is sent", read.get("clicked") is True, read)
    finally:
        sv.finish()
        server.shutdown()
        for kind in ("WebKit", "Caches", "HTTPStorages"):
            shutil.rmtree(Path.home() / "Library" / kind / BUNDLE, ignore_errors=True)
        subprocess.run(["/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister", "-u", sv.APP], capture_output=True)
        shutil.rmtree(work, ignore_errors=True)
    return t


if __name__ == "__main__":
    t = main()
    t.done()
    sys.exit(1 if t.failed else 0)
