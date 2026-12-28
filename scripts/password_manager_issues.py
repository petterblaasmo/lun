#!/usr/bin/env python3
"""Tells of the password managers that broke in Lun, one issue for each,
from what Tests/password_managers.py wrote down.

    python3 scripts/password_manager_issues.py summary.json --dry-run
    python3 scripts/password_manager_issues.py summary.json --run <address>

The second is .github/workflows/password-managers.yml's alone: the issues
are the workflow's own (github-actions[bot]), found again by a marker in
their text, and an issue anybody else opened with that marker in it is never
touched. By hand it only runs with --dry-run, which reads the issues and
says what it would write.

A manager that failed twice gets an issue, saying which version, which step
and in which run. After that the issue is kept, not repeated:

- the same version failing at the same steps: its text is brought up to date
  (the last night it failed), which notifies nobody;
- another version, or other steps: a comment too;
- passing again: a comment, and it is closed. Should it fail again, the same
  issue is opened again;
- closed by a person while it still fails: that is their answer, and it
  stays closed until the version or the steps change;
- not checked (the store didn't answer): nothing is said.

What the managers and WebKit said is quoted as code and cut short, so
nothing in it can name a person, link an issue or pass for one of the
markers.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
from dataclasses import dataclass, field
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from password_manager_store import MANAGERS, Manager  # noqa: E402

REPO = "petterblaasmo/lun"
BOT = "github-actions[bot]"
# Kinds and areas as docs/RELEASES.md has them, all of them there already;
# triage until it has a release.
LABELS = ("bug", "extensions", "passwords", "triage")
WORKFLOW = "https://github.com/" + REPO + "/blob/main/.github/workflows/password-managers.yml"
# What is checked of each manager, in order: the step in a sentence about
# what went wrong, and as the table has it.
STEPS = {
    "installs": ("doesn't install", "Installs"),
    "answers": ("its worker doesn't answer", "Its worker answers"),
    # Its popup, or for 1Password with no account a page in a tab.
    "popup": ("what its button opens doesn't come up", "What its button opens"),
    "page": ("its script doesn't run in a page", "Its script runs in a sign-in page"),
    "menu": ("its menu isn't under the sign-in box", "What it shows at the sign-in box"),
}
END = "<!-- /password-manager -->"
STATE = re.compile(r"<!-- password-manager-state: (\{.*?\}) -->")


def marker(manager: Manager) -> str:
    return f"<!-- password-manager: {manager.key} -->"


@dataclass(frozen=True)
class Step:
    name: str
    # After its worker had been let go to sleep, or before.
    slept: bool
    # None: not checked, or nothing there to check.
    ok: bool | None
    said: str = ""


@dataclass(frozen=True)
class Outcome:
    """How it went for one manager: its last attempt."""
    manager: Manager
    version: str
    result: str
    steps: tuple[Step, ...]

    @property
    def failing(self) -> list[str]:
        return [f"{s.name}{' slept' if s.slept else ''}" for s in self.steps if s.ok is False]


def verdict(attempts: list[list[Step]]) -> str:
    """`passed`, `failed` or `unchecked`, from the attempts made, each a list
    of steps: failed only if two of them failed, passed if one had nothing
    fail and something checked."""
    failed = [attempt for attempt in attempts if any(step.ok is False for step in attempt)]
    if any(attempt not in failed and any(step.ok for step in attempt) for attempt in attempts):
        return "passed"
    return "failed" if len(failed) >= 2 else "unchecked"


@dataclass(frozen=True)
class Night:
    outcomes: tuple[Outcome, ...]
    lun: str
    commit: str
    macos: str
    day: str


def read(summary: dict) -> Night:
    """The probe's summary, with only what is as it should be let through:
    it was written on a Mac that had run the managers' own code."""
    def plain(value: object, pattern: str) -> str:
        return value if isinstance(value, str) and re.fullmatch(pattern, value) else ""
    outcomes = []
    for manager in MANAGERS:
        found = next((m for m in summary.get("managers", []) if m.get("key") == manager.key), None)
        if found is None:
            continue
        attempts = [[Step(s["step"], s.get("slept") is True, s.get("ok") if isinstance(s.get("ok"), bool) else None,
                          str(s.get("said") or "")) for s in attempt.get("steps", []) if s.get("step") in STEPS]
                    for attempt in found.get("attempts", [])]
        outcomes.append(Outcome(manager, plain(found.get("version"), r"[\d.]{1,40}"), verdict(attempts),
                                tuple(attempts[-1]) if attempts else ()))
    return Night(tuple(outcomes), plain(summary.get("lun"), r"[\w.+-]{1,40}"), plain(summary.get("commit"), r"[0-9a-f]{7,40}"),
                 plain(summary.get("macos"), r"[\d.]{1,20}"), plain(summary.get("when"), r"[\dT:Z-]{10,20}")[:10])


