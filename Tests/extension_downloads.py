#!/usr/bin/env python3
"""chrome.downloads as an extension sees it: a number for each download that
stays its own, and the end of each told when it comes, in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/extension_downloads.py`.
A small extension saves files from a local server the way SingleFile does:
downloads.download, then downloads.onChanged for the number it was given.
An id used to be the file's place in the list, where new files go first: with
50 files listed it named nothing, and the extension was told after two
minutes that the save had failed. What is checked:

- two at once, with a full list behind them: the quick one is told done under
  its own number while the slow one, let go only afterwards, is still under
  way; then the slow one;
- one the server drops is told interrupted, at once;
- a small file made in the extension, saved before it listens, is told too;
- search by number, state, address and words; url is the web address and
  filename the path;
- your own download is told as Chrome tells it, a private tab's never;
- erase takes the extension's own file off the list and leaves it on disk,
  and none of yours;
- the numbers are the same after a relaunch;
- the extension's worker hears the end of a download that took longer than
  the half minute WebKit leaves an idle worker.
"""
import json
import sys
import tempfile
import threading
import time
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("extension-downloads")

MANIFEST = {
    "manifest_version": 3, "name": "Keeper", "version": "1.0", "description": "Saves files and waits for them.",
    "permissions": ["downloads"], "host_permissions": ["http://*/*"],
    "background": {"service_worker": "background.js"},
}
SHARED = """
globalThis.saved = {};
globalThis.save = async (name, url) => {
  const mine = saved[name] = { heard: [] };
  try {
    const id = mine.id = await chrome.downloads.download({ url });
    chrome.downloads.onChanged.addListener((delta) => {
      if (delta.id === id && delta.state) mine.heard.push(delta.state.current + (delta.error && delta.error.current ? " " + delta.error.current : ""));
    });
  } catch (e) { mine.error = String(e); }
};
"""
# The worker says what it hears to the server: a message to the page, or a
# write to storage, could keep it awake.
WORKER = SHARED + """
chrome.runtime.onMessage.addListener((m) => {
  if (!m.save) return;
  save("held", m.save).then(() => {
    chrome.downloads.onChanged.addListener((delta) => {
      if (delta.id === saved.held.id && delta.state) fetch(m.tell + "?" + delta.state.current, { credentials: "omit" });
    });
  });
});
"""
FILES = {
    "background.js": WORKER,
    "page.html": "<!doctype html><title>page</title><script src=page.js></script>",
    "page.js": SHARED + """
globalThis.all = [];
globalThis.listenToAll = () => {
  chrome.downloads.onCreated.addListener((item) => all.push(["created", item.id, item.url]));
  chrome.downloads.onChanged.addListener((delta) => delta.state && all.push([delta.state.current, delta.id]));
};
""",
}
GO = {"slow": threading.Event(), "held": threading.Event()}
TOLD = []


class H(BaseHTTPRequestHandler):
    def do_GET(self):
        path, _, query = self.path.partition("?")
        name = path.strip("/")
        if name == "told":
            TOLD.append((round(time.monotonic(), 1), query))
            self.send_response(204); self.send_header("Content-Length", "0"); self.end_headers()
            return
        if name in ("", "page"):
            body = b"<!doctype html><title>page</title>"
            self.send_response(200); self.send_header("Content-Type", "text/html")
            self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)
            return
        half = b"x" * 40_000
        self.send_response(200); self.send_header("Content-Type", "application/octet-stream")
        self.send_header("Content-Disposition", f'attachment; filename="{name}.bin"')
        self.send_header("Content-Length", str(2 * len(half))); self.end_headers()
        try:
            self.wfile.write(half); self.wfile.flush()
            if name == "broken":
                self.connection.shutdown(2); self.close_connection = True
                return
            # A little now and then: WebKit gives up on a minute's silence.
            sent = 0
            while name in GO and sent < 18 and not GO[name].wait(10):
                self.wfile.write(b"x"); self.wfile.flush(); sent += 1
            self.wfile.write(half[sent:])
        except OSError:
            pass

    def log_message(self, *a): pass


