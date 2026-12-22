#!/usr/bin/env python3
"""A password manager in an agent's page you took over (#1718), in a hidden
probe: unlocked from its app, it has to find the page you are looking at.

    /usr/bin/python3 Tests/agent_password_manager.py [--film DIR]

The extension is made up ("Keyholder") and makes the calls 1Password's makes:
a lock is told to every tab (tabs.query({})), an unlock only to the tab in
front of each window (tabs.query({active: true})) and to one that comes to
the front (tabs.onActivated); its icon in the field asks for an unlock while
the page thinks it is locked, and otherwise opens its menu, a frame of its
own. The app it is unlocked by is a stand-in too: a native host that says
"unlocked" half a second after it is asked. No real password manager, no
Touch ID and no sign-in is involved.

Checked: take over, unlock, menu, pick, hand back, take over again; the menu
an agent's click asked for before the take-over, which comes in with it; that
the agent never sees the menu, nor any extension its page as a tab of yours,
once it is handed back; your own tabs, unaffected; and an ordinary tab, a
peek and a small window beside it, for comparison (printed, not judged).
Run as two parts at once, each a hidden app in a world of its own: --part
taken or --part early runs one.
"""

import base64
import json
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

from agent_control import Client, agents, code, until  # noqa: E402

# Two parts, each in a world of its own, run side by side. Named after the
# import above, which takes a world for itself.
PARTS = ("taken", "early")
PART = sys.argv[sys.argv.index("--part") + 1] if "--part" in sys.argv else None
# Short: the world's name is in its socket's path, which has a limit.
sv.use(f"keyholder-{PART or 'taken'}")

HOST = "com.lunbrowser.lun.probe.keyholder"
FILM = Path(sys.argv[sys.argv.index("--film") + 1]).resolve() if "--film" in sys.argv else None
work = Path(tempfile.mkdtemp(prefix="lun-keyholder-"))

HOST_SCRIPT = """#!/usr/bin/python3 -I
import json, struct, sys, time
def say(m):
    out = json.dumps(m).encode()
    sys.stdout.buffer.write(struct.pack("<I", len(out)) + out); sys.stdout.buffer.flush()
while True:
    head = sys.stdin.buffer.read(4)
    if len(head) < 4: break
    m = json.loads(sys.stdin.buffer.read(struct.unpack("<I", head)[0]))
    if m.get("do") == "unlock":
        time.sleep(0.5)
        say({"locked": False})
    if m.get("do") == "lock": say({"locked": True})
"""

