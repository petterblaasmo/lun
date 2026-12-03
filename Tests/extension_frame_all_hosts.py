#!/usr/bin/env python3
"""An extension's frame inside a website asks for every HTTPS site from a
click, and gets it once you say yes (#430), in a hidden probe.

The extension names `https://*/*` as an optional host permission, holds
none, and its content script puts a page of its own in a frame over the
site. The frame's button calls `chrome.permissions.request` for every HTTPS
site straight from its click. Search awaited a check of its own first, which
cost WebKit the click: the request failed with "Must be called during a user
gesture". Called at once, WebKit answered yes and put the question off, so
the extension still had no other HTTPS site.

Checked, with Search answering the question yes: the request answers true,
`permissions.contains` then holds a second HTTPS site, and Settings' Runs on
lists every HTTPS site as granted.

Build first (`./build.sh`), then `python3 Tests/extension_frame_all_hosts.py`.
Hidden, in a world of its own (split_view.py's harness); the app copy, its
WebKit folders and the world are removed afterwards.
"""
import json
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("extension-frame-all-hosts")
BUNDLE = "com.lunbrowser.lun.frameallhosts"
work = Path(tempfile.mkdtemp(prefix="search-frameallhosts-"))

FILES = {
    "manifest.json": json.dumps({
        "manifest_version": 3, "name": "Frame asks", "version": "1.0",
        "optional_host_permissions": ["https://*/*"],
        "content_scripts": [{"matches": ["http://127.0.0.1/*"], "js": ["content.js"], "run_at": "document_idle"}],
        "web_accessible_resources": [{"resources": ["ask.html", "ask.js"], "matches": ["<all_urls>"]}],
    }),
    "content.js": """
const say = (k, v) => document.documentElement.setAttribute('data-' + k, v);
window.addEventListener('message', (e) => { if (e.data && e.data.asked) say('asked', JSON.stringify(e.data.asked)); });
const frame = document.createElement('iframe');
frame.id = 'ask';
frame.src = chrome.runtime.getURL('ask.html');
frame.style.cssText = 'position:fixed;top:40px;left:40px;width:300px;height:120px;border:0;z-index:99999';
frame.addEventListener('load', () => say('ready', '1'));
document.documentElement.appendChild(frame);
""",
    "ask.html": "<!doctype html><body style='margin:0'><button id=go style='width:300px;height:120px'>Allow all sites</button><script src=ask.js></script></body>",
    "ask.js": """
document.getElementById('go').addEventListener('click', () => {
  chrome.permissions.request({ origins: ['https://*/*'] }).then(
    async (v) => [String(v), await chrome.permissions.contains({ origins: ['https://second.example/*'] })],
    (e) => ['error: ' + (e && e.message), false]
  ).then((asked) => parent.postMessage({ asked }, '*'));
});
""",
}


def probe_copy():
    app = work / "Lun.app"
    shutil.copytree(Path(sv.ROOT, "build", "Lun.app"), app, symlinks=True)
    subprocess.run(["/usr/libexec/PlistBuddy", "-c", f"Set :CFBundleIdentifier {BUNDLE}", str(app / "Contents/Info.plist")], check=True)
    (app / "Contents/embedded.provisionprofile").unlink(missing_ok=True)
    subprocess.run(["codesign", "-f", "-s", "-", "--entitlements", str(Path(sv.ROOT, "Search.entitlements")), "--deep", str(app)],
                   check=True, capture_output=True)
    return str(app)


def attr(page, name):
    return sv.cmd({"do": "eval", "id": page, "js": f"document.documentElement.getAttribute('data-{name}') || ''"}).get("value")


def main():
    t = sv.T()
    folder = work / "ext"
    folder.mkdir()
    for name, body in FILES.items(): (folder / name).write_text(body)
    sv.APP = probe_copy()
    try:
        sv.setup()
        sv.launch()
        sv.cmd({"do": "ext-answer", "answer": "yes"})
        sv.cmd({"do": "ext-folder", "path": str(folder), "yes": True})
        ext = None
        for _ in range(60):
            ext = next((x for x in sv.cmd({"do": "extensions"})["extensions"] if x["name"] == "Frame asks" and x["loaded"]), None)
            if ext: break
            time.sleep(0.25)
        t.ok("the extension loads", ext is not None)
        if not ext: return t
        t.ok("it holds no HTTPS site yet", not any(p.startswith("https://*") for p in sv.cmd({"do": "ext-sites", "id": ext["id"]})["granted"]))
        page = sv.page("site")
        for _ in range(40):
            if attr(page, "ready") == "1": break
            time.sleep(0.25)
        t.ok("its frame is in the site", attr(page, "ready") == "1")
        # A real click, on the frame's button, which fills the frame.
        sv.cmd({"do": "tap", "id": page, "selector": "#ask"})
        asked = ""
        for _ in range(40):
            asked = attr(page, "asked")
            if asked: break
            time.sleep(0.25)
        said = json.loads(asked) if asked else None
        t.ok("the request from the frame's click answers true", said is not None and said[0] == "true", asked)
        t.ok("a second HTTPS site is the extension's then", said is not None and said[1] is True, asked)
        granted = sv.cmd({"do": "ext-sites", "id": ext["id"]})["granted"]
        t.ok("Runs on lists every HTTPS site as granted", any(p.startswith("https://*") for p in granted), granted)
    finally:
        sv.finish()
        for kind in ("WebKit", "Caches", "HTTPStorages"):
            shutil.rmtree(Path.home() / "Library" / kind / BUNDLE, ignore_errors=True)
        shutil.rmtree(work, ignore_errors=True)
    return t


if __name__ == "__main__":
    t = main()
    t.done()
    sys.exit(1 if t.failed else 0)
