#!/usr/bin/env python3
"""Coding agents in the Search you have open (AgentControl), in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/agent_control.py`. The split
suite's harness starts the build hidden in a world of its own with
"Let coding agents use Search" on, and removes everything afterwards. The
agent's side is the app's own helper (Contents/Helpers/lun mcp), spoken to
over stdio as Claude Code would.
The window's question is answered through the bench's `agents` verb, which
only a test run has.

Checked: nothing happens until the question is answered, and only one agent
at a time; the agent's own tab on a page served from 127.0.0.1, read with a
password's value kept in the page; typing checked; a real click and the page
it leads to; addresses Search won't go to and keys it won't press; a
picture with the password blacked out; your tabs unseen unless allowed,
read-only when allowed, a private one never; Stop dropping the connection;
Don't Allow for that one alone; Don't Allow All for every one waiting too,
and no question again straight after. The pill gone as soon as the agent
disconnects, and shown idle, then let go, when it stops asking. Several at
once: each with its own Stop, never seeing the other's tabs, Stop on one
leaving the other working.

Allow, remembered: not for a client the harness's Python started, nor for
one an ad-hoc signed launcher started, and the question says it will ask
again; a launcher's own requirement remembered through the bench (`agents
trust`, a probe world's only) lets it in without asking, with the pill and
Stop; Stop only disconnects it, and it is let in again; another name,
Python, or a launcher forgotten is asked again; the setting turned off
forgets everyone. Don't Allow: asked again next time, with Turn Off Coding
Agents…, which opens Settings at the switch. The world's own keychain item
is all that is touched, and is emptied.
"""

import base64
import json
import os
import re
import socket
import stat
import subprocess
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlparse

sys.path.insert(0, str(Path(__file__).resolve().parent))
# A development build has nowhere safe to keep an agent: kept in memory.
os.environ["SEARCH_TRUST_IN_MEMORY"] = "1"
import split_view as sv  # noqa: E402

sv.use("agent-control")
VERBOSE = "-v" in sys.argv
AGENT_SOCK = f"{sv.SUPPORT}/Agent/agent.sock"
# What an agent runs: the helper inside the build (build.sh).
HELPER = str(Path(sv.APP) / "Contents" / "Helpers" / "lun")

FORM = """<!doctype html><title>form</title>
<h1>Sign in</h1>
<form action="/done" method="get">
  <label>Name <input name="name" id="name"></label>
  <label>Password <input type="password" name="pw" value="hunter2-secret"></label>
  <button id="go">Send</button>
</form>
<p><a href="file:///etc/hosts" id="file">A file</a></p>
"""


class Page(BaseHTTPRequestHandler):
    def do_GET(self):
        url = urlparse(self.path)
        extra = []
        if url.path == "/done":
            name = parse_qs(url.query).get("name", [""])[0]
            body = f"<!doctype html><title>done</title><p>Hello {name}</p>"
        elif url.path == "/perm":
            # What a page in an agent's tab is answered when it asks to see,
            # hear, locate or notify: each answer written into the page.
            body = """<!doctype html><title>perm</title><p id=out></p><script>
              var out = document.getElementById('out');
              function say(k, v) { out.textContent += k + '=' + v + ' '; }
              Notification.requestPermission().then(function (p) { say('notify', p); });
              navigator.mediaDevices.getUserMedia({ video: true, audio: true })
                .then(function () { say('camera', 'granted'); }, function (e) { say('camera', e.name); });
              navigator.geolocation.getCurrentPosition(function () { say('where', 'granted'); },
                function (e) { say('where', 'denied' + e.code); });
            </script>"""
        elif url.path == "/cookie":
            # The cookies the request came with, written into the page.
            body = f"<!doctype html><title>cookie</title><p>cookie=[{self.headers.get('Cookie', '')}]</p>"
        elif url.path == "/setcookie":
            body = "<!doctype html><title>set</title><p>set</p>"
            extra.append(("Set-Cookie", "agent=1; Path=/"))
        elif url.path == "/size":
            body = """<!doctype html><title>size</title><p id=out></p><script>
              document.getElementById('out').textContent = 'size=' + innerWidth + 'x' + innerHeight;</script>"""
        elif url.path == "/tick":
            # Animation frames and timers in one second: none of either, or
            # one a second, is a page slowed for being out of sight.
            body = """<!doctype html><title>tick</title><p id=out>counting</p><script>
              var frames = 0, timers = 0;
              (function f() { frames++; requestAnimationFrame(f); })();
              var each = setInterval(function () { timers++; }, 10);
              setTimeout(function () { clearInterval(each);
                document.getElementById('out').textContent = 'frames=' + frames + ' timers=' + timers + ' done'; }, 1000);
            </script>"""
        elif url.path == "/hover":
            body = """<!doctype html><title>hover</title><button id=b>Menu</button><p id=out>none</p><script>
              document.getElementById('b').addEventListener('mouseover', function () {
                document.getElementById('out').textContent = 'hovered'; });</script>"""
        elif url.path == "/select":
            body = """<!doctype html><title>select</title><label>Size <select id=s><option value=s>Small</option>
              <option value=m>Medium</option><option value=l>Large</option></select></label><p id=out>none</p><script>
              var s = document.getElementById('s');
              s.addEventListener('change', function () { document.getElementById('out').textContent = 'chose ' + s.value; });
            </script>"""
        elif url.path == "/ask":
            body = """<!doctype html><title>ask</title><button id=b>Ask</button><p id=out>none</p><script>
              document.getElementById('b').addEventListener('click', function () {
                var sure = confirm('Delete it?'), name = prompt('Name?', 'x');
                document.getElementById('out').textContent = 'confirmed ' + sure + ' ' + name; });</script>"""
        elif url.path == "/tall":
            body = """<!doctype html><title>tall</title><body style="margin:0">
              <div style="height:3000px;background:linear-gradient(#c00,#00c)">tall</div></body>"""
        elif url.path == "/opener":
            body = """<!doctype html><title>opener</title><a href="/form?popped=1" target="_blank">Pop</a>"""
        elif url.path == "/frames":
            body = """<!doctype html><title>frames</title>
              <label>Password <input type=password value="frame-secret"></label>
              <iframe srcdoc="<p>inside</p>" style="width:200px;height:80px"></iframe>
              <shut-thing style="display:block;width:100px;height:30px"></shut-thing>
              <script>customElements.define('shut-thing', class extends HTMLElement {
                constructor() { super(); this.attachShadow({ mode: 'closed' }).innerHTML = '<b>hidden</b>'; } });</script>"""
        else:
            body = FORM
        data = body.encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        for name, value in extra:
            self.send_header(name, value)
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *a):
        pass


