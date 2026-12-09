#!/usr/bin/env python3
"""A wallet extension answers a site's connect (#1354), in a hidden probe.

Build first (`./build.sh`), then
`/usr/bin/python3 Tests/extension_wallet_connect.py [backpack.crx]`.
It runs a copy of build/Lun.app under a bundle id of its own, hidden, in
a world of its own with split_view.py's harness; the copy, its WebKit
folders and the world are removed afterwards.

Backpack, picked on a Solana site, left it on "Connecting…" with no
window or tab opened, even in a clean profile. This installs the store's
Backpack (downloaded, or the CRX named on the command line) with no
wallet in it, opens a local page that finds it the way the Solana wallet
adapter does (wallet-standard's app-ready event) and calls its
standard:connect. Chromium, with the same package and no wallet, rejects
that at once with "Not Connected". Checked, on a plain page and on one
whose policy refuses the extension's script (the browser then runs it),
four times each, as WebKit's order at a document's start varies:
the provider Backpack's content script puts in the page is there, the
connect is answered the same way, and the page finds no window.chrome,
which Backpack's script looks for. No wallet, key or funds are used.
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

sv.use("extension-wallet-connect")
BUNDLE = "com.lunbrowser.lun.walletconnect"
STORE_ID = "aflkmfhebedbjioipglgcbcmnbpgliof"
work = Path(tempfile.mkdtemp(prefix="search-walletconnect-"))

# The page a Solana dapp's wallet adapter amounts to: wallet-standard's
# register handshake, then standard:connect on the wallet named Backpack.
PAGE = """<!doctype html><title>wallet</title><p>wallet
<script nonce=abc>
window.__wallets = [];
const reg = { register: (w) => { window.__wallets.push(w); return () => {}; } };
window.addEventListener("wallet-standard:register-wallet", (e) => { try { e.detail(reg); } catch (_) {} });
window.dispatchEvent(new CustomEvent("wallet-standard:app-ready", { detail: reg }));
window.__result = "idle";
window.__state = () => JSON.stringify({ wallets: window.__wallets.map((w) => w.name),
  impl: !!window.__backpackWalletStandardImpl, result: window.__result });
window.__connect = () => {
  const w = window.__wallets.find((x) => x.name === "Backpack");
  if (!w) { window.__result = "no wallet"; return; }
  window.__result = "pending";
  w.features["standard:connect"].connect().then(
    (r) => { window.__result = "ok " + JSON.stringify((r.accounts || []).map((a) => a.address)); },
    (e) => { window.__result = "error " + String((e && e.message) || e); });
};
</script>"""


class Site(BaseHTTPRequestHandler):
    def do_GET(self):
        body = PAGE.encode()
        self.send_response(200); self.send_header("Content-Type", "text/html")
        if self.path == "/strict":
            # YouTube's, in short (as in extension_page_script.py).
            self.send_header("Content-Security-Policy", "script-src 'nonce-abc' 'strict-dynamic' https: http: 'unsafe-eval'")
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)

    def log_message(self, *a): pass


site = ThreadingHTTPServer(("127.0.0.1", 0), Site)
threading.Thread(target=site.serve_forever, daemon=True).start()


def probe_copy():
    app = work / "Lun.app"
    shutil.copytree(Path(sv.ROOT, "build", "Lun.app"), app, symlinks=True)
    subprocess.run(["/usr/libexec/PlistBuddy", "-c", f"Set :CFBundleIdentifier {BUNDLE}", str(app / "Contents/Info.plist")], check=True)
    (app / "Contents/embedded.provisionprofile").unlink(missing_ok=True)
    subprocess.run(["codesign", "-f", "-s", "-", "--entitlements", str(Path(sv.ROOT, "Search.entitlements")), "--deep", str(app)],
                   check=True, capture_output=True)
    return str(app)


def package():
    if len(sys.argv) > 1:
        return Path(sys.argv[1])
    crx = work / f"{STORE_ID}.crx"
    url = ("https://clients2.google.com/service/update2/crx?response=redirect&prodversion=149.0"
           f"&acceptformat=crx2,crx3&x=id%3D{STORE_ID}%26uc")
    with urllib.request.urlopen(url, timeout=60) as r:
        crx.write_bytes(r.read())
    return crx


def state(tab):
    got = sv.ev(tab, "window.__state ? window.__state() : null")
    return json.loads(got) if got else {}


def main():
    t = sv.T()
    crx = package()
    sv.APP = probe_copy()
    try:
        sv.setup()
        sv.launch()
        sv.cmd({"do": "ext-answer", "answer": "yes"})
        sv.cmd({"do": "ext-crx", "path": str(crx), "id": STORE_ID})
        ext = None
        for _ in range(120):
            ext = next((x for x in sv.cmd({"do": "extensions"})["extensions"] if x["id"] == STORE_ID and x["loaded"]), None)
            if ext:
                break
            time.sleep(0.25)
        t.ok("Backpack loads", ext is not None)
        if not ext:
            return t
        sv.cmd({"do": "ext-sites", "id": STORE_ID, "mode": "all"})
        time.sleep(1.5)

        for path in ("wallet", "strict") * 4:
            tab = sv.cmd({"do": "open", "url": f"http://127.0.0.1:{site.server_port}/{path}"})["id"]
            seen = {}
            for _ in range(60):
                seen = state(tab)
                if seen.get("impl") and seen.get("wallets"):
                    break
                time.sleep(0.25)
            t.ok(f"/{path}: the page finds Backpack, its provider in place",
                 "Backpack" in (seen.get("wallets") or []) and seen.get("impl") is True, seen)

            sv.ev(tab, "window.__connect(); 1")
            began = time.time()
            while time.time() - began < 20:
                seen = state(tab)
                if seen.get("result") not in ("pending", "idle", None):
                    break
                time.sleep(0.25)
            print(f"  /{path}: connect: {seen.get('result')!r} after {time.time() - began:.1f}s")
            t.ok(f"/{path}: connect is answered as in Chrome, not left on Connecting…",
                 seen.get("result") == "error Not Connected", seen)
            t.ok(f"/{path}: the page itself finds no window.chrome", sv.ev(tab, "'chrome' in window") is False)
        t.ok("nothing reached a screen", "onScreen" not in sv.cmd({"do": "probe"}))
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
