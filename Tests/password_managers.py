#!/usr/bin/env python3
"""1Password, Bitwarden, Proton Pass and Dashlane as the Chrome Web Store has
them today, in a hidden Lun: what works signed out, and that it still does
after their workers have slept.

Build first (`./build.sh`), then

    python3 Tests/password_managers.py [1password bitwarden protonpass dashlane] [--out DIR]

It downloads each package from the store (14 to 35 MB each) and takes about
two minutes for each manager. .github/workflows/password-managers.yml runs
it every night, and scripts/password_manager_issues.py tells of what broke.

Signed out, always: no account, no vault, and nothing is ever typed. The
packages are the store's, unchanged: Lun checks the signature and unpacks
them itself, and this script only looks for words in them. Each manager has
a world of its own and a copy of build/Lun.app under an identifier of its
own, started hidden; all of it is removed afterwards, with the key WebKit
makes in the login keychain for an extension that stores one.

For each, in this order:

- installs: the version the store has, loaded.
- answers: its worker answers a question from a page of its own.
- popup: what its button opens comes up, of a real size, with something drawn
  in it; the picture is kept.
- page: its script runs in a page with a sign-in form.
- menu: what it shows at the sign-in box when that is clicked.

Then its pages are closed and it is left alone until WebKit has unloaded its
worker (30 s after the last message), and all but the first is done again,
the button first: that press is what wakes it.

What each shows signed out is Chrome's answer, not a wish (Chromium 1255,
27 Dec 2026, each alone in it):

- 1Password: its button opens a welcome page in a tab; its worker takes the
  popup away until there is an account. Nothing at the box, before or after
  a click. Its script answers with the form it found.
- Bitwarden: a popup. Nothing at the box: its script is put in the page, and
  answers, but isn't told to look for a form until somebody is logged in
  (that much from its own source: its worker never came to rest in that
  Chromium).
- Proton Pass: a popup. Nothing at the box. It marks the form and adds an
  empty element of its own to the page.
- Dashlane: a popup, and a card under the box that was clicked, "Unlock
  Dashlane to log in". It marks both fields.

So only Dashlane has a menu to check. If another starts to show something,
that is said, and nothing fails.

A page in a hidden window isn't visible and gets no animation frames, and
Proton Pass and Dashlane do nothing in one. So the sign-in page is in a
second window, staged off every screen (FoldFrames.stage), which is closed
again before a button is pressed: a popup hung from a window out there
could come up on a screen.

A manager that failed is tried once more, from nothing, and has failed only
if it fails twice. A store that can't be reached, or a question a new version
no longer has, is "not checked". A small extension made here goes through the
same steps first: if that one fails, it is Lun or this Mac, not a manager,
and nothing is said about any of them.

Exits 0 when nothing failed, 1 when a manager did, 2 when nothing could be
checked. --out has summary.json and the pictures.
"""

from __future__ import annotations

import argparse
import json
import os
import platform
import plistlib
import shutil
import struct
import subprocess
import sys
import tempfile
import time
import traceback
import zipfile
from dataclasses import dataclass, field, replace
from datetime import datetime, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sys.path.insert(0, str(Path(sv.ROOT, "scripts")))
from password_manager_issues import STEPS, Step, verdict  # noqa: E402
from password_manager_store import MANAGERS, Unreachable, current, download, same_version  # noqa: E402

BUILT = sv.APP
STARTED = time.time()
# The boxes far apart: a card under the first would take the click meant for
# the second.
SIGN_IN = """<!doctype html><html lang=en><head><meta charset=utf-8><title>Sign in</title><style>
body{margin:0;font:16px -apple-system;background:#fff;color:#111}form{margin:60px 0 0 60px;width:420px}
label{display:block;margin:0 0 260px}input{display:block;box-sizing:border-box;width:100%;font:17px -apple-system;padding:12px;border:1px solid #bbb;border-radius:6px}
</style></head><body><form method=post action=/done><h1>Sign in</h1>
<label>Email <input id=u name=username type=email autocomplete=username></label>
<label>Password <input id=p name=password type=password autocomplete=current-password></label>
<button type=submit>Sign in</button></form></body></html>""".encode()


