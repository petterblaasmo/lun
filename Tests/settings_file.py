"""File › Export › Settings… and Import Settings… (SettingsFile.swift, #309).

Build first (`./build.sh`), then `python3 Tests/settings_file.py`. Hidden
probe worlds only (SEARCH_PROBE, see split_view.use), one after the other;
nothing shows. The settings written here are the worlds' own suites.

1. A world with the tabs in the sidebar, Kagi and a few sites kept awake
   exports its settings. The file is a property list holding them, and not
   the switch that lets the bench drive it, nor the welcome's note.
2. A fresh world reads the file: it says what would change and changes
   nothing until told to take it; taken, the window has its sidebar and
   Kagi at once, and reading the file again finds nothing left to change.
"""
import plistlib
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

OUT = Path(tempfile.mkdtemp(prefix="lun-settings-file-"))
FILE = OUT / "Lun Settings.plist"


def write(key, kind, value):
    subprocess.run(["defaults", "write", sv.SUITE, key, kind, value], check=True)


def export(t):
    sv.use("settings-export")
    try:
        sv.setup(sidebar=True, **{"tabs.clearKeepsFront": True})
        write("search.engine", "-string", "kagi")
        write("tabs.awakeSites", "-array", "music.example.com")
        sv.launch()
        said = sv.cmd({"do": "settings-file", "export": str(FILE)})
        t.ok("it says it exported", said.get("said") == "Settings exported", said)
    finally:
        sv.finish()
    top = plistlib.loads(FILE.read_bytes())
    settings = top.get("settings", {})
    t.ok("the file says what it is", top.get("format") == "lun-settings", top.get("format"))
    t.ok("…with the world's settings", settings.get("sidebar") is True and settings.get("search.engine") == "kagi"
         and settings.get("tabs.awakeSites") == ["music.example.com"] and settings.get("tabs.clearKeepsFront") is True,
         {k: settings.get(k) for k in ["sidebar", "search.engine", "tabs.awakeSites", "tabs.clearKeepsFront"]})
    t.ok("…and the shortcuts", isinstance(top.get("shortcuts"), dict), top.get("shortcuts"))
    t.ok("…but not what lets the bench in, nor the welcome's note",
         not {"bench", "agents", "welcomed", "downloads"} & settings.keys(), sorted(settings.keys()))


def bring_in(t):
    sv.use("settings-import")
    try:
        sv.setup(sidebar=False)
        sv.launch()
        read = sv.cmd({"do": "settings-file", "import": str(FILE)})
        wanted = {"sidebar", "search.engine", "tabs.awakeSites", "tabs.clearKeepsFront"}
        t.ok("it says what would change", wanted <= set(read["changes"]), read["changes"])
        t.ok("…passes nothing over", read["ignored"] == [], read["ignored"])
        t.ok("…and changes nothing yet", read["sidebar"] is False and read["engine"] != "kagi", read)
        took = sv.cmd({"do": "settings-file", "import": str(FILE), "take": True})
        t.ok("taken, the window has them at once", took["sidebar"] is True and took["engine"] == "kagi", took)
        t.ok("…and says how many", took.get("said", "").endswith("imported"), took.get("said"))
        again = sv.cmd({"do": "settings-file", "import": str(FILE)})
        t.ok("read again, nothing is left to change", again["changes"] == [] and again["shortcuts"] == 0, again)
        sv.quit()
        line = subprocess.run(["defaults", "read", sv.SUITE, "search.engine"], capture_output=True, text=True).stdout.strip()
        t.ok("…and it is in the world's settings", line == "kagi", line)
    finally:
        sv.finish()


def main():
    t = sv.T()
    try:
        export(t)
        bring_in(t)
    finally:
        t.done()
        shutil.rmtree(OUT, ignore_errors=True)
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
