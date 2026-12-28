#!/usr/bin/env python3
"""The next meeting on a pinned calendar (NextMeeting.swift), in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/next_meeting.py [PICTURES_DIR]`.

Two made-up calendars on 127.0.0.1, one with its events written as Google
Calendar writes them (a hidden line in each chip, `data-eventid`, columns with
`data-datekey`), one as Outlook's web calendar does (one `aria-label`). They
are written from memory of the two sites, not copied from them. The bench's
`meetings` says that this server's host is a calendar and what time it is;
nothing real is opened, and the Mac's own calendar is never touched.

With PICTURES_DIR the pin is pictured with "12m" and "now", as a square, a
row and in the row across the top, light and dark. No window is shown.
"""
import os
import subprocess
import sys
import threading
import time
from datetime import date, timedelta
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("next-meeting")
PICTURES = sys.argv[1] if len(sys.argv) > 1 else None
TODAY = date.today()
MEET = "https://meet.google.com/abc-defg-hij"


def key(day): return (day.year - 1970) << 9 | day.month << 5 | day.day
def words(day): return f"{day:%B} {day.day}, {day.year}"


def chip(id, line, title, day=TODAY, style="", more=""):
    return (day, f"<div role=button tabindex=0 data-eventid='{id}' data-eventchip><div class=said>{line}, {words(day)}</div>"
                 f"<div style='{style}'><span>{title}</span></div>{more}</div>")


GOOGLE = [
    chip("e1", "10am to 10:30am, Team sync, Ada Lovelace, Accepted, No location", "Team sync"),
    chip("e2", "9am to 12pm, Workshop, Grace Hopper, Accepted, Location: Room 3", "Workshop"),
    chip("e3", "All day, Conference, Ada Lovelace", "Conference"),
    chip("e4", "10am to 11am, Budget, Ada Lovelace, Declined, No location", "Budget"),
    chip("e5", "10am to 11am, Struck, Ada Lovelace, No location", "Struck", style="text-decoration: line-through"),
    chip("e6", "2pm to 3pm, Plan, budget and names, Ada Lovelace, Needs RSVP, No location", "Plan, budget and names"),
    chip("e7", "10am to 11am, Tomorrow's, Ada Lovelace, No location", "Tomorrow's", TODAY + timedelta(days=1)),
]
NIGHT = (TODAY, f"<div role=button data-eventid=e8><div class=said>{words(TODAY)} at 11pm to {words(TODAY + timedelta(days=1))} at 1am, Deploy, Ada Lovelace, "
                f"Location: https://us02web.zoom.us/j/123456789</div><span>Deploy</span></div>")
CARD = f"<div role=dialog data-eventid=e1><h2>Team sync</h2><a href='https://www.google.com/url?q={MEET}&sa=D'>Join with Google Meet</a></div>"
MONDAY = TODAY - timedelta(days=TODAY.weekday())
ICON = "data:image/svg+xml," + "%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 32 32'%3E%3Crect width='32' height='32' rx='7' fill='%234285f4'/%3E%3Crect x='6' y='6' width='20' height='20' rx='2' fill='white'/%3E%3Ctext x='16' y='21.5' font-family='Helvetica' font-weight='bold' font-size='14' text-anchor='middle' fill='%234285f4'%3E" + str(TODAY.day) + "%3C/text%3E%3C/svg%3E"

def google(events, first, lang="en", card=""):
    columns = "".join(f"<div role=gridcell data-datekey={key(first + timedelta(days=n))}>"
                      + "".join(html for day, html in events if day == first + timedelta(days=n)) + "</div>" for n in range(7))
    return (f"<!doctype html><html lang={lang}><title>{Page.title}</title><link rel=icon href=\"{ICON}\">"
            "<style>body{margin:0;font:12px Helvetica;color:#444}.said{position:absolute;width:1px;height:1px;overflow:hidden}"
            "[role=grid]{display:flex;gap:1px;height:100vh;background:#e4e4e4}[role=gridcell]{flex:1;background:#fff;padding:60px 4px}"
            "[data-eventchip],[data-eventid]{background:#4285f4;color:#fff;border-radius:4px;padding:6px;margin:0 0 8px}</style>"
            f"<div role=grid>{columns}</div>{card}</html>")


