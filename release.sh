#!/bin/bash
# Makes a release and puts it on GitHub as a draft, for a person to publish.
#
#   ./release.sh            the version in VERSION, as a draft release
#   ./release.sh --try      the same files, unnotarised, and nothing uploaded
#
# What it does:
#   1. ./build.sh release ship, twice: for Apple silicon, then for Intel
#      (SEARCH_ARCH=x86_64). Each time the app signed with the Developer ID,
#      the disk image and the ZIP notarised, and the feed written and signed,
#      naming this release's own files.
#   2. gh release create v<version> --draft, with both builds' files.
#      Apple silicon: Lun.dmg for people; Lun.zip, appcast.json and
#      appcast.json.zip for the updater. Intel: Lun-Intel.dmg, Lun-Intel.zip,
#      appcast-intel.json and appcast-intel.json.zip. And the developer tools
#      packages each feed offers, named for their chip, and each chip's crash
#      symbols, Lun-<version>-dSYM-<chip>.zip.
#
# A release is both builds or neither: nothing is uploaded until both are
# made, so a failure in the second leaves GitHub as it was.
#
# A draft is seen by nobody and changes nothing: the updater reads the
# newest *published* release (Updater.feed), so publishing the draft on
# GitHub is the moment everyone's Lun is offered it. Look the draft over,
# open the DMG on another Mac, then press Publish.
#
# Needs, once (see build.sh): a Developer ID Application certificate, and
#   xcrun notarytool store-credentials "search"
# and the GitHub CLI signed in: gh auth status.
#
# Run on Apple silicon, which builds both: Swift builds for Intel from
# there, and Rosetta can try the result.
set -euo pipefail

cd "$(dirname "$0")"
REPO="petterblaasmo/lun"
VERSION="$(tr -d '[:space:]' < VERSION)"
TAG="v$VERSION"
STEP="ship"
[ "${1:-}" = "--try" ] && STEP="dmg"

[ "$(uname -m)" = "arm64" ] || { echo "release.sh builds both releases from an Apple silicon Mac; run it on one" >&2; exit 1; }
if [ "$STEP" = "ship" ]; then
  [ -z "$(git status --porcelain)" ] || { echo "uncommitted changes: a release is what is committed" >&2; exit 1; }
  [ "$(git rev-parse --abbrev-ref HEAD)" = "main" ] || { echo "a release is cut from main" >&2; exit 1; }
  gh release view "$TAG" -R "$REPO" >/dev/null 2>&1 && { echo "$TAG is already a release: raise VERSION first" >&2; exit 1; }
fi

# Apple's provisioning profile (issue 130). Without it the release still
# works, with three things off; said here in full, rather than build.sh
# stopping halfway with one line.
if [ "$STEP" = "ship" ] && [ ! -f "Search.provisionprofile" ]; then
  if [ -z "${SEARCH_ALLOW_NO_PASSKEYS:-}" ]; then
    cat >&2 <<'SAY'
There is no Search.provisionprofile here, so this release would ship with
passkeys, Sync with iCloud and the protected keychain (a proxy's password,
"Always allow" for a coding agent) turned off. Saved passwords still work.

Either put the profile beside build.sh (it is git-ignored; how to get one
is in issue 130), or release without those three:

  SEARCH_ALLOW_NO_PASSKEYS=1 ./release.sh
SAY
    exit 1
  fi
  echo "release: no provisioning profile; passkeys, Sync with iCloud and the protected keychain are off in this one"
fi

# The feed names this release's own files, which never move; the feed
# itself is read from the newest release.
export SEARCH_DOWNLOAD_URL="https://github.com/$REPO/releases/download/$TAG"
# The developer tools packages beside them: a release has no folders.
export SEARCH_DEVTOOLS_URL="$SEARCH_DOWNLOAD_URL"
# One build number for both, so a release is the same build on either chip.
export SEARCH_BUILD="$(date +%Y%m%d%H%M)"
./build.sh release "$STEP"
SEARCH_ARCH=x86_64 ./build.sh release "$STEP"

