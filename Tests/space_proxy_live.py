#!/usr/bin/env python3
"""A proxy per space (#1654) really carries that space's pages, in a hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/space_proxy_live.py`.
It opens the dev build hidden, in a world of its own with split_view.py's
harness, and removes the world afterwards.

Built on proxy_live.py's trick: pages are asked for on `probe.test`, which
nothing on this Mac can resolve. Only this script's proxies know it, and
send it to the local page server. So a page that renders went through a
proxy, and one that fails did not. A load that went around a dead proxy
would end in a failed lookup (-1003); one handed to it ends at the proxy.

Checks, in order:
  1. two signed-out spaces, one through the HTTP proxy, one with No Proxy:
     the first's page renders through it, the second's can't reach
     probe.test; a private address goes through the proxy, and this Mac's
     own address stays direct, as 127.0.0.1 does (WebKit's rule, measured)
  2. a tab moved from one to the other takes the other's route at once,
     and back
  3. a private tab takes the route of the space it was opened in
  4. a site that is down behind a live proxy is the site's failure; the
     proxy stopped, the page fails at the proxy, says so, and nothing
     reaches the page server
  5. the same through a SOCKS5 proxy, which is asked by name
  6. Same as Settings again: no proxy, probe.test unreachable
  7. (beside 3 and 4) a live folder's feed goes its space's way, a redirect
     with it: read through the proxy, not at all in the No Proxy space, and
     with the proxy stopped a refresh fails and reaches nothing
It prints the error codes WebKit gave each failure, which SpaceProxy's
`unreachable` is made from: -1004 for a stopped proxy, HTTP and SOCKS5.
"""
import socket
import socketserver
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("space-proxy")

lock = threading.Lock()
seen = []       # (proxy, method, host, port) each proxy was asked for
visits = []     # (server, path) the page servers were asked for


def note(kind, method, host, port):
    with lock:
        seen.append((kind, method, host, int(port)))


def asked(kind=None, host=None, port=None):
    with lock:
        return [r for r in seen if (kind is None or r[0] == kind)
                and (host is None or r[2] == host) and (port is None or r[3] == port)]


def visited(path):
    with lock:
        return [v for v in visits if v[1] == path]


# --- pages: any path is a page titled with it --------------------------------
class Pages(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def do_GET(self):
        with lock:
            visits.append((self.server.server_address, self.path))
        if self.path == "/feed-moved":
            # A feed that has moved to another name only the proxies know.
            self.send_response(302)
            self.send_header("Location", f"http://feeds.test:{PAGE_PORT}/feed.xml")
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        feed = self.path == "/feed.xml"
        body = f"<!doctype html><title>{self.path.strip('/')}</title><p>{self.path}".encode()
        if feed:
            body = (b"<?xml version='1.0'?><rss version='2.0'><channel><title>Moved Feed</title>"
                    b"<item><title>Post</title><link>/post</link></item></channel></rss>")
        self.send_response(200)
        self.send_header("Content-Type", "application/rss+xml" if feed else "text/html")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a):
        pass


def serve(handler, host="127.0.0.1"):
    server = ThreadingHTTPServer((host, 0), handler)
    server.daemon_threads = True
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server


pages = serve(Pages)
PAGE_PORT = pages.server_port


def lan_address():
    """This Mac's own address on its network, which a proxy carries like any
    other (only 127.0.0.1, localhost and .local stay direct). Nothing is sent
    to find it."""
    probe = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        probe.connect(("192.0.2.1", 9))
        address = probe.getsockname()[0]
    except OSError:
        return None
    finally:
        probe.close()
    return None if address.startswith("127.") else address


LAN = lan_address()


def lan_pages():
    """A page server of its own on this Mac's network address, so no
    connection left open from an earlier check can carry the next."""
    return serve(Pages, LAN) if LAN else None


def target(host):
    # probe.test exists only for the proxies. Everything else goes where it says.
    return "127.0.0.1" if host.endswith(".test") else host


def pipe(a, b):
    try:
        while data := a.recv(65536):
            b.sendall(data)
    except OSError:
        pass
    finally:
        try:
            b.shutdown(socket.SHUT_WR)
        except OSError:
            pass


class Tunnels:
    """Every connection a proxy holds, so stopping it really cuts the way:
    WebKit keeps a tunnel open for the next page to the same place."""

    def __init__(self):
        self.held = []

    def hold(self, *sockets):
        with lock:
            self.held += sockets

    def cut(self):
        with lock:
            held, self.held = self.held, []
        for s in held:
            try:
                s.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass
            try:
                s.close()
            except OSError:
                pass


# --- an HTTP proxy: CONNECT only, as WebKit asks for http:// pages too ------
http_tunnels = Tunnels()