srv = ThreadingHTTPServer(("127.0.0.1", 0), H); srv.daemon_threads = True
threading.Thread(target=srv.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{srv.server_port}"


def poll(read, ready, seconds=15):
    end = time.monotonic() + seconds
    while True:
        got = read()
        if ready(got) or time.monotonic() >= end: return got
        time.sleep(0.1)


def ask(page, js, within=10):
    """What a promise in the extension's page comes to."""
    sv.ev(page, f"window.__said = null; Promise.resolve({js}).then((v) => window.__said = JSON.stringify([v ?? null]), (e) => window.__said = JSON.stringify([String(e)])); 0")
    said = poll(lambda: sv.ev(page, "window.__said"), bool, within)
    return json.loads(said)[0] if said else None


def search(page, **query): return ask(page, f"chrome.downloads.search({json.dumps(query)})") or []
def heard(page, name): return json.loads(sv.ev(page, f"JSON.stringify(saved[{json.dumps(name)}] || {{heard: []}})"))
def told(page): return json.loads(sv.ev(page, "JSON.stringify(all)"))
def listed(): return [f["name"] for f in sv.cmd({"do": "downloads-rows"})["completed"]]


def main():
    t = sv.T()
    with tempfile.TemporaryDirectory() as root:
        Path(root, "manifest.json").write_text(json.dumps(MANIFEST))
        for name, text in FILES.items(): Path(root, name).write_text(text)
        try:
            sv.setup(); sv.launch()
            # A list as full as it gets, all yours.
            for n in range(50): sv.cmd({"do": "downloads-hover", "keep": f"yours-{n}.txt"})
            sv.cmd({"do": "ext-folder", "path": root, "yes": True})
            found = poll(lambda: [e for e in sv.cmd({"do": "extensions"})["extensions"] if e["name"] == "Keeper" and e["loaded"]], bool, 20)
            t.ok("the extension loads", bool(found))
            site = sv.cmd({"do": "open", "url": f"{BASE}/page"})["id"]
            sv.cmd({"do": "wait", "id": site, "seconds": 10})
            page = sv.cmd({"do": "ext-page", "id": found[0]["id"], "path": "page.html"})["id"]
            sv.cmd({"do": "wait", "id": page, "seconds": 10})

            # Two at once.
            sv.ev(page, f"save('slow', '{BASE}/slow'); save('quick', '{BASE}/quick'); 0")
            quick = poll(lambda: heard(page, "quick"), lambda m: m["heard"], 10)
            slow = heard(page, "slow")
            t.ok("two at once: each has a number of its own", quick.get("id") and slow.get("id") and quick["id"] != slow["id"], (quick, slow))
            t.ok("two at once: the quick one is told done", quick["heard"] == ["complete"], quick)
            t.ok("two at once: the slow one isn't, yet", slow["heard"] == [], slow)
            item = (search(page, id=quick.get("id")) or [{}])[0]
            t.ok("its number finds it, by its web address and its path",
                 item.get("url") == f"{BASE}/quick" and str(item.get("filename")).endswith("/Downloads/quick.bin")
                 and item.get("state") == "complete" and item.get("exists") is True and item.get("fileSize") == 80_000, item)
            item = (search(page, id=slow.get("id")) or [{}])[0]
            t.ok("the slow one is found under way", item.get("state") == "in_progress" and item.get("url") == f"{BASE}/slow", item)
            GO["slow"].set()
            slow = poll(lambda: heard(page, "slow"), lambda m: m["heard"], 10)
            t.ok("let go, the slow one is told done", slow["heard"] == ["complete"], slow)
            time.sleep(1)
            t.ok("neither is told twice", heard(page, "quick")["heard"] == ["complete"] and heard(page, "slow")["heard"] == ["complete"])

            # One that fails, and one saved before anyone listens.
            start = time.monotonic()
            sv.ev(page, f"save('broken', '{BASE}/broken'); 0")
            broken = poll(lambda: heard(page, "broken"), lambda m: m["heard"], 15)
            t.ok("one the server drops is told interrupted, at once",
                 len(broken["heard"]) == 1 and broken["heard"][0].startswith("interrupted NETWORK_"), (broken, round(time.monotonic() - start, 1)))
            sv.ev(page, "save('made', URL.createObjectURL(new Blob(['march'], {type: 'text/plain'}))); 0")
            made = poll(lambda: heard(page, "made"), lambda m: m["heard"], 10)
            t.ok("a small file made in the extension is told done", made["heard"] == ["complete"], made)

            found_by = lambda **q: [i.get("filename", "").rsplit("/", 1)[-1] or i.get("url") for i in search(page, **q)]
            t.ok("search: by address", found_by(url=f"{BASE}/quick") == ["quick.bin"], found_by(url=f"{BASE}/quick"))
            t.ok("search: by words", found_by(query=["bin", "-slow"], state="complete") == ["quick.bin"], found_by(query=["bin", "-slow"], state="complete"))
            t.ok("search: by state", found_by(state="interrupted") == ["broken.bin"], found_by(state="interrupted"))
            t.ok("search: the newest one", len(search(page, limit=1, state="complete")) == 1)

            # Yours, and a private tab's.
            sv.ev(page, "listenToAll(); 0"); time.sleep(1)
            sv.ev(site, "location.href = '/mine'; 0")
            all_ = poll(lambda: told(page), lambda a: any(x[0] == "complete" for x in a), 10)
            t.ok("your own download is told, started and done",
                 [x[0] for x in all_] == ["created", "complete"] and all_[0][2] == f"{BASE}/mine" and all_[0][1] == all_[1][1], all_)
            before = told(page)
            private = sv.cmd({"do": "open", "url": f"{BASE}/page", "private": True})["id"]
            sv.cmd({"do": "wait", "id": private, "seconds": 10})
            sv.ev(private, "location.href = '/secret'; 0")
            folder = Path(sv.SUPPORT) / "Downloads"
            saved = poll(lambda: (folder / "secret.bin").exists() and (folder / "secret.bin").stat().st_size == 80_000, bool, 10)
            time.sleep(1)
            t.ok("a private tab's is saved, and told to nobody", saved and told(page) == before and not search(page, query=["secret"]), (saved, told(page)))

            # Off the list.
            gone = ask(page, f"chrome.downloads.erase({{id: {quick.get('id')}}})")
            t.ok("erase: its own file goes from the list and stays on disk",
                 gone == [quick.get("id")] and "quick.bin" not in listed() and (folder / "quick.bin").exists(), gone)
            mine = (search(page, url=f"{BASE}/mine") or [{}])[0].get("id")
            t.ok("erase: none of yours", mine and ask(page, f"chrome.downloads.erase({{id: {mine}}})") == [] and "mine.bin" in listed(), mine)

            # The numbers, a launch later.
            numbers = {i["filename"]: i["id"] for i in search(page, state="complete")}
            time.sleep(1); sv.quit(); sv.launch()
            poll(lambda: [e for e in sv.cmd({"do": "extensions"})["extensions"] if e["name"] == "Keeper" and e["loaded"]], bool, 20)
            site = sv.cmd({"do": "open", "url": f"{BASE}/page"})["id"]
            sv.cmd({"do": "wait", "id": site, "seconds": 10})
            page = sv.cmd({"do": "ext-page", "id": found[0]["id"], "path": "page.html"})["id"]
            sv.cmd({"do": "wait", "id": page, "seconds": 10})
            again = {i["filename"]: i["id"] for i in search(page, state="complete")}
            # The list holds fifty, less the one just erased.
            t.ok("relaunched: every file has the number it had", len(again) == 49 and again == numbers,
                 (len(numbers), len(again), {k: (numbers.get(k), v) for k, v in again.items() if numbers.get(k) != v}))

            # The worker's own, longer than it is left idle for. A worker's
            # first start is let live longer than later ones, and nothing
            # here wakes it: the page only sends it off.
            sv.ev(page, f"chrome.runtime.sendMessage({{save: '{BASE}/held', tell: '{BASE}/told'}}); 0")
            time.sleep(75)
            GO["held"].set()
            poll(lambda: TOLD, bool, 15)
            t.ok("the worker hears the end of one that took 75 seconds", [w for _, w in TOLD] == ["complete"], TOLD)
        finally:
            for go in GO.values(): go.set()
            t.done(); sv.finish(); srv.shutdown()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
