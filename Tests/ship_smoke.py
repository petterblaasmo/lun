#!/usr/bin/env python3
"""A Lun built as the one people download is, opened and used as they and
their agents use it, with no bench to drive it.

The other probes drive a dev build through its bench, which a release leaves
out (`#if BENCH`), so none of them runs what is shipped. This one does. Build
it that way first, under the dev build's own identifier:

    SEARCH_BENCH=0 ./build.sh && python3 Tests/ship_smoke.py

It is started hidden in a world of its own with `bench` written true in its
settings, as every probe's is, and quit; everything is removed afterwards.

Checked: nothing of the bench is in the binary, and it opens no socket for
one. A link opens and is in the session. The app's own helper
(Contents/Helpers/lun mcp) answers as Claude Code would ask it: the
handshake and the tools. A tab asked for waits for the person: no answer,
nothing fetched, no tab. Nobody says yes here, and there is no way to: what
an agent does once allowed is Tests/agent_control.py's, on a dev build.
Quitting ends it, with nothing in the crash log and the session kept.

On a dev build the checks on the bench fail and the rest pass.
"""

import json
import os
import re
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("ship-smoke")
BENCH_SOCK = sv.SOCK
# What launch() waits for and holding() goes by: the bench's isn't there.
sv.SOCK = f"{sv.SUPPORT}/Agent/agent.sock"
CONTENTS = Path(sv.APP) / "Contents"
SOURCES = sv.ROOT / "Sources" / "Search"
t = sv.T()
fetched = []


class Page(BaseHTTPRequestHandler):
    def do_GET(self):
        fetched.append(self.path)
        body = f"<!doctype html><title>{self.path.strip('/')}</title><p>{self.path}".encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a):
        pass


# The bench hides a test run that comes on screen (Bench.watchScreens). With
# none in the app, this does: it ends any Lun of this build, but those named
# to it, that has a window there, and says so.
GUARD = """
ObjC.import("AppKit"); ObjC.import("CoreGraphics");
function run(argv) {
    const app = argv[0], others = argv.slice(1).map(Number);
    for (;;) {
        const shown = new Set(ObjC.deepUnwrap(ObjC.castRefToObject($.CGWindowListCopyWindowInfo(
            $.kCGWindowListOptionOnScreenOnly, 0))).map(w => w.kCGWindowOwnerPID));
        for (const pid of shown) {
            if (others.includes(pid)) continue;
            const one = $.NSRunningApplication.runningApplicationWithProcessIdentifier(pid);
            if (one.isNil() || one.bundleURL.isNil() || ObjC.unwrap(one.bundleURL.path) !== app) continue;
            one.forceTerminate;
            return "Lun came on screen";
        }
        delay(0.1);
    }
}
"""


def until(check, within=30):
    end = time.time() + within
    while time.time() < end:
        try:
            if check():
                return True
        except (OSError, ValueError, KeyError):
            pass
        time.sleep(0.1)
    return False


def written(files):
    """The longer texts written out in these files: short ones are kept in
    the code itself, where nothing finds them."""
    return {text for file in files for text in re.findall(r'"([^"\\\n]{24,})"', file.read_text())}


def bench_in(binary):
    """What the binary has of the files a release leaves out: their names,
    and texts that no other file has. And the share found, the same way, of
    some texts of the files it does have: finding none of the bench's says
    nothing if those aren't found either."""
    files = sorted(SOURCES.rglob("*.swift"))
    out = [file for file in files if file.read_text().startswith("#if BENCH\n")]
    kept = [file for file in files if file not in out]
    rest = "\n".join(file.read_text() for file in kept)
    names = [f"Search/{file.name}" for file in out] + ["_TtC6Search5Bench"]
    texts = [text for text in written(out) if text not in rest]
    known = sorted(written(kept))[::10]
    has = lambda text: text.encode() in binary
    return out, [x for x in names + sorted(texts) if has(x)], sum(map(has, known)) / len(known)