class HTTPProxy(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def do_CONNECT(self):
        host, _, port = self.path.rpartition(":")
        note("http", "CONNECT", host, port)
        try:
            up = socket.create_connection((target(host), int(port)), timeout=5)
        except OSError:
            self.send_error(502)
            return
        self.send_response(200, "Connection established")
        self.end_headers()
        self.wfile.flush()
        down = self.connection
        http_tunnels.hold(up, down)
        upward = threading.Thread(target=pipe, args=(down, up), daemon=True)
        upward.start()
        pipe(up, down)
        upward.join(timeout=2)
        self.close_connection = True

    def log_message(self, *a):
        pass


# --- a SOCKS5 proxy, no sign-in ----------------------------------------------
socks_tunnels = Tunnels()


class SOCKS5(socketserver.BaseRequestHandler):
    def handle(self):
        down = self.request

        def read(n):
            got = b""
            while len(got) < n:
                chunk = down.recv(n - len(got))
                if not chunk:
                    raise OSError("closed")
                got += chunk
            return got

        try:
            version, count = read(2)
            methods = read(count)
            if version != 5 or 0 not in methods:
                down.sendall(b"\x05\xff")
                return
            down.sendall(b"\x05\x00")
            _, command, _, kind = read(4)
            if kind == 1:
                host = socket.inet_ntoa(read(4))
            elif kind == 3:
                host = read(read(1)[0]).decode()
            elif kind == 4:
                host = socket.inet_ntop(socket.AF_INET6, read(16))
            else:
                return
            port = int.from_bytes(read(2), "big")
            # Which form the host came in says where it was looked up: a
            # name (3) here, an address (1, 4) on the Mac before it asked.
            note("socks", f"CONNECT/{kind}", host, port)
            if command != 1:
                down.sendall(b"\x05\x07\x00\x01" + bytes(6))
                return
            up = socket.create_connection((target(host), port), timeout=5)
        except OSError:
            try:
                down.sendall(b"\x05\x05\x00\x01" + bytes(6))
            except OSError:
                pass
            return
        down.sendall(b"\x05\x00\x00\x01" + bytes(6))
        socks_tunnels.hold(up, down)
        upward = threading.Thread(target=pipe, args=(down, up), daemon=True)
        upward.start()
        pipe(up, down)
        upward.join(timeout=2)


class SOCKSServer(socketserver.ThreadingTCPServer):
    daemon_threads = True
    allow_reuse_address = True


def start_http():
    return serve(HTTPProxy)


def start_socks():
    server = SOCKSServer(("127.0.0.1", 0), SOCKS5)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server


def stop(server, tunnels):
    server.shutdown()
    server.server_close()
    tunnels.cut()


# --- the browser ---------------------------------------------------------------
def space(**fields):
    return sv.cmd({"do": "space", **fields})


def route(space_id, kind, **fields):
    return space(action="proxy", spaceID=space_id, route=kind, **fields)


def go(space_id):
    sv.sp("space", spaceAction="go", spaceID=space_id)
    time.sleep(0.8)


def tab(page_id):
    for t in sv.cmd({"do": "tabs"})["tabs"]:
        if t["id"] == page_id:
            return t
    return None


def settle(page_id, within=12):
    """The tab once its page came or failed: its title and failure."""
    end = time.time() + within
    last = None
    while time.time() < end:
        last = tab(page_id)
        if last and not last["loading"] and (last["failure"] or last["title"]):
            return last
        time.sleep(0.25)
    return last or {}


def opened(url):
    got = sv.sp("open", url=url)
    return got.get("resultID")


def loaded(t, name):
    return name in (t.get("title") or "") and not t.get("failure")


def folders(**fields):
    return sv.cmd({"do": "pinfolder", **fields})


def feed_of(state):
    return next((f for f in state.get("folders", []) if f["name"] == "Moved Feed"), None)


codes = {}   # what each failure was, by check, for SpaceProxy.unreachable


def main():
    t = sv.T()
    http = start_http()
    socks = None
    through = f"http://probe.test:{PAGE_PORT}"
    try:
        sv.setup(sidebar=True, spaces=True)
        sv.launch()

        # Two spaces signed out of the others: each has a store, and so a
        # route, of its own.
        space(action="new", name="Through", fresh=True)
        space(action="new", name="Direct", fresh=True)
        listed = {s["name"]: s for s in space()["spaces"]}
        T, D = listed["Through"]["id"], listed["Direct"]["id"]
        t.ok("both spaces have stores of their own", listed["Through"]["own"] and listed["Direct"]["own"], listed)
        t.ok("and a route key each", listed["Through"]["proxyKey"] == f"space.{T}"
             and listed["Direct"]["proxyKey"] == f"space.{D}", listed)

        route(T, "http", host="127.0.0.1", port=http.server_port)
        route(D, "direct")
        listed = {s["name"]: s for s in space()["spaces"]}
        t.ok("the routes are as set", listed["Through"]["proxy"] == f"HTTP · 127.0.0.1:{http.server_port}"
             and listed["Direct"]["proxy"] == "No Proxy", listed)

        # 1. Each space its own way.
        go(T)
        menu = space()["proxyMenu"]
        t.ok("the Proxy menu ticks the space's own proxy",
             [m["title"] for m in menu if m["on"]] == [f"HTTP · 127.0.0.1:{http.server_port}"], menu)
        alpha = opened(f"{through}/alpha")
        got = settle(alpha)
        t.ok("through its proxy, the space's page loads", loaded(got, "alpha"), got)
        t.ok("and the proxy was asked for it", bool(asked("http", "probe.test")), seen[-4:])

        go(D)
        menu = space()["proxyMenu"]
        t.ok("No Proxy is ticked in the other",
             [m["title"] for m in menu if m["on"]] == ["No Proxy"], menu)
        t.ok("and says the Mac's own settings still apply",
             any("network settings still apply" in m["tip"] for m in menu if m["title"] == "No Proxy"), menu)
        before = len(asked("http", "probe.test"))
        beta = opened(f"{through}/beta")
        got = settle(beta)
        codes["No Proxy, a name only the proxy knows"] = got.get("failureCode")
        t.ok("with No Proxy, a host only the proxy knows can't be reached", not loaded(got, "beta"), got)
        t.ok("and the proxy wasn't asked", len(asked("http", "probe.test")) == before, seen[-4:])

        # An address on the network that isn't this Mac's goes through the
        # proxy like any other; nothing answers there, so only the proxy's
        # log can tell. This Mac's own address WebKit never proxies, as it
        # doesn't 127.0.0.1: measured, and said here so it isn't mistaken
        # for a leak (the connection never leaves the Mac).
        go(T)
        codes["private address, through the proxy"] = settle(opened("http://10.255.255.1:8080/private"), within=6).get("failureCode")
        t.ok("a private address that isn't this Mac's goes through the space's proxy",
             bool(asked("http", "10.255.255.1", 8080)), seen[-4:])
        if LAN:
            mine = lan_pages()
            was = len(asked("http"))
            own = settle(opened(f"http://{LAN}:{mine.server_port}/lan-own"))
            t.ok("this Mac's own address stays direct, as 127.0.0.1 does",
                 loaded(own, "lan-own") and len(asked("http")) == was, (own.get("title"), seen[-3:]))

        # 2. A tab moved between them takes the route of where it lands.
        go(T)
        before = len(asked("http", "probe.test"))
        sv.sp("moveSpace", id=alpha, spaceID=D)
        go(D)
        sv.cmd({"do": "go", "id": alpha, "url": f"{through}/alpha-moved"})
        got = settle(alpha)
        codes["moved to No Proxy"] = got.get("failureCode")
        t.ok("moved to the No Proxy space, the tab can't reach probe.test",
             not loaded(got, "alpha-moved"), got)
        t.ok("and its loads there never reach the proxy", len(asked("http", "probe.test")) == before, seen[-4:])
        sv.sp("moveSpace", id=alpha, spaceID=T)
        go(T)
        sv.cmd({"do": "go", "id": alpha, "url": f"{through}/alpha-back"})
        got = settle(alpha)
        t.ok("moved back, it loads through the proxy again", loaded(got, "alpha-back"), got)

        # 3. A private tab goes the way of the space it was opened in.
        go(T)
        shy = sv.cmd({"do": "open", "url": f"{through}/shy-through", "private": True})["id"]
        got = settle(shy)
        t.ok("a private tab in the proxied space loads through its proxy", loaded(got, "shy-through"), got)
        go(D)
        before = len(asked("http", "probe.test"))
        shy = sv.cmd({"do": "open", "url": f"{through}/shy-direct", "private": True})["id"]
        got = settle(shy)
        codes["private tab, No Proxy"] = got.get("failureCode")
        t.ok("a private tab in the No Proxy space doesn't", not loaded(got, "shy-direct"), got)
        t.ok("nor asks the proxy", len(asked("http", "probe.test")) == before, seen[-4:])

        # 7. A live folder's feed, which Lun asks for itself.
        go(T)
        folders(action="on")
        before = len(asked("http"))
        try:
            made = folders(action="live", url=f"{through}/feed-moved")
        except RuntimeError as refused:
            made = {"error": str(refused)}
        t.ok("a live folder's feed is read through the space's proxy", feed_of(made) is not None, made)
        t.ok("and the address it moved to as well",
             {r[2] for r in asked("http")[before:]} == {"probe.test", "feeds.test"}, asked("http")[before:])
        go(D)
        folders(action="on")
        before, reads = len(asked("http")), len(visited("/feed.xml"))
        try:
            made = folders(action="live", url=f"{through}/feed-moved")
        except RuntimeError as refused:
            made = {"error": str(refused)}
        t.ok("in the No Proxy space the same feed can't be reached", feed_of(made) is None, made)
        t.ok("nor is the other space's proxy asked for it",
             len(asked("http")) == before and len(visited("/feed.xml")) == reads, asked("http")[before:])

        # A site that is down, behind a proxy that is up: what that looks
        # like, to be told from the proxy itself being down.
        go(T)
        closed = socket.socket()
        closed.bind(("127.0.0.1", 0))
        dead_port = closed.getsockname()[1]
        closed.close()
        got = settle(opened(f"http://down.test:{dead_port}/down"))
        codes["HTTP proxy up, site down"] = got.get("failureCode")
        t.ok("a site that is down, behind a live proxy, is said to be the site's",
             "proxy" not in (got.get("failure") or ""), got)

        # 4. The proxy stopped: fails closed. gone.test is a name nothing
        # here can look up, so a load that went around the proxy would end
        # in a failed lookup (-1003); one handed to the dead proxy ends in
        # the proxy's refusal instead.
        stop(http, http_tunnels)
        got = settle(opened(f"http://gone.test:{PAGE_PORT}/http-gone"), within=40)
        codes["HTTP proxy stopped"] = got.get("failureCode")
        t.ok("with its proxy stopped, the space's page fails", not loaded(got, "http-gone"), got)
        t.ok("at the proxy, not at a lookup of its own", got.get("failureCode") not in (0, -1003), got.get("failureCode"))
        t.ok("and says it was the space's proxy", "Couldn't reach this space's proxy" in (got.get("failure") or ""), got)
        t.ok("and nothing reached the page server", not visited("/http-gone"), visits[-3:])
        reads = len(visited("/feed.xml"))
        got = feed_of(folders(action="refresh", name="Moved Feed")) or {}
        t.ok("its live folder's refresh fails too, and keeps its posts",
             got.get("failed") and len(got.get("items", [])) == 1, got)
        t.ok("and reaches nothing", len(visited("/feed.xml")) == reads, visits[-3:])

        # 5. SOCKS5.
        socks = start_socks()
        socks_port = socks.server_address[1]
        route(T, "socks5", host="127.0.0.1", port=socks_port)
        menu = space()["proxyMenu"]
        t.ok("the menu ticks the SOCKS5 proxy",
             [m["title"] for m in menu if m["on"]] == [f"SOCKS5 · 127.0.0.1:{socks_port}"], menu)
        got = settle(opened(f"{through}/socks"))
        t.ok("through a SOCKS5 proxy, the space's page loads", loaded(got, "socks"), got)
        t.ok("and the SOCKS5 proxy was asked for it, by name", bool(asked("socks", "probe.test")),
             [r for r in seen if r[0] == "socks"][-4:])
        got = settle(opened(f"http://down.test:{dead_port}/socks-down"))
        codes["SOCKS5 proxy up, site down"] = got.get("failureCode")
        t.ok("a site that is down, behind a live SOCKS5 proxy, is said to be the site's",
             "proxy" not in (got.get("failure") or ""), got)
        stop(socks, socks_tunnels)
        got = settle(opened(f"http://gone.test:{PAGE_PORT}/socks-gone"), within=40)
        codes["SOCKS5 proxy stopped"] = got.get("failureCode")
        t.ok("with the SOCKS5 proxy stopped, the page fails", not loaded(got, "socks-gone"), got)
        t.ok("at the proxy, not at a lookup of its own", got.get("failureCode") not in (0, -1003), got.get("failureCode"))
        t.ok("and says it was the space's proxy", "Couldn't reach this space's proxy" in (got.get("failure") or ""), got)
        t.ok("and nothing reached the page server", not visited("/socks-gone"), visits[-3:])

        # 6. Same as Settings, with nothing in Settings: no proxy at all.
        route(T, "same")
        listed = {s["name"]: s for s in space()["spaces"]}
        t.ok("Same as Settings keeps no route", listed["Through"]["proxy"] == "", listed)
        got = settle(opened(f"{through}/same"))
        t.ok("and probe.test is unreachable again", not loaded(got, "same"), got)
    finally:
        sv.finish()
        for server, tunnels in ((http, http_tunnels), (socks, socks_tunnels)):
            if server:
                try:
                    stop(server, tunnels)
                except OSError:
                    pass
        print("error codes:")
        for name, code in codes.items():
            print(f"  {code}\t{name}")
    return t


if __name__ == "__main__":
    t = main()
    t.done()
    sys.exit(1 if t.failed else 0)