class Site(sv.H):
    def do_GET(self):
        if not self.path.startswith("/sign-in/"):
            return super().do_GET()
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(SIGN_IN)))
        self.end_headers()
        self.wfile.write(SIGN_IN)


sv.srv.RequestHandlerClass = Site
# A page left while it loads is no news.
sv.srv.handle_error = lambda *about: None
# By name: 1Password's passkey script runs on http://localhost only.
SITE = sv.BASE.replace("127.0.0.1", "localhost")


@dataclass(frozen=True)
class Known:
    """What one extension does, signed out."""
    # Asked of its worker; None: it answers no plain question, and Lun's own
    # (ExtensionShims.swift), answered inside its worker, stands in for one.
    question: dict | None = None
    # Its script in a page: known by what it leaves there (JavaScript), or
    # asked, and `finds`: whether it answers with the form's boxes.
    left: str = ""
    script: dict | None = None
    finds: bool = True
    # What it adds to the page for the card it draws under a clicked sign-in
    # box: a selector.
    card: str = ""
    # The page of its own its button opens in a tab; "": its popup.
    tab: str = ""


KNOWN = {
    "1password": Known(question={"name": "get-app-version"}, script={"name": "collect-frame-details", "data": {}}, tab="/app/app.html"),
    "bitwarden": Known(question={"command": "getBitwardenAutofillAttributeSettings"},
                       script={"command": "checkMostRecentlyFocusedFieldHasValue"}, finds=False),
    # Without its version it still answers: that the version is wrong.
    "protonpass": Known(question={"type": "PING", "sender": "popup"},
                        left="!!document.querySelector('form[data-protonpass-form]') && !!document.querySelector('[data-protonpass-role=root]')"),
    "dashlane": Known(left="document.querySelectorAll('input[data-dashlane-rid]').length === 2", card="[data-dashlanecreated]"),
    # Made here (control()), to go through the same steps before them.
    "control": Known(question={"hello": "worker"}, script={"hello": "page"}, card="#control-card"),
}
ASKED = {"__searchPing": True}


def until(within: float, look, every: float = 0.25):
    """What `look` gives once it gives something, or the last it gave."""
    end = time.time() + within
    while True:
        value = look()
        if value or time.time() > end:
            return value
        time.sleep(every)


def drawn(path: Path, part=None) -> float:
    """How much of a picture, or of a part of it (x, y, width, height, as
    shares of the whole), isn't its most common colour. Read as sips's BMP,
    so nothing needs installing."""
    bmp = path.with_suffix(".bmp")
    subprocess.run(["sips", "-s", "format", "bmp", str(path), "--out", str(bmp)], capture_output=True)
    try:
        data = bmp.read_bytes()
    except OSError:
        return 0
    finally:
        bmp.unlink(missing_ok=True)
    offset, = struct.unpack_from("<I", data, 10)
    width, height = struct.unpack_from("<ii", data, 18)
    step = struct.unpack_from("<H", data, 28)[0] // 8
    row, up, height = (width * step + 3) & ~3, height > 0, abs(height)
    left, top, wide, high = part or (0, 0, 1, 1)
    seen: dict = {}
    for y in range(max(0, int(top * height)), min(height, int((top + high) * height)), 2):
        base = offset + ((height - 1 - y) if up else y) * row
        for x in range(max(0, int(left * width)), min(width, int((left + wide) * width)), 2):
            # A little apart is the same colour: a soft shade isn't content.
            colour = bytes(c >> 4 for c in data[base + x * step:base + x * step + 3])
            seen[colour] = seen.get(colour, 0) + 1
    return 1 - max(seen.values()) / sum(seen.values()) if seen else 0


# How many buttons, links and boxes can be seen in what the button opened, in
# shadow trees too. Hidden, it gets no animation frames, and what fades in,
# as Proton Pass's popup does, would stay clear: each is put at its end.
BUTTONS = """(() => { let n = 0;
for (const a of document.getAnimations()) try { a.finish(); } catch (e) {}
const look = (root) => { for (const e of root.querySelectorAll('*')) {
  if (e.shadowRoot) look(e.shadowRoot);
  const r = e.getBoundingClientRect();
  if (e.matches('button, a[href], input, [role=button]') && r.width > 8 && r.height > 8 && getComputedStyle(e).visibility === 'visible') n++;
} }; look(document); return n; })()"""