@dataclass(frozen=True)
class Issue:
    number: int
    is_open: bool
    body: str

    @property
    def state(self) -> dict:
        found = STATE.search(self.body)
        try:
            return json.loads(found.group(1)) if found else {}
        except ValueError:
            return {}

    @property
    def rest(self) -> str:
        """What somebody wrote below this script's own text."""
        return self.body.partition(END)[2].strip()


@dataclass(frozen=True)
class Action:
    # open, rewrite, say, reopen or close.
    do: str
    manager: Manager
    number: int | None = None
    title: str = ""
    text: str = ""
    labels: tuple[str, ...] = field(default=())


def quoted(text: str) -> str:
    """Somebody else's words, as code on one line."""
    line = " ".join(text.replace("`", "'").split())
    return f"`{line[:300]}{'…' if len(line) > 300 else ''}`" if line else ""


def named(step: str) -> str:
    name, _, slept = step.partition(" ")
    return STEPS[name][0] + (" once its worker has slept" if slept else "")


def title(outcome: Outcome) -> str:
    first, more = named(outcome.failing[0]), len(outcome.failing) - 1
    return f"{outcome.manager.name} {outcome.version}: {first}{f', and {more} more' if more else ''}".replace("  ", " ")


def table(outcome: Outcome) -> str:
    # –: nothing there to check, or it couldn't be.
    said = {(s.name, s.slept): "–" if s.ok is None else "yes" if s.ok else "**no**" for s in outcome.steps}
    lines = ["| | Just installed | After its worker slept |", "|---|---|---|"]
    lines += [f"| {label} | {said.get((name, False), '')} | {said.get((name, True), '')} |" for name, (_, label) in STEPS.items()]
    return "\n".join(lines)


def body(outcome: Outcome, night: Night, run: str, since: dict, rest: str = "") -> str:
    """The issue's text. `since`: when it was first seen failing like this
    (`day`, `run`), kept through every rewrite."""
    state = {"result": outcome.result, "version": outcome.version, "steps": outcome.failing, "day": since["day"], "run": since["run"]}
    where = f"Lun {night.lun}" + (f" ({night.commit[:9]})" if night.commit else "") + (f" on macOS {night.macos}" if night.macos else "")
    lines = [marker(outcome.manager), f"<!-- password-manager-state: {json.dumps(state)} -->"]
    if outcome.result == "passed":
        lines += [f"[{outcome.manager.name}]({outcome.manager.page}) {outcome.version} passes in {where}, signed out ([run]({run}), {night.day})."]
    else:
        lines += [f"[{outcome.manager.name}]({outcome.manager.page}) {outcome.version} failed twice in {where}, signed out.", "", table(outcome), ""]
        lines += [f"- {STEPS[s.name][1]}{', after its worker slept' if s.slept else ''}: {quoted(s.said)}" for s in outcome.steps if s.ok is False and s.said]
        lines += ["", f"First seen {since['day']} ([run]({since['run']})), last {night.day} ([run]({run}), with a picture of its popup).",
                  "", f"To see it: `python3 Tests/password_managers.py {outcome.manager.key}`, after `./build.sh debug`."]
    lines += ["", f"_From the [nightly check]({WORKFLOW}), which closes this once it passes._", END]
    return "\n".join(lines) + (f"\n\n{rest}" if rest else "") + "\n"


