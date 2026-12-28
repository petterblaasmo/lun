#!/usr/bin/env python3
"""How long a video's picture stands still as its speed changes, and what it
costs that it doesn't (SoundBuffer.swift, #1803), in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/video_speed_gaps.py`. Needs
ffmpeg for the test video. `--app PATH` measures another build (a release
before, a dev build after); compare them in turns, nothing else running, the
display awake. The app starts hidden in a world of its own (see
split_view.use), its window staged off every screen (FoldFrames.stage) so
that its page draws, and is quit; its world is removed afterwards.

    video_speed_gaps.py [--app PATH] [--trials N]
    video_speed_gaps.py power [SECONDS] [--app PATH]

A local 60 fps H.264 video with a silent AAC track, unmuted, so WebKit has
sound to play and nobody hears any: as Media Source Extensions get it, a
fragmented file handed over by the page as YouTube does, and as a plain mp4.
Each trial is the longest gap between two frames (requestVideoFrameCallback)
from the last one before the change until 1.6 s after it, a frame that never
came included: 1× to 2× or back, 1.5× to 1.6× or back, and 1.5× to 2× or
back in five steps 65 ms apart. "no change" is the same without one, for
what this Mac does anyway. The medians have to stay under LIMIT.

`power`: the MSE video at 1× for SECONDS (60), after a third as long paused:
the processor time, the idle wake-ups and the context switches a second of
the page's process, WebKit's GPU process, which plays the sound, and
coreaudiod, which every other app's sound goes through too. A wake-up is
idle only when it found a core asleep, so on a busy Mac there are next to
none: there the switches say how often each was up. Printed, not judged.
"""
import json
import os
import shutil
import statistics
import subprocess
import sys
import tempfile
import time
from http.server import BaseHTTPRequestHandler
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

ARGS = sys.argv[1:]
# A world each, so that a run of one never quits the other's app.
sv.use("video-speed-power" if "power" in ARGS else "video-speed-gaps")


def option(name, otherwise):
    if name not in ARGS:
        return otherwise
    at = ARGS.index(name)
    value = ARGS[at + 1]
    del ARGS[at:at + 2]
    return value


sv.APP = str(Path(option("--app", sv.APP)).resolve())
sv.copy_apart.check(sv.APP)
TRIALS = int(option("--trials", "5"))
POWER = (float(ARGS[1]) if len(ARGS) > 1 else 60) if ARGS[:1] == ["power"] else 0

# With WebKit's long buffer, on macOS 26.6: 284, 200 and 916 ms, in that
# order; and up to 76 with no change at all on a busy Mac.
LIMIT = 120
# Frames a second that say the page is drawn at all, busy Mac included.
DRAWN = 30
KINDS = [("nothing", "no change"), ("double", "1x <-> 2x"), ("step", "0.1 step"), ("quick", "five quick steps")]
FILES = {}

PAGE = """<!doctype html><meta charset=utf-8><title>speed</title>
<style>body{margin:0;background:#000}video{width:640px;height:360px}</style>
<video id=v playsinline preload=auto></video>
<script>
const wait = ms => new Promise(done => setTimeout(done, ms));
const state = {ready: false, error: '', gaps: null};
let frames = [];
const saw = now => { frames.push(now); v.requestVideoFrameCallback(saw); };
v.requestVideoFrameCallback(saw);

async function load(kind) {
  if (kind === 'mp4') {
    v.src = '/plain.mp4';
  } else {
    const source = new MediaSource();
    v.src = URL.createObjectURL(source);
    await new Promise(done => source.addEventListener('sourceopen', done, {once: true}));
    const buffer = source.addSourceBuffer('video/mp4; codecs="avc1.640020, mp4a.40.2"');
    const bytes = await (await fetch('/fragmented.mp4')).arrayBuffer();
    buffer.appendBuffer(bytes);
    await new Promise((done, failed) => { buffer.onupdateend = done; buffer.onerror = failed; });
    source.endOfStream();
  }
  await v.play();
  await wait(1500);
}

// The longest gap from the last frame before the change to the end.
async function trial(rates) {
  const from = performance.now(), first = Math.max(0, frames.length - 1);
  for (let i = 0; i < rates.length; i++) {
    if (i) await wait(65);
    v.playbackRate = rates[i];
  }
  await wait(1600 - (performance.now() - from));
  const seen = frames.slice(first).concat(performance.now());
  let longest = 0;
  for (let i = 1; i < seen.length; i++) longest = Math.max(longest, seen[i] - seen[i - 1]);
  return Math.round(longest);
}

const changes = {
  nothing: [1, [], []],
  double: [1, [2], [1]],
  step: [1.5, [1.6], [1.5]],
  quick: [1.5, [1.6, 1.7, 1.8, 1.9, 2], [1.9, 1.8, 1.7, 1.6, 1.5]],
};

async function measure(trials) {
  const gaps = {};
  for (const [kind, [rate, up, down]] of Object.entries(changes)) {
    v.playbackRate = rate;
    await wait(1200);
    gaps[kind] = [];
    for (let i = 0; i < trials; i++) {
      gaps[kind].push(await trial(i % 2 ? down : up));
      frames = frames.slice(-1);
      await wait(500);
    }
  }
  state.gaps = gaps;
}

const kind = location.search.slice(1);
load(kind).then(() => { state.ready = true; }, e => { state.error = String(e); });
</script>"""


