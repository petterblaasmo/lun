#!/usr/bin/env python3
"""Gives every checked-in file the same modification time on every checkout.

    scripts/ci/mtimes.py

A fresh checkout stamps every file with now, and the compiler takes a file
whose time changed for a changed file: with last run's .build put back
(ci.yml), it compiled everything again all the same. Here each file's time
is made from its contents (git's hash of them), so a file that didn't
change has the time it had last run and only what changed is compiled.
The times are all in the past, between 2001 and 2017.
"""

import os
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def main() -> None:
    listing = subprocess.run(["git", "ls-files", "-s", "-z"], cwd=ROOT, capture_output=True, check=True).stdout
    stamped = 0
    for entry in listing.split(b"\0"):
        if not entry:
            continue
        meta, _, path = entry.partition(b"\t")
        sha = meta.split()[1].decode()
        when = 1_000_000_000 + int(sha[:8], 16) % 500_000_000
        file = ROOT / os.fsdecode(path)
        if file.is_file() and not file.is_symlink():
            os.utime(file, (when, when))
            stamped += 1
    print(f"{stamped} files stamped")


if __name__ == "__main__":
    main()
