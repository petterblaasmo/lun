#!/usr/bin/env python3
"""An extension's page framed in a website reads the hosts the extension has
been granted, and nothing else does (#1384), in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/extension_panel_requests.py`.
It runs in a world of its own with split_view.py's harness: started hidden,
everything removed afterwards.

WebKit runs such a page in the website's process and holds it to CORS for
every host, where Chrome lets an extension's page read what it has been
granted wherever it is framed. A sign-in panel had its token and couldn't
read the account with it: the API sends no CORS headers. A local extension
puts its panel in a site on http://localhost; it is granted
http://127.0.0.1, and not http://[::1].

Checked, from the panel: XMLHttpRequest and fetch read the granted host, with
the Authorization header; events, response types, a POST's body, a 404,
abort and timeout are as an XMLHttpRequest's are; a host that isn't granted,
and a redirect from a granted one to it, are refused; the site's cookies go
only when asked for, and never from a private tab. And from the website
itself and the extension's content script: the same host stays unreadable.
"""
import json
import shutil
import socket
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("ext-panel-requests")
work = Path(tempfile.mkdtemp(prefix="lun-panel-requests-"))
NAME = "PanelRequests"
seen = []


class Server(BaseHTTPRequestHandler):
    def answer(self):
        length = int(self.headers.get("Content-Length") or 0)
        sent = self.rfile.read(length).decode() if length else ""
        path = self.path.split("?")[0]
        seen.append({"method": self.command, "path": self.path, "cookie": self.headers.get("Cookie") or ""})
        status, kind, extra = 200, "application/json", []
        body = json.dumps({"auth": self.headers.get("Authorization") or "", "type": self.headers.get("Content-Type") or "",
                           "method": self.command, "sent": sent, "name": "Blåbær"}, ensure_ascii=False)
        if path == "/site": kind, body = "text/html", "<!doctype html><title>site</title><p>site"
        elif path == "/login": kind, body, extra = "text/html", "<!doctype html><title>login</title>", [("Set-Cookie", "session=1; Path=/")]
        elif path == "/missing": status, body = 404, '{"error": "missing"}'
        elif path == "/xml": kind, body = "application/xml", "<a><b>1</b></a>"
        elif path == "/slow": time.sleep(3)
        elif path == "/away": status, body, extra = 302, "", [("Location", f"http://[::1]:{other.server_port}/secret")]
        data = body.encode()
        try:
            self.send_response(status)
            for k, v in extra: self.send_header(k, v)
            self.send_header("Content-Type", kind)
            self.send_header("X-Account", "a1")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
        except OSError:
            pass

    do_GET = do_POST = do_OPTIONS = answer

    def log_message(self, *a): pass


class Six(ThreadingHTTPServer):
    address_family = socket.AF_INET6


srv = ThreadingHTTPServer(("127.0.0.1", 0), Server)
other = Six(("::1", 0), Server)
for s in (srv, other): threading.Thread(target=s.serve_forever, daemon=True).start()
SITE = f"http://localhost:{srv.server_port}"
API = f"http://127.0.0.1:{srv.server_port}"
OTHER = f"http://[::1]:{other.server_port}"

