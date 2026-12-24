#!/usr/bin/env python3
"""Sync with iCloud between a Mac and an iPhone whose bookmark list is old,
short, or cut into several records (#1743): the Mac is a hidden probe, the
iPhone the records it would have written, put in the shared folder by hand.

Build first (`./build.sh`), then `python3 Tests/icloud_bookmarks_stale.py`.
The same stand-in as icloud_two_macs.py: CloudKit is never reached, the
bench runs a Sync with iCloud over records kept as files
(ICloudStandIn.swift), with the probe's real bookmarks. Each case starts the
probe again on the same twenty bookmarks, lets it join an empty iCloud and
put them up, then plays the phone.

Not here: this Mac launched with an old bookmarks file. The bench's Sync
with iCloud keeps no ledger on disk and always joins, and joining merges
(ICloudStaleBookmarksTests has it). The stand-in doesn't tell a Mac about a
record another device deleted either.
"""
import base64
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import uuid
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("icloud-stale")
t = sv.T()
rows = []
folders = []
# The probes this run started: each keeps its sync's settings under its pid.
used = set()


def site(name): return {"id": str(uuid.uuid4()).upper(), "title": name, "url": f"https://{name}.example/"}
def folder(name, kids): return {"id": str(uuid.uuid4()).upper(), "title": name, "children": kids}


SITES = [site(f"s{n}") for n in range(1, 21)]
# Twelve loose, five in one folder, three in another.
TREE = SITES[:12] + [folder("Reading", SITES[12:17]), folder("Old", SITES[17:])]
ALL = sorted(s["title"] for s in SITES)


def pair(action, **f): return sv.cmd({"do": "icloudpair", "action": action, **f})
def names(nodes): return sorted(n for node in nodes for n in (names(node["children"]) if "children" in node else [node["title"]]))
def mac(): return sorted(r["label"] for r in sv.cmd({"do": "marks"})["list"] if not r["folder"])


class Phone:
    """The records in the shared folder, as the iPhone writes and reads them."""
    def __init__(self, path): self.path = path

    def write(self, nodes, key="bookmarks", later=5):
        data = json.dumps(nodes, sort_keys=True, separators=(",", ":")).encode()
        # Dates as JSONEncoder writes them: seconds since 2001.
        raw = {"data": base64.b64encode(data).decode(), "at": time.time() - 978307200 + later}
        with open(f"{self.path}/{key}.json", "w") as f: json.dump(raw, f)

    def parts(self): return sorted(f[:-5] for f in os.listdir(self.path) if f.startswith("bookmarks"))

    def read(self):
        """Every part in order, a folder in two of them one folder."""
        def together(nodes):
            out = []
            for node in nodes:
                same = next((o for o in out if "children" in node and o["id"] == node["id"]), None)
                if same: same["children"] = together(same["children"] + node["children"])
                else: out.append(dict(node))
            return out
        lists = [json.loads(base64.b64decode(json.load(open(f"{self.path}/{key}.json"))["data"])) for key in self.parts()]
        return names(together([node for nodes in lists for node in nodes]))


def agreed():
    """The probe on the twenty, joined, and iCloud with them."""
    if sv.pids(): pair("stop")
    sv.quit()
    sv.setup()
    os.makedirs(sv.SUPPORT, exist_ok=True)
    json.dump(TREE, open(f"{sv.SUPPORT}/bookmarks.json", "w"))
    sv.launch()
    used.update(sv.pids())
    path = tempfile.mkdtemp(prefix="search-icloud-stale-")
    folders.append(path)
    phone = Phone(path)
    st = pair("start", folder=path)
    # Turning on joins by itself as well: when that one is first, "start"
    # answers before it is done, with nothing sent.
    for _ in range(50):
        if st["joined"]: break
        time.sleep(0.1)
        st = pair("state")
    pair("sync")
    if not st["joined"] or mac() != ALL or phone.read() != ALL:
        raise RuntimeError(f"not agreed: {st}, {mac()}, {phone.read()}")
    return phone


