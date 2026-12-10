#!/usr/bin/env python3
"""A key WebKit refuses never stops Lun (#1390), in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/extension_refused_keys.py`;
LUN_APP=/path/to/Lun.app runs it against another build. The app runs hidden
in a world of its own (split_view.py's harness), removed afterwards.

WebKit throws when an extension command is given a key it has no place for,
⌘; say, and the app quits. Settings › Shortcuts took such a key, saved it,
and handed it over again as the extension loaded: Lun quit at every launch.

1. Saved: ⌘; kept by 0.4.6 for a test extension's command, beside keys of
   your own. Lun starts and stays, that command has no key, and the others
   keep theirs.
2. A settings file with the same, and with a key's name ("left"): taken, Lun
   stays, and neither key is the extension's.
3. A manifest's own keys (⇧⌘←, ⌥⇧Home, ⌘F5, ⌥Space) are as WebKit read them
   throughout.
"""
import json
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("extension-refused-keys")
sv.APP = os.environ.get("LUN_APP", sv.APP)
work = Path(tempfile.mkdtemp(prefix="lun-refused-keys-"))
ASKED = {"panel": "Alt+Shift+P", "left": "Ctrl+Shift+Left", "home": "Alt+Shift+Home"}
MORE = {"f5": "Ctrl+F5", "space": "Alt+Space"}


def extension(name, keys):
    folder = work / name
    folder.mkdir()
    (folder / "bg.js").write_text("")
    (folder / "manifest.json").write_text(json.dumps({
        "manifest_version": 3, "name": name, "version": "1.0", "background": {"service_worker": "bg.js"},
        "commands": {id: {"suggested_key": {"default": key}, "description": id} for id, key in keys.items()}}))
    return folder


def combo(key, **mods):
    return {"key": {"key": key, "command": True, "option": False, "control": False, "shift": False, **mods}}


def alive():
    """The probe is still there, and stays for a moment."""
    for _ in range(8):
        if not (sv.started & sv.running()): return False
        time.sleep(0.5)
    return True


def keys(name, within=20):
    """The extension's commands as WebKit holds them, or None if it never loads."""
    end = time.time() + within
    while time.time() < end:
        try:
            ext = next((x for x in sv.cmd({"do": "extensions"})["extensions"] if x["name"] == name and x["loaded"]), None)
        except (OSError, RuntimeError, ValueError):
            return None
        if ext: return {c["id"]: c["key"] for c in ext["commands"]}
        time.sleep(0.25)
    return None


def trouble():
    """What ended the app, from the record it keeps of its own."""
    try: return next(l for l in Path(sv.SUPPORT, "crash.log").read_text().splitlines() if "—" in l)
    except (OSError, StopIteration): return "no crash.log"


def main():
    t = sv.T()
    try:
        sv.setup(sidebar=True)
        sv.launch()
        sv.cmd({"do": "ext-answer", "answer": "yes"})
        for name, asked in (("Refused keys", ASKED), ("Manifest keys", MORE)):
            sv.cmd({"do": "ext-folder", "path": str(extension(name, asked)), "yes": True})
            keys(name)
        first, more = keys("Refused keys"), keys("Manifest keys")
        t.ok("a manifest's keys are as it asks", first == {"panel": "⌥⇧P", "left": "⇧⌘\uf702", "home": "⌥⇧\uf729"}
             and more == {"f5": "⌘\uf708", "space": "⌥ "}, (first, more))
        id = next(x["id"] for x in sv.cmd({"do": "extensions"})["extensions"] if x["name"] == "Refused keys")
        sv.quit()

        # As 0.4.6 saved them.
        mine = {f"ext:{id}:panel": combo(";"), f"ext:{id}:home": combo("ø", option=True), "view.fold": combo("y", option=True)}
        subprocess.run(["defaults", "write", sv.SUITE, "shortcuts", "-data", json.dumps(mine).encode().hex()], check=True)
        for n in (1, 2):
            sv.started.clear()
            sv.launch()
            got = keys("Refused keys") if sv.started else None
            t.ok(f"launch {n} with ⌘; saved: Lun stays", bool(sv.started) and alive(), trouble())
            t.ok("…the command has no key, the one beside it and the manifest's have theirs",
                 got == {"panel": "", "left": "⇧⌘\uf702", "home": "⌥⌘Ø"}, got)
            t.ok("…and the other extension's are untouched", keys("Manifest keys") == more)
            sv.quit()

        # A settings file, into a Lun with nothing changed.
        subprocess.run(["defaults", "delete", sv.SUITE, "shortcuts"], check=True)
        sv.started.clear()
        sv.launch()
        keys("Refused keys")
        file = work / "Lun Settings.plist"
        for key in (";", "left"):
            top = {"format": "lun-settings", "version": 1, "settings": {},
                   "shortcuts": {**mine, f"ext:{id}:panel": combo(key)}}
            file.write_bytes(plistlib.dumps(top))
            try: said = sv.cmd({"do": "settings-file", "import": str(file), "take": True})
            except (OSError, RuntimeError, ValueError) as e: said = repr(e)
            t.ok(f"a settings file with ⌘ and {key!r}: Lun stays", bool(sv.started) and alive(), (said, trouble()))
            got = keys("Refused keys")
            t.ok("…and WebKit has only the keys it takes", got == {"panel": "", "left": "⇧⌘\uf702", "home": "⌥⌘Ø"}, got)
            if not sv.started & sv.running():
                subprocess.run(["defaults", "delete", sv.SUITE, "shortcuts"], capture_output=True)
                sv.started.clear(); sv.launch(); keys("Refused keys")
    finally:
        sv.finish()
        shutil.rmtree(work, ignore_errors=True)
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
