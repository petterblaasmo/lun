#!/usr/bin/env python3
"""Runs the hidden probes in Tests/*.py, one line for each as it ends.

    scripts/probes.py --night                the night's list, Tests/probes-nightly.txt
    scripts/probes.py swipe_back arc_pins    just these
    scripts/probes.py --all --part 2/8       an eighth of all there are

Build the dev app first (`./build.sh debug`). A probe is a script of its own
that starts build/Lun.app hidden, in a world of its own, and drives it
(Tests/split_view.py): nothing comes on screen and nobody's own Lun is
touched. This only starts them, one process each, and reads what they say.

    passed       every check, with how many there were
    FAILED       twice, the second time with nothing beside it; the first
                 check that failed is on the line
    flaky        failed, then passed when it ran again alone
    known        failed, and Tests/probes-failing.txt says why
    slowed       failed, but macOS held its Lun back meanwhile (see Watch):
                 that says nothing of Lun, so run it again
    timed out    stopped after its limit (--limit, or its own in the list
                 below), twice
    skipped      not a probe, or one that can't be run like this
                 (Tests/probes-apart.txt). One of those named on the command
                 line runs all the same, unless it is no probe at all.

Two that would share a world never run at a time, whatever --jobs says, and
one that list calls `alone` waits for all the others to be done.

A probe that is stopped is first asked to stop, which has it quit its Lun and
clear its world away, as its own `finally` does. What is left after that, or
after any probe, is looked for by this run's own mark in its environment and
by the world's own socket, never by name: another Lun, someone's own or
another run's, is never touched.

--through "<command>" puts a command before each probe, for a Mac where
probes wait in a line for each other. The limit counts from when the probe
itself starts, not from when it stood in line.

--out keeps results.jsonl, a line for each probe as it ends, results.json at
the end, and all that a failed one said, in a file of its own. --continue
leaves out what results.jsonl already has, but for the slowed, so a long run
can be stopped and gone on with.

It ends with 1 if a probe failed or was stopped twice; else with 75, "try
again later" in sysexits.h, if one was slowed: nothing is known to be wrong,
and nobody should take it for a run that passed. Otherwise with 0.
"""

from __future__ import annotations

import argparse
import concurrent.futures
import functools
import importlib.util
import json
import os
import re
import shlex
import signal
import subprocess
import sys
import threading
import time
import uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TESTS = ROOT / "Tests"
APP = ROOT / "build" / "Lun.app"
# Seconds a probe has, unless Tests/probes-apart.txt gives it more. Most are
# done in half a minute; the runner on GitHub takes about twice that.
LIMIT = 300
# Seconds a probe has to quit its Lun and clear up, once asked to stop.
GRACE = 25
# The priority of a process macOS holds back, as `taskpolicy -b` does: a hidden
# Lun is at 28 to 61 otherwise.
SLOWED = 4
# Seconds between two looks at it.
LOOK = 2
# Ends a run in which nothing failed, but not every answer counts.
TRY_AGAIN = 75
# Has a process read and write settings files itself (see as_probe).
ROUND = "__CFPREFERENCES_AVOID_DAEMON"
# The world of a probe that names none (split_view.py).
SHARED_WORLD = "split-tests"
# Why a probe is left out, by the word Tests/probes-apart.txt has for it.
KINDS = {
    "helper": "not a probe",
    "arguments": "needs arguments",
    "internet": "needs the internet",
    "account": "needs an account",
    "timing": "measures time or memory: run it by itself, with nothing beside it",
    "pillow": "needs Pillow (python3 -m pip install pillow numpy)",
    "settings": f"needs macOS's settings service, and {ROUND} is set",
}
# What ./bench's probes print for a check, and a few in words of their own.
FAILED_CHECK = re.compile(r"^\s*(?:FAIL(?:ED)?|✗|not ok)\b[ :]*(?P<what>.*)$")
PASSED_CHECK = re.compile(r"^\s*(?:ok|OK|PASS|✓)\b")
SKIPPED_CHECK = re.compile(r"^\s*(?:skip|SKIP|skipped)\b[ :]*(?P<why>.*)$")

printing = threading.Lock()


# ---- what there is to run

def listed(path: Path) -> dict[str, str]:
    """The probes a file names, one to a line, to what it says after a #."""
    out: dict[str, str] = {}
    if path.exists():
        for line in path.read_text().splitlines():
            name, _, why = line.partition("#")
            if name.strip():
                out[name.strip()] = why.strip()
    return out


