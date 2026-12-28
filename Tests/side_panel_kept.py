#!/usr/bin/env python3
"""A website in the side panel is kept when the panel closes, in a hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/side_panel_kept.py`;
it takes about four minutes, most of it waiting for the look Lun takes once a
minute. It uses the split suite's harness: started hidden, in a world of its
own, everything removed afterwards. No window is ever brought forward.

Checked here: a message half written, the place on the page and the document
itself are there when the panel opens again; its sound, an audio element's and
an AudioContext's, stops as it closes, and the song doesn't start by itself;
closed, the page runs next to nothing, and opens no tabs. Half an hour later
(`age`) the window's own look lets it go and its process ends, but not with
something typed in it, however short memory is; then the panel opens where it
was. Past the ceiling on what pages hold (`sleep.limit`) it goes after five
minutes.

`--before` does the first part alone, in a build from before the panel's page
was kept: PERF_APP=/path/to/Lun.app picks the build.
"""
import ctypes
import json
import os
import struct
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("side-panel-kept")
if os.environ.get("PERF_APP"):
    sv.APP = os.environ["PERF_APP"]
BEFORE = "--before" in sys.argv

# Muted, and an AudioContext that plays nothing: a probe is never heard.
CHAT = b"""<!doctype html><title>chat</title><style>body { margin: 0; font: 16px system-ui }</style>
<div style="height: 5000px; background: linear-gradient(#fff, #9cf)">chat</div>
<textarea id=box style="width: 300px; height: 80px"></textarea>
<audio id=song src="/song.wav" loop muted></audio>
<script>
window.born = Math.random();
window.beats = 0;
setInterval(() => { window.beats++; for (let i = 0, n = 0; i < 2e6; i++) n += i; }, 50);
</script>"""


def song(seconds=20, rate=8000):
    data = b"\x00\x00" * rate * seconds
    return (b"RIFF" + struct.pack("<I", 36 + len(data)) + b"WAVEfmt " + struct.pack("<IHHIIHH", 16, 1, 1, rate, rate * 2, 2, 16)
            + b"data" + struct.pack("<I", len(data)) + data)


SONG = song()
asked = []


class Site(BaseHTTPRequestHandler):
    def do_GET(self):
        asked.append(self.path)
        body, kind = (SONG, "audio/wav") if self.path == "/song.wav" else (CHAT, "text/html")
        self.send_response(200)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        try:
            self.wfile.write(body)
        except BrokenPipeError:
            pass

    def log_message(self, *a):
        pass


srv = ThreadingHTTPServer(("127.0.0.1", 0), Site)
threading.Thread(target=srv.serve_forever, daemon=True).start()
CHAT_AT = f"http://127.0.0.1:{srv.server_port}/chat/1"
libproc = ctypes.CDLL("/usr/lib/libproc.dylib")


def usage(pid):
    """(CPU seconds, footprint in MB), or None once the process is gone."""
    use = (ctypes.c_uint64 * 40)()
    if not pid or libproc.proc_pid_rusage(int(pid), 2, ctypes.byref(use)) != 0:
        return None
    ticks = subprocess.run(["/bin/ps", "-o", "time=", "-p", str(pid)], capture_output=True, text=True).stdout.strip()
    parts = [float(p) for p in ticks.replace(",", ".").split(":")] if ticks else [0]
    return sum(p * 60 ** n for n, p in enumerate(reversed(parts))), round(use[9] / 1048576)


def panel(action="state", **f):
    return sv.cmd({"do": "sidepanel", "action": action, **f})


def ev(js, **f):
    return panel("eval", js=js, **f).get("value")


def wait(cond, within=8.0, every=0.2):
    until = time.time() + within
    while time.time() < until:
        if cond():
            return True
        time.sleep(every)
    return bool(cond())


def watched(seconds):
    """Waits; whether macOS warned of short memory meanwhile (Pressure.now)."""
    warned, until = False, time.time() + seconds
    while time.time() < until:
        level = subprocess.run(["/usr/sbin/sysctl", "-n", "kern.memorystatus_vm_pressure_level"], capture_output=True, text=True).stdout
        warned = warned or level.strip() != "1"
        time.sleep(1)
    return warned


def write(text):
    return ev(f"box.focus({{preventScroll: true}}); document.execCommand('insertText', false, '{text}'); box.value")


def heard(**f):
    """[the song is paused, its time, the AudioContext's state, its time]"""
    return json.loads(ev("JSON.stringify([song.paused, song.currentTime, window.ctx.state, window.ctx.currentTime])", **f) or "[null, 0, null, 0]")


def opened():
    panel("site", url=CHAT_AT)
    wait(lambda: panel()["title"] == "chat" and not panel()["loading"])
    # Laid out in the panel, not at the size the page was made with.
    wait(lambda: len(panel()["frame"]) == 4)


