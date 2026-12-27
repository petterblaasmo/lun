#!/usr/bin/env python3
"""`set URL of tab …` on real pages (Scripting.swift), in a hidden probe.

Build first (`./build.sh debug`), then `python3 Tests/script_sets_url.py`, or
with `--app <a built Lun.app>`. It uses the split suite's harness: started
hidden in a world of its own, driven through ./bench's socket, no window
shown or brought forward, everything removed afterwards.

The Apple event a script's `set` becomes is made inside the probe and handed
to its own handler (BenchScript.swift): the dictionary in the app finds the
tab and answers as it would a script. No event is sent, so macOS asks nobody
for permission, and the Lun someone is using never hears of it. Never
osascript here, which would do both.

- a tab in front and one behind go to an http address, with the page before
  one step Back, and nothing comes to the front;
- words typed and not sent are still there after Back;
- a focus app's round trip: the site away, and back again;
- javascript:, file:, data:, about:, Lun's own pages and an extension's are
  refused with an error, the tab and its history as they were;
- a private tab is not in the list, and the numbers pass it over; a bench
  tab is refused;
- a sleeping tab and a sleeping pin wake there with their history, name and
  place, and Back from an address that never answered brings the page back;
- with Same tabs in every window on, the page goes once, whichever window
  the script names it in.
"""
import socket
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("script-sets-url")
if "--app" in sys.argv:
    sv.APP = str(Path(sys.argv[sys.argv.index("--app") + 1]).resolve())
ONLY_WEB = "The URL of a tab can only be set to an http or https address."
DENIED = -10006  # errAEWriteDenied
asked = []


class Pages(BaseHTTPRequestHandler):
    def do_GET(self):
        asked.append(self.path)
        name = self.path.split("?")[0].strip("/")
        body = f"""<!doctype html><meta charset=utf-8><title>{name}</title><p>{name}</p>
            <textarea></textarea><div contenteditable style='min-height:20px'></div>""".encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a): pass


server = ThreadingHTTPServer(("127.0.0.1", 0), Pages)
threading.Thread(target=server.serve_forever, daemon=True).start()
SITE = f"http://127.0.0.1:{server.server_port}"
# Another site to WebKit, as a focus app's page is: another process.
FOCUS = f"http://localhost:{server.server_port}/focus?redirect_url=http%253A%252F%252F127.0.0.1%252Fone&snooze=600"
with socket.socket() as free:
    free.bind(("127.0.0.1", 0))
    NOWHERE = f"http://127.0.0.1:{free.getsockname()[1]}/nobody"


def script(window=1, **f): return sv.cmd({"do": "applescript", "window": window, **f})
def tabs(window=1): return script()["windows"][window - 1]["tabs"]
def number(url, window=1): return tabs(window).index(url) + 1
def state(window=1): return sv.cmd({"do": "split", "action": "state", "window": window})
def row(id, window=1): return next(x for x in state(window)["tabs"] if x["id"] == id)
def js(id, code, window=1): return sv.cmd({"do": "eval", "id": id, "js": code, "window": window}).get("value")
def told(answer): return (answer["number"], answer["words"])


def until(done, within=10):
    end = time.time() + within
    while time.time() < end:
        try:
            if done(): return True
        except (RuntimeError, ValueError, StopIteration):
            pass
        time.sleep(0.2)
    return False


def page(url, **f):
    id = sv.sp("open", url=url, **f)["resultID"]
    until(lambda: js(id, "document.readyState") == "complete" and js(id, "location.href") == url)
    return id


def there(id, url, window=1):
    return until(lambda: js(id, "location.href", window) == url and js(id, "document.readyState", window) == "complete")


def write(id, field, words):
    js(id, f"document.querySelector('{field}').focus(); true")
    sv.cmd({"do": "key", "id": id, "text": words})


def written(id):
    return js(id, "[document.querySelector('textarea').value, document.querySelector('[contenteditable]').textContent].join('|')")