def apart(path: Path = TESTS / "probes-apart.txt") \
        -> tuple[dict[str, tuple[str, str]], dict[str, int], set[str], set[str]]:
    """Which probes a run leaves out, to the kind and why; how long the ones
    have that need more than LIMIT (`name 600 # why`); the ones that need
    macOS's settings service (`name settings # why`, see as_probe); and the
    ones that run with no other beside them (`name alone # why`)."""
    left_out: dict[str, tuple[str, str]] = {}
    limits: dict[str, int] = {}
    service: set[str] = set()
    alone: set[str] = set()
    for entry, why in listed(path).items():
        name, *words = entry.split()
        for word in words:
            if word.isdigit():
                limits[name] = int(word)
            elif word == "alone":
                alone.add(name)
            elif word == "settings" and (os.environ.get("CI") or not os.environ.get(ROUND)):
                service.add(name)
            elif word == "pillow" and importlib.util.find_spec("PIL"):
                pass
            elif word in KINDS:
                left_out[name] = (word, why)
            else:
                sys.exit(f"{path.name}: {name}: no such kind as {word!r} (alone, {', '.join(KINDS)})")
    return left_out, limits, service, alone


def why(kind: str, reason: str) -> str:
    return f"{KINDS[kind]}: {reason}" if reason else KINDS[kind]


def every() -> list[str]:
    return sorted(p.stem for p in TESTS.glob("*.py"))


# A world named: sv.use("this"), or with a {…} in it, all of that beginning.
NAMES_WORLD = re.compile(r"""\b(?:use|harness)\(f?["']([^"'{]+)(\{?)""")
# One that starts Lun by itself says its world's name, then the checkout's tag.
OWN_WORLD = re.compile(r"""(?:\w+\.)?W = f?["']([^"'{]+)-["'{]""")


@functools.lru_cache(maxsize=None)
def named_worlds(name: str) -> tuple[frozenset[str], str | None]:
    """The worlds a probe's source names on its way, and the one it is left in
    once it is loaded: the last named, by itself or by another probe it
    imports. That one names its own as it is imported, so agent_files, which
    said "agent-files" and then took its tools from agent_control, ran in
    agent_control's world, as three others did (28 Dec 2026)."""
    others: set[str] = set()
    loaded = {"split_view", name}
    last = None
    for line in (TESTS / f"{name}.py").read_text(errors="replace").splitlines():
        if found := re.match(r"(?:from (\S+) import|import (.+))", line):
            for module in (found[1] or found[2]).split("#")[0].split(","):
                module = module.split()[0]
                if module not in loaded and (TESTS / f"{module}.py").exists():
                    last = named_worlds(module)[1] or last
                loaded.add(module)  # a second import of it runs nothing
        for world, more in NAMES_WORLD.findall(line):
            if line[0].isspace():
                others.add(world + ("*" if more else ""))
            else:
                last = world + ("*" if more else "")
        if found := OWN_WORLD.match(line):
            others.add(found[1])
    return frozenset(others), last


def worlds(name: str) -> set[str]:
    """The worlds a probe starts Lun in. Two probes with one in common can't
    run at the same time: the second would quit the first one's Lun and take
    its files."""
    others, last = named_worlds(name)
    return set(others) | ({last} if last else set()) or {SHARED_WORLD}


# ---- one probe

