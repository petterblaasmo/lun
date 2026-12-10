#!/usr/bin/env python3
"""Return on an address finished in grey opens the row it was finished from,
at that row's own address (#1397, ported from upstream Search 8a2322de).

Build first (`./build.sh`), then `/usr/bin/python3 Tests/completed_address.py`.
It uses the split suite's harness: started hidden in a world of its own, keys
pressed through the app's own event queue.

Here localhost sends to www.localhost, as youtube.com does to its www. The
www page is in History, the field finishes "localh" as localhost, and what
each way of taking it asked the server for is read back: the www alone, not
the bare name first. Changed by hand, the address is the person's own.
"""
import sys
import time
from http.server import BaseHTTPRequestHandler
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("completed-address")
asked = []


class Site(BaseHTTPRequestHandler):
    def do_GET(self):
        host = self.headers.get("Host", "")
        if "localhost" in host and "icon" not in self.path:
            asked.append(host.split(":")[0] + self.path)
        if host.startswith("localhost"):
            self.send_response(301)
            self.send_header("Location", f"http://www.{host}{self.path}")
            # Asked again each time, so every case shows its redirect.
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        body = f"<!doctype html><title>{self.path.strip('/') or 'home'}</title>{self.path}".encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a):
        pass


sv.srv.RequestHandlerClass = Site
PORT = sv.srv.server_port
WWW = f"http://www.localhost:{PORT}"


def key(code, chars, mods=()):
    sv.cmd({"do": "press", "code": code, "chars": chars, "mods": list(mods)})
    time.sleep(0.5)


def type_in(text):
    sv.cmd({"do": "field", "text": text, "type": True})
    time.sleep(0.5)
    return sv.cmd({"do": "suggest"})


def launcher(action, **fields):
    return sv.cmd({"do": "launcher", "action": action, **fields})


def main():
    t = sv.T()
    try:
        sv.setup(**{"newtab.floating": True, "newtab.arc": True, "field.top": True, "links.little": False})
        sv.launch()
        sv.cmd({"do": "history", "take": f"{WWW}/", "count": 20})
        here = sv.page("here")

        def back():
            """Only the page the field is raised over, as it was."""
            for tab in sv.sp("state")["tabs"]:
                if tab["id"] != here:
                    sv.sp("close", id=tab["id"])
                    time.sleep(0.2)
            sv.sp("select", id=here)
            time.sleep(0.4)
            if not sv.url(sv.sp("state"), here).endswith("/here"):
                sv.cmd({"do": "eval", "id": here, "js": f"location.href = '{sv.BASE}/here'; 1"})
                time.sleep(0.8)
            asked.clear()

        def went(name, wants):
            """What the site was asked for, and nothing before or after it."""
            until = time.time() + 5
            while time.time() < until and not any(a.startswith("www.") for a in asked):
                time.sleep(0.1)
            time.sleep(0.5)
            t.ok(f"{name}: {' → '.join(asked) or 'nothing'}", asked == wants, f"wanted {' → '.join(wants)}")
            back()

        row, own = ["www.localhost/"], ["localhost/", "www.localhost/"]
        back()

        key(17, "t", ["cmd"])
        s = type_in("localh")
        t.ok("the field shows the address without its www, as before", s["completed"] == f"localhost:{PORT}", s)
        t.ok("finished from the www page's row", f"{WWW}/" in [o[2] for o in s["offers"]], s["offers"])
        key(36, "\r")
        went("⌘T, Return", row)

        key(17, "t", ["cmd"])
        type_in("localh")
        key(124, "\uf703", ["arrow"])
        key(36, "\r")
        went("⌘T, → then Return", row)

        key(17, "t", ["cmd"])
        type_in("localh")
        key(124, "\uf703", ["arrow"])
        key(36, "\r", ["cmd"])
        went("⌘T, → then ⌘Return", row)

        key(37, "l", ["cmd"])
        type_in("localh")
        key(36, "\r")
        went("⌘L, Return", row)

        key(37, "l", ["cmd"])
        type_in("localh")
        key(36, "\r", ["cmd", "shift"])
        went("⌘L, ⇧⌘Return", row)

        launcher("on", on=True)
        launcher("key", key="suggested")
        launcher("fire")
        launcher("type", text="localh")
        launcher("submit")
        went("the field over other apps, Return", row)

        # The person's own address: as typed, and the site sends it on.
        key(17, "t", ["cmd"])
        type_in(f"localhost:{PORT}")
        key(36, "\r")
        went("typed out, Return", own)

        key(17, "t", ["cmd"])
        type_in("localh")
        key(124, "\uf703", ["arrow"])
        key(44, "/")
        key(31, "o")
        key(36, "\r")
        went("→ then typed on, Return", ["localhost/o", "www.localhost/o"])

        key(17, "t", ["cmd"])
        type_in("localh")
        key(124, "\uf703", ["arrow"])
        key(44, "/")
        key(31, "o")
        key(36, "\r", ["cmd"])
        went("→ then typed on, ⌘Return", ["localhost/o", "www.localhost/o"])

        # Last: the keys stay with the small window after it.
        launcher("little", on=True)
        launcher("fire")
        launcher("type", text="localh")
        launcher("submit")
        time.sleep(1)
        littles = launcher("state")["littles"]
        t.ok("in a small window", littles == [f"{WWW}/"], littles)
        went("the same in a small window", row)
    finally:
        t.done()
        sv.finish()
    return 1 if t.failed else 0


if __name__ == "__main__":
    sys.exit(main())