def plan(night: Night, issues: dict[str, Issue], run: str) -> list[Action]:
    """What to write, given the issue there is for each manager, if any."""
    out: list[Action] = []
    for outcome in night.outcomes:
        manager, issue = outcome.manager, issues.get(outcome.manager.key)
        state = issue.state if issue else {}
        now = {"day": night.day, "run": run}
        same = state.get("version") == outcome.version and state.get("steps") == outcome.failing
        was_failing = state.get("result") == "failed"
        since = {"day": state["day"], "run": state["run"]} if was_failing and same and state.get("day") and state.get("run") else now
        text = body(outcome, night, run, since, issue.rest if issue else "") if outcome.result != "unchecked" else ""
        if outcome.result == "unchecked":
            continue
        if outcome.result == "passed":
            if issue is None or not was_failing:
                continue
            out.append(Action("rewrite", manager, issue.number, text=text))
            if issue.is_open:
                out.append(Action("say", manager, issue.number, text=f"{manager.name} {outcome.version} passes again, in Lun {night.lun} ([run]({run}))."))
                out.append(Action("close", manager, issue.number))
            continue
        if issue is None:
            out.append(Action("open", manager, title=title(outcome), text=text, labels=LABELS))
            continue
        if was_failing and same:
            # Closed by a person all the same: left as they left it.
            if issue.is_open:
                out.append(Action("rewrite", manager, issue.number, title(outcome), text))
            continue
        if not issue.is_open:
            out.append(Action("reopen", manager, issue.number))
        out.append(Action("rewrite", manager, issue.number, title(outcome), text))
        steps = "; ".join(named(step) for step in outcome.failing)
        out.append(Action("say", manager, issue.number, text=f"{manager.name} {outcome.version} fails in Lun {night.lun}: {steps} ([run]({run}))."))
    return out


def theirs(listing: list[dict]) -> dict[str, Issue]:
    """The workflow's own issue for each manager: the open one, else the
    newest. Nobody else's, whatever is written in it."""
    found: dict[str, Issue] = {}
    for item in sorted(listing, key=lambda i: (i["state"] == "open", i["number"])):
        if (item.get("user") or {}).get("login") != BOT or "pull_request" in item:
            continue
        text = (item.get("body") or "").replace("\r\n", "\n")
        for manager in MANAGERS:
            if text.startswith(marker(manager)):
                found[manager.key] = Issue(item["number"], item["state"] == "open", text)
    return found


def gh(*args: str, stdin: str | None = None) -> str:
    out = subprocess.run(["gh", *args], input=stdin, capture_output=True, text=True)
    if out.returncode != 0:
        sys.exit(f"gh {' '.join(args[:3])}: {out.stderr.strip()}")
    return out.stdout


def listing() -> list[dict]:
    items: list[dict] = []
    page = 1
    while True:
        # By its author, not by a label: labels are moved by hand.
        more = json.loads(gh("api", f"repos/{REPO}/issues?state=all&creator={BOT.replace('[', '%5B').replace(']', '%5D')}&per_page=100&page={page}"))
        items += more
        if len(more) < 100:
            return items
        page += 1


def write(action: Action) -> None:
    number = str(action.number)
    if action.do == "open":
        labels = [part for label in action.labels for part in ("--label", label)]
        print(gh("issue", "create", "-R", REPO, "--title", action.title, *labels, "--body-file", "-", stdin=action.text).strip())
    elif action.do == "rewrite":
        named = ["--title", action.title] if action.title else []
        gh("issue", "edit", number, "-R", REPO, *named, "--body-file", "-", stdin=action.text)
    elif action.do == "say":
        gh("issue", "comment", number, "-R", REPO, "--body-file", "-", stdin=action.text)
    elif action.do == "reopen":
        gh("issue", "reopen", number, "-R", REPO)
    elif action.do == "close":
        gh("issue", "close", number, "-R", REPO, "--reason", "completed")
    else:
        raise ValueError(action.do)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("summary", type=Path)
    parser.add_argument("--run", default="https://github.com/" + REPO + "/actions", help="the run's address")
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()
    if not args.dry_run and os.environ.get("GITHUB_ACTIONS") != "true":
        sys.exit("The issues are the workflow's to write. Here: --dry-run")
    if not re.fullmatch(r"https://github\.com/[\w./-]+", args.run):
        sys.exit(f"--run isn't an address on GitHub: {args.run}")

    night = read(json.loads(args.summary.read_text()))
    actions = plan(night, theirs(listing()), args.run)
    for outcome in night.outcomes:
        print(f"{outcome.manager.name} {outcome.version}".strip() + f": {outcome.result}" + (f" ({', '.join(outcome.failing)})" if outcome.result == "failed" else ""))
    for action in actions:
        where = f"#{action.number}" if action.number else "a new issue"
        print(f"{'would ' if args.dry_run else ''}{action.do} {where} for {action.manager.name}")
        if args.dry_run:
            print("".join(f"    {line}\n" for line in ([f"title: {action.title}"] if action.title else [])
                          + ([f"labels: {', '.join(action.labels)}"] if action.labels else []) + action.text.splitlines()), end="")
        else:
            write(action)
    if not actions:
        print("nothing to write")
    return 0


if __name__ == "__main__":
    sys.exit(main())
