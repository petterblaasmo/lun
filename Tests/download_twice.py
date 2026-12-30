#!/usr/bin/env python3
"""A file asked for when it is here already, or on its way
(SameDownload.swift), and what files that come in are called
(DownloadNames.swift), in a hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/download_twice.py`
from a worktree. Links on a local page are clicked; the server counts what
is asked for, and the probe's Downloads folder is read back. The question is
put up as the sheet it is, hidden with its window, and answered by its own
keys and buttons through bench `downloads-again`. With PICTURES=<folder>, the
question is drawn there, and the downloads card with the row that is lit,
light and dark. Every name and site is made up. Nothing is brought forward.
"""
import os
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("download-twice")
t = sv.T()

ASKED = []
LOCK = threading.Lock()
LET_GO = threading.Event()
TOGETHER = threading.Barrier(2)
MARK = "%E2%80%AE"  # U+202E, what follows it is written right to left

# path: (Content-Disposition, bytes)
FILES = {
    "/fjordkart.pdf": ('attachment; filename="fjordkart-2026.pdf"', 180_000),
    "/film.mov": ('attachment; filename="Fjord fra lufta.mov"', 48 * 1024 * 1024),
    "/one": ('attachment; filename="bilde.png"', 70_000),
    "/two": ('attachment; filename="bilde.png"', 80_000),
    "/bill": (f"attachment; filename*=UTF-8''faktura{MARK}fdp.app", 9_000),
}


