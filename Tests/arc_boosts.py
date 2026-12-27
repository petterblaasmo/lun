#!/usr/bin/env python3
"""Arc's Boosts come over, and are worn (ImportArcBoosts.swift).

Build first (`./build.sh debug`), then `python3 Tests/arc_boosts.py`. A
hidden probe in a world of its own. A made-up cache, a LevelDB in the shape
Arc's account leaves on the Mac, is written into the world's Import folder,
its Boosts for the local page served here, and brought in by the import's
own call (`import`, "boosts").

Checked: the page that is up wears the Boost at once, and one opened after;
what it hides is hidden, its script never runs, a pattern that is no site is
left; brought twice, nothing changes; a Boost of the person's own stays; a
cache that can't be read is said, and the bookmarks beside it still come.
`--shots DIR` keeps the page before and after.
"""
import json
import os
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("arc-boosts")
SHOTS = sys.argv[sys.argv.index("--shots") + 1] if "--shots" in sys.argv else None

PAGE = b"""<!doctype html><title>Fjord Notes</title>
<style>
  body { margin: 0; font: 16px/1.5 Helvetica, sans-serif; color: rgb(40, 40, 40); background: #fff; }
  header { padding: 14px 40px; background: rgb(240, 240, 240); font-weight: 600; }
  main { max-width: 620px; margin: 0 auto; padding: 36px 40px; }
  h1 { font-size: 34px; line-height: 1.15; margin: 0 0 14px; }
  #promo { margin: 0 0 22px; padding: 18px; background: rgb(255, 214, 10); border-radius: 8px; font-weight: 600; }
  a { color: rgb(0, 102, 204); }
</style>
<header>Fjord Notes</header>
<main>
  <div id=promo>Sign up for the newsletter and get 10% off your next ferry!</div>
  <h1 id=title>Three quiet harbours</h1>
  <p id=para>The boat leaves at seven, before the wind gets up. There is coffee on board, and room for a bicycle.</p>
  <p>Bring a jumper. <a href="#x">See the timetable</a> for the way back.</p>
</main>"""


class Page(BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(PAGE)))
        self.end_headers()
        self.wfile.write(PAGE)

    def log_message(self, *a):
        pass


server = ThreadingHTTPServer(("127.0.0.1", 0), Page)
threading.Thread(target=server.serve_forever, daemon=True).start()
URL = f"http://127.0.0.1:{server.server_port}/notes"
HOST = "127.0.0.1"


# MARK: - a LevelDB with one log, in Firestore's shape


def crc32c(data):
    crc = 0xFFFFFFFF
    for byte in data:
        crc ^= byte
        for _ in range(8):
            crc = crc >> 1 ^ (0x82F63B78 if crc & 1 else 0)
    crc ^= 0xFFFFFFFF
    return ((crc >> 15 | crc << 17) + 0xA282EAD8) & 0xFFFFFFFF


def varint(n):
    out = b""
    while n > 127:
        out += bytes([n & 127 | 128])
        n >>= 7
    return out + bytes([n])


def sized(data):
    return varint(len(data)) + data


def part(number, data):
    return varint(number << 3 | 2) + sized(data if isinstance(data, bytes) else data.encode())


def framed(record):
    """One record of a log, which has to fit in its first 32 KB here."""
    assert len(record) < 32_000
    kind = b"\x01"
    return crc32c(kind + record).to_bytes(4, "little") + len(record).to_bytes(2, "little") + kind + record


def key(path):
    return b"\x85remote_document\x00\x01" + b"".join(b"\xbe" + p.encode() + b"\x00\x01" for p in path.split("/")) + b"\x80"


def boost(host, title, data, **fields):
    fields = {"hostPattern": host, "title": title, "type": "edited", "isActive": "true",
              "lastModified": "2026-03-01T10:00:00Z", "data": json.dumps(data), **fields}
    return part(2, part(1, "projects/bcny-arc-server/databases/(default)/documents/boosts/made-up")
                + b"".join(part(2, part(1, k) + part(2, part(17, v))) for k, v in fields.items()))


def cache(documents):
    folder = Path(sv.SUPPORT) / "Import/firestore/Arc/bcny-arc-server/main"
    folder.mkdir(parents=True, exist_ok=True)
    batch = (1).to_bytes(8, "little") + len(documents).to_bytes(4, "little")
    batch += b"".join(b"\x01" + sized(key(path)) + sized(value) for path, value in documents.items())
    (folder / "CURRENT").write_text("MANIFEST-000002\n")
    (folder / "MANIFEST-000002").write_bytes(framed(b"\x01" + sized(b"leveldb.BytewiseComparator") + b"\x02\x03\x03\x04\x04\x7f"))
    (folder / "000003.log").write_bytes(framed(batch))
    return folder


