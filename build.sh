#!/bin/bash
# Assembles a double-clickable .app around the SwiftPM binary — and, when
# asked, the disk image people install it from and the ZIP the updater
# fetches.
#
#   ./build.sh                 debug-free release build, ad-hoc signed: runs
#                              here, as a dev build: an app of its own to
#                              macOS, with a yellow icon, named for the
#                              branch (Lun-split-view from
#                              claude/split-view-4a6927)
#   SEARCH_FEATURE=name ./build.sh
#                              the same, named Lun-name
#   SEARCH_BENCH=0 ./build.sh  the same without the bench, as the app people
#                              download is: for Tests/ship_smoke.py
#   ./build.sh release dmg     + build/Lun.dmg, build/Lun.zip and
#                                build/appcast.json, signed with Developer ID
#                                if there is one in the keychain
#   ./build.sh release ship    + both notarised, the DMG stapled
#
#   SEARCH_ARCH=x86_64 ./build.sh release ship
#                              the same for Intel Macs, into build/intel/,
#                              as Lun-Intel.dmg, Lun-Intel.zip and
#                              appcast-intel.json
#
# Same shape as the one next door: SwiftPM builds the executable, and a macOS
# app bundle is just a folder with a plist and the binary in the right place.
#
# The three files keep the same names from release to release, so the
# updater reads one address forever. ./release.sh puts them in a release on
# GitHub, as a draft.
#
# Two builds, each for one kind of Mac: Apple Silicon, in build/, and Intel,
# in build/intel/, with an appcast of its own. A single universal app would
# have weighed twice as much for everyone (10.9 MB of binary instead of
# 5.4). Both go in the one release on GitHub, which has no folders, so the
# Intel files are named apart (Lun-Intel, appcast-intel.json; the developer
# tools packages carry their chip already) and the Apple Silicon ones keep
# the names every build up to 0.1.3 reads. The app's updater reads the feed
# for the chip it was built for (Updater.feed), and the two feeds are signed
# under different identifiers, so neither build takes the other's.
# SEARCH_ARCH picks the chip; without it, the Mac's own.
#
# "dmg" lays the disk image's window out with dmgbuild, installed into .build
# on first use (Python 3 and a network, once).
#
# What "ship" needs, once:
#   - a Developer ID Application certificate in the login keychain
#     (SEARCH_SIGN_IDENTITY names it; otherwise the first one found is used)
#   - a notarytool profile: xcrun notarytool store-credentials "search"
#     (SEARCH_NOTARY_PROFILE names it; default "search")
#   - SEARCH_DOWNLOAD_URL, the https folder the three files are served from,
#     for the appcast. No default: release.sh sets it to the release's own
#     folder on GitHub, where Updater.feed looks.
#
# NOTES.md, next to this script, is what's new: newest release first, one
# paragraph each. The first paragraph goes into the appcast, and from there
# under the version line in Settings.
set -euo pipefail

cd "$(dirname "$0")"
CONFIG="${1:-release}"
STEP="${2:-app}"
ARCH="${SEARCH_ARCH:-$(uname -m)}"
case "$ARCH" in
  arm64) OUT="build"; PACK="Lun"; FEED="appcast.json"; FEEDID="com.lunbrowser.lun.appcast" ;;
  x86_64) OUT="build/intel"; PACK="Lun-Intel"; FEED="appcast-intel.json"; FEEDID="com.lunbrowser.lun.appcast.intel" ;;
  *) echo "SEARCH_ARCH is arm64 or x86_64, not “$ARCH”" >&2; exit 1 ;;
esac
# A beta (./release.sh --beta): SEARCH_BETA is its version, 0.6.15-beta.2.
# The same app made the same way, but no file of it has a release's name, and
# its feed is signed under an identifier of its own, so neither feed can be
# handed out as the other (Updater.feedName, feedIdentifier). The version
# says beta so that What's New, which opens once for each version it has an
# entry for, waits for the release.
BETA="${SEARCH_BETA:-}"
if [ -n "$BETA" ]; then
  [[ "$BETA" =~ ^[0-9]+\.[0-9]+\.[0-9]+-beta\.[0-9]+$ ]] || { echo "SEARCH_BETA is a version like 0.6.15-beta.2, not “$BETA”" >&2; exit 1; }
  [ "$STEP" = "app" ] && { echo "SEARCH_BETA is only for what goes in a DMG" >&2; exit 1; }
  case "$ARCH" in
    arm64) PACK="Lun-Beta"; FEED="appcast-beta.json"; FEEDID="com.lunbrowser.lun.appcast.beta" ;;
    x86_64) PACK="Lun-Beta-Intel"; FEED="appcast-beta-intel.json"; FEEDID="com.lunbrowser.lun.appcast.beta.intel" ;;
  esac
fi
APP="$OUT/Lun.app"
# SEARCH_APP puts the app somewhere else: ./dev.sh keeps its copy in
# build/dev/, so build/Lun.app, which the tests and fresh.sh open, stays put.
# Only for a plain app, never for what goes in a DMG.
if [ -n "${SEARCH_APP:-}" ]; then
  [ "$STEP" != "app" ] && { echo "SEARCH_APP is only for a plain app, not “$STEP”" >&2; exit 1; }
  APP="$SEARCH_APP"
fi
NAME="Lun"
# Every build but what goes in a DMG or a ZIP is a dev build: on a yellow
# plate and named for the feature it's built from, "Lun-split-view" in the
# menu bar, the Dock and ⌘Tab, so it's never taken for the installed app
# beside it, or for the dev build from another worktree. And an app of its
# own to macOS: an identifier of its own and no claim on links or files.
# Under Lun's own identifier every copy built here was the browser to
# Launch Services, which keeps each one it has seen opened: 278 of them on
# one Mac (11 Dec 2026), and a link clicked in Mail went to whichever was
# running, a hidden test run included, and was lost there. It keeps
# nothing of the real app's either: opened by hand it is in a world of its
# own (Store.devBuild). The folder stays build/Lun.app, which fresh.sh and
# the tests open. Lun's own identifier is only for a release's build.
case "${SEARCH_DEV:-}" in
  0|1) DEV="$SEARCH_DEV" ;;
  "") [ "$STEP" = "app" ] && DEV=1 || DEV=0 ;;
  *) echo "SEARCH_DEV is 0 or 1, not “$SEARCH_DEV”" >&2; exit 1 ;;
