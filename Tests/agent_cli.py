#!/usr/bin/env python3
"""lun's command-line verbs (Sources/LunAgent/Verbs.swift) against a test
world's Lun: check, shot, compare, lighthouse and open, each a run of its own
that Lun asks about, their summaries, --json and exit statuses (0 nothing
found, 1 something, 2 refused, 64 a wrong command).

    /usr/bin/python3 Tests/agent_cli.py
"""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("agent-cli")
HELPER = str(Path(sv.APP) / "Contents" / "Helpers" / "lun")
t = sv.T()

BROKEN = b"""<!doctype html><html lang=en><title>broken</title><main><h1>Broken</h1>
<img src="/missing.png" alt="gone"><script>console.error('boom from the page');</script></main>"""
TIDY = b"""<!doctype html><html lang=en><title>tidy</title><style>
body { background: #fff; color: #000 } @media (prefers-color-scheme: dark) { body { background: #111; color: #eee } }
</style><main><h1>Tidy</h1><p>Fine.</p></main>"""


class Page(BaseHTTPRequestHandler):
    def do_GET(self):
        body, status = {"/broken": (BROKEN, 200), "/tidy": (TIDY, 200)}.get(self.path, (b"not here", 404))
        self.send_response(status)
        self.send_header("Content-Type", "text/html" if status == 200 else "text/plain")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a):
        pass


srv = ThreadingHTTPServer(("127.0.0.1", 0), Page)
threading.Thread(target=srv.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{srv.server_port}"


def agents(action="state", **f):
    return sv.cmd({"do": "agents", "action": action, **f})


class Answerer:
    """Answers each question Lun asks, as `answer` says, while a run waits."""

    def __init__(self):
        self.answer = "allow"
        self.asked = []
        self.stop = False
        threading.Thread(target=self.loop, daemon=True).start()

    def loop(self):
        while not self.stop:
            try:
                state = agents()
                if state.get("state") == "asking":
                    self.asked.append(state.get("client"))
                    agents(self.answer)
            except Exception:
                pass
            time.sleep(0.3)


def lun(*args, timeout=180):
    """→ (exit status, standard output, standard error)"""
    p = subprocess.run([HELPER, *args, "--world", sv.W], capture_output=True, text=True, timeout=timeout)
    return p.returncode, p.stdout, p.stderr


def main():
    folder = tempfile.mkdtemp(prefix="lun-cli-")
    answerer = None
    try:
        sv.setup(agents=True)
        sv.launch()
        answerer = Answerer()

        status, out, err = lun("check", f"{BASE}/broken")
        t.ok("check: something wrong is exit 1", status == 1, (status, out, err))
        t.ok("said for a person", out.startswith("✗") and "boom from the page" in out and "/missing.png" in out, out)
        t.ok("asked in Lun's window as the command it is", "lun check (command line)" in answerer.asked, answerer.asked)
        status, out, err = lun("check", f"{BASE}/broken", "--json", "--no-accessibility")
        said = json.loads(out or "{}")
        t.ok("--json: check's answer", status == 1 and said.get("ok") is False and "accessibility" not in said, said)
        status, out, err = lun("check", f"{BASE}/tidy", "--width", "375", "--dark")
        t.ok("a tidy page is exit 0", status == 0 and out.startswith("✓ nothing wrong"), (status, out, err))

        status, out, err = lun("shot", f"{BASE}/tidy", "--widths", "375,800", "--schemes", "dark", "--out", folder)
        names = sorted(os.listdir(folder))
        t.ok("shot: a PNG for each width, named for the page", status == 0 and names ==
             [f"127-0-0-1-{srv.server_port}-tidy-375-dark.png", f"127-0-0-1-{srv.server_port}-tidy-800-dark.png"], (status, names, err))
        t.ok("and listed", out.count(".png") == 2, out)

        base = os.path.join(folder, "base", "tidy.png")
        status, out, err = lun("compare", f"{BASE}/tidy", base, "--width", "375", "--light")
        t.ok("compare: saved the first time", status == 0 and "saved" in out and os.path.exists(base), (status, out, err))
        status, out, err = lun("compare", f"{BASE}/tidy", base, "--width", "375", "--light")
        t.ok("the same is exit 0", status == 0 and out.startswith("same 0"), (status, out, err))
        status, out, err = lun("compare", f"{BASE}/tidy", base, "--width", "375", "--dark")
        t.ok("a change is exit 1, with its diff", status == 1 and out.startswith("changed") and "diff: " in out, (status, out, err))
        diff = next((line[6:] for line in out.splitlines() if line.startswith("diff: ")), "")
        if diff and os.path.exists(diff):
            os.remove(diff)

        report = os.path.join(folder, "report.json")
        status, out, err = lun("lighthouse", f"{BASE}/tidy", "--snapshot", "--categories", "accessibility", "--out", report)
        t.ok("lighthouse: its score and the report where asked", status == 0 and out.startswith("accessibility ")
             and os.path.exists(report) and "categories" in json.load(open(report)), (status, out, err))

        status, out, err = lun("open", f"{BASE}/tidy")
        t.ok("open: left in Lun's window", status == 0 and out.startswith("opened"), (status, out, err))
        # Its page signed in as you stays under its Done, not in your row (e8c664b7).
        done = [d for d in agents().get("done", []) if d.get("client") == "lun open (command line)"]
        t.ok("where it is still open", len(done) == 1 and len(done[0].get("left", [])) == 1
             and f"127.0.0.1:{srv.server_port}/tidy" in done[0].get("summary", ""), done)

        status, out, err = lun("compare", f"{BASE}/tidy")
        t.ok("a wrong command is exit 64, before Lun is asked", status == 64 and "needs an address and a .png" in err,
             (status, err))
        answerer.answer = "deny"
        status, out, err = lun("check", f"{BASE}/tidy")
        t.ok("said no is exit 2, with Lun's words", status == 2 and err.startswith("lun: "), (status, err))
        # From a sandboxed shell, as Codex runs commands: said so, not "is Lun running?".
        walled = subprocess.run(["/usr/bin/sandbox-exec", "-p", "(version 1)(allow default)(deny network-outbound (remote unix-socket))",
                                 HELPER, "check", f"{BASE}/tidy", "--json", "--world", sv.W], capture_output=True, text=True, timeout=60)
        said = json.loads(walled.stdout or "{}").get("error", {})
        t.ok("a sandbox that keeps it from Lun is named", walled.returncode == 2 and said.get("code") == "sandboxed"
             and "network_access" in said.get("hint", ""), (walled.returncode, walled.stdout, walled.stderr))
    finally:
        if answerer:
            answerer.stop = True
        shutil.rmtree(folder, ignore_errors=True)
        sv.finish()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
