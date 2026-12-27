#!/usr/bin/env python3
"""Open This Site as Chrome, in a hidden probe: the name every request and
every page goes by (AsChrome.swift).

Build first (`./build.sh`), then `python3 Tests/open_as_chrome.py`. It runs a
copy of build/Lun.app under a bundle id of its own, hidden, in a world of its
own with split_view.py's harness; the copy, its WebKit folders and the world
are removed afterwards. Nothing leaves this Mac: the world's proxy
(Settings › Privacy › Proxy) is this script, which is the whole internet and
writes down the User-Agent each request came with.

The made-up sites: video.example, turned on; plain.example, another site;
signin.example and accounts.video.example, two sign-ins that must never be
told it is Chrome (`test.signInHosts`), the second on the site's own domain,
as accounts.youtube.com is.

The same trip three times, each step's request and each page's own
navigator.userAgent and appVersion checked against each other: with nothing
turned on (every one is Lun), turned on, and turned off again. A first load,
a reload, a link to another site, Back, redirects away, to a sign-in and
back, pop-ups the same ways, and a page with frames, a picture and a worker.
Then the first page after a relaunch, and the side panel's website.

A build without the switch passes the first trip and fails there.
"""
import json
import shutil
import socketserver
import subprocess
import sys
import tempfile
import threading
import time
import urllib.parse
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("open-as-chrome")
BUNDLE = "com.lunbrowser.lun.aschrome"
work = Path(tempfile.mkdtemp(prefix="lun-aschrome-"))

SITE, PLAIN, SIGNIN, OWN_SIGNIN = "video.example", "plain.example", "signin.example", "accounts.video.example"

seen = []           # (host, path, "Chrome" or "Lun" or the header itself)
said = []           # (host, path, who, "Chrome" or "Lun")
lock = threading.Lock()


def kind(agent):
    return "Chrome" if "Chrome/" in agent else "Lun" if "Version/" in agent else agent or "nothing"


# The page's own name for itself, both ways it can ask.
SAY = "(/Chrome/.test(navigator.userAgent) ? 'Chrome' : 'Lun') + (/Chrome/.test(navigator.appVersion) ? 'Chrome' : 'Lun')"


def page(host, path):
    body = (f"<!doctype html><title>{host}{path}</title><p>{host}{path}"
            f"<script>fetch('/said?path={path}&who=page&is=' + {SAY})</script>")
    if path.endswith("/rich"):
        body += "<img src='/picture.png'><script>new Worker('/worker.js')</script>"
        body += "".join(f"<iframe src='http://{h}/frame'></iframe>" for h in (PLAIN, SIGNIN, OWN_SIGNIN))
    return body.encode()


class Internet(socketserver.StreamRequestHandler):
    """A proxy that answers for every host itself. WebKit asks one for an
    http page with CONNECT, and then speaks to the host through it."""

    def handle(self):
        try:
            self.answer()
        except (OSError, ValueError, IndexError):
            pass

    def head(self):
        first = self.rfile.readline().decode("latin1").split()
        headers = {}
        while (line := self.rfile.readline().decode("latin1")) not in ("\r\n", ""):
            name, _, value = line.partition(":")
            headers[name.lower()] = value.strip()
        return first, headers

    def answer(self):
        first, headers = self.head()
        if first and first[0] == "CONNECT":
            if not first[1].endswith(":80"):    # https: nothing here speaks it
                self.wfile.write(b"HTTP/1.1 502 no\r\nContent-Length: 0\r\n\r\n")
                return
            self.wfile.write(b"HTTP/1.1 200 ok\r\n\r\n")
            first, headers = self.head()
        while first:
            self.rfile.read(int(headers.get("content-length") or 0))
            asked = urllib.parse.urlsplit(first[1])
            query = dict(urllib.parse.parse_qsl(asked.query))
            host, path = headers.get("host", ""), asked.path
            status, extra, type, body = "200 OK", "", "text/html", b""
            with lock:
                if path == "/said":
                    said.append((host, query["path"], query["who"], query["is"]))
                else:
                    seen.append((host, path, kind(headers.get("user-agent", ""))))
            if path == "/said":
                type = "text/plain"
            elif path.endswith("/to"):
                status, extra = "302 Found", f"Location: {query['url']}\r\n"
            elif path == "/worker.js":
                type, body = "text/javascript", f"fetch('/said?path=/worker.js&who=worker&is=' + {SAY})".encode()
            elif path in ("/picture.png", "/favicon.ico"):
                status, type = "404 Not Found", "text/plain"
            else:
                body = page(host, path)
            self.wfile.write(f"HTTP/1.1 {status}\r\nContent-Type: {type}\r\nContent-Length: {len(body)}\r\n"
                             f"Cache-Control: no-store\r\n{extra}\r\n".encode() + body)
            self.wfile.flush()
            first, headers = self.head()


