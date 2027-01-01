#!/usr/bin/env python3
"""A coding agent's folder for files (Sources/Search/AgentFiles.swift), in a
hidden probe: without one picked, a folder of the agent's own in the downloads
folder, made with its first file; with one picked in the question, a download its click starts is
saved there under a name that never replaces a file, a blob one too, in a
headless tab and a live one; attach_file gives a file field files from that
folder only, through the chooser its real click opens; Stop ends a download
still coming and removes what came of it.

    ./build.sh && /usr/bin/python3 Tests/agent_files.py
"""

import os
import shutil
import subprocess
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402
import agent_control as ac  # noqa: E402  (its Client and helpers; its world name is put back below)

sv.use("agent-files")
ac.AGENT_SOCK = f"{sv.SUPPORT}/Agent/agent.sock"
from agent_control import Client, agents, code, node, until  # noqa: E402

t = sv.T()

PAGE = b"""<!doctype html><title>files</title>
<p><a id=dl href="/invoice.pdf">Invoice</a></p>
<p><button id=blob onclick="
  const a = document.createElement('a');
  a.href = window.URL.createObjectURL(new Blob(['made here'], {type: 'text/plain'}));
  a.download = 'export.csv'; document.body.append(a); a.click();">Export</button></p>
<p><a id=slow href="/slow.bin">Slow</a></p>
<p><label>Attachments <input type=file id=up multiple onchange="
  document.getElementById('got').textContent = [...this.files].map(f => f.name + ':' + f.size).join(',')"></label></p>
<p><label for=one id=lbl>Upload logo</label><input type=file id=one style="position:absolute;left:-9999px" onchange="
  document.getElementById('got').textContent = [...this.files].map(f => f.name + ':' + f.size).join(',')"></p>
<p><button id=plain>Nothing</button></p>
<p id=got></p>
"""
PDF = b"%PDF-1.4\n" + b"x" * 2048 + b"\n%%EOF\n"
slow_go = threading.Event()


class Page(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/slow.bin":
            # A download that keeps coming until Stop.
            self.send_response(200)
            self.send_header("Content-Type", "application/octet-stream")
            self.send_header("Content-Disposition", 'attachment; filename="slow.bin"')
            self.send_header("Content-Length", str(10 << 20))
            self.end_headers()
            try:
                for _ in range(400):
                    self.wfile.write(b"y" * 4096)
                    self.wfile.flush()
                    if slow_go.wait(0.05):
                        break
            except OSError:
                pass
            return
        body, kind, extra = {
            "/files": (PAGE, "text/html", {}),
            "/invoice.pdf": (PDF, "application/pdf", {"Content-Disposition": 'attachment; filename="invoice.pdf"'}),
        }.get(self.path, (b"not here", "text/plain", {}))
        self.send_response(200 if body != b"not here" else 404)
        self.send_header("Content-Type", kind)
        for k, v in extra.items():
            self.send_header(k, v)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a):
        pass