def as_probe(path: str) -> None:
    """Runs a probe here, in this process, which is its own: with patience
    for a slow launch, and, on your own Mac, round macOS's settings service.

    The service holds 512 settings files open, for every app on the Mac
    together, and one it has opened stays: each world's settings are a file,
    so a run of all the probes took the places of everybody's apps, and none
    could read or save a setting until the service was started anew (28 Dec
    2026). With __CFPREFERENCES_AVOID_DAEMON (set in `one`, and handed on by
    `open`) the probe and its Lun read and write the files themselves.

    Lun then writes what was changed three to four seconds later, ten when it
    wrote something just before, and not at all if it quits first. So what
    looks at the file, or quits Lun to see what is kept, waits for that,
    here, for all of them: before a quit, which they do often, the full time
    only when it is their second try."""
    import runpy
    import socket
    late = float(os.environ.get("LUN_PROBE_LATE", 5))
    clearing = 0
    run, sendall = subprocess.run, socket.socket.sendall

    def patient_run(args, *more, **keys):
        if not clearing and isinstance(args, (list, tuple)) and list(args[:1]) == ["defaults"] \
                and args[1] in ("read", "export") and str(args[2]).startswith("com.lunbrowser."):
            time.sleep(11)
        return run(args, *more, **keys)

    def patient_sendall(self, data, *more):
        if not clearing and b'"do": "quit"' in bytes(data):
            time.sleep(late)
        return sendall(self, data, *more)

    def at_once(clear):
        # The world goes with it: nothing to wait for.
        def cleared():
            nonlocal clearing
            clearing += 1
            try:
                clear()
            finally:
                clearing -= 1
        return cleared

    sys.path.insert(0, str(TESTS))
    sys.argv = [path]
    if os.environ.get(ROUND):
        subprocess.run, socket.socket.sendall = patient_run, patient_sendall
    if "split_view" in Path(path).read_text(errors="replace"):
        import split_view as sv
        if os.environ.get(ROUND):
            sv.wipe, sv.finish = at_once(sv.wipe), at_once(sv.finish)
        launch = sv.launch

        def launched(*given, **named):
            # It waits 15 s for Lun's socket and goes on. A new copy of the app
            # on a busy Mac, or GitHub's first launch of the day, takes longer.
            launch(*given, **named)
            until = time.monotonic() + 60
            if not os.path.exists(sv.SOCK):
                while not os.path.exists(sv.SOCK) and time.monotonic() < until:
                    time.sleep(0.2)
                time.sleep(2)
                sv.started.update(sv.holding())
        sv.launch = launched
    runpy.run_path(path, run_name="__main__")


def said(lines: list[str], code: int | None) -> dict:
    """What a probe's output comes to: how many checks passed, the first that
    failed, or what stopped it when none did."""
    failed = [m.group("what").strip() for line in lines if (m := FAILED_CHECK.match(line))]
    passed = sum(1 for line in lines if PASSED_CHECK.match(line))
    skips = [m.group("why").strip() for line in lines if (m := SKIPPED_CHECK.match(line))]
    first = failed[0] if failed else ""
    if not first and code != 0:
        # An error thrown, or sys.exit with a line of why: the last thing said.
        spoken = [line.strip() for line in lines if line.strip()]
        first = spoken[-1] if spoken else f"ended with code {code} and said nothing"
    return {"passed": passed, "failed": len(failed), "first": first[:400], "skips": skips}


def marked(mark: str) -> set[int]:
    """The Luns started by the probe with this mark in its environment: `open`
    hands its own on to the app it starts. By the executable as well, so that
    nothing else the probe ran is taken for one."""
    out = subprocess.run(["ps", "-xEww", "-o", "pid=,command="], capture_output=True, text=True,
                         errors="replace").stdout
    return {int(line.split(None, 1)[0]) for line in out.splitlines()
            if f"LUN_PROBE_RUN={mark}" in line and "/Contents/MacOS/Lun" in line}


class Watch(threading.Thread):
    """Whether a probe's Lun was held back while it ran.

    Something on the Mac can put an app in macOS's background mode, to keep a
    hot Mac cool, say: its pages then draw 5 to 8 frames a second, and a probe
    that waits for one fails with nothing wrong in Lun (28 Dec 2026). It is
    told by the priority of Lun itself. Its pages' processes go down with it,
    but WebKit also puts one down by itself, for a page out of sight."""

    def __init__(self, mark: str):
        super().__init__(daemon=True)
        self.mark, self.slowed, self.over = mark, False, threading.Event()

    def run(self) -> None:
        ours: set[int] = set()
        known: set[int] = set()
        while not self.slowed and not self.over.wait(LOOK):
            out = subprocess.run(["ps", "-xo", "pid=,pri=,comm="], capture_output=True, text=True, errors="replace").stdout
            luns = {int(row[0]): int(row[1]) for line in out.splitlines()
                    if (row := line.split(None, 2))[2:] and row[2].endswith("/Contents/MacOS/Lun")}
            if set(luns) - known:  # whose a new one is takes a longer look
                ours |= marked(self.mark)
                known |= set(luns)
            self.slowed = any(luns.get(pid, SLOWED + 1) <= SLOWED for pid in ours)


