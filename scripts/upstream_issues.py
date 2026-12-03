#!/usr/bin/env python3
"""Copies everything opened on upstream Search since Lun began, issues and
pull requests, into Lun's issues once each, and keeps upstream's state on
every copy as a label.

    python3 scripts/upstream_issues.py            copy and update
    python3 scripts/upstream_issues.py --dry-run  say what would change

Run by hand with `gh` signed in, and by .github/workflows/upstream-issues.yml
every 20 minutes and on every push to main.

Nothing depends on a run being on time. GitHub starts scheduled workflows
late, or skips them when it is busy, and upstream closes many issues within
the hour: copying only what was open at the time lost those. So every
upstream number from FIRST on is copied, whatever state it is in now, and a
late run catches up on all it missed.

A pull request upstream is a fork's branch, which can't be opened here as
one, so it comes in as an issue that names it, to be ported by hand or not.
Issues and pull requests share upstream's numbers, so one marker each is
enough, and nothing is copied twice, whatever state the copy is in now or
which labels it has. Numbers in scripts/upstream-issues-skip.txt are never
copied: what Lun already has, or chose not to take.

Upstream's state is a label, and Lun's own open or closed is left to Lun:
    upstream: open      still open upstream
    upstream: fixed     closed as done upstream: Lun may still need it
    upstream: merged    merged upstream: Lun may still need the code
    upstream: declined  closed upstream without a fix or a merge
A copy of something already declined upstream comes in closed as not
planned, on record without filling the open list.

Writes are paced and capped per run, to stay under GitHub's limits on
creating content; whatever is left is done by the next run.

A copy is quiet upstream: @names are broken so nobody is notified, and
upstream's issues are named in code, not linked, so their pages get no
"mentioned this issue". Bare #numbers in the text are upstream's, not
Lun's, so they are named the same way.
"""
import argparse
import json
import re
import subprocess
import sys
import time
from pathlib import Path

UPSTREAM = "driceroland/Search"
REPO = "petterblaasmo/lun"
NAME = "Search"
# Upstream's first number opened on 25 Nov 2026, the day Lun began.
FIRST = 1556
LABEL = "upstream"
PR_LABEL = "upstream-pr"
STATES = {
    "open": ("upstream: open", "0E8A16", "Still open upstream"),
    "fixed": ("upstream: fixed", "1D76DB", "Closed as done upstream: Lun may still need it"),
    "merged": ("upstream: merged", "6F42C1", "Merged upstream: Lun may still need the code"),
    "declined": ("upstream: declined", "CFD3D7", "Closed upstream without a fix or a merge"),
}
MARKER = re.compile(r"<!-- upstream-(?:issue|pr): " + re.escape(UPSTREAM) + r"#(\d+) -->")
SKIP = Path(__file__).with_name("upstream-issues-skip.txt")
ZWSP = "&#8203;"
MAX_WRITES = 120
PACE = 2.0
MAX_BODY = 60000


def gh(*args, stdin=None):
    out = subprocess.run(["gh", *args], input=stdin, capture_output=True, text=True)
    if out.returncode != 0:
        sys.exit(f"gh {' '.join(args[:3])}: {out.stderr.strip()}")
    return out.stdout


def pages(path):
    """Every item of a REST listing, fetched a page at a time as it is read."""
    page = 1
    while True:
        sep = "&" if "?" in path else "?"
        items = json.loads(gh("api", f"{path}{sep}per_page=100&page={page}"))
        if not items:
            return
        yield from items
        page += 1


def skipped():
    if not SKIP.exists():
        return set()
    numbers = set()
    for line in SKIP.read_text().splitlines():
        line = line.split("#", 1)[0].strip()
        if line:
            numbers.add(int(line))
    return numbers


def upstream_items():
    """Upstream's issues and pull requests from FIRST on, newest first."""
    items = []
    for item in pages(f"repos/{UPSTREAM}/issues?state=all&sort=created&direction=desc"):
        if item["number"] < FIRST:
            break
        items.append(item)
    return items


def copies():
    """Lun's copies by upstream number: (Lun's number, its labels)."""
    found = {}
    for issue in pages(f"repos/{REPO}/issues?state=all"):
        for m in MARKER.findall(issue.get("body") or ""):
            found.setdefault(int(m), (issue["number"], {label["name"] for label in issue["labels"]}))
    return found


def state(item):
    if item["state"] == "open":
        return "open"
    if "pull_request" in item:
        return "merged" if item["pull_request"].get("merged_at") else "declined"
    return "fixed" if item.get("state_reason") == "completed" else "declined"


