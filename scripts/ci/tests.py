#!/usr/bin/env python3
"""Runs one shard of the unit tests on CI, each test class in a process of its own.

    scripts/ci/tests.py --list tests.txt --shard 1 --of 4 --jobs 2
    scripts/ci/tests.py --list tests.txt --classes classes.txt --jobs 3

The second is a draft pull request's quick run: only the classes
scripts/ci/affected.py picked for the change, on the Mac that built it.

Why one process per class: a class that leaves something behind (a window,
a preference, the app's activation policy, a page still loading) can no
longer fail the classes after it, so a red run means a test failed by itself.
Starting a process costs well under a second.

With --jobs, that many classes run at a time, the longest first: each has a
world of its own (TestWorld, named for its process), and most of a class's
time is spent waiting, not working. The classes in Tests/ci-alone.txt run
after the rest with nothing beside them.

With --skip, the classes in that file are left out and named in the
summary: Tests/ci-not-on-intel.txt on GitHub's Intel Macs, which CI falls
back to when no Apple silicon one is to be had (scripts/ci/plan.py).

A class that fails is run once more, after everything else, with nothing
beside it. A test that passes the second
time is reported as flaky (a warning, not a failure). One that fails twice
fails the run, and so does a class stopped or crashed both times, in
whichever test. Unless it is listed in Tests/known-failures.txt, which is
reported as a warning with its reason, so the list can only shrink.

The classes are spread over the shards by how long each took last time
(the newest ci-times the Unit tests job recorded, over Tests/ci-times.json)
or, for a class not in it, by how many tests it has.
"""

import argparse
import concurrent.futures
import json
import os
import re
import subprocess
import sys
import threading
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
MODULE = "SearchTests"
# A class that takes longer than this is stopped and counted as failed.
CLASS_LIMIT = 600
# Seconds a test is guessed to take, for a class with no time on record.
GUESS_PER_TEST = 0.4

# A failed assertion names its file and line; a thrown error says <unknown>:0.
FAILURE = re.compile(r"^(?P<file>/\S+?\.swift|<unknown>):(?P<line>\d+): error: -\[" + MODULE +
                     r"\.(?P<cls>\w+) (?P<test>\w+)\] : (?P<message>.*)$")
STARTED = re.compile(r"^Test Case '-\[" + MODULE + r"\.(\w+) (\w+)\]' started")
FINISHED = re.compile(r"^Test Case '-\[" + MODULE + r"\.(\w+) (\w+)\]' (passed|failed|skipped)")


def classes(listing: Path) -> dict[str, int]:
    """Each class in the listing with how many tests it has."""
    counts: dict[str, int] = {}
    for line in listing.read_text().splitlines():
        line = line.strip()
        if not line.startswith(MODULE + "."):
            continue
        cls = line[len(MODULE) + 1:].split("/", 1)[0]
        counts[cls] = counts.get(cls, 0) + 1
    return counts


def shards(counts: dict[str, int], times: dict[str, float], of: int,
           jobs: int = 1, apart: frozenset[str] = frozenset()) -> list[list[str]]:
    """The classes spread over `of` shards, the longest first, each to the
    shard with the least so far. The same input always gives the same split.
    A class that runs beside `jobs - 1` others takes that much less of its
    shard's time; one that runs alone takes all of its own."""
    weight = {c: times.get(c, n * GUESS_PER_TEST) / (1 if c in apart else max(1, jobs))
              for c, n in counts.items()}
    order = sorted(weight, key=lambda c: (-weight[c], c))
    load = [0.0] * of
    out: list[list[str]] = [[] for _ in range(of)]
    for c in order:
        i = min(range(of), key=lambda k: (load[k], k))
        out[i].append(c)
        load[i] += weight[c]
    return [sorted(s) for s in out]


def known(path: Path) -> dict[str, str]:
    """Tests known to fail, `Class/test` to the reason given after a #."""
    out: dict[str, str] = {}
    if not path.exists():
        return out
    for line in path.read_text().splitlines():
        if line.lstrip().startswith("#"):
            continue
        name, _, why = line.partition("#")
        name = name.strip()
        if name:
            out[name] = why.strip() or "known to fail"
    return out


def listed(path: Path) -> set[str]:
    """The classes a file names, one to a line, with why after a #."""
    if not path.exists():
        return set()
    return {line.partition("#")[0].strip() for line in path.read_text().splitlines()} - {""}