FILES = {
    "manifest.json": json.dumps({
        "manifest_version": 3, "name": "Keyholder", "version": "1.0",
        "background": {"service_worker": "bg.js"},
        "permissions": ["tabs", "nativeMessaging"], "host_permissions": ["<all_urls>"],
        "content_scripts": [{"matches": ["<all_urls>"], "js": ["page.js"], "run_at": "document_end"}],
        "web_accessible_resources": [{"resources": ["menu.html"], "matches": ["<all_urls>"]}],
    }),
    "bg.js": """
let locked = true, asked = 0;
const log = [];
const tell = (id, m) => chrome.tabs.sendMessage(id, m).catch(() => {});
const port = chrome.runtime.connectNative(%r);
port.onMessage.addListener(async (m) => {
  locked = m.locked;
  // As 1Password: a lock to every tab, an unlock to the ones in front.
  const tabs = await chrome.tabs.query(locked ? {} : { active: true });
  for (const t of tabs) tell(t.id, { locked });
});
chrome.tabs.onActivated.addListener(async ({ tabId }) => {
  log.push("activated " + tabId);
  const t = await chrome.tabs.get(tabId).catch(() => null);
  if (t) tell(t.id, { locked });
});
chrome.tabs.onCreated.addListener((t) => log.push("created " + t.id));
chrome.tabs.onRemoved.addListener((id) => log.push("removed " + id));
chrome.tabs.onAttached.addListener((id) => log.push("attached " + id));
chrome.tabs.onDetached.addListener((id) => log.push("detached " + id));
chrome.runtime.onMessage.addListener((m, s, reply) => {
  if (m === "state") reply({ locked, tab: s.tab && s.tab.id });
  else if (m === "unlock") { asked++; if (locked) port.postMessage({ do: "unlock" }); reply(true); }
  else if (m === "lock") { port.postMessage({ do: "lock" }); reply(true); }
  else if (m === "log") reply({ log, asked, locked });
  else if (m === "beat") tell(s.tab.id, { beat: true });
  else if (m.fill) { tell(s.tab.id, m); reply(true); }
});
""" % HOST,
    # What it draws is in the page's own tree, for the page to report.
    "page.js": """
const box = document.querySelector("#email");
if (box && window === top) {
  let locked = true, frame = null, beat = 0;
  // The menu says it is there five times a second: silent, it is empty.
  setInterval(() => { if (frame && frame.dataset.up === "up" && Date.now() - beat > 1200) frame.dataset.up = "gone"; }, 200);
  const icon = document.createElement("button");
  icon.id = "kh-icon"; icon.type = "button";
  box.parentElement.append(icon);
  const draw = () => { icon.dataset.locked = locked; icon.textContent = locked ? "\\u{1F512}" : "\\u{1F511}"; };
  draw();
  const close = () => { if (frame) frame.remove(); frame = null; };
  const open = () => {
    if (frame) return;
    frame = document.createElement("iframe");
    frame.id = "kh-menu"; frame.src = chrome.runtime.getURL("menu.html");
    box.parentElement.append(frame);
  };
  icon.addEventListener("click", () => {
    if (locked) return chrome.runtime.sendMessage("unlock");
    if (frame) close(); else open();
  });
  // Unlocked, a click in the field opens the menu too.
  box.addEventListener("click", () => { if (!locked) open(); });
  chrome.runtime.onMessage.addListener((m) => {
    if ("locked" in m) { locked = m.locked; draw(); if (locked) close(); }
    if (m.beat && frame) { beat = Date.now(); frame.dataset.up = "up"; }
    if (m.fill) { box.value = m.fill; close(); }
  });
  chrome.runtime.sendMessage("state").then((s) => { locked = s.locked; icon.dataset.tab = s.tab; draw(); });
}
""",
    "menu.html": """<!doctype html><meta charset=utf-8><style>
body{margin:0;font:14px -apple-system;background:#fff;color:#111}
div{padding:12px 14px;border-bottom:1px solid #e6e6ea}b{display:block;font-weight:600}span{color:#777;font-size:12px}
</style><div id=a><b>Kari Nordmann</b><span>kari@example.com</span></div><div id=b><b>Work</b><span>kari@studio.example</span></div>
<script src=menu.js></script>""",
    "menu.js": """
const beat = () => chrome.runtime.sendMessage("beat").catch(() => {});
beat(); setInterval(beat, 200);
document.getElementById("a").onclick = () => chrome.runtime.sendMessage({ fill: "kari@example.com" });
document.getElementById("b").onclick = () => chrome.runtime.sendMessage({ fill: "kari@studio.example" });
""",
    "own.html": "<!doctype html><title>Keyholder</title><p>Keyholder</p>",
}

SIGN_IN = """<!doctype html><html lang=en><meta charset=utf-8><title>Sign in</title><style>
body{margin:0;font:16px -apple-system;background:#f5f5f7;color:#1d1d1f;display:grid;place-items:center;min-height:100vh}
form{background:#fff;border-radius:18px;padding:44px 48px 260px;width:420px;box-shadow:0 4px 24px #0001}
h1{font-size:28px;margin:0 0 6px}p{color:#6e6e73;margin:0 0 26px}
label{position:relative;display:block}input{box-sizing:border-box;width:100%;font:17px -apple-system;padding:14px 52px 14px 14px;
border:1px solid #c7c7cc;border-radius:10px}
#kh-icon{position:absolute;right:8px;top:8px;width:36px;height:36px;border:0;border-radius:8px;background:#e8f0fe;font-size:17px}
#kh-icon[data-locked=false]{background:#d9f5df}
#kh-menu{position:absolute;left:0;top:58px;width:100%;height:122px;border:1px solid #d2d2d7;border-radius:10px;background:#fff;
box-shadow:0 10px 30px #0002}
</style><form onsubmit="return false"><h1>Sign in</h1><p>Use your account to continue.</p>
<label><input id=email type=email autocomplete=username placeholder=Email></label></form><script>
// What the page shows, told to the test: nobody may read it while the
// person has it.
const rect = (e) => { if (!e) return null; const r = e.getBoundingClientRect(); return [r.x, r.y, r.width, r.height]; };
setInterval(() => {
  const icon = document.querySelector('#kh-icon'), menu = document.querySelector('#kh-menu');
  fetch('/told' + location.search, { method: 'POST', body: JSON.stringify({
    locked: icon ? icon.dataset.locked : null, tab: icon ? icon.dataset.tab : null, menu: menu ? menu.dataset.up || 'asked' : 'none',
    value: document.querySelector('#email').value, icon: rect(icon), frame: rect(menu), email: rect(document.querySelector('#email')) }) }).catch(() => {});
}, 100);
</script></html>"""