SEND = """
const send = (url, { method = 'GET', headers = {}, body, type = '', cookies = false, timeout = 0, abort = 0 } = {}) => new Promise((done) => {
  const x = new XMLHttpRequest(), told = [];
  x.onreadystatechange = () => told.push(x.readyState);
  for (const name of ['load', 'error', 'abort', 'timeout']) x['on' + name] = () => told.push(name);
  x.addEventListener('loadend', () => {
    let response = x.response;
    if (response instanceof ArrayBuffer) response = 'bytes ' + new TextDecoder().decode(response).length;
    else if (response instanceof Blob) response = 'blob ' + response.type;
    else if (response instanceof Document) response = 'document ' + response.documentElement.tagName;
    done({ status: x.status, response, told: told.filter((v, i) => v !== told[i - 1]), account: x.getResponseHeader('X-Account'),
           all: /x-account: a1\\r\\n/i.test(x.getAllResponseHeaders()), url: x.responseURL, real: x instanceof XMLHttpRequest });
  });
  x.open(method, url);
  x.responseType = type; x.withCredentials = cookies; x.timeout = timeout;
  for (const [k, v] of Object.entries(headers)) x.setRequestHeader(k, v);
  x.send(body);
  if (abort) setTimeout(() => x.abort(), abort);
});
const read = (url, init) => fetch(url, init).then(async (r) => ({ status: r.status, response: await r.text() }), (e) => ({ status: 0, error: String(e) }));
"""
FILES = {
    "manifest.json": json.dumps({
        "manifest_version": 3, "name": NAME, "version": "1.0",
        "host_permissions": ["http://127.0.0.1/*"],
        "content_scripts": [{"matches": ["http://localhost/site*"], "js": ["content.js"]}],
        "web_accessible_resources": [{"resources": ["panel.html", "panel.js"], "matches": ["<all_urls>"]}],
    }),
    "content.js": SEND + f"""
const say = (k, v) => document.documentElement.setAttribute('data-' + k, JSON.stringify(v));
window.addEventListener('message', (e) => {{ if (e.data && e.data.panel) say('panel', e.data.panel); }});
(async () => {{ say('content', [await send('{API}/content-xhr'), await read('{API}/content-fetch', {{ credentials: 'omit' }})]); }})();
const frame = document.createElement('iframe');
frame.src = chrome.runtime.getURL('panel.html');
document.documentElement.appendChild(frame);
""",
    "panel.html": "<!doctype html><title>panel</title><script src=panel.js></script>",
    "panel.js": SEND + f"""
(async () => {{
  const auth = {{ Authorization: 'Bearer probe' }};
  const panel = {{
    xhr: await send('{API}/xhr', {{ headers: auth }}),
    fetch: await read('{API}/omit', {{ credentials: 'omit', headers: auth }}),
    post: await send('{API}/post', {{ method: 'POST', body: JSON.stringify({{ a: 1 }}), type: 'json', headers: {{ 'Content-Type': 'application/json' }} }}),
    missing: await send('{API}/missing'),
    bytes: await send('{API}/bytes', {{ type: 'arraybuffer' }}),
    blob: await send('{API}/blob', {{ type: 'blob' }}),
    xml: await send('{API}/xml', {{ type: 'document' }}),
    timeout: await send('{API}/slow', {{ timeout: 400 }}),
    abort: await send('{API}/slow', {{ abort: 400 }}),
    own: await send(chrome.runtime.getURL('panel.html')),
    cookies: await send('{API}/cookies', {{ cookies: true }}),
    cookiesFetch: await read('{API}/cookies-fetch', {{ credentials: 'include' }}),
    plainFetch: await read('{API}/plain-fetch'),
    other: await send('{OTHER}/secret'),
    otherFetch: await read('{OTHER}/secret', {{ credentials: 'omit' }}),
    away: await send('{API}/away'),
  }};
  parent.postMessage({{ panel }}, '*');
}})().catch((e) => parent.postMessage({{ panel: {{ threw: String(e) }} }}, '*'));
""",
}


def attr(tid, name, within=25):
    """What the site's page was told, as JSON."""
    end = time.time() + within
    while time.time() < end:
        value = sv.ev(tid, f"document.documentElement.getAttribute('data-{name}') || ''")
        if value: return json.loads(value)
        time.sleep(0.25)
    return None


def site(private=False):
    seen.clear()
    tid = sv.cmd({"do": "open", "url": f"{SITE}/site", "private": private})["id"]
    return tid, attr(tid, "panel") or {}


def carried(path):
    """The Cookie header of each request that came for `path`."""
    return [x["cookie"] for x in seen if x["path"] == path and x["method"] != "OPTIONS"]