def stack(report: str, pid: int, most: int = 40) -> list[str]:
    """Where a process stopped, from the crash report macOS wrote of it: the
    frames of the thread that crashed. Nothing for a report of another process."""
    head, _, body = report.partition("\n")
    try:
        crash = json.loads(body)
        if crash["pid"] != pid:
            return []
        images, thread = crash["usedImages"], crash["threads"][crash["faultingThread"]]
    except (ValueError, KeyError, IndexError, TypeError):
        return []
    what = crash.get("exception") or {}
    lines = [f"Crashed: {what.get('type', '?')} {what.get('signal', '')} {what.get('subtype', '')}".rstrip()
             + f", thread {crash['faultingThread']} {thread.get('queue') or thread.get('name') or ''}".rstrip()]
    for n, frame in enumerate(thread.get("frames", [])[:most]):
        at = frame.get("imageIndex", -1)
        image = images[at].get("name") if 0 <= at < len(images) else None
        source = f" ({frame['sourceFile']}:{frame.get('sourceLine', '?')})" if frame.get("sourceFile") else ""
        lines.append(f"  {n:2} {image or '?'}  {frame.get('symbol') or hex(frame.get('imageOffset', 0))}{source}")
    return lines


def crash_stack(pid: int, since: float, within: float = 20) -> list[str]:
    """The same, once the report is there: macOS writes it some seconds after."""
    folder = Path.home() / "Library/Logs/DiagnosticReports"
    end = time.monotonic() + within
    while True:
        for path in folder.glob("*.ips"):
            try:
                if path.stat().st_mtime >= since and (found := stack(path.read_text(errors="replace"), pid)):
                    return found
            except OSError:
                pass
        if time.monotonic() > end:
            return []
        time.sleep(1)


def run(cls: str, bundle: Path) -> dict:
    """Runs one class in a process of its own. What failed, whether it
    crashed, how long it took, and what it printed."""
    started, clock = time.monotonic(), time.time()
    proc = subprocess.Popen(["xcrun", "xctest", "-XCTest", f"{MODULE}.{cls}", str(bundle)],
                            cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                            errors="replace")
    failures: list[dict] = []
    running = None
    finished = 0
    lines: list[str] = []
    # A test that hangs prints nothing: a timer stops it, not the next line.
    stopped = threading.Event()
    def stop():
        stopped.set()
        proc.kill()
    timer = threading.Timer(CLASS_LIMIT, stop)
    timer.start()
    assert proc.stdout
    for line in proc.stdout:
        lines.append(line)
        line = line.rstrip("\n")
        if (m := FAILURE.match(line)):
            failures.append(m.groupdict())
        elif (m := STARTED.match(line)):
            running = m.group(2)
        elif FINISHED.match(line):
            running = None
            finished += 1
    proc.wait()
    timer.cancel()
    timed_out = stopped.is_set()
    took = time.monotonic() - started
    # A process that ended badly with no failure said: it crashed, or was
    # stopped, in the test that was running.
    crashed = (proc.returncode != 0 and not failures) or timed_out
    if crashed:
        what = f"timed out after {CLASS_LIMIT} s" if timed_out else f"the test process ended with code {proc.returncode}"
        failures.append({"file": "", "line": "0", "cls": cls, "test": running or "(before its first test)",
                         "message": what, "tail": "".join(lines[-30:])})
        # Ended by a signal: a crash says nothing of where in its output.
        if proc.returncode < 0 and not timed_out:
            lines += [line + "\n" for line in crash_stack(proc.pid, clock)]
    return {"failures": failures, "crashed": crashed, "took": took, "finished": finished, "lines": lines}


def unique(failures: list[dict]) -> list[dict]:
    """One line per test, the first of its failures, with how many it had."""
    out: dict[tuple, dict] = {}
    for f in failures:
        key = (f["cls"], f["test"])
        if key in out:
            out[key]["count"] += 1
        else:
            out[key] = {**f, "count": 1}
    for f in out.values():
        if f["count"] > 1:
            f["message"] += f" (and {f['count'] - 1} more failures in this test)"
    return list(out.values())


def annotate(kind: str, title: str, f: dict, text: str) -> None:
    where = ""
    if f.get("file", "").startswith("/"):
        path = os.path.relpath(f["file"], ROOT) if f["file"].startswith(str(ROOT)) else f["file"]
        where = f" file={path},line={f['line']}"
    text = text.replace("%", "%25").replace("\r", "").replace("\n", "%0A")
    print(f"::{kind}{where},title={title}::{text}", flush=True)


def nap(ms: int = 8, times: int = 25) -> float:
    """How long a sleep of `ms` milliseconds really takes here."""
    began = time.monotonic()
    for _ in range(times):
        time.sleep(ms / 1000)
    return (time.monotonic() - began) / times * 1000