esac
[ "$STEP" != "app" ] && [ "$DEV" = 1 ] && { echo "a dev build doesn't go in a DMG" >&2; exit 1; }
[ "$STEP" = "app" ] && [ "$DEV" = 0 ] && {
  echo "only what goes in a DMG has Lun's own identifier (./build.sh release dmg): a copy with it takes the links meant for the Lun in Applications" >&2
  exit 1
}
# The bench (Sources/Search/Bench.swift), which lets a script press any key and
# read any page: in every dev build, and never in what goes in a DMG or a ZIP.
# A debug build has it from Package.swift, so one of those is never packed;
# this is what puts it in a dev build made as a release is. SEARCH_BENCH=0
# leaves it out there: a release's own code, in an app that may be opened here.
BENCH="${SEARCH_BENCH:-$DEV}"
case "$BENCH" in 0|1) ;; *) echo "SEARCH_BENCH is 0 or 1, not “${SEARCH_BENCH}”" >&2; exit 1 ;; esac
[ "$BENCH" = 1 ] && [ "$DEV" = 0 ] && { echo "the bench never goes in a DMG" >&2; exit 1; }
[ "$BENCH" = 0 ] && [ "$CONFIG" != "release" ] && [ "$STEP" != "devtools" ] && {
  echo "a debug build always has the bench: ./build.sh release${2:+ $2} for one without it" >&2
  exit 1
}
APPID="com.lunbrowser.lun"
[ "$DEV" = 1 ] && APPID="com.lunbrowser.lun.dev"
SHOWN="$NAME"
if [ "$DEV" = 1 ]; then
  # The feature: SEARCH_FEATURE, or the branch's last part, without the
  # six-character hash a worktree's name ends in (claude/split-view-4a6927
  # is split-view). A hash has a digit in it; a word like "decade" doesn't.
  FEATURE="${SEARCH_FEATURE:-$(git rev-parse --abbrev-ref HEAD 2>/dev/null || true)}"
  FEATURE="${FEATURE##*/}"
  if [[ "$FEATURE" =~ ^(.+)-([0-9a-f]{6})$ ]]; then
    STEM="${BASH_REMATCH[1]}" HASH="${BASH_REMATCH[2]}"
    [[ "$HASH" =~ [0-9] ]] && FEATURE="$STEM"
  fi
  # Only what's safe in a name and in InfoPlist.strings.
  FEATURE="$(printf '%s' "$FEATURE" | tr -cd 'A-Za-z0-9._-')"
  case "$FEATURE" in
    ""|HEAD) SHOWN="$NAME Dev" ;;   # no branch to name it for
    *) SHOWN="$NAME-$FEATURE" ;;
  esac
fi
VERSION="$(tr -d '[:space:]' < VERSION)"
[ -n "$BETA" ] && VERSION="$BETA"
# A build number that only ever goes up, so the updater can tell newer from
# older without parsing version strings. SEARCH_BUILD hands one in:
# release.sh's, so a release's two builds carry the same number.
BUILD="${SEARCH_BUILD:-$(date +%Y%m%d%H%M)}"
[[ "$BUILD" =~ ^[0-9]{12}$ ]] || { echo "SEARCH_BUILD is twelve digits, as date +%Y%m%d%H%M gives, not “$BUILD”" >&2; exit 1; }
# The oldest macOS this runs on — in the plist, and in the appcast so an
# older Mac is not handed a build it can't open.
MINIMUM="14.0"

# -Osize for a release: 14% less binary (5.39 → 4.65 MB) at the same speed —
# launch 337 against 338 ms, a scroll frame 0.26 against 0.25 ms, a key typed
# 0.41 ms either way, measured interleaved on 1.0.4 (27 Sep 2026).
SWIFTFLAGS=(-c "$CONFIG" --arch "$ARCH")
[ "$CONFIG" = "release" ] && SWIFTFLAGS+=(-Xswiftc -Osize)
[ "$CONFIG" = "release" ] && [ "$BENCH" = 1 ] && SWIFTFLAGS+=(-Xswiftc -DBENCH)

