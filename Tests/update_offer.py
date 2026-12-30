#!/usr/bin/env python3
"""A newer Lun is offered, and only one Lun's own release says is there, in a
hidden probe (Updater.swift).

Build first (`./build.sh debug`), then `python3 Tests/update_offer.py`. It
runs a copy of build/Lun.app that says it is an old build, under a bundle id
of its own, hidden, in a world of its own with split_view.py's harness; the
copy, its WebKit folders and the world are removed afterwards.

A Lun nobody can update is a Lun nobody can mend, and the feed is read by
people's Luns alone: nothing else here asks for one. Two feeds are served
from this Mac, each naming a newer build:

- one nobody signed, as somebody in between could make up: it is asked for in
  its signed form, and nothing is offered;
- the newest release's own, copied: signed, but its files lie on another host
  than it came from, so nothing is offered.

Then the newest release's own feed where it lies on GitHub, read by this
build: its signature holds, its version is offered, and the Lun menu says
Download Update…: this copy is signed by nobody, so nothing is swapped in,
or fetched. That part, and the second feed, need github.com, and are skipped
without it.
"""
import http.client
import io
import json
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import urllib.request
import zipfile
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("update-offer")
BUNDLE = "com.lunbrowser.lun.updateoffer"
NEWEST = "https://github.com/petterblaasmo/lun/releases/latest/download/appcast.json"
work = Path(tempfile.mkdtemp(prefix="lun-update-offer-"))


def old_copy():
    """The build, saying it is the first there ever was."""
    app = work / "Lun.app"
    shutil.copytree(Path(sv.ROOT, "build", "Lun.app"), app, symlinks=True)
    info = app / "Contents/Info.plist"
    says = plistlib.loads(info.read_bytes())
    says.update(CFBundleIdentifier=BUNDLE, CFBundleVersion="1", CFBundleShortVersionString="0.0.1")
    info.write_bytes(plistlib.dumps(says))
    (app / "Contents/embedded.provisionprofile").unlink(missing_ok=True)
    subprocess.run(["codesign", "-f", "-s", "-", "--entitlements", str(Path(sv.ROOT, "Search.entitlements")), "--deep", str(app)],
                   check=True, capture_output=True)
    return str(app)


def newest():
    """The newest release's signed feed as it lies on GitHub, or None."""
    try:
        with urllib.request.urlopen(NEWEST + ".zip", timeout=15) as r:
            return r.read()
    except (OSError, http.client.HTTPException) as error:
        print(f"  skip  the newest release's own feed: {error}")
        return None


class Feeds(BaseHTTPRequestHandler):
    """/unsigned and /copied, each as Lun asks for it: its .zip."""
    copied = b""
    asked = []

    def do_GET(self):
        self.asked.append(self.path)
        body = b""
        if self.path == "/unsigned/appcast.json.zip":
            out = io.BytesIO()
            with zipfile.ZipFile(out, "w") as z:
                z.writestr("appcast.json", json.dumps({
                    "version": "99.0", "build": 999999999999, "sha256": "0" * 64, "dmgSha256": "0" * 64, "notes": "Made up",
                    "url": f"http://127.0.0.1:{self.server.server_port}/Lun.zip",
                    "dmg": f"http://127.0.0.1:{self.server.server_port}/Lun.dmg"}))
            body = out.getvalue()
        elif self.path == "/copied/appcast.json.zip":
            body = self.copied
        self.send_response(200 if body else 404)
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)

    def log_message(self, *a): pass


def launch(feed):
    """Started hidden, reading `feed` (SEARCH_FEED: a test run has none otherwise)."""
    os.environ["SEARCH_FEED"] = feed
    sv.launch()


def update(action="look"):
    return sv.cmd({"do": "update", "action": action})


def checked(within=20):
    """Asks as Check for Updates… does, and what came of it."""
    update("check")
    until = time.time() + within
    while update()["checking"] and time.time() < until: time.sleep(0.2)
    time.sleep(0.5)
    return update()["stage"]


def lun_menu():
    return [item for items in sv.cmd({"do": "menus"})["menus"].values() for item in items if "Update" in item]


def main():
    t = sv.T()
    server = ThreadingHTTPServer(("127.0.0.1", 0), Feeds)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    here = f"http://127.0.0.1:{server.server_port}"
    signed = newest()
    Feeds.copied = signed or b""
    sv.APP = old_copy()
    try:
        sv.setup()
        launch(f"{here}/unsigned/appcast.json")
        stage = checked()
        t.ok("the feed is asked for as it was signed", "/unsigned/appcast.json.zip" in Feeds.asked, Feeds.asked)
        t.ok("a feed nobody signed offers nothing", stage == "none", stage)
        t.ok("… and nothing it names is fetched", not any(p.startswith("/Lun") for p in Feeds.asked), Feeds.asked)
        sv.quit()

        if signed:
            launch(f"{here}/copied/appcast.json")
            stage = checked()
            t.ok("the real feed handed on by another host is read", "/copied/appcast.json.zip" in Feeds.asked, Feeds.asked)
            t.ok("… and offers nothing", stage == "none", stage)
            t.ok("no update in the menus", not [m for m in lun_menu() if "Check" not in m], lun_menu())
            sv.quit()

            launch(NEWEST)
            stage = checked(40)
            t.ok("the newest release is offered to an old build", stage.startswith("offered("), stage[:200])
            t.ok("… by the version its feed says", 'version: "' in stage and "github.com/petterblaasmo/lun/releases/download/" in stage,
                 stage[:300])
            menu = lun_menu()
            t.ok("… and the menu says so", "Download Update…" in menu, menu)
    finally:
        server.shutdown()
        sv.finish()
        shutil.rmtree(work, ignore_errors=True)
        home = Path.home() / "Library"
        for left in (home / "WebKit" / BUNDLE, home / "Caches" / BUNDLE, home / "HTTPStorages" / BUNDLE):
            shutil.rmtree(left, ignore_errors=True)
        subprocess.run(["defaults", "delete", BUNDLE], capture_output=True)
    t.done()
    return 1 if t.failed else 0


if __name__ == "__main__":
    sys.exit(main())