told = {}


class Page(BaseHTTPRequestHandler):
    def answer(self, body):
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        self.answer(SIGN_IN.encode())

    def do_POST(self):
        body = self.rfile.read(int(self.headers["Content-Length"]))
        told[self.path.partition("?")[2]] = json.loads(body)
        self.answer(b"")

    def log_message(self, *a):
        pass


srv = ThreadingHTTPServer(("127.0.0.1", 0), Page)
threading.Thread(target=srv.serve_forever, daemon=True).start()
BASE = f"http://localhost:{srv.server_port}/sign-in"
t = sv.T()


def seen(who):
    """What `who`'s page shows, from now on."""
    told.pop(who, None)
    until(lambda: who in told, 5)
    return told.get(who, {})


def shows(who, within=4, **want):
    return until(lambda: all(seen(who).get(k) == v for k, v in want.items()), within)


def middle(rect, up=0.5):
    return {"x": rect[0] + rect[2] / 2, "y": rect[1] + rect[3] * up}


def click(who, what, up=0.5):
    """Your own click, through the window, on the page you took over."""
    rect = seen(who).get(what)
    if not rect:
        return False
    agents("watch", do2="click", **middle(rect, up))
    time.sleep(0.2)
    return True


own = None


def ask(js):
    """In Keyholder's own page: what an extension of yours sees."""
    key = f"__r{time.time_ns()}"
    sv.ev(own, f"Promise.resolve({js}).then((v) => window.{key} = JSON.stringify(v ?? null), (e) => window.{key} = JSON.stringify('' + e)); 1")
    until(lambda: sv.ev(own, f"window.{key}"), 6)
    return json.loads(sv.ev(own, f"window.{key}") or "null")


def tabs(**query):
    found = ask(f"chrome.tabs.query({json.dumps(query)})") or []
    return [(x["url"].partition("?")[2] or x["title"], x["active"], x["index"], x["windowId"]) for x in found]


def names(**query):
    return [x[0] for x in tabs(**query)]


def lock():
    ask("chrome.runtime.sendMessage('lock')")
    until(lambda: ask("chrome.runtime.sendMessage('log')")["locked"] is True, 5)


class Film:
    """The window as it draws itself, a picture at a time, never the screen."""

    def __init__(self):
        self.n, self.on, self.said, self.lines = 0, False, "", []

    def start(self):
        if FILM is None:
            return
        self.folder = FILM / "frames"
        shutil.rmtree(self.folder, ignore_errors=True)
        self.folder.mkdir(parents=True)
        self.on, self.began = True, time.time()
        self.thread = threading.Thread(target=self.run, daemon=True)
        self.thread.start()

    def say(self, words, hold=1.6):
        self.said = words
        if self.on:
            time.sleep(hold)

    def run(self):
        while self.on:
            path = self.folder / f"{self.n:05d}.png"
            at = time.time() - self.began
            try:
                agents("watch", do2="picture", path=str(path), appearance="light")
            except (RuntimeError, OSError):
                pass
            until(path.exists, 1)
            if path.exists():
                self.lines.append({"n": self.n, "at": at, "said": self.said})
                self.n += 1
            time.sleep(0.05)

    def stop(self):
        if self.on:
            self.on = False
            self.thread.join(5)
            (FILM / "frames.json").write_text(json.dumps(self.lines))


film = Film()


def connect():
    c = Client("claude-code")
    threading.Thread(target=lambda: (until(lambda: agents().get("state") == "asking", 20), agents("allow")), daemon=True).start()
    return c


def live(a, who):
    opened, err = a.tool("open_tab", url=f"{BASE}?{who}", live=True)
    assert not err, opened
    page = opened["page"]
    a.tool("show_tab", page=page, ask="Sign in for me", take_over=True)
    agents("look", page=page)
    until(lambda: seen(who).get("locked") is not None, 8)
    return page


def pictured(a, page):
    """The agent's own picture of the page, as bytes."""
    said, err = a.tool("screenshot", page=page)
    if err or not isinstance(said, list):
        return None
    return next((base64.b64decode(c["data"]) for c in said if c.get("type") == "image"), None)


