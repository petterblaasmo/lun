#!/usr/bin/env python3
"""Counts how far Lun reaches, from what GitHub already knows.

    python3 scripts/reach.py                 print, and add a row to the file
    python3 scripts/reach.py --dry-run       print only
    python3 scripts/reach.py --file <path>   another file than ~/Documents/lun-reach.csv
    python3 scripts/reach.py --self-test     checks the counting

Lun sends nothing home, so this is all there is: how often each file of a
release was fetched, stars, and who looked at the repository. Run it by
hand with `gh` signed in as somebody who can push to Lun, about once a week:
GitHub keeps its traffic for 14 days only, and the totals only say anything
next to an earlier row. The file is private: it is kept out of every git
repository, and the script refuses a path inside one.

Copies in use is an estimate. A copy of Lun that is open when a release
comes fetches Lun.zip once, to update itself. So, for the newest release
that was the newest for a day or more:

    copies in use = fetches of its Lun.zip - fetches of its least fetched file

The least fetched file is one hardly anybody has a use for, an Intel Mac's
or the developer tools'. What fetches it is robots that take every file of a
release, and they took Lun.zip as well. It is a rough number, and more so
the smaller it is. It misses a copy that wasn't open those days or doesn't
update itself, and a Mac with Homebrew's or a new copy takes Lun.dmg. It
counts the owner's own Macs, and a copy that had to try twice, twice.

Open at once is a second opinion. A copy left open reads the feed
(appcast.json.zip) every 15 minutes, and when you come back to it, so four
an hour is one copy, and the feed's fetches an hour over four is at most how
many are open at a time, night and day together.

Clones of Lun's repository are not here on purpose: they are nearly all CI
and robots. The tap's are kept in the file for how they move, since
`brew tap` is a clone, but robots clone it too: don't quote them either.
"""
import argparse
import csv
import json
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path

REPO = "petterblaasmo/lun"
TAP = "petterblaasmo/homebrew-tap"
FILE = Path.home() / "Documents" / "lun-reach.csv"
# What each column counts: the files people and the updater fetch.
FILES = {"dmg": "Lun.dmg", "zip": "Lun.zip", "intel_dmg": "Lun-Intel.dmg", "intel_zip": "Lun-Intel.zip", "feed": "appcast.json.zip"}
# How many hours as the newest make a full window: a Mac used every day has
# had Lun open by then.
FULL = 24
# How often an open copy reads the feed, an hour (Updater.beat).
BEATS = 4
# Releases in the table.
SHOWN = 8


def gh(path):
    """What GitHub answers, or None if this sign-in may not ask."""
    out = subprocess.run(["gh", "api", path], capture_output=True, text=True)
    if out.returncode != 0:
        if "HTTP 403" in out.stderr or "HTTP 404" in out.stderr:
            return None
        sys.exit(f"gh api {path}: {out.stderr.strip()}")
    return json.loads(out.stdout)


def releases():
    page, out = 1, []
    while True:
        some = gh(f"repos/{REPO}/releases?per_page=100&page={page}")
        if some is None:
            sys.exit(f"{REPO}: no releases to read. Is gh signed in?")
        out += some
        if len(some) < 100:
            return out
        page += 1


def when(text):
    return datetime.fromisoformat(text.replace("Z", "+00:00"))


def windows(found, now):
    """Each release, newest first: how long it was the newest, and how often
    its files were fetched."""
    public = sorted((r for r in found if not r["draft"] and not r["prerelease"]), key=lambda r: r["published_at"], reverse=True)
    out, end = [], now
    for release in public:
        counts = {asset["name"]: asset["download_count"] for asset in release["assets"]}
        start = when(release["published_at"])
        hours = (end - start).total_seconds() / 3600
        row = {"release": release["tag_name"].lstrip("v"), "hours": hours, "floor": min(counts.values(), default=0)}
        row.update({name: counts.get(file, 0) for name, file in FILES.items()})
        # The feed is the newest release's only, so its hours are too.
        row["feed_per_hour"] = row["feed"] / hours if hours > 0 else 0
        out.append(row)
        end = start
    return out


def in_use(rows):
    """The newest release with a full window, and the estimate from it."""
    full = next((row for row in rows if row["hours"] >= FULL), None)
    if not full:
        return None
    return {"window": full["release"], "window_hours": round(full["hours"], 1), "window_zip": full["zip"], "window_floor": full["floor"],
            "copies_in_use": max(0, full["zip"] - full["floor"]), "open_at_once": round(full["feed_per_hour"] / BEATS, 1)}


def record(rows, now, repo, views, tap_views, tap_clones):
    """One row of the file."""
    newest = rows[0]
    row = {"read": now.strftime("%Y-%m-%dT%H:%MZ"), "stars": repo["stargazers_count"], "forks": repo["forks_count"],
           "visitors_14d": (views or {}).get("uniques", ""), "views_14d": (views or {}).get("count", ""),
           "tap_visitors_14d": (tap_views or {}).get("uniques", ""), "tap_cloners_14d": (tap_clones or {}).get("uniques", ""),
           "release": newest["release"], "hours": round(newest["hours"], 1)}
    row.update({name: newest[name] for name in FILES})
    row["feed_per_hour"] = round(newest["feed_per_hour"], 1)
    # Every release together: the difference between two rows is what was
    # fetched between them.
    row.update({f"all_{name}": sum(r[name] for r in rows) for name in FILES})
    row.update(in_use(rows) or dict.fromkeys(("window", "window_hours", "window_zip", "window_floor", "copies_in_use", "open_at_once"), ""))
    return row


