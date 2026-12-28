#!/usr/bin/env python3
"""A space landing on an empty tab keeps its ground on every frame (#1301).

Build first (`./build.sh`), then `python3 Tests/space_land_flash.py`
(needs Pillow). A hidden probe in a world of its own (split_view.py's
harness): two spaces with no colour, each on an empty tab, in a dark window,
where an empty tab's ground (Palette.deep) is some sixteen levels under the
stage's grey (Palette.ground); in a light one both are white. Bench
"layershot" stages the window off every screen and pictures its layers frame
after frame through six swipes, back and forth.

The stage tells a new page's frame a run-loop turn late (PaneStage), and
SplitStage drew a page's ground only once it had a frame of its own: for one
frame as each swipe landed, the page area showed the stage's flat grey, then
the ground came back. Checked: on no frame of a swipe does the middle of the
page area stray from the ground by half of that step.
"""
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

try:
    from PIL import Image
except ImportError:
    sys.exit("space_land_flash needs Pillow (python3 -m pip install pillow)")

sv.use("space-land-flash")
t = sv.T()
OUT = Path(sv.SUPPORT) / "frames"
try:
    sv.setup(**{"spaces": True, "start.fresh": False, "sidebar": True})
    subprocess.run(["defaults", "write", sv.SUITE, "look", "-string", "dark"])
    sv.launch()
    sv.cmd({"do": "resize", "width": 1100, "height": 820, "steps": 1})
    sv.sp("newTab"); time.sleep(0.5)
    sv.cmd({"do": "space", "action": "new", "name": "Two"}); time.sleep(0.8)
    sv.sp("newTab"); time.sleep(0.5)
    sv.cmd({"do": "space", "action": "go", "index": 1}); time.sleep(1)
    st = sv.sp("state")
    front = next(x for x in st["tabs"] if x["id"] == st["activeID"])
    t.ok("the space is on an empty tab", front.get("blank"))
    OUT.mkdir(parents=True, exist_ok=True)
    sv.cmd({"do": "layershot", "stage": True, "path": f"{OUT}/staged", "frames": 1}); time.sleep(1)
    for n, dx in enumerate([-200, 200] * 3):
        r = sv.cmd({"do": "layershot", "path": f"{OUT}/s{n}", "frames": 90, "every": 1 / 60, "action": "swipe", "dx": dx})
        if "frames" not in r:
            t.ok(f"swipe {n} is pictured", False, r); break
        seq = []
        for fr in r["frames"]:
            if "file" not in fr: continue
            im = Image.open(fr["file"]).convert("RGB"); w, h = im.size
            seq.append(im.getpixel((int(w * 0.7), int(h * 0.6))))
        ref = seq[0] if seq else None
        # Dark enough to be the deep ground: on the stage's grey, or in a
        # light window, there would be no step to see.
        t.ok(f"swipe {n}: starts on the deep ground", ref and max(ref) < 18, ref)
        off = [i for i, p in enumerate(seq) if max(abs(a - b) for a, b in zip(p, ref)) > 8]
        t.ok(f"swipe {n}: the ground on all {len(seq)} frames", seq and not off, [(i, seq[i]) for i in off][:4])
        time.sleep(1.2)
    t.done()
finally:
    sv.finish()
