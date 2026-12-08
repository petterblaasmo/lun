#!/usr/bin/env python3
"""chrome.permissions takes ws, wss and ftp patterns, as Chrome does
(#1218).

Build first (`./build.sh`), then `python3 Tests/extension_permission_schemes.py`.
It runs a copy of build/Lun.app under a bundle id of its own, hidden, in a
world of its own with split_view.py's harness; the copy, its WebKit folders
and the world are removed afterwards.

WebKit throws on any pattern that isn't for a web page, and with it the
whole request or check. Proton VPN asks for its sites with ws://, wss:// and
ftp:// among them, so its popup's request threw, it never saw its sites
given, and it stayed on asking for them instead of going on to its sign-in.
An extension page here asks the same.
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

sv.use("bug-permission-schemes")
BUNDLE = "com.lunbrowser.lun.permissionschemes"
work = Path(tempfile.mkdtemp(prefix="search-permissionschemes-"))
# Proton VPN's own list, which it asks for with "proxy".
ORIGINS = ["http://*/*", "https://*/*", "ftp://*/*", "ws://*/*", "wss://*/*",
           "https://account.protonvpn.com/*", "https://account.proton.me/*"]
FILES = {
    "manifest.json": json.dumps({
        "manifest_version": 3, "name": "Schemes", "version": "1.0",
        "host_permissions": ["http://*/*", "https://*/*"],
        "permissions": ["storage"],
    }),
    "page.html": "<!doctype html><p>schemes",
}
ASK = """(async () => {
  const out = {};
  const ask = async (name, f) => { try { out[name] = await f(); } catch (e) { out[name] = "threw: " + (e && e.message || e); } };
  await ask("contains", () => chrome.permissions.contains({ origins: %s }));
  await ask("request", () => chrome.permissions.request({ origins: %s }));
  await ask("containsAfter", () => chrome.permissions.contains({ origins: %s }));
  await ask("socketOnly", () => chrome.permissions.contains({ origins: ["wss://example.com/*"] }));
  await ask("ftpOnly", () => chrome.permissions.contains({ origins: ["ftp://*/*"] }));
  await ask("callback", () => new Promise((resolve) => chrome.permissions.contains({ origins: ["ws://*/*"] },
    (v) => resolve(chrome.runtime.lastError ? "lastError: " + chrome.runtime.lastError.message : v))));
  window.__schemes = JSON.stringify(out);
})(); 1""" % (json.dumps(ORIGINS), json.dumps(ORIGINS), json.dumps(ORIGINS))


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
    folder.mkdir()
    for name, body in FILES.items():
        (folder / name).write_text(body)
    sv.APP = probe_copy()
    try:
        sv.setup()
        sv.launch()
        sv.cmd({"do": "ext-answer", "answer": "yes"})
        sv.cmd({"do": "ext-folder", "path": str(folder), "yes": True})
        ext = None
        for _ in range(60):
            ext = next((x for x in sv.cmd({"do": "extensions"})["extensions"] if x["name"] == "Schemes" and x["loaded"]), None)
            if ext:
                break
            time.sleep(0.25)
        t.ok("the extension loads", ext is not None)
        if not ext:
            return t
        tid = sv.cmd({"do": "ext-page", "id": ext["id"], "path": "page.html"})["id"]
        time.sleep(2)
        sv.ev(tid, ASK)
        got = None
        for _ in range(40):
            got = json.loads(sv.ev(tid, "window.__schemes || 'null'") or "null")
            if got:
                break
            time.sleep(0.25)
        t.ok("the page asked", got is not None)
        if not got:
            return t
        t.ok("contains() with ws, wss and ftp among its sites answers, and yes for sites it holds", got.get("contains") is True, got)
        t.ok("request() with them answers yes", got.get("request") is True, got)
        t.ok("…and contains() still says yes after", got.get("containsAfter") is True, got)
        t.ok("a wss site is held as its https site is", got.get("socketOnly") is True, got)
        t.ok("ftp, which WebKit has none of, doesn't throw", got.get("ftpOnly") is True, got)
        t.ok("the callback form answers with no lastError", got.get("callback") is True, got)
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