def crashes(bundle: str) -> list:
    """The crash reports macOS wrote for the app `bundle` and its web
    processes, each as what stopped and the calls it was in, innermost
    first: a popup whose process is gone is blank, and says nothing itself."""
    found = []
    for path in sorted((Path.home() / "Library/Logs/DiagnosticReports").glob("*.ips")):
        try:
            if path.stat().st_mtime < STARTED:
                continue
            head, _, body = path.read_text(errors="replace").partition("\n")
            report = json.loads(body)
            if report.get("coalitionName") != bundle or json.loads(head).get("bug_type") != "309":
                continue
            calls = [f["symbol"].split("(")[0] for f in report["threads"][report["faultingThread"]]["frames"] if f.get("symbol")]
            found.append(f"{report['procName']} crashed: {' < '.join(calls[:3])}")
        except (OSError, ValueError, LookupError, TypeError):
            continue
    return found


class Failed(Exception):
    """A step that didn't do what it does in Chrome."""


class Unknown(Exception):
    """A step that couldn't be checked, through no fault of Lun's."""


@dataclass
class Try:
    """One extension, once through, in a world of its own."""
    key: str
    known: Known
    out: Path
    # Its package and store id, or its folder for the one made here.
    package: Path
    id: str = ""
    version: str = ""
    steps: list = field(default_factory=list)
    # The web process its worker is in, and seconds until WebKit had unloaded
    # it; None: it never did.
    process: int = 0
    slept_after: int | None = None
    # Its crash reports told of so far.
    crashed: int = 0
    # The sign-in page, in the second window.
    tab: str = ""

    def run(self, sleep: bool = True) -> None:
        self.work = Path(tempfile.mkdtemp(prefix="lun-password-managers-"))
        # One for each manager, the same in every run of this checkout: macOS
        # keeps a place for each name that ever had settings, and has 512 for
        # all apps together (28 Dec 2026). WebKit's folders and its key in the
        # keychain are named for it, and none is there before or left after.
        sv.use(f"pm-{self.key}")
        self.bundle = f"com.lunbrowser.lun.{sv.W}"
        self.visits = 0
        self.clean()
        try:
            self.start()
            if not self.step("installs", False, self.installs):
                return
            for name, work in (("answers", self.answers), ("popup", self.popup), ("page", self.page), ("menu", self.menu)):
                self.step(name, False, work)
            if sleep:
                # Lun gone by now fails each step below, which is what it is.
                try:
                    self.leave()
                    self.rest()
                except (RuntimeError, OSError) as error:
                    print(f"  it couldn't be left to sleep: {error}", flush=True)
                for name, work in (("popup", self.popup), ("answers", self.answers), ("page", self.page), ("menu", self.menu)):
                    self.step(name, True, work)
        finally:
            sv.finish()
            self.clean()
            shutil.rmtree(self.work, ignore_errors=True)

    def clean(self) -> None:
        """All that macOS keeps by its identifier."""
        for kind in ("WebKit", "Caches", "HTTPStorages"):
            shutil.rmtree(Path.home() / "Library" / kind / self.bundle, ignore_errors=True)
        for domain in (self.bundle, sv.SUITE):
            subprocess.run(["defaults", "delete", domain], capture_output=True)
            (Path.home() / "Library/Preferences" / f"{domain}.plist").unlink(missing_ok=True)
        (Path.home() / "Library/HTTPStorages" / f"{self.bundle}.binarycookies").unlink(missing_ok=True)
        subprocess.run(["security", "delete-generic-password", "-a", f"com.apple.WebKit.WebCrypto.master+{self.bundle}"], capture_output=True)

    def start(self) -> None:
        app = self.work / "Lun.app"
        shutil.copytree(BUILT, app, symlinks=True)
        subprocess.run(["/usr/libexec/PlistBuddy", "-c", f"Set :CFBundleIdentifier {self.bundle}", str(app / "Contents/Info.plist")], check=True)
        (app / "Contents/embedded.provisionprofile").unlink(missing_ok=True)
        subprocess.run(["codesign", "-f", "-s", "-", "--entitlements", str(Path(sv.ROOT, "Search.entitlements")), "--deep", str(app)],
                       check=True, capture_output=True)
        sv.APP = str(app)
        sv.setup(sidebar=True)
        # As split_view.py's launch, and kept from App Nap: this runs for
        # minutes with nothing on the screen.
        before = sv.running()
        subprocess.run(["open", "-n", "-g", "-j", "--env", f"SEARCH_PROBE={sv.W}", sv.APP, "--args", "-NSAppSleepDisabled", "YES"], check=True)
        if not until(60, lambda: os.path.exists(sv.SOCK)):
            raise Unknown("Lun didn't start")
        time.sleep(2)
        sv.started.update((sv.running() - before) & sv.holding())
        sv.cmd({"do": "ext-answer", "answer": "yes"})

    def step(self, name: str, slept: bool, work) -> bool:
        """`work` done and written down: what it says of how it went, unless
        it failed or couldn't be checked."""
        begun = time.time()
        try:
            ok, said = True, work(slept)
        except Failed as error:
            ok, said = False, str(error)
        except Unknown as error:
            ok, said = None, str(error)
        except (RuntimeError, OSError) as error:
            # The bench refused, was silent for 30 s, or is gone.
            ok, said = (False, str(error)) if sv.pids() else (False, "Lun quit")
        if ok is False:
            # A report comes a few seconds after the crash, or a minute (late).
            until(5, lambda: len(crashes(self.bundle)) > self.crashed, 1)
            said += self.reported()
        self.steps.append(Step(name, slept, ok, said))
        mark = {True: "ok   ", False: "FAIL ", None: "  -  "}[ok]
        print(f"  {mark}{name + (' (slept)' if slept else ''):18}{said}  [{time.time() - begun:.1f} s]", flush=True)
        return ok is not False

    def reported(self) -> str:
        """Its crash reports not told of yet, to end a step's words with."""
        reports, before = crashes(self.bundle), self.crashed
        self.crashed = len(reports)
        return "".join(f"; {each}" for each in reports[before:])

    def late(self) -> None:
        """Reports that came after their step, on the first that failed and
        names none."""
        for n, step in enumerate(self.steps):
            if step.ok is False and " crashed: " not in step.said:
                self.steps[n] = replace(step, said=step.said + self.reported())
                return

    def mentions(self, words: dict) -> bool:
        """Whether its package still has the question `words`."""
        name = next(v for v in words.values() if isinstance(v, str)).encode()
        if self.package.is_dir():
            return True
        try:
            with zipfile.ZipFile(self.package) as package:
                return any(name in package.read(each) for each in package.infolist()
                           if each.filename.endswith(".js") and each.file_size < 60_000_000)
        except (OSError, zipfile.BadZipFile):
            return True

    def own(self):
        """A page of its own to ask from, with nothing of its running there:
        its popup may take the browser's calls away from itself, as Proton's
        does. While it is open Lun keeps the worker awake."""
        page = sv.cmd({"do": "ext-page", "id": self.id, "path": "manifest.json"})["id"]
        # WebKit has an extension's pages and its worker in one process.
        self.process = until(5, lambda: next((t["process"] for t in sv.cmd({"do": "tabs"})["tabs"] if t["id"] == page), 0))
        return page

    def ask(self, call: str, good, within: float = 30):
        """What `call`, JavaScript run in a page of its own, came to, asked
        again until `good` likes it: a worker just started has yet to listen."""
        page, last = self.own(), None
        try:
            end = time.time() + within
            while time.time() < end:
                time.sleep(0.5)
                try:
                    sv.ev(page, "window.__asked = undefined; Promise.resolve().then(() => " + call + ").then("
                                "(r) => { __asked = JSON.stringify(r === undefined ? null : r) }, (e) => { __asked = JSON.stringify('error: ' + e) }); 1")
                    said = until(8, lambda: sv.ev(page, "window.__asked"))
                except RuntimeError as error:
                    # The page isn't up yet.
                    last = str(error)
                    continue
                last = json.loads(said) if said else "silence"
                if good(last):
                    return last
            raise Failed(f"asked for {within:.0f} s: {json.dumps(last)[:200]}")
        finally:
            sv.cmd({"do": "close", "id": page})

    # --- The steps ---------------------------------------------------------

    def installed(self) -> dict:
        return next((e for e in sv.cmd({"do": "extensions"})["extensions"] if e["id"] == self.id or not self.id), {})

    def installs(self, slept: bool) -> str:
        if self.package.is_dir():
            sv.cmd({"do": "ext-folder", "path": str(self.package), "yes": True})
        else:
            sv.cmd({"do": "ext-crx", "path": str(self.package), "id": self.id})
        until(90, lambda: self.installed().get("loaded"))
        found = self.installed()
        if not found.get("loaded"):
            raise Failed(found.get("failure") or found.get("stoodDown") or ("not loaded in 90 s" if found else "not installed in 90 s"))
        if self.version and not same_version(found["version"], self.version):
            raise Failed(f"version {found['version']}, where the store has {self.version}")
        self.id = found["id"]
        # In the row: a popup hangs from its button.
        sv.cmd({"do": "ext-pin", "id": self.id, "on": True})
        return found["version"]

    def answers(self, slept: bool) -> str:
        question = self.known.question
        good = (lambda r: r == "pong") if question is None else (lambda r: isinstance(r, dict))
        try:
            said = self.ask(f"chrome.runtime.sendMessage({json.dumps(question or ASKED)})", good)
        except Failed:
            if question is not None and not self.mentions(question):
                raise Unknown("this version no longer knows the question: KNOWN needs another") from None
            raise
        return json.dumps(said)[:100] if question is not None else "Lun's own question, inside its worker"

    def popup(self, slept: bool) -> str:
        if len(sv.cmd({"do": "windows"})["windows"]) != 1:
            raise Unknown("the window out of sight is still there")
        # Something else in front.
        sv.cmd({"do": "select", "id": sv.cmd({"do": "open", "url": "about:blank"})["id"]})
        begun = time.time()
        sv.cmd({"do": "ext-press", "id": self.id})
        picture = self.out / f"{self.key}-popup{'-slept' if slept else ''}.png"
        said = "nothing came up"
        try:
            while time.time() < begun + 30:
                time.sleep(0.5)
                try:
                    if self.known.tab:
                        front = next(t for t in sv.cmd({"do": "tabs"})["tabs"] if t["active"])
                        if self.known.tab not in front["url"]:
                            continue
                        size, buttons, shot = "a page of its own", sv.ev(front["id"], BUTTONS), {"do": "shot", "id": front["id"]}
                    else:
                        now = sv.cmd({"do": "ext-popup", "id": self.id, "js": BUTTONS})
                        (width, height), buttons = now["popover"].get("size") or (0, 0), now["value"]
                        size, shot = f"{width:.0f} × {height:.0f}", {"do": "ext-shot", "id": self.id}
                        if not now["popover"].get("shown") or width < 200 or height < 200:
                            said = f"{size}, or not shown"
                            continue
                except RuntimeError:
                    # Not up yet, or its page isn't.
                    continue
                said, took = f"{size}, {buttons or 0:.0f} buttons", time.time() - begun
                if not buttons:
                    continue
                sv.cmd({**shot, "path": str(picture)})
                share = drawn(picture)
                said += f", {share:.1%} drawn"
                if share > 0.005:
                    return said + f", after {took:.1f} s"
            raise Failed(f"after 30 s: {said}")
        finally:
            if not self.known.tab:
                # Pressed again, it closes.
                sv.cmd({"do": "ext-press", "id": self.id})
                time.sleep(1)

    def on(self, do: str, **more):
        """Something done to the sign-in page."""
        return sv.cmd({"do": do, "id": self.tab, "window": 2, **more})

    def visit(self) -> None:
        """A sign-in page it hasn't seen, in a window of its own that is
        drawn as if on a screen."""
        self.visits += 1
        self.address = f"{SITE}/sign-in/{self.visits}"
        sv.cmd({"do": "windows", "action": "new"})
        # Drawn first, then sent to the page: hidden while it loads, a page
        # is one they leave alone.
        tab = sv.cmd({"do": "open", "url": f"{SITE}/ready", "window": 2})["id"]
        sv.cmd({"do": "select", "id": tab, "window": 2})
        sv.cmd({"do": "layershot", "window": 2, "path": str(self.work / "staged.png"), "stage": True, "frames": 1})
        self.tab = tab
        if not until(10, lambda: self.on("eval", js="document.visibilityState").get("value") == "visible"):
            raise Unknown("no page is drawn out of sight here")
        # Left as it came into sight, that page's script was put in the next
        # one instead: Proton Pass then ran there twice, and neither marked
        # the form (6 of 24 pages; none of 24 after a moment).
        time.sleep(2)
        self.on("go", url=self.address)
        if not until(20, lambda: self.on("eval", js="document.readyState === 'complete' && !!document.getElementById('p')").get("value")):
            raise Unknown("the sign-in page didn't load")

    def leave(self) -> None:
        """The second window closed, and the first in front again."""
        self.tab = ""
        if len(sv.cmd({"do": "windows"})["windows"]) > 1:
            sv.cmd({"do": "windows", "action": "close", "n": 2})
            sv.cmd({"do": "windows", "action": "front", "n": 1})

    def page(self, slept: bool) -> str:
        self.visit()
        if self.known.left:
            if not until(45, lambda: self.on("eval", js=self.known.left).get("value")):
                raise Failed("nothing of its in the page after 45 s")
            return "it marked the form"
        call = (f"chrome.tabs.query({{}}).then((tabs) => chrome.tabs.sendMessage(tabs.find((t) => t.url === {json.dumps(self.address)}).id, "
                f"{json.dumps(self.known.script)}))")
        # Both boxes, by the names the page gives them.
        found = lambda r: isinstance(r, dict) and all(f'"{name}"' in json.dumps(r) for name in ("username", "password"))  # noqa: E731
        try:
            self.ask(call, found if self.known.finds else lambda r: isinstance(r, bool), 20)
        except Failed:
            if not self.mentions(self.known.script):
                raise Unknown("this version no longer knows the question: KNOWN needs another") from None
            raise
        return "it answered with the form's two boxes" if self.known.finds else "it answered"

    def menu(self, slept: bool) -> str:
        if not self.tab:
            raise Unknown("no sign-in page")
        # Dashlane listens for a click a while after it has marked the boxes:
        # clicked at once, its card came in 11 of 15 pages on a busy Mac, and
        # in 15 of 15 after this. Nothing there, it is clicked again, as
        # somebody would.
        time.sleep(3)
        for box, name in (("#u", "email"), ("#p", "password")):
            if not self.known.card:
                self.on("tap", selector=box)
                time.sleep(3)
                if self.shown(box, slept):
                    raise Unknown(f"new: it shows something at the {name} box, which KNOWN says nothing of")
            elif not any(self.clicked(box, slept) for _ in range(3)):
                there = self.on("eval", js=f"!!document.querySelector({json.dumps(self.known.card)})").get("value")
                raise Failed(f"{'its card is empty' if there else 'nothing'} under the {name} box after three clicks")
        if self.known.card:
            return "its card, under both boxes"
        raise Unknown("nothing there signed out, as in Chrome")

    def clicked(self, box: str, slept: bool) -> bool:
        self.on("tap", selector=box)
        return until(6, lambda: self.shown(box, slept), 0.5)

    def shown(self, box: str, slept: bool) -> bool:
        """Whether anything is drawn under a box, or at its right end, where
        the page has nothing of its own. Seen in a picture: these cards are
        in closed shadow trees, which tell a page neither place nor size."""
        x, y, width, height, across, down = json.loads(self.on(
            "eval", js=f"(() => {{ const r = document.querySelector({json.dumps(box)}).getBoundingClientRect();"
                       " return JSON.stringify([r.x, r.y, r.width, r.height, innerWidth, innerHeight]); })()")["value"])
        picture = self.out / f"{self.key}-page{'-slept' if slept else ''}.png"
        self.on("shot", path=str(picture))
        under, end = (x, y + height + 8, width, 100), (x + width - 50, y + 6, 40, height - 12)
        return any(drawn(picture, (left / across, top / down, wide / across, high / down)) > 0.03 for left, top, wide, high in (under, end))

    def rest(self) -> None:
        """Left alone until its worker is unloaded, with nothing of its open:
        an open page of its own keeps it awake."""
        blank = sv.cmd({"do": "open", "url": "about:blank"})["id"]
        sv.cmd({"do": "select", "id": blank})
        # The tabs it opened itself (a welcome page) are its to close. Asking
        # also says which process to watch.
        try:
            self.ask("chrome.tabs.query({}).then((tabs) => Promise.all(tabs.filter((t) => t.url && !t.url.startsWith('about:') && t.url !== location.href)"
                     ".map((t) => chrome.tabs.remove(t.id)))).then(() => 'closed')", lambda r: r == "closed")
        except Failed as error:
            print(f"  its own pages stay open, {error}")
        for tab in sv.cmd({"do": "tabs"})["tabs"]:
            if tab["id"] != blank and tab["bench"]:
                sv.cmd({"do": "close", "id": tab["id"]})
        begun = time.time()
        if self.process and until(90, lambda: subprocess.run(["kill", "-0", str(self.process)], capture_output=True).returncode != 0, 1):
            self.slept_after = round(time.time() - begun)
        print(f"  its worker {f'slept after {self.slept_after} s' if self.slept_after else 'was still awake after 90 s'}", flush=True)


