#!/usr/bin/env python3
"""Decides what a CI run is before it asks for a Mac (ci.yml's Plan job,
which runs on Linux and starts in seconds).

    scripts/ci/plan.py

Writes to $GITHUB_OUTPUT:

mode     `quick`, `full` or `build`. A draft pull request, and one stacked
         on another branch, gets a quick run: one Mac builds it and runs the
         classes scripts/ci/affected.py picks for the change. A pull request
         marked ready, the nightly run and a run by hand get every class,
         unless the one by hand names its own ($ONLY): a quick run too. A
         push to main only builds.
classes  A quick run's classes, with spaces between.
shards   The Macs a full run's tests are spread over, as a JSON list, or []
         for one Mac that builds and tests: [1, 2, 3, 4] when little else
         is running, fewer the more runs are waiting. Five Macs are all
         GitHub gives this account, each job waits its turn for one, and a
         run in four parts waits four times.
mac      Which of GitHub's Macs to ask for: the kind a run by hand names
         ($WANTS), however long it waits. Else Apple silicon, or Intel when jobs asking for Apple silicon are being kept waiting with Macs to
         spare (GitHub runs short of them for days at a time, and drops a
         job it has found none for in 15 minutes).
short    `true` when Apple silicon was just seen to be short. The Plan job
         then leaves a note (an artifact, `silicon-short`) that the runs of
         the next hour go by, until one of those Macs comes for a job again,
         so that they don't each find out by waiting.
"""

from __future__ import annotations

import json
import os
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

import affected

ROOT = Path(__file__).resolve().parents[2]
SILICON, INTEL = "macos-26", "macos-26-intel"
# Apple silicon with macOS 27, as GitHub names them. By hand only: what is in
# Lun for macOS 27 alone runs nowhere else.
NEWEST = "xcode-27"
# Macs GitHub runs at a time for one account.
MACS = 5
# Seconds of tests a quick run may pick, as the classes' times add up. Three
# run at a time, so this is under two minutes on the Mac.
BUDGET = 300
# A job that has waited this long for a Mac, with Macs to spare, is one
# GitHub has none for. Not sooner: an Intel Mac takes about three minutes
# longer to build the same change (five and a half against two and a half).
KEPT_WAITING = 300
# Runs whose jobs are read to see who is running and who is waiting: each
# costs a request, of the thousand an hour GitHub gives a repository's runs.
LOOKED_AT = 30
# Seconds a seen shortage is gone by. After that one run asks for Apple
# silicon again, and the rest hear how it went.
REMEMBERED = 3600


def api(path: str) -> dict:
    out = subprocess.run(["gh", "api", path], capture_output=True, text=True, check=True).stdout
    return json.loads(out)


def others() -> list[dict]:
    """The CI runs waiting or running besides this one: those with a job
    running first, then the ones waiting, the longest first."""
    repo, mine = os.environ["GITHUB_REPOSITORY"], os.environ.get("GITHUB_RUN_ID", "")
    runs: list[dict] = []
    for status in ("in_progress", "queued"):
        found = api(f"repos/{repo}/actions/workflows/ci.yml/runs?status={status}&per_page=100")["workflow_runs"]
        runs += sorted((r for r in found if str(r["id"]) != mine), key=lambda r: r["created_at"])
    return runs


def shards(running: int) -> list[int]:
    if running < 2:
        return [1, 2, 3, 4]
    if running < 4:
        return [1, 2]
    return []


def kind(job: dict) -> str | None:
    return next((label for label in (INTEL, SILICON) if label in job["labels"]), None)


def seconds_since(stamp: str) -> float:
    then = datetime.strptime(stamp[:19], "%Y-%m-%dT%H:%M:%S").replace(tzinfo=timezone.utc)
    return time.time() - then.timestamp()


