#!/usr/bin/env python3
"""An icon a page changes after loading stays with its own account (#1395,
upstream #2211 and #1533), in a hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/live_icon_own_tab.py`.
It uses the split suite's harness: started hidden in a world of its own,
everything removed afterwards.

Gmail draws its unread count into its icon, and every profile's Gmail is the
same address. Here a local mailbox declares a green logo and swaps it a
moment after loading for what its account has: the account is a cookie, or
the /u/N in the path. Two profiles, a space signed in on its own, two
accounts in two tabs, a private tab, and an ordinary site beside them; live,
asleep, after a relaunch and after waking. Every icon a tab wears on the way
is looked at, not only the last.
"""
import hashlib
import json
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402
from arc_icons import png  # noqa: E402

sv.use("live-icon-own-tab")

COLOURS = {"logo": (40, 190, 70), "red": (225, 30, 40), "orange": (250, 150, 20), "blue": (40, 70, 225),
           "purple": (150, 30, 190), "cyan": (20, 200, 220), "brown": (110, 65, 20), "grey": (128, 128, 128), "white": (250, 250, 250)}
# What each account's mailbox draws now; "logo" for nothing unread.
counts = {"home": "red", "work": "blue", "apart": "cyan", "second": "orange", "private": "brown"}
hits = []

MAIL = """<!doctype html><title>Inbox</title><link rel=icon href='/icon/logo.png'><p>inbox
<script>
var at = '/icon/logo.png';
function look() {
  fetch('/count?' + location.pathname).then(r => r.text()).then(function (now) {
    if (now !== at) { at = now; var old = document.querySelector('link[rel=icon]'); old.remove();
      var l = document.createElement('link'); l.rel = 'icon'; l.href = now; document.head.appendChild(l); }
    setTimeout(look, 300);
  });
}
setTimeout(look, 400);
</script>"""


class Mail(BaseHTTPRequestHandler):
    def who(self, path):
        if "/u/1" in path: return "second"
        for part in (self.headers.get("Cookie") or "").split(";"):
            name, _, value = part.strip().partition("=")
            if name == "who": return value
        return "nobody"

    def do_GET(self):
        path, _, query = self.path.partition("?")
        hits.append(path)
        if path.startswith("/icon/") and path[6:-4] in COLOURS:
            self.reply(png(COLOURS[path[6:-4]], side=32), "image/png")
        elif path == "/count":
            self.reply(f"/icon/{counts.get(self.who(query), 'logo')}.png".encode(), "text/plain")
        elif path == "/login":
            self.reply(b"<!doctype html><title>login</title><link rel=icon href='/icon/logo.png'><p>in", "text/html",
                       {"Set-Cookie": f"who={query}; Path=/; Max-Age=86400"})
        elif path.startswith("/mail/"):
            self.reply(MAIL.encode(), "text/html")
        elif path in ("/plain", "/plain/more"):
            self.reply(b"<!doctype html><title>plain</title><link rel=icon href='/icon/grey.png'>"
                       b"<link rel=icon href='/icon/white.png' media='(prefers-color-scheme: dark)'><p>plain", "text/html")
        elif path == "/plain/none":
            self.reply(b"<!doctype html><title>none</title><p>none", "text/html")
        else:
            self.send_response(404)
            self.end_headers()

    def reply(self, body, kind, extra={}):
        self.send_response(200)
        for name, value in {"Content-Type": kind, "Content-Length": str(len(body)), "Cache-Control": "no-store", **extra}.items():
            self.send_header(name, value)
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a): pass


def serve():
    srv = ThreadingHTTPServer(("127.0.0.1", 0), Mail)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    return srv, f"http://127.0.0.1:{srv.server_port}"


def name(colour):
    """The nearest of COLOURS to an averaged colour; "" for a letter."""
    if len(colour) != 6: return ""
    rgb = [int(colour[i:i + 2], 16) for i in (0, 2, 4)]
    return min(COLOURS, key=lambda n: sum((a - b) ** 2 for a, b in zip(rgb, COLOURS[n])))


def at(window=None): return {"window": window} if window else {}
def tabs(window=None): return sv.cmd({"do": "tabs", **at(window)}).get("tabs", [])
def icon(id, window=None): return name(next((x.get("icon", "") for x in tabs(window) if x["id"] == id), ""))
def asleep(id, window=None): return next((x["asleep"] for x in tabs(window) if x["id"] == id), None)
def open_in(url, window=None, wait=0.7):
    id = sv.cmd({"do": "split", "action": "open", "url": url, **at(window)})["resultID"]
    time.sleep(wait)
    return id