def clear(name: str, mark: str) -> list[str]:
    """Quits what a probe left open and clears its worlds away. What it found."""
    left = []
    pids = marked(mark)
    if pids:
        left.append("Lun still open")
        for sig in (signal.SIGTERM, signal.SIGKILL):
            for pid in pids:
                try:
                    os.kill(pid, sig)
                except ProcessLookupError:
                    pass
            until = time.monotonic() + 5
            while (pids := pids & marked(mark)) and time.monotonic() < until:
                time.sleep(0.2)
    # Its worlds, by split_view's own hand: it knows which stores are a
    # world's, and which it must never remove.
    script = ("import glob, os, sys; sys.path.insert(0, sys.argv[1]); import split_view as sv\n"
              "for w in sys.argv[2:]:\n"
              "    sv.use(w)\n"
              "    for there in glob.glob(sv.SUPPORT.replace('(', '[(]')):\n"
              "        sv.use(there.rsplit('(', 1)[1][:-10])\n"
              "        print(sv.W); sv.finish()\n")
    done = subprocess.run([sys.executable, "-c", script, str(TESTS), *sorted(worlds(name))],
                          capture_output=True, text=True, errors="replace")
    if done.stdout.strip():
        left.append("its world's folder")
    return left


def stop(proc: subprocess.Popen) -> None:
    """Asks a probe to stop, as ⌃C does, and only then makes it."""
    for sig, wait in ((signal.SIGINT, GRACE), (signal.SIGKILL, 5)):
        try:
            os.killpg(proc.pid, sig)
        except (ProcessLookupError, PermissionError):
            return
        try:
            proc.wait(wait)
            return
        except subprocess.TimeoutExpired:
            pass


def one(name: str, limit: float, again: bool = False) -> dict:
    """Runs one probe here and now, in a group of its own."""
    mark = uuid.uuid4().hex
    env = dict(os.environ, LUN_PROBE_RUN=mark, PYTHONUNBUFFERED="1", PYTHONDONTWRITEBYTECODE="1")
    # A Mac of GitHub's is thrown away after the run: its service can fill.
    if name not in apart()[2] and not os.environ.get("CI"):
        env[ROUND] = "1"
        env["LUN_PROBE_LATE"] = "11" if again else "5"
    began = time.monotonic()
    proc = subprocess.Popen([sys.executable, str(Path(__file__).resolve()), "--as-probe", str(TESTS / f"{name}.py")],
                            cwd=ROOT, env=env, text=True, errors="replace", stdin=subprocess.DEVNULL,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, start_new_session=True)
    lines: list[str] = []
    assert proc.stdout
    # Read beside, not from here: something a probe leaves behind can hold the
    # pipe open long after the probe is gone.
    reader = threading.Thread(target=lambda: lines.extend(proc.stdout), daemon=True)
    reader.start()
    watch = Watch(mark)
    watch.start()
    timed_out = False
    try:
        proc.wait(limit)
    except subprocess.TimeoutExpired:
        timed_out = True
        stop(proc)
    except KeyboardInterrupt:
        stop(proc)
        clear(name, mark)
        raise
    took = round(time.monotonic() - began, 1)
    watch.over.set()
    watch.join()
    left = clear(name, mark)
    reader.join(5)
    out = said(list(lines), proc.returncode)
    ok = proc.returncode == 0 and not out["failed"] and not timed_out
    if timed_out:
        out["first"] = f"stopped after {limit:g} s" + (f", first failed: {out['first']}" if out["failed"] else "")
    return {"name": name, "ok": ok, "timed_out": timed_out, "code": proc.returncode, "seconds": took,
            "slowed": watch.slowed, **out, "left": left, "output": "".join(lines)}


# The process groups of the probes on their way, for stop_all.
going: set[int] = set()
going_lock = threading.Lock()


def stop_all() -> None:
    """Has every probe on its way stop and clear up, and waits for it: each is
    in a group of its own, which ⌃C in a terminal doesn't reach."""
    with going_lock:
        groups = set(going)
    for sig, wait in ((signal.SIGINT, GRACE + 10), (signal.SIGKILL, 2)):
        for group in list(groups):
            try:
                os.killpg(group, sig)
            except (ProcessLookupError, PermissionError):
                groups.discard(group)
        until = time.monotonic() + wait
        while groups and time.monotonic() < until:
            time.sleep(0.2)
            for group in list(groups):
                try:
                    os.killpg(group, 0)
                except (ProcessLookupError, PermissionError):
                    groups.discard(group)