def quiet_text(text):
    """Breaks @names and names upstream's issues in code, outside code."""
    text = re.sub(r"https://github\.com/" + re.escape(UPSTREAM) + r"/(?:issues|pull)/(\d+)\S*",
                  lambda m: f"`{UPSTREAM}#{m.group(1)}`", text)
    text = re.sub(r"(?<![\w`])([\w.-]+/[\w.-]+#\d+)", r"`\1`", text)
    text = re.sub(r"(?<![\w&/`#])#(\d+)\b", lambda m: f"{NAME} #{ZWSP}{m.group(1)}", text)
    return re.sub(r"(?<![\w`])@(?=[A-Za-z0-9])", "@" + ZWSP, text)


def quiet(body):
    """Leaves fenced and inline code as it was written."""
    parts = re.split(r"(```.*?```|`[^`\n]*`)", body, flags=re.S)
    return "".join(p if p.startswith("`") else quiet_text(p) for p in parts)


def copy_body(item):
    number = item["number"]
    when = item["created_at"][:10]
    who = item["user"]["login"] if item.get("user") else "someone"
    text = quiet(item.get("body") or "").strip() or "_No description upstream._"
    if len(text) > MAX_BODY:
        text = text[:MAX_BODY] + f"\n\n_Cut short: the rest is on `{UPSTREAM}#{number}`._"
    if "pull_request" in item:
        pr = json.loads(gh("api", f"repos/{UPSTREAM}/pulls/{number}"))
        return (f"<!-- upstream-pr: {UPSTREAM}#{number} -->\n"
                f"> Pull request `{UPSTREAM}#{number}`, opened by **{who}** on {when}: "
                f"+{pr['additions']} −{pr['deletions']} in {pr['changed_files']} files, "
                f"from `{pr['head']['label']}`.\n\n"
                f"{text}\n")
    return (f"<!-- upstream-issue: {UPSTREAM}#{number} -->\n"
            f"> Copied from `{UPSTREAM}#{number}`, opened by **{who}** on {when}.\n\n"
            f"{text}\n")


class Writer:
    """Paces writes and stops at MAX_WRITES; the next run takes the rest."""

    def __init__(self, dry_run):
        self.dry_run = dry_run
        self.count = 0
        self.labelled = False

    def room(self):
        return self.dry_run or self.count < MAX_WRITES

    def write(self, *args, stdin=None):
        if not self.labelled:
            self.labelled = True
            labels = [(LABEL, "C5DEF5", f"Copied from {UPSTREAM}"),
                      (PR_LABEL, "D4C5F9", f"A pull request on {UPSTREAM}")] + list(STATES.values())
            for name, color, about in labels:
                gh("label", "create", name, "-R", REPO, "--color", color,
                   "--description", about, "--force")
        if self.count:
            time.sleep(PACE)
        self.count += 1
        return gh(*args, stdin=stdin)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()

    items = upstream_items()
    have = copies()
    skip = skipped()
    writer = Writer(args.dry_run)
    made = updated = 0

    for item in sorted(items, key=lambda i: i["number"]):
        number = item["number"]
        if number in have or number in skip:
            continue
        if not writer.room():
            break
        pr = "pull_request" in item
        now = state(item)
        title = f"PR: {item['title']}" if pr else item["title"]
        what = f"{'pull request' if pr else 'issue'} {UPSTREAM}#{number} ({STATES[now][0]})"
        if args.dry_run:
            print(f"would copy {what}: {title}")
            made += 1
            continue
        labels = ["--label", LABEL, "--label", STATES[now][0]] + (["--label", PR_LABEL] if pr else [])
        url = writer.write("issue", "create", "-R", REPO, "--title", title, *labels,
                           "--body-file", "-", stdin=copy_body(item)).strip()
        if now == "declined":
            writer.write("issue", "close", url, "-R", REPO, "--reason", "not planned")
        made += 1
        print(f"copied {what} → {url}")

    for item in items:
        if item["number"] not in have:
            continue
        lun, labels = have[item["number"]]
        want = STATES[state(item)][0]
        stale = sorted(name for name, *_ in STATES.values() if name in labels and name != want)
        if want in labels and not stale:
            continue
        if not writer.room():
            break
        if args.dry_run:
            print(f"would mark #{lun} {want} ({UPSTREAM}#{item['number']})")
            updated += 1
            continue
        edits = ["--add-label", want] + [arg for name in stale for arg in ("--remove-label", name)]
        writer.write("issue", "edit", str(lun), "-R", REPO, *edits)
        updated += 1
        print(f"marked #{lun} {want} ({UPSTREAM}#{item['number']})")

    left = "" if writer.room() else f"; stopped at {MAX_WRITES} writes, the next run goes on"
    verb = "would copy" if args.dry_run else "copied"
    print(f"{verb} {made}, {'would update' if args.dry_run else 'updated'} {updated}"
          f" of {len(items)} upstream from #{FIRST}{left}")


if __name__ == "__main__":
    main()
