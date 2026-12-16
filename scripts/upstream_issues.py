#!/usr/bin/env python3
"""Copies the issues opened on upstream Search since Lun began that are still
open upstream into Lun's issues once each, and keeps upstream's state on
every copy as a label.

    python3 scripts/upstream_issues.py            copy and update
    python3 scripts/upstream_issues.py --dry-run  say what would change

Run by hand with `gh` signed in, and by .github/workflows/upstream-issues.yml
every 20 minutes and on every push to main.

Only an issue still open upstream when a run first sees it is copied.
Upstream's pull requests, and issues it has already closed or labelled
duplicate, invalid or won't fix, are left out: Lun ports from upstream by
hand, and copying them all filled the list faster than it could be
triaged. A late run still copies every open issue it missed.

One marker per copy is enough, and nothing is copied twice, whatever state
the copy is in now or which labels it has. Numbers in
scripts/upstream-issues-skip.txt are never copied: what Lun already has, or
chose not to take. Pull requests copied before stay, and their labels are
kept in step like any other copy's.

Upstream's state is a label, and Lun's own open or closed is left to Lun:
    upstream: open      still open upstream
    upstream: fixed     closed as done upstream: Lun may still need it
    upstream: merged    merged upstream: Lun may still need the code
    upstream: declined  closed upstream without a fix or a merge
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
# Upstream's labels for an issue it won't act on, even while it's still open.
DECLINED = {"duplicate", "invalid", "wontfix"}
LABEL = "upstream"
# Every new copy waits for a kind, an area and a release (docs/RELEASES.md).
TRIAGE = ("triage", "FBCA04", "New: needs a kind, an area and a release")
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
    """Upstream's issues and pull requests from FIRST on, newest first.
    Pull requests are listed too, to keep the labels of the ones copied
    before in step."""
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


def wanted(item):
    """An issue, not a pull request, still open upstream and not labelled
    as one it won't act on."""
    return ("pull_request" not in item and item["state"] == "open"
            and not DECLINED & {label["name"] for label in item.get("labels", [])})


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
            labels = [(LABEL, "C5DEF5", f"Copied from {UPSTREAM}"), TRIAGE] + list(STATES.values())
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
        if number in have or number in skip or not wanted(item):
            continue
        if not writer.room():
            break
        title = item["title"]
        what = f"issue {UPSTREAM}#{number} ({STATES['open'][0]})"
        if args.dry_run:
            print(f"would copy {what}: {title}")
            made += 1
            continue
        labels = ["--label", LABEL, "--label", STATES["open"][0], "--label", TRIAGE[0]]
        url = writer.write("issue", "create", "-R", REPO, "--title", title, *labels,
                           "--body-file", "-", stdin=copy_body(item)).strip()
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
