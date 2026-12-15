#!/usr/bin/env python3
"""A worker WebKit started again doesn't put its big scripts into pages that
already ran them (#1562), in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/extension_wake_inject.py`.
A world of its own with split_view.py's harness, started hidden; everything
is removed afterwards. Takes about three minutes: WebKit puts an idle worker
to sleep after half a minute, and it is done twice.

Bitwarden injects its 1.8 MB autofill script into every frame of every tab
each time its worker starts, and WebKit stops and starts the worker every
minute or two: each copy stays for as long as the page is open. A local
extension does the same with a script of 1.8 MB and a small one, in a page
with a frame. A second page wakes the sleeping worker with a message.

Checked: every start sends the small one; the big one runs once in each
frame however often the worker starts; a page loaded again, and a page
opened while the worker slept, get it; what executeScript answers still has
an entry for each frame; and the big one runs again when the worker, up for
longer than half a minute, asks for it.
"""
import json
import shutil
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("ext-wake-inject")
work = Path(tempfile.mkdtemp(prefix="lun-wake-inject-"))
NAME = "WakeInject"
COUNT = "(() => { const d = document.documentElement.dataset; d.%s = Number(d.%s || 0) + 1; })();\n"
FILES = {
    "manifest.json": json.dumps({
        "manifest_version": 3, "name": NAME, "version": "1.0", "background": {"service_worker": "bg.js"},
        "permissions": ["scripting", "storage", "tabs"], "host_permissions": ["http://127.0.0.1/*"],
        "content_scripts": [{"matches": ["http://127.0.0.1/*"], "js": ["content.js"], "all_frames": True}],
    }),
    "bg.js": """
const started = crypto.randomUUID();
const inject = async (tabId, file) => (await chrome.scripting.executeScript({ target: { tabId, allFrames: true }, files: [file] })).map((r) => r.frameId).length;
const everywhere = async () => {
  const frames = {};
  for (const tab of await chrome.tabs.query({ url: "http://127.0.0.1/*" })) {
    frames[new URL(tab.url).pathname] = [await inject(tab.id, "big.js"), await inject(tab.id, "small.js")];
  }
  return frames;
};
const swept = everywhere();
chrome.runtime.onMessage.addListener((m, sender, reply) => {
  (m === "again" ? everywhere() : swept).then((frames) => reply({ started, frames }), (e) => reply({ error: String(e) }));
  return true;
});
""",
    "big.js": COUNT % ("big", "big") + "//" + "x" * 1_800_000 + "\n",
    "small.js": COUNT % ("small", "small"),
    "content.js": """
if (location.pathname === "/waker") chrome.runtime.sendMessage(location.search.slice(1)).then((r) => {
  document.documentElement.dataset.told = JSON.stringify(r);
});
""",
}


class Pages(sv.H):
    def do_GET(self):
        if self.path.split("?")[0] != "/framed": return super().do_GET()
        body = b"<!doctype html><title>framed</title><p>framed<iframe src='/inside'></iframe>"
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


sv.srv.RequestHandlerClass = Pages
RAN = """JSON.stringify([document, document.querySelector('iframe').contentDocument].map((d) => {
  const s = d.documentElement.dataset; return [Number(s.big || 0), Number(s.small || 0)]; }))"""


def opened(url):
    tab = sv.cmd({"do": "open", "url": url})["id"]
    sv.cmd({"do": "wait", "id": tab, "seconds": 10})
    return tab


def wake(how="hello", within=30):
    """Another page says something to the worker → what it answered."""
    tab = opened(f"{sv.BASE}/waker?{how}")
    end, got = time.time() + within, None
    while time.time() < end and not got:
        got = sv.ev(tab, "document.documentElement.dataset.told || null")
        time.sleep(0.25)
    sv.cmd({"do": "close", "id": tab})
    return json.loads(got) if got else {}


def main():
    t = sv.T()
    folder = work / "ext"
    folder.mkdir()
    for name, body in FILES.items(): (folder / name).write_text(body)
    try:
        sv.setup()
        sv.launch()
        page = opened(f"{sv.BASE}/framed")
        ran = lambda: json.loads(sv.ev(page, RAN))
        sv.cmd({"do": "ext-folder", "path": str(folder), "yes": True})
        for _ in range(60):
            if any(x["name"] == NAME and x["loaded"] for x in sv.cmd({"do": "extensions"})["extensions"]): break
            time.sleep(0.25)
        first = wake()
        before = ran()
        t.ok("the first start puts both in the page and its frame", before == [[1, 1], [1, 1]], before)

        time.sleep(45)
        second = wake()
        after = ran()
        print(f"       runs (big, small) in the page and its frame: {before} → {after}")
        t.ok("WebKit stopped the worker and started it again", first.get("started") and second.get("started") not in (None, first["started"]), second)
        t.ok("the start after that sends the small one again", [n[1] for n in after] == [2, 2], after)
        t.ok("and the big one not", [n[0] for n in after] == [1, 1], after)
        t.ok("with an answer for every frame still", second.get("frames", {}).get("/framed") == [2, 2], second)

        sv.ev(page, "location.reload(); 1")
        late = opened(f"{sv.BASE}/framed?late")
        time.sleep(45)
        third = wake()
        t.ok("the worker started once more", third.get("started") not in (None, second.get("started")), third)
        t.ok("a page loaded again gets the big one", [n[0] for n in ran()] == [1, 1], ran())
        fresh = json.loads(sv.ev(late, RAN))
        t.ok("and so does one opened while the worker slept", [n[0] for n in fresh] == [1, 1], fresh)
        sv.cmd({"do": "close", "id": late})

        # Kept awake past its first half minute, asked outright.
        for _ in range(4):
            time.sleep(9)
            up = wake()
        again = wake("again")
        t.ok("the worker has been up since", up.get("started") == third.get("started") == again.get("started"), again)
        t.ok("asked later than half a minute after it started, the big one runs again", [n[0] for n in ran()] == [2, 2], ran())
    finally:
        sv.finish()
        shutil.rmtree(work, ignore_errors=True)
    return t


if __name__ == "__main__":
    result = main()
    result.done()
    sys.exit(1 if result.failed else 0)