srv = ThreadingHTTPServer(("127.0.0.1", 0), Page)
threading.Thread(target=srv.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{srv.server_port}"


def connect(folder=None, home=None):
    """A client, allowed through the bench, with a folder picked or none."""
    def answer():
        until(lambda: agents().get("state") == "asking", 20)
        if folder:
            agents("folder", path=str(folder), home=str(home))
        agents("allow")
    threading.Thread(target=answer, daemon=True).start()
    a = Client("claude-code")
    return a


def handles(a, page):
    read, err = a.tool("read_page", page=page, full=True)
    return read if not err else {"nodes": []}


def got(a, page):
    out, _ = a.tool("evaluate", page=page, js="document.getElementById('got').textContent")
    return out.get("value") if isinstance(out, dict) else None


def main():
    home = Path(tempfile.mkdtemp(prefix="agent-files-")).resolve()
    folder = home / "Agent"
    folder.mkdir()
    (folder / "logo.png").write_bytes(b"\x89PNG" + b"z" * 100)
    (home / "outside.txt").write_text("not yours")
    a = None
    try:
        sv.setup(agents=True)
        sv.launch()

        # ---- no folder picked: its own, in this world's downloads
        own = Path(sv.SUPPORT) / "Downloads" / "Lun Agents"
        a = connect()
        opened, err = a.tool("open_tab", url=f"{BASE}/files")
        page = opened.get("page", "")
        t.ok("allowed with no folder, a headless tab", not err and page, opened)
        t.ok("no folder picked, and none made yet", agents().get("folder") == "" and not own.exists(), agents())
        read = handles(a, page)
        a.tool("click", element=node(read, "link", "Invoice")["element"])
        t.ok("a download is saved in a folder of its own", until(lambda: list(own.glob("*/invoice.pdf")), 10),
             [str(p) for p in own.rglob("*")])
        t.ok("nothing in any other", sorted(p.name for p in folder.iterdir()) == ["logo.png"],
             sorted(p.name for p in folder.iterdir()))
        listed, err = a.tool("list_files")
        t.ok("list_files says where it is", not err and Path(listed.get("folder", "/")).parent == own
             and [f["name"] for f in listed.get("files", [])] == ["invoice.pdf"], listed)
        read = handles(a, page)
        box = next((n for n in read["nodes"] if "Attachments" in n.get("name", "")), None)
        attached, err = a.tool("attach_file", element=(box or {}).get("element", "p1.s1.e1"), files=["invoice.pdf"])
        t.ok("attach_file gives one from it", not err and attached.get("attached") == ["invoice.pdf"], attached)
        out, err = a.tool("attach_file", element=(box or {}).get("element", "p1.s1.e1"), files=["../../outside.txt"])
        t.ok("…and nothing outside it", err and code(out) == "not_in_folder", out)
        a.tool("disconnect")
        a.close()
        until(lambda: not agents().get("connected"), 10)

        # ---- a folder picked in the question
        a = connect(home, home)
        opened, err = a.tool("open_tab", url=f"{BASE}/files")
        state = agents()
        t.ok("the home folder itself is refused, and nothing given", not err and state.get("folder") == ""
             and state.get("folderRefused"), state)
        a.tool("disconnect")
        a.close()
        until(lambda: not agents().get("connected"), 10)

        a = connect(folder, home)
        opened, err = a.tool("open_tab", url=f"{BASE}/files")
        page = opened.get("page", "")
        state = agents()
        t.ok("allowed with the folder picked", not err and os.path.realpath(state.get("folder", "-")) == str(folder), state)
        read = handles(a, page)
        a.tool("click", element=node(read, "link", "Invoice")["element"])
        saved = folder / "invoice.pdf"
        t.ok("a click's download is saved in the folder", until(lambda: saved.exists() and saved.stat().st_size == len(PDF), 10),
             sorted(p.name for p in folder.iterdir()))
        marks = subprocess.run(["xattr", str(saved)], capture_output=True, text=True).stdout
        t.ok("marked as downloaded from the web", "com.apple.quarantine" in marks, marks)
        read = handles(a, page)
        a.tool("click", element=node(read, "link", "Invoice")["element"])
        t.ok("again: a name of its own, nothing replaced", until(lambda: (folder / "invoice 2.pdf").exists(), 10),
             sorted(p.name for p in folder.iterdir()))
        read = handles(a, page)
        a.tool("click", element=node(read, "button", "Export")["element"])
        clicked, _ = a.tool("evaluate", page=page, js="document.querySelectorAll('a[download]').length")
        t.ok("a blob download too", until(lambda: (folder / "export.csv").exists(), 10)
             and (folder / "export.csv").read_text() == "made here", (sorted(p.name for p in folder.iterdir()), clicked))
        files = agents().get("files", [])
        t.ok("the card's list: names and sizes", [f["name"] for f in files] == ["invoice.pdf", "invoice 2.pdf", "export.csv"]
             and files[0]["done"] and files[0]["bytes"] == len(PDF), files)
        listed, err = a.tool("list_files")
        names = [f["name"] for f in listed.get("files", [])] if not err else []
        t.ok("list_files names what is there", not err and set(names) == {"logo.png", "invoice.pdf", "invoice 2.pdf", "export.csv"}
             and len(listed.get("saved", [])) == 3, listed)

        # ---- attach
        read = handles(a, page)
        field = next((n for n in read["nodes"] if "Attachments" in n.get("name", "")), None)
        attached, err = a.tool("attach_file", element=(field or {}).get("element", ""), files=["logo.png", "invoice.pdf"])
        t.ok("attach_file: both files to a multiple field", not err and attached.get("attached") == ["logo.png", "invoice.pdf"]
             and got(a, page) == f"logo.png:104,invoice.pdf:{len(PDF)}", (field, attached, got(a, page)))
        read = handles(a, page)
        label = node(read, "button", "Upload logo") or next((n for n in read["nodes"] if n.get("name") == "Upload logo"), None)
        attached, err = a.tool("attach_file", element=(label or {}).get("element", ""), files=["logo.png", "invoice.pdf"])
        t.ok("through the label of a hidden field: one, as it takes one", not err and attached.get("attached") == ["logo.png"]
             and got(a, page) == "logo.png:104", (label, attached, got(a, page)))
        read = handles(a, page)
        field = next((n for n in read["nodes"] if "Attachments" in n.get("name", "")), None)
        for bad in (["../outside.txt"], [str(home / "outside.txt")], [".hidden"], ["nothing.png"]):
            out, err = a.tool("attach_file", element=(field or {}).get("element", ""), files=bad)
            t.ok(f"never a file outside the folder: {bad[0]}", err and code(out) in ("not_in_folder",), out)
        read = handles(a, page)
        out, err = a.tool("attach_file", element=node(read, "button", "Nothing")["element"], files=["logo.png"])
        t.ok("a click that opens no chooser says so", err and code(out) == "no_chooser", out)
        # A chooser the page opens by itself afterwards gets nothing.
        a.tool("evaluate", page=page, js="document.getElementById('got').textContent = ''; document.getElementById('up').click(); 1")
        time.sleep(1)
        t.ok("a chooser the page opens itself gets nothing", got(a, page) == "", got(a, page))

        # ---- a live tab, signed in as you are
        live, err = a.tool("open_tab", url=f"{BASE}/files", live=True)
        lp = live.get("page", "")
        read = handles(a, lp)
        a.tool("click", element=node(read, "link", "Invoice")["element"])
        t.ok("a live tab of its own saves there too", until(lambda: (folder / "invoice 3.pdf").exists(), 10),
             sorted(p.name for p in folder.iterdir()))

        # ---- Stop while a download is coming
        read = handles(a, page)
        a.tool("click", element=node(read, "link", "Slow")["element"])
        until(lambda: (folder / "slow.bin").exists(), 10)
        agents("stop")
        time.sleep(1.5)
        slow_go.set()
        t.ok("Stop ends a download still coming and removes it", not (folder / "slow.bin").exists(),
             sorted(p.name for p in folder.iterdir()))
        t.ok("what finished stays", (folder / "invoice.pdf").exists())
        t.ok("nothing outside the folder", sorted(p.name for p in home.iterdir()) == ["Agent", "outside.txt"],
             sorted(p.name for p in home.iterdir()))
    finally:
        if a:
            a.close()
        sv.finish()
        shutil.rmtree(home, ignore_errors=True)
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
