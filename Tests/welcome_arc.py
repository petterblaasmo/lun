#!/usr/bin/env python3
"""Coming from Arc in the welcome: spaces, pins and today's tabs brought over
from its second page, in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/welcome_arc.py [PICTURES_DIR]`.

A made-up Arc is written into this world's own Import/ folder (see
Chromium.base), never a real one's files: two profiles, favourites, folders in
folders, a split view, a tab group, both ways Arc has written which container
is which, an empty container left ahead of the real one, and sixty tabs of
today in one space. The welcome's own buttons are pressed as VoiceOver
presses them, and what came is read back from the files the world keeps, as
the next launch would find it.

With PICTURES_DIR, the page and the window left behind it are pictured, light
and dark. No window is shown.
"""
import json
import os
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import arc_boosts as boosts  # noqa: E402
import split_view as sv  # noqa: E402

PICTURES = sys.argv[1] if len(sys.argv) > 1 and __name__ == "__main__" else None
# Arc counts its seconds from 2001.
NOW = time.time() - 978307200
TODAY = 60


def url(name): return f"https://{name.lower().replace(' ', '-')}.example.com/"


class Sidebar:
    """StorableSidebar.json, put together as Arc nests it."""
    def __init__(self): self.items, self.spaces, self.tops, self.made = [], [], [], 0

    def item(self, kind, **more):
        self.made += 1
        one = {"id": f"{kind}-{self.made}", "childrenIds": [], **more}
        self.items += [one["id"], one]
        return one

    def tab(self, name, ago=None, named=None):
        tab = {"savedURL": url(name), "savedTitle": name}
        if ago is not None: tab["timeLastActiveAt"] = NOW - ago
        return self.item("tab", title=named, data={"tab": tab})["id"]

    def box(self, kind, name, inside): return self.item(kind, title=name, data={kind: {}}, childrenIds=inside)["id"]
    def folder(self, name, *inside): return self.box("list", name, list(inside))
    def split(self, *inside): return self.box("splitView", None, list(inside))
    def group(self, name, *inside): return self.box("tabGroup", name, list(inside))

    @staticmethod
    def whose(profile):
        return {"default": True} if profile == "Default" else {"custom": {"_0": {"machineID": "made-up", "directoryBasename": profile}}}

    def space(self, name, emoji, pinned, today, profile="Default", old=False):
        pins, tabs = (self.item("container", data={"itemContainer": {}}, childrenIds=x)["id"] for x in (pinned, today))
        one = {"id": f"space-{name}", "title": name, "profile": self.whose(profile), "customInfo": {"iconType": {"emoji_v2": emoji}}}
        # A string before each id, as it was, or an object keyed by it.
        if old: one["containerIDs"] = ["unpinned", tabs, "pinned", pins]
        else: one["newContainerIDs"] = [{"pinned": {}}, pins, {"unpinned": {}}, tabs]
        self.spaces += [one["id"], one]

    def favourites(self, profile, *names):
        self.tops += [self.whose(profile), self.item("container", data={"itemContainer": {}}, childrenIds=[self.tab(n) for n in names])["id"]]

    @staticmethod
    def stub():
        """What Arc can leave ahead of the real one: a space nobody named,
        with nothing in it, from an older sync."""
        box = {"id": "stub-today", "title": None, "parentID": None, "childrenIds": [],
               "data": {"itemContainer": {"containerType": {"spaceItems": {"_0": "stub-space"}}}}}
        space = {"id": "stub-space", "profile": {"default": True}, "customInfo": {}, "containerIDs": ["unpinned", box["id"]],
                 "newContainerIDs": [{"unpinned": {"_0": {"shared": {}}}}, box["id"]]}
        return {"spaces": [space["id"], space], "items": [box["id"], box], "topAppsContainerIDs": []}

    def written(self):
        real = {"items": self.items, "spaces": self.spaces, "topAppsContainerIDs": self.tops}
        return json.dumps({"sidebar": {"containers": [{"littleBrowser": {}}, self.stub(), {"global": {}}, real]}})