class Server(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


proxy = Server(("127.0.0.1", 0), Internet)
threading.Thread(target=proxy.serve_forever, daemon=True).start()


def probe_copy():
    app = work / "Lun.app"
    shutil.copytree(Path(sv.ROOT, "build", "Lun.app"), app, symlinks=True)
    subprocess.run(["/usr/libexec/PlistBuddy", "-c", f"Set :CFBundleIdentifier {BUNDLE}",
                    str(app / "Contents/Info.plist")], check=True)
    (app / "Contents/embedded.provisionprofile").unlink(missing_ok=True)
    subprocess.run(["codesign", "-f", "-s", "-", "--entitlements", str(Path(sv.ROOT, "Search.entitlements")),
                    "--deep", str(app)], check=True, capture_output=True)
    return str(app)


def set_world():
    sv.setup(sidebar=True)
    value = {"mode": "http", "host": "127.0.0.1", "port": str(proxy.server_address[1]), "username": ""}
    subprocess.run(["defaults", "write", sv.SUITE, "network.proxy", "-data", json.dumps(value).encode().hex()], check=True)
    subprocess.run(["defaults", "write", sv.SUITE, "test.signInHosts", "-array", SIGNIN, OWN_SIGNIN], check=True)


def until(found, within=8):
    end = time.time() + within
    while time.time() < end:
        with lock:
            got = found()
        if got:
            return got
        time.sleep(0.05)
    return None


t = sv.T()


def check(step, host, path, name, act, frame=False):
    """`act`, and then the last request for the page and the page itself."""
    with lock:
        asked, spoken = len(seen), len(said)
    act()
    page = until(lambda: [s[3] for s in said[spoken:] if s[:3] == (host, path, "page")])
    request = until(lambda: [s[2] for s in seen[asked:] if s[:2] == (host, path)], 0.2)
    t.ok(f"{step}: {host}{path} is asked for by {name}", request and set(request) == {name}, request)
    t.ok(f"{step}: and its page says {name}", page and set(page) == {name * 2}, page)


def asked(step, host, path, name):
    with lock:
        got = [s[2] for s in seen if s[:2] == (host, path)]
    t.ok(f"{step}: {host}{path} is asked for by {name}", got and got[-1] == name, got)


def at(host, path):
    return f"http://{host}{path}"


def trip(id, leg, name):
    """Every way from page to page, under paths of this leg's own; `name` is
    what the site is told on it."""
    def go(host, path): return lambda: sv.cmd({"do": "go", "id": id, "url": at(host, f"/{leg}{path}")})
    def js(source): return lambda: sv.ev(id, source + "; 1")
    def via(host, to, path): return f"{at(host, f'/{leg}/to')}?url={at(to, f'/{leg}{path}')}"
    def here(path): return f"/{leg}{path}"

    check("a first load", SITE, here("/first"), name, go(SITE, "/first"))
    check("a reload", SITE, here("/first"), name, js("location.reload()"))
    check("a link to another site", PLAIN, here("/link"), "Lun", js(f"location.href = '{at(PLAIN, here('/link'))}'"))
    # Back can be answered from memory, with nothing asked for: the page says.
    js("history.back()")()
    time.sleep(1.2)
    t.ok("Back: the site's page says " + name, sv.ev(id, SAY) == name * 2, sv.ev(id, "location.href + ' ' + navigator.userAgent"))
    check("a redirect to another site", PLAIN, here("/sent"), "Lun", js(f"location.href = '{via(SITE, PLAIN, '/sent')}'"))
    asked("the redirect itself", SITE, here("/to"), name)
    check("a redirect to the site", SITE, here("/back"), name, js(f"location.href = '{via(PLAIN, SITE, '/back')}'"))
    asked("the redirect itself", PLAIN, here("/to"), "Lun")
    for host in (SIGNIN, OWN_SIGNIN):
        check("a redirect to a sign-in", host, here("/signin"), "Lun", js(f"location.href = '{via(SITE, host, '/signin')}'"))
        check("and back from it", SITE, here("/signed-in"), name, js(f"location.href = '{via(host, SITE, '/signed-in')}'"))

    # Pop-ups, which the site is first allowed.
    if SITE not in sv.cmd({"do": "popups", "id": id})["allowed"]:
        js("window.open('/blocked')")()
        time.sleep(0.5)
        sv.cmd({"do": "popups", "id": id, "action": "allow"})
    opened = lambda url: js(f"window.open('{url}')")
    check("a pop-up of the site's own", SITE, here("/popup"), name, opened(at(SITE, here("/popup"))))
    check("a pop-up to another site", PLAIN, here("/popup"), "Lun", opened(at(PLAIN, here("/popup"))))
    check("a pop-up redirected to another site", PLAIN, here("/popup-sent"), "Lun", opened(via(SITE, PLAIN, "/popup-sent")))
    check("a pop-up redirected to the site", SITE, here("/popup-back"), name, opened(via(PLAIN, SITE, "/popup-back")))
    for host in (SIGNIN, OWN_SIGNIN):
        check("a pop-up redirected to a sign-in", host, here("/popup-signin"), "Lun", opened(via(SITE, host, "/popup-signin")))

    rich(id, "a page with frames", go(SITE, "/rich"), here("/rich"), name)


def rich(id, step, act, path, name):
    with lock:
        heard = len(said)
    check(step, SITE, path, name, act)
    for host in (SIGNIN, OWN_SIGNIN):
        says = until(lambda: [s[3] for s in said[heard:] if s[:3] == (host, "/frame", "page")])
        asked(step, host, "/frame", "Lun")
        t.ok(f"{step}: and the sign-in in it says Lun", says == ["LunLun"], says)
    # Another site in a frame goes by its page's name, as WebKit has it.
    says = until(lambda: [s[3] for s in said[heard:] if s[:3] == (PLAIN, "/frame", "page")])
    asked(step, PLAIN, "/frame", name)
    t.ok(f"{step}: and another site's frame says {name}", says == [name * 2], says)
    asked(step, SITE, "/picture.png", name)
    says = until(lambda: [s[3] for s in said[heard:] if s[:3] == (SITE, "/worker.js", "worker")])
    t.ok(f"{step}: and its worker says {name}", says == [name * 2], says)


def turn(id, on, path, name):
    """The card's switch, and the page it loads again, once."""
    with lock:
        before = sum(s[:2] == (SITE, path) for s in seen)
    check(f"turned {'on' if on else 'off'}", SITE, path, name, lambda: sv.cmd({"do": "aschrome", "id": id, "on": on}))
    time.sleep(1)
    with lock:
        after = sum(s[:2] == (SITE, path) for s in seen)
    t.ok("loaded again once", after == before + 1, (before, after))


def main():
    sv.APP = probe_copy()
    try:
        set_world()
        sv.launch()
        id = sv.sp("open", url=at(SITE, "/start"))["resultID"]
        time.sleep(1.5)
        trip(id, "before", "Lun")
        try:
            state = sv.cmd({"do": "aschrome", "id": id})
        except RuntimeError as error:
            t.ok("this build has the switch", False, error)
            return
        t.ok("the card has the switch for the site, off", state == {"site": SITE, "on": False, "sites": []}, state)

        turn(id, True, "/before/rich", "Chrome")
        trip(id, "on", "Chrome")
        sv.cmd({"do": "go", "id": id, "url": at(SIGNIN, "/card")})
        time.sleep(1)
        state = sv.cmd({"do": "aschrome", "id": id})
        t.ok("and not on a sign-in", state["site"] == "" and state["sites"] == [SITE], state)

        sv.quit()
        sv.launch()
        check("the first page after a relaunch", SITE, "/again", "Chrome",
              lambda: sv.sp("open", url=at(SITE, "/again")))
        id = sv.sp("open", url=at(PLAIN, "/again"))["resultID"]
        rich(None, "the side panel", lambda: sv.cmd({"do": "sidepanel", "action": "site", "url": at(SITE, "/panel/rich")}),
             "/panel/rich", "Chrome")

        sv.cmd({"do": "go", "id": id, "url": at(SITE, "/last")})
        time.sleep(1.5)
        turn(id, False, "/last", "Lun")
        trip(id, "after", "Lun")
        state = sv.cmd({"do": "aschrome", "id": id})
        t.ok("nothing kept once it is off", state["sites"] == [], state)
    finally:
        sv.finish()
        for folder in ("WebKit", "Caches", "HTTPStorages"):
            shutil.rmtree(Path.home() / "Library" / folder / BUNDLE, ignore_errors=True)
        shutil.rmtree(work, ignore_errors=True)
        proxy.shutdown()


if __name__ == "__main__":
    main()
    t.done()
    sys.exit(1 if t.failed else 0)