# The UUID a binary and its dSYM share, or nothing.
uuid() { dwarfdump --uuid "$1" 2>/dev/null | awk '{ print $2 }'; }

# What each build left, looked over and added to what is uploaded: its chip,
# its folder, and what its files and its feed are called (build.sh).
FILES=()
gather() {
  local CHIP="$1" OUT="$2" PACK="$3" FEED="$4" BUNDLE BINARY ID
  # Each app carries its Dock tile plug-in, built for its own chip and signed
  # inside it: the Dock on an Intel Mac loads only an Intel plug-in.
  local TILE="$OUT/Lun.app/Contents/PlugIns/LunDockTile.docktileplugin"
  [ "$(lipo -archs "$TILE/Contents/MacOS/LunDockTile")" = "$CHIP" ] || { echo "$TILE is not a $CHIP plug-in" >&2; exit 1; }
  codesign --verify --strict "$TILE" || { echo "$TILE is not signed" >&2; exit 1; }

  # The names a crash report's addresses stand for. What people run is
  # stripped, so these are the only copy, and the next build deletes them.
  # The app's and the developer tools packages' in one ZIP, named for the
  # version and the chip (docs/RELEASES.md says how to read a report).
  local SYMBOLS="build/symbols/Lun-$VERSION-dSYM-$CHIP"
  rm -rf "$SYMBOLS" "$SYMBOLS.zip"
  mkdir -p "$SYMBOLS"
  for BUNDLE in "$OUT/Lun.app" "$OUT"/devtools/*.bundle; do
    BINARY="$(basename "${BUNDLE%.*}")"
    ID="$(uuid "$BUNDLE/Contents/MacOS/$BINARY" || true)"
    { [ -n "$ID" ] && [ "$ID" = "$(uuid "$BUNDLE.dSYM")" ]; } || { echo "$BUNDLE.dSYM is missing, or another build's" >&2; exit 1; }
    ditto "$BUNDLE.dSYM" "$SYMBOLS/$(basename "$BUNDLE").dSYM"
    # Only dsymutil reads these, to join two dSYMs.
    rm -rf "$SYMBOLS/$(basename "$BUNDLE").dSYM/Contents/Resources/Relocations"
  done
  # Every source file is in there by its full path. The home folder's name is
  # blanked, at the same length: the rest is found by counting bytes.
  find "$SYMBOLS" -type f -exec perl -pi -e 's/\Q$ENV{HOME}\E/"\/" . "_" x (length($ENV{HOME}) - 1)/ge' {} +
  ditto -c -k --norsrc --noextattr --noacl --keepParent "$SYMBOLS" "$SYMBOLS.zip"
  rm -rf "$SYMBOLS"

  FILES+=("$OUT/$PACK.dmg" "$OUT/$PACK.zip" "$OUT/$FEED" "$OUT/$FEED.zip" "$OUT"/devtools/*.zip "$SYMBOLS.zip")
}
gather arm64 build Lun appcast.json
gather x86_64 build/intel Lun-Intel appcast-intel.json

for FILE in "${FILES[@]}"; do
  [ -f "$FILE" ] || { echo "$FILE is missing" >&2; exit 1; }
done
# A release has no folders: two files of one name would be one file there.
SAME="$(printf '%s\n' "${FILES[@]##*/}" | sort | uniq -d)"
[ -z "$SAME" ] || { echo "two files to upload share a name: $SAME" >&2; exit 1; }

if [ "$STEP" = "dmg" ]; then
  echo "tried: ${FILES[*]} — unnotarised, nothing uploaded"
  exit 0
fi

# What is new, for the release's page: this version's part of the changelog.
NOTES="$(awk -v v="## $VERSION" '$0 == v { on = 1; next } on && /^## / { exit } on' CHANGELOG.md)"
# Pinned to the commit it was built from: a draft has no tag until it is
# published, and "main" by then may be newer than what is in it.
gh release create "$TAG" -R "$REPO" --draft --target "$(git rev-parse HEAD)" --title "Lun $VERSION" \
  --notes "${NOTES:-Lun $VERSION}" "${FILES[@]}"
echo "drafted: $TAG on GitHub — open the DMG on another Mac, then publish the draft"