def sidebar(today=TODAY):
    s = Sidebar()
    s.favourites("Default", "Mail", "Calendar", "Music")
    s.favourites("Profile 1", "Clinic")
    s.space("Work", "🛠", [
        s.tab("Roadmap", named="The roadmap"),
        s.folder("Project", s.tab("Brief"), s.folder("Drafts", s.tab("First draft"), s.tab("Second draft"))),
        s.split(s.tab("Orders"), s.tab("Stock")),
        s.tab("Handbook"),
    ], [
        # The first ten were left longest ago, though they stand on top.
        *[s.tab(f"Read {n:02}", ago=9e6 - n * 60 if n < 10 else 9e3 - n * 60) for n in range(today - 3)],
        s.group("Trip", s.tab("Trains", ago=60), s.tab("Hotels", ago=50)),
        s.split(s.tab("Map", ago=40)),
        s.tab("Roadmap", ago=30),
    ])
    s.space("Home", "🌿", [s.tab("Recipes"), s.folder("Garden", s.tab("Seeds"))], [s.tab("Weather", ago=20)], old=True)
    s.space("Private", "🔒", [s.tab("Journal")], [s.tab("Dentist", ago=10)], profile="Profile 1")
    return s.written()


def arc(text=None):
    """Arc itself, in this world's Import folder, its key not handed over."""
    root = Path(sv.SUPPORT) / "Import/Arc"
    names = {"Default": "Work", "Profile 1": "Private"}
    for folder, name in names.items():
        profile = root / "User Data" / folder
        profile.mkdir(parents=True, exist_ok=True)
        kids = [{"type": "url", "name": f"{name} bookmark", "url": url(f"{name} bookmark")}]
        (profile / "Bookmarks").write_text(json.dumps({"roots": {"bookmark_bar": {"children": kids}, "other": {"children": []}}}))
    (root / "User Data/Local State").write_text(json.dumps(
        {"profile": {"last_used": "Default", "info_cache": {f: {"name": n} for f, n in names.items()}}}))
    (root / "StorableSidebar.json").write_text(text or sidebar())


def boost_cache():
    """Its Boosts beside it, one of them with a script."""
    boosts.cache({
        "boosts/1": boosts.boost("news.example.com", "Quiet news", {"css": "aside { display: none }", "zaps": ["#promo"]}),
        "boosts/2": boosts.boost("docs.example.com", "Larger", {"textZoom": {"level": 120}}),
        "boosts/3": boosts.boost("shop.example.com", "Plain shop", {"font": {"family": "Georgia"}, "js": "1"}),
    })


def kept(name): return json.load(open(f"{sv.SUPPORT}/{name}.json"))
def heard(): return sv.cmd({"do": "welcome"})["heard"]
def labels(): return [e["label"] or e["value"] for e in heard()]
def press(label): sv.cmd({"do": "welcome", "press": label})
def has(text): return any(text in l for l in labels())


def until(true, within=15):
    end = time.time() + within
    while time.time() < end:
        if true(): return True
        time.sleep(0.2)
    return False


def shot(name):
    if not PICTURES: return
    for look in ("light", "dark"):
        sv.cmd({"do": "ui", "look": look}); time.sleep(0.7)
        # Twice: the window's appearance is told with the first, and drawn
        # by the second.
        for _ in range(2):
            sv.cmd({"do": "layershot", "path": f"{PICTURES}/{name}-{look}", "frames": 1, "stage": True, "wide": True, "appearance": look}); time.sleep(0.5)
        os.replace(f"{PICTURES}/{name}-{look}-00.png", f"{PICTURES}/{name}-{look}.png")
    sv.cmd({"do": "ui", "look": "light"}); time.sleep(0.4)