def on_time() -> None:
    """Has GitHub's Mac wake its sleepers when they asked to be woken.

    GitHub's runner is started by launchd, as a daemon is, and macOS wakes a
    daemon and everything it starts late, to save power: up to four times what
    was asked for, 75 ms at most. A hand moving a tab every 30 ms moved it
    every 105, a file sent in pieces 8 ms apart came 42 ms apart, and a hold
    of 0.3 s was passed by a hand that never stopped. An app someone has open
    is woken on time, and so are the tests on a person's own Mac. Neither the
    runner nor what it starts can ask for that itself; root can, and is to be
    had there. Only there: the Mac is thrown away after the run.
    """
    if os.environ.get("GITHUB_ACTIONS") != "true" or sys.platform != "darwin":
        return
    before = nap()
    done = subprocess.run(["sudo", "-n", "sysctl", "kern.timer.coalescing_enabled=0"],
                          capture_output=True, text=True)
    print(f"A sleep of 8 ms takes {nap():.0f} ms here ({before:.0f} before timers were set to be on time)", flush=True)
    if done.returncode:
        print(f"::warning title=Late timers::Sleeps in the tests are late here: {done.stderr.strip()}", flush=True)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--list", type=Path, required=True, help="the output of `swift test list`")
    ap.add_argument("--shard", type=int, default=1)
    ap.add_argument("--of", type=int, default=1)
    ap.add_argument("--bundle", type=Path, default=ROOT / ".build/debug/SearchTests.xctest")
    ap.add_argument("--times", type=Path, default=ROOT / "Tests/ci-times.json")
    ap.add_argument("--known", type=Path, default=ROOT / "Tests/known-failures.txt")
    ap.add_argument("--alone", type=Path, default=ROOT / "Tests/ci-alone.txt")
    ap.add_argument("--jobs", type=int, default=1, help="how many classes run at a time")
    ap.add_argument("--out", type=Path, default=ROOT / "ci-out")
    ap.add_argument("--only", help="run just these classes, comma-separated (to try it locally)")
    ap.add_argument("--classes", type=Path, help="run just the classes in this file, one to a line (a quick run)")
    ap.add_argument("--skip", type=Path, help="leave out the classes in this file (the ones this kind of Mac cannot run)")
    args = ap.parse_args()

    counts = classes(args.list)
    times = json.loads(args.times.read_text()) if args.times.exists() else {}
    apart = listed(args.alone)
    if args.only:
        mine = args.only.split(",")
    elif args.classes:
        # A class the change took away is on the list and no longer here.
        mine = sorted(set(args.classes.read_text().split()) & set(counts))
    else:
        mine = shards(counts, times, args.of, args.jobs, frozenset(apart))[args.shard - 1]
    left_out = sorted(set(mine) & listed(args.skip)) if args.skip else []
    mine = [c for c in mine if c not in left_out]
    expected = known(args.known)
    args.out.mkdir(parents=True, exist_ok=True)
    on_time()

    part = f"Quick run: {len(mine)} of {len(counts)}" if args.classes else f"Shard {args.shard} of {args.of}: {len(mine)}"
    print(f"{part} classes, {sum(counts.get(c, 0) for c in mine)} tests, {args.jobs} at a time", flush=True)
    if left_out:
        print(f"Not run on this Mac ({args.skip.name}): {', '.join(left_out)}", flush=True)
    took: dict[str, float] = {}
    real: list[dict] = []
    flaky: list[dict] = []
    expected_seen: list[dict] = []
    began = time.monotonic()
    # The longest first, so the last to finish is a short one.
    weight = {c: times.get(c, counts.get(c, 1) * GUESS_PER_TEST) for c in mine}
    order = sorted(mine, key=lambda c: (-weight[c], c))
    together = [c for c in order if c not in apart] if args.jobs > 1 else []
    singly = [c for c in order if c not in together]
    firsts: dict[str, dict] = {}
    with open(args.out / f"shard-{args.shard}.log", "w") as log:
        def said(cls: str, result: dict, note: str) -> None:
            # A class's lines together, when it is done: several run at once.
            log.writelines(result["lines"])
            log.flush()
            print(f"::group::{cls}{note}", flush=True)
            sys.stdout.writelines(result["lines"][-200:] if result["failures"] else result["lines"][-3:])
            print("::endgroup::", flush=True)

        with concurrent.futures.ThreadPoolExecutor(max_workers=max(1, args.jobs)) as pool:
            running = {pool.submit(run, cls, args.bundle): cls for cls in together}
            for done in concurrent.futures.as_completed(running):
                cls = running[done]
                firsts[cls] = done.result()
                said(cls, firsts[cls], "")
                if not firsts[cls]["failures"]:
                    print(f"{cls}: passed in {firsts[cls]['took']:.1f} s", flush=True)
        for cls in singly:
            firsts[cls] = run(cls, args.bundle)
            said(cls, firsts[cls], "")
            if not firsts[cls]["failures"]:
                print(f"{cls}: passed in {firsts[cls]['took']:.1f} s", flush=True)
        for cls in order:
            first = firsts[cls]
            took[cls] = round(first["took"], 1)
            if not first["failures"]:
                continue
            again = run(cls, args.bundle)
            said(cls, again, ", again")
            failed_again = {(f["cls"], f["test"]) for f in again["failures"]}
            # Stopped, or crashed, both times: the tests after that never ran
            # either time, whichever test it was in. Not flaky: not passed.
            never_ended = first["crashed"] and again["crashed"]
            for f in first["failures"]:
                key = f"{f['cls']}/{f['test']}"
                if (f["cls"], f["test"]) not in failed_again and not never_ended:
                    flaky.append({**f, "beside": cls in together})
                elif key in expected or f"{f['cls']}" in expected:
                    expected_seen.append({**f, "why": expected.get(key) or expected.get(f["cls"])})
                else:
                    real.append(f)
            # Failed only the second time: as real as the first.
            failed_first = {(f["cls"], f["test"]) for f in first["failures"]}
            for f in again["failures"]:
                if (f["cls"], f["test"]) not in failed_first:
                    flaky.append(f)
            outcome = "failed" if any(f["cls"] == cls for f in real) else "flaky or known"
            print(f"{cls}: {outcome} in {first['took']:.1f} s, again in {again['took']:.1f} s", flush=True)
    wall = round(time.monotonic() - began, 1)

    real, flaky, expected_seen = unique(real), unique(flaky), unique(expected_seen)
    for f in real:
        annotate("error", f"{f['cls']}.{f['test']}", f, f["message"] + ("\n" + f["tail"] if f.get("tail") else ""))
    for f in flaky:
        annotate("warning", f"Flaky: {f['cls']}.{f['test']}", f,
                 ("Failed beside other classes, then passed alone: " if f.get("beside") else
                  "Failed, then passed when its class ran again: ") + f["message"])
    for f in expected_seen:
        annotate("warning", f"Known failure: {f['cls']}.{f['test']}", f, f"{f['why']} (Tests/known-failures.txt)")
    # Failed, even if only once, is not passing.
    failed_any = expected_seen + flaky
    seen_expected = {f"{f['cls']}/{f['test']}" for f in failed_any} | {f["cls"] for f in failed_any}
    passing_now = [k for k in expected if k.split("/")[0] in mine and k not in seen_expected]

    (args.out / f"times-{args.shard}.json").write_text(json.dumps(took, indent=1, sort_keys=True))
    result = {"shard": args.shard, "classes": len(mine), "real": real, "flaky": flaky,
              "known": expected_seen, "known_passing": passing_now, "left_out": left_out,
              "seconds": round(sum(took.values()), 1), "wall": wall, "jobs": args.jobs}
    (args.out / f"result-{args.shard}.json").write_text(json.dumps(result, indent=1))

    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a") as s:
            s.write("### Quick run: the classes picked for this change\n\n" if args.classes else
                    f"### Shard {args.shard} of {args.of}\n\n")
            s.write(f"{len(mine)} classes in {wall} s ({result['seconds']} s of tests, {args.jobs} at a time): "
                    f"{len(real)} failed, {len(flaky)} flaky, {len(expected_seen)} known.\n\n")
            if real or flaky or expected_seen:
                s.write("| Test | | Message |\n|---|---|---|\n")
                for kind, group in (("failed", real), ("flaky", flaky), ("known", expected_seen)):
                    for f in group:
                        message = f["message"].replace("|", "\\|")[:200]
                        s.write(f"| `{f['cls']}.{f['test']}` | {kind} | {message} |\n")
                s.write("\n")
            if left_out:
                s.write(f"Not run on this Mac (Tests/{args.skip.name}): " + ", ".join(f"`{c}`" for c in left_out) + ".\n\n")
            if passing_now:
                s.write("Listed as known failures but passed: " + ", ".join(f"`{k}`" for k in passing_now) +
                        ". Take them off Tests/known-failures.txt.\n\n")
    print(f"Shard {args.shard}: {len(real)} failed, {len(flaky)} flaky, {len(expected_seen)} known, "
          f"{wall} s ({result['seconds']} s of tests)", flush=True)
    return 1 if real else 0


if __name__ == "__main__":
    sys.exit(main())