def main():
    t = sv.T()
    try:
        sv.setup(sidebar=True)
        sv.launch(measure=True)
        sv.page("a")
        opened()
        t.ok("something typed, and halfway down the page", write("half a thought") == "half a thought", ev("box.value"))
        ev("scrollTo(0, 2400); 1")
        ev("window.ctx = new AudioContext(); const o = ctx.createOscillator(), g = ctx.createGain(); g.gain.value = 0;"
           "o.connect(g).connect(ctx.destination); o.start(); ctx.resume(); song.play(); 1")
        playing = wait(lambda: (now := heard())[0] is False and now[1] > 0.5 and now[2] == "running", 8)
        t.ok(f"its sound plays: {heard()}", playing)
        born, width = ev("born"), ev("innerWidth")
        there = panel().get("process")
        loads = asked.count("/chat/1")

        panel("close")
        st = panel()
        t.ok("closed: the panel is gone", not st["shown"] and st["page"] == "" and st["frame"] == [], st)
        if not BEFORE:
            t.ok("its page is kept, in its process", st["kept"] == CHAT_AT and st["keptProcess"] == there, st)
            time.sleep(1)
            one = heard(kept=True)
            time.sleep(2)
            two = heard(kept=True)
            t.ok(f"its sound has stopped: {two}", one == two and two[0] is True and two[2] != "running", (one, two))
            time.sleep(8)
            a, beat = usage(there), ev("beats", kept=True)
            time.sleep(20)
            b, beats = usage(there), ev("beats", kept=True)
            print(f"  closed for 20 s, a page with a timer 20 times a second: {beats - beat} ticks, "
                  f"{b[0] - a[0]:.2f} s of CPU, {b[1]} MB")

        opened()
        st = panel()
        got = {"text": ev("box.value"), "scroll": ev("scrollY"), "same page": ev("born") == born, "width": ev("innerWidth"),
               "asked the site again": asked.count("/chat/1") - loads}
        print(f"  opened again: {got}")
        if BEFORE:
            t.ok("before: the message, the place and the page are gone",
                 got["text"] == "" and got["scroll"] == 0 and not got["same page"], got)
            return
        t.ok("opened again: the message, the place and the page itself are there",
             got == {"text": "half a thought", "scroll": 2400, "same page": True, "width": width, "asked the site again": 0}, got)
        t.ok("and it is in the panel, on screen in it", len(st["frame"]) == 4 and st["frame"][2] == 380 and st["kept"] == "", st)
        one = heard()
        time.sleep(1)
        two = heard()
        t.ok(f"the song doesn't start by itself, the AudioContext is as it was: {two}",
             two[0] is True and one[1] == two[1] and two[2] == "running", (one, two))
        ev("song.play(); 1")
        t.ok("and it plays when asked", wait(lambda: heard()[0] is False, 4), heard())

        # Typed in: neither the clock nor short memory takes it.
        tabs = panel()["tabs"]
        panel("toggle")
        t.ok("Show Side Panel closes it", panel()["kept"] == CHAT_AT, panel())
        ev("window.open('/popup'); 1", kept=True)
        panel("age", seconds=2 * 60 * 60, pressure=4)
        time.sleep(75)
        st = panel()
        t.ok("two hours on, with something typed in it: still kept, critical pressure or not", st["kept"] == CHAT_AT, st)
        t.ok("out of sight it opens no tab", st["tabs"] == tabs, st["tabs"])

        # Sent: half an hour after the panel closed, the window's own look.
        ev("box.value = ''; 1", kept=True)
        panel("toggle")
        panel("toggle")
        panel("age", seconds=28 * 60)
        if watched(65):
            print("  --   29 minutes on: not asked, macOS says memory is short and it goes after five")
            if not panel()["kept"]:
                panel("toggle")
                wait(lambda: panel()["title"] == "chat")
                there = panel()["process"]
                panel("toggle")
                panel("age", seconds=29 * 60)
        else:
            t.ok("sent, and 29 minutes on: still kept", panel()["kept"] == CHAT_AT, panel())
        held = usage(there)
        panel("age", seconds=60)
        t.ok("half an hour on: let go", wait(lambda: panel()["kept"] == "", 75, 1), panel())
        t.ok(f"and its process has ended, {held and held[1]} MB back", wait(lambda: usage(there) is None, 15, 0.5), usage(there))
        panel("toggle")
        wait(lambda: panel()["title"] == "chat")
        st = panel()
        t.ok("the panel opens where it was, loaded again", st["page"] == CHAT_AT and ev("born") != born, st)

        # The ceiling: a megabyte, so anything that may go does.
        panel("toggle")
        there = panel()["keptProcess"]
        panel("age", seconds=6 * 60)
        subprocess.run(["defaults", "write", sv.SUITE, "sleep.limit", "-int", "1"])
        t.ok("past the ceiling on what pages hold: let go after five minutes", wait(lambda: panel()["kept"] == "", 90, 1), panel())
        if watched(0.5):
            print("  --   that may have been macOS's own warning: memory is short")
        t.ok("and that process has ended too", wait(lambda: usage(there) is None, 15, 0.5), usage(there))
    finally:
        sv.quit()
        t.done()
        sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
