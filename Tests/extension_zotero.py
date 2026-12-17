#!/usr/bin/env python3
"""Zotero Connector from the Chrome Web Store saves an article as one, in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/extension_zotero.py [URL…]`.
Same harness as extension_install_event.py: a copy of build/Lun.app under
a bundle id of its own, in a world of its own, started hidden; the copy, its
WebKit folders and the world are removed afterwards.

The Connector reads a page with translators, code its sandbox page evals, in a
frame its offscreen document makes inside a closed shadow root (#1611). When
that frame can't eval, no translator matches and an article is saved as a bare
web page. Zotero itself is a stand-in here: a server at the address the app
listens on, which keeps what the Connector sends it. It needs the network, for
the Connector from the store and its translators from zotero.org, and that
address free, so quit Zotero first.

An article page of its own, with a PDF, is saved; and each URL named after it.
"""
import json
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("zotero-connector")
BUNDLE = "com.lunbrowser.lun.zoteroconnector"
STORE_ID = "ekhagklcjbdpajgpjgmbionohlpdbjgc"
work = Path(tempfile.mkdtemp(prefix="lun-zotero-"))
PDF = b"%PDF-1.4\n1 0 obj<</Type/Catalog>>endobj\ntrailer<</Root 1 0 R>>\n%%EOF\n"
ARTICLE = """<!doctype html><html><head><meta charset="utf-8"><title>What a Frame May Run - Journal of Probes</title>
<meta name="citation_title" content="What a Frame May Run">
<meta name="citation_author" content="Kohl, Ada"><meta name="citation_author" content="Berg, Nils">
<meta name="citation_journal_title" content="Journal of Probes"><meta name="citation_publication_date" content="2026/12/15">
<meta name="citation_volume" content="4"><meta name="citation_issue" content="2">
<meta name="citation_firstpage" content="11"><meta name="citation_lastpage" content="29">
<meta name="citation_doi" content="10.5555/probe.2026.4"><meta name="citation_issn" content="1234-5679">
<meta name="citation_pdf_url" content="BASE/article.pdf"></head>
<body><h1>What a Frame May Run</h1><p>Ada Kohl and Nils Berg</p></body></html>"""


class Article(BaseHTTPRequestHandler):
    def do_GET(self):
        pdf = self.path == "/article.pdf"
        body = PDF if pdf else ARTICLE.replace("BASE", f"http://127.0.0.1:{self.server.server_port}").encode()
        self.send_response(200); self.send_header("Content-Type", "application/pdf" if pdf else "text/html")
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)

    def log_message(self, *a): pass


# What the Connector told Zotero, in order: the method, and its data.
said = []


class Zotero(BaseHTTPRequestHandler):
    """As much of the app's connector server as a save asks for."""
    def do_POST(self):
        data = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        method = self.path.split("?")[0].removeprefix("/connector/")
        if method == "saveAttachment":
            said.append((method, {"bytes": data[:5].decode("latin-1"), **json.loads(self.headers.get("X-Metadata") or "{}")}))
        else:
            try: said.append((method, json.loads(data or b"null")))
            except ValueError: said.append((method, None))
        status, answer = 200, {}
        if method == "ping": answer = {"prefs": {"downloadAssociatedFiles": True, "automaticSnapshots": False, "reportActiveURL": False}}
        elif method == "getSelectedCollection":
            answer = {"libraryID": 1, "libraryName": "My Library", "libraryEditable": True, "filesEditable": True, "editable": True,
                      "id": None, "name": "My Library", "targets": [{"id": "L1", "name": "My Library", "filesEditable": True, "level": 0}], "tags": {}}
        elif method in ("saveItems", "saveSnapshot", "saveAttachment"): status = 201
        elif method in ("getTranslators", "getTranslatorCode"): status = 404
        elif method == "hasAttachmentResolvers": answer = False
        body = json.dumps(answer).encode()
        self.send_response(status); self.send_header("Content-Type", "application/json"); self.send_header("X-Zotero-Version", "10.0.10")
        self.send_header("X-Zotero-Connector-API-Version", "3")
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)

    do_GET = do_POST

    def log_message(self, *a): pass


