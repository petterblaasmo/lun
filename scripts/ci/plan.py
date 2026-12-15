#!/usr/bin/env python3
"""Decides what a CI run is before it asks for a Mac (ci.yml's Plan job,
which runs on Linux and starts in seconds).

    scripts/ci/plan.py

Writes to $GITHUB_OUTPUT:

mode     `quick`, `full` or `build`. A draft pull request, and one stacked
         on another branch, gets a quick run: one Mac builds it and runs the
         classes scripts/ci/affected.py picks for the change. A pull request
         marked ready, the nightly run and a run by hand get every class. A
         push to main only builds.
classes  A quick run's classes, with spaces between.
shards   The Macs a full run's tests are spread over, as a JSON list, or []
         for one Mac that builds and tests: [1, 2, 3, 4] when little else
         is running, fewer the more runs are waiting. Five Macs are all
         GitHub gives this account, each job waits its turn for one, and a
         run in four parts waits four times.
mac      Which of GitHub's Macs to ask for: Apple silicon, or Intel when
         jobs asking for Apple silicon are being kept waiting with Macs to
         spare (GitHub runs short of them for days at a time, and drops a
         job it has found none for in 15 minutes).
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
# Macs GitHub runs at a time for one account.
MACS = 5
# Seconds of tests a quick run may pick, as the classes' times add up. Three
# run at a time, so this is under two minutes on the Mac.
BUDGET = 300
# A job that has waited this long for a Mac, with Macs to spare, is one
# GitHub has none for.
KEPT_WAITING = 180
# Runs whose jobs are read to see who is waiting: each costs a request.
LOOKED_AT = 12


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


def mac(runs: list[dict]) -> tuple[str, str]:
    """The Macs to ask for, and why."""
    repo = os.environ["GITHUB_REPOSITORY"]
    now = time.time()
    busy = 0
    waited = {SILICON: 0.0, INTEL: 0.0}
    for run in runs[:LOOKED_AT]:
        for job in api(f"repos/{repo}/actions/runs/{run['id']}/jobs?per_page=100")["jobs"]:
            kind = next((label for label in (INTEL, SILICON) if label in job["labels"]), None)
            if not kind:
                continue
            if job["status"] == "in_progress":
                busy += 1
            elif job["status"] == "queued":
                since = datetime.strptime(job["created_at"], "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc)
                waited[kind] = max(waited[kind], now - since.timestamp())
    if busy >= MACS:
        return SILICON, f"all {MACS} Macs are busy: Apple silicon, the faster to build"
    if waited[SILICON] >= KEPT_WAITING > waited[INTEL]:
        return INTEL, (f"a job has waited {waited[SILICON] / 60:.0f} min for Apple silicon with "
                       f"{MACS - busy} Macs to spare: Intel")
    return SILICON, "Apple silicon"


def main() -> int:
    event = os.environ.get("GITHUB_EVENT_NAME", "")
    draft = os.environ.get("DRAFT") == "true"
    base = os.environ.get("BASE", "")
    said: list[str] = []

    mode, classes = "full", ""
    if event == "push":
        mode = "build"
        said.append("A push to main: built, and the build kept for the pull requests after it.")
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
        which, why = mac(runs)
    except (subprocess.CalledProcessError, KeyError, ValueError) as error:
        # GitHub not answering is no reason not to test.
        runs, which, why = [], SILICON, f"Apple silicon (couldn't see what else is running: {error})"
    spread = shards(len(runs)) if mode == "full" else []
    said.append(f"{len(runs)} other runs waiting or running; Macs: {why}.")
    if mode == "full":
        said.append(f"Every class, on {len(spread) or 1} Mac{'s' if len(spread) > 1 else ''}"
                    + (" after the one that builds." if spread else " that builds and tests."))

    for line in said:
        print(line, flush=True)
    out = {"mode": mode, "classes": classes, "shards": json.dumps(spread), "of": str(len(spread) or 1), "mac": which}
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
