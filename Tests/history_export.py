#!/usr/bin/env python3
"""File › Export History… writes the profile's history as Safari's history
file (#1322), in a hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/history_export.py`.
The app starts hidden in a world of its own, is driven through ./bench's
socket, and is quit; its world is removed afterwards. No window is made or
shown, and no save panel: the bench answers the panel with a file in the
test world's folder, then presses the File menu's own Export History… item.

Pages are visited through real tabs (a bench tab's visits never enter
history): one in the first space, one in a signed-out space, one in a
private tab, one with a name and password in its address. The file holds
the first two spaces' pages and the stripped address, in Safari's shape,
and never the private tab's page or the password. Bring Things Over reads
the file back. A second profile, named with a / and a :, exports only its
own pages.
"""
import json
import os
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("history-export")


def space(**request):
    return sv.cmd({"do": "space", **request})


def go(index):
    space(action="go", index=index)
    time.sleep(0.5)


def history():
    return sv.cmd({"do": "profile", "action": "history"})["history"]


def visit(url):
    """A real tab on the address, and once it is in the window's history."""
    sv.sp("open", url=url)
    for _ in range(50):
        if any(u.split("@")[-1].endswith(url.split("://", 1)[1].split("@")[-1]) for u in history()):
            return True
        time.sleep(0.1)
    return False


def tabs():
    return {t["id"]: t for t in sv.cmd({"do": "tabs"})["tabs"]}


def export(name, menu=True, window=None):
    """The window's export into the test world's folder: through the File
    menu's own item, or (menu False) the window's export the panel's OK runs."""
    path = f"{sv.SUPPORT}/{name}"
    request = {"do": "export-history", "path": path, "menu": menu}
    if window:
        request["window"] = window
    answer = sv.cmd(request)
    for _ in range(30):
        if os.path.exists(path):
            break
        time.sleep(0.1)
    data = json.load(open(path)) if os.path.exists(path) else {}
    return answer, data, (open(path).read() if os.path.exists(path) else "")


def urls(data):
    return [e.get("url", "") for e in data.get("history", [])]


def main():
    t = sv.T()
    try:
        sv.setup(spaces=True)
        sv.launch()
        base = sv.BASE
        space(action="new", name="Apart", fresh=True)
        time.sleep(0.6)

        go(1)
        t.ok("a visit in the first space is kept", visit(f"{base}/home-page"))
        go(2)
        t.ok("a visit in a signed-out space is kept", visit(f"{base}/apart-page"))
        go(1)
        host = base.split("://", 1)[1]
        t.ok("a visit with a name and password in its address is kept",
             visit(f"http://someone:hunter2@{host}/signed-in"))

        before = set(tabs())
        sv.sp("private")
        time.sleep(0.6)
        shy = next((id for id in tabs() if id not in before), None)
        t.ok("a private tab", shy is not None and tabs()[shy]["shy"], shy)
        sv.cmd({"do": "go", "id": shy, "url": f"{base}/private-secret"})
        time.sleep(1.5)
        t.ok("…its page loaded", tabs()[shy]["url"].endswith("/private-secret"), tabs()[shy])

        answer, data, text = export("export-menu.json")
        t.ok("the File menu has Export History…", answer.get("item") == "Export History…", answer)
        t.ok("…and it is enabled", answer.get("enabled") is True, answer)
        t.ok("…its command is in Settings › Shortcuts", answer.get("command") == "Export History…", answer)
        t.ok("pressing it writes the file", bool(data), answer)
        t.ok("…through the menu item itself", answer.get("pressed") is True, answer)
        t.ok("…and says so", answer.get("said", "").endswith("pages exported"), answer)
        meta = data.get("metadata", {})
        t.ok("Safari's shape: metadata says history, version 1",
             meta.get("data_type") == "history" and meta.get("version") == 1 and set(data) == {"metadata", "history"}, data.keys())
        entries = data.get("history", [])
        t.ok("each entry has url, title, visits_count, time_usec",
             entries and all(set(e) == {"url", "title", "visits_count", "time_usec"} for e in entries), entries[:2])
        t.ok("the first space's page is in it", any(u.endswith("/home-page") for u in urls(data)), urls(data))
        t.ok("the signed-out space's page is in it", any(u.endswith("/apart-page") for u in urls(data)), urls(data))
        t.ok("the private tab's page is not", not any("private-secret" in u for u in urls(data)), urls(data))
        t.ok("the signed-in page is, without its name and password",
             f"http://{host}/signed-in" in urls(data) and "hunter2" not in text and "someone" not in text, urls(data))
        t.ok("titles came with the pages",
             next((e["title"] for e in entries if e["url"].endswith("/home-page")), "") != "", entries[:3])
        stamps = [e["time_usec"] for e in entries]
        now = time.time() * 1_000_000
        t.ok("times are microseconds since 1970, newest first",
             stamps == sorted(stamps, reverse=True) and all(now - 600e6 < s <= now + 1e6 for s in stamps), stamps)
        t.ok("the file is named Lun History.json with one profile", answer.get("name") == "Lun History.json", answer)

        took = sv.cmd({"do": "import-file", "path": f"{sv.SUPPORT}/export-menu.json"})
        t.ok("Bring Things Over reads it back as history", took.get("places", 0) == len(entries), took)

        # A second profile: its own name on the file, only its own pages.
        sv.cmd({"do": "profile", "action": "new", "name": "Wo/rk:x"})
        sv.cmd({"do": "profile", "action": "window", "name": "Wo/rk:x"})
        time.sleep(1.5)
        shown = [w for w in sv.cmd({"do": "windows"})["windows"] if w["shown"]]
        t.ok("no window on screen", not shown, shown)
        if shown:
            sv.quit()
            sys.exit("a window reached the screen: stopped")
        t.ok("a second profile's window", sv.cmd({"do": "profile", "window": 2}).get("window") == "Wo/rk:x")
        sv.cmd({"do": "split", "action": "open", "url": f"{base}/work-page", "window": 2})
        time.sleep(1.5)
        answer, data, _ = export("export-work.json", menu=False, window=2)
        t.ok("the second profile's file is named for it, / and : as dashes",
             answer.get("name") == "Lun History (Wo-rk-x).json", answer)
        t.ok("it holds the second profile's page", any(u.endswith("/work-page") for u in urls(data)), urls(data))
        t.ok("…and none of the first profile's",
             not any(u.endswith("/home-page") or u.endswith("/apart-page") for u in urls(data)), urls(data))
    finally:
        t.done()
        sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