def serve(port, handler):
    server = ThreadingHTTPServer(("127.0.0.1", port), handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server


def probe_copy():
    app = work / "Lun.app"
    shutil.copytree(Path(sv.ROOT, "build", "Lun.app"), app, symlinks=True)
    subprocess.run(["/usr/libexec/PlistBuddy", "-c", f"Set :CFBundleIdentifier {BUNDLE}", str(app / "Contents/Info.plist")], check=True)
    (app / "Contents/embedded.provisionprofile").unlink(missing_ok=True)
    subprocess.run(["codesign", "-f", "-s", "-", "--entitlements", str(Path(sv.ROOT, "Search.entitlements")), "--deep", str(app)],
                   check=True, capture_output=True)
    return str(app)


def package():
    crx = work / f"{STORE_ID}.crx"
    url = ("https://clients2.google.com/service/update2/crx?response=redirect&prodversion=149.0"
           f"&acceptformat=crx2,crx3&x=id%3D{STORE_ID}%26uc")
    with urllib.request.urlopen(url, timeout=60) as r:
        crx.write_bytes(r.read())
    return crx


def extension():
    return next((x for x in sv.cmd({"do": "extensions"})["extensions"] if x["id"] == STORE_ID and x["loaded"]), None)


def button(tab):
    """What the Connector's button says it would save from the page in front."""
    sv.cmd({"do": "select", "id": tab})
    return (extension() or {}).get("action") or ""


def welcomed(url):
    """Past the welcome a new Connector shows on its first press, in place of
    a save: until then its button keeps its name. Closing the page ends it."""
    for _ in range(4):
        tab = sv.cmd({"do": "open", "url": url})["id"]
        sv.cmd({"do": "wait", "id": tab})
        name = button(tab)
        time.sleep(6)
        if button(tab).startswith("Save to Zotero"): break
        sv.cmd({"do": "ext-press", "id": STORE_ID})
        time.sleep(3)
        sv.cmd({"do": "close", "id": tab})
        time.sleep(1)
    else: return name
    sv.cmd({"do": "close", "id": tab})
    return ""


def save(url, within=45):
    """The page opened and the Connector's button pressed: what the button
    said, the item it sent, and the files with it."""
    tab = sv.cmd({"do": "open", "url": url})["id"]
    sv.cmd({"do": "wait", "id": tab}); sv.cmd({"do": "select", "id": tab})
    title, end = "", time.time() + 25
    while time.time() < end:
        title = button(tab)
        if title.startswith("Save to Zotero") and "Web Page" not in title: break
        time.sleep(0.5)
    since = len(said)
    sv.cmd({"do": "ext-press", "id": STORE_ID})
    end = time.time() + within
    while time.time() < end and not any(m in ("saveItems", "saveSnapshot") for m, _ in said[since:]): time.sleep(0.5)
    end = time.time() + 12
    while time.time() < end and not any(m in ("saveAttachment", "saveSnapshot") for m, _ in said[since:]): time.sleep(0.5)
    new = said[since:]
    item = next((d["items"][0] for m, d in new if m == "saveItems" and d), None)
    if item is None and any(m == "saveSnapshot" for m, _ in new): item = {"itemType": "webpage"}
    files = [d for m, d in new if m == "saveAttachment"]
    print(f"       {url}\n         page: {sv.ev(tab, 'document.title')!r}; button: {title!r}\n         sent: {[m for m, _ in new]}\n"
          f"         item: {json.dumps(item, ensure_ascii=False)[:700]}\n         files: {files}")
    sv.cmd({"do": "close", "id": tab})
    return title, item or {}, files


def main():
    t = sv.T()
    app = serve(23119, Zotero)
    site = serve(0, Article)
    crx = package()
    sv.APP = probe_copy()
    try:
        sv.setup()
        sv.launch()
        sv.cmd({"do": "ext-answer", "answer": "yes"})
        sv.cmd({"do": "ext-crx", "path": str(crx), "id": STORE_ID})
        for _ in range(120):
            if extension(): break
            time.sleep(0.25)
        t.ok("Zotero Connector loads", extension() is not None)
        if not extension(): return t
        sv.cmd({"do": "ext-sites", "id": STORE_ID, "mode": "all"})
        # Its translators come from zotero.org the first time it starts.
        time.sleep(20)
        article = f"http://localhost:{site.server_port}/article"
        stuck = welcomed(article)
        t.ok("its welcome is over after its first press", not stuck, stuck)
        title, item, files = save(article)
        t.ok("its button offers an article, not a web page", title.startswith("Save to Zotero") and "Web Page" not in title, title)
        t.ok("an article is saved as one", item.get("itemType") == "journalArticle", item)
        t.ok("… with its title, authors, journal and DOI",
             item.get("title") == "What a Frame May Run" and [c.get("lastName") for c in item.get("creators", [])] == ["Kohl", "Berg"]
             and item.get("publicationTitle") == "Journal of Probes" and item.get("DOI") == "10.5555/probe.2026.4", item)
        t.ok("… and its PDF", any(f.get("bytes") == "%PDF-" for f in files), files)
        for url in sys.argv[1:]:
            title, item, files = save(url)
            t.ok(f"{url}: an article", item.get("itemType") == "journalArticle", item.get("itemType"))
    finally:
        sv.finish()
        app.shutdown(); site.shutdown()
        for kind in ("WebKit", "Caches", "HTTPStorages"):
            shutil.rmtree(Path.home() / "Library" / kind / BUNDLE, ignore_errors=True)
        shutil.rmtree(work, ignore_errors=True)
    return t


if __name__ == "__main__":
    t = main()
    t.done()
    sys.exit(1 if t.failed else 0)