def sends(t):
    one, two, front = page(f"{SITE}/one"), page(f"{SITE}/two"), page(f"{SITE}/front")
    order = [x["id"] for x in state()["tabs"]]
    t.ok("a script reads the row", tabs()[-3:] == [f"{SITE}/{n}" for n in ("one", "two", "front")], tabs())

    # Behind, with words typed in it.
    write(one, "textarea", "half a reply")
    write(one, "[contenteditable]", "and a note")
    t.ok("typed in, by keys", written(one) == "half a reply|and a note", written(one))
    n = number(f"{SITE}/one")
    answer = script(set=FOCUS, tab=n)
    t.ok("behind: done, no error", told(answer) == (0, ""), answer)
    t.ok("behind: the tab is there", there(one, FOCUS), js(one, "location.href"))
    after = script(tab=n)
    t.ok("behind: a script reads the new address", after["windows"][0]["tabs"][n - 1] == FOCUS, after)
    t.ok("behind: the page before it is one step Back", after["behind"][:1] == [f"{SITE}/one"], after)
    st = state()
    t.ok("behind: nothing came to the front", st["activeID"] == front, st["activeID"])
    t.ok("behind: the row as it was", [x["id"] for x in st["tabs"]] == order, st["tabs"])
    script(back=True, tab=n)
    t.ok("Back brings the page back", there(one, f"{SITE}/one"))
    t.ok("Back: what was typed is still there", until(lambda: written(one) == "half a reply|and a note", 4), written(one))

    # The one in front.
    n = number(f"{SITE}/front")
    write(front, "textarea", "in front")
    answer = script(set=FOCUS, tab=n)
    t.ok("in front: done", told(answer) == (0, "") and there(front, FOCUS), answer)
    t.ok("in front: still in front", state()["activeID"] == front)
    script(back=True, tab=n)
    t.ok("in front: Back, and what was typed", there(front, f"{SITE}/front") and until(lambda: written(front) == "in front|", 4), written(front))

    # A focus app's round trip.
    n = number(f"{SITE}/two")
    t.ok("away", told(script(set=FOCUS, tab=n)) == (0, "") and there(two, FOCUS))
    t.ok("and back again", told(script(set=f"{SITE}/two", tab=n)) == (0, "") and there(two, f"{SITE}/two"))
    return n, two


def refusals(t, n, two):
    before = (js(two, "location.href"), script(tab=n)["behind"])
    for text in ["javascript:document.title='run'", "file:///etc/hosts", "data:text/html,hi", "about:blank", "lun://settings",
                 "search://settings", "chrome-extension://abcdefgh/page.html", "ftp://127.0.0.1/", "https://", "example.com", ""]:
        answer = script(set=text, tab=n, wait=0.4)
        t.ok(f"refused: {text or 'nothing'}", told(answer) == (DENIED, ONLY_WEB), told(answer))
        t.ok("  the tab and its history as they were", (js(two, "location.href"), answer["behind"]) == before, answer)
    t.ok("nothing ran in the page", js(two, "document.title") == "two", js(two, "document.title"))
    count = len(tabs())
    answer = script(set=FOCUS, tab=count + 1)
    t.ok("a tab that isn't there is AppleScript's own error", answer["number"] == -1719, told(answer))

    # Private: between two others, and in nobody's count.
    listed = tabs()
    sv.sp("private")
    secret = state()["activeID"]
    js(secret, f"location.href = '{SITE}/private'; true")
    there(secret, f"{SITE}/private")
    # What a private tab opens goes to a private window (#352).
    sv.sp("open", url=f"{SITE}/secret")
    t.ok("a private window beside it", until(lambda: [x["url"] for x in state(2)["tabs"]] == [f"{SITE}/secret"]))
    said = script(2, set=FOCUS, tab=1, wait=0.5)
    t.ok("a private window has no tab to a script", (said["number"], said["windows"][1]["tabs"], said["windows"][1]["current"]) == (-1719, [], None), said)
    t.ok("  and its page stays", state(2)["tabs"][0]["url"] == f"{SITE}/secret", state(2)["tabs"])
    sv.cmd({"do": "windows", "action": "close", "n": 2})
    time.sleep(1)
    sv.sp("select", id=two)
    page(f"{SITE}/last", atEnd=True)
    private = f"{SITE}/private"
    order = [x["url"] for x in state()["tabs"]]
    t.ok("a private tab between two others", 0 < order.index(private) < len(order) - 1, order)
    now = tabs()
    t.ok("a private tab isn't in the list", private not in now and len(now) == len(listed) + 1, now)
    t.ok("nor its title", "private" not in script()["windows"][0]["names"])
    for i in range(1, len(now) + 1): script(set=now[i - 1], tab=i)
    time.sleep(1)
    t.ok("every tab a script can count sent, the private one stays", js(secret, "location.href") == private, js(secret, "location.href"))
    sv.sp("close", id=secret)

    bench = sv.cmd({"do": "open", "url": f"{SITE}/bench"})["id"]
    there(bench, f"{SITE}/bench")
    answer = script(set=FOCUS, tab=number(f"{SITE}/bench"), wait=0.5)
    t.ok("a test's or an agent's tab is refused", answer["number"] == DENIED and "agent" in answer["words"], told(answer))
    t.ok("  and stays", js(bench, "location.href") == f"{SITE}/bench")
    sv.cmd({"do": "close", "id": bench})