class Page(BaseHTTPRequestHandler):
    events, first, lang, card, outlook, title = GOOGLE, MONDAY, "en", "", [], "(3) Calendar"

    def do_GET(self):
        if self.path.startswith("/outlook"):
            body = ("<!doctype html><title>Calendar</title><div role=main>"
                    + "".join(f"<div role=button tabindex=0 aria-label=\"{label}\"><span>{label.split(',')[0]}</span></div>" for label in Page.outlook) + "</div>")
        elif self.path.startswith("/calendar"):
            body = google(Page.events, Page.first, Page.lang, Page.card)
        else:
            body = f"<!doctype html><title>{self.path.strip('/')}</title><p>{self.path}"
        body = body.encode()
        self.send_response(200); self.send_header("Content-Type", "text/html; charset=utf-8"); self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)

    def log_message(self, *a): pass


srv = ThreadingHTTPServer(("127.0.0.1", 0), Page); threading.Thread(target=srv.serve_forever, daemon=True).start()
HOST = f"127.0.0.1:{srv.server_port}"


def meetings(clock=None, **f):
    if clock: f["now"] = f"{TODAY:%Y-%m-%d}T{clock}"
    return sv.cmd({"do": "meetings", **f})


def word(clock, **f):
    signs = meetings(clock, **f)["signs"]
    return (signs[0]["line"].split(",")[0], signs[0]["word"]) if signs else None


def again(id, clock="09:00", **page):
    """The page as `page` has it now, loaded again and read."""
    for name, value in page.items(): setattr(Page, name, value)
    sv.ev(id, "location.reload(); true"); time.sleep(1.2)
    return meetings(clock, id=id, read=True)


def titles(answer): return sorted(k[0] for k in answer["known"])


def shot(name):
    if not PICTURES: return
    for look in ("light", "dark"):
        sv.cmd({"do": "ui", "look": look}); time.sleep(0.8)
        for _ in range(2):
            sv.cmd({"do": "layershot", "path": f"{PICTURES}/{name}-{look}", "frames": 1, "stage": True, "wide": True, "appearance": look}); time.sleep(0.5)
        os.replace(f"{PICTURES}/{name}-{look}-00.png", f"{PICTURES}/{name}-{look}.png")


def menu(at, **f): return sv.cmd({"do": "columnmenu", "x": at[0], "y": at[1], **f})


def pin_menu():
    """The menu of the first pin a right-click finds in the column."""
    for y in range(40, 200, 6):
        for x in (24, 40, 60):
            m = menu((x, y))
            if "Unpin" in m["items"]: return (x, y), m["items"]
    return None, []