def control(folder: Path) -> Path:
    """An extension with a worker, a popup, a script and a card under the
    box, which does at once what the managers are asked to do."""
    folder.mkdir(parents=True)
    files = {
        "manifest.json": json.dumps({
            "manifest_version": 3, "name": "Control", "version": "1.0", "background": {"service_worker": "worker.js"},
            "permissions": ["tabs"], "host_permissions": ["http://localhost/*"], "action": {"default_popup": "popup.html"},
            "content_scripts": [{"matches": ["http://localhost/*"], "js": ["page.js"]}]}),
        "worker.js": "chrome.runtime.onMessage.addListener((m, s, reply) => { if (m.hello === 'worker') reply({ here: true }); });",
        "popup.html": "<!doctype html><meta charset=utf-8><body style='margin:0;width:320px;height:400px;font:16px -apple-system'>"
                      "<h1>Control</h1><button>Log in</button>",
        "page.js": """
chrome.runtime.onMessage.addListener((m, s, reply) => {
  if (m.hello === 'page') reply({ boxes: [...document.querySelectorAll('input')].map((i) => i.name) });
});
addEventListener('click', (e) => {
  if (!e.isTrusted || e.target.tagName !== 'INPUT') return;
  const card = document.getElementById('control-card') || document.body.appendChild(document.createElement('div'));
  const r = e.target.getBoundingClientRect();
  card.id = 'control-card'; card.textContent = 'Unlock Control to log in';
  card.style.cssText = `position:fixed;left:${r.left}px;top:${r.bottom + 4}px;width:300px;height:80px;background:#eef;font:18px -apple-system`;
}, true);
""",
    }
    for name, text in files.items():
        (folder / name).write_text(text)
    return folder


