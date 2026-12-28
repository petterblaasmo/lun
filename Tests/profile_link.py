"""A link for a named profile, from a script, to a running Lun (#1479).

Build first (`./build.sh debug`), then, hidden and under the probe lock:
`lockf -t 900 /private/tmp/claude-501/search-probe.lock /usr/bin/python3 Tests/profile_link.py`.
Started hidden in a world of its own, its folder named with --user-data-dir
so that a second Lun finds the first holding it (InstanceLock), as two
copies of the real app do. The first is launched with `--profile uat` and a
link, which opens in uat's window. Second Luns then pass links on to it
(Handover.toProfile): by the executable, for its exit status and stderr,
and by `open -n -g`, the form a script uses. Each link lands in a tab of
the profile named, in any case, and nowhere else; a profile there isn't
is an error and opens nothing; the first Lun stays hidden and behind the
whole time, with no window on screen.
"""
import hashlib
import json
import os
import subprocess
import sys
import time
import uuid
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import probe_settings  # noqa: E402
import split_view as sv  # noqa: E402

sv.use("profile-link")
EXE = sv.APP + "/Contents/MacOS/Lun"
# A folder named with --user-data-dir has settings of its own, named after
# it (Store.settingsSuite).
DATA_SUITE = "com.lunbrowser.lun.data." + hashlib.sha256(sv.SUPPORT.encode()).hexdigest()


def extension_suites():
    """The settings its profiles' extensions have: in such a folder, by each
    profile's id mixed with the folder's path (Store.webKitID)."""
    try:
        ids = [p["id"].lower() for p in json.load(open(f"{sv.SUPPORT}/profiles.json"))]
    except (OSError, ValueError):
        return []
    mixed = [hashlib.sha256(f"{sv.SUPPORT}|{id}".encode()).digest()[:16] for id in ids]
    return [f"com.lunbrowser.lun.extensions.{sv.W}.{str(uuid.UUID(bytes=x, version=5)).upper()}" for x in mixed]


def windows():
    return sv.cmd({"do": "windows"})["windows"]


def tabs(profile):
    return [u for w in windows() if w["profile"] == profile for u in w["tabs"]]


def everywhere():
    return [u for w in windows() for u in w["tabs"]]


def frontmost():
    asn = subprocess.run(["lsappinfo", "front"], capture_output=True, text=True).stdout.strip()
    out = subprocess.run(["lsappinfo", "info", "-only", "pid", asn], capture_output=True, text=True).stdout
    return out.split("=")[-1].strip()


def hidden(pid):
    asn = subprocess.run(["lsappinfo", "find", f"pid={pid}"], capture_output=True, text=True).stdout.strip()
    out = subprocess.run(["lsappinfo", "info", "-only", "hidden", asn], capture_output=True, text=True).stdout
    return '"Hidden"=true' in out


def second(*args):
    """A second Lun by its executable: its exit status and stderr."""
    env = dict(os.environ, SEARCH_PROBE=sv.W)
    run = subprocess.run([EXE, "--user-data-dir", sv.SUPPORT, *args], env=env, capture_output=True, text=True, timeout=30)
    time.sleep(1.5)
    return run.returncode, run.stderr.strip()


def quiet(t, pid, label):
    up = [w["n"] for w in windows() if w["shown"]]
    t.ok(f"no window on screen ({label})", not up, up)
    t.ok(f"Lun still hidden ({label})", hidden(pid))
    t.ok(f"Lun not in front ({label})", frontmost() != pid, frontmost())
    if up:
        sv.quit()
        sys.exit("a window reached the screen: stopped")


def main():
    t = sv.T()
    sv.setup()
    os.makedirs(sv.SUPPORT, exist_ok=True)
    subprocess.run(["defaults", "delete", DATA_SUITE], capture_output=True)
    for k in ["bench", "welcomed"]:
        subprocess.run(["defaults", "write", DATA_SUITE, k, "-bool", "true"])
    before = sv.running()
    subprocess.run(["open", "-n", "-g", "-j", "--env", f"SEARCH_PROBE={sv.W}", "--env", "SEARCH_TAKES_LINKS=1", sv.APP,
                    "--args", "--user-data-dir", sv.SUPPORT, "--profile", "uat", f"{sv.BASE}/at-launch"])
    for _ in range(150):
        if os.path.exists(sv.SOCK):
            break
        time.sleep(0.1)
    time.sleep(3)
    sv.started.update((sv.running() - before) & sv.holding())
    pids = sv.pids()
    if len(pids) != 1:
        for p in sv.running() - before:
            subprocess.run(["kill", p])
        sys.exit(f"expected one probe, found {pids}")
    pid = pids[0]
    try:
        t.ok("a launch's link opens in its --profile", f"{sv.BASE}/at-launch" in tabs("uat"), windows())
        quiet(t, pid, "launch")

        print("-- a second Lun, by its executable")
        code, err = second("--profile", "Personal", f"{sv.BASE}/to-personal")
        t.ok("passed on: exit 0", code == 0, err)
        t.ok("opens in Personal", f"{sv.BASE}/to-personal" in tabs("Personal"), windows())
        t.ok("and not in uat", f"{sv.BASE}/to-personal" not in tabs("uat"))
        quiet(t, pid, "to Personal")

        code, err = second("--profile=UAT", f"{sv.BASE}/to-uat-1", f"{sv.BASE}/to-uat-2")
        t.ok("several, any case: exit 0", code == 0, err)
        t.ok("both open in uat", {f"{sv.BASE}/to-uat-1", f"{sv.BASE}/to-uat-2"} <= set(tabs("uat")), windows())
        quiet(t, pid, "to uat")

        code, err = second("--profile", "prod", f"{sv.BASE}/to-prod")
        t.ok("a profile there isn't: exit 1", code == 1, code)
        t.ok("said on stderr", "no profile called “prod”" in err, err)
        t.ok("opened nowhere", f"{sv.BASE}/to-prod" not in everywhere(), everywhere())
        t.ok("and made no profile", {w["profile"] for w in windows()} <= {"uat", "Personal"}, windows())
        quiet(t, pid, "unknown profile")

        print("-- a second Lun, by open -n -g")
        subprocess.run(["open", "-n", "-g", "--env", f"SEARCH_PROBE={sv.W}", sv.APP,
                        "--args", "--user-data-dir", sv.SUPPORT, "--profile", "uat", f"{sv.BASE}/by-open"])
        for _ in range(50):
            if f"{sv.BASE}/by-open" in tabs("uat"):
                break
            time.sleep(0.2)
        t.ok("open -n -g: opens in uat", f"{sv.BASE}/by-open" in tabs("uat"), windows())
        quiet(t, pid, "open -n -g")
        time.sleep(1)
        t.ok("every second Lun has gone", sv.running() - before == {pid}, sv.running() - before)
    finally:
        extensions = extension_suites()
        sv.finish()
        probe_settings.forget(DATA_SUITE, *extensions)
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