srv = ThreadingHTTPServer(("127.0.0.1", 0), Page)
threading.Thread(target=srv.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{srv.server_port}"


class Unkept(Exception):
    """This build has nowhere safe to keep an agent (AgentTrust.usable)."""


class Client:
    """`lun mcp`, as an agent runs it."""

    def __init__(self, name="claude-code", via=None):
        # `via`: a program that starts the helper as its child, standing in
        # for claude as its parent.
        self.p = subprocess.Popen(
            ([via] if via else []) + [HELPER, "mcp", "--world", sv.W],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True,
            # A group of its own: closed, the launcher's child goes with it.
            start_new_session=True,
        )
        self.n = 0
        init = self.rpc("initialize", {"protocolVersion": "2025-06-18", "capabilities": {},
                                       "clientInfo": {"name": name}})
        assert init["serverInfo"]["name"] == "lun", init

    def send(self, method, params=None):
        self.n += 1
        self.p.stdin.write(json.dumps({"jsonrpc": "2.0", "id": self.n, "method": method, "params": params or {}}) + "\n")
        self.p.stdin.flush()
        return self.n

    def answer(self, n):
        out = json.loads(self.p.stdout.readline())
        assert out["id"] == n, out
        return out["result"]

    def rpc(self, method, params=None):
        return self.answer(self.send(method, params))

    def tool(self, which, /, **args):
        out = self.rpc("tools/call", {"name": which, "arguments": args})
        return said(which, args, out)

    def close(self):
        try:
            self.p.stdin.close()
            self.p.wait(5)
        except Exception:
            self.p.kill()
        try:
            os.killpg(self.p.pid, 9)
        except OSError:
            pass


def said(which, args, out):
    if VERBOSE:
        print(f"  {which} {json.dumps(args)[:100]} → {json.dumps(out)[:260]}")
    content = out["content"]
    if len(content) == 1 and content[0]["type"] == "text":
        return json.loads(content[0]["text"]), bool(out.get("isError"))
    return content, bool(out.get("isError"))


def code(x):
    return x.get("error", {}).get("code") if isinstance(x, dict) else None


def node(read, role, name):
    return next((n for n in read["nodes"] if n["role"] == role and n["name"] == name), None)


def agents(action="state", **f):
    return sv.cmd({"do": "agents", "action": action, **f})


def until(check, within=10):
    end = time.time() + within
    while time.time() < end:
        if check():
            return True
        time.sleep(0.1)
    return False


def raw_hold(client="other"):
    """A second program connecting while one is asking: held, not answered."""
    c = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    c.settimeout(5)
    c.connect(AGENT_SOCK)
    c.sendall(json.dumps({"do": "hello", "client": client}).encode() + b"\n")
    return c


def raw_connect():
    """A second program connecting while one is there: what it hears."""
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as c:
        c.settimeout(5)
        c.connect(AGENT_SOCK)
        c.sendall(b'{"do":"hello","client":"other"}\n')
        data = b""
        while b"\n" not in data:
            chunk = c.recv(4096)
            if not chunk:
                break
            data += chunk
    return json.loads(data.split(b"\n")[0] or b"{}")


LAUNCHER_C = r"""
#include <spawn.h>
#include <sys/wait.h>
extern char **environ;
int main(int argc, char **argv) {
    pid_t pid; int status = 1;
    if (argc < 2 || posix_spawn(&pid, argv[1], 0, 0, argv + 1, environ) != 0) return 127;
    waitpid(pid, &status, 0);
    return WEXITSTATUS(status);
}
"""


def make_launcher():
    """An ad-hoc signed program that starts the helper as its child: the
    parent a client is known by, as claude is Claude Code's. Its own
    requirement (a cdhash) is what `agents trust` is given."""
    folder = tempfile.mkdtemp(prefix="agent-launcher-")
    source, binary = f"{folder}/launcher.c", f"{folder}/launcher"
    with open(source, "w") as f:
        f.write(LAUNCHER_C)
    subprocess.run(["cc", "-O1", "-o", binary, source], check=True)
    said = subprocess.run(["codesign", "-d", "-r-", binary], capture_output=True, text=True)
    requirement = next(line.split("=> ", 1)[1] for line in (said.stdout + said.stderr).splitlines()
                       if line.lstrip("# ").startswith("designated => "))
    return folder, binary, requirement


t = sv.T()


def main():
    clients = []
    try:
        sv.setup(agents=True)
        # A notification grant you gave the test site before, which the
        # agent's tab never gets (M1).
        subprocess.run(["defaults", "write", sv.SUITE, f"capture.{BASE}|notifications", "-bool", "true"])
        sv.launch()
        t.ok("the socket is there with the setting on", until(lambda: os.path.exists(AGENT_SOCK)))
        mode = os.stat(AGENT_SOCK).st_mode
        t.ok("the socket is a socket, 0600", stat.S_ISSOCK(mode) and stat.S_IMODE(mode) == 0o600, oct(mode))
        room = os.lstat(os.path.dirname(AGENT_SOCK))
        t.ok("in a folder of its own, 0700", stat.S_ISDIR(room.st_mode) and stat.S_IMODE(room.st_mode) == 0o700, oct(room.st_mode))
        # A tab of yours, and a private one, before any agent.
        yours = sv.sp("open", url=f"{BASE}/yours")["resultID"]
        sv.cmd({"do": "open", "url": f"{BASE}/private-one", "private": True})
        time.sleep(1)

        # ---- the first agent: nothing until allowed
        a = Client("claude-code"); clients.append(a)
        n = a.send("tools/call", {"name": "open_tab", "arguments": {"url": f"{BASE}/form", "live": True}})
        t.ok("the question is up", until(lambda: agents().get("state") == "asking"), agents())
        st = agents()
        t.ok("it names the client", st.get("client") == "Claude Code", st)
        t.ok("and the program that asked", "python" in st.get("program", "").lower() or st.get("program"), st)
        time.sleep(1.5)
        t.ok("nothing opened while asking", st.get("own") == 0 and agents().get("own") == 0)
        tabs_before = {x["id"] for x in sv.cmd({"do": "tabs"})["tabs"]}
        t.ok("no agent tab yet", not any(x.get("bench") and x["id"] not in (yours,) for x in sv.cmd({"do": "tabs"})["tabs"]
                                        if x["url"].endswith("/form")), tabs_before)
        other = raw_hold()
        t.ok("a second agent waits its turn", until(lambda: agents().get("sessions") == 2, 3)
             and agents().get("asking") == "Claude Code", agents())
        other.close()
        t.ok("and goes when it hangs up", until(lambda: agents().get("sessions") == 1, 3), agents())
        agents("allow")
        opened, err = said("open_tab", {}, a.answer(n))
        t.ok("allowed: its tab opens", not err and opened.get("page") == "p1" and opened["url"].endswith("/form"), opened)
        t.ok("allowed, without your tabs", agents().get("state") == "allowed" and agents().get("seesTabs") is False)
        first_tab = agents().get("workingOn")
        t.ok("the dot is on the tab it works in, and only there", first_tab and agents().get("marked") == [first_tab], agents())
        st = agents("draw")
        t.ok("Stop is drawn in the chrome, never over the page", st.get("pillDrawn") is True and st.get("overPage") is False, st)

        # ---- reading, with the password kept in the page
        read, err = a.tool("read_page", page="p1")
        text = json.dumps(read)
        pw = node(read, "textbox", "Password") if not err else None
        t.ok("read_page gives controls with handles", not err and node(read, "textbox", "Name", ) and pw, read)
        t.ok("the password's value never leaves the page", "hunter2" not in text and pw and pw.get("redacted"), pw)
        name = node(read, "textbox", "Name")
        typed, err = a.tool("type", element=name["element"], text="Ada")
        t.ok("typing is checked", not err and typed.get("verified") is True, typed)
        typed, err = a.tool("type", element=pw["element"], text="new-secret-9", keys=True)
        t.ok("typing into the password, real keys, checked", not err and typed.get("verified") is True, typed)
        t.ok("and never says what it held", "holds" not in typed and "want" not in typed, typed)
        again, _ = a.tool("read_page", page="p1")
        t.ok("what was typed in the password stays in the page", "new-secret-9" not in json.dumps(again), again)

        # ---- a picture, blacked out where it must be
        shot, err = a.tool("screenshot", page="p1")
        image = next((c for c in shot if c["type"] == "image"), None) if not err else None
        about = json.loads(next((c["text"] for c in shot if c["type"] == "text"), "{}")) if not err else {}
        t.ok("a picture of its own tab", image and image["mimeType"] == "image/jpeg" and base64.b64decode(image["data"])[:3] == b"\xff\xd8\xff", shot if err else about)
        t.ok("with the password blacked out", about.get("blackedOut", 0) >= 1, about)

        # ---- refusals, decided in Search
        for bad in ("file:///etc/hosts", "search://settings", "search://passwords", "javascript:alert(1)"):
            x, err = a.tool("navigate", page="p1", url=bad)
            t.ok(f"won't go to {bad}", err and code(x) == "refused_address", x)
        x, err = a.tool("press", page="p1", key="cmd+a")
        t.ok("no ⌘ keys", err and code(x) == "bad_key", x)
        for keys in ("ctrl+k", "ctrl+y"):
            x, err = a.tool("press", page="p1", key=keys)
            t.ok(f"H2: no {keys}", err and code(x) == "bad_key", x)
        x, err = a.tool("press", page="p1", key="\u0019")
        t.ok("no control character pressed", err and code(x) == "bad_key", x)
        x, err = a.tool("type", element=node(again, "textbox", "Name")["element"], text="a\u000bb")
        t.ok("no control character typed", err and code(x) == "bad_text", x)
        x, err = a.tool("press", page="p1", key="Tab")
        t.ok("a named key is pressed", not err, x)
        for sel in ("input[value='hunter2-secret']", '[va\\lue^="h"]', '[v\\61lue^="h"]', "input:placeholder-shown"):
            x, err = a.tool("wait_for", page="p1", selector=sel, timeout=1)
            t.ok(f"H1: no selector {sel}", err and code(x) == "bad_condition", x)
        link = node(again, "link", "A file")
        x, err = a.tool("click", element=link["element"]) if link else ({}, True)
        t.ok("a link to a file goes nowhere", not err and not x.get("navigated") and x["url"].endswith("/form"), x)
        x, err = a.tool("wait_for", page="p9")
        t.ok("a page it doesn't have", err and code(x) == "stale_page", x)

        # ---- a real click and where it leads
        again, _ = a.tool("read_page", page="p1")
        x, err = a.tool("click", element=node(again, "button", "Send")["element"])
        t.ok("a real click submits the form", not err and x.get("navigated") is True, x)
        t.ok("L3: the address it is given keeps the password out", "new-secret-9" not in json.dumps(x) and "pw=redacted" in x.get("url", ""), x)
        time.sleep(1)
        t.ok("L7: no offer to save the password it signed in with", sv.cmd({"do": "probe"}).get("offering") is False)
        x, err = a.tool("wait_for", page="p1", url="pw=new", timeout=1)
        t.ok("L3: the address's secret can't be waited on", err and code(x) == "timeout", x)
        x, err = a.tool("wait_for", page="p1", text="Hello Ada")
        t.ok("wait_for the page it led to", not err and x.get("met") is True, x)

        # ---- M1: no camera, microphone, location or notifications
        x, err = a.tool("open_tab", url=f"{BASE}/perm", live=True)
        perm = x.get("page")
        st = agents()
        t.ok("the dot moves to the tab it works in now", st.get("workingOn") not in ("", first_tab)
             and st.get("marked") == [st.get("workingOn")], st)
        a.tool("read_page", page="p1")
        st = agents()
        t.ok("and back again", st.get("workingOn") == first_tab and st.get("marked") == [first_tab], st)
        x, err = a.tool("wait_for", page=perm, text="notify=", timeout=8)
        x, err = a.tool("wait_for", page=perm, text="camera=", timeout=8)
        said_, _ = a.tool("read_page", page=perm)
        words = said_.get("text", "")
        t.ok("M1: notifications denied, though the site was allowed", "notify=denied" in words, words)
        t.ok("M1: the camera refused", "camera=NotAllowedError" in words, words)
        t.ok("M1: the location never given", "where=granted" not in words, words)
        st = sv.cmd({"do": "probe"})
        t.ok("M1: no question raised for it", st.get("asking", "") == "", st.get("asking"))

        # ---- M2: frames and closed roots blacked out
        x, err = a.tool("open_tab", url=f"{BASE}/frames", live=True)
        shot, err = a.tool("screenshot", page=x.get("page"))
        about = json.loads(next((c["text"] for c in shot if c["type"] == "text"), "{}")) if not err else {}
        # A closed root of the page's own is read from macOS 27, and only its secrets are blacked out.
        t.ok("M2: the password, the frame and the closed root blacked out", about.get("blackedOut") == (2 if sv.closed_roots() else 3), about)
        # Signed in as you, a frame's inside stays its own; in a headless
        # page, where nothing is yours, find_in_page looks in it too.
        found, err = a.tool("find_in_page", page=x.get("page"), words="inside")
        t.ok("find_in_page: a live page's frames aren't read", not err and "nothing on the page says" in found.get("found", "")
             and "in the frame" not in found.get("found", ""), found)
        a.tool("close_tab", page=x.get("page"))
        a.tool("close_tab", page=perm)
        x, err = a.tool("open_tab", url=f"{BASE}/frames")
        found, err = a.tool("find_in_page", page=x.get("page"), words="inside")
        t.ok("find_in_page: a headless page's frames are looked in", not err and 'in the frame: "inside"' in found.get("found", "")
             and "nothing on the page says" not in found.get("found", ""), found)
        found, err = a.tool("find_in_page", page=x.get("page"), words="nowhere")
        t.ok("find_in_page: and words in none are said to be nowhere", not err and "nothing on the page says" in found.get("found", ""), found)
        a.tool("close_tab", page=x.get("page"))

        # ---- L6: the bench never reaches an agent's tab
        agent_tab = next((p["id"] for p in agents().get("listed", []) if p["asYou"]), "")
        t.ok("L6: its live tab is under its card, in none of your rows", agent_tab
             and not any(x["url"].startswith(BASE + "/done") for x in sv.cmd({"do": "tabs"})["tabs"]), agents().get("listed"))
        try:
            sv.cmd({"do": "eval", "id": agent_tab, "js": "1"})
            t.ok("L6: the bench can't run a script in it", False)
        except RuntimeError as e:
            t.ok("L6: the bench can't run a script in it", "no tab" in str(e), str(e))

        # ---- only its own tabs
        listed, err = a.tool("list_tabs")
        pages = listed.get("tabs", []) if not err else []
        t.ok("list_tabs: only its own", pages and all(p["mine"] for p in pages) and len(pages) == 1, listed)
        t.ok("its live tab is signed in as you, and not headless", pages and not pages[0].get("headless"), pages)

        # ---- headless: in no row, a store of its own, never slowed
        sv.ev(yours, "document.cookie = 'who=you; path=/'; document.cookie")
        h, err = a.tool("open_tab", url=f"{BASE}/cookie?h=1")
        t.ok("headless: opened by default", not err and h.get("headless") is True and h.get("page"), h)
        t.ok("headless: not in your row", not any("h=1" in x["url"] for x in sv.cmd({"do": "tabs"})["tabs"]))
        t.ok("headless: counted as its own", agents().get("headless") == 1, agents())
        read, _ = a.tool("read_page", page=h.get("page"))
        t.ok("headless: none of your cookies", "cookie=[]" in read.get("text", ""), read.get("text"))
        a.tool("open_tab", url=f"{BASE}/setcookie")
        h2, _ = a.tool("open_tab", url=f"{BASE}/cookie?h=2")
        read, _ = a.tool("read_page", page=h2.get("page"))
        t.ok("headless: its tabs share a store of their own", "agent=1" in read.get("text", "")
             and "who=you" not in read.get("text", ""), read.get("text"))
        t.ok("headless: and yours never gets its cookies", "agent=1" not in (sv.ev(yours, "document.cookie") or ""))
        s, err = a.tool("open_tab", url=f"{BASE}/size", width=390, height=844)
        read, _ = a.tool("read_page", page=s.get("page"))
        t.ok("headless: laid out at the size asked for", "size=390x844" in read.get("text", ""), read.get("text"))
        k, _ = a.tool("open_tab", url=f"{BASE}/tick")
        x, err = a.tool("wait_for", page=k.get("page"), text="done", timeout=5)
        read, _ = a.tool("read_page", page=k.get("page"))
        ticks = dict(w.split("=") for w in read.get("text", "").split() if "=" in w)
        t.ok("headless: timers not slowed out of sight", int(ticks.get("timers", 0)) > 30, read.get("text"))
        t.ok("headless: animation frames keep coming", int(ticks.get("frames", 0)) > 20, read.get("text"))
        o, _ = a.tool("open_tab", url=f"{BASE}/opener")
        read, _ = a.tool("read_page", page=o.get("page"))
        a.tool("click", element=node(read, "link", "Pop")["element"])
        time.sleep(1)
        listed, _ = a.tool("list_tabs")
        popped = [p for p in listed.get("tabs", []) if "popped=1" in p.get("url", "")]
        t.ok("headless: a page it opens is headless too", popped and popped[0].get("headless") is True
             and popped[0].get("mine") is True, listed)
        t.ok("headless: and not in your row either", not any("popped=1" in x["url"] for x in sv.cmd({"do": "tabs"})["tabs"]))
        x, err = a.tool("close_tab", page=s.get("page"))
        t.ok("headless: closed", not err and agents().get("headless") == 6, agents())

        # ---- the page in a few lines, and its own script in a headless page
        f, _ = a.tool("open_tab", url=f"{BASE}/form?o=1")
        fp = f.get("page")
        ol, err = a.tool("outline_page", page=fp)
        outline = ol.get("outline", "") if not err else ""
        handle = re.search(rf"{fp}\.s\d+\.e\d+", outline)
        t.ok("outline: a few lines with handles", not err and "Sign in" in outline and handle, ol)
        t.ok("outline: the password's value kept in the page", "hunter2" not in outline, outline)
        name_line = next((line for line in outline.splitlines() if "Name" in line), "")
        name_handle = re.search(rf"{fp}\.s\d+\.e\d+", name_line)
        typed, err = a.tool("type", element=name_handle.group(0) if name_handle else "", text="Grace")
        t.ok("outline: its handles type like read_page's", not err and typed.get("verified") is True, (name_line, typed))
        found, err = a.tool("find_in_page", page=fp, words="Password")
        t.ok("find_in_page: where the words are", not err and "Password" in found.get("found", "")
             and "hunter2" not in json.dumps(found), found)
        sect, err = a.tool("read_section", page=fp)
        t.ok("read_section: the words, no handles", not err and "Sign in" in sect.get("text", "")
             and not re.search(r"p\d+\.s\d+\.e\d+", sect.get("text", "")), sect)
        x, err = a.tool("evaluate", page=fp, js="document.title")
        t.ok("evaluate: an expression", not err and x.get("value") == "form", x)
        x, err = a.tool("evaluate", page=fp, js="new Promise(r => setTimeout(() => r(41 + 1), 50))")
        t.ok("evaluate: a promise, awaited", not err and x.get("value") == 42, x)
        x, err = a.tool("evaluate", page=fp, js="const twice = n => n * 2; return twice(21)")
        t.ok("evaluate: statements", not err and x.get("value") == 42, x)
        x, err = a.tool("evaluate", page=fp, js="nothingCalledThis()")
        t.ok("evaluate: an error says so", err and code(x) == "js_error" and "nothingCalledThis" in x["error"]["message"], x)
        x, err = a.tool("evaluate", page="p1", js="document.cookie")
        t.ok("evaluate: never in a live tab, signed in as you", err and code(x) == "not_headless", x)

        # ---- hover, a list, a page's questions, the whole page
        hv, _ = a.tool("open_tab", url=f"{BASE}/hover")
        read, _ = a.tool("read_page", page=hv.get("page"))
        x, err = a.tool("hover", element=node(read, "button", "Menu")["element"])
        read, _ = a.tool("read_page", page=hv.get("page"))
        t.ok("hover: the page hears the pointer", not err and "hovered" in read.get("text", ""), (x, read.get("text")))
        sl, _ = a.tool("open_tab", url=f"{BASE}/select")
        read, _ = a.tool("read_page", page=sl.get("page"))
        box = next((nd for nd in read.get("nodes", []) if nd.get("name") == "Size"), None)
        x, err = a.tool("select_option", element=box["element"] if box else "", value="Large")
        read, _ = a.tool("read_page", page=sl.get("page"))
        t.ok("select_option: by the words it shows", not err and x.get("chosen") == "Large" and "chose l" in read.get("text", ""), (x, read.get("text")))
        box = next((nd for nd in read.get("nodes", []) if nd.get("name") == "Size"), None)
        x, err = a.tool("select_option", element=box["element"] if box else "", value="m")
        t.ok("select_option: by its value", not err and x.get("value") == "m", x)
        x, err = a.tool("select_option", element=box["element"] if box else "", value="XL")
        t.ok("select_option: one it hasn't", err and code(x) == "no_option", x)
        ak, _ = a.tool("open_tab", url=f"{BASE}/ask")
        read, _ = a.tool("read_page", page=ak.get("page"))
        x, err = a.tool("click", element=node(read, "button", "Ask")["element"])
        asked_ = x.get("dialog", {}) if not err else {}
        t.ok("dialog: a headless page's confirm comes to its agent", asked_.get("kind") == "confirm"
             and asked_.get("message") == "Delete it?", x)
        x, err = a.tool("handle_dialog", page=ak.get("page"), accept=False)
        asked_ = x.get("dialog", {}) if not err else {}
        t.ok("dialog: answered, then the prompt", not err and x.get("answered") == "confirm" and asked_.get("kind") == "prompt"
             and asked_.get("default") == "x", x)
        x, err = a.tool("handle_dialog", page=ak.get("page"), text="Ada")
        read, _ = a.tool("read_page", page=ak.get("page"))
        t.ok("dialog: the page has its answers", not err and "confirmed false Ada" in read.get("text", ""), read.get("text"))
        x, err = a.tool("handle_dialog", page=ak.get("page"))
        t.ok("dialog: nothing to answer", err and code(x) == "no_dialog", x)
        tl, _ = a.tool("open_tab", url=f"{BASE}/tall")
        shot, err = a.tool("screenshot", page=tl.get("page"))
        seen_ = json.loads(next((c["text"] for c in shot if c["type"] == "text"), "{}")) if not err else {}
        shot, err = a.tool("screenshot", page=tl.get("page"), full=True)
        whole = json.loads(next((c["text"] for c in shot if c["type"] == "text"), "{}")) if not err else {}
        t.ok("screenshot: the whole page", whole.get("full") is True and whole.get("height", 0) > 3 * seen_.get("height", 1), (seen_, whole))
        x, err = a.tool("screenshot", page="p1", full=True)
        t.ok("screenshot: whole pages only of headless tabs", err and code(x) == "not_headless", x)

        # ---- Stop
        agents("stop")
        t.ok("Stop: disconnected in Search", until(lambda: agents().get("connected") is False), agents())
        x, err = a.tool("list_tabs")
        t.ok("Stop: the agent hears it", err and code(x) == "stopped", x)
        x, err = a.tool("list_tabs")
        t.ok("and isn't asked about again straight away", err and code(x) == "not_now", x)
        a.close()
        done = agents().get("done", [])
        t.ok("its live tab stays for you to look at, under Done", len(done) == 1 and done[0]["left"] == [agent_tab], done)
        t.ok("its headless pages close with it", agents().get("pages") == 1, agents())
        agents("done", press="close")
        t.ok("Done's × closes it and puts Done away", agents().get("pages") == 0 and agents().get("done") == [], agents())

        # ---- a second agent, allowed to see your tabs
        time.sleep(11)
        b = Client("codex"); clients.append(b)
        n = b.send("tools/call", {"name": "list_tabs", "arguments": {}})
        t.ok("asked again", until(lambda: agents().get("state") == "asking"), agents())
        t.ok("the question is drawn", until(lambda: agents("draw").get("drawn") is True), agents())
        st = agents()
        t.ok("slim: the ticks under More…, no Don't Allow All for one",
             st.get("moreShown") is False and st.get("tabsDrawn") is False and st.get("denyAllDrawn") is False, st)
        agents("more")
        t.ok("More…: the ticks drawn", until(lambda: agents("draw").get("tabsDrawn") is True), agents())
        time.sleep(0.7)
        agents("press")
        t.ok("M4: Allow pressed with no click behind it is ignored", agents().get("state") == "asking", agents())
        agents("click", on="allow", stale=True)
        t.ok("M4: a stale click still current doesn't allow", agents().get("state") == "asking", agents())
        agents("click", on="allow", outside=True)
        t.ok("M4: a fresh click beside the button doesn't allow", agents().get("state") == "asking", agents())
        agents("click", on="tabs", stale=True)
        t.ok("M4: nor tick the box", agents().get("wantsTabs") is False, agents())
        agents("click", on="tabs")
        t.ok("M4: a fresh click on the box ticks it", agents().get("wantsTabs") is True, agents())
        # Your tab here is on 127.0.0.1, a dev server: unticked, it is only read.
        t.ok("Use my dev servers is off to begin with", agents().get("wantsDevServers") is False, agents())
        agents("click", on="dev", stale=True)
        t.ok("M4: nor tick Use my dev servers", agents().get("wantsDevServers") is False, agents())
        agents("click", on="dev")
        t.ok("M4: a fresh click ticks it", agents().get("wantsDevServers") is True, agents())
        agents("click", on="dev")
        t.ok("M4: and another unticks it", agents().get("wantsDevServers") is False, agents())
        agents("click", on="allow")
        listed, err = said("list_tabs", {}, b.answer(n))
        urls = [p["url"] for p in listed.get("tabs", [])] if not err else []
        t.ok("with your tabs: yours listed", any(u.endswith("/yours") for u in urls), listed)
        t.ok("never a private one", not any("private-one" in u for u in urls), urls)
        theirs = next((p for p in listed.get("tabs", []) if p["url"].endswith("/yours")), None)
        if theirs:
            read, err = b.tool("read_page", page=theirs["page"])
            t.ok("your tab can be read", not err and read.get("title") == "form", read)
            t.ok("but gives no handles to touch it by", not err and all("element" not in nd for nd in read["nodes"]), read)
            ol, err = b.tool("outline_page", page=theirs["page"])
            t.ok("outline: your tab, without handles", not err and "Sign in" in ol.get("outline", "")
                 and not re.search(r"p\d+\.s\d+\.e\d+", ol.get("outline", "")), ol)
            x, err = b.tool("evaluate", page=theirs["page"], js="1")
            t.ok("evaluate: never in your tab", err and code(x) == "not_yours", x)
            x, err = b.tool("navigate", page=theirs["page"], url=f"{BASE}/elsewhere")
            t.ok("and is never used", err and code(x) == "not_yours", x)
            x, err = b.tool("screenshot", page=theirs["page"])
            t.ok("nor pictured", err and code(x) == "not_yours", x)
            x, err = b.tool("wait_for", page=theirs["page"], text="Sign in", timeout=1)
            t.ok("H1: on your tab, nothing in the page is waited on", err and code(x) == "bad_condition", x)
            x, err = b.tool("wait_for", page=theirs["page"], url="/yours", title="form", timeout=2)
            t.ok("H1: its address and title are", not err and x.get("met") is True, x)
        st = agents("draw")
        t.ok("Stop drawn while connected, never over the page", st.get("pillDrawn") is True and st.get("overPage") is False, st)
        t.ok("a tab of yours it read wears the dot while it does", st.get("marked") == [st.get("workingOn")], st)
        x, err = b.tool("disconnect")
        t.ok("disconnect lets go", not err and agents().get("connected") is False, (x, agents()))
        st = agents("draw")
        t.ok("after disconnect, Stop and every dot are gone", st.get("pillDrawn") is False and st.get("marked") == [], st)
        b.close()

        # ---- Don't Allow
        c = Client("someone"); clients.append(c)
        n = c.send("tools/call", {"name": "open_tab", "arguments": {"url": f"{BASE}/form", "live": True}})
        t.ok("asked a third time", until(lambda: agents().get("state") == "asking"), agents())
        agents("deny")
        x, err = said("open_tab", {}, c.answer(n))
        t.ok("Don't Allow: refused", err and code(x) == "not_allowed", x)
        t.ok("and nothing opened", not any(t_["url"].endswith("/form") and t_["bench"] and not t_["url"].startswith(BASE + "/done")
                                           and t_["id"] not in tabs_before for t_ in sv.cmd({"do": "tabs"})["tabs"]))
        n = c.send("tools/call", {"name": "list_tabs", "arguments": {}})
        t.ok("Don't Allow refuses that one alone: asking again is asked at once",
             until(lambda: agents().get("state") == "asking"), agents())
        waiting = raw_hold("waiting")
        t.ok("Don't Allow All: another waits its turn", until(lambda: agents().get("sessions") == 2, 3), agents())
        t.ok("two waiting: Don't Allow All drawn", until(lambda: agents("draw").get("denyAllDrawn") is True), agents())
        time.sleep(0.7)
        agents("click", on="denyAll")
        x, err = said("list_tabs", {}, c.answer(n))
        t.ok("Don't Allow All, clicked: refused", err and code(x) == "not_allowed", x)
        heard = waiting.makefile("rb").readline()
        t.ok("Don't Allow All: and the one waiting with it", b"not_allowed" in heard, heard)
        t.ok("Don't Allow All: nobody left", until(lambda: agents().get("connected") is False, 3), agents())
        waiting.close()
        x, err = c.tool("list_tabs")
        t.ok("no new question straight after Don't Allow All", err and code(x) == "not_now", x)

        # ---- L5: a question walked away from isn't asked again straight away
        time.sleep(11)
        d = Client("leaver"); clients.append(d)
        d.send("tools/call", {"name": "list_tabs", "arguments": {}})
        t.ok("L5: asked", until(lambda: agents().get("state") == "asking"), agents())
        d.close()
        t.ok("L5: gone with its client", until(lambda: agents().get("connected") is False), agents())
        other = raw_connect()
        t.ok("L5: and no new question straight after", code(other) == "not_now", other)

        # ---- L1: nothing it asked for runs after Stop
        time.sleep(11)
        # ---- a client that says nothing doesn't keep the only place
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as silent:
            silent.connect(AGENT_SOCK)
            t.ok("silent: connected", until(lambda: agents().get("connected") is True, 2), agents())
            t.ok("silent: let go within a few seconds", until(lambda: agents().get("connected") is False, 8), agents())

        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as c:
            c.settimeout(30)
            c.connect(AGENT_SOCK)
            c.sendall(b'{"do":"hello","client":"burst","n":0}\n')
            until(lambda: agents().get("state") == "asking")
            agents("allow")
            reader = c.makefile("rb")
            json.loads(reader.readline())
            c.sendall(b"".join(json.dumps({"do": "open", "url": f"{BASE}/burst?{i}", "live": True, "n": i + 1}).encode() + b"\n"
                               for i in range(20)))
            for _ in range(3):
                json.loads(reader.readline())
            agents("stop")
            burst = lambda: agents().get("pages")
            at_stop = burst()
            time.sleep(5)
            t.ok("L1: what was queued didn't run after Stop", burst() == at_stop and at_stop < 20, (at_stop, burst()))
            agents("done", press="close")

        # ---- several at once, each in headless pages of its own
        time.sleep(11)
        p1 = Client("claude-code"); clients.append(p1)
        n1 = p1.send("tools/call", {"name": "open_tab", "arguments": {"url": f"{BASE}/setcookie"}})
        t.ok("several: the first is asked", until(lambda: agents().get("asking") == "Claude Code"), agents())
        p2 = Client("codex"); clients.append(p2)
        n2 = p2.send("tools/call", {"name": "open_tab", "arguments": {"url": f"{BASE}/cookie?who=2"}})
        t.ok("several: the second waits its turn", until(lambda: agents().get("sessions") == 2, 5)
             and agents().get("asking") == "Claude Code", agents())
        agents("allow")
        x1, err1 = said("open_tab", {}, p1.answer(n1))
        t.ok("several: the first is let in", not err1 and x1.get("headless") is True, x1)
        t.ok("several: then the second is asked", until(lambda: agents().get("asking") == "Codex"), agents())
        agents("allow", tabs=True)
        x2, err2 = said("open_tab", {}, p2.answer(n2))
        t.ok("several: the second is let in too", not err2 and x2.get("headless") is True, x2)
        t.ok("several: both at once", agents().get("allowedCount") == 2, agents())
        read, _ = p2.tool("read_page", page=x2.get("page"))
        t.ok("several: neither sees the other's cookies", "cookie=[]" in read.get("text", ""), read.get("text"))
        y, err = p1.tool("open_tab", url=f"{BASE}/form?live=1", live=True)
        t.ok("several: one may open a tab signed in as you", not err, y)
        y, err = p2.tool("open_tab", url=f"{BASE}/form?live=2", live=True)
        t.ok("several: and so may the other, at the same time", not err, y)
        listed, err = p2.tool("list_tabs")
        urls = [p["url"] for p in listed.get("tabs", [])] if not err else []
        t.ok("several: with your tabs, yours but never the other agent's",
             any(u.endswith("/yours") for u in urls) and not any("live=1" in u or "setcookie" in u for u in urls), listed)
        st = agents("draw")
        t.ok("several: a Stop drawn for each", [(e["client"], e["pillDrawn"]) for e in st.get("each", [])]
             == [("Claude Code", True), ("Codex", True)], st)
        t.ok("several: File › Stop says it stops them all", st.get("stopTitle") == "Stop All Agents", st)
        agents("stop", client="Claude Code")
        x, err = p1.tool("list_tabs")
        t.ok("several: one's Stop stops it", err and code(x) == "stopped", x)
        y, err = p2.tool("read_page", page=x2.get("page"))
        t.ok("several: and leaves the other working", not err and agents().get("allowedCount") == 1, (y, agents()))
        agents("stop")
        t.ok("several: File › Stop stops the rest", until(lambda: agents().get("connected") is False), agents())
        x, err = p2.tool("list_tabs")
        t.ok("several: and it hears it", err and code(x) == "stopped", x)
        done = agents().get("done", [])
        t.ok("several: their headless pages gone, a Done for each, its live tab under it",
             agents().get("pages") == 2 and [d["client"] for d in done] == ["Claude Code", "Codex"]
             and [len(d["left"]) for d in done] == [1, 1], (agents().get("pages"), done))
        agents("done", press="close")
        agents("done", press="close")
        p1.close()
        p2.close()

        # ---- L5: its window closing ends it
        time.sleep(11)
        # #713: with Lun not in front (a hidden probe's windows are never
        # key), the window you were last in, not the first one.
        sv.cmd({"do": "windows", "action": "new"})
        time.sleep(1)
        sv.cmd({"do": "windows", "action": "front", "n": 2})
        e = Client("window"); clients.append(e)
        e.send("tools/call", {"name": "list_tabs", "arguments": {}})
        t.ok("L5: asked in the window last in front", until(lambda: agents().get("state") == "asking")
             and agents().get("window") == 2, agents())
        sv.cmd({"do": "windows", "action": "close", "n": 2})
        t.ok("L5: the window closed, the question is gone", until(lambda: agents().get("connected") is False), agents())
        e.close()


        # ---- Allow, remembered
        time.sleep(11)
        folder, launcher, requirement = make_launcher()
        try:
            # Python, the harness's own, started this client: not remembered.
            f = Client("claude-code"); clients.append(f)
            n = f.send("tools/call", {"name": "list_tabs", "arguments": {}})
            t.ok("remembered: asked", until(lambda: agents().get("state") == "asking"), agents())
            st = agents("draw")
            # A build with nowhere safe to keep anyone says that first.
            why = "runs anything it's given" if st.get("usable") else "nowhere safe to keep it"
            t.ok("remembered: not when Python started it, and the question says so", st.get("remembers") is False
                 and why in st.get("notRemembered", ""), st)
            agents("allow")
            said("list_tabs", {}, f.answer(n))
            t.ok("remembered: allowed this once, nobody remembered", agents().get("trusted") == [], agents().get("trusted"))
            t.ok("remembered: asked, so not automatic", agents().get("auto") is False)
            # ---- idle, then let go; the client connects again by itself
            agents("idle", after=1, letGo=4)
            t.ok("idle: the line says so, and the dot goes",
                 until(lambda: agents().get("busy") is False and agents().get("marked") == [], 5), agents())
            t.ok("idle: let go after a while", until(lambda: agents().get("connected") is False, 8), agents())
            n = f.send("tools/call", {"name": "list_tabs", "arguments": {}})
            listed, err = said("list_tabs", {}, f.answer(n))
            st = agents()
            t.ok("idle: the next call is let in, the same client still running", not err and st.get("state") == "allowed"
                 and st.get("auto") is False and st.get("trusted") == [], (listed, st))
            # Stopped, its Allow Once is over.
            agents("idle")
            agents("stop")
            until(lambda: agents().get("connected") is False)
            f.tool("list_tabs")
            time.sleep(11)
            n = f.send("tools/call", {"name": "list_tabs", "arguments": {}})
            t.ok("stopped: asked again", until(lambda: agents().get("state") == "asking", 5), agents())
            st = agents("draw")
            t.ok("never told no: no Turn Off Coding Agents…", st.get("refusedBefore") is False
                 and st.get("turnOffDrawn") is False, st)
            agents("deny")
            x, err = said("list_tabs", {}, f.answer(n))
            t.ok("stopped: and hears the answer", err and code(x) == "not_allowed", x)
            # ---- Don't Allow: asked again, at once, with a way to turn agents off
            n = f.send("tools/call", {"name": "list_tabs", "arguments": {}})
            t.ok("refused: asked again next time", until(lambda: agents().get("state") == "asking", 5), agents())
            st = agents("draw")
            t.ok("refused: the question offers Turn Off Coding Agents…", st.get("refusedBefore") is True
                 and st.get("turnOffDrawn") is True, st)
            agents("turnoff")
            settings = until(lambda: any(x.get("internal", "").startswith("search://settings")
                                         for x in sv.cmd({"do": "tabs"}).get("tabs", [])), 5)
            t.ok("refused: Turn Off Coding Agents… opens Settings", settings, sv.cmd({"do": "tabs"}))
            t.ok("refused: and the question waits for an answer", agents().get("state") == "asking", agents())
            agents("deny")
            said("list_tabs", {}, f.answer(n))
            agents("idle")
            f.close()

            # An ad-hoc signed launcher: nothing but its place to know it by.
            time.sleep(11)
            g = Client("claude-code", via=launcher); clients.append(g)
            n = g.send("tools/call", {"name": "list_tabs", "arguments": {}})
            t.ok("remembered: asked through the launcher", until(lambda: agents().get("state") == "asking"), agents())
            st = agents("draw")
            t.ok("remembered: the launcher is the program examined", os.path.realpath(st.get("launcher", {}).get("path", "")) == os.path.realpath(launcher)
                 and st["launcher"].get("adhoc") is True, st.get("launcher"))
            t.ok("remembered: Always Allow is offered where it can be kept", st.get("remembers") is st.get("usable")
                 and st.get("alwaysDrawn") is st.get("usable"), st)
            g.close()
            if not st.get("usable"):
                # Everything below keeps an agent in this world's keychain
                # item, which a build without Lun's profile can't have.
                print("  SKIP remembered: this build has nowhere safe to keep an agent")
                raise Unkept()

            # Its requirement remembered, as a signed launcher's would be.
            time.sleep(11)
            st = agents("trust", client="Claude Code", requirement=requirement)
            t.ok("remembered: kept in this world's keychain item", st.get("usable") is True
                 and [e["requirement"] for e in st.get("trusted", [])] == [requirement], st)
            h = Client("claude-code", via=launcher); clients.append(h)
            listed, err = h.tool("list_tabs")
            st = agents()
            t.ok("remembered: let in without asking", not err and st.get("state") == "allowed" and st.get("auto") is True, (listed, st))
            t.ok("remembered: and said so in the window", st.get("admissions") == 1 and st.get("justAdmitted") is True, st)
            t.ok("remembered: without your tabs, which it never keeps", st.get("seesTabs") is False
                 and not any(p["url"].endswith("/yours") for p in listed.get("tabs", [])), listed)
            t.ok("remembered: still only its own tabs", not err and all(p["mine"] for p in listed.get("tabs", [])), listed)
            st = agents("draw")
            t.ok("remembered: Stop shows, allowed automatically, not over the page",
                 st.get("pillDrawn") is True and st.get("overPage") is False and st.get("auto") is True, st)
            agents("stop")
            t.ok("remembered: Stop still stops it", until(lambda: agents().get("connected") is False), agents())
            x, err = h.tool("list_tabs")
            t.ok("remembered: and the agent hears it", err and code(x) == "stopped", x)
            t.ok("remembered: Stop only disconnects: still allowed",
                 [e["requirement"] for e in agents().get("trusted", [])] == [requirement], agents().get("trusted"))
            # It calls again, as the helper does: let in again.
            time.sleep(11)
            listed, err = h.tool("list_tabs")
            t.ok("remembered: after Stop, the next connection is let in", not err and agents().get("auto") is True
                 and agents().get("admissions") == 2, agents())
            h.tool("disconnect")
            h.close()

            # Always Allow on one chat's question: remembered by its place, and
            # the other chat waiting behind it let in with it.
            agents("forget")
            p1 = Client("claude-code", via=launcher); clients.append(p1)
            p2 = Client("claude-code", via=launcher); clients.append(p2)
            n1 = p1.send("tools/call", {"name": "list_tabs", "arguments": {}})
            n2 = p2.send("tools/call", {"name": "list_tabs", "arguments": {}})
            t.ok("always: both asked", until(lambda: agents().get("waiting") == 2), agents())
            agents("allow", always=True)
            _, e1 = said("list_tabs", {}, p1.answer(n1))
            _, e2 = said("list_tabs", {}, p2.answer(n2))
            kept = [e["requirement"] for e in agents().get("trusted", [])]
            t.ok("always: one answer for both", not e1 and not e2 and agents().get("allowedCount") == 2, agents())
            t.ok("always: remembered by its place", kept == ["place:" + os.path.realpath(launcher)], kept)
            p1.tool("disconnect"); p2.tool("disconnect"); p2.close()
            listed, err = p1.tool("list_tabs")
            t.ok("always: the next connection is let in", not err and agents().get("auto") is True, agents())
            p1.tool("disconnect")
            p1.close()
            # The same program somewhere else isn't it.
            elsewhere = f"{folder}/elsewhere"
            subprocess.run(["cp", launcher, elsewhere], check=True)
            time.sleep(11)
            p3 = Client("claude-code", via=elsewhere); clients.append(p3)
            p3.send("tools/call", {"name": "list_tabs", "arguments": {}})
            t.ok("always: a copy somewhere else is asked", until(lambda: agents().get("state") == "asking"), agents())
            p3.close()

            # Another name through the same launcher: asked.
            time.sleep(11)
            i = Client("codex", via=launcher); clients.append(i)
            i.send("tools/call", {"name": "list_tabs", "arguments": {}})
            t.ok("remembered: another name is asked", until(lambda: agents().get("state") == "asking"), agents())
            i.close()

            # The remembered name from Python, not the launcher: asked.
            time.sleep(11)
            j = Client("claude-code"); clients.append(j)
            j.send("tools/call", {"name": "list_tabs", "arguments": {}})
            t.ok("remembered: the same name started by Python is asked", until(lambda: agents().get("state") == "asking"), agents())
            j.close()

            # Forgotten: asked.
            time.sleep(11)
            agents("forget", client="Claude Code")
            k = Client("claude-code", via=launcher); clients.append(k)
            k.send("tools/call", {"name": "list_tabs", "arguments": {}})
            t.ok("remembered: forgotten is asked again", until(lambda: agents().get("state") == "asking"), agents())
            k.close()

            # Run out: granted 31 days ago, asked.
            time.sleep(11)
            agents("trust", client="Claude Code", requirement=requirement, agedDays=31)
            m = Client("claude-code", via=launcher); clients.append(m)
            m.send("tools/call", {"name": "list_tabs", "arguments": {}})
            t.ok("remembered: from before Always Allow, run out after 30 days", until(lambda: agents().get("state") == "asking"), agents())
            m.close()
            time.sleep(11)
            agents("trust", client="Claude Code", requirement=requirement)
        except Unkept:
            pass
        finally:
            subprocess.run(["rm", "-rf", folder])

        # ---- L4: the helper won't speak to a socket that isn't Lun's
        fake_world = f"agent-fake-{os.getpid()}"
        fake = f"{os.path.expanduser('~')}/Library/Application Support/Lun ({fake_world})"
        try:
            os.makedirs(f"{fake}/Agent", mode=0o700)
            open(f"{fake}/Agent/agent.sock", "w").close()
            p = subprocess.Popen([HELPER, "mcp", "--world", fake_world], stdin=subprocess.PIPE,
                                 stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
            lines = [{"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"clientInfo": {"name": "x"}}},
                     {"jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": {"name": "list_tabs", "arguments": {}}}]
            out, _ = p.communicate("".join(json.dumps(m) + "\n" for m in lines), timeout=20)
            said_ = json.loads(json.loads(out.splitlines()[1])["result"]["content"][0]["text"])
            t.ok("L4: a file that isn't a socket is refused", code(said_) == "not_search", said_)
        finally:
            subprocess.run(["rm", "-rf", fake])

        # ---- the setting off: the socket goes
        agents("off")
        t.ok("turned off: the socket goes", until(lambda: not os.path.exists(AGENT_SOCK)))
        t.ok("turned off: everyone remembered is forgotten", agents().get("trusted") == [], agents().get("trusted"))
    finally:
        try:
            agents("forget")
        except Exception:
            pass
        for c in clients:
            c.close()
        t.done()
        sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
