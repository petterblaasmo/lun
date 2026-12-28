#!/usr/bin/env python3
"""A whole site muted from its card (MutedSites.swift), in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/mute_a_site.py`. It uses the
split suite's harness: started hidden, no window made or shown, everything
removed afterwards. `--app PATH` runs another build. The rules themselves
are TabSoundTests'; here is what a real page meets.

NOTHING HERE MAY BE HEARD: the only sound is a file of silence, every sample
zero, made here.

Two sites on this Mac, 127.0.0.1 and localhost. Every page's first script
asks the server for /held and waits for it, and the server answers only once
it has asked the app about that page's tab: what the app had told WebKit
before the page could play anything ("view" is WebKit's own answer).
"""
import io
import json
import subprocess
import sys
import time
import wave
from http.server import BaseHTTPRequestHandler
from pathlib import Path
from urllib.parse import parse_qs, quote, urlparse

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("mute-a-site")
if "--app" in sys.argv:
    sv.APP = str(Path(sys.argv[sys.argv.index("--app") + 1]).resolve())

HERE = "127.0.0.1"
A = sv.BASE
B = A.replace(HERE, "localhost")
_file = io.BytesIO()
with wave.open(_file, "wb") as _w:
    _w.setnchannels(1); _w.setsampwidth(2); _w.setframerate(8000)
    _w.writeframes(bytes(8000 * 2 * 30))
SILENCE = _file.getvalue()
# A page's address → what the app said of its tab before its first play.
HELD = {}

PAGE = """<!doctype html><meta charset=utf-8><title>%s</title>
<script>
var held = new XMLHttpRequest();
held.open('GET', '/held?page=' + encodeURIComponent(location.href), false);
held.send();
</script>
<style>button { display: block; width: 300px; height: 90px }</style>
<audio id=a src=/silence.wav autoplay loop></audio>
<button id=blank onclick="var w = window.open(''); w.document.write('<audio src=%s/silence.wav autoplay loop></audio>'); w.document.close()">blank</button>
<button id=there onclick="window.open(this.dataset.url)">there</button>"""


class H(BaseHTTPRequestHandler):
    def do_GET(self):
        at = urlparse(self.path)
        if at.path == "/held":
            page = parse_qs(at.query)["page"][0]
            HELD[page] = said_of(page)
            return self.say(b"", "text/plain")
        if at.path == "/to":
            self.send_response(302)
            self.send_header("Location", parse_qs(at.query)["url"][0])
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        if at.path == "/silence.wav":
            return self.sound()
        self.say((PAGE % (at.path.strip("/"), A)).encode(), "text/html")

    def say(self, body, kind):
        self.send_response(200)
        self.send_header("Content-Type", kind)
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def sound(self):
        first, _, last = self.headers.get("Range", "bytes=0-")[6:].partition("-")
        start, end = int(first or 0), min(int(last or len(SILENCE)), len(SILENCE) - 1)
        self.send_response(206)
        self.send_header("Content-Type", "audio/wav")
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Range", f"bytes {start}-{end}/{len(SILENCE)}")
        self.send_header("Content-Length", str(end + 1 - start))
        self.end_headers()
        try:
            self.wfile.write(SILENCE[start:end + 1])
        except (BrokenPipeError, ConnectionResetError):
            pass

    def log_message(self, *args):
        pass


sv.srv.RequestHandlerClass = H


def look(**which): return sv.cmd({"do": "mute", "act": "look", **which})
def press(id): return sv.cmd({"do": "mute", "act": "press", "id": id})
def site(id, on): return sv.cmd({"do": "mute", "act": "site", "on": on, "id": id})
def tabs(): return sv.cmd({"do": "tabs"})["tabs"]
def noisy(id): return any(x["noisy"] for x in tabs() if x["id"] == id)
def select(id): sv.cmd({"do": "select", "id": id}); time.sleep(0.5)
def player(): return sv.cmd({"do": "player"})["tab"]


