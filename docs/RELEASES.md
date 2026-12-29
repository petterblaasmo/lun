# Issues and releases

Every open issue has a kind, an area and a release. A new one comes in with `triage` and loses it once it has all three.

## Kind

- `bug`: something that works in Safari, or worked before, and doesn't in Lun.
- `enhancement` or `idea`: something Lun could do. `idea` is one still being weighed; `enhancement` is one Lun means to do.

## Area

One or more of `sites`, `tabs`, `extensions`, `passwords`, `performance`, `security`, `settings`, `interaction`, `design`, `animation`, `polish`, `accessibility`.

## Release

A release is a milestone, named for its version, with a one-line theme. Each takes a handful of issues that go together:

- The lowest open version holds the pull requests in review.
- The next ones are bugs first: sites that break, then passwords and extensions.
- Features go in the minor version after, grouped by theme (tabs and spaces, history and pages).
- `Later` holds what is worth doing but too big for now, or waiting on WebKit.

`./release.sh` cuts a release from `main`, and stops unless main's last full test run passed: the nightly's, or one started with `gh workflow run ci.yml --ref main`, not more than three days old. The same goes for the night's probes (`probes.yml`). `python3 scripts/ci/nightly.py` says how it went and what failed.

When a release ships, close its milestone. Move anything left to the next one rather than leaving it behind.

## Closing

An issue is closed, with a line saying why, when:

- Lun doesn't have the bug: it is in something of Search's that Lun never took, or behind a setting Lun doesn't have. Name the commit or the file.
- There is too little to act on: no site, no steps, nothing to compare with Safari.
- It's a setting Lun has chosen not to have (`RetiredSettings.swift`).
- It's done in Lun already: say where.

Issues opened on upstream Search are not copied here. What a release of Search changed is read once, as one tick list ([UPSTREAM.md](../UPSTREAM.md)).

## A beta

`./release.sh --beta` makes a beta the way a release is made, from any branch whose commit is on GitHub, and drafts it as a pre-release. It is named for the release it leads to and numbered: `v0.6.15-beta.1`. Nobody is offered it until the draft is published, with "Set as a pre-release" left ticked. `./release.sh --beta --try` makes the same files, unnotarised, and uploads nothing.

Only a Lun that was told to take betas looks for them:

```sh
defaults write com.lunbrowser.lun update.beta -bool true
```

Choose Check for Updates… in the Lun menu, or wait for Lun to look by itself. From then on it takes the newer of the newest beta and the newest release, so a beta is followed by the next one and then by the release. Everyone else, the site and Homebrew go by GitHub's latest release, which a pre-release never is. What's New opens for the release, not for its betas.

To leave:

```sh
defaults delete com.lunbrowser.lun update.beta
```

Lun stays on the beta it has until a newer release is out.

## The Intel build

`./release.sh` builds for Intel in a minor version (0.7.0), and in any other when it is asked: `./release.sh --intel`. Ask for one when a fix can't wait for Intel Macs, or when somebody with one says so.

A release without an Intel build carries the last one's disk image and feed on, as they were made and signed. An Intel Lun goes by the feed in the newest release, and the README, the site and Homebrew by the disk image there, so all of them go on working: an Intel Lun is told it is up to date until there is a newer Intel build. Its page on GitHub says which version the Intel download is.

## Reading a crash report

The app people run has no names in it, only addresses. From 0.7.0 each release has the names beside it, one ZIP for each chip it was built for: `Lun-0.7.0-dSYM-arm64.zip` for Apple silicon, `Lun-0.7.0-dSYM-x86_64.zip` for Intel. Unzip the one for the report's version and chip, and ask:

```sh
atos -o Lun-0.7.0-dSYM-arm64/Lun.app.dSYM/Contents/Resources/DWARF/Search -arch arm64 -l 0x1004c0000 0x1012c5bc8
```

`-l` is the address Lun was loaded at in the report, and after it come the addresses to name, as many as there are. For offsets into Lun rather than addresses, `-offset` takes the place of `-l` and its address. The names are the right ones when `dwarfdump --uuid Lun-0.7.0-dSYM-arm64/Lun.app.dSYM` says the report's UUID for Lun. A crash in Developer Tools is read the same way from `DevToolsFull.bundle.dSYM` in the same ZIP.
