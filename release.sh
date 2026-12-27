#!/bin/bash
# Makes a release and puts it on GitHub as a draft, for a person to publish.
#
#   ./release.sh            the version in VERSION, as a draft release
#   ./release.sh --beta     a beta of it, as a draft pre-release
#   ./release.sh --try      the same files, unnotarised, and nothing uploaded
#                           (with --beta, a beta's)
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
# A beta is made the same way, from any branch whose commit is on GitHub,
# and drafted as a pre-release: GitHub never calls one the latest, so the
# site, Homebrew and every Lun that wasn't asked to take betas pass it by.
# Its files have names of their own (Lun-Beta.dmg, appcast-beta.json; see
# build.sh). It is named for the release it leads to, VERSION's or the one
# after when that is out already, and numbered: v0.6.15-beta.1, then 2. A
# Lun that takes betas goes by the build number, so it gets the next beta
# and then the release. docs/RELEASES.md says how to join.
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
COMMIT="$(git rev-parse HEAD)"
STEP="ship"
BETA=""
for ARG in "$@"; do
  case "$ARG" in
    --try) STEP="dmg" ;;
    --beta) BETA=1 ;;
    *) echo "release.sh takes --beta and --try, not “${ARG}”" >&2; exit 1 ;;
  esac
done

[ "$(uname -m)" = "arm64" ] || { echo "release.sh builds both releases from an Apple silicon Mac; run it on one" >&2; exit 1; }
if [ -n "$BETA" ]; then
  # The release it leads to: VERSION's, or the one after the newest that is
  # out when VERSION hasn't been raised past that yet.
  NEWEST="$(gh api "repos/$REPO/releases/latest" --jq .tag_name)" || { echo "couldn't ask GitHub for the newest release" >&2; exit 1; }
  NEWEST="${NEWEST#v}"
  if [ "$(printf '%s\n' "$VERSION" "$NEWEST" | sort -V | tail -1)" = "$NEWEST" ]; then
    VERSION="${NEWEST%.*}.$((${NEWEST##*.} + 1))"
  fi
  # One more than the last, drafts counted, and tags whose release was
  # deleted: GitHub would hang this one on such a tag, at its old commit.
  LAST="$({ gh api --paginate "repos/$REPO/releases?per_page=100" --jq '.[].tag_name' \
    && gh api "repos/$REPO/git/matching-refs/tags/v$VERSION-beta." --jq '.[].ref'; } \
    | sed -n "s|^.*v$VERSION-beta\.\([0-9][0-9]*\)\$|\1|p" | sort -n | tail -1)" \
    || { echo "couldn't ask GitHub which betas there are" >&2; exit 1; }
  VERSION="$VERSION-beta.$((${LAST:-0} + 1))"
fi
TAG="v$VERSION"
if [ "$STEP" = "ship" ]; then
  [ -z "$(git status --porcelain)" ] || { echo "uncommitted changes: a release is what is committed" >&2; exit 1; }
  [ -n "$BETA" ] || [ "$(git rev-parse --abbrev-ref HEAD)" = "main" ] || { echo "a release is cut from main; a beta (--beta) from any branch" >&2; exit 1; }
  gh release view "$TAG" -R "$REPO" >/dev/null 2>&1 && { echo "$TAG is already a release: raise VERSION first" >&2; exit 1; }
  # The draft is pinned to this commit, so GitHub has to have it. Asked now,
  # not once both are built.
  gh api "repos/$REPO/commits/$COMMIT" >/dev/null 2>&1 || { echo "GitHub doesn't have ${COMMIT:0:9}: push it first" >&2; exit 1; }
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

# What it is built with, for the foot of the release's page: another Xcode
# makes other code (docs/BUILD.md).
XCODE="$(xcodebuild -version | paste -sd ' ' -)"
SWIFT="$(swift --version 2>/dev/null | sed -n 's/.*\(Apple Swift version [^ ]* ([^)]*)\).*/\1/p')"
[ -n "$SWIFT" ] || { echo "swift --version doesn't say which Swift this is" >&2; exit 1; }

# The feed names this release's own files, which never move; the feed
# itself is read from the newest release.
export SEARCH_DOWNLOAD_URL="https://github.com/$REPO/releases/download/$TAG"
# The developer tools packages beside them: a release has no folders.
export SEARCH_DEVTOOLS_URL="$SEARCH_DOWNLOAD_URL"
# A beta's version, which gives its files and its feed names of their own.
if [ -n "$BETA" ]; then export SEARCH_BETA="$VERSION"; else unset SEARCH_BETA; fi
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
gather arm64 build "Lun${BETA:+-Beta}" "appcast${BETA:+-beta}.json"
gather x86_64 build/intel "Lun${BETA:+-Beta}-Intel" "appcast${BETA:+-beta}-intel.json"

for FILE in "${FILES[@]}"; do
  [ -f "$FILE" ] || { echo "$FILE is missing" >&2; exit 1; }
done
# A release has no folders: two files of one name would be one file there.
SAME="$(printf '%s\n' "${FILES[@]##*/}" | sort | uniq -d)"
[ -z "$SAME" ] || { echo "two files to upload share a name: $SAME" >&2; exit 1; }

# The release's page. What is new, from this version's part of the changelog
# (for a beta, the part of the release it leads to, once that is written),
# and at its foot what it was made from, so that anyone can hold a download
# against it.
PAGE="build/release-notes.md"
NOTES="$(awk -v v="## ${VERSION%-beta.*}" '$0 == v { on = 1; next } on && /^## / { exit } on' CHANGELOG.md)"
{
  printf '%s\n' "${NOTES:-Lun $VERSION}"
  printf '\n---\n\nBuilt from %s with %s and %s. [How Lun is built, and how to check a download](https://github.com/%s/blob/main/docs/BUILD.md)\n' \
    "$COMMIT" "$XCODE" "$SWIFT" "$REPO"
  printf '\n<details><summary>SHA-256 of each file</summary>\n\n```\n'
  for FILE in "${FILES[@]}"; do printf '%s  %s\n' "$(shasum -a 256 "$FILE" | cut -d' ' -f1)" "${FILE##*/}"; done
  printf '```\n\n</details>\n'
} > "$PAGE"

if [ "$STEP" = "dmg" ]; then
  echo "tried: ${FILES[*]} — unnotarised, nothing uploaded; the page would say what is in $PAGE"
  exit 0
fi

# A beta is never the latest release, whatever its version and its date.
KIND=(--draft)
[ -z "$BETA" ] || KIND+=(--prerelease --latest=false)
# Pinned to the commit it was built from: a draft has no tag until it is
# published, and "main" by then may be newer than what is in it.
gh release create "$TAG" -R "$REPO" "${KIND[@]}" --target "$COMMIT" --title "Lun $VERSION" \
  --notes-file "$PAGE" "${FILES[@]}"
if [ -n "$BETA" ]; then
  echo "drafted: $TAG on GitHub, a pre-release — publish the draft, and whoever takes betas gets it"
else
  echo "drafted: $TAG on GitHub — open the DMG on another Mac, then publish the draft"
fi
