#!/usr/bin/env python3
"""A worker's tabs.sendMessage with both a frameId and a documentId reaches
the frame, as in Chrome, in a hidden probe (#1688).

Build first (`./build.sh`), then `python3 Tests/extension_send_document.py`.
It runs a copy of build/Lun.app under a bundle id of its own, hidden, in
a world of its own with split_view.py's harness; the copy, its WebKit
folders and the world are removed afterwards.

pCloud Pass fills a login this way: the worker sends the fill to the
field's frame by { frameId, documentId } from the sender of an earlier
message. WebKit threw on the pair, the extension caught it, and nothing
was filled. Checked: the message arrives, by the pair and by each alone.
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

sv.use("extension-send-document")
BUNDLE = "com.lunbrowser.lun.senddocument"
work = Path(tempfile.mkdtemp(prefix="search-senddocument-"))

FILES = {
    "manifest.json": json.dumps({
        "manifest_version": 3, "name": "Filler", "version": "1.0",
        "background": {"service_worker": "worker.js"},
        "content_scripts": [{"matches": ["<all_urls>"], "js": ["content.js"], "run_at": "document_end"}],
    }),
    "worker.js": """
chrome.runtime.onMessage.addListener((msg, sender) => {
  if (msg !== 'fill me') return;
  const tabId = sender.tab.id;
  const tries = [
    ['both', { frameId: sender.frameId, documentId: sender.documentId }],
    ['frame', { frameId: sender.frameId }],
    ['document', { documentId: sender.documentId }],
  ];
  for (const [via, options] of tries) {
    try {
      chrome.tabs.sendMessage(tabId, { via }, options).catch((e) => chrome.tabs.sendMessage(tabId, { failed: via + ': ' + e }));
    } catch (e) {
      chrome.tabs.sendMessage(tabId, { failed: via + ': ' + e });
    }
  }
});
""",
    "content.js": """
const say = (k, v) => document.documentElement.setAttribute('data-' + k, v);
chrome.runtime.onMessage.addListener((msg) => {
  if (msg.via) say('via-' + msg.via, '1');
  if (msg.failed) say('failed', (document.documentElement.getAttribute('data-failed') || '') + msg.failed + ';');
});
chrome.runtime.sendMessage('fill me');
say('ready', '1');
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
            ext = next((x for x in sv.cmd({"do": "extensions"})["extensions"] if x["name"] == "Filler" and x["loaded"]), None)
            if ext: break
            time.sleep(0.25)
        t.ok("the extension loads", ext is not None)
        if not ext: return t
        page = sv.page("site")
        for _ in range(40):
            if all(attr(page, "via-" + v) == "1" for v in ("both", "frame", "document")): break
            time.sleep(0.25)
        t.ok("its content script runs on the page", attr(page, "ready") == "1")
        t.ok("frameId and documentId together reach the frame", attr(page, "via-both") == "1", attr(page, "failed"))
        t.ok("frameId alone reaches the frame", attr(page, "via-frame") == "1", attr(page, "failed"))
        t.ok("documentId alone reaches the frame", attr(page, "via-document") == "1", attr(page, "failed"))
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