def attempt(one: Try, sleep: bool = True) -> str:
    """Once through; why it couldn't be, if it couldn't."""
    try:
        one.run(sleep)
    except Unknown as error:
        return str(error)
    except Exception as error:  # This script's own mistake: never the end of the others.
        traceback.print_exc()
        return f"this check broke: {error!r}"
    return ""


def told(attempt: Try) -> dict:
    return {"slept_after": attempt.slept_after,
            "steps": [{"step": s.name, "slept": s.slept, "ok": s.ok, "said": s.said} for s in attempt.steps]}


def table(managers: list) -> str:
    """The last attempt of each, one line for each: before / after the sleep."""
    mark = {True: "ok", False: "FAIL", None: "-"}
    lines = [f"{'':13}{'version':14}" + "".join(f"{name:14}" for name in STEPS) + "slept after"]
    for manager in managers:
        last = manager["attempts"][-1] if manager["attempts"] else {"steps": [], "slept_after": None}
        cells = []
        for name in STEPS:
            found = [mark[s["ok"]] for s in last["steps"] if s["step"] == name]
            cells.append(f"{' / '.join(found):14}")
        slept = f"{last['slept_after']} s" if last["slept_after"] else ""
        lines.append(f"{manager['name']:13}{manager['version']:14}{''.join(cells)}{slept:13}{manager['result']}{': ' + manager['why'] if manager['why'] else ''}")
    return "\n".join(lines)