def said_of(page):
    """The page is held at its first script: its tab, or the peek or the
    small window its address says it is in."""
    try:
        where = parse_qs(urlparse(page).query).get("in")
        if where:
            return look(**{where[0]: True})
        end = time.time() + 3
        while time.time() < end:
            found = [x["id"] for x in tabs() if x["url"] == page]
            if found:
                return look(id=found[-1])
            time.sleep(0.05)
        return {"no tab on": page}
    except Exception as error:  # the page must be let go of all the same
        return {"error": str(error)}


def until(check, within=10):
    end = time.time() + within
    while time.time() < end:
        got = check()
        if got:
            return got
        time.sleep(0.1)
    return False


def held(page):
    """What the app said while `page` was held; asked for once."""
    until(lambda: page in HELD)
    return HELD.pop(page, {"never came": page})


def opened(url, private=False):
    """A new tab on it, in front, and what was said of it. The
    private one is a tab of the bench's own, which no launch keeps."""
    id = sv.cmd({"do": "open", "url": url, "private": True})["id"] if private else sv.sp("open", url=url)["resultID"]
    select(id)
    return id, held(url)


def link(id, url, lands=None):
    """Followed from the page the tab is on."""
    sv.ev(id, f"location.href = {json.dumps(url)}; 1")
    return held(lands or url)


def popup(id, button, url=None):
    """The tab a click on the page opens."""
    before = {x["id"] for x in tabs()}
    if url:
        sv.ev(id, f"document.getElementById('{button}').dataset.url = {json.dumps(url)}; 1")
    sv.cmd({"do": "tap", "id": id, "selector": f"#{button}"})
    new = until(lambda: [x["id"] for x in tabs() if x["id"] not in before])
    return new[0] if new else None


def heard(said): return said.get("view") is False and said.get("muted") is False
def silent(said): return said.get("view") is True and said.get("muted") is True and said.get("hand") is False
def by_hand(said): return said.get("view") is True and said.get("hand") is True


def pages(t):
    sv.setup(**{"media.sound": True, "sidebar": True, "sidebar.player": True, "float.leave": False})
    sv.launch()
    b, said = opened(f"{A}/second")
    t.ok("a site is heard", heard(said), said)
    a, said = opened(f"{A}/first")
    t.ok("and plays at once", until(lambda: noisy(a)) and heard(look(id=a)), look(id=a))

    said = site(a, False)
    t.ok("muted from its card: silent at once", silent(said) and said.get("sites") == [HERE], said)
    t.ok("its speaker says why", "This site is muted" in said.get("says", ""), said)
    t.ok("every other tab on it too", silent(look(id=b)), look(id=b))
    t.ok("it plays on, unheard", noisy(a))
    select(b)
    t.ok("in the sidebar's player like one muted by hand", until(lambda: player() == a), player())
    select(a)

    said = link(a, f"{A}/next")
    t.ok("a link on the site: silent before its first play", silent(said), said)
    said = link(a, f"{B}/away")
    t.ok("on to another site: heard from its first play", heard(said), said)
    t.ok("and still", until(lambda: noisy(a)) and heard(look(id=a)), look(id=a))
    said = link(a, f"{A}/again")
    t.ok("back by a link: silent before its first play", silent(said), said)
    said = link(a, f"{B}/away2")
    sv.ev(a, "history.back(); 1")
    until(lambda: sv.ev(a, "location.href") == f"{A}/again")
    t.ok("Back: silent", heard(said) and silent(look(id=a)), (said, look(id=a)))
    sv.ev(a, "history.forward(); 1")
    until(lambda: sv.ev(a, "location.href") == f"{B}/away2")
    t.ok("Forward: heard", until(lambda: heard(look(id=a))), look(id=a))
    HELD.clear()

    said = link(a, f"{B}/to?url={quote(f'{A}/moved', safe='')}", f"{A}/moved")
    t.ok("sent there by another site: silent before its first play", silent(said), said)
    said = link(a, f"{A}/to?url={quote(f'{B}/moved', safe='')}", f"{B}/moved")
    t.ok("sent on from it: heard", heard(said), said)

    # The speaker.
    said = press(b)
    t.ok("its speaker pressed: that tab is heard", heard(said) and said.get("sites") == [HERE], said)
    said = link(b, f"{A}/article")
    t.ok("and at the next link on the site", heard(said), said)
    said = press(b)
    t.ok("pressed again: silent, and not by hand", silent(said), said)
    said = press(a)
    t.ok("muted by hand on the other site", by_hand(said) and not said.get("site"), said)
    said = link(a, f"{A}/hand")
    t.ok("by hand still on the muted one", by_hand(said), said)
    said = link(a, f"{B}/hand")
    t.ok("and after it", by_hand(said) and not said.get("site"), said)
    press(a)

    # What a page opens.
    new = popup(a, "there", f"{A}/popup")
    said = held(f"{A}/popup")
    t.ok("a window opened on the site: silent before its first play", new and silent(said), (new, said))
    new = popup(new, "blank") if new else None
    t.ok("a blank one it writes into: silent", new and until(lambda: silent(look(id=new))), new and look(id=new))
    select(b)
    new = popup(b, "there", f"{B}/popup")
    said = held(f"{B}/popup")
    t.ok("one it opens on another site: heard", new and heard(said), (new, said))

    # Out of the row, and private.
    select(b)
    sv.cmd({"do": "peek", "url": f"{A}/peek?in=peek"})
    said = held(f"{A}/peek?in=peek")
    t.ok("a peek: silent before its first play", silent(said), said)
    sv.cmd({"do": "peek", "url": "close"})
    sv.cmd({"do": "little", "what": f"{A}/little?in=little"})
    said = held(f"{A}/little?in=little")
    t.ok("a small window: silent before its first play", silent(said), said)
    sv.cmd({"do": "little", "what": "close"})
    p, said = opened(f"{A}/private", private=True)
    t.ok("a private tab: silent before its first play", silent(said), said)
    link(p, f"{B}/private")
    said = site(p, False)
    t.ok("and it writes nothing down", heard(said) and said.get("sites") == [HERE], said)
    sv.cmd({"do": "close", "id": p})
    return a, b


