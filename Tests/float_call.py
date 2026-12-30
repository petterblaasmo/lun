#!/usr/bin/env python3
"""Somebody on a call floats as you leave its tab, in a hidden probe (#1736).

Build first (`./build.sh`), then `python3 Tests/float_call.py`. Made-up call
pages: "them" comes over a connection of the page's own (WebRTC, both ends in
one page), "me" is WebKit's pretend camera, the same size and played the same
way. The little window is off every screen, nothing is shown, and nothing is
heard: the tabs are muted and the far end's sound is never played.

- a page with only your own camera, plain or drawn on a canvas first (as a
  blurred one is), floats nothing;
- on a call, them and not you, heard or not, and it keeps moving;
- its buttons: the devices the page uses, and no play or skip. Each pauses
  the device for real and brings it back, and says so once it is;
- closed, the call goes on in its tab; gone back to, it is in its page, and
  a microphone still paused is said;
- them gone and you in their place: you never float, and the window closes;
- the call over: the window closes;
- a site whose videos don't float (Don't Float Videos Here): nothing.
"""
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("float-call")
t = sv.T()

CALL = r"""<!doctype html><meta charset=utf-8><title>call</title>
<style>body{margin:0;display:flex;background:#222}video{width:480px;height:270px}#me.mirrored{transform:scaleX(-1)}</style>
<canvas id=c width=640 height=360 style="display:none"></canvas>
<video id=them autoplay muted playsinline></video><video id=me autoplay muted playsinline></video>
<script>
var kind = location.pathname.slice(1), g = c.getContext('2d'), n = 0;
setInterval(function () { g.fillStyle = 'hsl(' + (n++ * 7 % 360) + ',70%,50%)'; g.fillRect(0, 0, 640, 360); }, 40);
window.pictures = 0;
(function count() { pictures++; them.requestVideoFrameCallback(count); })();
(async function () {
  try {
    var mine = window.mine = await navigator.mediaDevices.getUserMedia({ video: kind !== 'voice', audio: true });
    if (kind === 'alone') { me.srcObject = mine; me.muted = false; me.volume = 0.01; }
    else if (kind === 'blurred') me.srcObject = c.captureStream(25);
    else {
      if (kind !== 'voice') { me.srcObject = mine; me.className = 'mirrored'; }
      var a = window.a = new RTCPeerConnection(), b = window.b = new RTCPeerConnection();
      a.onicecandidate = function (e) { if (e.candidate) b.addIceCandidate(e.candidate); };
      b.onicecandidate = function (e) { if (e.candidate) a.addIceCandidate(e.candidate); };
      b.ontrack = function (e) { if (e.track.kind === 'video') them.srcObject = new MediaStream([e.track]); };
      a.addTrack(c.captureStream(25).getVideoTracks()[0]);
      a.addTrack(mine.getAudioTracks()[0]);
      await a.setLocalDescription(await a.createOffer()); await b.setRemoteDescription(a.localDescription);
      await b.setLocalDescription(await b.createAnswer()); await a.setRemoteDescription(b.localDescription);
    }
    window.state = 'on';
  } catch (e) { window.state = 'error ' + e.name + ' ' + e.message; }
})();
</script>"""


class H(BaseHTTPRequestHandler):
    def do_GET(self):
        body = (CALL if self.path != "/other" else "<!doctype html><title>other</title><p>another page").encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a):
        pass


srv = ThreadingHTTPServer(("127.0.0.1", 0), H)
threading.Thread(target=srv.serve_forever, daemon=True).start()
sv.BASE = f"http://127.0.0.1:{srv.server_port}"
# The same pages under another name, one its videos don't float from.
HELD = f"http://localhost:{srv.server_port}"


def until(cond, within=8):
    end = time.time() + within
    while time.time() < end:
        if cond():
            return True
        time.sleep(0.2)
    return cond()


def stays(cond, within=2):
    end = time.time() + within
    while time.time() < end:
        if not cond():
            return False
        time.sleep(0.2)
    return True


def showing():
    return sv.cmd({"do": "float", "action": "showing"})["showing"]


def leave(to):
    return sv.cmd({"do": "float", "action": "leave", "to": to})


def buttons(**f):
    return set(sv.cmd({"do": "float", "action": "buttons", **f})["buttons"])


def marks(id):
    tab = next((x for x in sv.cmd({"do": "tabs"})["tabs"] if x["id"] == id), {})
    return tab.get("camera"), tab.get("microphone")


