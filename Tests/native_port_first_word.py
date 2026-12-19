#!/usr/bin/env python3
"""A worker's port to an app that speaks first, heard by a listener that
lets go of itself on that first word (#1641: 1Password's worker crashed
its process on the app's first message, started again, and crashed again,
every 0.8 s), in a hidden probe.

Build first (`./build.sh debug`), then `python3 Tests/native_port_first_word.py`.
It runs a copy of build/Lun.app under a bundle id of its own, in a world
of its own with split_view.py's harness, started hidden; the copy, its
WebKit folders and the world are removed afterwards.

WebKit before macOS 26.6 walks a port's listeners in place as it calls
them, and one that removes itself while a second is there leaves an empty
slot that WebKit then calls. The shim's own listener on a port to an app
made that second one. Here the host says hello the moment it starts, and
the worker hears it with a one-time listener beside its main one. Checked:

- the worker hears the hello once, and what follows with its main listener;
- the worker started once, and its host once (no restart loop);
- the log never says the worker started again.

The crash itself needs WebKit 7624.2 (macOS 26.5); on 26.6 and later this
checks that the one-listener path delivers as Chrome would.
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

sv.use("native-port-first-word")
BUNDLE = "com.lunbrowser.lun.nativeportfirstword"
HOST = "com.lunbrowser.lun.probe.firstword"
work = Path(tempfile.mkdtemp(prefix="search-nativeportfirstword-"))
log = work / "host.log"

# The host: says hello before it reads anything, as 1Password's does, then
# echoes each message.
HOST_SCRIPT = f"""#!/usr/bin/python3 -I
import json, os, signal, struct, sys, time
LOG = {str(log)!r}
def note(s):
    with open(LOG, "a") as f: f.write(json.dumps({{"pid": os.getpid(), "t": time.time(), "what": s}}) + "\\n")
def say(m):
    out = json.dumps(m).encode()
    sys.stdout.buffer.write(struct.pack("<I", len(out)) + out); sys.stdout.buffer.flush()
note("start")
signal.signal(signal.SIGTERM, lambda *a: (note("term"), sys.exit(0)))
say({{"hello": "from the app"}})
while True:
    head = sys.stdin.buffer.read(4)
    if len(head) < 4:
        note("eof"); break
    m = json.loads(sys.stdin.buffer.read(struct.unpack("<I", head)[0]))
    note("got " + json.dumps(m))
    say({{"echo": m}})
"""

FILES = {
    "manifest.json": json.dumps({
        "manifest_version": 3, "name": "FirstWord", "version": "1.0",
        "background": {"service_worker": "bg.js"},
        "permissions": ["storage", "nativeMessaging"],
    }),
    # Asked by a page of its own ("go"), opens one port and listens on it
    # twice: once for the app's hello, which then lets go of itself, and
    # for good. It never posts until the hello is heard.
    "bg.js": f"""
const started = Date.now();
chrome.storage.local.get("starts").then(v => chrome.storage.local.set({{ starts: (v.starts || 0) + 1 }}));
const heard = [];
const note = (what) => {{ heard.push(what); chrome.storage.local.set({{ heard }}); }};
let port = null;
chrome.runtime.onMessage.addListener((m, s, reply) => {{
  if (m === "go" && !port) {{
    port = chrome.runtime.connectNative({HOST!r});
    const once = (m) => {{ port.onMessage.removeListener(once); note("once " + JSON.stringify(m)); port.postMessage({{ n: "after hello" }}); }};
    port.onMessage.addListener(once);
    port.onMessage.addListener((m) => note("main " + JSON.stringify(m)));
    port.onDisconnect.addListener(() => note("gone"));
  }}
  reply(started);
}});
""",
    "page.html": "<!doctype html><p>page</p>",
}


def probe_copy():
    """build/Lun.app under a bundle id of its own, signed ad hoc."""
    app = work / "Lun.app"
    shutil.copytree(Path(sv.ROOT, "build", "Lun.app"), app, symlinks=True)
    subprocess.run(["/usr/libexec/PlistBuddy", "-c", f"Set :CFBundleIdentifier {BUNDLE}", str(app / "Contents/Info.plist")], check=True)
    (app / "Contents/embedded.provisionprofile").unlink(missing_ok=True)
    subprocess.run(["codesign", "-f", "-s", "-", "--entitlements", str(Path(sv.ROOT, "Search.entitlements")), "--deep", str(app)],
                   check=True, capture_output=True)
    return str(app)


def stored(tid):
    key = f"__r{int(time.time() * 1000)}"
    sv.ev(tid, f"window.{key}=null;chrome.storage.local.get(null).then(v=>window.{key}=JSON.stringify(v));1")
    for _ in range(20):
        value = sv.ev(tid, f"window.{key}")
        if value:
            return json.loads(value)
        time.sleep(0.25)
    return {}


def opened(ext_id):
    """A page of the extension's own, once its chrome.runtime is there."""
    tid = sv.cmd({"do": "ext-page", "id": ext_id, "path": "page.html"})["id"]
    for _ in range(40):
        try:
            if sv.ev(tid, "typeof chrome !== 'undefined' && !!chrome.runtime && document.readyState === 'complete'"):
                return tid
        except RuntimeError:
            pass
        time.sleep(0.25)
    return tid


