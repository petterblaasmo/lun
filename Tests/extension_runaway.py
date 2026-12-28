#!/usr/bin/env python3
"""An extension stuck in a loop is slowed, restarted and then paused; a busy
one never is (#1785, #1804) — in a hidden probe.

For now the brake only counts and logs (ExtensionLedger.acts, off for its
first release). The app says which way it was built, and this checks that way:
the loops are then left running, not slowed, restarted or paused, and seen to
pass the limit. What follows is for the day it is on.

Build first (`./build.sh`), then `python3 Tests/extension_runaway.py`. Same
harness as split_view.py: started hidden in a world of its own, removed
afterwards. Takes about five minutes. Another build can be named:
`python3 Tests/extension_runaway.py path/to/Lun.app`.

Four made-up extensions, one at a time:

- "Broken worker", the shape React Developer Tools was in: its worker fails
  as it starts, and its script in every page connects again as soon as its
  port closes. Held back by the page's own side of the shim within a second
  or two, so it is never restarted or paused.
- "Looper": its script opens and closes ports of its own without end, two
  thousand a second from each of two tabs, which nothing in the page holds
  back. Restarted, then paused within a minute or so; what it had stored is
  still there once it is switched on again. Its tabs answer afterwards: on a
  busy Mac WebKit may give up their processes too.
- "Flat out": its worker sends messages to no app as fast as it can and waits
  for none, until WebKit gives its process up (50,000 of its messages waiting
  for Lun) and Lun hears no more of it while it runs on. Its process is
  ended, and it is restarted and paused all the same.
- "Busy but honest": three ports in each of thirteen frames, messages both
  ways and calls to Lun's own APIs, in thirty tabs opened at once and four
  reloaded every second for as long as the looper took. Left alone.
"""
import ctypes
import json
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

if len(sys.argv) > 1: sv.APP = str(Path(sys.argv[1]).resolve())
sv.use("ext-runaway")
work = Path(tempfile.mkdtemp(prefix="lun-runaway-"))

# A page in a tight loop answers no question: it says how far it is here,
# as /count/<page>/<how many>.
heard = {}
plain = sv.H.do_GET
def framed(self):
    if self.path.startswith("/count/"):
        page, n = self.path.split("/")[2:4]; heard[page] = max(heard.get(page, 0), int(n))
    if not self.path.startswith("/framed"): return plain(self)
    body = ("<!doctype html><title>framed</title>" + "".join(f"<iframe src='/f{n}'></iframe>" for n in range(12))).encode()
    self.send_response(200); self.send_header("Content-Type", "text/html"); self.send_header("Content-Length", str(len(body)))
    self.end_headers(); self.wfile.write(body)
sv.H.do_GET = framed

# What a process has used of the CPU and holds, as Activity Monitor says it.
lib = ctypes.CDLL("/usr/lib/libproc.dylib")
class Timebase(ctypes.Structure): _fields_ = [("n", ctypes.c_uint32), ("d", ctypes.c_uint32)]
base = Timebase(); ctypes.CDLL(None).mach_timebase_info(ctypes.byref(base))
def usage(pid=None):
    b = (ctypes.c_uint64 * 40)(); lib.proc_pid_rusage(int(pid or sv.pids()[0]), 2, ctypes.byref(b))
    return (b[2] + b[3]) * base.n / base.d / 1e9, b[9] / 1e6
def pages():
    """This Lun's page processes, and what each has used of the CPU."""
    me = int(sv.pids()[0]); found = {}
    for line in subprocess.run(["ps", "-axo", "pid=,command="], capture_output=True, text=True).stdout.splitlines():
        pid, _, command = line.strip().partition(" ")
        if "WebKit.WebContent" in command and ctypes.CDLL(None).responsibility_get_pid_responsible_for_pid(int(pid)) == me: found[pid] = usage(pid)[0]
    return found

