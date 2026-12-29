#!/usr/bin/env python3
"""An extension keeps what it stored across a quit and launch (#1648), in a
hidden probe.

Build first (`./build.sh`), then
`python3 Tests/extension_settings_restart.py`. build/Lun.app, a dev build,
runs hidden in a world of its own (split_view.py's harness); the world and
the extension's folder are removed afterwards.

People found extensions signed out (Dashlane: a "new device" each time) or
back to their defaults (Unhook, whose options are in storage.sync) after
every launch. What is checked, with an extension that writes
storage.local, storage.sync, localStorage and IndexedDB from its own page:

- all four are there again after a quit and a launch;
- removing it and putting the same folder in again starts it with nothing,
  as in Chrome;
- what it then stores is there after a launch too, also when clearing what
  the removed one kept didn't finish (its id left on the list of data still
  to clear, as a quit, a crash or a page that didn't load leaves it): the
  list is for an extension that is gone, never for one installed again.
"""
import json
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("extension-settings-restart")
work = Path(tempfile.mkdtemp(prefix="search-settingsrestart-"))
NAME = "Keeps Settings"
FORGETTING = "extensions.forgetting"

WRITE = """
(async () => {
  await chrome.storage.local.set({ local: TOKEN });
  await chrome.storage.sync.set({ sync: TOKEN });
  localStorage.setItem("ls", TOKEN);
  await new Promise((ok, no) => {
    const open = indexedDB.open("keeps", 1);
    open.onupgradeneeded = () => open.result.createObjectStore("s");
    open.onerror = () => no(open.error);
    open.onsuccess = () => {
      const db = open.result, t = db.transaction("s", "readwrite");
      t.objectStore("s").put(TOKEN, "idb");
      t.oncomplete = () => { db.close(); ok(); };
      t.onabort = () => no(t.error);
    };
  });
  window.__w = "done";
})().catch((e) => { window.__w = "error: " + e; });
"""

READ = """
(async () => {
  const idb = await new Promise((ok) => {
    const open = indexedDB.open("keeps", 1);
    open.onupgradeneeded = () => open.result.createObjectStore("s");
    open.onerror = () => ok(null);
    open.onsuccess = () => {
      const db = open.result, q = db.transaction("s").objectStore("s").get("idb");
      q.onsuccess = () => { db.close(); ok(q.result ?? null); };
      q.onerror = () => { db.close(); ok(null); };
    };
  });
  window.__r = {
    local: (await chrome.storage.local.get("local")).local ?? null,
    sync: (await chrome.storage.sync.get("sync")).sync ?? null,
    ls: localStorage.getItem("ls"),
    idb,
  };
})().catch((e) => { window.__r = { error: String(e) }; });
"""


def write_extension(folder):
    folder.mkdir(exist_ok=True)
    (folder / "manifest.json").write_text(json.dumps({
        "manifest_version": 3, "name": NAME, "version": "1.0",
        "permissions": ["storage"],
        "background": {"service_worker": "background.js"},
    }))
    (folder / "background.js").write_text("chrome.runtime.onInstalled.addListener(() => {});\n")
    (folder / "page.html").write_text("<!doctype html><title>keeps</title>")


def loaded():
    for _ in range(80):
        ext = next((x for x in sv.cmd({"do": "extensions"})["extensions"] if x["name"] == NAME and x["loaded"]), None)
        if ext: return ext
        time.sleep(0.25)
    return None


def in_page(id, js, key):
    page = sv.cmd({"do": "ext-page", "id": id, "path": "page.html"})["id"]
    # Run in the blank page before it, what the script leaves goes with that.
    sv.loaded(page, 30)
    sv.cmd({"do": "eval", "id": page, "js": js + ";1"})
    value = None
    for _ in range(40):
        value = sv.cmd({"do": "eval", "id": page, "js": f"JSON.stringify(window.{key} ?? null)"}).get("value")
        value = json.loads(value or "null")
        if value is not None: break
        time.sleep(0.25)
    sv.cmd({"do": "close", "id": page})
    return value


def store(id, token):
    return in_page(id, WRITE.replace("TOKEN", json.dumps(token)), "__w")


def read(id):
    return in_page(id, READ, "__r") or {}


def forgetting():
    out = subprocess.run(["defaults", "read", sv.SUITE, FORGETTING], capture_output=True, text=True)
    return [line.strip().strip('",') for line in out.stdout.splitlines() if line.strip() not in ("(", ")", "")]


def relaunch():
    sv.quit(); time.sleep(1)
    sv.launch()
    return loaded()


def main():
    t = sv.T()
    folder = work / "ext"
    write_extension(folder)
    try:
        sv.setup()
        sv.launch()
        sv.cmd({"do": "ext-answer", "answer": "yes"})
        sv.cmd({"do": "ext-folder", "path": str(folder), "yes": True})
        ext = loaded()
        t.ok("the extension loads", ext is not None)
        if not ext: return t
        id = ext["id"]
        first = {k: "one" for k in ("local", "sync", "ls", "idb")}
        kept = store(id, "one")
        t.ok("it stores in all four", kept == "done", kept)
        t.ok("all four read back", read(id) == first, read(id))

        t.ok("a launch: it loads again", relaunch() is not None)
        got = read(id)
        for k in first: t.ok(f"a launch: {k} kept", got.get(k) == "one", got)

        # Removed, then the same folder again: the same id.
        sv.cmd({"do": "ext-remove", "id": id})
        for _ in range(60):
            if id not in forgetting(): break
            time.sleep(0.25)
        print("  note: left to clear after a removal:", forgetting())
        sv.cmd({"do": "ext-folder", "path": str(folder), "yes": True})
        again = loaded()
        t.ok("installed again with the same id", again is not None and again["id"] == id, again)
        if not again: return t
        got = read(id)
        t.ok("installed again: starts with nothing", all(got.get(k) is None for k in first), got)
        t.ok("installed again: stores", store(id, "two") == "done")

        # What a clear that didn't finish leaves behind (Extensions.forgetData
        # returns false when its blank page doesn't load, or Lun quits first).
        sv.quit(); time.sleep(1)
        subprocess.run(["defaults", "write", sv.SUITE, FORGETTING, "-array", id], check=True)
        sv.launch()
        t.ok("left on the list: it loads", loaded() is not None)
        time.sleep(2)
        got = read(id)
        for k in first: t.ok(f"left on the list: {k} kept", got.get(k) == "two", got)
        t.ok("left on the list: taken off it", id not in forgetting(), forgetting())

        t.ok("one more launch: it loads", relaunch() is not None)
        got = read(id)
        for k in first: t.ok(f"one more launch: {k} kept", got.get(k) == "two", got)
    finally:
        sv.finish()
        shutil.rmtree(work, ignore_errors=True)
    return t


if __name__ == "__main__":
    result = main()
    result.done()
    sys.exit(1 if result.failed else 0)