def notes():
    if not log.exists():
        return []
    return [json.loads(line) for line in log.read_text().splitlines() if line.strip()]


def main():
    t = sv.T()
    folder = work / "ext"
    folder.mkdir()
    for name, body in FILES.items():
        (folder / name).write_text(body)
    program = work / "host.py"
    program.write_text(HOST_SCRIPT)
    program.chmod(0o755)
    sv.APP = probe_copy()
    hosts = Path(sv.SUPPORT) / "NativeMessagingHosts"
    try:
        sv.setup()
        hosts.mkdir(parents=True, exist_ok=True)
        since = time.strftime("%Y-%m-%d %H:%M:%S")
        sv.launch()
        sv.cmd({"do": "ext-folder", "path": str(folder), "yes": True})
        ext = None
        for _ in range(60):
            ext = next((x for x in sv.cmd({"do": "extensions"})["extensions"] if x["name"] == "FirstWord" and x["loaded"]), None)
            if ext:
                break
            time.sleep(0.25)
        t.ok("the extension loads", ext is not None)
        if not ext:
            return t
        (hosts / f"{HOST}.json").write_text(json.dumps({
            "name": HOST, "description": "probe", "path": str(program), "type": "stdio",
            "allowed_origins": [f"chrome-extension://{ext['id']}/"],
        }))
        page = opened(ext["id"])
        sv.ev(page, "chrome.runtime.sendMessage('go').catch(() => {});1")
        got = {}
        for _ in range(20):
            got = stored(page)
            if any(h.startswith("main ") and "after hello" in h for h in got.get("heard", [])):
                break
            time.sleep(0.5)
        # Long enough for a crashing worker to have started again several times.
        time.sleep(5)
        got = stored(page)
        heard = got.get("heard", [])
        t.ok("the one-time listener hears the app's hello, once",
             [h for h in heard if h.startswith("once ")] == ['once {"hello":"from the app"}'], (heard, notes()))
        t.ok("the main listener hears the hello and the answer",
             'main {"hello":"from the app"}' in heard and 'main {"echo":{"n":"after hello"}}' in heard, heard)
        t.ok("the port stays open", "gone" not in heard, heard)
        t.ok("the worker started once", got.get("starts") == 1, got)
        starts = [n for n in notes() if n["what"] == "start"]
        t.ok("its host started once", len(starts) == 1, notes())
        app = ",".join(sorted(sv.started))
        said = subprocess.run(["/usr/bin/log", "show", "--start", since, "--style", "compact", "--predicate",
                               f'subsystem == "com.lunbrowser.lun" AND category == "ExtensionNative" AND processID IN {{{app}}}'],
                              capture_output=True, text=True).stdout
        lines = [l for l in said.splitlines() if "ExtensionNative" in l]
        t.ok("the log never says the worker started again", not any("worker started again" in l for l in lines), lines)
        t.ok("nor that a process ended", not any("process ended" in l for l in lines), lines)
    finally:
        sv.finish()
        for kind in ("WebKit", "Caches", "HTTPStorages"):
            shutil.rmtree(Path.home() / "Library" / kind / BUNDLE, ignore_errors=True)
        shutil.rmtree(work, ignore_errors=True)
    return t


if __name__ == "__main__":
    t = main()
    t.done()
    sys.exit(1 if t.failed else 0)