RECONNECT = """let n = 0; const said = document.documentElement.dataset;
const go = () => { said.n = ++n; chrome.runtime.connect({ name: 'proxy' }).onDisconnect.addListener(go); };
go();"""
LOOP = """let n = 0; const start = performance.now(), ch = new MessageChannel();
ch.port1.onmessage = () => {
  if (n < (performance.now() - start) * 2) for (let i = 0; i < 10; i++) {
    if (++n % 500 === 0) fetch('/count' + location.pathname + '/' + n).catch(() => {});
    chrome.runtime.connect({ name: 'x' }).disconnect();
  }
  ch.port2.postMessage(0);
};
ch.port2.postMessage(0);"""
KEEPS = """chrome.runtime.onConnect.addListener(() => {});
chrome.runtime.onMessage.addListener((m, s, reply) => { chrome.storage.local.get('mine').then((v) => reply(v.mine || '')); return true; });
chrome.runtime.onInstalled.addListener((d) => { if (d.reason === 'install') chrome.storage.local.set({ mine: 'still here' }); });"""
# A flood, then a steady stream: it holds no more than it must for the check.
FLOOD = """let n = 0, last = 0; const ch = new MessageChannel();
ch.port1.onmessage = () => {
  const now = performance.now();
  if (n < 150000 || now - last >= 5) {
    last = now;
    for (let i = 0; i < 10; i++, n++) chrome.runtime.sendNativeMessage('no.such.host', {}).catch(() => {});
  }
  ch.port2.postMessage(0);
};
ch.port2.postMessage(0);"""
HONEST = """for (let i = 0; i < 3; i++) {
  const port = chrome.runtime.connect({ name: 'port ' + i });
  port.onMessage.addListener((m) => { if (m.n < 5) port.postMessage({ n: m.n + 1 }); });
  port.postMessage({ n: 0 });
}"""
ANSWERS = """chrome.runtime.onConnect.addListener((port) => {
  port.onMessage.addListener((m) => port.postMessage({ n: m.n }));
  if (port.name === 'port 0') { chrome.tabs.query({}); chrome.tabGroups.query({}); }
});"""

def add(name, page, worker, frames=False):
    folder = work / name; folder.mkdir()
    (folder / "manifest.json").write_text(json.dumps({
        "manifest_version": 3, "name": name, "version": "1.0", "description": "Made up for a test",
        "permissions": ["storage", "tabs", "tabGroups", "nativeMessaging"], "background": {"service_worker": "worker.js"},
        "content_scripts": [{"matches": ["<all_urls>"], "js": ["page.js"], "run_at": "document_start", "all_frames": frames}]}))
    (folder / "page.js").write_text(page); (folder / "worker.js").write_text(worker)
    (folder / "own.html").write_text("<!doctype html><title>own</title>")
    sv.cmd({"do": "ext-folder", "path": str(folder), "yes": True})
    for _ in range(80):
        if any(e["name"] == name and e["loaded"] for e in sv.cmd({"do": "extensions"})["extensions"]): return
        time.sleep(0.25)
def now(name): return next((e for e in sv.cmd({"do": "extensions"})["extensions"] if e["name"] == name), {})
def loops(e): return any("loop" in r for r in e["reported"])
def costs(name): return now(name).get("costs") or {}
def tabs(n, page): return [sv.cmd({"do": "open", "url": f"{sv.BASE}/{page}{i}"})["id"] for i in range(n)]
def count(ids): return sum(int(sv.ev(i, "document.documentElement.dataset.n") or 0) for i in ids)
def answers(id):
    """Shown first: a page whose process went behind another tab loads then."""
    sv.cmd({"do": "select", "id": id})
    until = time.time() + 45
    while time.time() < until:
        try: return sv.ev(id, "1 + 1") == 2
        except RuntimeError: time.sleep(1)
    return False
def close(ids):
    for i in ids: sv.cmd({"do": "close", "id": i})
def watch(name, count, seconds, until=lambda e: False):
    """Every five seconds: what it did meanwhile. How long until `until`."""
    start = time.time(); before = count(); cpu, _ = usage(); worst = 0
    while time.time() - start < seconds:
        at = time.time()
        while time.time() - at < 5:
            time.sleep(0.25)
            e = now(name)
            if until(e): break
        each = count(); used, held = usage(); took = time.time() - at
        worst = max(worst, (each - before) / took)
        print(f"        {time.time() - start:4.0f} s  {(each - before) / took:6.0f} connects/s  Lun {100 * (used - cpu) / took:4.0f} % CPU  {held:5.0f} MB", flush=True)
        before, cpu = each, used
        if until(e): break
    return time.time() - start, worst