def tab(id):
    return next(x for x in sv.sp("state")["tabs"] if x["id"] == id)


def out(id):
    """Which video the little window shows."""
    return sv.ev(id, "(document.querySelector('.office-floating [data-office-float]') || {}).id || ''")


def track(id, kind):
    """Whether the page itself has that device silent."""
    return sv.ev(id, f"mine.get{kind}Tracks()[0].muted")


def moves(id, secs=2):
    """Pictures a second of them, as their video shows them."""
    first, began = sv.ev(id, "pictures"), time.time()
    time.sleep(secs)
    return round((sv.ev(id, "pictures") - first) / (time.time() - began), 1)


def call(name, base=None):
    id = sv.sp("open", url=f"{base or sv.BASE}/{name}")["resultID"]
    sv.cmd({"do": "mute", "id": id})
    until(lambda: sv.ev(id, "window.state") is not None, 15)
    ready = "me" if name in ("alone", "blurred") else "them"
    playing = until(lambda: sv.ev(id, f"{ready}.videoWidth > 0 && !{ready}.paused") is True, 15)
    if not playing or sv.ev(id, "window.state") != "on":
        t.ok(f"/{name} is on its call", False, sv.ev(id, "window.state"))
    until(lambda: marks(id)[1] == "active")
    return id


