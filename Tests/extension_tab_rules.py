#!/usr/bin/env python3
"""An extension's rule for one tab stays out of every other tab, in a
hidden probe.

Build first (`./build.sh`), then `python3 Tests/extension_tab_rules.py`.
It runs a copy of build/Lun.app under a bundle id of its own, in a world
of its own with split_view.py's harness, started hidden; the copy, its
WebKit folders and the world are removed afterwards.

Mobile Simulator sets declarativeNetRequest session rules for the tab it
simulates in (`tabIds`): a phone's User-Agent and `Cache-Control: no-cache`
on every request there, and `script-src 'none'` on the tab's page, which
it draws over itself. WebKit has no tabs in its rules and carried them out
in every tab: no page anywhere ran its scripts, and nothing came from the
cache (#496). Served here: pages that say which headers reached them and
whether their script ran. What is checked:

- a request-header rule for another tab doesn't reach this tab's page;
- nor does a rule for another tab that blocks the page's scripts;
- a rule for every tab still does, so rules still work at all;
- the rule left out is in the extension's error list.
"""
import json
import shutil
import subprocess
import sys
import tempfile
import threading
import time
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("ext-tab-rules")
BUNDLE = "com.lunbrowser.lun.exttabrules"
work = Path(tempfile.mkdtemp(prefix="search-exttabrules-"))
# No tab has this id: in Chrome a rule for it applies nowhere.
ELSEWHERE = 424242
seen = {}


class Site(BaseHTTPRequestHandler):
    """Remembers the headers each page was asked with; its script says it ran."""
    protocol_version = "HTTP/1.1"

    def do_GET(self):
        seen[self.path] = {k.lower(): v for k, v in self.headers.items()}
        body = b"<!doctype html><title>page</title><script>window.ran = true</script>"
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a):
        pass


FILES = {
    "manifest.json": json.dumps({
        "manifest_version": 3, "name": "TabRules", "version": "1.0",
        "background": {"service_worker": "sw.js"},
        "permissions": ["declarativeNetRequest"],
        "host_permissions": ["http://127.0.0.1/*"],
    }),
    "sw.js": """
chrome.runtime.onMessage.addListener((m, sender, reply) => {
  chrome.declarativeNetRequest.updateSessionRules(m).then(() => reply({ ok: true }), (e) => reply({ error: String(e) }));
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


def run(tid, js, within=10):
    key = f"__r{int(time.time() * 1000)}"
    sv.ev(tid, f"window.{key}=null;Promise.resolve().then(()=>{js}).then(v=>window.{key}=JSON.stringify(v===undefined?null:v),"
               f"e=>window.{key}=JSON.stringify({{error:String(e)}}));1")
    end = time.time() + within
    while time.time() < end:
        value = sv.ev(tid, f"window.{key}")
        if value:
            return json.loads(value)
        time.sleep(0.25)
    return "timeout"


def visit(url):
    """A plain tab at url, once it has loaded: whether its script ran."""
    tid = sv.cmd({"do": "open", "url": url})["id"]
    for _ in range(60):
        if sv.ev(tid, "document.readyState") == "complete" and sv.ev(tid, "location.href") == url:
            break
        time.sleep(0.25)
    return sv.ev(tid, "window.ran === true")


def main():
    t = sv.T()
    site = ThreadingHTTPServer(("127.0.0.1", 0), Site)
    threading.Thread(target=site.serve_forever, daemon=True).start()
    base = f"http://127.0.0.1:{site.server_port}"
    folder = work / "ext"
    folder.mkdir()
    for name, body in FILES.items():
        (folder / name).write_text(body)
    sv.APP = probe_copy()
    try:
        sv.setup()
        sv.launch()
        sv.cmd({"do": "ext-folder", "path": str(folder), "yes": True})
        ext = None
        for _ in range(60):
            ext = next((x for x in sv.cmd({"do": "extensions"})["extensions"] if x["name"] == "TabRules" and x["loaded"]), None)
            if ext:
                break
            time.sleep(0.25)
        t.ok("the extension loads", ext is not None)
        if not ext:
            return t
        tid = sv.cmd({"do": "ext-page", "id": ext["id"], "path": "page.html"})["id"]
        time.sleep(1.5)

        before = visit(base + "/before")
        t.ok("a page loads and runs its script before any rule", before is True and "/before" in seen, (before, list(seen)))

        types = ["main_frame", "sub_frame", "xmlhttprequest"]
        rules = [
            {"id": 1, "priority": 1, "condition": {"urlFilter": "|http://127.0.0.1", "resourceTypes": types, "tabIds": [ELSEWHERE]},
             "action": {"type": "modifyHeaders", "requestHeaders": [{"header": "User-Agent", "operation": "set", "value": "TabOnly/1.0"}]}},
            {"id": 2, "priority": 1, "condition": {"urlFilter": "|http://127.0.0.1", "resourceTypes": ["main_frame"], "tabIds": [ELSEWHERE]},
             "action": {"type": "modifyHeaders", "responseHeaders": [
                 {"header": "content-security-policy", "operation": "set", "value": "script-src 'none'"}]}},
            {"id": 3, "priority": 1, "condition": {"urlFilter": "|http://127.0.0.1", "resourceTypes": types},
             "action": {"type": "modifyHeaders", "requestHeaders": [{"header": "Accept-Language", "operation": "set", "value": "x-every"}]}},
        ]
        r = run(tid, f"chrome.runtime.sendMessage({json.dumps({'removeRuleIds': [1, 2, 3], 'addRules': rules})})")
        t.ok("the rules are taken", r == {"ok": True}, r)
        time.sleep(1)

        ran = visit(base + "/plain")
        heard = seen.get("/plain", {})
        t.ok("a rule for every tab reaches the page", heard.get("accept-language") == "x-every", heard)
        t.ok("a request-header rule for another tab doesn't", "TabOnly" not in heard.get("user-agent", ""), heard)
        t.ok("a rule for another tab doesn't stop the page's script", ran is True, ran)

        time.sleep(1)
        reported = next(x for x in sv.cmd({"do": "extensions"})["extensions"] if x["id"] == ext["id"]).get("reported", [])
        t.ok("the rules left out are in its error list",
             any("rule 1 left out" in r for r in reported) and any("rule 2 left out" in r for r in reported), reported)
    finally:
        sv.finish()
        site.shutdown()
        for kind in ("WebKit", "Caches", "HTTPStorages"):
            shutil.rmtree(Path.home() / "Library" / kind / BUNDLE, ignore_errors=True)
        shutil.rmtree(work, ignore_errors=True)
    return t


if __name__ == "__main__":
    t = main()
    t.done()
    sys.exit(1 if t.failed else 0)