# Work's pinned rows as Arc draws them, and Lun has to.
WORK = [(0, "The roadmap"), (0, "Project"), (1, "Brief"), (1, "Drafts"), (2, "First draft"), (2, "Second draft"),
        (0, "Orders"), (0, "Stock"), (0, "Handbook")]


def drawn():
    """The pinned rows as the column draws them: how far in, and the name."""
    return [(depth, name) for _, depth, name, _ in sv.cmd({"do": "pinfolder"})["lines"]]


def rows(space):
    """A space's pinned rows as the column has them: a page by its host's
    first word, a folder by its name with what is in it."""
    pins = [p for p in kept("pins").get(space, []) if p.get("listed")]
    folders = kept("pin-folders").get(space, [])

    def under(parent):
        level = [p for p in pins if p.get("folder") == parent]
        out = [(i + 1, 1, p["home"].split("//")[1].split(".")[0]) for i, p in enumerate(level)]
        for f in (f for f in folders if f.get("parent") == parent):
            above = [i for i, p in enumerate(level) if p["id"] in (f.get("pinsAbove") or [])]
            out.append((max(above) + 1 if above else 0, 2, {f["name"]: under(f["id"])}))
        return [x[2] for x in sorted(out, key=lambda x: x[:2])]
    return under(None)


def session(space):
    """A space's own tabs, first to last, each with its group's name."""
    shape = kept(f"session-{space}")
    groups = {g["id"]: g["name"] for g in shape.get("groups") or []}
    return [(e["url"].split("//")[1].split(".")[0], groups.get(e.get("groupID"))) for e in shape["tabs"] if not e.get("pin")]


