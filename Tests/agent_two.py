#!/usr/bin/env python3
"""Two agents of one name at work at once, in a hidden probe: which page is
whose, one waiting on a take-over while the other works on, and a step held
in a dev tab both use answered for the one that asked.

Build first (`./build.sh`), then

    /usr/bin/python3 Tests/agent_two.py [PICTURES] [--film]

A world of its own with coding agents on; two clients speak MCP to the
app's own helper (`lun mcp`), as Claude Code does. Nothing they send goes
near your Lun, and no window is shown. With PICTURES, the window is drawn
there in light and dark; with --film, the hand-off as numbered frames too.

A build from before the numbers can be pictured with it as well: what it
lacks is a FAIL, and the run goes on.
"""

import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402
import agent_control as ac  # noqa: E402  (its Client and helpers; its world name is put back below)

sv.use("agent-two")
ac.AGENT_SOCK = f"{sv.SUPPORT}/Agent/agent.sock"
from agent_control import agents, code, node, until  # noqa: E402

t = sv.T()
ARGS = [a for a in sys.argv[1:] if not a.startswith("--")]
PICTURES = Path(ARGS[0]).resolve() if ARGS else None
FILM = PICTURES and "--film" in sys.argv

STYLE = """<meta name=viewport content="width=device-width"><style>
*{box-sizing:border-box}body{margin:0;font:16px/1.5 -apple-system,sans-serif;color:#1d2a33;background:#f3f6f4}
header{display:flex;gap:28px;align-items:center;padding:18px 40px;background:#12463b;color:#fff}
header b{font-size:19px;margin-right:auto}header span{opacity:.75}main{padding:36px 40px;max-width:1180px}
h1{font-size:32px;margin:0 0 6px}p{margin:0 0 22px;color:#53646c}
table{width:100%;border-collapse:collapse;background:#fff;border-radius:12px;overflow:hidden}
td,th{text-align:left;padding:14px 20px;border-bottom:1px solid #e6ece8}th{color:#6b7b82;font-weight:500}
form{background:#fff;border-radius:14px;padding:32px;width:420px;margin:60px auto;box-shadow:0 1px 3px #0002}
label{display:block;margin-bottom:16px;color:#53646c}input{display:block;width:100%;font:inherit;padding:10px 12px;
margin-top:6px;border:1px solid #cbd6d0;border-radius:8px}
button{font:600 16px -apple-system;padding:11px 20px;border:0;border-radius:8px;background:#12463b;color:#fff}
</style>"""
HEAD = "<header><b>Fjordline Books</b><span>Orders</span><span>Stock</span><span>Readers</span></header>"
ROWS = "".join(f"<tr><td>{n}</td><td>{who}</td><td>{what}</td><td>{state}</td></tr>" for n, who, what, state in [
    ("4821", "Ingrid Solheim", "The Ice Harbour", "Packed"), ("4820", "Jonas Lie", "Notes on Rain", "Sent"),
    ("4819", "Amara Osei", "Salt and Timber", "Packed"), ("4818", "Mei Tanaka", "The Long Light", "Waiting"),
    ("4817", "Tomas Berg", "A Field of Owls", "Sent"), ("4816", "Lea Moreau", "Nine Small Boats", "Sent")])
PAGES = {
    "/orders": f"<title>Orders – Fjordline Books</title>{STYLE}{HEAD}<main><h1>Orders</h1><p>Six new since yesterday</p>"
               f"<table><tr><th>No.</th><th>Reader</th><th>Book</th><th>State</th></tr>{ROWS}</table></main>",
    "/sign-in": f"<title>Orders – Fjordline Books</title>{STYLE}{HEAD}<form onsubmit='event.preventDefault();"
                "document.title=\"Orders – Fjordline Books\";this.outerHTML=\"<main><h1>Welcome back, Ingrid</h1>"
                "<p id=in>Signed in</p></main>\"'><h1>Sign in</h1><p>With your shop account</p>"
                "<label>Email<input id=email value='ingrid@fjordline.example'></label>"
                "<label>Password<input type=password value='not-a-real-one'></label><button id=go>Sign in</button></form>"
                # Where its button is, said as the page is given another size.
                "<script>const go=document.getElementById('go');new ResizeObserver(()=>{if(!go.isConnected)return;"
                "const r=go.getBoundingClientRect();fetch('/at?'+[r.x,r.y,innerWidth])}).observe(document.documentElement)</script>",
    "/spring": f"<title>Spring catalogue – Fjordline Books</title>{STYLE}{HEAD}<main><h1>Spring catalogue</h1></main>",
    "/shop": f"<title>New reader – Fjordline Books</title>{STYLE}{HEAD}<form onsubmit='event.preventDefault();"
             "document.getElementById(\"sent\").textContent=Number(document.getElementById(\"sent\").textContent)+1'>"
             "<h1>New reader</h1><p>Sent <span id=sent>0</span></p><label>Name<input id=name></label>"
             "<button id=add>Add reader</button></form>",
}


