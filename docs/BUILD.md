# How Lun is built

A signature says who made an app, not what is in it. This page says what a release is made from, how to check the one you downloaded, and how to build the same code and compare.

## What a release is made from

`release.sh` makes a release on the maintainer's Mac, from one commit on `main` (a beta's can be on any branch). The release's tag is on that commit, and it refuses to run with changes that aren't committed. From 0.6.15 the foot of each release's notes has the commit, the Xcode and Swift it was built with, and the SHA-256 of every file.

`build.sh` does the work, for Apple silicon and, in the releases that have a new Intel build, once more for Intel:

1. Swift's package manager builds the app, `lun` (what a coding agent runs) and the Dock icon's plug-in, for size (`-Osize`). There are no packages from elsewhere. What others wrote and Lun carries is in `Autoconsent/`, `Mermaid/` and [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md).
2. The names are taken out of the binaries. From 0.6.15 they are beside the release, in the `dSYM` ZIPs.
3. The app is signed with a Developer ID (team `VQL4SPXAL3`), and Apple notarises the disk image and the ZIP.
4. The updater's feed, `appcast.json`, gets the ZIP's and the disk image's SHA-256, and is signed with the same Developer ID. Lun installs an update only when the feed's signature, the ZIP's hash and the new app's signature all hold.

## Check a download

The file is the one in the release: this has to match the hash in the release's notes, and the one GitHub shows beside the file.

```sh
shasum -a 256 ~/Downloads/Lun.dmg
```

It is from Lun's maker, and Apple has looked it over. Both answer `accepted` and `source=Notarized Developer ID`:

```sh
spctl --assess --type open --context context:primary-signature --verbose=2 ~/Downloads/Lun.dmg
spctl --assess --verbose=2 /Applications/Lun.app
```

Nothing in it has changed since, and the team is `VQL4SPXAL3`:

```sh
codesign --verify --strict --deep --verbose=1 /Applications/Lun.app
codesign -dv --verbose=4 /Applications/Lun.app
```

The updater's feed is signed too, and names the same hash as `Lun.zip` has. Its identifier is `com.lunbrowser.lun.appcast`:

```sh
ditto -x -k appcast.json.zip feed
codesign -dv --verbose=4 feed/appcast.json
plutil -extract sha256 raw feed/appcast.json
shasum -a 256 Lun.zip
```

## Build it yourself and compare

With the Xcode the release's notes name, at `/Applications/Xcode.app`. Another version makes other code.

```sh
git clone https://github.com/petterblaasmo/lun && cd lun
git checkout v0.6.15
SEARCH_BENCH=0 ./build.sh
python3 scripts/compare_builds.py /Applications/Lun.app build/Lun.app
```

`SEARCH_BENCH=0` leaves out what only Lun's own tests use, which a dev build otherwise has and a release never does.

`compare_builds.py` compares every section of the three executables, what they load, the addresses the system fills in, and every other file. It says what differs and why, and that the two are the same code only when nothing else does. The two are never the same files. Yours is not signed by Lun's maker, has a build number of its own, and is a dev build: a yellow icon, a name and an identifier of its own, and no claim on links.

The **Same code** workflow does the same on one of GitHub's Macs: started by hand with a release's tag, it writes the answer in the run's summary.

## What has been compared

0.6.14 for Apple silicon, on 27 December 2026: the released app against a build of the same commit in another folder on the maintainer's Mac, both with Xcode 27.3 (27C47).

- The app: 40 of 42 sections equal, byte for byte, with all 14,984,160 bytes of its code among them. The other two are stubs, short jumps to functions in macOS. The linker had made two slots for one function, `objc_msgSend`, and the two builds read different ones. Both slots hold the same function, so the app does the same thing.
- `lun` and the Dock icon's plug-in: every section equal, byte for byte.
- The other files: equal, but for the signature, Apple's permission, the build number and what makes a dev build one.

What that doesn't show: both were built on the same Mac, the Intel build and Developer Tools haven't been compared, and the workflow hasn't been run yet.