# Developer tools packages (DevToolsPackages.swift): never in the app, each
# a bundle Search downloads when asked, built for this chip like the app
# and signed the same way (Developer ID with the hardened runtime, or
# ad-hoc), for its own identifier, which Search checks before every load.
# Each is a SwiftPM dynamic library product with a package.json beside its
# sources (what the feed says of it); this makes, under $OUT/devtools/,
# <Product>.bundle, its ZIP and <Product>.entry.json, the feed entry less
# its address (write_devtools adds that). `./build.sh release devtools`
# makes only these.
DEVTOOLS_PACKAGES=(DevToolsFull)
build_devtools() {
  local PRODUCT="$1"
  local META="Sources/$PRODUCT/package.json"
  local ID PVERSION API IDENT LIB DEST BUNDLE ZIP SIGNER
  ID="$(plutil -extract id raw -o - "$META")"
  PVERSION="$(plutil -extract version raw -o - "$META")"
  API="$(plutil -extract api raw -o - "$META")"
  IDENT="com.lunbrowser.lun.devtools.$ID"
  swift build "${SWIFTFLAGS[@]}" --product "$PRODUCT"
  LIB="$(swift build "${SWIFTFLAGS[@]}" --show-bin-path)/lib$PRODUCT.dylib"
  [ "$(lipo -archs "$LIB")" = "$ARCH" ] || { echo "$LIB is not a $ARCH library" >&2; exit 1; }
  DEST="$OUT/devtools"
  BUNDLE="$DEST/$PRODUCT.bundle"
  rm -rf "$BUNDLE" "$DEST/$PRODUCT"-*.zip "$DEST/$PRODUCT.entry.json"
  mkdir -p "$BUNDLE/Contents/MacOS" "$BUNDLE/Contents/Resources"
  cp "$LIB" "$BUNDLE/Contents/MacOS/$PRODUCT"
  if [ "$CONFIG" = "release" ]; then
    dsymutil "$LIB" -o "$DEST/$PRODUCT.bundle.dSYM" 2>/dev/null || true
    strip -x "$BUNDLE/Contents/MacOS/$PRODUCT"
  fi
  cp THIRD_PARTY_NOTICES.md "$BUNDLE/Contents/Resources/"
  cat > "$BUNDLE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>$IDENT</string>
  <key>CFBundleExecutable</key><string>$PRODUCT</string>
  <key>CFBundleName</key><string>$PRODUCT</string>
  <key>CFBundlePackageType</key><string>BNDL</string>
  <key>CFBundleShortVersionString</key><string>$(plutil -extract display raw -o - "$META")</string>
  <key>CFBundleVersion</key><string>$PVERSION</string>
  <key>LSMinimumSystemVersion</key><string>$MINIMUM</string>
  <key>NSPrincipalClass</key><string>$(plutil -extract principal raw -o - "$META" 2>/dev/null || echo SearchDevToolsFull)</string>
  <key>SearchDevToolsAPI</key><integer>$API</integer>
</dict>
</plist>
PLIST
  SIGNER="${SEARCH_SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null \
    | grep -o '"Developer ID Application: [^"]*(VQL4SPXAL3)"' | head -1 | tr -d '"' || true)}"
  # A release package is the Developer ID's or nothing: an ad-hoc one only
  # when asked for by name (SEARCH_SIGN_IDENTITY=-, for the tests), never
  # because no certificate was found. (A `release dmg` on a Mac without one
  # stays a local try, unsigned feed and all, as the app beside it.)
  if [ "$CONFIG" = "release" ] && [ "$STEP" != "dmg" ] && [ -z "$SIGNER" ]; then
    echo "no Developer ID Application certificate for $PRODUCT — SEARCH_SIGN_IDENTITY=- for an ad-hoc test package" >&2
    exit 1
  fi
  if [ -n "$SIGNER" ] && [ "$SIGNER" != "-" ]; then
    codesign --force --timestamp --options runtime --identifier "$IDENT" --sign "$SIGNER" "$BUNDLE"
  else
    codesign --force --identifier "$IDENT" --sign - "$BUNDLE"
  fi
  codesign --verify --strict "$BUNDLE"
  ZIP="$DEST/$PRODUCT-$ARCH-$PVERSION.zip"
  # No resource forks, attributes or ACLs: Search refuses a package with
  # any hidden entry, AppleDouble "._" files included.
  ditto -c -k --norsrc --noextattr --noacl --keepParent "$BUNDLE" "$ZIP"
  cp "$META" "$DEST/$PRODUCT.entry.json"
  plutil -remove principal "$DEST/$PRODUCT.entry.json" 2>/dev/null || true
  plutil -insert file -string "$(basename "$ZIP")" "$DEST/$PRODUCT.entry.json"
  plutil -insert sha256 -string "$(shasum -a 256 "$ZIP" | cut -d' ' -f1)" "$DEST/$PRODUCT.entry.json"
  plutil -insert size -integer "$(stat -f%z "$ZIP")" "$DEST/$PRODUCT.entry.json"
  plutil -insert binary -string "$(shasum -a 256 "$BUNDLE/Contents/MacOS/$PRODUCT" | cut -d' ' -f1)" "$DEST/$PRODUCT.entry.json"
  echo "devtools: $ZIP ($(stat -f%z "$ZIP") bytes)"
  BUILT_DEVTOOLS="$BUILT_DEVTOOLS $PRODUCT "
}
# The packages built by this run: the feed only ever names those, never an
# entry.json left in build/ by an earlier one.
BUILT_DEVTOOLS=""
if [ "$STEP" = "devtools" ]; then
  for PACKAGE in "${DEVTOOLS_PACKAGES[@]}"; do build_devtools "$PACKAGE"; done
  exit 0
fi

swift build "${SWIFTFLAGS[@]}" --product Search
BINARY="$(swift build "${SWIFTFLAGS[@]}" --show-bin-path)/Search"
[ "$(lipo -archs "$BINARY")" = "$ARCH" ] || { echo "$BINARY is not a $ARCH binary" >&2; exit 1; }
# `lun`, what a coding agent runs to use the app (Sources/LunAgent,
# AgentControl.swift): in Contents/Helpers, as Contents/MacOS/Lun is the
# app itself and a disk that ignores case can't hold lun beside it.
swift build "${SWIFTFLAGS[@]}" --product lun
HELPER="$(swift build "${SWIFTFLAGS[@]}" --show-bin-path)/lun"
[ "$(lipo -archs "$HELPER")" = "$ARCH" ] || { echo "$HELPER is not a $ARCH binary" >&2; exit 1; }
# The Dock tile plug-in (Sources/LunDockTile): the icon chosen in Settings
# stays in the Dock after Lun quits. The Dock loads it from Contents/PlugIns,
# named by the NSDockTilePlugIn key below; it draws with the app's own code
# (Sources/LunIcon), built for the same chip as the app.
swift build "${SWIFTFLAGS[@]}" --product LunDockTile
TILE_LIB="$(swift build "${SWIFTFLAGS[@]}" --show-bin-path)/libLunDockTile.dylib"
[ "$(lipo -archs "$TILE_LIB")" = "$ARCH" ] || { echo "$TILE_LIB is not a $ARCH library" >&2; exit 1; }

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Helpers"
cp "$BINARY" "$APP/Contents/MacOS/$NAME"
cp "$HELPER" "$APP/Contents/Helpers/lun"
TILE="$APP/Contents/PlugIns/LunDockTile.docktileplugin"
TILE_ID="com.lunbrowser.lun.docktile"
mkdir -p "$TILE/Contents/MacOS"
cp "$TILE_LIB" "$TILE/Contents/MacOS/LunDockTile"
cat > "$TILE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>$TILE_ID</string>
  <key>CFBundleExecutable</key><string>LunDockTile</string>
  <key>CFBundleName</key><string>LunDockTile</string>
  <key>CFBundlePackageType</key><string>BNDL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>LSMinimumSystemVersion</key><string>$MINIMUM</string>
  <key>NSPrincipalClass</key><string>LunDockTilePlugIn</string>
</dict>
</plist>
PLIST
# The binary says which SDK it was built with, and AppKit draws the app the
# way that SDK's macOS drew it: built with the macOS 27 SDK, a Mac on 27 gets
# 27's window buttons and controls; said to be built with an older one, it
# gets that one's. Swift Build, SwiftPM's default since Xcode 27, writes the
# oldest macOS the app runs on in both places (minos 14.0, sdk 14.0 — the
# native build system wrote sdk 27.0 from the same sources), and the app came
# out in macOS 14's looks on every Mac. The SDK it really was built with is
# put back; the oldest macOS stays as it is.
SDK="$(xcrun --sdk macosx --show-sdk-version)"
vtool -set-build-version macos "$MINIMUM" "$SDK" -replace \
  -output "$APP/Contents/MacOS/$NAME.sdk" "$APP/Contents/MacOS/$NAME"
mv "$APP/Contents/MacOS/$NAME.sdk" "$APP/Contents/MacOS/$NAME"
# The AppleScript dictionary (Scripting.swift): the windows' tabs, their
# addresses and titles. The plist below points to it.
cp Search.sdef "$APP/Contents/Resources/"
# Settings › About › Licences reads these; they have to come with every copy.
cp LICENSE THIRD_PARTY_NOTICES.md "$APP/Contents/Resources/"
# DuckDuckGo's cookie-banner script, its rules and its licence
# (Autoconsent.swift), read only while Refuse cookie banners is on.
mkdir -p "$APP/Contents/Resources/Autoconsent"
cp Autoconsent/autoconsent.js Autoconsent/rules.json Autoconsent/LICENSE "$APP/Contents/Resources/Autoconsent/"
# Mermaid and its licence (Diagrams.swift), read only for a markdown file
# with a diagram in it, in reading mode. Packed: 1.2 MB instead of 5.5, which
# was a fifth of the app on disk for something most people never open.
mkdir -p "$APP/Contents/Resources/Mermaid"
compression_tool -encode -a lzma -i Mermaid/mermaid.js -o "$APP/Contents/Resources/Mermaid/mermaid.js.lzma"
cp Mermaid/LICENSE "$APP/Contents/Resources/Mermaid/"
# EasyList and EasyPrivacy, whole and unchanged, and their own licence
# (FilterLists.swift): what Block ads and trackers blocks.
mkdir -p "$APP/Contents/Resources/FilterLists"
cp FilterLists/easylist.txt FilterLists/easyprivacy.txt FilterLists/LICENSE FilterLists/README.md "$APP/Contents/Resources/FilterLists/"
# Lun's actions in Shortcuts and Spotlight (LunIntents.swift). Not in a dev
# build: macOS would list each one's beside the real Lun's, for every copy
# built in every worktree. SEARCH_INTENTS=1 puts them in one, to look at what
# was written; opened, that copy is in Shortcuts until it is unregistered
# (lsregister -u) and gone.
if [ "$DEV" != 1 ] || [ "${SEARCH_INTENTS:-}" = 1 ]; then
  scripts/app-intents.sh "$APP" "$BINARY" "$ARCH" "$MINIMUM" "$APPID"
fi

# Symbols stay out of the app. The linker leaves every function's name and a
# map back to the source in the binary — 15,000 entries, more than half of
# what the app weighed (6.5 MB of binary, 2.7 without them), and nothing the
# app reads while it runs. They are kept beside the build instead, as a dSYM
# that turns the addresses in a crash report back into names (Console, or
# atos -o build/Lun.app.dSYM/Contents/Resources/DWARF/Search). A release's go
# up with it (release.sh): the next build here deletes them.
if [ "$CONFIG" = "release" ]; then
  rm -rf "$APP.dSYM"
  if ! dsymutil "$BINARY" -o "$APP.dSYM" 2>/dev/null; then
    # A plain build goes on without. One people get stops here, before
    # Apple is asked for anything: its crash reports could never be read.
    [ "$STEP" = "app" ] || { echo "no dSYM: a release's crash reports can't be read without one" >&2; exit 1; }
    echo "no dSYM this time" >&2
  fi
  strip -x "$APP/Contents/MacOS/$NAME"
  strip -x "$APP/Contents/Helpers/lun"
  strip -x "$TILE/Contents/MacOS/LunDockTile"
fi

# The icon, drawn fresh each time — it is thirty lines of Swift, not an asset
# to keep in step with anything.
ICONSET="build/AppIcon.iconset"
ICONDOC="build/AppIcon.icon"
rm -rf "$ICONSET" "$ICONDOC"
SEARCH_DEV="$DEV" swift Icon/icon.swift "$ICONSET" "$ICONDOC" > /dev/null
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET"
# macOS 26's Dark, Clear and Tinted Dock styles read the icon from an asset
# catalog compiled from the Icon Composer document; without one the Dock
# darkens the flat image and the mark goes black on black (#337). actool
# comes with Xcode 26 — with anything older, or only the command-line tools,
# the app keeps the .icns alone, as before. Only Assets.car is kept, not
# actool's own .icns: the one above goes on being the disk image's icon and
# the fallback. (macOS 14 and 15 show the flat pictures actool puts in
# Assets.car, drawn from the same document: the same mark, to within a
# pixel, on a plate with Apple's own corners.) --optimization space keeps
# those pictures zipped rather than lzfse'd: 1.35 MB of catalog instead of
# 1.56, every style still in it. Most of that is one drawing twice, 512
# points at 2x and 1024 at 1x: actool makes both whatever it is asked, and
# they pack badly because Apple's renderer dithers the plate's flat colour.
ICONNAME=""
ICONCAR="build/AppIcon.car"
rm -rf "$ICONCAR"
mkdir -p "$ICONCAR"
# Full paths: actool hands the document to a helper that runs elsewhere, and
# with "build/…" it finds nothing ("Icon export exited with status 255").
if xcrun actool "$PWD/$ICONDOC" --compile "$PWD/$ICONCAR" --platform macosx \
     --minimum-deployment-target "$MINIMUM" --app-icon AppIcon --optimization space \
     --output-partial-info-plist "$PWD/$ICONCAR/partial.plist" > /dev/null 2>&1 \
   && [ -f "$ICONCAR/Assets.car" ]; then
  cp "$ICONCAR/Assets.car" "$APP/Contents/Resources/Assets.car"
  ICONNAME="<key>CFBundleIconName</key><string>AppIcon</string>"
else
  echo "note: actool from Xcode 26 didn't compile the icon — no Dark or Tinted style this time" >&2
fi
rm -rf "$ICONCAR" "$ICONDOC"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundleDisplayName</key><string>$NAME</string>
  <key>CFBundleExecutable</key><string>$NAME</string>
  <key>CFBundleIdentifier</key><string>$APPID</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  $ICONNAME
  <key>LSMinimumSystemVersion</key><string>$MINIMUM</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSHumanReadableCopyright</key><string>Lun</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSAppleScriptEnabled</key><true/>
  <key>OSAScriptingDefinition</key><string>Search.sdef</string>
  <key>NSDockTilePlugIn</key><string>LunDockTile.docktileplugin</string>
  <!-- Handoff of web pages (Handoff.swift): a page picked up from another
       device opens here when Search is the default browser. -->
  <key>NSUserActivityTypes</key>
  <array><string>NSUserActivityTypeBrowsingWeb</string></array>
  <!-- Owning http and https is what sends a link clicked in Mail here.
       Appearing in Desktop & Dock → Default web browser also needs the
       XHTML document type below. -->
  <key>CFBundleURLTypes</key>
  <array>
    <dict>
      <key>CFBundleURLName</key><string>Web address</string>
      <key>CFBundleURLSchemes</key>
      <array><string>http</string><string>https</string></array>
    </dict>
    <!-- mailto, so Search can be the Mac's email app: an email link then
         opens the webmail chosen in Settings › General › Email links open
         in (Webmail.swift). Only ever made the default from that page's
         button; with no webmail chosen, a link that comes anyway goes on to
         the next mail app. -->
    <dict>
      <key>CFBundleURLName</key><string>Email address</string>
      <key>CFBundleURLSchemes</key>
      <array><string>mailto</string></array>
    </dict>
  </array>
  <!-- A Boost someone gave you (BoostShare.swift): JSON of Lun's own,
       opened with a card that asks before adding it. -->
  <key>UTExportedTypeDeclarations</key>
  <array>
    <dict>
      <key>UTTypeIdentifier</key><string>com.lunbrowser.lun.boost</string>
      <key>UTTypeDescription</key><string>Lun Boost</string>
      <key>UTTypeConformsTo</key>
      <array><string>public.json</string><string>public.data</string></array>
      <key>UTTypeTagSpecification</key>
      <dict><key>public.filename-extension</key><array><string>lunboost</string></array></dict>
    </dict>
  </array>
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key><string>Lun Boost</string>
      <key>CFBundleTypeRole</key><string>Viewer</string>
      <key>LSHandlerRank</key><string>Owner</string>
      <key>LSItemContentTypes</key>
      <array><string>com.lunbrowser.lun.boost</string></array>
    </dict>
    <dict>
      <key>CFBundleTypeName</key><string>Web page</string>
      <key>CFBundleTypeRole</key><string>Viewer</string>
      <key>LSItemContentTypes</key>
      <array><string>public.html</string><string>com.apple.web-internet-location</string></array>
    </dict>
    <!-- macOS only lists an app under Desktop & Dock → Default web browser
         when it claims public.xhtml as well as public.html. http and https
         alone, which Search already had, are not enough. -->
    <dict>
      <key>CFBundleTypeName</key><string>XHTML page</string>
      <key>CFBundleTypeRole</key><string>Viewer</string>
      <key>LSItemContentTypes</key>
      <array><string>public.xhtml</string></array>
    </dict>
    <!-- What a browser shows besides pages, listed under the Finder's Open
         With (#524): a PDF, a picture, plain text (code and logs conform to
         it), JSON. Alternate, so Search is offered there and never becomes
         what opens them on a double-click. Pictures by name rather than
         public.image, which takes in SVG: an SVG can carry a script, and
         opened from the Finder it would run with its folder to read. -->
    <dict>
      <key>CFBundleTypeName</key><string>Document</string>
      <key>CFBundleTypeRole</key><string>Viewer</string>
      <key>LSHandlerRank</key><string>Alternate</string>
      <key>LSItemContentTypes</key>
      <array><string>com.adobe.pdf</string><string>public.png</string><string>public.jpeg</string><string>com.compuserve.gif</string><string>public.heic</string><string>org.webmproject.webp</string><string>public.tiff</string><string>public.plain-text</string><string>public.json</string></array>
    </dict>
  </array>
  <!-- A browser goes wherever it is pointed, including at http sites and at
       whatever is running on localhost. -->
  <key>NSAppTransportSecurity</key>
  <dict><key>NSAllowsArbitraryLoads</key><true/></dict>
  <!-- Since macOS 15, reaching a device on the local network (a .local
       name, a router's or a printer's address) needs the user's yes, and
       an app without this sentence is refused without being asked (#1348).
       No NSBonjourServices: a page at printer.local is looked up by name,
       not browsed for, and that list is only for browsing. Chrome lists
       one, _googlecast._tcp, for casting; Safari, part of macOS, needs none. -->
  <key>NSLocalNetworkUsageDescription</key>
  <string>Lun uses the local network to open pages on devices and servers in your home or office, such as .local addresses.</string>
  <!-- A browser is asked for these by the pages it shows, not by itself. macOS
       still wants a sentence to put in its own prompt, and touching the APIs
       without one is a crash rather than a refusal. -->
  <key>NSCameraUsageDescription</key>
  <string>Websites you visit can ask to use your camera. Lun asks you the first time each site does and keeps your answer; Settings › Privacy forgets them.</string>
  <key>NSMicrophoneUsageDescription</key>
  <string>Websites you visit can ask to use your microphone. Lun asks you the first time each site does and keeps your answer; Settings › Privacy forgets them.</string>
  <!-- Voice search and dictation on pages (webkitSpeechRecognition). In an
       app without this sentence WebKit turns a page down at once, without
       asking anyone, and Google's microphone button opens a help page
       instead. WebKit asks for each site; the microphone is asked for as
       on any page that wants it (#1568). -->
  <key>NSSpeechRecognitionUsageDescription</key>
  <string>Websites you visit can ask to turn what you say into text, such as Google's voice search. Apple's speech recognition does it, and the site gets the text.</string>
  <!-- Location: the first key is the one macOS has always read; the second
       is the one CoreLocation's requestWhenInUseAuthorization documents.
       Same sentence in both. -->
  <key>NSLocationUsageDescription</key>
  <string>Websites you visit can ask for your location. Lun asks you each time a site does, unless you choose Always allow for it; Settings › Privacy forgets those choices.</string>
  <key>NSLocationWhenInUseUsageDescription</key>
  <string>Websites you visit can ask for your location. Lun asks you each time a site does, unless you choose Always allow for it; Settings › Privacy forgets those choices.</string>
  <key>NSDownloadsFolderUsageDescription</key>
  <string>Files you download are saved to your Downloads folder.</string>
  <!-- Only when you choose Add Image to Photos in a picture's menu
       (AddToPhotos.swift). To add, and nothing else: there is no sentence
       here for reading the library, so Lun can't ask to. -->
  <key>NSPhotoLibraryAddUsageDescription</key>
  <string>Lun adds a picture to your Photos library when you choose Add Image to Photos. It can't see the pictures that are already there.</string>
  <!-- Only once you turn on Settings › Passwords › Fill in your contact
       details: your own card, never anyone else's (MeCard.swift). -->
  <key>NSContactsUsageDescription</key>
  <string>Lun fills in forms with the details on your own card in Contacts, once you pick them under a box. It reads no one else's card and saves no copy of yours.</string>
</dict>
</plist>
PLIST
# A dev build's name, as a localised one: under the icon in the Dock, in
# ⌘Tab and in Finder, macOS shows the bundle's folder name otherwise. The
# plain names above stay "Lun", matching the folder, since a folder named
# otherwise reads to macOS as renamed by hand, and then the folder wins.
if [ "$DEV" = 1 ]; then
  mkdir -p "$APP/Contents/Resources/en.lproj"
  printf '"CFBundleDisplayName" = "%s";\n"CFBundleName" = "%s";\n' "$SHOWN" "$SHOWN" \
    > "$APP/Contents/Resources/en.lproj/InfoPlist.strings"
  /usr/libexec/PlistBuddy -c "Add :LSHasLocalizedDisplayName bool true" "$APP/Contents/Info.plist"
  # No browser to macOS: it owns no scheme and no kind of file, exports no
  # type and picks up no Handoff, so nothing is ever sent to it or opened
  # with it, and it is never offered as the default browser.
  for KEY in CFBundleURLTypes CFBundleDocumentTypes UTExportedTypeDeclarations NSUserActivityTypes; do
    /usr/libexec/PlistBuddy -c "Delete :$KEY" "$APP/Contents/Info.plist"
  done
fi

# Signing. A Developer ID certificate, when there is one, with the hardened
# runtime Gatekeeper insists on for anything notarised; otherwise ad-hoc,
# which is enough for the app to run on the machine that built it — and
# which the updater refuses to swap anything in under.
IDENTITY="${SEARCH_SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null \
  | grep -o '"Developer ID Application: [^"]*(VQL4SPXAL3)"' | head -1 | tr -d '"' || true)}"
# Passkeys need an entitlement Apple grants to browsers on request, and a
# Developer ID provisioning profile that carries it. With the profile next to
# this script, both go in; without it, the app is signed as before, because
# a restricted entitlement with no profile behind it is an app that won't open.
ENTITLEMENTS="Search.entitlements"
# A release that ships without it loses passkeys and the keychain items the
# entitled builds saved (1.0.6, build 202610241534, went out that way from a
# worktree the git-ignored profile hadn't been copied into): ship refuses.
if [ "$STEP" = "ship" ] && [ ! -f "Search.provisionprofile" ] && [ -z "${SEARCH_ALLOW_NO_PASSKEYS:-}" ]; then
  echo "ship: Search.provisionprofile is missing here (it's git-ignored: copy it from the main checkout)" >&2
  exit 1
fi
# Never in a dev build: the profile is for Lun's own identifier.
if [ "$DEV" != 1 ] && [ -f "Search.provisionprofile" ]; then
  cp "Search.provisionprofile" "$APP/Contents/embedded.provisionprofile"
  # Signed only with what the profile carries: an entitlement the profile
  # doesn't grant is an app that won't open. Passkeys need Apple's approval
  # of the browser entitlement, which may come after the profile does, and
  # Sync with iCloud needs the profile to name the container
  # (ICloudSync.swift; Settings says when a new build is needed). Of the
  # two iCloud keys a profile may or may not carry (the container's
  # environment, the pushes), only what it does carry is kept.
  PROFILE_PLIST="$(mktemp -t search-profile)"
  security cms -D -i "Search.provisionprofile" > "$PROFILE_PLIST" 2>/dev/null || true
  profile_has() { /usr/libexec/PlistBuddy -c "Print :Entitlements:$1" "$PROFILE_PLIST" >/dev/null 2>&1; }
  mkdir -p build
  if /usr/libexec/PlistBuddy -c "Print :Entitlements:com.apple.developer.icloud-container-identifiers" "$PROFILE_PLIST" 2>/dev/null \
      | grep -q "iCloud.com.lunbrowser.lun"; then
    cp "Search.icloud.entitlements" build/Search.signing.entitlements
    for key in com.apple.developer.icloud-container-environment com.apple.developer.aps-environment; do
      profile_has "$key" || /usr/libexec/PlistBuddy -c "Delete :$key" build/Search.signing.entitlements >/dev/null
    done
    echo "iCloud: the profile carries iCloud.com.lunbrowser.lun, Sync with iCloud is in"
  else
    cp "Search.passkeys.entitlements" build/Search.signing.entitlements
    echo "iCloud: the profile has no iCloud container, built without Sync with iCloud (Settings says it needs a new build)"
  fi
  if profile_has com.apple.developer.web-browser.public-key-credential; then
    echo "passkeys: the profile carries the browser passkey entitlement, passkeys are in"
  else
    /usr/libexec/PlistBuddy -c "Delete :com.apple.developer.web-browser.public-key-credential" build/Search.signing.entitlements >/dev/null
    echo "passkeys: the profile has no browser passkey entitlement yet (Apple approves it on request), built without passkeys"
  fi
  # Apple Pay on websites (ApplePay.swift, #1603). Apple doesn't document
  # this entitlement, so it is in none of the files above and goes in only
  # when a profile Apple issued says true for it; until then pages don't see
  # Apple Pay. ApplePayTests runs these lines.
  if [ "$(/usr/libexec/PlistBuddy -c "Print :Entitlements:com.apple.developer.web-payments" "$PROFILE_PLIST" 2>/dev/null || true)" = "true" ]; then
    /usr/libexec/PlistBuddy -c "Add :com.apple.developer.web-payments bool true" build/Search.signing.entitlements >/dev/null
    echo "Apple Pay: the profile carries the web payments entitlement, Apple Pay on websites is in"
  fi
  ENTITLEMENTS="build/Search.signing.entitlements"
  rm -f "$PROFILE_PLIST"
fi
# The helper and the Dock tile plug-in first, each under its own identifier
# and with no entitlements, then the app around them. Not --deep: that would
# sign them again with the app's entitlements, passkeys and iCloud included,
# which only the app's profile covers.
HELPER_ID="com.lunbrowser.lun.agent"
if [ -n "$IDENTITY" ]; then
  codesign --force --timestamp --options runtime --identifier "$HELPER_ID" \
    --sign "$IDENTITY" "$APP/Contents/Helpers/lun"
  codesign --force --timestamp --options runtime --identifier "$TILE_ID" \
    --sign "$IDENTITY" "$TILE"
  codesign --force --timestamp --options runtime \
    --entitlements "$ENTITLEMENTS" \
    --sign "$IDENTITY" "$APP"
  echo "signed as: $IDENTITY"
else
  # A build that cannot sign at all is not a build: `|| true` here let one
  # through as though it had finished, leaving a bundle that would not open.
  # set -e stops it now, with codesign's own words above.
  codesign --force --identifier "$HELPER_ID" --sign - "$APP/Contents/Helpers/lun"
  codesign --force --identifier "$TILE_ID" --sign - "$TILE"
  codesign --force --sign - "$APP"
  [ "$STEP" != "app" ] && echo "no Developer ID certificate found — the DMG will only open on this Mac" >&2
fi

codesign --verify --strict "$TILE"
echo "built: $APP as $SHOWN ($VERSION, $ARCH, build $BUILD)"
[ "$STEP" = "app" ] && exit 0

# The disk image: the app beside a shortcut to Applications, on a white
# window with an arrow between them — drawn by Installer/background.swift and
# laid out by Installer/dmg.py through dmgbuild, which writes the Finder's
# layout file itself, so no Finder is scripted and no window opens mid-build.
# dmgbuild is installed into .build the first time, and needs Python 3 and a
# network then; without it the image is the plain one it always was.
DMG="$OUT/$PACK.dmg"
ART="build/installer"
rm -rf "$ART" "$DMG"
DMGBUILD=".build/dmgbuild/bin/dmgbuild"
if [ ! -x "$DMGBUILD" ]; then
  { python3 -m venv .build/dmgbuild && .build/dmgbuild/bin/pip install --quiet "dmgbuild==1.6.7"; } >/dev/null 2>&1 || true
fi
if [ -x "$DMGBUILD" ] \
  && swift Installer/background.swift "$ART" >/dev/null \
  && tiffutil -cathidpicheck "$ART/background.png" "$ART/background@2x.png" -out "$ART/background.tiff" >/dev/null 2>&1
then
  "$DMGBUILD" -s Installer/dmg.py \
    -D app="$APP" -D background="$ART/background.tiff" -D icon="$APP/Contents/Resources/AppIcon.icns" \
    "$NAME" "$DMG" >/dev/null
else
  echo "note: no dmgbuild — a plain disk image, without its window laid out" >&2
  STAGE="build/dmg"
  rm -rf "$STAGE"
  mkdir -p "$STAGE"
  cp -R "$APP" "$STAGE/"
  ln -s /Applications "$STAGE/Applications"
  hdiutil create -volname "$NAME" -srcfolder "$STAGE" -ov -format ULMO -quiet "$DMG"
  rm -rf "$STAGE"
fi
rm -rf "$ART"
[ -n "$IDENTITY" ] && codesign --force --timestamp --sign "$IDENTITY" "$DMG"
echo "packed: $DMG"

# The ZIP is what the updater fetches, and its hash is what the updater
# checks before opening it.
ZIP="$OUT/$PACK.zip"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
SHA="$(shasum -a 256 "$ZIP" | cut -d' ' -f1)"
echo "packed: $ZIP"

# What the updater reads. The first paragraph of NOTES.md, with the two
# characters JSON minds escaped, is the line under the version in Settings.
# Written last — after notarisation has stapled its ticket to the DMG, which
# changes it — so the DMG's hash is the one people download.
BASE="${SEARCH_DOWNLOAD_URL:?the https folder the files are served from; ./release.sh sets it}"
BASE="${BASE%/}"
NOTES=""
if [ -f NOTES.md ]; then
  NOTES="$(awk 'NF { printf "%s%s", (n++ ? " " : ""), $0; next } n { exit }' NOTES.md \
    | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g')"
  # A beta cut before its words are written says none, rather than what was
  # new in the release before it.
  [[ -z "$BETA" || "$NOTES" == "Lun ${BETA%-beta.*}:"* ]] || NOTES=""
fi
# The developer tools packages for this chip, built and signed by
# build_devtools, each served from devtools/ beside the other files, with
# its hash, size and its executable's hash in the feed. The feed's
# signature vouches for them; Search checks each package's own
# signature before every load.
DEVBLOCK=""
write_devtools() {
  local ENTRIES="" PACKAGE ENTRY
  for PACKAGE in "${DEVTOOLS_PACKAGES[@]}"; do
    case "$BUILT_DEVTOOLS" in *" $PACKAGE "*) ;; *) build_devtools "$PACKAGE" ;; esac
    ENTRY="$OUT/devtools/$PACKAGE.entry.json.feed"
    cp "$OUT/devtools/$PACKAGE.entry.json" "$ENTRY"
    # In devtools/ beside the other files, or wherever SEARCH_DEVTOOLS_URL
    # says: a release on GitHub has no folders, so release.sh puts them
    # beside the rest.
    plutil -insert url -string "${SEARCH_DEVTOOLS_URL:-$BASE/devtools}/$(plutil -extract file raw -o - "$ENTRY")" "$ENTRY"
    plutil -remove file "$ENTRY"
    plutil -convert json -r "$ENTRY"
    ENTRIES="$ENTRIES${ENTRIES:+,}
$(cat "$ENTRY")"
    rm -f "$ENTRY"
  done
  [ -n "$ENTRIES" ] && DEVBLOCK=",
  \"devtools\": [$ENTRIES]"
  echo "devtools: ${#DEVTOOLS_PACKAGES[@]} package(s) in the feed"
}
write_appcast() {
  local DMGSHA
  DMGSHA="$(shasum -a 256 "$DMG" | cut -d' ' -f1)"
  write_devtools
  cat > "$OUT/$FEED" <<JSON
{
  "version": "$VERSION",
  "build": $BUILD,
  "arch": "$ARCH",
  "url": "$BASE/$PACK.zip",
  "dmg": "$BASE/$PACK.dmg",
  "sha256": "$SHA",
  "dmgSha256": "$DMGSHA",
  "notes": "$NOTES",
  "minimumSystemVersion": "$MINIMUM"$DEVBLOCK
}
JSON
  echo "wrote: $OUT/$FEED ($VERSION, $ARCH, build $BUILD)"
  # The same file, signed with the Developer ID that signs the app (codesign
  # keeps the signature in the file's extended attributes, ditto carries them
  # in the ZIP). Builds from 1.0.4 read only this one; older ones read the
  # plain file beside it. No key of its own to keep, or to lose. Each chip's
  # under its own identifier (Updater.feedIdentifier), which is what makes
  # the other chip's build refuse it.
  rm -f "$OUT/$FEED.zip"
  if [ -n "$IDENTITY" ]; then
    local SIGNED
    SIGNED="$(mktemp -d)"
    cp "$OUT/$FEED" "$SIGNED/$FEED"
    codesign --force --timestamp --sign "$IDENTITY" --identifier "$FEEDID" "$SIGNED/$FEED"
    ditto -c -k --sequesterRsrc "$SIGNED/$FEED" "$OUT/$FEED.zip"
    rm -rf "$SIGNED"
    echo "signed: $OUT/$FEED.zip"
  fi
}
if [ "$STEP" = "dmg" ]; then write_appcast; exit 0; fi

# Notarisation: Apple looks both over. The ticket is stapled to the image,
# so it opens on a Mac that has never seen this app and is offline; the ZIP
# is fetched by an app that already trusts it, and is left as hashed.
[ -z "$IDENTITY" ] && { echo "can't ship without a Developer ID certificate" >&2; exit 1; }
for PACKAGE in "${DEVTOOLS_PACKAGES[@]}"; do build_devtools "$PACKAGE"; done
for FILE in "$DMG" "$ZIP" "$OUT"/devtools/*.zip; do
  xcrun notarytool submit "$FILE" --keychain-profile "${SEARCH_NOTARY_PROFILE:-search}" --wait
done
xcrun stapler staple "$DMG"
write_appcast
echo "shipped: $DMG, $ZIP, $OUT/$FEED and its signed ZIP — ./release.sh drafts the release on GitHub"