def main():
    sv.use("welcome-arc")
    t = sv.T()
    if PICTURES: os.makedirs(PICTURES, exist_ok=True)
    try:
        # As every install has them (RetiredSettings.fixed), which a test
        # world isn't given: pins as rows, in folders.
        sv.setup(**{"sidebar": True, "pins.list": True, "pins.folders": True})
        subprocess.run(["defaults", "delete", sv.SUITE, "welcomed"], capture_output=True)
        subprocess.run(["defaults", "write", sv.SUITE, "look", "-string", "light"])
        arc()
        boost_cache()
        sv.launch()
        sv.cmd({"do": "resize", "width": 1180, "height": 780, "steps": 1}); time.sleep(1.5)

        # What the page says before anything is pressed.
        press("Get Started"); time.sleep(0.8)
        t.ok("it counts what is there", until(lambda: has("2 spaces, 12 pins, and 61 open tabs, the 10 oldest archived.")), labels())
        t.ok("its Boosts with it", has("archived. And 3 Boosts."), labels())
        t.ok("and says what stays behind", has("1 more space in its other profiles."), labels())
        row = [e["value"] for e in heard() if e["label"] == "Spaces and pins"]
        t.ok("its switch is on", "On" in row, row)
        row = [e["value"] for e in heard() if e["label"] == "Profile"]
        t.ok("the profile can be picked", "Most recent: Work" in row, row)
        shot("1-page")
        press("Passwords")

        press("Bring Over from Arc")
        t.ok("then what came", until(lambda: has("2 spaces, 12 pins, and 51 open tabs. 10 older in the Archive for 30 days.")), labels())
        t.ok("and where the other profile's space is to be had", has("1 more space in its other profiles: File › Import from Another Browser…"), labels())
        t.ok("told to VoiceOver on the kind's own line", any(l.startswith("Spaces and pins, 2 spaces") for l in labels()), labels())
        t.ok("and no trouble with it", not has("nothing readable"), labels())
        t.ok("the Boosts came, and what Lun leaves out is said",
             has("for 30 days. And 3 Boosts.") and has("Arc's Boosts: 1 had a script, which Lun leaves out."), labels())
        t.ok("each on its site", sv.cmd({"do": "boost", "host": "docs.example.com"})["size"] == 120)
        shot("2-came")

        # Set up like Arc, and changed one's mind: the spaces stay.
        press("Continue"); time.sleep(0.8)
        t.ok("the next page knows they are here", has("Your spaces are here."), labels())
        press("Set Up Like Arc"); time.sleep(1)
        shot("3-like-arc")
        press("Undo"); time.sleep(1)
        st = sv.cmd({"do": "space"})
        t.ok("Undo leaves Spaces on, and both of them", st["on"] and st["every"] == ["Work", "Home"], (st["on"], st["every"]))
        press("Continue"); time.sleep(0.8)
        press("Not now"); time.sleep(0.8)
        if sv.cmd({"do": "probe"})["welcome"]: press("Start Browsing")
        time.sleep(1.5)

        st = sv.cmd({"do": "space"})
        ids = {s["name"]: s["id"] for s in st["spaces"]}
        t.ok("Work is on screen, Home beside it, nothing else", st["current"] == "Work" and list(ids) == ["Work", "Home"], st["spaces"])
        shot("4-window")

        # Its shape, as Arc had it.
        squares = [p["home"] for p in kept("pins").get(ids["Work"], []) + kept("pins").get("shared", []) if not p.get("listed")]
        t.ok("the favourites are squares", sorted(squares) == sorted(map(url, ["Mail", "Calendar", "Music"])), squares)
        t.ok("rows and folders in folders, the split's pages where it stood",
             rows(ids["Work"]) == ["roadmap", {"Project": ["brief", {"Drafts": ["first-draft", "second-draft"]}]}, "orders", "stock", "handbook"],
             rows(ids["Work"]))
        t.ok("the column draws them in that order", drawn() == WORK, drawn())
        t.ok("and the other space's, from the older file", rows(ids["Home"]) == ["recipes", {"Garden": ["seeds"]}], rows(ids["Home"]))

        # Today's tabs: the fifty used last, in Arc's order.
        sv.sp("save"); time.sleep(0.5)
        came = [x for x in session(ids["Work"]) if x[0] != "about:blank"]
        # The group first, where the column draws it.
        want = [("trains", "Trip"), ("hotels", "Trip")] + [(f"read-{n:02}", None) for n in range(10, TODAY - 3)] + [("map", None)]
        t.ok("fifty of today's tabs, the page pinned here not twice", came == want, came)
        t.ok("Home's one", session(ids["Home"]) == [("weather", None)], session(ids["Home"]))
        archived = [x["url"] for x in sv.cmd({"do": "probe"})["archived"]]
        t.ok("the ten oldest in the Archive", sorted(archived) == sorted(url(f"Read {n:02}") for n in range(10)), archived)
        built = sv.cmd({"do": "perfwatch", "seconds": 0.5})
        t.ok("all of them asleep: a page for the tab in front at most", built["built"] <= 1, built.get("built"))

        # Again, from File › Import from Another Browser…: nothing twice.
        again = sv.cmd({"do": "import", "from": "Arc", "what": ["spaces"]}).get("arc") or {}
        time.sleep(1); sv.sp("save"); time.sleep(0.5)
        t.ok("brought again, nothing is added", [again.get(k) for k in ("spaces", "pins", "tabs", "open", "archived")] == [0] * 5, again)
        now = [x for x in session(ids["Work"]) if x[0] != "about:blank"]
        t.ok("nor in the files", now == want and len(sv.cmd({"do": "probe"})["archived"]) == 10
             and rows(ids["Home"]) == ["recipes", {"Garden": ["seeds"]}], (len(now), rows(ids["Home"])))

        # And as the next launch finds it.
        sv.quit(); sv.launch()
        st = sv.cmd({"do": "space"})
        t.ok("and the pinned rows in Arc's order", drawn() == WORK, drawn())
        t.ok("a relaunch has both, with their tabs", st["current"] == "Work" and st["every"] == ["Work", "Home"] and st["tabs"] >= 50, (st["current"], st["every"], st["tabs"]))
    finally:
        t.done()
        sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