def found(url, window=None): return next((x["id"] for x in tabs(window) if x["url"] == url), None)
def select(id, window=None): sv.cmd({"do": "select", "id": id, **at(window)})
def sleep(id, window=None): return sv.cmd({"do": "sleep", "id": id, "hand": True, **at(window)})
def window_of(profile):
    said = sv.cmd({"do": "windows"})["windows"]
    return next(n for n, one in enumerate(said, 1) if one["profile"] == profile)


def watch(id, window=None, seconds=3.0, until=None):
    """Every icon the tab wore, in order, for a while or until one comes."""
    seen, end = [], time.time() + seconds
    while time.time() < end:
        now = icon(id, window)
        if not seen or seen[-1] != now: seen.append(now)
        if until and now == until: break
        time.sleep(0.05)
    return seen


def index(site):
    try: return json.loads(Path(f"{sv.SUPPORT}/icons/pages.json").read_text()).get(site, {})
    except (OSError, ValueError): return {}
def ident(url): return hashlib.sha256(url.encode()).hexdigest()[:32]


def main():
    srv, base = serve()
    inbox, second = base + "/mail/u/0/", base + "/mail/u/1/"
    t = sv.T()
    look = sys.argv[1] if len(sys.argv) > 1 else "light"
    try:
        sv.setup(sidebar=True, spaces=True)
        sv.subprocess.run(["defaults", "write", sv.SUITE, "look", "-string", look])
        sv.launch()

        print(f"— {look}: two profiles, the same mailbox pinned in each")
        open_in(base + "/login?home")
        home = open_in(inbox)
        t.ok("Personal's wears its own count", watch(home, seconds=12, until="red")[-1] == "red", icon(home))
        sv.cmd({"do": "profile", "action": "new", "name": "Work"}); time.sleep(0.5)
        sv.cmd({"do": "profile", "action": "window", "name": "Work"}); time.sleep(1.2)
        n = window_of("Work")
        open_in(base + "/login?work", window=n)
        work = open_in(inbox, window=n, wait=0)
        seen = watch(work, n, seconds=12, until="blue")
        t.ok("Work's wears its own count, and never Personal's on the way", seen[-1] == "blue" and "red" not in seen, seen)
        t.ok("Personal's keeps its own", icon(home) == "red", icon(home))
        for id, window in ((home, None), (work, n)):
            sv.cmd({"do": "pin", "id": id, **at(window)})

        print(f"— {look}: a space signed in on its own account, and a second account in a tab")
        two = open_in(second, wait=0)
        seen = watch(two, seconds=12, until="orange")
        t.ok("/u/1 wears its own count, and never /u/0's on the way", seen[-1] == "orange" and "red" not in seen, seen)
        sv.cmd({"do": "pin", "id": two})
        me = window_of("Personal")
        rest = open_in(f"{sv.BASE}/rest", me); select(rest, me)
        sv.cmd({"do": "space", "action": "new", "name": "Apart", "fresh": True, **at(me)}); time.sleep(0.6)
        said = sv.cmd({"do": "space", "action": "go", "index": 2, **at(me)}); time.sleep(0.6)
        t.ok("a space with a sign-in store of its own is on screen",
             sv.cmd({"do": "space", **at(me)})["current"] == "Apart" and said["spaces"][1]["own"], said["spaces"])
        open_in(base + "/login?apart", me)
        apart = open_in(inbox, me, wait=0)
        seen = watch(apart, me, seconds=12, until="cyan")
        t.ok("the space's own account wears its own count, and no other's on the way",
             seen[-1] == "cyan" and not {"red", "blue", "orange"} & set(seen), seen)
        sv.cmd({"do": "pin", "id": apart, **at(me)})
        rest3 = open_in(f"{sv.BASE}/rest3", me); select(rest3, me)
        sleep(apart, me)
        rest2 = sv.cmd({"do": "split", "action": "open", "url": f"{sv.BASE}/rest2", "window": n})["resultID"]; time.sleep(0.7)
        select(rest2, n)
        sv.cmd({"do": "space", "action": "go", "index": 1, **at(me)}); time.sleep(0.6)
        select(rest, me)

        print(f"— {look}: what is on disk")
        time.sleep(1.5)
        kept = index(base[7:]).get("/mail/u/0/", {})
        t.ok("what stands for the page is the site's own icon, no account's",
             {kept.get("light"), kept.get("dark")} - {None} == {ident(base + "/icon/logo.png")}, kept)

        print(f"— {look}: after a relaunch, every pin asleep")
        for id in (home, two): sleep(id, me)
        sleep(work, n)
        sv.cmd({"do": "split", "action": "save", **at(me)}); sv.cmd({"do": "split", "action": "save", "window": n})
        sv.quit(); sv.launch()
        n, me = window_of("Work"), window_of("Personal")
        home, two, work = found(inbox, me), found(second, me), found(inbox, n)
        t.ok("the pins came back asleep", asleep(home, me) and asleep(two, me) and asleep(work, n))
        got = [icon(home, me), icon(two, me), icon(work, n)]
        t.ok("each wears its own last count", got == ["red", "orange", "blue"], got)

        print(f"— {look}: one wakes and its count changes, the others asleep")
        counts["home"] = "purple"
        select(home, me)
        seen = watch(home, me, seconds=12, until="purple")
        t.ok("the one that woke wears its new count, and no other's on the way", seen[-1] == "purple" and set(seen) <= {"red", "purple"}, seen)
        time.sleep(1)
        got = [icon(two, me), icon(work, n)]
        t.ok("the ones asleep keep theirs", got == ["orange", "blue"], got)
        fresh = open_in(base + "/login?home", window=me)
        t.ok("a page of the site with no count wears the site's icon", watch(fresh, me, 5, "logo")[-1] == "logo", icon(fresh, me))

        print(f"— {look}: Work's wakes, then its mail is read while it sleeps")
        select(work, n)
        seen = watch(work, n, seconds=5)
        t.ok("woken, it wears its own all the way", seen == ["blue"], seen)
        sleep(work, n); select(rest2 if found(f"{sv.BASE}/rest2", n) is None else found(f"{sv.BASE}/rest2", n), n)
        sleep(work, n)
        counts["work"] = "logo"
        t.ok("asleep, its own last one", asleep(work, n) and icon(work, n) == "blue", icon(work, n))
        select(work, n)
        seen = watch(work, n, seconds=20, until="logo")
        t.ok("awake with nothing unread, the site's plain icon", seen[-1] == "logo", seen)

        print(f"— {look}: the space's pin")
        sv.cmd({"do": "select", "id": home, **at(me)})
        sv.cmd({"do": "space", "action": "go", "index": 2, **at(me)}); time.sleep(1)
        apart = found(inbox, me)
        t.ok("wears its own account's, asleep since the relaunch", asleep(apart, me) and icon(apart, me) == "cyan", icon(apart, me))
        sv.cmd({"do": "space", "action": "go", "index": 1, **at(me)}); time.sleep(0.6)

        print(f"— {look}: a private tab")
        lone, lonely = serve()
        # Each private tab signs in by itself: the same tab goes on to its mail.
        mine = sv.cmd({"do": "open", "url": lonely + "/login?private", "private": True, **at(me)})["id"]; time.sleep(1)
        sv.cmd({"do": "go", "id": mine, "url": lonely + "/mail/u/0/", **at(me)})
        t.ok("a private tab wears what its page drew", watch(mine, me, 12, "brown")[-1] == "brown", icon(mine, me))
        other = sv.cmd({"do": "open", "url": lonely + "/mail/u/0/", **at(me)})["id"]
        shy = sv.cmd({"do": "open", "url": lonely + "/mail/u/0/", "private": True, **at(me)})["id"]
        # Cookies go by host, not port: this one is signed in as Personal is.
        seen = watch(other, me, 12, "purple")
        t.ok("a tab beside it wears its own account's, never the private one's", seen[-1] == "purple" and "brown" not in seen, seen)
        seen = watch(shy, me, 2)
        t.ok("nor does another private tab, signed in to nothing", seen[-1] == "logo" and "brown" not in seen, seen)
        t.ok("nor is it on disk", not Path(f"{sv.SUPPORT}/icons/{ident(lonely + '/icon/brown.png')}.png").exists())
        lone.shutdown()

        print(f"— {look}: an ordinary site")
        site, ordinary = serve()
        want = "white" if look == "dark" else "grey"
        hits.clear()
        one = open_in(ordinary + "/plain", window=me)
        t.ok("its tab wears its icon", watch(one, me, 5, want)[-1] == want, icon(one, me))
        before = [h for h in hits if h.startswith("/icon/") or h == "/favicon.ico"]
        there = open_in(ordinary + "/plain", window=n, wait=0)
        more = open_in(ordinary + "/plain/none", window=n, wait=0)
        got = [icon(there, n), icon(more, n)]
        t.ok("another profile's tabs on it wear it at once", got == [want, want], got)
        time.sleep(2)
        asked = [h for h in hits if h.startswith("/icon/")]
        t.ok("its icon was asked for once, in both profiles together", len(before) == 1 and len(asked) == 1, (before, asked))
        if look == "light":
            sv.cmd({"do": "ui", "look": "dark", **at(me)})
            t.ok("gone dark, both wear the dark one", watch(one, me, 5, "white")[-1] == "white" and watch(there, n, 5, "white")[-1] == "white",
                 [icon(one, me), icon(there, n)])
        site.shutdown()
        print(f"      icon requests: {len(asked)} on the ordinary site")
    finally:
        t.done(); sv.finish(); srv.shutdown()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
