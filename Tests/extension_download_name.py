#!/usr/bin/env python3
"""The name an extension gives a download, kept across a redirect (issue
1564), in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/extension_download_name.py`.
An extension asks for downloads.download({url, filename}) from a page of its
own; a local server answers at once, after one redirect, after two, or not
at all. The probe's Downloads folder is read back. The last asks what is
left behind: a name whose download failed isn't given to your own
download from the same address afterwards.
"""
import json
import sys
import tempfile
import threading
import time
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("extension-download-name")

MANIFEST = {
    "manifest_version": 3, "name": "Saver", "version": "1.0", "description": "Saves files under names of its own.",
    "permissions": ["downloads"], "host_permissions": ["http://*/*"],
}
NATIVE = """window.native = async (api, args) => {
  const r = await chrome.runtime.sendNativeMessage('search', {api, args});
  if (r && r.error) throw new Error(r.error);
  return r && r.value;
}; 0"""
BODY = b"march\n"
# Answered from another address, as a signed link is.
MOVED = {"/export": "/blob/9f2c", "/twice": "/export"}
DOWN = {"on": False}


class H(BaseHTTPRequestHandler):
    def do_GET(self):
        path = self.path.split("?")[0]
        if path in MOVED:
            self.send_response(302); self.send_header("Location", MOVED[path]); self.send_header("Content-Length", "0"); self.end_headers()
            return
        if path == "/flaky" and DOWN["on"]:
            # Gone before a word of an answer: the download never gets as
            # far as a name.
            self.connection.shutdown(2); self.close_connection = True
            return
        page = path in ("/page", "/")
        body = b"<!doctype html><title>page</title>" if page else BODY
        self.send_response(200)
        self.send_header("Content-Type", "text/html" if page else "application/octet-stream")
        if not page: self.send_header("Content-Disposition", f'attachment; filename="server-{path.split("/")[-1]}.bin"')
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)

    def log_message(self, *a): pass


srv = ThreadingHTTPServer(("127.0.0.1", 0), H); threading.Thread(target=srv.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{srv.server_port}"


def saved():
    folder = Path(sv.SUPPORT) / "Downloads"
    return sorted(str(p.relative_to(folder)) for p in folder.rglob("*") if p.is_file()) if folder.exists() else []


def poll(read, ready, seconds=15):
    end = time.monotonic() + seconds
    while True:
        got = read()
        if ready(got) or time.monotonic() >= end: return got
        time.sleep(0.1)


def ask(page, path, name):
    """downloads.download, and what it added to Downloads (or the failed row)."""
    before = set(saved())
    spec = json.dumps([{"url": BASE + path, "filename": name}])
    sv.ev(page, f"window.__said = null; native('downloads.download', {spec}).then(v => window.__said = [v], e => window.__said = [String(e)]); 0")
    return poll(lambda: sorted(set(saved()) - before),
                lambda new: new or any(r["state"] == "failed" for r in sv.cmd({"do": "downloads-rows"})["rows"]))


def main():
    t = sv.T()
    with tempfile.TemporaryDirectory() as root:
        Path(root, "manifest.json").write_text(json.dumps(MANIFEST))
        Path(root, "page.html").write_text("<!doctype html><title>page</title>")
        try:
            sv.setup(); sv.launch()
            sv.cmd({"do": "ext-folder", "path": root, "yes": True})
            found = poll(lambda: [e for e in sv.cmd({"do": "extensions"})["extensions"] if e["name"] == "Saver" and e["loaded"]], bool, 20)
            t.ok("the extension loads", bool(found))
            site = sv.cmd({"do": "open", "url": f"{BASE}/page"})["id"]
            sv.cmd({"do": "wait", "id": site, "seconds": 10})
            page = sv.cmd({"do": "ext-page", "id": found[0]["id"], "path": "page.html"})["id"]
            sv.cmd({"do": "wait", "id": page, "seconds": 10})
            sv.ev(page, NATIVE)

            for label, path, name in (("answered at once", "/plain", "Plain/march.pdf"),
                                      ("after one redirect", "/export", "Invoices/march.pdf"),
                                      ("after two redirects", "/twice", "april.pdf")):
                got = ask(page, path, name)
                t.ok(f"{label}: saved as {name}", got == [name], got)

            DOWN["on"] = True
            got = ask(page, "/flaky", "stale.pdf")
            rows = sv.cmd({"do": "downloads-rows"})["rows"]
            t.ok("a download the server drops fails", not got and [r["state"] for r in rows] == ["failed"], (got, rows))
            DOWN["on"] = False
            before = set(saved())
            sv.ev(site, "location.href = '/flaky'; 0")
            got = poll(lambda: sorted(set(saved()) - before), bool)
            t.ok("your own download from there later has the server's name", got == ["server-flaky.bin"], got)
        finally:
            t.done(); sv.finish(); srv.shutdown()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