class H(BaseHTTPRequestHandler):
    def do_GET(self):
        path = self.path.split("?")[0]
        body = FILES.get(path, PAGE.encode())
        kind = "video/mp4" if path in FILES else "text/html"
        start, end = 0, len(body) - 1
        header = self.headers.get("Range", "")
        partial = header.startswith("bytes=")
        if partial:
            first, _, last = header[6:].partition("-")
            start = int(first or 0)
            end = min(int(last), end) if last else end
        self.send_response(206 if partial else 200)
        self.send_header("Content-Type", kind)
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Length", str(end - start + 1))
        if partial:
            self.send_header("Content-Range", f"bytes {start}-{end}/{len(body)}")
        self.end_headers()
        try:
            self.wfile.write(body[start:end + 1])
        except (BrokenPipeError, ConnectionResetError):
            pass

    def log_message(self, *args):
        pass


sv.srv.RequestHandlerClass = H


def video(seconds):
    """The same silent 60 fps film twice: whole, and in fragments for MSE."""
    folder = Path(tempfile.mkdtemp(prefix="lun-speed-"))
    try:
        ffmpeg = ["ffmpeg", "-v", "error", "-y"]
        plain, fragmented = folder / "plain.mp4", folder / "fragmented.mp4"
        subprocess.run([*ffmpeg, "-f", "lavfi", "-i", "testsrc2=size=640x360:rate=60",
                        "-f", "lavfi", "-i", "anullsrc=channel_layout=stereo:sample_rate=48000", "-t", str(seconds),
                        "-c:v", "libx264", "-preset", "veryfast", "-crf", "32", "-profile:v", "high", "-level", "3.2",
                        "-pix_fmt", "yuv420p", "-g", "60", "-c:a", "aac", "-b:a", "128k",
                        "-movflags", "+faststart", str(plain)], check=True)
        subprocess.run([*ffmpeg, "-i", str(plain), "-c", "copy",
                        "-movflags", "+frag_keyframe+empty_moov+default_base_moof", str(fragmented)], check=True)
        FILES["/plain.mp4"], FILES["/fragmented.mp4"] = plain.read_bytes(), fragmented.read_bytes()
    finally:
        shutil.rmtree(folder)


def launch():
    """As sv.launch, and kept from napping: macOS slows a hidden app after
    half a minute, the sound and the picture with it."""
    if os.path.exists(sv.SOCK):
        os.remove(sv.SOCK)
    before = sv.running()
    subprocess.run(["open", "-n", "-g", "-j", "--env", f"SEARCH_PROBE={sv.W}", sv.APP,
                    "--args", "-NSAppSleepDisabled", "YES"])
    for _ in range(150):
        if os.path.exists(sv.SOCK):
            break
        time.sleep(0.1)
    time.sleep(2)
    sv.started.update((sv.running() - before) & sv.holding())


def page(kind):
    """A tab with the video playing, its window staged and its page seen."""
    tab = sv.sp("open", url=f"{sv.BASE}/?{kind}")["resultID"]
    sv.cmd({"do": "select", "id": tab})
    sv.cmd({"do": "wait", "id": tab, "seconds": 10})
    sv.cmd({"do": "fullscreen", "id": tab, "stage": True})
    state = until(tab, "state.ready || state.error", 30)
    said = json.loads(sv.ev(tab, "JSON.stringify({error: state.error, seen: document.visibilityState, "
                                 "playing: !v.paused, muted: v.muted, sound: v.audioTracks.length > 0})"))
    if not state or said != {"error": "", "seen": "visible", "playing": True, "muted": False, "sound": True}:
        raise RuntimeError(f"{kind}: the video isn't playing with sound in a page that is seen: {said}")
    return tab


def until(tab, js, within):
    end = time.time() + within
    while time.time() < end:
        if sv.ev(tab, f"!!({js})"):
            return True
        time.sleep(1)
    return False


def rate(tab):
    """Frames a second over two seconds."""
    sv.ev(tab, "frames = []; true")
    time.sleep(2)
    return sv.ev(tab, "frames.length < 2 ? 0 : Math.round((frames.length - 1) * 1000 / (frames.at(-1) - frames[0]))")