def asleep(t):
    first = page(f"{SITE}/first")
    js(first, f"location.href = '{SITE}/deep'; true")
    there(first, f"{SITE}/deep")
    js(first, "sessionStorage.setItem('step', 'three'); true")
    sv.sp("name", id=first, name="Kept")
    front = page(f"{SITE}/ahead")
    sv.sp("sleep", id=first)
    t.ok("asleep", until(lambda: row(first)["asleep"]), row(first))
    order = [x["id"] for x in state()["tabs"]]
    del asked[:]
    n = number(f"{SITE}/deep")
    answer = script(set=FOCUS, tab=n)
    t.ok("asleep: done", told(answer) == (0, ""), answer)
    t.ok("asleep: awake there", there(first, FOCUS) and not row(first)["asleep"], row(first))
    t.ok("asleep: the page it slept on isn't asked for", "/deep" not in asked, asked)
    behind = script(tab=n)["behind"]
    t.ok("asleep: its history behind it", behind == [f"{SITE}/deep", f"{SITE}/first"], behind)
    st = state()
    t.ok("asleep: its name, its place, and nothing to the front",
         row(first)["name"] == "Kept" and [x["id"] for x in st["tabs"]] == order and st["activeID"] == front, row(first))
    script(back=True, tab=n)
    t.ok("asleep: Back wakes the page it slept on", there(first, f"{SITE}/deep"))
    t.ok("asleep: with what it had kept", js(first, "sessionStorage.getItem('step')") == "three")

    # Sent where nobody answers.
    sv.sp("sleep", id=first)
    until(lambda: row(first)["asleep"])
    script(set=NOWHERE, tab=n)
    failed = lambda: next(x for x in sv.cmd({"do": "tabs"})["tabs"] if x["id"] == first)
    t.ok("nobody there: it says so", until(lambda: failed()["failure"] != ""), failed())
    script(back=True, tab=n)
    t.ok("nobody there: Back brings the page it slept on", there(first, f"{SITE}/deep"), failed())

    # A pin, asleep as Put to Sleep leaves it.
    pin = page(f"{SITE}/pinned")
    sv.cmd({"do": "pin", "id": pin})
    sv.sp("select", id=front)
    sv.cmd({"do": "sleep", "id": pin, "hand": True})
    slept = until(lambda: row(pin)["asleep"], 4)
    t.ok("a pin asleep", slept, row(pin))
    script(set=FOCUS, tab=number(f"{SITE}/pinned"))
    t.ok("a pin goes there, and stays a pin", there(pin, FOCUS) and pin in state()["pins"], state()["pins"])
    script(back=True, tab=number(FOCUS))
    t.ok("a pin: Back to its page", there(pin, f"{SITE}/pinned"))


def windows(t):
    sv.cmd({"do": "windows", "action": "new"})
    time.sleep(1.5)
    sv.cmd({"do": "settings", "set": "tabs.mirror", "value": True})
    both = sv.sp("open", url=f"{SITE}/both")["resultID"]
    there(both, f"{SITE}/both")
    write(both, "textarea", "in window one")
    t.ok("every window lists it", until(lambda: f"{SITE}/both" in tabs(2)), tabs(2))
    n = number(f"{SITE}/both", 2)
    twin = state(2)["tabs"][[x["url"] for x in state(2)["tabs"]].index(f"{SITE}/both")]["id"]
    t.ok("live in window 1, asleep in window 2", row(both)["built"] and not row(twin, 2)["built"], row(twin, 2))
    del asked[:]
    answer = script(2, set=FOCUS, tab=n)
    t.ok("named in window 2: done", told(answer) == (0, ""), answer)
    t.ok("the page in window 1 goes", there(both, FOCUS), js(both, "location.href"))
    t.ok("loaded once", len([p for p in asked if p.startswith("/focus")]) == 1, asked)
    t.ok("no copy in window 2", not row(twin, 2)["built"], row(twin, 2))
    t.ok("a script reads the same address in both", until(lambda: FOCUS in tabs(1) and tabs(2)[n - 1] == FOCUS), (tabs(1), tabs(2)))
    script(1, back=True, tab=number(FOCUS))
    t.ok("Back in window 1, with what was typed", there(both, f"{SITE}/both") and until(lambda: written(both) == "in window one|", 4), written(both))


def main():
    t = sv.T()
    try:
        # Splits and links to other spaces have no part in it.
        sv.setup(spaces=True)
        sv.launch()
        refusals(t, *sends(t))
        asleep(t)
        windows(t)
        dialogs = sv.cmd({"do": "agree"})["dialogs"]
        t.ok("nobody was asked anything", dialogs == [], dialogs)
    finally:
        t.done()
        sv.finish()
    return 1 if t.failed else 0


if __name__ == "__main__":
    sys.exit(main())
