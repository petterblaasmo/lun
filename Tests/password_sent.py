#!/usr/bin/env python3
"""A sign-in the page's own script sends is offered to be saved, once, in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/password_sent.py`. Local
sign-ins on 127.0.0.1:8858 that a page's script sends with form.submit(),
which fires no submit event: as it is; emptied right after; and put out of
sight first ("Please wait"), by a link or by a button. Each is offered once,
under the name typed. Not offered: the same emptied before it is sent, or
with something else put in its place; a password the page put there itself;
a sign-in refused; and one in a frame of another origin's (localhost).

Made-up names and passwords only. Saved logins would go into this world's
own keychain items and are forgotten at the end. No window is made or shown.
"""
import sys
import threading
import time
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("pw-sent")

PORT = 8858
FORM = ('<form id="f" action="{to}" method="post"><label for="u">Email</label><input id="u" name="email" type="email">'
        '<label for="p">Password</label><input id="p" name="password" type="password"></form>'
        '<{tag} id="go" onclick="{go}">Sign in</{tag}>')
F, P = "document.getElementById('f')", "document.getElementById('p')"
SEND, EMPTY, HIDE = f"{F}.submit();", f"{P}.value = '';", f"{F}.style.display = 'none';"


def form(go=SEND, to="/in", tag="div"):
    return FORM.format(go=go, to=to, tag=tag)


# As a person types: the value, then the input event a keystroke fires.
TYPE = ("[['u', '{user}'], ['p', '{word}']].forEach(function (x) {{ if (!x[1]) return; var b = document.getElementById(x[0]); b.focus();"
        "Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(b, x[1]);"
        "b.dispatchEvent(new Event('input', {{bubbles: true}})); }}); true")

SHAPES = {
    "/plain": form(),
    "/emptied-after": form(SEND + EMPTY),
    "/out-of-sight": form(HIDE + SEND),
    "/out-of-sight-button": form(HIDE + SEND, tag="button"),
    "/emptied-before": form(EMPTY + SEND),
    "/swapped": form(f"{P}.value = '0'.repeat(40);" + SEND + EMPTY),
    "/its-own": form(f"{P}.value = 'made-by-the-page';" + SEND),
    "/refused": form(SEND + EMPTY, to="/refused"),
    # Another origin's frame can't be typed in from here: it types and sends
    # for itself.
    "/other": form(SEND + EMPTY) + "<script>addEventListener('load', function () { "
              + TYPE.format(user="other@example.test", word="made-up-2")
              + "; setTimeout(function () { document.getElementById('go').click(); }, 500); })</script>",
}
SENT = []


class H(BaseHTTPRequestHandler):
    def page(self):
        path, _, query = self.path.partition("?")
        body = SHAPES.get(path, "<h1>Your account</h1>")
        if path == "/frame":
            body = f'<h1>Portal</h1><iframe src="{query}" style="width:420px;height:220px"></iframe>'
        body = f"<!doctype html><title>{path.strip('/')}</title>{body}".encode()
        self.send_response(200); self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)

    def do_GET(self): self.page()

    def do_POST(self):
        self.rfile.read(int(self.headers.get("Content-Length") or 0)); SENT.append(self.path); self.page()

    def log_message(self, *a): pass


def acc(**f): return sv.cmd({"do": "accounts", **f})


def main():
    t = sv.T()
    srv = ThreadingHTTPServer(("127.0.0.1", PORT), H)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    base = f"http://127.0.0.1:{PORT}"

    def opened(path, wait):
        acc(forget=True); SENT.clear()
        tab = sv.sp("open", url=base + path)["resultID"]
        sv.sp("select", id=tab); time.sleep(wait)
        return tab

    def offer(name, word="made-up-1"):
        """Types into the page's form, sends it, and says what is offered."""
        tab = opened(f"/{name}", 1.4)
        sv.ev(tab, TYPE.format(user=f"{name}@example.test", word=word)); time.sleep(0.2)
        sv.ev(tab, "document.getElementById('go').click(); true"); time.sleep(2.2)
        return acc().get("offer") or {}

    try:
        sv.setup(); sv.launch()
        for name, what in (("plain", "sent by a script"), ("emptied-after", "its box emptied right after it is sent"),
                           ("out-of-sight", "its form put out of sight before it is sent"),
                           ("out-of-sight-button", "the same from a button")):
            r = offer(name)
            t.ok(f"{what}: offered", r.get("user") == f"{name}@example.test" and r.get("host") == "127.0.0.1", r)
            # Put away: the same sign-in isn't asked about again.
            acc(forget=True); time.sleep(2.2)
            t.ok("  and once", not acc().get("offer"), acc())
        for name, what in (("emptied-before", "emptied before it is sent"), ("swapped", "something else put in its place first"),
                           ("its-own", "a password the page put there, none typed"),
                           ("refused", "a sign-in that comes back with its box")):
            r = offer(name, word="" if name == "its-own" else "made-up-1")
            t.ok(f"{what}: not offered", len(SENT) == 1 and not r, (SENT, r))
        tab = opened(f"/frame?http://localhost:{PORT}/other", 2.5)
        t.ok("a frame of another origin sent its form", SENT == ["/in"], SENT)
        sv.ev(tab, "location.href = '/in'; true"); time.sleep(2)
        t.ok("  and it is not offered", not acc().get("offer"), acc())
    finally:
        try:
            t.ok("this world's logins forgotten", acc(forget=True).get("kept") == 0)
        except Exception as e:
            t.ok("this world's logins forgotten", False, e)
        srv.shutdown(); srv.server_close()
        t.done(); sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