BOOSTS = {
    "boosts/1": boost(f"{HOST}", "Harbour", {
        "css": "#title { letter-spacing: 2px !important; }", "js": "document.title = 'the script ran'", "zaps": ["#promo"],
        "font": {"family": "Georgia"}, "textZoom": {"level": 110},
        "colorScheme": {"colorWheelDriven": {"_0": {"primaryHueDegrees": 190, "primarySaturation": 0.75, "secondaryHueOffset": 45,
                                                    "invertLightness": False, "baseAppearance": {"light": {}}}}}}),
    "boosts/2": boost("own.example", "Arc's", {"css": "p { color: red }"}),
    "boosts/3": boost("*", "Everywhere", {"css": "p { color: red }"}),
    "boosts/4": boost("*.example.org", "Off", {"css": "p { color: red }"}, isActive="false"),
    "boosts/5": boost("script.example", "Only a script", {"js": "1"}),
    "users/someone": boost("user.example", "Not a Boost", {"css": "p { color: red }"}),
}


def style(id, sel, prop):
    return sv.ev(id, f"getComputedStyle(document.querySelector('{sel}')).getPropertyValue('{prop}')")


def look(id):
    return {"font": style(id, "#para", "font-family"), "zoom": style(id, "#para", "zoom"), "css": style(id, "#title", "letter-spacing"),
            "promo": style(id, "#promo", "display"), "ground": style(id, "body", "background-color"), "title": sv.ev(id, "document.title")}


def worn(l):
    return bool(l) and "Georgia" in l["font"] and l["zoom"] == "1.1" and l["css"] == "2px" and l["promo"] == "none" \
        and l["ground"] != "rgb(255, 255, 255)" and l["title"] == "Fjord Notes"


def wait(id, check, within=6):
    until = time.time() + within
    while True:
        # A page just opened has nothing in it to ask about yet.
        try: now = look(id)
        except RuntimeError as failed: now = failed
        if isinstance(now, dict) and check(now): return now
        if time.time() > until: return now if isinstance(now, dict) else {}
        time.sleep(0.2)


def shot(id, name):
    if SHOTS:
        time.sleep(0.5)
        sv.cmd({"do": "shot", "id": id, "path": f"{SHOTS}/{name}.png", "width": 900})


def main():
    t = sv.T()
    try:
        sv.setup()
        profile = Path(sv.SUPPORT) / "Import/Arc/User Data/Default"
        os.makedirs(profile, exist_ok=True)
        (profile / "Bookmarks").write_text(json.dumps({"roots": {"bookmark_bar": {"children": [
            {"type": "url", "name": "Ferries", "url": "https://ferries.example/"}]}}}))
        folder = cache(BOOSTS)
        sv.launch()
        page = sv.sp("open", url=URL)["resultID"]
        time.sleep(1.5)
        t.ok("before: the page as it was made", look(page)["promo"] == "block" and "Helvetica" in look(page)["font"], look(page))
        shot(page, "page-before")
        sv.cmd({"do": "boost", "host": "own.example", "css": "p { color: green }", "name": "Mine"})

        files = {p.name: p.read_bytes() for p in folder.iterdir()}
        got = sv.cmd({"do": "import", "from": "Arc", "what": ["boosts"]})["boosts"]
        t.ok("two came, one site kept its own, the one for everywhere left", (got["brought"], got["kept"], got["left"]) == (2, 1, 1), got)
        t.ok("two had a script, one of them nothing else", got["scripts"] == 2, got)
        print("      ", got["said"])
        t.ok("Arc's folder is as it was", {p.name: p.read_bytes() for p in folder.iterdir()} == files)

        now = wait(page, worn)
        t.ok("the page that was up wears it, and its script didn't run", worn(now), now)
        shot(page, "page-after")
        later = sv.sp("open", url=URL + "?later")["resultID"]
        now = wait(later, worn)
        t.ok("a page opened after wears it", worn(now), now)
        state = sv.cmd({"do": "boost", "host": HOST})
        t.ok("Boost's panel has it, by its name", state["name"] == "Harbour" and state["font"] == "georgia" and state["size"] == 110, state)
        t.ok("the person's own is as it was", sv.cmd({"do": "boost", "host": "own.example"})["written"] == "p { color: green }")
        t.ok("the one off in Arc is off", sv.cmd({"do": "boost", "host": "example.org"})["off"])

        again = sv.cmd({"do": "import", "from": "Arc", "what": ["boosts"]})["boosts"]
        t.ok("brought twice, nothing more comes", again["brought"] == 0 and again["kept"] == 3, again)
        print("      ", again["said"])

        log = folder / "000003.log"
        log.write_bytes(files["000003.log"][:40] + b"?" + files["000003.log"][41:])
        got = sv.cmd({"do": "import", "from": "Arc", "what": ["bookmarks", "boosts"]})
        t.ok("one that can't be read is said, and the rest came", got["boosts"]["unreadable"] and got["bookmarks"]["added"] == 1, got)
        print("      ", got["boosts"]["said"])
        for path in folder.iterdir():
            path.unlink()
        folder.rmdir()
        got = sv.cmd({"do": "import", "from": "Arc", "what": ["boosts"]})["boosts"]
        t.ok("with no cache, nothing is said", got["said"] == "" and not got["unreadable"], got)
    finally:
        t.done()
        sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
