#!/usr/bin/env python3
"""Picks the test classes a change is most likely to break, for the quick
run a draft pull request gets on CI.

    scripts/ci/affected.py --base <commit> --budget 600 --out classes.txt

A draft runs these on the Mac that built it, minutes after the push; the
whole suite runs once the pull request is marked ready (ci.yml). So this
only has to be a good guess, and one made without building anything:

- A test class whose file the change touches always runs.
- Every other class is scored by the names it shares with the change: the
  types and members the changed lines of the app's sources sit in, those
  files' own names, and the names in the code on the changed lines. A name
  few test files mention counts for much; one that many of them mention
  (`Browser`, `tab`, `window`) counts for little or nothing.
- The best-scoring classes run, until the times they took last
  (Tests/ci-times.json) fill the budget. A class that shares next to
  nothing with the change is left out, budget or not.

A change to a helper some test classes share (LocalPageServer) runs the
classes that use it. A change to how anything is built or tested
(Package.swift, scripts/ci, the workflows, TestWorld) picks every class:
`all`.
"""

from __future__ import annotations

import argparse
import json
import math
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
TESTS = "Tests/SearchTests/"
# A change under one of these can break any test.
EVERYTHING = ("Package.swift", "Package.resolved", "scripts/ci/", ".github/workflows/", "Tests/NoWindows/")
# Where the code the tests test is: only its changed lines are read for names.
SOURCES = "Sources/"
# The hidden probes, run by hand: no test class has anything to do with them.
PROBES = re.compile(r"Tests/[^/]+\.py$")
# Seconds a class is guessed to take, with no time on record.
GUESS = 5.0
# A name more than this share of the test files mention tells them apart
# too little to count: of a declaration or a file, and of a name that is
# only mentioned on a changed line.
COMMON, COMMON_MENTION = 0.25, 0.03
# A class scoring under this share of the best one's score is left out,
# even with budget to spare.
CUT = 0.2
# What a name is worth by where it was found: the declaration a changed
# line sits in or a changed file's name, over a name on a changed line.
STRUCTURE, MENTION = 3.0, 1.0
# Members are declared this deep at most: deeper, `let` and `case` are a
# function's own business.
MEMBER = 4

NAME = re.compile(r"[A-Za-z_][A-Za-z0-9_]{2,}")
TEST_CLASS = re.compile(r"\bclass\s+(\w+)\s*:\s*XCTestCase\b")
HUNK = re.compile(r"^@@ -\d+(?:,\d+)? \+(\d+)(?:,(\d+))? @@")
TYPES = {"class", "struct", "enum", "protocol", "actor", "extension", "typealias"}
DECLARES = TYPES | {"func", "var", "let", "case"}
WORD = re.compile(r"[A-Za-z_]\w*")
# What code says in words, not names.
QUOTED = re.compile(r'"(?:\\.|[^"\\])*"')


def git(*args: str) -> str:
    return subprocess.run(["git", *args], cwd=ROOT, capture_output=True, text=True, errors="replace", check=True).stdout


def code(line: str) -> str:
    """A line without its comment and without what it has in quotes."""
    return QUOTED.sub('""', line).split("//", 1)[0]


def declared(line: str) -> str | None:
    """The name a line declares (`private func open(` gives `open`), if it
    declares a type, or a member of one."""
    words = WORD.findall(code(line))
    for i, word in enumerate(words[:-1]):
        if word in DECLARES and words[i + 1] not in DECLARES:
            return words[i + 1] if word in TYPES or indent(line) <= MEMBER else None
    return None


def indent(line: str) -> int:
    return len(line) - len(line.lstrip(" \t"))


def around(lines: list[str], at: int) -> set[str]:
    """The names of the declarations line `at` (from 0) sits in: its
    function or property, then the type or extension around that."""
    out: set[str] = set()
    if not 0 <= at < len(lines):
        return out
    here = lines[at]
    limit = indent(here) + (1 if here.strip() else 10_000)
    for line in reversed(lines[:at + 1]):
        if not line.strip() or indent(line) >= limit:
            continue
        limit = indent(line)
        if (name := declared(line)):
            out.add(name)
        if limit == 0:
            break
    return out


def sources(head: str) -> dict[str, str]:
    """Every test source as `head` has it, read in one go."""
    paths = [path for path in git("ls-tree", "-r", "--name-only", head, TESTS).splitlines() if path.endswith(".swift")]
    asked = "".join(f"{head}:{path}\n" for path in paths)
    raw = subprocess.run(["git", "cat-file", "--batch"], cwd=ROOT, input=asked.encode(), capture_output=True, check=True).stdout
    out: dict[str, str] = {}
    at = 0
    for path in paths:
        end = raw.index(b"\n", at)
        size = int(raw[at:end].split()[-1])
        out[path] = raw[end + 1:end + 1 + size].decode(errors="replace")
        at = end + 1 + size + 1
    return out


