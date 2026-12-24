#!/usr/bin/env python3
"""Downloads that fail on an external drive, then Resume and Retry (#1749),
in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/download_external_drive.py`.
It makes two disk images in a temporary folder of its own, one exFAT as most
external drives are and one APFS as the Mac's own disk is, mounts them there
rather than under /Volumes, and takes them away again however it ends. The
probe's Downloads folder is a link to each in turn. A local server drops
downloads the ways seen: at once, before the first byte, without saying how
long the file is, halfway, and while the question where to save is up (put
off as the save panel puts it off, with no panel). Nothing is drawn.

`--panel-only` or `--no-panel` runs that part or the rest. The last case waits
out WebKit's own minute behind the question.
"""
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("download-external-drive")

SIZE = 8 << 20
BODY = bytes(range(251)) * (SIZE // 251 + 1)
BODY = BODY[:SIZE]
# What the first answer sends before it hangs up, whether it says how long the
# file is, and how long it waits before hanging up. "twice": nothing, and the
# second hangs up halfway.
DROPS = {
    "atonce": (1 << 20, True, 0),
    "empty": (0, True, 0),
    "nolength": (1 << 20, False, 0),
    "halfway": (SIZE // 2, True, 0),
    "twice": (0, True, 0),
    "impatient": (1 << 20, True, 1),
    "silent": (1 << 20, True, 90),
}
LOG = []
LOCK = threading.Lock()


class Drops(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def do_GET(self):
        path = self.path.split("?")[0]
        kind = path.strip("/").split("-")[0]
        if kind not in DROPS:
            body = b"<!doctype html><title>page</title>page"
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        asked = self.headers.get("Range")
        with LOCK:
            before = [p for p, _ in LOG].count(path)
            first = before == 0
            LOG.append((path, asked))
        length, says, wait = DROPS[kind]
        if kind == "twice" and before == 1:
            kind, length, first = "halfway", SIZE // 2, True
        start = int(asked[6:].split("-")[0] or 0) if asked and asked.startswith("bytes=") else 0
        self.send_response(206 if start else 200)
        self.send_header("Content-Type", "application/octet-stream")
        self.send_header("Content-Disposition", f'attachment; filename="{path.strip("/")}"')
        self.send_header("ETag", '"drive-1"')
        if start:
            self.send_header("Content-Range", f"bytes {start}-{SIZE - 1}/{SIZE}")
        if says:
            self.send_header("Accept-Ranges", "bytes")
            self.send_header("Content-Length", str(SIZE - start))
        else:
            self.send_header("Transfer-Encoding", "chunked")
        self.end_headers()
        end = length if first else SIZE
        try:
            # Halfway comes in pieces, as from a real line; the rest at once.
            step = 128 << 10 if kind == "halfway" else SIZE
            for at in range(start, end, step):
                piece = BODY[at:min(at + step, end)]
                self.wfile.write(piece if says else b"%x\r\n%b\r\n" % (len(piece), piece))
                if step < SIZE:
                    time.sleep(0.02)
            if not says and not first:
                self.wfile.write(b"0\r\n\r\n")
            self.wfile.flush()
            if first:
                time.sleep(wait)
                self.close_connection = True
                self.connection.shutdown(socket.SHUT_RDWR)
        except OSError:
            self.close_connection = True

    def log_message(self, *a):
        pass


srv = ThreadingHTTPServer(("127.0.0.1", 0), Drops)
threading.Thread(target=srv.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{srv.server_port}"


class Drive:
    """A disk image of its own, mounted inside `home`."""

    def __init__(self, home, fs):
        self.fs = fs
        self.image = home / f"{fs}.dmg"
        self.mount = home / fs
        self.mount.mkdir()
        subprocess.run(["hdiutil", "create", "-quiet", "-size", "200m", "-fs", fs, "-volname", "LUNDRIVE", str(self.image)], check=True)
        subprocess.run(["hdiutil", "attach", "-quiet", "-nobrowse", "-mountpoint", str(self.mount), str(self.image)], check=True)

    def away(self):
        for force in ([], [], ["-force"]):
            if not os.path.ismount(self.mount):
                return
            subprocess.run(["hdiutil", "detach", "-quiet", *force, str(self.mount)])
            time.sleep(0.5)
        if os.path.ismount(self.mount):
            print(f"still mounted: {self.mount}", file=sys.stderr)

    def files(self):
        """What is there but macOS's own: exFAT keeps a file's marks in a
        "._" file beside it."""
        return sorted(p.name for p in self.mount.iterdir() if not p.name.startswith("."))

    def downloads(self):
        link = Path(sv.SUPPORT) / "Downloads"
        if link.is_symlink():
            link.unlink()
        link.symlink_to(self.mount)


def rows():
    return sv.cmd({"do": "downloads-rows"})


def press(name):
    sv.cmd({"do": "downloads-rows", "press": name, "index": 0})


def wait(cond, within=30):
    end = time.time() + within
    while time.time() < end:
        r = rows()
        if cond(r):
            return r
        time.sleep(0.1)
    return rows()


def asked(name):
    with LOCK:
        return [r for p, r in LOG if p == f"/{name}"]


def go(name):
    tid = sv.sp("state")["tabs"][-1]["id"]
    # Answered at once: the question where to save holds the app after it.
    sv.ev(tid, f"setTimeout(() => {{ location.href = '/{name}' }}, 200); 1")


def failed(name):
    go(name)
    r = wait(lambda r: r["rows"] and r["rows"][0]["state"] == "failed")
    return r["rows"][0] if r["rows"] else {}


def clear(drive):
    """The next case starts with no row and an empty drive."""
    sv.cmd({"do": "downloads-rows", "press": "remove", "index": 0}) if rows()["rows"] else None
    for name in drive.files():
        (drive.mount / name).unlink()


def whole(drive, name):
    file = drive.mount / name
    return file.exists() and file.read_bytes() == BODY


def outcome(drive):
    r = rows()["rows"]
    return drive.files(), [(x["state"], x["error"]) for x in r]


def case_failures(t, drive):
    fs = drive.fs
    for kind, action in [("atonce", "resume"), ("halfway", "resume"), ("empty", "resume"), ("atonce", "retry"), ("empty", "retry"), ("nolength", "retry")]:
        # Three each: whether the first measurement came in time is chance.
        for n in range(3):
            name = f"{kind}-{action}-{fs}-{n}.bin"
            row = failed(name)
            press(action)
            wait(lambda r: not r["rows"] or r["rows"][0]["state"] == "failed")
            time.sleep(0.3)
            t.ok(f"{fs}: dropped {kind}, {action} {n + 1}: one whole file, under its own name",
                 drive.files() == [name] and whole(drive, name) and not rows()["rows"], (row.get("error"), *outcome(drive)))
            clear(drive)

    # Failed empty, resumed, failed again halfway: exFAT has given the file
    # another number meanwhile, and it is still the one the download began.
    name = f"twice-{fs}.bin"
    failed(name)
    press("resume")
    wait(lambda r: not r["rows"] or r["rows"][0]["state"] == "failed" and r["rows"][0]["completed"] > 0)
    press("resume")
    wait(lambda r: not r["rows"] or r["rows"][0]["state"] == "failed")
    t.ok(f"{fs}: dropped empty, then halfway: resumed twice into one whole file",
         drive.files() == [name] and whole(drive, name) and not rows()["rows"], (outcome(drive), asked(name)))
    clear(drive)

    # Not Lun's: put at the path once the download had failed.
    for action in ["resume", "retry", "remove"]:
        name = f"atonce-theirs-{action}-{fs}.bin"
        failed(name)
        theirs = drive.mount / name
        theirs.unlink()
        theirs.write_bytes(b"theirs")
        press(action)
        wait(lambda r: not r["rows"] or r["rows"][0]["state"] == "failed")
        t.ok(f"{fs}: a file put there meanwhile outlives {action}", theirs.read_bytes() == b"theirs", outcome(drive))
        clear(drive)


def case_question(t, drive, hold, kind):
    fs = drive.fs
    name = f"{kind}-question-{fs}.bin"
    sv.cmd({"do": "downloads-rows", "hold": hold})
    go(name)
    time.sleep(hold + 1)
    wait(lambda r: not r["rows"] or r["rows"][0]["state"] == "failed")
    time.sleep(1)
    t.ok(f"{fs}: the server gone behind the question ({hold:g} s): asked for again, one whole file",
         drive.files() == [name] and whole(drive, name) and not rows()["rows"], outcome(drive))
    t.ok(f"{fs}: and asked for twice in all", len(asked(name)) == 2, asked(name))
    sv.cmd({"do": "downloads-rows", "hold": -1})
    clear(drive)


def main():
    t = sv.T()
    home = Path(tempfile.mkdtemp(prefix="lun-drives-"))
    drives = []
    try:
        for fs in ["ExFAT", "APFS"]:
            drives.append(Drive(home, fs))
        sv.setup()
        Path(sv.SUPPORT).mkdir(parents=True, exist_ok=True)
        drives[0].downloads()
        sv.launch()
        sv.sp("open", url=f"{BASE}/page")
        time.sleep(1)
        for drive in drives:
            drive.downloads()
            if "--panel-only" not in sys.argv:
                case_failures(t, drive)
            if "--no-panel" not in sys.argv:
                case_question(t, drive, 2.5, "impatient")
        if "--no-panel" not in sys.argv:
            case_question(t, drives[-1], 63, "silent")
    finally:
        t.done()
        try:
            sv.finish()
        finally:
            srv.shutdown()
            for drive in drives:
                drive.away()
            if not any(os.path.ismount(d.mount) for d in drives):
                shutil.rmtree(home)
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
