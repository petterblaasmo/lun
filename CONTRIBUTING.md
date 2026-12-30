# Contributing to Lun

Thank you for looking. Lun is small on purpose, and most of the work is in keeping it that way.

## Reporting a bug or an idea

Open an [issue](https://github.com/petterblaasmo/lun/issues/new/choose). For a bug, say what you did, what you expected and what happened, with the version from Lun › About. Send Feedback in the app opens a draft with the version already filled in. Without a GitHub account, it writes an email to hello@lunbrowser.com instead.

For a page that is slow, Help › Report a Slow Page… measures it for ten seconds and writes the report, for you to read first.

A question (how to do something, or whether Lun can) goes in [Discussions](https://github.com/petterblaasmo/lun/discussions/categories/q-a) instead.

Security problems go through [SECURITY.md](SECURITY.md), not an issue.

How issues are sorted into releases is in [docs/RELEASES.md](docs/RELEASES.md).

Lun began from the browser Search. What is still kept in step with it, and how its releases are read, is in [UPSTREAM.md](UPSTREAM.md).

Everyone here keeps to the [code of conduct](CODE_OF_CONDUCT.md).

## Building and running

macOS 14 or later, and Xcode with Swift 6.

| | |
|---|---|
| `swift build` | Debug build |
| `./build.sh` | A double-clickable app in `build/` |
| `./fresh.sh` | Opens the app in a test world, apart from your own data |
| `./dev.sh` | Lun Dev, in a world of its own: built again and reopened every time you save |
| `swift test --filter "SearchTests\.Name"` | One test class |

A build of your own is signed ad hoc: passkeys and iCloud sync need Apple's provisioning and stay off.

## Tests

- Unit tests are in `Tests/SearchTests`. The whole suite takes about fifteen minutes; run the classes near what you changed, and say which in the pull request.
- Scripts in `Tests/*.py` (probes) drive a hidden copy of the app through `./bench`: nothing appears on screen and your own data is not touched. Build first (`./build.sh debug`), then `python3 Tests/<name>.py`, or `scripts/probes.py <name> …` for several: one line each, what failed first, and a second try for one that did. `--all` runs every one, which takes hours; `--part 1/8` an eighth of them.
- The ones in `Tests/probes-nightly.txt` cover what a release must not break, and run on GitHub every night (`probes.yml`). `scripts/probes.py --night` runs them here, in about ten minutes.
- A new probe is one that runner can run: it needs no arguments, prints `ok` or `FAIL` for each check, ends with 1 if any failed, and has a world of its own (`split_view.use`). One that needs the internet, or measures time, goes in `Tests/probes-apart.txt`. One that fails and isn't fixed goes in `Tests/probes-failing.txt` with why and the date, and is deleted a week later if nobody has.
- A few tests are known to fail or to depend on the order they run in; they are listed in [issue 98](https://github.com/petterblaasmo/lun/issues/98). A pull request need not fix them, and should not add to them.
- `./bench` is in dev builds only. The app people download has none of it: what the app itself calls of it is in `Sources/Search/BenchShared.swift`, and `Tests/ship_smoke.py` tries a build made as a release is.

## Pull requests

- One change per pull request, on a branch of its own, from `main`.
- Small commits, in the form `feat:`, `fix:`, `refactor:`, `docs:`, `test:` or `chore:`, saying what changed and why.
- If something visible changes, add a picture, before and after, light and dark.
- Say how you checked it. "Not tried by hand" is a fine thing to say when it is true.
- A draft gets a quick run on GitHub: it is built, and the test classes nearest the change run ("Quick tests"). Marking it ready runs every class ("Unit tests").

## How the code wants to be written

- Colours, sizes, corners, shadows and motion come from `Sources/Search/Design.swift`: `Palette`, `Metrics`, `Radius`, `Elevation` (`.elevated`), `Motion`. No animation is written outside `Motion`, no shadow outside the elevations, and tests hold both.
- A button gives under a press (`Gives`) and answers the pointer (`.hovers`). Text is 12 points or more.
- A setting has to earn its place. Settings is 43 rows, which is as many as its test allows; a new behaviour is first a decision, and a switch only if people really differ. Switches that were retired are in `RetiredSettings.swift`.
- Comments say why, not what.

## Licence

By contributing you agree that your contribution is under the [MIT licence](LICENSE), as the rest of Lun is.