def names_of(base: str, head: str, path: str) -> dict[str, float]:
    """The names a changed file gives the change, each with its worth."""
    out: dict[str, float] = {}

    def add(name: str, worth: float) -> None:
        if len(name) > 2:
            out[name] = max(out.get(name, 0.0), worth)

    if PROBES.match(path):
        return out
    # The file's own name, and for what isn't code, the folder it is in
    # (WhatsNew/0.5.1.json, Tests/FieldFixtures/code-aws.html).
    parts = path.rsplit(".", 1)[0].split("/")
    for part in parts[-1:] if path.endswith(".swift") else parts[-2:]:
        for name in NAME.findall(part):
            add(name, STRUCTURE)
    if not (path.startswith(SOURCES) and path.endswith(".swift")):
        return out
    try:
        lines = git("show", f"{head}:{path}").splitlines()
    except subprocess.CalledProcessError:
        lines = []  # deleted
    for line in git("diff", "-U0", "--no-color", "--no-renames", base, head, "--", path).splitlines():
        if (m := HUNK.match(line)):
            first, count = int(m.group(1)), int(m.group(2) or 1)
            # Lines only taken out leave nothing to stand on but the line
            # before them.
            for at in range(first - 1, first - 1 + max(count, 1)):
                for name in around(lines, at):
                    add(name, STRUCTURE)
        elif line[:1] in "+-" and not line.startswith(("+++", "---")):
            for name in NAME.findall(code(line[1:])):
                add(name, MENTION)
    return out


def pick(base: str, head: str, times: dict[str, float], budget: float) -> tuple[list[str] | None, list[str]]:
    """The classes to run, or None for all of them, and what to say about it."""
    changed = [line.split("\t", 1) for line in git("diff", "--name-status", "--no-renames", base, head).splitlines() if line]
    classes: dict[str, list[str]] = {}
    words: dict[str, set[str]] = {}
    sources_text = sources(head)
    for path, text in sources_text.items():
        classes[path] = TEST_CLASS.findall(text)
        words[path] = set(NAME.findall(text))

    testing = [path for path in classes if classes[path]]
    count = len(testing) or 1
    must = {c for status, path in changed if status != "D" for c in classes.get(path, [])}
    for status, path in changed:
        if path.startswith(EVERYTHING):
            return None, [f"{path} can change any test: every class"]
        if path in classes and not classes[path]:
            # A helper the tests share: the classes that name what it declares.
            helps = {name for line in sources_text[path].splitlines() if not indent(line) and (name := declared(line))}
            users = [user for user in testing if helps & words[user]]
            if len(users) > COMMON * count:
                return None, [f"{path} is used by {len(users)} test files: every class"]
            must |= {c for user in users for c in classes[user]}
    must = sorted(must)
    names: dict[str, float] = {}
    for status, path in changed:
        if classes.get(path):
            continue  # a changed test file's classes run; it changes no other
        for name, worth in names_of(base, head, path).items():
            names[name] = max(names.get(name, 0.0), worth)

    mentions = {name: sum(1 for path in testing if name in words[path]) for name in names}
    weight = {name: worth * math.log(count / mentions[name]) for name, worth in names.items()
              if 0 < mentions[name] <= (COMMON if worth >= STRUCTURE else COMMON_MENTION) * count}
    score = {path: sum(w for name, w in weight.items() if name in words[path]) for path in testing}
    ranked = sorted((path for path in testing if score[path] > 0 and not set(classes[path]) <= set(must)),
                    key=lambda path: (-score[path], path))

    spent = sum(times.get(c, GUESS) for c in must)
    chosen = list(must)
    best = score[ranked[0]] if ranked else 0.0
    for path in ranked:
        if score[path] < CUT * best:
            break
        cost = sum(times.get(c, GUESS) for c in classes[path])
        if spent + cost > budget:
            continue  # a cheaper class further down may still fit
        chosen += classes[path]
        spent += cost

    telling = sorted(weight, key=lambda name: (-weight[name], name))[:12]
    said = [f"{len(changed)} files changed; {len(must)} test classes among them",
            "Names that pick the rest: " + (", ".join(telling) or "none"),
            f"{len(chosen)} classes, about {spent:.0f} s of tests"]
    return sorted(set(chosen)), said


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--base", required=True, help="the commit the change is measured from")
    ap.add_argument("--head", default="HEAD")
    ap.add_argument("--times", type=Path, default=ROOT / "Tests/ci-times.json")
    ap.add_argument("--budget", type=float, default=600, help="seconds of tests, as the classes' times add up")
    ap.add_argument("--out", type=Path, help="where the classes go, one to a line (or the one word `all`)")
    args = ap.parse_args()

    times = json.loads(args.times.read_text()) if args.times.exists() else {}
    chosen, said = pick(args.base, args.head, times, args.budget)
    for line in said:
        print(line, flush=True)
    text = "all\n" if chosen is None else "".join(c + "\n" for c in chosen)
    if args.out:
        args.out.write_text(text)
    else:
        sys.stdout.write(text)
    return 0


if __name__ == "__main__":
    sys.exit(main())