def mac(runs: list[dict]) -> tuple[str, str, bool]:
    """The Macs to ask for, why, and whether Apple silicon was just seen
    to be short."""
    repo = os.environ["GITHUB_REPOSITORY"]

    # Started again because no Mac came (rerun.yml): not the same kind twice.
    attempt = int(os.environ.get("GITHUB_RUN_ATTEMPT", "1"))
    if attempt > 1:
        last = api(f"repos/{repo}/actions/runs/{os.environ['GITHUB_RUN_ID']}/attempts/{attempt - 1}/jobs?per_page=100")
        never = {kind(job) for job in last["jobs"] if job["conclusion"] == "cancelled" and not job["steps"]} - {None}
        if never == {SILICON}:
            return INTEL, "no Apple silicon Mac came the last time this run asked: Intel", True
        if never == {INTEL}:
            return SILICON, "no Intel Mac came the last time this run asked: Apple silicon", False

    busy = 0
    waited = {SILICON: 0.0, INTEL: 0.0}
    # Seconds since an Apple silicon Mac last came for a job.
    came = float("inf")
    for run in runs[:LOOKED_AT]:
        for job in api(f"repos/{repo}/actions/runs/{run['id']}/jobs?per_page=100")["jobs"]:
            if not kind(job):
                continue
            if job["status"] == "in_progress":
                busy += 1
            elif job["status"] == "queued":
                waited[kind(job)] = max(waited[kind(job)], seconds_since(job["created_at"]))
            if kind(job) == SILICON and (job["status"] == "in_progress" or job.get("steps")):
                came = min(came, seconds_since(job["started_at"]))
    # With all five busy a wait says nothing: the jobs are waiting for each
    # other. With Macs to spare, GitHub has none of that kind to give. A job
    # it has promised a Mac holds one of the five places while it waits, so
    # a queue of Apple silicon jobs also keeps Intel ones from starting.
    # A run counts as running only while one of its jobs is, and those runs
    # come first: all the busy Macs were counted unless there are more such
    # runs than were looked at. Then there is no telling, and the run that
    # is dropped for want of a Mac is started again on Intel (above) and
    # leaves the note for the others.
    spare = sum(run["status"] == "in_progress" for run in runs) <= LOOKED_AT and busy < MACS
    if spare and waited[SILICON] >= KEPT_WAITING and waited[INTEL] < waited[SILICON]:
        return INTEL, (f"a job has waited {waited[SILICON] / 60:.0f} min for Apple silicon with "
                       f"{MACS - busy} Macs to spare: Intel"), True

    # The note an earlier run left, unless an Apple silicon Mac has come
    # since: then they are back, and Intel would only be the slower build.
    noted = api(f"repos/{repo}/actions/artifacts?name=silicon-short&per_page=1")["artifacts"]
    if noted and not noted[0]["expired"]:
        ago = seconds_since(noted[0]["created_at"])
        if ago < REMEMBERED and came > ago:
            return INTEL, f"Apple silicon was short {ago / 60:.0f} min ago: Intel", False
    return SILICON, "Apple silicon", False


def main() -> int:
    event = os.environ.get("GITHUB_EVENT_NAME", "")
    draft = os.environ.get("DRAFT") == "true"
    base = os.environ.get("BASE", "")
    said: list[str] = []

    mode, classes = "full", ""
    if event == "push":
        mode = "build"
        said.append("A push to main: built, and the build kept for the pull requests after it.")
    elif event == "workflow_dispatch" and (only := os.environ.get("ONLY", "").split()):
        mode, classes = "quick", " ".join(only)
        said.append(f"Quick run: the {len(only)} classes asked for, not the whole suite.")
    elif event == "pull_request" and (draft or base != "main"):
        # The merge commit's first parent is what the pull request merges into.
        times = json.loads((ROOT / "Tests/ci-times.json").read_text())
        chosen, said = affected.pick("HEAD^1", "HEAD", times, BUDGET)
        if chosen is not None:
            mode, classes = "quick", " ".join(chosen)
        why = "a draft" if draft else f"stacked on {base}"
        said.insert(0, f"Quick run ({why}): the whole suite runs once it is ready and on main."
                    if mode == "quick" else f"Every class, though {why}:")

    try:
        runs = others()
        which, why, short = mac(runs)
    except (subprocess.CalledProcessError, KeyError, ValueError) as error:
        # GitHub not answering is no reason not to test.
        runs, which, why, short = [], SILICON, f"Apple silicon (couldn't see what else is running: {error})", False
    if asked := {"silicon": SILICON, "intel": INTEL, "macos27": NEWEST}.get(os.environ.get("WANTS", "")):
        which, why, short = asked, f"{asked}, as asked", False
    spread = shards(len(runs)) if mode == "full" else []
    said.append(f"{len(runs)} other runs waiting or running; Macs: {why}.")
    if mode == "full":
        said.append(f"Every class, on {len(spread) or 1} Mac{'s' if len(spread) > 1 else ''}"
                    + (" after the one that builds." if spread else " that builds and tests."))

    for line in said:
        print(line, flush=True)
    out = {"mode": mode, "classes": classes, "shards": json.dumps(spread), "of": str(len(spread) or 1), "mac": which,
           "short": "true" if short else "false"}
    if (path := os.environ.get("GITHUB_OUTPUT")):
        with open(path, "a") as f:
            f.writelines(f"{key}={value}\n" for key, value in out.items())
    else:
        print(json.dumps(out, indent=1))
    if (path := os.environ.get("GITHUB_STEP_SUMMARY")):
        with open(path, "a") as f:
            f.write("### Plan\n\n" + "".join(f"- {line}\n" for line in said))
    return 0


if __name__ == "__main__":
    sys.exit(main())