def main():
    t = sv.T()
    folder = work / NAME
    folder.mkdir()
    for file, body in FILES.items(): (folder / file).write_text(body)
    try:
        sv.setup(); sv.launch()
        sv.cmd({"do": "ext-answer", "answer": "yes"})
        sv.cmd({"do": "ext-folder", "path": str(folder), "yes": True})
        ext = None
        for _ in range(80):
            ext = next((x for x in sv.cmd({"do": "extensions"})["extensions"] if x["name"] == NAME and x["loaded"]), None)
            if ext: break
            time.sleep(0.25)
        t.ok("the extension loads", ext is not None)
        if not ext: return t
        sv.cmd({"do": "open", "url": f"{API}/login"}); time.sleep(2)

        tid, p = site()
        got = lambda name: p.get(name) or {}
        said = lambda name: json.loads(got(name).get("response") or "{}")
        x = got("xhr")
        t.ok("XMLHttpRequest reads the granted host, with its Authorization", x.get("status") == 200 and said("xhr").get("auth") == "Bearer probe", x or p)
        t.ok("its events, headers and address are there", x.get("told") == [1, 2, 3, 4, "load"] and x.get("account") == "a1" and x.get("all")
             and x.get("url") == f"{API}/xhr" and x.get("real"), x)
        t.ok("its text is read as UTF-8", said("xhr").get("name") == "Blåbær", x)
        t.ok("fetch without credentials reads it", got("fetch").get("status") == 200 and said("fetch").get("auth") == "Bearer probe", got("fetch"))
        r = got("post").get("response") or {}
        t.ok("a POST's body and type arrive, and its answer as JSON", (r.get("method"), r.get("sent"), r.get("type")) == ("POST", '{"a":1}', "application/json"), got("post"))
        t.ok("a 404 loads with its body", got("missing").get("status") == 404 and "missing" in (got("missing").get("response") or ""), got("missing"))
        t.ok("arraybuffer, blob and document answers", str(got("bytes").get("response")).startswith("bytes ") and got("blob").get("response") == "blob application/json"
             and got("xml").get("response") == "document a", (got("bytes"), got("blob"), got("xml")))
        t.ok("a timeout and an abort end it", got("timeout").get("told") == [1, 4, "timeout"] and got("abort").get("told") == [1, 4, "abort"], (got("timeout"), got("abort")))
        t.ok("the extension's own file is read as before", "panel.js" in (got("own").get("response") or ""), got("own"))
        t.ok("cookies go only when asked for", carried("/xhr") == [""] and carried("/omit") == [""]
             and carried("/cookies") == ["session=1"] and carried("/cookies-fetch") == ["session=1"],
             [carried(path) for path in ("/xhr", "/omit", "/cookies", "/cookies-fetch")])

        t.ok("a host that isn't granted is refused", got("other").get("status") == 0 and got("other").get("told", [])[-1:] == ["error"]
             and got("otherFetch").get("status") == 0, (got("other"), got("otherFetch")))
        # The two above go out, as any site's would, and can't be read.
        t.ok("and so is a redirect to it, which never goes out", got("away").get("status") == 0 and len(carried("/secret")) == 2,
             (got("away"), carried("/secret")))
        content = attr(tid, "content")
        t.ok("the extension's content script still can't read the granted host", content is not None and [c["status"] for c in content] == [0, 0], content)
        sv.ev(tid, "window.__r = null; Promise.all([new Promise((ok) => { const x = new XMLHttpRequest(); x.onloadend = () => ok(x.status + x.responseText); "
                   f"x.open('GET', '{API}/page-xhr'); x.send(); }}), fetch('{API}/page-fetch').then((r) => r.text(), () => 'refused')]).then((r) => window.__r = r.join('|')); 1")
        r = None
        for _ in range(40):
            r = sv.ev(tid, "window.__r")
            if r: break
            time.sleep(0.25)
        t.ok("nor can the website itself", r == "0|refused", r)

        sv.cmd({"do": "ext-private", "id": ext["id"], "on": True})
        _, p = site(private=True)
        t.ok("let into private tabs, its panel there reads the granted host", got("xhr").get("status") == 200, got("xhr"))
        paths = ("/xhr", "/omit", "/cookies", "/cookies-fetch", "/plain-fetch")
        t.ok("and never with the other tabs' cookies", all(carried(path) for path in paths) and not any(any(carried(path)) for path in paths),
             {path: carried(path) for path in paths})
    finally:
        sv.finish()
        shutil.rmtree(work, ignore_errors=True)
    return t


if __name__ == "__main__":
    result = main()
    result.done()
    sys.exit(1 if result.failed else 0)