def again(t, a, b):
    """The next launch: a tab let be heard is as silent as its site, one
    muted by hand is that, and neither is taken for the other."""
    press(a)
    press(b)
    c, _ = opened(f"{B}/front")
    time.sleep(1.5)  # the session saved
    kept = {x["url"]: x.get("muted") for x in sv.session()["tabs"]}
    t.ok("only the tab muted by hand is kept so", kept.get(f"{B}/hand") is True
         and not any(m for url, m in kept.items() if url != f"{B}/hand"), kept)
    sv.quit()
    HELD.clear()
    sv.launch()
    ids = {x["url"]: x["id"] for x in tabs()}
    a, b, c = (ids.get(url) for url in (f"{B}/hand", f"{A}/article", f"{B}/front"))
    t.ok("the tabs are back", a and b and c, ids)
    if not (a and b and c):
        return
    said = look(id=b)
    t.ok("one not opened since says its site is muted",
         said.get("muted") and said.get("hand") is False and "This site is muted" in said.get("says", ""), said)
    HELD.clear()
    select(b)
    said = held(f"{A}/article")
    t.ok("opened: silent before its first play", silent(said), said)
    t.ok("the other site is heard", not look(id=c)["muted"], look(id=c))

    said = site(b, True)
    t.ok("the switch on again: heard at once", heard(said) and said.get("sites") == [], said)
    t.ok("but not the tab muted by hand", look(id=a).get("hand") and look(id=a)["muted"], look(id=a))
    said = link(b, f"{A}/last")
    t.ok("and at the next page", heard(said), said)
    left = subprocess.run(["defaults", "read", sv.SUITE, "sites.muted"], capture_output=True, text=True)
    t.ok("nothing is left written down", left.returncode != 0, left.stdout)


def main():
    t = sv.T()
    try:
        again(t, *pages(t))
    finally:
        t.done()
        sv.finish()
    return 1 if t.failed else 0


if __name__ == "__main__":
    if sys.platform != "darwin":
        sys.exit("Tests/mute_a_site.py requires macOS and a built Lun.app")
    sys.exit(main())
