#!/usr/bin/env python3
"""While one of an extension's own pages is open, its worker stays up
instead of being restarted every half minute (#1161).

Build first (`./build.sh`), then `python3 Tests/extension_page_keeps_worker.py`.
It runs a copy of build/Lun.app under a bundle id of its own, hidden, in a
world of its own with split_view.py's harness; the copy, its WebKit folders
and the world are removed afterwards. It takes about two minutes: WebKit
unloads an idle worker after about half a minute.

WebKit starts the next worker in the process of a page the extension has
open, and each start there leaves the last one behind: the process grew by
the worker's whole size every half minute (Tampermonkey's, to 2.9 GB in
3.5 hours). An open page now keeps its worker from going idle. The worker
here holds about 20 MB and says when it started.
"""
import json
import re
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("bug-page-keeps-worker")
BUNDLE = "com.lunbrowser.lun.pagekeepsworker"
work = Path(tempfile.mkdtemp(prefix="search-pagekeepsworker-"))
WORKER = """
globalThis.junk = Array.from({ length: 200000 }, (_, i) => ({ i, s: "x".repeat(64) + i }));
const started = Date.now();
chrome.runtime.onMessage.addListener((m, s, reply) => { if (m && m.hi) reply({ started }); });
"""
PAGE = """<!doctype html><meta charset=utf-8><title>settings</title><p>settings
<script src="page.js"></script>"""
ASK = """
window.ask = () => {
  window.__r = null;
  chrome.runtime.sendMessage({ hi: 1 }).then((r) => { window.__r = JSON.stringify(r); }, (e) => { window.__r = "error " + e; });
  return 1;
};
"""
FILES = {
    "manifest.json": json.dumps({"manifest_version": 3, "name": "Kept worker", "version": "1.0",
                                 "background": {"service_worker": "worker.js"}}),
    "worker.js": WORKER,
    "page.html": PAGE,
    "page.js": ASK,
}
IDLE = 45


def probe_copy():
    app = work / "Lun.app"
    shutil.copytree(Path(sv.ROOT, "build", "Lun.app"), app, symlinks=True)
    subprocess.run(["/usr/libexec/PlistBuddy", "-c", f"Set :CFBundleIdentifier {BUNDLE}", str(app / "Contents/Info.plist")], check=True)
    (app / "Contents/embedded.provisionprofile").unlink(missing_ok=True)
    subprocess.run(["codesign", "-f", "-s", "-", "--entitlements", str(Path(sv.ROOT, "Search.entitlements")), "--deep", str(app)],
                   check=True, capture_output=True)
    return str(app)


def footprint(pid):
    out = subprocess.run(["footprint", "-p", str(pid)], capture_output=True, text=True).stdout
    m = re.search(r"Footprint:\s+([\d.]+)\s+(KB|MB|GB)", out)
    if not m:
        return None
    return float(m.group(1)) * {"KB": 1 / 1024, "MB": 1, "GB": 1024}[m.group(2)]


def ask(tid):
    sv.ev(tid, "ask()")
    for _ in range(80):
        r = sv.ev(tid, "window.__r")
        if r:
            return json.loads(r) if r.startswith("{") else r
        time.sleep(0.25)
    return None


def main():
    t = sv.T()
    folder = work / "ext"
    folder.mkdir(parents=True)
    for name, body in FILES.items():
        (folder / name).write_text(body)
    sv.APP = probe_copy()
    try:
        sv.setup()
        sv.launch()
        sv.cmd({"do": "ext-folder", "path": str(folder), "yes": True})
        ext = None
        for _ in range(60):
            ext = next((x for x in sv.cmd({"do": "extensions"})["extensions"] if x["name"] == "Kept worker" and x["loaded"]), None)
            if ext:
                break
            time.sleep(0.25)
        t.ok("the extension loads", ext is not None)
        if not ext:
            return t
        page = sv.cmd({"do": "ext-page", "id": ext["id"], "path": "page.html"})
        tid, pid = page["id"], page.get("process")
        for _ in range(40):
            if sv.ev(tid, "typeof ask === 'function'"):
                break
            time.sleep(0.25)
        first = ask(tid)
        t.ok("the worker answers the page", isinstance(first, dict), first)
        if not isinstance(first, dict):
            return t
        before = footprint(pid)
        answers = []
        for _ in range(2):
            time.sleep(IDLE)
            answers.append(ask(tid))
        after = footprint(pid)
        t.ok("past WebKit's idle time, twice, it is the same worker",
             all(isinstance(a, dict) and a.get("started") == first["started"] for a in answers), [first] + answers)
        t.ok("and the page's process doesn't grow by a worker a start",
             before is not None and after is not None and after - before < 25, f"{before} MB -> {after} MB")
    finally:
        sv.finish()
        for kind in ("WebKit", "Caches", "HTTPStorages"):
            shutil.rmtree(Path.home() / "Library" / kind / BUNDLE, ignore_errors=True)
        subprocess.run(["/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister", "-u", sv.APP], capture_output=True)
        shutil.rmtree(work, ignore_errors=True)
    return t


if __name__ == "__main__":
    t = main()
    t.done()
    sys.exit(1 if t.failed else 0)