class Files(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def do_GET(self):
        with LOCK:
            ASKED.append(self.path)
        if self.path == "/page":
            # The two of one name as downloads from the start: a page on its way
            # is let go of for the next one clicked.
            links = "".join(f"<p><a id='{p.strip('/').split('.')[0]}' href='{p}'{' download' if p in ('/one', '/two') else ''}>{p}</a>" for p in FILES)
            body = f"<!doctype html><title>Fjordkart</title>{links}".encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if self.path not in FILES:
            return self.send_error(404)
        named, size = FILES[self.path]
        if self.path in ("/one", "/two"):
            TOGETHER.wait(20)
        self.send_response(200)
        self.send_header("Content-Type", "application/octet-stream")
        self.send_header("Content-Disposition", named)
        self.send_header("Content-Length", str(size))
        self.end_headers()
        try:
            if self.path == "/film.mov":
                # Two thirds, and the rest once the test has looked.
                part = size * 2 // 3
                self.wfile.write(bytes(part))
                LET_GO.wait(120)
                size -= part
            self.wfile.write(bytes(size))
        except OSError:
            pass

    def log_message(self, *a):
        pass


srv = ThreadingHTTPServer(("127.0.0.1", 0), Files)
srv.daemon_threads = True
threading.Thread(target=srv.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{srv.server_port}"
FOLDER = Path(sv.SUPPORT) / "Downloads"


def again(**f):
    return sv.cmd({"do": "downloads-again", **f})


def rows():
    return sv.cmd({"do": "downloads-rows"})


def files():
    return sorted(p.name for p in FOLDER.iterdir()) if FOLDER.exists() else []


def count(path):
    with LOCK:
        return ASKED.count(path)


def until(what, seconds=20):
    end = time.time() + seconds
    while time.time() < end:
        got = what()
        if got:
            return got
        time.sleep(0.05)
    return what()


def click(tab, link):
    t.ok(f"{link}: a link to click", until(lambda: sv.ev(tab, f"!!document.getElementById('{link}')")))
    sv.ev(tab, f"document.getElementById('{link}').click(); 0")


def pictured(name, path, light=None):
    folder = os.environ.get("PICTURES")
    if not folder:
        return
    os.makedirs(folder, exist_ok=True)
    for look in ("light", "dark"):
        sv.cmd({"do": "downloads-hover", "appearance": look})
        time.sleep(0.8)
        if light is not None:
            again(light=light)
            time.sleep(0.4)
        sv.cmd({**path, ("picture" if path["do"] == "downloads-hover" else "path"): f"{folder}/{name}-{look}.png"})
        t.ok(f"{name} pictured in {look}", Path(f"{folder}/{name}-{look}.png").exists())
    sv.cmd({"do": "downloads-hover", "appearance": "light"})


try:
    # As the app has it (RetiredSettings.fixed, not applied on test runs):
    # the button always there, and Downloads opening as its card.
    sv.setup(**{"downloads.button": True})
    subprocess.run(["defaults", "write", sv.SUITE, "downloads.open", "-string", "popover"])
    sv.launch()
    tab = sv.sp("open", url=f"{BASE}/page")["resultID"]
    time.sleep(1)
    sv.cmd({"do": "downloads-hover", "stage": True})

    print("here since before")
    click(tab, "fjordkart")
    t.ok("comes in the first time, unasked", until(lambda: files() == ["fjordkart-2026.pdf"] and not rows()["rows"]), (files(), rows()))
    again(answer="card")
    click(tab, "fjordkart")
    st = until(lambda: (lambda s: s if s["up"] else None)(again())) or again()
    t.ok("asked about the second time", st.get("title") == "Download “fjordkart-2026.pdf” again?", st)
    t.ok("says when and where", st.get("detail") == "Downloaded just now, and still in Downloads.", st)
    t.ok("three answers", (st.get("confirm"), st.get("other"), st.get("cancel")) == ("Show in Finder", "Download Again", "Cancel"), st)
    t.ok("nothing waits behind it", not rows()["rows"], rows())
    again(press="escape")
    time.sleep(0.5)
    t.ok("Escape: nothing more", files() == ["fjordkart-2026.pdf"] and not again()["up"] and len(rows()["completed"]) == 1, files())
    click(tab, "fjordkart")
    until(lambda: again()["up"])
    again(press="return")
    t.ok("Return: shown in the Finder", [Path(p).name for p in again()["shown"]] == ["fjordkart-2026.pdf"], again())
    t.ok("and not fetched again", files() == ["fjordkart-2026.pdf"], files())
    click(tab, "fjordkart")
    until(lambda: again()["up"])
    asked = count("/fjordkart.pdf")
    again(press="other")
    t.ok("Download Again: a second file", until(lambda: files() == ["fjordkart-2026 2.pdf", "fjordkart-2026.pdf"] and not rows()["rows"]), files())
    t.ok("asked for anew, once", count("/fjordkart.pdf") == asked + 1, (asked, count("/fjordkart.pdf")))
    t.ok("and not asked about", not again()["up"], again())

    # The card about yesterday's file, for its picture.
    again(keep={"name": "fjordkart-2026.pdf", "from": "kart.example", "address": f"{BASE}/fjordkart.pdf", "bytes": 180_000, "days": 1})
    click(tab, "fjordkart")
    st = until(lambda: (lambda s: s if s["up"] else None)(again())) or again()
    t.ok("yesterday's is said to be", "yesterday" in st.get("detail", ""), st)
    pictured("question", {"do": "downloads-again"})
    again(press="escape")
    again(answer="cancel")

    print("still coming in")
    click(tab, "film")
    until(lambda: any(r["completed"] > 0 for r in rows()["rows"]))
    click(tab, "film")
    st = until(lambda: (lambda s: s if any(s["lit"]) else None)(again())) or again()
    t.ok("its row lit", st["lit"] == [True], st)
    t.ok("Downloads open on it", st["hanging"], st)
    t.ok("one row", len(rows()["rows"]) == 1, rows())
    t.ok("said in a line, after the one that is up", until(lambda: again()["line"] == "Already downloading Fjord fra lufta.mov", 6), again())
    t.ok("the page still in front", sv.sp("state")["activeID"] == tab, sv.sp("state").get("activeID"))
    time.sleep(0.6)
    pictured("coming-in", {"do": "downloads-hover"}, light=0)
    t.ok("lit for a moment", until(lambda: again()["lit"] == [False], 6), again())
    LET_GO.set()
    t.ok("comes in once", until(lambda: not rows()["rows"], 60) and files().count("Fjord fra lufta.mov") == 1
         and "Fjord fra lufta 2.mov" not in files(), (files(), rows()))

    print("names")
    click(tab, "one")
    click(tab, "two")
    until(lambda: {"bilde.png", "bilde 2.png"} <= set(files()) and not rows()["rows"])
    sizes = sorted((FOLDER / n).stat().st_size for n in files() if n.startswith("bilde"))
    t.ok("two of one name at once: two whole files", sizes == [70_000, 80_000], (files(), rows()))
    click(tab, "bill")
    until(lambda: any(n.startswith("faktura") for n in files()) and not rows()["rows"])
    t.ok("a hidden direction mark shows", "faktura_fdp.app" in files(), files())
finally:
    LET_GO.set()
    t.done()
    sv.finish()
    srv.shutdown()
sys.exit(1 if t.failed else 0)
