#!/usr/bin/env python3
"""Whether main's last full test run passed. release.sh asks before it makes
a release: a pull request's own run doesn't show what main does with every
other one in it, and nobody has to look at the nightly.

    scripts/ci/nightly.py [commit]      HEAD unless another is named
    scripts/ci/nightly.py --days 0      as if every run were an old one

A full run is the nightly or one started by hand (`gh workflow run ci.yml
--ref main`): a push to main only builds (plan.py). The newest one that
finished is what counts, unless a full run tested the very commit asked
about: then that one does, however old it is.

Exits 0 when it passed. Otherwise 1, saying which run it was and which tests
failed; so too when no full run has finished, when the newest is more than
three days old, and when GitHub can't be asked.

A run that was cancelled tested nothing, and the one before it is asked
about. One that failed and is being run again counts as it ended the last
time, until it has ended again.
"""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
REPO = "petterblaasmo/lun"
# The nightly comes every night: with none for this long, something else is
# wrong, and main has moved on from what it says.
DAYS = 3


def api(path: str) -> dict:
    out = subprocess.run(["gh", "api", f"repos/{REPO}/actions/{path}"],
                         capture_output=True, text=True, check=True).stdout
    return json.loads(out)


def when(run: dict) -> datetime:
    return datetime.strptime(run["created_at"], "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc)


def finished() -> list[dict]:
    """The full runs on main that passed or failed, the newest first."""
    runs: list[dict] = []
    for event in ("schedule", "workflow_dispatch"):
        runs += api(f"workflows/ci.yml/runs?branch=main&event={event}&per_page=30")["workflow_runs"]
    out = []
    for run in sorted(runs, key=when, reverse=True):
        if run["status"] != "completed" and run["run_attempt"] > 1:
            run = {**api(f"runs/{run['id']}/attempts/{run['run_attempt'] - 1}"), "again": True}
        if run["status"] == "completed" and run["conclusion"] in ("success", "failure", "timed_out"):
            out.append(run)
    return out


def failures(run: dict) -> list[str]:
    """What failed in a run: each test and what it said, from the notes
    tests.py leaves on it, or the jobs, when it wasn't a test."""
    tests, jobs = [], []
    for job in api(f"runs/{run['id']}/attempts/{run['run_attempt']}/jobs?per_page=100")["jobs"]:
        if job["conclusion"] in ("success", "skipped"):
            continue
        # The job that only sums the others up.
        if job["name"] != "Unit tests":
            jobs.append(f"{job['name']}: {job['conclusion']}" + ("" if job["steps"] else ", no Mac came for it"))
        notes = subprocess.run(["gh", "api", f"repos/{REPO}/check-runs/{job['id']}/annotations?per_page=100"],
                               capture_output=True, text=True, check=True).stdout
        tests += [f"{note['title']}: {note['message'].splitlines()[0][:160]}" for note in json.loads(notes)
                  if note["annotation_level"] == "failure" and note["title"]]
    return tests or jobs


def commits_since(run: dict, commit: str) -> str:
    if run["head_sha"] == commit:
        return "this very commit"
    count = subprocess.run(["git", "rev-list", "--count", f"{run['head_sha']}..{commit}"],
                           cwd=ROOT, capture_output=True, text=True).stdout.strip()
    return run["head_sha"][:9] + (f", {count} commit{'' if count == '1' else 's'} before this one" if count else "")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("commit", nargs="?", default="HEAD")
    parser.add_argument("--days", type=float, default=DAYS)
    args = parser.parse_args()
    commit = subprocess.run(["git", "rev-parse", "--verify", f"{args.commit}^{{commit}}"],
                            cwd=ROOT, capture_output=True, text=True, check=True).stdout.strip()

    try:
        runs = finished()
        own = [run for run in runs if run["head_sha"] == commit]
        if not runs:
            print("No full test run on main has finished.")
            return 1
        run = (own or runs)[0]
        what = f"{when(run).astimezone():%-d %B %H:%M}, {commits_since(run, commit)}\n  {run['html_url']}"
        if run["conclusion"] != "success":
            print(f"The last full test run on main failed: {what}")
            for line in failures(run):
                print(f"  {line}")
            if run.get("again"):
                print("  It is being run again now.")
            return 1
    except subprocess.CalledProcessError as error:
        print(f"Couldn't ask GitHub about main's last full test run: {error.stderr.strip()}")
        return 1
    if not own and datetime.now(timezone.utc) - when(run) > timedelta(days=args.days):
        print(f"The last full test run on main is more than {args.days:g} days old: {what}")
        return 1
    print(f"The last full test run on main passed: {what}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