def sent(name: str, limit: float, through: list[str], out: Path, again: bool) -> dict:
    """Runs one probe behind the command given with --through. What the probe
    came to is written by a copy of this script at the far end of it."""
    answer = (out / f".{name}.{uuid.uuid4().hex[:8]}.json").resolve()
    proc = subprocess.Popen([*through, sys.executable, str(Path(__file__).resolve()), name, "--answer", str(answer),
                             "--limit", str(limit), *(["--again"] if again else [])], cwd=ROOT, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, text=True, errors="replace", start_new_session=True)
    with going_lock:
        going.add(proc.pid)
    try:
        output, _ = proc.communicate()
    finally:
        with going_lock:
            going.discard(proc.pid)
    try:
        return json.loads(answer.read_text())
    except (OSError, ValueError):
        # The command itself failed: a line that timed out, say.
        last = [line for line in output.splitlines() if line.strip()][-1:] or ["it said nothing"]
        return {"name": name, "ok": False, "timed_out": False, "code": proc.returncode, "seconds": 0,
                "passed": 0, "failed": 0, "first": f"never started: {last[0].strip()}", "skips": [], "left": [],
                "output": output}
    finally:
        answer.unlink(missing_ok=True)


# ---- all of them

class Turns:
    """Which probes run now: `jobs` at a time, never two in one world."""

    def __init__(self, names: list[str], jobs: int):
        self.waiting = list(names)
        self.busy: set[str] = set()
        self.changed = threading.Condition()
        self.jobs = jobs
        self.stopped = False

    def next(self) -> str | None:
        with self.changed:
            while True:
                if self.stopped or not self.waiting:
                    return None
                for name in self.waiting:
                    if not worlds(name) & self.busy:
                        self.waiting.remove(name)
                        self.busy |= worlds(name)
                        return name
                self.changed.wait()

    def done(self, name: str) -> None:
        with self.changed:
            self.busy -= worlds(name)
            self.changed.notify_all()

    def stop(self) -> None:
        with self.changed:
            self.stopped = True
            self.changed.notify_all()


def line(result: dict) -> str:
    kind, checks = result["kind"], result["passed"]
    head = f"{result['name']:<34} {kind:<10} {result['seconds']:>6.1f} s"
    if kind == "passed":
        text = f"{checks} checks" if checks else ""
        if result.get("slowed_first"):
            text += f"{', ' if text else ''}after a try slowed by the system"
        if result["skips"]:
            text += f"{', ' if text else ''}{len(result['skips'])} skipped: {result['skips'][0]}"
    elif kind == "skipped":
        head = f"{result['name']:<34} {kind:<10} {'':>8}"
        text = result["why"]
    else:
        text = result["first"]
        if kind == "slowed":
            text = f"slowed by the system, run it again ({text})"
        if result.get("why"):
            text = f"{result['why']} ({text})"
    if result.get("left"):
        text += f" [left behind, now cleared: {', '.join(result['left'])}]"
    return f"{head}  {text}".rstrip()


def tell(text: str) -> None:
    with printing:
        print(text, flush=True)


def annotate(kind: str, result: dict) -> None:
    """A line on GitHub's own page of the run, at the probe's file."""
    if os.environ.get("GITHUB_ACTIONS"):
        text = line(result).replace("%", "%25").replace("\r", "").replace("\n", "%0A")
        tell(f"::{kind} file=Tests/{result['name']}.py,title={result['kind']}: {result['name']}::{text}")


def summary(results: list[dict], wall: float, passing: list[str]) -> str:
    """The run as GitHub shows it: what didn't pass, then every one's time."""
    count = lambda kind: sum(1 for r in results if r["kind"] == kind)
    out = [f"### {len(results)} probes in {wall:.0f} s\n",
           ", ".join(f"{count(k)} {k}" for k in ("passed", "FAILED", "timed out", "slowed", "flaky", "known", "skipped")
                     if count(k) or k in ("passed", "FAILED")) + ".\n"]
    cell = lambda text: text.replace("|", "\\|").replace("\n", " ")[:300]
    bad = [r for r in results if r["kind"] not in ("passed", "skipped")]
    if bad:
        out += ["| Probe | | First failed check |", "|---|---|---|"]
        out += [f"| `{r['name']}` | {r['kind']} | {cell(r['first'])}{cell(' (' + r['why'] + ')') if r.get('why') else ''} |"
                for r in bad]
        out.append("")
    if passing:
        out.append("In Tests/probes-failing.txt but passed: " + ", ".join(f"`{n}`" for n in passing) +
                   ". Take them off it.\n")
    ran = [r for r in results if r["kind"] != "skipped"]
    out += ["<details><summary>Every one</summary>\n", "| Probe | | Seconds | Checks |", "|---|---|---|---|"]
    out += [f"| `{r['name']}` | {r['kind']} | {r['seconds']:.0f} | {r['passed']} |"
            for r in sorted(ran, key=lambda r: -r["seconds"])]
    return "\n".join(out + ["\n</details>\n"])