def part_taken(a, rows):
    # ---- an agent's page, loaded before you take it over
    page = live(a, "agent")
    t.ok("watched, not taken: no extension is told of it as a tab of yours",
         names() == rows and names(active=True) == ["mine"], (names(), names(active=True)))
    was = len(ask("chrome.runtime.sendMessage('log')")["log"])
    film.start()
    film.say("An agent opened a sign-in page and asks you to take over")
    agents("watch", do2="take")
    t.ok("Take Over: yours", until(lambda: agents().get("watch", {}).get("held") is True))
    front = tabs(active=True)
    t.ok("it is the tab in front, the only one", [x[0] for x in front] == ["agent"], front)
    listed = tabs()
    t.ok("last of its window's tabs, yours as they were", [x[0] for x in listed] == rows + ["agent"]
         and [x[2] for x in listed] == list(range(len(listed))) and len({x[3] for x in listed}) == 1, listed)
    film.say("You pressed Take Over. Click the locked icon")
    click("agent", "icon")
    film.say("Unlocked in the password manager's app", 1.2)
    t.ok("unlocked: its icon in the page says so", shows("agent", locked="false"), seen("agent"))
    film.say("Click the icon again", 1.2)
    click("agent", "icon")
    t.ok("a click on it opens its menu", shows("agent", menu="up"), seen("agent"))
    film.say("Its menu", 1.6)
    before = pictured(a, page)
    t.ok("the agent sees none of it", before is None, "a picture came")
    refused, err = a.tool("read_page", page=page)
    t.ok("and is refused the page", err and code(refused) == "person_has_it", refused)
    click("agent", "frame", up=0.25)
    t.ok("a pick fills the field", shows("agent", value="kari@example.com", menu="none"), seen("agent"))
    film.say("Pick an account: it is filled in", 1.8)
    film.stop()

    # ---- handed back with the menu open
    click("agent", "icon")
    t.ok("the menu open again", shows("agent", menu="up"), seen("agent"))
    agents("watch", do2="back")
    t.ok("Hand Back: the agent has it", until(lambda: agents().get("watch", {}).get("held") is False, 5))
    t.ok("no tab of yours any more, and yours is in front",
         names() == rows and names(active=True) == ["mine"], (names(), names(active=True)))
    read, err = a.tool("read_page", page=page)
    t.ok("the agent reads its page, and no menu", not err and "Nordmann" not in json.dumps(read), read)
    t.ok("the menu's frame is empty", shows("agent", menu="gone"), seen("agent"))
    if FILM:
        (FILM / "agent-sees-after-hand-back.png").write_bytes(pictured(a, page) or b"")

    # ---- locked and unlocked while the agent has it, then taken again
    lock()
    ask("chrome.runtime.sendMessage('unlock')")
    t.ok("unlocked elsewhere meanwhile: your tab in front is told", shows("mine", locked="false"), seen("mine"))
    agents("watch", do2="take")
    t.ok("taken over again: its icon is right at once", shows("agent", locked="false"), seen("agent"))
    t.ok("in front again", names(active=True) == ["agent"], names(active=True))
    t.ok("the menu left open is back", shows("agent", menu="up"), seen("agent"))
    click("agent", "frame", up=0.75)
    t.ok("and a pick from it fills", shows("agent", value="kari@studio.example"), seen("agent"))

    # ---- back to your tab without handing it back
    agents("leave")
    t.ok("back on your tab, the page still yours: your tab is in front",
         names() == rows and names(active=True) == ["mine"], (names(), names(active=True)))
    agents("look", page=page)
    t.ok("picked again: it is", until(lambda: names(active=True) == ["agent"], 3), names(active=True))
    log = ask("chrome.runtime.sendMessage('log')")["log"][was:]
    t.ok("no tab of yours came or went for any extension", not [x for x in log if x.startswith(("removed", "created"))], log)
    agents("watch", do2="back")