def main():
    sv.setup(**{"splitView": False, "float.leave": True, "nofloat.localhost": True})
    for origin in (sv.BASE, HELD):
        for device in "012":
            subprocess.run(["defaults", "write", sv.SUITE, f"capture.{origin}|{device}", "-bool", "true"])
    sv.launch()
    sv.cmd({"do": "window"})
    time.sleep(1)
    # The window drawn, off every screen: a page nobody can see draws nothing.
    sv.cmd({"do": "layershot", "stage": True, "frames": 1, "path": f"{sv.SUPPORT}/stage.png"})
    other = sv.page("other")

    for name, what in (("alone", "your own camera, its sound on"), ("blurred", "your own picture, drawn first")):
        page = call(name)
        said = leave(other)
        t.ok(f"{what}: nothing floats", said["playing"] and not said["showing"], said)
        t.ok("and it stays in the window for its call", tab(page)["heldForCall"], tab(page))
        sv.sp("close", id=page)

    page = call("call")
    said = leave(other)
    t.ok("on a call, leaving its tab floats", said["showing"] and said["floating"] == page, said)
    if not said["showing"]:
        return  # nothing below has a window to look at
    t.ok("them, not you", out(page) == "them", out(page))
    here = moves(page)
    t.ok("and it keeps moving", here > 5, here)
    both = {"Close (You Stay on the Call)", "Back to Tab", "Pause Microphone", "Pause Camera"}
    t.ok("its buttons: microphone, camera, back and close, no play or skip", buttons() == both, buttons())

    for device, kind, at in (("Microphone", "Audio", 1), ("Camera", "Video", 0)):
        buttons(press=f"Pause {device}")
        t.ok(f"{device.lower()} paused: WebKit says so", until(lambda: marks(page)[at] == "muted"), marks(page))
        t.ok("the page has it silent, and the other not",
             until(lambda: track(page, kind) is True) and marks(page)[1 - at] == "active", marks(page))
        t.ok("the button says so too", until(lambda: buttons() == both - {f"Pause {device}"} | {f"Resume {device}"}), buttons())
        buttons(press=f"Resume {device}")
        t.ok("and brings it back", until(lambda: marks(page) == ("active", "active") and track(page, kind) is False), marks(page))
        t.ok("and says that", until(lambda: buttons() == both), buttons())

    # Paused by the tab's own mark, not out here.
    sv.cmd({"do": "pause-capture", "id": page, "device": "camera", "paused": True})
    t.ok("paused from the tab: the window's button follows", until(lambda: "Resume Camera" in buttons()), buttons())
    sv.cmd({"do": "pause-capture", "id": page, "device": "camera", "paused": False})
    until(lambda: marks(page) == ("active", "active"))

    buttons(press="Pause Microphone")
    until(lambda: marks(page)[1] == "muted")
    buttons(press="Close (You Stay on the Call)")
    t.ok("closed: the window goes", until(lambda: not showing()))
    t.ok("the call goes on, the microphone still paused", stays(lambda: marks(page) == ("active", "muted")), marks(page))
    t.ok("kept in the window, unseen, as any call left behind is", until(lambda: tab(page)["inWindow"] and tab(page)["heldForCall"]), tab(page))
    t.ok("the page is itself again", until(lambda: out(page) == ""), out(page))
    here = moves(page)
    t.ok("and their picture still comes", here > 5, here)

    sv.sp("select", id=page)
    said = sv.sp("state")["announced"]
    t.ok("back in its tab: the paused microphone is said", (said or "").startswith("Microphone is paused"), said)
    sv.cmd({"do": "pause-capture", "id": page, "device": "microphone", "paused": False})
    t.ok("resumed from the tab", until(lambda: marks(page) == ("active", "active")), marks(page))

    t.ok("left again, it floats again", leave(other)["showing"])
    sv.sp("select", id=page)
    t.ok("gone back to: the window goes, and the picture is in its page",
         until(lambda: not showing() and out(page) == "") and tab(page)["inWindow"] and not tab(page)["heldForCall"], tab(page))
    here = moves(page)
    t.ok("moving, on the call", here > 5 and marks(page) == ("active", "active"), (here, marks(page)))

    leave(other)
    back = sv.cmd({"do": "float", "action": "return"})
    t.ok("Back to Tab: the call's tab in front", not back["showing"] and back["active"] == page, back)

    # A site showing whoever talks in one video, and you in it once alone.
    leave(other)
    until(lambda: out(page) == "them")
    sv.ev(page, "them.srcObject = mine; window.seen = []; new MutationObserver(function () {"
                " var v = document.querySelector('[data-office-float]'); seen.push(v ? v.id : ''); })"
                ".observe(document.body, { subtree: true, attributes: true, attributeFilter: ['data-office-float'] }); 1")
    t.ok("them gone, you in their place: the window goes", until(lambda: not showing(), 6))
    t.ok("and you never floated", "me" not in sv.ev(page, "seen.join()") and sv.ev(page, "seen[0]") == "", sv.ev(page, "seen.join()"))
    t.ok("the call goes on", marks(page) == ("active", "active"), marks(page))
    sv.sp("close", id=page)

    page = call("call")
    leave(other)
    t.ok("another call floats", out(page) == "them", out(page))
    sv.ev(page, "mine.getTracks().forEach(function (x) { x.stop(); }); 1")
    t.ok("the call over: the window goes", until(lambda: not showing(), 6))
    t.ok("and the page leaves the window, as any tab behind", until(lambda: not tab(page)["inWindow"]), tab(page))
    sv.sp("close", id=page)

    page = call("call")
    leave(other)
    sv.ev(page, "a.close(); b.close(); 1")
    t.ok("hung up, the camera still on: the window goes at once", out(page) == "them" and until(lambda: not showing(), 5), marks(page))
    sv.sp("close", id=page)

    # Paused out there, hung up, and called again on the same page.
    page = call("call")
    leave(other)
    buttons(press="Pause Microphone")
    until(lambda: marks(page)[1] == "muted")
    sv.ev(page, "mine.getTracks().forEach(function (x) { x.stop(); }); 1")
    until(lambda: not showing(), 6)
    sv.sp("select", id=page)
    sv.ev(page, "window.again = ''; navigator.mediaDevices.getUserMedia({ audio: true }).then(function (s) { mine = s; again = 'on'; }); 1")
    t.ok("called again with the microphone still paused: it says so",
         until(lambda: (sv.sp("state")["announced"] or "").startswith("Microphone is paused")), sv.sp("state")["announced"])
    t.ok("and the page has no sound meanwhile", sv.ev(page, "again") == "", sv.ev(page, "again"))
    sv.cmd({"do": "pause-capture", "id": page, "device": "microphone", "paused": False})
    t.ok("resumed from the tab, the call has it", until(lambda: sv.ev(page, "again") == "on"), sv.ev(page, "again"))
    sv.sp("close", id=page)

    page = call("voice")
    leave(other)
    t.ok("a page with no camera has no button for one", buttons() == both - {"Pause Camera"}, buttons())
    sv.sp("close", id=page)
    t.ok("its tab closed: the window goes", until(lambda: not showing()))

    page = call("call", HELD)
    said = leave(other)
    t.ok("Don't Float Videos Here: it stays", said["playing"] and not said["showing"], said)


if __name__ == "__main__":
    try:
        main()
    finally:
        t.done()
        sv.finish()
    sys.exit(1 if t.failed else 0)