def main():
    t = sv.T()
    if PICTURES: os.makedirs(PICTURES, exist_ok=True)
    try:
        sv.setup(sidebar=True, spaces=True, **{"pins.list": True, "tabs.pinCounts": True})
        subprocess.run(["defaults", "write", sv.SUITE, "look", "-string", "light"])
        sv.launch()
        sv.cmd({"do": "resize", "width": 1180, "height": 780, "steps": 1}); time.sleep(1)
        meetings("09:48", host=HOST)
        cal = sv.sp("open", url=f"http://{HOST}/calendar")["resultID"]; time.sleep(1.5)
        t.ok("no calendar pinned: no timer", meetings()["ticking"] is False)
        sv.cmd({"do": "pin", "id": cal}); time.sleep(4)

        # As Google writes it.
        now = meetings()
        t.ok("pinned: read by itself a moment later, and the timer is on", now["ticking"] and now["known"], now)
        t.ok("only what is still to come or on, without all-day, declined and struck", titles(now) == ["Plan, budget and names", "Team sync", "Workshop"], now["known"])
        t.ok("twelve minutes before", word("09:48") == ("Team sync", "12m"), now["signs"])
        t.ok("said in words", now["signs"][0]["spoken"].endswith("in 12 minutes"), now["signs"])
        t.ok("a running one until then", word("09:30") == ("Workshop", "now"), word("09:30"))
        t.ok("now, while it is on", word("10:00") == ("Team sync", "now"), word("10:00"))
        t.ok("the other again after it", word("10:30") == ("Workshop", "now"), word("10:30"))
        t.ok("a title with commas is whole", (meetings("13:50")["signs"][0]["line"]).startswith("Plan, budget and names, "), meetings("13:50"))
        t.ok("nothing in between", word("12:30") is None)

        # Its call, seen where the event is opened, and the menu.
        again(cal, card=CARD)
        now = again(cal, card="")
        t.ok("the call from the opened event, kept with it closed", any(k[0] == "Team sync" and k[3] == MEET for k in now["known"]), now["known"])
        meetings("09:48"); time.sleep(0.6)
        at, items = pin_menu()
        t.ok("Join Meeting first in its menu, and Show Next Meeting", items[:1] == ["Join Meeting"] or "Join Meeting" in items[:2], items)
        t.ok("Show Next Meeting just before Unpin", "Show Next Meeting" in items and items.index("Show Next Meeting") + 1 == items.index("Unpin"), items)
        print("       menu:", items)
        other = sv.page("notes"); time.sleep(1.2)
        for look in ("light", "dark") if PICTURES else ("light",):
            sv.cmd({"do": "ui", "look": look}); time.sleep(0.6)
            card = sv.cmd({"do": "pinpreview", "id": cal, "picture": True, **({"card": f"{PICTURES}/card-{look}.png"} if PICTURES else {})})
        sv.cmd({"do": "ui", "look": "light"})
        t.ok("the card beside the pin says which and when", card["meeting"].startswith("Team sync, "), card)
        sv.cmd({"do": "pin", "id": other}); time.sleep(0.8)
        # The count and the word never at once: quiet, it is the count again.
        meetings("08:00"); time.sleep(0.6); shot("square-count")
        again(cal, title="Calendar"); meetings("08:00"); time.sleep(0.6); shot("square-quiet")
        meetings("09:48"); time.sleep(0.6); shot("square-12m"); meetings("10:05"); time.sleep(0.6); shot("square-now")
        for colour, name in ((3, "orange"), (1, "blue")):
            sv.cmd({"do": "space", "action": "colour", "colour": colour}); time.sleep(0.6); meetings("09:48"); time.sleep(0.5)
            shot(f"square-12m-{name}")
        meetings("10:05"); time.sleep(0.5); shot("square-now-blue")
        sv.cmd({"do": "pin", "id": cal, "listed": True}); sv.cmd({"do": "pin", "id": other, "listed": True}); time.sleep(0.8)
        shot("row-now"); meetings("09:48"); time.sleep(0.6); shot("row-12m"); meetings("08:00"); time.sleep(0.6); shot("row-quiet"); meetings("09:48")
        sv.cmd({"do": "pin", "id": cal, "listed": False}); sv.cmd({"do": "pin", "id": other, "listed": False}); time.sleep(0.6)
        if PICTURES:
            sv.cmd({"do": "ui", "sidebar": False}); time.sleep(1); shot("strip-12m")
            sv.cmd({"do": "ui", "sidebar": True}); time.sleep(1)

        # Changed on the page.
        moved = [chip("e1", "11am to 11:30am, Team sync, Ada Lovelace, Accepted, No location", "Team sync")] + GOOGLE[1:]
        now = again(cal, events=moved)
        t.ok("a meeting moved: where it now is, its call kept", word("10:50") == ("Team sync", "10m") and any(k[3] == MEET for k in now["known"]), now["known"])
        now = again(cal, first=MONDAY + timedelta(days=28))
        t.ok("turned to another month: today's are still known", "Team sync" in titles(now), now["known"])
        now = again(cal, first=MONDAY, events=[])
        t.ok("today with nothing in it, once: not believed yet", "Team sync" in titles(now), now["known"])
        now = meetings("09:00", id=cal, read=True)
        t.ok("…and the second time it is", now["known"] == [], now["known"])
        now = again(cal, events=[NIGHT], clock="22:48")
        t.ok("one across midnight, with its Zoom link", word("22:48") == ("Deploy", "12m") and now["signs"][0]["link"].startswith("https://us02web.zoom.us/j/"), now)
        t.ok("…and still on just before midnight", word("23:59") == ("Deploy", "now"))

        # Asleep, and the switch.
        again(cal, events=GOOGLE)
        sv.sp("select", id=cal); time.sleep(0.4)
        sv.cmd({"do": "press", "code": 13, "chars": "w", "mods": ["cmd"], "letgo": True}); time.sleep(0.8)
        asleep = next(x for x in sv.sp("state")["tabs"] if x["id"] == cal[:8].lower())["asleep"]
        t.ok("the pin put to sleep still says it", asleep and word("09:48") == ("Team sync", "12m"), asleep)
        before = len(sv.sp("state")["tabs"])
        now = meetings(show=False)
        t.ok("switched off: no word, no timer, nothing kept", (now["signs"], now["ticking"], now["known"]) == ([], False, []), now)
        sv.sp("select", id=cal); time.sleep(2)
        now = meetings("09:48", show=True); time.sleep(1); now = meetings()
        t.ok("on again: read again", now["signs"] and now["signs"][0]["word"] == "12m", now)
        t.ok("no tab came or went for any of it", len(sv.sp("state")["tabs"]) == before)

        # As Outlook writes it, and in other languages.
        long = f"{TODAY:%A}, {words(TODAY)}"
        Page.outlook = [f"Design review, 10:00 AM to 10:30 AM, {long}, Microsoft Teams Meeting, By Ada Lovelace, Busy",
                        f"Canceled: Stand-up, 9:45 AM to 10:00 AM, {long}, Free", f"Offsite, all day event, {long}, Busy",
                        "No day, 9:50 AM to 10:00 AM", f"Unsure, 9:50 to 10:00 PTG, {long}"]
        sv.ev(cal, "location.href = '/outlook'; true"); time.sleep(1.2)
        now = meetings("09:00", id=cal, read=True)
        t.ok("Outlook's own way: the one that is certain", titles(now) == ["Design review"], now["known"])
        t.ok("…twelve minutes before", word("09:48") == ("Design review", "12m"))
        months = {"nb": "januar februar mars april mai juni juli august september oktober november desember",
                  "de": "Januar Februar März April Mai Juni Juli August September Oktober November Dezember",
                  "fr": "janvier février mars avril mai juin juillet août septembre octobre novembre décembre",
                  "es": "enero febrero marzo abril mayo junio julio agosto septiembre octubre noviembre diciembre",
                  "it": "gennaio febbraio marzo aprile maggio giugno luglio agosto settembre ottobre novembre dicembre",
                  "nl": "januari februari maart april mei juni juli augustus september oktober november december",
                  "sv": "januari februari mars april maj juni juli augusti september oktober november december"}
        month = {lang: names.split()[TODAY.month - 1] for lang, names in months.items()}
        d, y = TODAY.day, TODAY.year
        Page.outlook = [f"nb, 10:00 til 10:30, {d}. {month['nb']} {y}, Opptatt", f"kl, kl. 10.00–10.30, {d}. {month['nb']} {y}",
                        f"de, 10:00 bis 10:30 Uhr, {d}. {month['de']} {y}", f"fr, 10h à 10h30, {d} {month['fr']} {y}", f"fr2, 10:00 à 10:30, {d} {month['fr']} {y}",
                        f"es, de 10:00 a 10:30, {d} de {month['es']} de {y}", f"it, dalle 10:00 alle 10:30, {d} {month['it']} {y}",
                        f"nl, 10:00 tot 10:30, {d} {month['nl']} {y}", f"sv, 10:00 till 10:30, {d} {month['sv']} {y}", f"iso, 10:00 – 10:30, {TODAY:%Y-%m-%d}",
                        f"us, 10 – 10:30\u202fAM, {words(TODAY)}", f"half, 10 AM – 10:30, {words(TODAY)}", f"slash, 10:00 – 10:30, {TODAY:%d/%m/%Y}",
                        f"score, 9 – 10, {words(TODAY)}", f"none, 10:00 – 10:30, {words(TODAY)}, {words(TODAY + timedelta(days=1))}"]
        sv.ev(cal, "location.reload(); true"); time.sleep(1.2)
        now = meetings("09:00", id=cal, read=True)
        t.ok("eleven ways to write ten to half past", titles(now) == sorted(["nb", "kl", "de", "fr", "fr2", "es", "it", "nl", "sv", "iso", "us"]), titles(now))
        t.ok("…all at the same time", len({(k[1], k[2]) for k in now["known"]}) == 1, now["known"])

        # Joined, unpinned.
        Page.events = [chip("e1", f"10am to 10:30am, Team sync, Ada Lovelace, Location: http://x https://acme.webex.com/meet/ada", "Team sync")]
        sv.ev(cal, "location.href = '/calendar'; true"); time.sleep(1.2)
        meetings("09:00", id=cal, read=True); now = meetings("09:55")
        t.ok("a call in the location", now["signs"] and now["signs"][0]["link"] == "https://acme.webex.com/meet/ada", now)
        t.ok("a pin that is no calendar says nothing", [s["id"] for s in now["signs"]] == [cal[:8].lower()], now["signs"])
        sv.cmd({"do": "pin", "id": cal, "off": True}); time.sleep(0.5)
        now = meetings(minute=True)
        t.ok("unpinned: the timer stops on the next minute", now["ticking"] is False and now["known"] == [], now)
    finally:
        t.done()
        sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