def part_early(a, rows):
    ask("chrome.runtime.sendMessage('unlock')")
    shows("mine", locked="false")
    # ---- the menu the agent's own click asked for
    second = live(a, "early")
    t.ok("a page loaded while unlocked", shows("early", locked="false"), seen("early"))
    nodes = a.tool("read_page", page=second)[0].get("nodes", [])
    field = next((n for n in nodes if n["role"] in ("textbox", "searchbox")), None)
    if field:
        a.tool("click", page=second, element=field.get("handle") or field.get("element") or field.get("id"))
    shows("early", menu="asked")
    t.ok("the agent's click opens no menu", seen("early").get("menu") == "asked", (seen("early"), field))
    agents("watch", do2="take")
    t.ok("taken over: the menu it asked for comes", shows("early", menu="up"), seen("early"))
    a.tool("disconnect")
    a.close()
    t.ok("the agent gone while you had it: no extension sees it", until(lambda: names() == rows, 8), names())
    t.ok("and its menu is empty", shows("early", menu="gone"), seen("early"))
    agents("leave")

    # ---- a peek and a small window
    lock()
    sv.cmd({"do": "peek", "url": f"{BASE}?peek"})
    until(lambda: seen("peek").get("locked") == "true", 8)
    sv.cmd({"do": "peek", "js": "document.querySelector('#kh-icon').click(); 1"})
    print("  --   a peek, unlocked:", "its icon says so" if shows("peek", locked="false") else "its icon stays locked", names(active=True))
    sv.cmd({"do": "peek", "url": "close"})
    lock()
    sv.cmd({"do": "little", "what": f"{BASE}?little"})
    until(lambda: seen("little").get("locked") == "true", 8)
    sv.cmd({"do": "little", "what": "js", "js": "document.querySelector('#kh-icon').click(); 1"})
    print("  --   a small window, unlocked:", "its icon says so" if shows("little", locked="false") else "its icon stays locked", names(active=True))


def main():
    global own
    a = None
    folder = work / "ext"
    folder.mkdir()
    for name, body in FILES.items():
        (folder / name).write_text(body)
    program = work / "host.py"
    program.write_text(HOST_SCRIPT)
    program.chmod(0o755)
    hosts = Path(sv.SUPPORT) / "NativeMessagingHosts"
    try:
        sv.setup(agents=True)
        hosts.mkdir(parents=True, exist_ok=True)
        # Which extension may speak to it is known once it is in: any may
        # here, in a world of its own.
        ident = None
        sv.launch()
        sv.cmd({"do": "ext-answer", "answer": "yes"})
        sv.cmd({"do": "ext-folder", "path": str(folder), "yes": True})
        find = lambda: next((x for x in sv.cmd({"do": "extensions"})["extensions"] if x["name"] == "Keyholder" and x["loaded"]), None)
        t.ok("Keyholder loads", until(lambda: find() is not None, 20))
        ident = find()["id"]
        (hosts / f"{HOST}.json").write_text(json.dumps({
            "name": HOST, "description": "probe", "path": str(program), "type": "stdio",
            "allowed_origins": [f"chrome-extension://{ident}/"]}))
        # Its worker again, now that its app is there.
        sv.cmd({"do": "ext-enable", "id": ident, "on": False})
        time.sleep(0.5)
        sv.cmd({"do": "ext-enable", "id": ident, "on": True})
        until(lambda: find() is not None, 20)
        own = sv.cmd({"do": "ext-page", "id": ident, "path": "own.html"})["id"]
        until(lambda: sv.ev(own, "typeof chrome !== 'undefined' && !!chrome.tabs"), 10)

        # ---- an ordinary tab, for comparison
        mine = sv.sp("open", url=f"{BASE}?mine")["resultID"]
        sv.cmd({"do": "select", "id": mine})
        until(lambda: seen("mine").get("locked") == "true", 8)
        sv.ev(mine, "document.querySelector('#kh-icon').click(); 1")
        t.ok("an ordinary tab: unlocked, its icon says so", shows("mine", locked="false"), seen("mine"))
        lock()
        t.ok("and locked again", shows("mine", locked="true"), seen("mine"))
        rows = names()
        t.ok("your tabs are the ones listed", sorted(rows) == sorted(["Keyholder", "mine"] + [r for r in rows if r not in ("Keyholder", "mine")]), rows)

        a = connect()
        (part_taken if PART == "taken" else part_early)(a, rows)
    finally:
        film.on = False
        if a:
            a.close()
        sv.finish()
        shutil.rmtree(work, ignore_errors=True)
    t.done()
    sys.exit(1 if t.failed else 0)


def both():
    runs = [subprocess.Popen([sys.executable, __file__, "--part", part],
                             stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True) for part in PARTS]
    said = [run.communicate()[0] for run in runs]
    print("\n".join(f"{part}:\n{out}" for part, out in zip(PARTS, said)))
    sys.exit(1 if any(run.returncode for run in runs) else 0)


if __name__ == "__main__":
    main() if PART else both()