def main() -> int:
    ap = argparse.ArgumentParser(description="Runs the hidden probes in Tests/*.py, one line for each as it ends.")
    ap.add_argument("names", nargs="*", help="probes by name, with or without Tests/ and .py")
    ap.add_argument("--night", action="store_true", help="the ones in Tests/probes-nightly.txt")
    ap.add_argument("--list", type=Path, action="append", default=[], help="the ones this file names, one to a line")
    ap.add_argument("--all", action="store_true", help="every probe there is")
    ap.add_argument("--part", help="only the Nth of M parts of them, as 2/8")
    ap.add_argument("--jobs", type=int, default=1, help="how many at a time (1)")
    ap.add_argument("--limit", type=float, help=f"seconds each has ({LIMIT}, or its own in Tests/probes-apart.txt)")
    ap.add_argument("--through", default="", help="a command to put before each, such as one that waits in a line")
    ap.add_argument("--once", action="store_true", help="don't run a failed one again")
    ap.add_argument("--out", type=Path, default=ROOT / ".build/probes", help="where the results and the failures' output go")
    ap.add_argument("--continue", dest="go_on", action="store_true", help="leave out those with a result in --out")
    ap.add_argument("--show", action="store_true", help="say which would run, and run none")
    ap.add_argument("--answer", type=Path, help=argparse.SUPPRESS)  # see sent()
    ap.add_argument("--again", action="store_true", help=argparse.SUPPRESS)  # as on a second try
    ap.add_argument("--as-probe", help=argparse.SUPPRESS)  # see as_probe()
    args = ap.parse_args()

    if args.as_probe:
        as_probe(args.as_probe)
        return 0
    # Stopped is stopped, by ⌃C or by whoever ends a job: the probe quits its
    # Lun and clears up. Said here, as a shell has what it starts in the
    # background ignore ⌃C, and that is passed on.
    for sig in (signal.SIGINT, signal.SIGTERM):
        signal.signal(sig, signal.default_int_handler)
    if args.answer:
        args.answer.write_text(json.dumps(one(args.names[0], args.limit, args.again)))
        return 0

    there = every()
    named = [Path(n).stem for n in args.names]
    wanted = list(named)
    if args.night:
        wanted += listed(TESTS / "probes-nightly.txt")
    for path in args.list:
        if not path.exists():
            ap.error(f"no such list: {path}")
        wanted += listed(path)
    if args.all:
        wanted += there
    if not wanted:
        ap.error("which ones? --night, --all, --list FILE or names")
    wanted = list(dict.fromkeys(wanted))
    if missing := [n for n in wanted if n not in there]:
        ap.error(f"no such probe in Tests: {', '.join(missing)}")
    if args.part:
        n, m = (int(x) for x in args.part.split("/"))
        wanted = wanted[n - 1::m]

    left_out, limits, _, alone = apart()
    failing = listed(TESTS / "probes-failing.txt")
    args.out.mkdir(parents=True, exist_ok=True)
    kept = args.out / "results.jsonl"
    results: list[dict] = []
    if args.go_on and kept.exists():
        had = {r["name"]: r for r in map(json.loads, kept.read_text().splitlines())}
        had = {name: r for name, r in had.items() if r["kind"] != "slowed"}
        results = [had[n] for n in wanted if n in had]
        wanted = [n for n in wanted if n not in had]
    elif not args.show:
        kept.unlink(missing_ok=True)

    skips = {n: left_out[n] for n in wanted if n in left_out and (n not in named or left_out[n][0] == "helper")}
    run = [n for n in wanted if n not in skips]
    if args.show:
        for n in wanted:
            print(f"{n:<34} {'skipped: ' + why(*skips[n]) if n in skips else ''}".rstrip())
        print(f"{len(run)} to run, {len(skips)} skipped")
        return 0
    if run and not APP.exists():
        sys.exit(f"{APP} isn't there: build it first (./build.sh debug)")

    began = time.monotonic()

    def record(result: dict) -> None:
        """A result, said and kept: its line, results.jsonl, and what a probe
        that didn't pass printed."""
        output = result.pop("output", "")
        with printing:
            if result["kind"] not in ("passed", "skipped"):
                (args.out / f"{result['name']}.txt").write_text(output)
            with open(kept, "a") as f:
                f.write(json.dumps(result) + "\n")
            results.append(result)
        tell(line(result))
        if result["kind"] in ("FAILED", "timed out"):
            annotate("error", result)
        elif result["kind"] in ("slowed", "flaky", "known"):
            annotate("warning", result)

    def go(name: str, again: bool = False) -> dict:
        return sent(name, args.limit or limits.get(name, LIMIT), shlex.split(args.through), args.out, again or args.again)

    for n in skips:
        record({"name": n, "kind": "skipped", "why": why(*skips[n]), "seconds": 0, "passed": 0, "failed": 0,
                "first": "", "skips": []})
    tell(f"{len(run)} probes, {args.jobs} at a time")

    turns = Turns([n for n in run if n not in alone], max(1, args.jobs))
    again: list[dict] = []

    def judge(result: dict) -> None:
        name = result["name"]
        if result["ok"]:
            record({**result, "kind": "passed"})
        elif name in failing:
            record({**result, "kind": "known", "why": failing[name]})
        elif args.once:
            record({**result, "kind": "slowed" if result.get("slowed") else "timed out" if result["timed_out"] else "FAILED"})
        else:
            again.append(result)
            tell(f"{name:<34} failed, runs again at the end: {result['first'][:160]}")

    def work() -> None:
        while (name := turns.next()):
            try:
                result = go(name)
            finally:
                turns.done(name)
            if turns.stopped:
                return  # stopped with it, not failed
            judge(result)

    try:
        with concurrent.futures.ThreadPoolExecutor(max_workers=turns.jobs) as pool:
            try:
                for worker in [pool.submit(work) for _ in range(turns.jobs)]:
                    worker.result()
            except KeyboardInterrupt:
                turns.stop()
                stop_all()
                raise
        for name in run:
            if name in alone:
                judge(go(name))
        for first in again:
            second = go(first["name"], again=True)
            both = f"--- the first time\n{first['output']}\n--- again, alone\n{second['output']}"
            if second["ok"] and first.get("slowed"):
                record({**second, "kind": "passed", "slowed_first": True})
            elif second["ok"]:
                record({**first, "kind": "flaky", "output": both})
            elif second.get("slowed"):
                record({**second, "kind": "slowed", "output": both})
            else:
                kind = "timed out" if first["timed_out"] and second["timed_out"] else "FAILED"
                record({**second, "kind": kind, "output": both})
    except KeyboardInterrupt:
        stop_all()
        tell("stopped; --continue goes on from here")
        return 130
    wall = time.monotonic() - began

    ran = {r["name"] for r in results if r["kind"] == "passed"}
    passing = sorted(n for n in failing if n in ran)
    count = lambda *kinds: sum(1 for r in results if r["kind"] in kinds)
    tell(f"\n{count('passed')} passed, {count('FAILED')} failed, {count('timed out')} timed out, {count('slowed')} slowed, "
         f"{count('flaky')} flaky, "
         f"{count('known')} known, {count('skipped')} skipped, in {wall:.0f} s")
    if passing:
        tell(f"In Tests/probes-failing.txt but passed, take them off it: {', '.join(passing)}")
    if count("slowed"):
        tell("macOS held back the Lun of the slowed ones: --continue runs those again")
    if count("FAILED", "timed out", "slowed", "flaky", "known"):
        tell(f"What they said is in {args.out}")
    (args.out / "results.json").write_text(json.dumps(
        {"seconds": round(wall, 1), "jobs": args.jobs, "results": sorted(results, key=lambda r: r["name"]),
         "known_passing": passing}, indent=1))
    if path := os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(path, "a") as f:
            f.write(summary(results, wall, passing))
    return 1 if count("FAILED", "timed out") else TRY_AGAIN if count("slowed") else 0


if __name__ == "__main__":
    sys.exit(main())
