# Issues and releases

Every open issue has a kind, an area and a release. A new one comes in with `triage` and loses it once it has all three.

## Kind

- `bug`: something that works in Safari, or worked before, and doesn't in Lun.
- `enhancement` or `idea`: something Lun could do. `idea` is one still being weighed; `enhancement` is one Lun means to do.

## Area

One or more of `sites`, `tabs`, `extensions`, `passwords`, `performance`, `security`, `settings`, `interaction`, `design`, `animation`, `polish`, `accessibility`.

## Release

A release is a milestone, named for its version, with a one-line theme. Each takes a handful of issues that go together, so it can ship in a day or two:

- The lowest open version holds the pull requests in review.
- The next ones are bugs first: sites that break, then passwords and extensions.
- Features go in the minor version after, grouped by theme (tabs and spaces, history and pages).
- `Later` holds what is worth doing but too big for now, or waiting on WebKit.

`./release.sh` cuts a release from `main`, and stops unless main's last full test run passed: the nightly's, or one started with `gh workflow run ci.yml --ref main`, not more than three days old. `python3 scripts/ci/nightly.py` says how it went and what failed.

When a release ships, close its milestone. Move anything left to the next one rather than leaving it behind.

## Closing

An issue is closed, with a line saying why, when:

- Lun doesn't have the bug: an upstream copy of something Lun never took, or a setting Lun doesn't have. Name the commit or the file.
- There is too little to act on: no site, no steps, nothing to compare with Safari. A copied issue's reporter can't answer here, so it isn't kept waiting for one.
- It's a setting Lun has chosen not to have (`RetiredSettings.swift`).
- It's done in Lun already: say where.

`scripts/upstream_issues.py` copies issues opened upstream into Lun and labels each one `triage`; a closed copy is never copied again.