def table(rows, row):
    head = ("release", "newest for", "dmg", "zip", "Intel dmg", "Intel zip", "feed/hour")
    body = [(r["release"], f"{r['hours']:.0f} h" + (" so far" if r is rows[0] else ""), r["dmg"], r["zip"], r["intel_dmg"], r["intel_zip"], f"{r['feed_per_hour']:.1f}")
            for r in rows[:SHOWN]]
    body.append((f"all {len(rows)}", "", row["all_dmg"], row["all_zip"], row["all_intel_dmg"], row["all_intel_zip"], ""))
    wide = [max(len(str(line[i])) for line in [head, *body]) for i in range(len(head))]
    out = ["  ".join(str(cell).ljust(wide[i]) if i < 2 else str(cell).rjust(wide[i]) for i, cell in enumerate(line)).rstrip() for line in [head, *body]]

    def said(value):
        return "not to be read with this sign-in" if value == "" else value
    out += ["", f"Stars                        {row['stars']}",
            f"Visitors on GitHub, 14 days  {said(row['visitors_14d'])}",
            f"Visitors to the tap, 14 days {said(row['tap_visitors_14d'])}"]
    if row["window"]:
        out += [f"Copies in use, roughly       {row['copies_in_use']}  ({row['window']}: {row['window_zip']} of Lun.zip, less {row['window_floor']} by robots)",
                f"Open at once, at most        {row['open_at_once']}"]
    else:
        out += [f"Copies in use                no release has been the newest for {FULL} hours"]
    return "\n".join(out)


def keep(path, row):
    """Adds the row, under the headings if the file is new."""
    folder = path.parent
    if not folder.is_dir():
        sys.exit(f"{folder} isn't there.")
    inside = subprocess.run(["git", "-C", str(folder), "rev-parse", "--is-inside-work-tree", "--is-inside-git-dir"], capture_output=True, text=True)
    if "true" in inside.stdout:
        sys.exit(f"{path} is inside a git repository, and these numbers are private: name a file outside it with --file.")
    fresh = not path.exists() or path.stat().st_size == 0
    if not fresh:
        with path.open(newline="") as file:
            if next(csv.reader(file)) != list(row):
                sys.exit(f"{path} has other columns than this script writes: move it aside, or name another with --file.")
    with path.open("a", newline="") as file:
        writer = csv.DictWriter(file, fieldnames=list(row))
        if fresh:
            writer.writeheader()
        writer.writerow(row)


def main():
    parser = argparse.ArgumentParser(description="How far Lun reaches, from GitHub's own counts.")
    parser.add_argument("--file", type=Path, default=FILE, help="where the rows are kept (default: ~/Documents/lun-reach.csv)")
    parser.add_argument("--dry-run", action="store_true", help="print only")
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        return self_test()

    now = datetime.now(timezone.utc)
    rows = windows(releases(), now)
    repo = gh(f"repos/{REPO}")
    if not rows or not repo:
        sys.exit(f"{REPO}: nothing to count.")
    row = record(rows, now, repo, gh(f"repos/{REPO}/traffic/views"), gh(f"repos/{TAP}/traffic/views"), gh(f"repos/{TAP}/traffic/clones"))
    print(table(rows, row))
    if args.dry_run:
        print("\nNothing written.")
    else:
        path = args.file.expanduser().resolve()
        keep(path, row)
        print(f"\nAdded to {path}")


def self_test():
    import tempfile

    def release(tag, at, draft=False, **counts):
        names = {**FILES, "tools": "DevToolsFull-x86_64-5.zip"}
        return {"tag_name": tag, "published_at": at, "draft": draft, "prerelease": False,
                "assets": [{"name": names[name], "download_count": count} for name, count in counts.items()]}
    now = when("2026-12-27T12:00:00Z")
    found = [release("v0.0.1", None, draft=True, zip=9), release("v0.2.0", "2026-12-25T00:00:00Z", zip=13, dmg=11, feed=480, tools=2),
             release("v0.3.0", "2026-12-27T00:00:00Z", zip=7, dmg=8, feed=60, tools=1), release("v0.1.0", "2026-12-24T23:00:00Z", zip=3, tools=1)]
    rows = windows(found, now)
    assert [(r["release"], r["hours"], r["feed_per_hour"]) for r in rows] == [("0.3.0", 12, 5), ("0.2.0", 48, 10), ("0.1.0", 1, 0)], rows
    guess = in_use(rows)
    assert (guess["window"], guess["copies_in_use"], guess["open_at_once"]) == ("0.2.0", 11, 2.5), guess
    assert in_use(rows[:1]) is None
    row = record(rows, now, {"stargazers_count": 9, "forks_count": 0}, None, {"uniques": 0, "count": 0}, {"uniques": 5, "count": 9})
    assert (row["all_zip"], row["zip"], row["visitors_14d"], row["tap_visitors_14d"]) == (23, 7, "", 0), row
    assert "not to be read" in table(rows, row) and "clone" not in table(rows, row).lower()
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder).resolve() / "reach.csv"
        keep(path, row)
        keep(path, row)
        assert len(path.read_text().splitlines()) == 3
        for refused, change in ((path, {"other": 1}), (Path(__file__).resolve().with_name("reach.csv"), row), (path.parent / "no" / "reach.csv", row)):
            try:
                keep(refused, change)
            except SystemExit:
                continue
            raise AssertionError(f"{refused} was written to")
    print("ok")


if __name__ == "__main__":
    main()