class Agent:
    """Claude Code's side of the helper: one JSON-RPC message a line."""

    def __init__(self):
        self.helper = subprocess.Popen([str(CONTENTS / "Helpers" / "lun"), "mcp", "--world", sv.W],
                                       stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
        self.answers = {}
        threading.Thread(target=self.read, daemon=True).start()

    def read(self):
        for line in self.helper.stdout:
            answer = json.loads(line)
            self.answers[answer.get("id")] = answer

    def ask(self, n, method, within=20, **params):
        """The answer's result, or nothing if none came in time."""
        self.helper.stdin.write(json.dumps({"jsonrpc": "2.0", "id": n, "method": method, "params": params}) + "\n")
        self.helper.stdin.flush()
        until(lambda: n in self.answers, within)
        return self.answers.get(n, {}).get("result", {})

    def leave(self):
        self.helper.stdin.close()
        try:
            self.helper.wait(10)
        except subprocess.TimeoutExpired:
            self.helper.kill()


def quit(pid):
    """As the Dock's Quit does. False if it had to be ended."""
    subprocess.run(["osascript", "-l", "JavaScript", "-e",
                    f'ObjC.import("AppKit"); $.NSRunningApplication.runningApplicationWithProcessIdentifier({pid}).terminate'],
                   capture_output=True, timeout=30)
    if until(lambda: pid not in sv.running(), 20):
        return True
    subprocess.run(["kill", "-9", pid])
    return False


def addresses():
    return [tab["url"] for tab in sv.session()["tabs"]]


def main():
    out, found, known = bench_in((CONTENTS / "MacOS" / "Lun").read_bytes())
    t.ok("a text of Lun's own is found in the binary by looking for it", known > 0.5, f"{known:.0%}")
    t.ok("nothing of the bench is in the binary", out and not found,
         f"{len(found)} of its names and texts, {found[:3]}: build it with SEARCH_BENCH=0 ./build.sh")

    server = ThreadingHTTPServer(("127.0.0.1", 0), Page)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    base = f"http://127.0.0.1:{server.server_port}"
    guard = agent = None
    try:
        # The link in a tab, which the session keeps: a small window isn't.
        sv.setup(agents=True, **{"links.little": False})
        guard = subprocess.Popen(["osascript", "-l", "JavaScript", "-e", GUARD, sv.APP, *sv.running()],
                                 stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        sv.launch(link=f"{base}/link")
        pids = sv.pids()
        t.ok("it opens, listening for agents", len(pids) == 1, pids)
        if not pids:
            return
        t.ok("and no socket for the bench, though its settings ask for one", not os.path.exists(BENCH_SOCK))
        t.ok("a link opens", until(lambda: "/link" in fetched), fetched)

        agent = Agent()
        hello = agent.ask(1, "initialize", protocolVersion="2025-06-18", capabilities={}, clientInfo={"name": "claude-code"})
        t.ok("the helper answers the handshake", hello.get("serverInfo", {}).get("name") == "lun", hello)
        tools = [tool["name"] for tool in agent.ask(2, "tools/list").get("tools", [])]
        t.ok("and names its tools", {"open_tab", "read_page", "click", "disconnect"} <= set(tools), tools)
        early = agent.ask(3, "tools/call", within=6, name="open_tab", arguments={"url": f"{base}/agent"})
        t.ok("a tab asked for waits for the person", not early and agent.helper.poll() is None, early)
        t.ok("and nothing is fetched meanwhile", "/agent" not in fetched, fetched)
        agent.leave()

        t.ok("never on screen", guard.poll() is None, guard.poll() is not None and guard.communicate())
        t.ok("it quits when asked", quit(pids[0]))
        t.ok("with nothing in the crash log", not os.path.exists(f"{sv.SUPPORT}/crash.log"))
        t.ok("and the session kept: the link, and no tab of the agent's", addresses() == [f"{base}/link"], addresses())
    finally:
        if agent and agent.helper.poll() is None:
            agent.helper.kill()
        if guard:
            guard.kill()
        for pid in sv.pids():
            subprocess.run(["kill", pid])
        until(lambda: not sv.pids(), 10)
        sv.wipe()


main()
t.done()
sys.exit(1 if t.failed else 0)
