#!/usr/bin/env python3
"""What an extension asks a site for goes through the proxy of the space it
is asked in, with the space's sign-in (ExtensionFetch, ExtensionSocket), in a
hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/extension_space_proxy.py`.
It runs a copy of build/Lun.app under a bundle id of its own (WebKit stops an
extension's worker early under a shared one), in a world of its own, started
hidden; the copy, its WebKit folders and the world are removed afterwards.

The proxies are space_proxy_live.py's, and so is the trick: nothing on this
Mac can look up `probe.test`, only the proxies know it. So an answer from it
came through a proxy, and a request that went around one got nowhere.

Checks, with nothing set in Settings:
  1. in a space with an HTTP proxy of its own, a fetch from the extension's
     page and one from its worker, a redirect the fetch follows, and the
     worker's WebSocket all go through it, the fetch with the space's cookie
  2. in a space with No Proxy, none of them reaches the proxy or the site
  3. changed to a SOCKS5 proxy, the next fetch and the next socket take it
  4. with that proxy stopped, both fail
  5. a proxy on the profile's own space is taken in the same way
"""
import base64
import hashlib
import json
import shutil
import struct
import subprocess
import sys
import tempfile
import time
from http.server import BaseHTTPRequestHandler
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import space_proxy_live as live  # noqa: E402
import split_view as sv  # noqa: E402

sv.use("extension-space-proxy")
BUNDLE = "com.lunbrowser.lun.extensionspaceproxy"
work = Path(tempfile.mkdtemp(prefix="search-extspaceproxy-"))
reached = []   # (path, cookie) the site was asked for


