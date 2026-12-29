#!/usr/bin/env python3
"""A PDF open in a tab is given whole, in a hidden probe (#1414).

The agents' pdf tool drew the tab again and gave one page of a PDF of
twelve: the part of WebKit's viewer on screen. Checked here, with an agent
allowed through the bench: the PDF itself, byte for byte and asked of the
site once; a long one, past what the helper is sent at a time; a web page
still drawn by WebKit; and one still on its way, broken off or too big to
hand over, refused in words, with no file. Export as PDF… beside it, as
File makes it, and what Capture's whole page gives of a PDF, which is a
picture of the part on screen.

Save Page As… asks in a panel, so it is checked in the unit tests
(PDFExportTests.swift).

Build first (`./build.sh`), then `/usr/bin/python3 Tests/pdf_saved_whole.py`.
"""
import os
import shutil
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402
import agent_control as ac  # noqa: E402  (its Client and helpers; its world name is put back below)

sv.use("pdf-saved-whole")
ac.AGENT_SOCK = f"{sv.SUPPORT}/Agent/agent.sock"
from agent_control import Client, agents, code, until  # noqa: E402

t = sv.T()


def paper(pages=12, weight=0):
    """A PDF of so many A4 pages, with `weight` bytes nothing draws in it."""
    content = b"0 0 1 rg 282.5 0 30 842 re f"
    objs = [b"<< /Type /Catalog /Pages 2 0 R >>",
            b"<< /Type /Pages /Kids [%s] /Count %d >>" % (b" ".join(b"%d 0 R" % (4 + n) for n in range(pages)), pages),
            b"<< /Length %d >>\nstream\n" % len(content) + content + b"\nendstream"]
    objs += [b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Contents 3 0 R >>"] * pages
    objs.append(b"<< /Length %d >>\nstream\n" % weight + b"x" * weight + b"\nendstream")
    out, offsets = bytearray(b"%PDF-1.4\n"), []
    for n, body in enumerate(objs, 1):
        offsets.append(len(out))
        out += b"%d 0 obj\n" % n + body + b"\nendobj\n"
    xref = len(out)
    out += b"xref\n0 %d\n0000000000 65535 f \n" % (len(objs) + 1)
    out += b"".join(b"%010d 00000 n \n" % o for o in offsets)
    out += b"trailer\n<< /Size %d /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF\n" % (len(objs) + 1, xref)
    return bytes(out)


BILL = paper()
LONG = paper(weight=20 << 20)
HUGE = paper(weight=60 << 20)
PDFS = {"/bill.pdf": BILL, "/long.pdf": LONG, "/huge.pdf": HUGE, "/slow.pdf": LONG, "/broken.pdf": LONG}
asked = []
gone = threading.Event()


class Serve(BaseHTTPRequestHandler):
    def do_GET(self):
        asked.append(self.path)
        body = PDFS.get(self.path, b"<!doctype html><title>page</title><body style='margin:0'><div style='height:3000px'>a page")
        self.send_response(200)
        self.send_header("Content-Type", "application/pdf" if self.path in PDFS else "text/html")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        try:
            if self.path in ("/slow.pdf", "/broken.pdf"):
                self.wfile.write(body[:400_000])
                self.wfile.flush()
                gone.wait(60 if self.path == "/slow.pdf" else 1)
                self.close_connection = True
                return
            self.wfile.write(body)
        except OSError:
            pass

    def log_message(self, *a):
        pass


srv = ThreadingHTTPServer(("127.0.0.1", 0), Serve)
srv.daemon_threads = True
threading.Thread(target=srv.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{srv.server_port}"


def pages(data):
    return data.count(b"/Type /Page ") + data.count(b"/Type /Page\n") + data.count(b"/Type/Page/")


def size(png):
    data = open(png, "rb").read(24)
    return int.from_bytes(data[16:20], "big"), int.from_bytes(data[20:24], "big")


def main():
    folder = tempfile.mkdtemp(prefix="lun-pdf-whole-")
    a = None
    try:
        sv.setup(agents=True)
        sv.launch()

        # ---- File › Export as PDF…, and Capture's whole page
        doc = sv.sp("open", url=f"{BASE}/bill.pdf")["resultID"]
        sv.sp("select", id=doc)
        time.sleep(2)
        file = os.path.join(folder, "exported.pdf")
        sv.cmd({"do": "pdf", "path": file})
        t.ok("Export as PDF: the PDF itself", open(file, "rb").read() == BILL, os.path.getsize(file))
        sv.cmd({"do": "ui", "captures": True})
        try:
            print("       Capture's whole page:", sv.cmd({"do": "snap", "id": doc, "mode": "page", "path": os.path.join(folder, "page.png")}),
                  size(os.path.join(folder, "page.png")))
        except Exception as error:
            print("       Capture's whole page:", error)

        # ---- the agents' pdf tool
        a = Client("claude-code")
        box = {}
        first = threading.Thread(target=lambda: box.update(said=a.tool("open_tab", url=f"{BASE}/bill.pdf")), daemon=True)
        first.start()
        until(lambda: agents().get("state") == "asking")
        agents("allow")
        first.join(30)
        opened, err = box["said"]
        before = asked.count("/bill.pdf")
        file = os.path.join(folder, "bill.pdf")
        made, err = a.tool("pdf", page=opened.get("page", ""), file=file)
        got = open(file, "rb").read() if os.path.exists(file) else b""
        t.ok("pdf of a PDF of 12 pages: all of them, byte for byte", not err and got == BILL,
             (made, f"{pages(got)} page(s), {len(got)} bytes, not {len(BILL)}"))
        t.ok("and it isn't asked of the site again", asked.count("/bill.pdf") == before, asked)

        page, err = a.tool("open_tab", url=f"{BASE}/page")
        file = os.path.join(folder, "page.pdf")
        made, err = a.tool("pdf", page=page.get("page", ""), file=file)
        got = open(file, "rb").read() if os.path.exists(file) else b""
        t.ok("a web page is still one long page as WebKit draws it", not err and got[:5] == b"%PDF-" and b"Quartz PDFContext" in got
             and b" 1280 3000]" in got, (made, got[:20], [line for line in got.split(b"\n") if b"MediaBox" in line][:2]))

        long, err = a.tool("open_tab", url=f"{BASE}/long.pdf")
        file = os.path.join(folder, "long.pdf")
        started = time.time()
        made, err = a.tool("pdf", page=long.get("page", ""), file=file)
        took = time.time() - started
        got = open(file, "rb").read() if os.path.exists(file) else b""
        t.ok(f"one of {len(LONG) >> 20} MB too, in {took:.1f} s", not err and got == LONG and took < 10, (made, len(got)))

        for name, why in (("slow", "still loading"), ("broken", "didn't all arrive"), ("huge", "MB")):
            opened, err = a.tool("open_tab", url=f"{BASE}/{name}.pdf", timeout=5)
            file = os.path.join(folder, f"{name}.pdf")
            made, err = a.tool("pdf", page=opened.get("page", ""), file=file)
            message = made.get("error", {}).get("message", "")
            t.ok(f"{name}.pdf: refused in words, no file", err and code(made) == "no_pdf" and why in message
                 and not os.path.exists(file), (opened, made))
        alive, err = a.tool("list_tabs")
        t.ok("and the agent is still connected", not err, alive)
    finally:
        gone.set()
        if a:
            a.close()
        sv.finish()
        srv.shutdown()
        shutil.rmtree(folder, ignore_errors=True)
    t.done()


if __name__ == "__main__":
    main()
    sys.exit(1 if t.failed else 0)