def add(name):
    """A page bookmarked on the Mac, offered (two seconds) and not yet sent."""
    sv.page(name)
    sv.cmd({"do": "keeppage"})
    time.sleep(2.5)


def settle():
    """Both ways, twice: what a few minutes of sync would do."""
    for _ in range(2): pair("fetch"); pair("sync")


def say(have, want):
    missing, extra = [n for n in want if n not in have], [n for n in set(have) if have.count(n) > want.count(n)]
    return f"{len(have)}" + (f", missing {len(missing)}" if missing else "") + (f", {len(extra)} twice or not wanted" if extra else "")


def case(name, phone, want):
    here, there = mac(), phone.read()
    rows.append((name, len(want), len(here), len(there)))
    t.ok(f"{name}: the Mac has all {len(want)}", here == sorted(want), say(here, want))
    t.ok(f"{name}: so has iCloud", there == sorted(want), say(there, want))


try:
    phone = agreed()
    phone.write([site("new")])
    settle()
    case("a. a phone that lost its list adds one", phone, ALL + ["new"])

    phone = agreed()
    phone.write(TREE[:8])
    settle()
    case("b. an old list of eight, stamped now", phone, ALL)

    for how in ("fetched", "conflict"):
        for order, later in (("newer", 60), ("older", -60)):
            phone = agreed()
            add("mine")
            phone.write(TREE + [site("theirs")], later=later)
            if how == "conflict": pair("sync")
            settle()
            case(f"c. one added on each, {how}, the phone's {order}", phone, ALL + ["mine", "theirs"])

    phone = agreed()
    phone.write(TREE[1:])
    settle()
    case("e. one deleted on the phone", phone, [n for n in ALL if n != TREE[0]["title"]])

    # The list cut inside Reading, as the phone does past 700,000 bytes.
    reading = TREE[12]
    first = TREE[:12] + [{**reading, "children": reading["children"][:2]}]
    second = [{**reading, "children": reading["children"][2:]}, TREE[13]]

    phone = agreed()
    phone.write(first); phone.write(second + [site("new")], key="bookmarks.2")
    settle()
    case("f. a list in two records", phone, ALL + ["new"])
    add("mine")
    sent = pair("sync")["sent"]
    print(f"        the Mac adds one: sends {[k for k in sent if k.startswith('bookmarks')]}, iCloud has {phone.parts()}")
    case("f. ...then one added on the Mac", phone, ALL + ["mine", "new"])

    phone = agreed()
    phone.write(first, later=-60); phone.write(second, key="bookmarks.2", later=-60)
    settle()
    case("f. two records, the phone's clock behind", phone, ALL)
    print(f"        iCloud has {phone.parts()}")

    # Not a check: no Mac can put this right by itself. A phone that keeps
    # its newer list over a Mac's it was refused for (latest wins) writes
    # what a phone that deleted the Mac's bookmark would.
    phone = agreed()
    add("mine"); pair("sync")
    phone.write(TREE + [site("theirs")], later=60)
    settle()
    print(f"  note  the phone writes over a bookmark iCloud had already taken from the Mac: the Mac has {say(mac(), sorted(ALL + ['mine', 'theirs']))}")
finally:
    if rows:
        print(f"\n  {'case':<52}{'should be':>10}{'Mac':>6}{'iCloud':>8}")
        for name, want, here, there in rows: print(f"  {name:<52}{want:>10}{here:>6}{there:>8}")
        print()
    t.done()
    try: pair("stop")
    except Exception as e: print("stop:", e)
    try: sv.finish()
    except Exception as e: print("finish:", e)
    subprocess.run(["defaults", "delete", sv.SUITE], capture_output=True)
    for pid in used: Path(sv.HOME, "Library/Preferences", f"com.lunbrowser.lun.icloudpair.{pid}.plist").unlink(missing_ok=True)
    for path in folders: shutil.rmtree(path, ignore_errors=True)
sys.exit(1 if t.failed else 0)