def main() -> int:
    parser = argparse.ArgumentParser(description="The real password managers in a hidden Lun, signed out.")
    parser.add_argument("only", nargs="*", metavar="manager", help=" ".join(m.key for m in MANAGERS))
    parser.add_argument("--out", type=Path, help="where the summary and the pictures go")
    args = parser.parse_args()
    unknown = set(args.only) - {m.key for m in MANAGERS}
    if unknown:
        parser.error(f"no such manager: {', '.join(sorted(unknown))}")
    out = (args.out or Path(tempfile.mkdtemp(prefix="lun-password-managers-out-"))).resolve()
    out.mkdir(parents=True, exist_ok=True)
    info = plistlib.loads(Path(BUILT, "Contents/Info.plist").read_bytes())
    commit = subprocess.run(["git", "-C", str(sv.ROOT), "rev-parse", "HEAD"], capture_output=True, text=True).stdout.strip()
    summary = {"when": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"), "lun": info["CFBundleShortVersionString"],
               "commit": commit, "macos": platform.mac_ver()[0], "managers": []}
    packages = Path(tempfile.mkdtemp(prefix="lun-password-managers-store-"))
    tried: dict = {}
    try:
        print("An extension made here, first")
        works = False
        for turn in (1, 2):
            first = Try("control", KNOWN["control"], packages / f"control-{turn}-out", control(packages / f"control-{turn}"))
            first.out.mkdir()
            why = attempt(first, sleep=False)
            works = not why and all(step.ok for step in first.steps)
            if works:
                break
        if not works:
            print(f"\nNot even that one works here{': ' + why if why else ''}: Lun or this Mac, not the managers. None was checked.")
            return 2
        for manager in MANAGERS:
            if args.only and manager.key not in args.only:
                continue
            told_of = {"key": manager.key, "name": manager.name, "version": "", "result": "unchecked", "why": "", "attempts": []}
            summary["managers"].append(told_of)
            print(f"\n{manager.name}", flush=True)
            try:
                found = current(manager)
                told_of["version"] = found.version
                package = download(found, packages / manager.key)
            except Unreachable as error:
                told_of["why"] = f"the store: {error}"
                print(f"  not checked, {told_of['why']}")
                continue
            print(f"  {found.version} in the store")
            tries = tried[manager.key] = []
            for turn in (1, 2):
                if turn == 2:
                    print("  once more, from nothing")
                one = Try(manager.key, KNOWN[manager.key], out, package, manager.id, found.version)
                told_of["why"] = attempt(one)
                tries.append(one)
                told_of["result"] = verdict([t.steps for t in tries])
                if told_of["result"] == "passed":
                    break
    finally:
        shutil.rmtree(packages, ignore_errors=True)
        for told_of in summary["managers"]:
            for one in tried.get(told_of["key"], []):
                one.late()
                told_of["attempts"].append(told(one))
        (out / "summary.json").write_text(json.dumps(summary, indent=2, ensure_ascii=False) + "\n")
    print("\n" + table(summary["managers"]) + f"\n\n{out}")
    results = [manager["result"] for manager in summary["managers"]]
    return 1 if "failed" in results else 0 if "passed" in results else 2


if __name__ == "__main__":
    sys.exit(main())