# Where the sign-in page's button has been: x, y and the page's width.
at = []


class Page(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path.startswith("/at?"):
            at.append([float(n) for n in self.path[4:].split(",")])
        body = ("<!doctype html><html lang=en>" + PAGES.get(self.path.split("?")[0], "<title>Fjordline Books</title>")).encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a):
        pass


srv = ThreadingHTTPServer(("127.0.0.1", 0), Page)
threading.Thread(target=srv.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{srv.server_port}"


def shoot(path):
    sv.cmd({"do": "pages", "on": True})
    try:
        time.sleep(0.25)
        sv.cmd({"do": "picture", "page": False, "path": str(path)})
    finally:
        sv.cmd({"do": "pages", "on": False})


def picture(name):
    if PICTURES is None:
        return
    PICTURES.mkdir(parents=True, exist_ok=True)
    for look in ("light", "dark"):
        sv.cmd({"do": "ui", "look": look})
        time.sleep(0.8)
        shoot(PICTURES / f"{name}-{look}.png")
    sv.cmd({"do": "ui", "look": "light"})
    time.sleep(0.5)


shots = 0


def film(what, count=1):
    """`count` frames of the window as it is now, for the hand-off's film."""
    global shots
    if not FILM:
        return
    folder = PICTURES / "film"
    folder.mkdir(parents=True, exist_ok=True)
    for _ in range(count):
        shoot(folder / f"{shots:03d}-{what}.png")
        shots += 1


def arrive(url, **allow):
    """A client that calls itself claude-code, let in, with a page open."""
    c = ac.Client("claude-code")
    n = c.send("tools/call", {"name": "open_tab", "arguments": {"url": url, "new": True}})
    until(lambda: agents().get("state") == "asking" or agents().get("waiting", 0) > 0)
    time.sleep(0.7)
    agents("allow", **allow)
    out, err = ac.said("open_tab", {}, c.answer(n))
    assert not err, out
    return c, out["page"]


def names():
    return [e.get("name", e["client"]) for e in agents().get("each", [])]


def watching():
    return agents().get("watch", {})


def look(page, who):
    try:
        agents("look", page=page, client=who)
    except RuntimeError as e:
        print("  look:", e)


def main():
    clients = []
    try:
        sv.setup(agents=True, sidebar=True)
        sv.launch()
        sv.cmd({"do": "ui", "look": "light"})
        sv.sp("open", url=f"{BASE}/spring")
        dev = sv.sp("open", url=f"{BASE}/shop")["resultID"]
        until(lambda: any(x["title"].startswith("New reader") for x in sv.cmd({"do": "tabs"})["tabs"]))

        # ---- which page is whose
        a, pa = arrive(f"{BASE}/sign-in", dev=True)
        clients.append(a)
        film("one", 2)
        b, pb = arrive(f"{BASE}/orders", dev=True)
        clients.append(b)
        t.ok("two of one name: the second has a number", names() == ["Claude Code", "Claude Code 2"], names())
        titles = [c.tool("read_page", page=p)[0].get("title") for c, p in ((a, pa), (b, pb))]
        t.ok("their pages have the same title", titles[0] and titles[0] == titles[1], titles)
        picture("two-agents")
        film("two", 3)

        # ---- one waits for you, the other works on
        waited = {}

        def ask():
            waited["said"] = a.tool("show_tab", page=pa, ask="Sign in to the shop for me, then hand it back",
                                    take_over=True, wait=90)

        waiting = threading.Thread(target=ask, daemon=True)
        waiting.start()
        t.ok("the first asks you to take over", until(lambda: watching().get("offered") is True), watching())
        need = agents()["needs"]["open"]
        t.ok("said as the first's alone", [n["client"] for n in need] == ["Claude Code"], need)
        film("asks", 3)
        began = time.time()
        read, err = b.tool("read_page", page=pb)
        more, err2 = b.tool("open_tab", url=f"{BASE}/orders?state=waiting", new=True)
        took = time.time() - began
        t.ok("the second reads and opens a page meanwhile", not err and not err2 and "Ingrid Solheim" in str(read), (read, more))
        t.ok("without waiting for it", took < 15 and waiting.is_alive(), round(took, 1))
        print(f"  the second's two calls took {took:.1f} s while the first waited")
        picture("one-waits")

        look(pa, "Claude Code")
        until(lambda: agents()["stage"]["open"] is True, 5)
        film("watched", 4)
        agents("watch", do2="take")
        t.ok("taken over by you", until(lambda: watching().get("held") is True, 5), watching())
        film("taken", 4)
        read, err = b.tool("read_page", page=pb)
        t.ok("the second still reads its own page while you hold the first's", not err, read)

        # The second asks too, while you hold the first's page.
        asked, err = b.tool("show_tab", page=pb, ask="Is order 4818 the one you meant?")
        t.ok("the second may ask as well", not err and len(agents()["needs"]["open"]) == 2, asked)
        before = agents()["stage"]["watching"]
        look(pb, "Claude Code 2")
        t.ok("picked, its page comes up though you hold the other", agents()["stage"]["watching"] != before
             and watching().get("held") is False, (before, agents()["stage"], watching()))
        t.ok("named as the second's in its bar", watching().get("bar") == "Claude Code 2", watching())
        t.ok("the first still waits on you", waiting.is_alive() and "said" not in waited, waited)
        picture("second-asks")
        film("second", 4)
        look(pa, "Claude Code")
        t.ok("back to the one you hold, still yours", watching().get("held") is True, watching())
        film("held", 2)
        # The page you hold has the window's room, so its button has moved.
        t.ok("the page you hold has another size than the agent's", until(lambda: at and at[-1][2] != 1280, 5), at)
        agents("watch", do2="click", x=at[-1][0] + 20, y=at[-1][1] + 15)
        time.sleep(0.6)
        film("signed-in", 3)
        agents("watch", do2="back")
        waiting.join(15)
        said = waited.get("said", ({}, True))
        t.ok("handed back: the first is answered", not said[1] and said[0].get("handedBack") is True, said)
        after, err = a.tool("read_page", page=pa)
        t.ok("and sees what you did", not err and "Signed in" in str(after), after)
        film("back", 4)
        agents("leave")
        b.tool("hide_tab", page=pb)
        t.ok("nothing waits on you", agents()["needs"]["open"] == [], agents()["needs"])

        # ---- a dev tab of yours both work in, asked about before it submits
        agents("asksite", site="127.0.0.1", patience=3)

        def shop(c):
            tabs = c.tool("list_tabs")[0].get("tabs", [])
            return next(x["page"] for x in tabs if x["url"].endswith("/shop"))

        def press(c):
            page = shop(c)
            button = node(c.tool("read_page", page=page)[0], "button", "Add reader")
            return c.tool("click", element=button["element"])

        def sent():
            return sv.ev(dev, "document.getElementById('sent').textContent")

        held, err = press(a)
        t.ok("the first's step is held", code(held) == "waiting_for_person", held)
        agents("lineask", id=dev, allow=True)  # yes, kept for its next try
        other, err = press(b)
        t.ok("your yes to the first is not the second's", code(other) == "waiting_for_person" and sent() == "0", (other, sent()))
        who = [q.get("client") for q in agents()["ask"]["questions"]]
        t.ok("the second is asked about by its own name", who == ["Claude Code 2"], who)
        picture("shared-dev-tab")
        agents("lineask", id=dev, allow=False)
        mine, err = press(a)
        t.ok("the first's goes through on its own yes", not err and until(lambda: sent() == "1", 5), (mine, sent()))
        agents("asksite", site="127.0.0.1", on=False)

        # ---- one gone, the other keeps its name
        a.tool("disconnect")
        t.ok("the first gone, the second keeps its number", until(lambda: names() == ["Claude Code 2"], 5), names())
        t.ok("and its own pages", b.tool("read_page", page=pb)[1] is False)
        agents("stop", client=names()[0])
        t.ok("Stop by that name stops it", until(lambda: agents().get("connected") is False, 5), agents())
    finally:
        for c in clients:
            c.close()
        sv.finish()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
