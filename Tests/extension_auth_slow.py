#!/usr/bin/env python3
"""A sign-in that takes longer than WebKit lets a worker idle still comes
back to the extension that started it (#1384), in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/extension_auth_slow.py`. It
runs in a world of its own with split_view.py's harness: started hidden,
everything removed afterwards. It takes about three minutes.

WebKit unloads an idle worker after about half a minute, and a worker
waiting for chrome.identity.launchWebAuthFlow is idle to it: the redirect
came back to nobody, and the extension stayed on its sign-in. A local
extension starts an interactive flow from its worker with a provider on this
Mac that redirects after a while, then trades the code for a token at a slow
token endpoint. Checked: a quick flow and one of 40 s both end signed in, in
the worker that started them; and once a flow is over, the worker unloads
when idle as before.
"""
import json
import shutil
import sys
import tempfile
import threading
import time
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("ext-auth-slow")
work = Path(tempfile.mkdtemp(prefix="lun-auth-slow-"))
NAME = "SlowAuth"
EXT = {"id": None}


class Provider(BaseHTTPRequestHandler):
    def do_GET(self):
        path, _, query = self.path.partition("?")
        kind, body = "text/html", "<!doctype html><title>provider</title>"
        if path == "/authorize":
            back = f"https://{EXT['id']}.chromiumapp.org/cb?code=probe"
            body += f"<script>setTimeout(() => location = {json.dumps(back)}, {int(query)} * 1000)</script>"
        elif path == "/token":
            time.sleep(8)
            kind, body = "application/json", '{"signed": "in"}'
        data = body.encode()
        self.send_response(200)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *a): pass


srv = ThreadingHTTPServer(("127.0.0.1", 0), Provider)
threading.Thread(target=srv.serve_forever, daemon=True).start()
SITE = f"http://127.0.0.1:{srv.server_port}"

FILES = {
    "manifest.json": json.dumps({
        "manifest_version": 3, "name": NAME, "version": "1.0",
        "background": {"service_worker": "sw.js"}, "permissions": ["identity", "storage"],
        "host_permissions": ["http://127.0.0.1/*"],
    }),
    "sw.js": """
const born = Math.random();
chrome.runtime.onMessage.addListener((m, sender, reply) => {
  if (m === 'born') { reply(born); return; }
  if (!m.authorize) return;
  (async () => {
    await chrome.storage.local.set({ outcome: null });
    reply(born);
    const back = await chrome.identity.launchWebAuthFlow({ url: m.authorize, interactive: true });
    const token = await (await fetch(m.token)).json();
    return { code: new URL(back).searchParams.has('code'), signed: token.signed, born };
  })().then((outcome) => chrome.storage.local.set({ outcome }), (e) => chrome.storage.local.set({ outcome: String(e) }));
  return true;
});
""",
    "page.html": "<!doctype html><title>page</title>",
}


def run(tid, js, within=15):
    """`js`, a promise, in the tab; its JSON, or "timeout"."""
    key = f"__r{uuid.uuid4().hex[:8]}"
    sv.ev(tid, f"window.{key}=null;Promise.resolve().then(()=>{js}).then(v=>window.{key}=JSON.stringify(v===undefined?null:v),"
               f"e=>window.{key}=JSON.stringify('threw '+String(e)));1")
    end = time.time() + within
    while time.time() < end:
        value = sv.ev(tid, f"window.{key}")
        if value: return json.loads(value)
        time.sleep(0.2)
    return "timeout"


def ask(js):
    """Through one of the extension's pages, closed again at once: an open
    one keeps the worker up by itself."""
    tid = sv.cmd({"do": "ext-page", "id": EXT["id"], "path": "page.html"})["id"]
    time.sleep(1)
    said = run(tid, js)
    sv.cmd({"do": "close", "id": tid})
    return said


def flow(wait):
    began = ask("chrome.runtime.sendMessage(" + json.dumps({"authorize": f"{SITE}/authorize?{wait}", "token": f"{SITE}/token"}) + ")")
    time.sleep(wait + 12)
    return began, ask("chrome.storage.local.get().then(r => r.outcome)")


def main():
    t = sv.T()
    try:
        folder = work / NAME
        folder.mkdir()
        for file, body in FILES.items(): (folder / file).write_text(body)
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
        EXT["id"] = ext["id"]
        for wait in (2, 40):
            began, outcome = flow(wait)
            t.ok(f"a redirect after {wait} s ends signed in, in the worker that asked",
                 outcome == {"code": True, "signed": "in", "born": began}, (began, outcome))
        before = ask("chrome.runtime.sendMessage('born')")
        time.sleep(100)
        after = ask("chrome.runtime.sendMessage('born')")
        t.ok("the flow over, an idle worker unloads as before", isinstance(after, float) and after != before, (before, after))
    finally:
        sv.finish()
        shutil.rmtree(work, ignore_errors=True)
    return t


if __name__ == "__main__":
    result = main()
    result.done()
    sys.exit(1 if result.failed else 0)