def main():
    t = sv.T()
    sv.setup(); sv.launch()
    try:
        print("Broken worker, four tabs", flush=True)
        add("Broken worker", RECONNECT, ";)) this does not parse ((")
        ids = tabs(4, "broken")
        watch("Broken worker", lambda: count(ids), 25)
        before = count(ids); time.sleep(10); rate = (count(ids) - before) / 10
        e = now("Broken worker"); acts = e["costs"]["acts"]
        print(f"        the brake {'acts' if acts else 'only logs'}", flush=True)
        if acts: t.ok("held back in the page: under two connects a second from four tabs", rate < 2, f"{rate}/s")
        else: t.ok("not held back, and seen to pass the limit", rate > 20 and e["costs"]["passed"] > 0, f"{rate}/s {e['costs']}")
        t.ok("neither restarted nor paused for it", e["enabled"] and not e.get("paused") and not any("loop" in r for r in e["reported"]), str(e.get("reported")))
        close(ids); sv.cmd({"do": "ext-remove", "id": e["id"], "yes": True})

        print("Looper, two tabs", flush=True)
        add("Looper", LOOP, KEEPS)
        time.sleep(2)
        ids = tabs(2, "looper")
        took, worst = watch("Looper", lambda: sum(heard.values()), 90 if acts else 45, lambda e: not e.get("enabled", True))
        if not acts:
            e = now("Looper")
            t.ok(f"seen to pass the limit at {worst:.0f} connects a second", e["costs"]["passed"] > 0, str(e["costs"]))
            t.ok("neither restarted nor paused", e["enabled"] and e["loaded"] and not e.get("paused") and not loops(e), str(e))
            close(ids); sv.cmd({"do": "ext-remove", "id": e["id"], "yes": True})
        else:
            e = now("Looper"); said = sv.sp("state")["announced"]
            t.ok(f"paused after {took:.0f} s of about {worst:.0f} connects a second", not e["enabled"], str(e))
            t.ok("restarted first", any("loop" in r for r in e["reported"]), str(e["reported"]))
            t.ok("its row has the pace to tell", (e.get("paused") or 0) > 500, str(e.get("paused")))
            t.ok("the window said so once", said == "Looper was paused: it was stuck in a loop", said)
            cpu, _ = usage(); time.sleep(10); used, _ = usage()
            print(f"        paused: Lun {10 * (used - cpu):4.0f} % CPU", flush=True)
            t.ok("Lun is at rest again", (used - cpu) / 10 < 0.25, f"{100 * (used - cpu) / 10:.0f} %")
            t.ok("its tabs answer", all(answers(i) for i in ids))
            close(ids)
            sv.cmd({"do": "ext-enable", "id": e["id"], "on": True})
            for _ in range(40):
                e = now("Looper")
                if e["loaded"]: break
                time.sleep(0.25)
            t.ok("the switch brings it back, with nothing held against it", e["enabled"] and e["loaded"] and not e.get("paused"), str(e))
            page = sv.cmd({"do": "ext-page", "id": e["id"], "path": "own.html"}).get("id")
            kept = None
            for _ in range(40):
                time.sleep(0.25)
                # It has nothing to answer with until the page is there.
                try: kept = page and sv.ev(page, "globalThis.chrome?.storage && chrome.storage.local.get('mine').then((v) => { document.title = v.mine || 'gone' }), document.title")
                except RuntimeError: continue
                if kept in ("still here", "gone"): break
            t.ok("what it had stored is still there", kept == "still here", str(kept))
            if page: close([page])
            sv.cmd({"do": "ext-remove", "id": e["id"], "yes": True})

        print("Busy but honest, thirty tabs at once and four reloaded every second", flush=True)
        add("Busy but honest", HONEST, ANSWERS, frames=True)
        ids = tabs(30, "framed")
        start = time.time(); quiet = True
        while time.time() - start < 45:
            for i in ids[-4:]: sv.cmd({"do": "eval", "id": i, "js": "location.reload()"})
            time.sleep(1)
            quiet = quiet and now("Busy but honest")["enabled"]
        e = now("Busy but honest")
        print(f"        {costs('Busy but honest')}", flush=True)
        t.ok("never restarted or paused", quiet and e["enabled"] and not e.get("paused") and not any("loop" in r for r in e["reported"]), str(e["reported"]))

        if not acts:
            # Last: what WebKit gave up runs on until this Lun quits.
            print("Flat out, its worker alone", flush=True)
            add("Flat out", "", FLOOD)
            watch("Flat out", lambda: costs("Flat out").get("asks") or 0, 90, lambda e: (e.get("costs") or {}).get("passed"))
            e = now("Flat out")
            t.ok("seen to pass the limit, or to be given up by WebKit", (e["costs"].get("passed") or 0) > 0, str(e["costs"]))
            t.ok("neither restarted nor paused", e["enabled"] and not e.get("paused") and not loops(e), str(e))
        else:
            print("Flat out, its worker alone", flush=True)
            add("Flat out", "", FLOOD)
            took, _ = watch("Flat out", lambda: costs("Flat out").get("asks") or 0, 150, lambda e: not e.get("enabled", True))
            e = now("Flat out")
            t.ok(f"paused after {took:.0f} s, restarted first", not e["enabled"] and (e.get("paused") or 0) > 500 and any("loop" in r for r in e["reported"]), str(e))
            time.sleep(5); cpu, _ = usage(); busy = pages(); time.sleep(5); used, _ = usage()
            t.ok("nothing of it runs on", (used - cpu) / 5 < 0.25 and not any(b - a > 2.5 for a, b in ((busy.get(p, 0), c) for p, c in pages().items())), f"{busy} {pages()}")
            sv.cmd({"do": "ext-remove", "id": e["id"], "yes": True})
    finally:
        sv.finish(); shutil.rmtree(work, ignore_errors=True)
    t.done()
    sys.exit(1 if t.failed else 0)

if __name__ == "__main__": main()