def gaps(t):
    rows = {}
    for kind, name in (("mse", "MSE"), ("mp4", "mp4")):
        tab = page(kind)
        drawn = rate(tab)
        t.ok(f"{name}: the staged page draws the video ({drawn} frames a second)", drawn >= DRAWN,
             "is the display asleep, or the Mac busy?")
        sv.ev(tab, f"measure({TRIALS}); true")
        until(tab, "state.gaps", 20 + 4 * (2 + 2.2 * TRIALS))
        rows[name] = json.loads(sv.ev(tab, "JSON.stringify(state.gaps)"))
        sv.sp("close", id=tab)
    print(f"\n  longest gap between frames, ms: median of {TRIALS} (each)")
    for name, found in rows.items():
        for key, label in KINDS:
            print(f"  {name}  {label:<17} {statistics.median(found[key]):>5.0f}   {' '.join(map(str, found[key]))}")
    print()
    for name, found in rows.items():
        for key, label in KINDS:
            middle = statistics.median(found[key])
            t.ok(f"{name}, {label}: the picture goes on ({middle:.0f} ms)", middle < LIMIT)


def used(pids):
    """{pid: (processor seconds, idle wake-ups, context switches)} since each
    one started."""
    listed = ",".join(map(str, pids))
    out = subprocess.run(["ps", "-o", "pid=,time=", "-p", listed], capture_output=True, text=True).stdout
    seconds = {}
    for line in out.splitlines():
        pid, spent = line.split()
        total = 0.0
        for part in spent.replace("-", ":").split(":"):
            total = total * 60 + float(part)
        seconds[int(pid)] = total
    asked = [part for pid in pids for part in ("-pid", str(pid))]
    out = subprocess.run(["/usr/bin/top", "-l", "1", "-c", "e", "-stats", "pid,idlew,csw", *asked],
                         capture_output=True, text=True).stdout
    wakes = {}
    for line in out.splitlines():
        parts = line.split()
        if len(parts) == 3 and parts[0].isdigit() and int(parts[0]) in pids:
            wakes[int(parts[0])] = [int("".join(c for c in part if c.isdigit())) for part in parts[1:]]
    return {pid: (seconds[pid], *wakes[pid]) for pid in pids}


def power(t):
    tab = page("mse")
    drawn = rate(tab)
    t.ok(f"the staged page draws the video ({drawn} frames a second)", drawn >= DRAWN,
         "is the display asleep, or the Mac busy?")
    audio = int(subprocess.run(["pgrep", "-x", "coreaudiod"], capture_output=True, text=True).stdout.split()[0])
    shown = next(each for each in sv.cmd({"do": "tabs"})["tabs"] if each["id"] == tab)
    names = {shown["process"]: "page", sv.cmd({"do": "perfwatch", "seconds": 0.05})["gpu"]: "GPU", audio: "coreaudiod"}
    rows = {}
    for stretch, seconds in (("paused", POWER / 3), ("playing", POWER)):
        sv.ev(tab, "v.pause(); true" if stretch == "paused" else "v.currentTime = 0; v.play(); true")
        # The audio device lingers a while after a pause.
        time.sleep(5)
        before, start = used(list(names)), time.time()
        time.sleep(seconds)
        after, took = used(list(names)), time.time() - start
        rows[stretch] = {pid: [(b - a) / took for a, b in zip(before[pid], after[pid])] for pid in names}
        t.ok(f"{stretch} to the end of its {seconds:.0f} s",
             sv.ev(tab, "v.paused && !v.ended" if stretch == "paused" else "!v.paused"))
    print(f"\n  {'a second':<11} {'processor, % of a core':>24} {'idle wake-ups':>19} {'context switches':>19}")
    print(f"  {'':<11} {'paused':>14} {'playing':>9} {'paused':>9} {'playing':>9} {'paused':>9} {'playing':>9}")
    for pid, name in names.items():
        still, on = rows["paused"][pid], rows["playing"][pid]
        print(f"  {name:<11} {still[0] * 100:>14.2f} {on[0] * 100:>9.2f} {still[1]:>9.1f} {on[1]:>9.1f} {still[2]:>9.0f} {on[2]:>9.0f}")
    print()
    sv.sp("close", id=tab)


def main():
    t = sv.T()
    video(POWER + 60 if POWER else 30 + 4 * (3 + 4 * TRIALS))
    # Sound may start without a click (Allow All Auto-Play), so nothing has
    # to be pressed. The display kept awake: asleep, no frame is drawn.
    awake = subprocess.Popen(["caffeinate", "-d", "-w", str(os.getpid())])
    try:
        sv.setup(**{"media.sound": True})
        launch()
        power(t) if POWER else gaps(t)
    finally:
        sv.finish()
        awake.kill()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