class Site(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def do_GET(self):
        path = self.path.split("?")[0]
        cookie = self.headers.get("Cookie") or ""
        reached.append((self.path, cookie))
        if path == "/socket":
            # Enough of a WebSocket to say one word.
            key = self.headers["Sec-WebSocket-Key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
            self.send_response(101)
            self.send_header("Upgrade", "websocket")
            self.send_header("Connection", "Upgrade")
            self.send_header("Sec-WebSocket-Accept", base64.b64encode(hashlib.sha1(key.encode()).digest()).decode())
            self.end_headers()
            self.wfile.write(struct.pack("BB", 0x81, 5) + b"hello")
            self.wfile.flush()
            self.connection.settimeout(20)
            try:
                self.connection.recv(1024)
            except OSError:
                pass
            self.close_connection = True
            return
        if path == "/bounce":
            self.send_response(302)
            self.send_header("Location", f"http://hop.test:{self.server.server_port}/api{self.path[len(path):]}")
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        body = json.dumps({"cookie": cookie}).encode() if path == "/api" else b"<!doctype html><title>signed in</title>"
        self.send_response(200)
        self.send_header("Content-Type", "application/json" if path == "/api" else "text/html")
        self.send_header("Content-Length", str(len(body)))
        if path == "/login":
            self.send_header("Set-Cookie", "session=through; Path=/; Max-Age=3600; SameSite=Lax")
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a):
        pass


site = live.serve(Site)
AT = f"probe.test:{site.server_port}"

FILES = {
    "manifest.json": json.dumps({
        "manifest_version": 3, "name": "SpaceProxy", "version": "1.0",
        "background": {"service_worker": "bg.js"},
        "host_permissions": ["http://probe.test/*", "http://hop.test/*"],
    }),
    "bg.js": """
chrome.runtime.onMessage.addListener((m, s, reply) => {
  if (m.fetch) fetch(m.fetch, { credentials: "include" }).then((r) => r.json()).then((v) => reply({ ok: v }), (e) => reply({ failed: String(e) }));
  if (m.socket) {
    let said = false;
    const say = (v) => { if (!said) { said = true; reply(v); } };
    const ws = new WebSocket(m.socket);
    ws.onmessage = (e) => { say({ ok: e.data }); ws.close(); };
    ws.onerror = () => say({ failed: "error" });
    ws.onclose = () => say({ failed: "closed" });
  }
  return true;
});
""",
    "page.html": "<!doctype html><p>page</p>",
}


def probe_copy():
    """build/Lun.app under a bundle id of its own, signed ad hoc."""
    app = work / "Lun.app"
    shutil.copytree(Path(sv.ROOT, "build", "Lun.app"), app, symlinks=True)
    subprocess.run(["/usr/libexec/PlistBuddy", "-c", f"Set :CFBundleIdentifier {BUNDLE}", str(app / "Contents/Info.plist")], check=True)
    (app / "Contents/embedded.provisionprofile").unlink(missing_ok=True)
    subprocess.run(["codesign", "-f", "-s", "-", "--entitlements", str(Path(sv.ROOT, "Search.entitlements")), "--deep", str(app)],
                   check=True, capture_output=True)
    return str(app)


def opened(ext_id):
    """A page of the extension's own, once its chrome.runtime is there."""
    tid = sv.cmd({"do": "ext-page", "id": ext_id, "path": "page.html"})["id"]
    for _ in range(40):
        try:
            if sv.ev(tid, "typeof chrome !== 'undefined' && !!chrome.runtime && document.readyState === 'complete'"):
                break
        except RuntimeError:
            pass
        time.sleep(0.25)
    return tid


count = 0


def asks(tid, js, within=40):
    """What the promise `js` came to, in the extension's page."""
    global count
    count += 1
    sv.ev(tid, f"window.__a{count}=null;({js}).then(v=>window.__a{count}=JSON.stringify(v||null),e=>window.__a{count}=JSON.stringify({{failed:String(e)}}));1")
    end = time.time() + within
    while time.time() < end:
        value = sv.ev(tid, f"window.__a{count}")
        if value:
            return json.loads(value)
        time.sleep(0.2)
    return {"failed": "no answer"}


def page_fetch(tid, path):
    return asks(tid, f"fetch('http://{AT}{path}',{{credentials:'include'}}).then(r=>r.json()).then(ok=>({{ok}}))")


def worker_fetch(tid, path):
    return asks(tid, f"chrome.runtime.sendMessage({{fetch:'http://{AT}{path}'}})")


def worker_socket(tid, path):
    return asks(tid, f"chrome.runtime.sendMessage({{socket:'ws://{AT}{path}'}})")


def got_to(path):
    return [r for r in reached if r[0] == path]


def main():
    t = sv.T()
    folder = work / "ext"
    folder.mkdir()
    for name, body in FILES.items():
        (folder / name).write_text(body)
    sv.APP = probe_copy()
    http, socks = live.start_http(), live.start_socks()
    socks_port = socks.server_address[1]
    try:
        sv.setup(sidebar=True, spaces=True)
        sv.launch()
        sv.cmd({"do": "ext-folder", "path": str(folder), "yes": True})
        ext = None
        for _ in range(60):
            ext = next((x for x in sv.cmd({"do": "extensions"})["extensions"] if x["name"] == "SpaceProxy" and x["loaded"]), None)
            if ext:
                break
            time.sleep(0.25)
        t.ok("the extension loads", ext is not None)
        if not ext:
            return t
        home = live.space()["spaces"][0]["id"]
        live.space(action="new", name="Through", fresh=True)
        live.space(action="new", name="Direct", fresh=True)
        listed = {s["name"]: s["id"] for s in live.space()["spaces"]}
        T, D = listed["Through"], listed["Direct"]
        live.route(T, "http", host="127.0.0.1", port=http.server_port)
        live.route(D, "direct")

        # 1. In the space with a proxy.
        live.go(T)
        live.settle(live.opened(f"http://{AT}/login"))
        t.ok("the space is signed in to the site, through its proxy", bool(got_to("/login")), live.seen[-4:])
        page = opened(ext["id"])
        before = len(live.asked("http", "probe.test"))
        got = page_fetch(page, "/api?page")
        t.ok("a fetch from the extension's page is answered, with the space's sign-in",
             got.get("ok") == {"cookie": "session=through"}, got)
        t.ok("through the space's proxy", len(live.asked("http", "probe.test")) > before, live.seen[-4:])
        before = len(live.asked("http", "probe.test"))
        got = worker_fetch(page, "/api?worker")
        t.ok("one from its worker too", got.get("ok") == {"cookie": "session=through"}
             and len(live.asked("http", "probe.test")) > before, (got, live.seen[-4:]))
        got = page_fetch(page, "/bounce?hop")
        t.ok("a redirect to another host goes through it as well",
             got.get("ok") == {"cookie": ""} and bool(live.asked("http", "hop.test")), (got, live.seen[-4:]))
        before = len(live.asked("http", "probe.test"))
        got = worker_socket(page, "/socket?through")
        t.ok("and the worker's WebSocket", got.get("ok") == "hello"
             and len(live.asked("http", "probe.test")) > before, (got, live.seen[-4:]))

        # 2. In the one with none.
        live.go(D)
        page = opened(ext["id"])
        was = len(live.seen)
        fetched, socketed = page_fetch(page, "/api?direct"), worker_socket(page, "/socket?direct")
        t.ok("with No Proxy, neither a fetch nor a socket reaches the site", "failed" in fetched and "failed" in socketed, (fetched, socketed))
        t.ok("nor the other space's proxy", len(live.seen) == was, live.seen[was:])

        # 3. Another proxy: no session kept from before is used.
        live.route(T, "socks5", host="127.0.0.1", port=socks_port)
        live.go(T)
        page = opened(ext["id"])
        was = len(live.asked("http"))
        got = page_fetch(page, "/api?socks")
        t.ok("changed to a SOCKS5 proxy, the next fetch goes through that",
             got.get("ok") == {"cookie": "session=through"} and bool(live.asked("socks", "probe.test")), (got, live.seen[-4:]))
        before = len(live.asked("socks", "probe.test"))
        got = worker_socket(page, "/socket?socks")
        t.ok("and the next socket", got.get("ok") == "hello" and len(live.asked("socks", "probe.test")) > before, (got, live.seen[-4:]))
        t.ok("and nothing more through the old one", len(live.asked("http")) == was, live.seen[-6:])

        # 4. The proxy gone.
        live.stop(socks, live.socks_tunnels)
        fetched, socketed = page_fetch(page, "/api?gone"), worker_socket(page, "/socket?gone")
        t.ok("with the proxy stopped, both fail", "failed" in fetched and "failed" in socketed, (fetched, socketed))
        t.ok("and nothing reached the site", not got_to("/api?gone") and not got_to("/socket?gone"), reached[-4:])

        # 5. On the profile's own space: the route its extensions' pages take.
        live.route(home, "http", host="127.0.0.1", port=http.server_port)
        live.go(home)
        page = opened(ext["id"])
        fetched, socketed = page_fetch(page, "/api?home"), worker_socket(page, "/socket?home")
        t.ok("a proxy on the profile's own space is taken too",
             fetched.get("ok") == {"cookie": ""} and socketed.get("ok") == "hello", (fetched, socketed))
    finally:
        sv.finish()
        for server, tunnels in ((http, live.http_tunnels), (socks, live.socks_tunnels)):
            try:
                live.stop(server, tunnels)
            except OSError:
                pass
        for kind in ("WebKit", "Caches", "HTTPStorages"):
            shutil.rmtree(Path.home() / "Library" / kind / BUNDLE, ignore_errors=True)
        shutil.rmtree(work, ignore_errors=True)
    return t


if __name__ == "__main__":
    t = main()
    t.done()
    sys.exit(1 if t.failed else 0)
