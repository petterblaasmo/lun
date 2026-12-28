#!/bin/bash
# Lun's actions for Shortcuts and Spotlight (Sources/Search/LunIntents.swift):
# writes Metadata.appintents into an app that build.sh has put together, before
# it is signed. macOS reads the actions from there and never from the program,
# so without it Lun has none.
#
#   scripts/app-intents.sh APP BINARY ARCH MINIMUM IDENTIFIER
#
# In an Xcode project this is the build step "Extract app intents metadata".
# SwiftPM builds with the same build system since Xcode 27 but leaves that step
# out for a package. Its first half is done all the same: the compiler writes
# down what each action says of itself (its .swiftconstvalues files), beside
# what it compiles. The other half is Apple's own tool, run here with the
# arguments Xcode's build system gives it (swiftlang/swift-build,
# AppIntentsMetadata.xcspec). Both come from the build the app came from, so
# nothing is compiled again and the names can't be another build's.
#
# Fails, and the build with it, when an action is missing or names a type the
# program hasn't got: that Lun would open fine and be gone from Shortcuts, with
# everyone's own shortcuts broken.
set -euo pipefail

APP="$1" BINARY="$2" ARCH="$3" MINIMUM="$4" IDENTIFIER="$5"
fail() { echo "app-intents: $*" >&2; exit 1; }

SOURCES="$(cd "$(dirname "$0")/../Sources/Search" && pwd)"
RESOURCES="$(cd "$APP/Contents/Resources" && pwd -P)"
PRODUCTS="$(cd "$(dirname "$BINARY")" && pwd -P)"
# …/out/Products/Release beside …/out/Intermediates.noindex/Search.build/Release.
OBJECTS="${PRODUCTS%/Products/*}/Intermediates.noindex/Search.build/${PRODUCTS##*/}/Search-p.build/Objects-normal/$ARCH"
[ -f "$OBJECTS/Search-OutputFileMap.json" ] \
  || fail "no build of Search in $OBJECTS (SwiftPM from Xcode 27 or later puts it there)"
xcrun --find appintentsmetadataprocessor >/dev/null 2>&1 \
  || fail "appintentsmetadataprocessor is part of Xcode, and only the command-line tools are chosen here (xcode-select)"

WORK="$(mktemp -d -t lun-app-intents)"
trap 'rm -rf "$WORK"' EXIT

# The files this build wrote, from its own list, never a search of the folder:
# one from a source file since deleted stays there.
sed -n 's/^ *"const-values" *: *"\(.*\)",\{0,1\}$/\1/p' "$OBJECTS/Search-OutputFileMap.json" | sort -u \
  | while IFS= read -r file; do [ ! -f "$file" ] || echo "$file"; done > "$WORK/values"
[ -s "$WORK/values" ] || fail "the compiler left no .swiftconstvalues in $OBJECTS"

DEVELOPER="$(xcode-select -p)"
xcrun appintentsmetadataprocessor \
  --output "$WORK" \
  --toolchain-dir "$DEVELOPER/Toolchains/XcodeDefault.xctoolchain" \
  --module-name Search \
  --sdk-root "$(xcrun --sdk macosx --show-sdk-path)" \
  --xcode-version "$(xcodebuild -version | awk '/Build version/ { print $3 }')" \
  --platform-family macOS \
  --deployment-target "$MINIMUM" \
  --bundle-identifier "$IDENTIFIER" \
  --target-triple "$ARCH-apple-macosx$MINIMUM" \
  --binary-file "$BINARY" \
  --source-file-list "$OBJECTS/Search.SwiftFileList" \
  --swift-const-vals-list "$WORK/values" \
  --compile-time-extraction --deployment-aware-processing --no-app-shortcuts-localization \
  > "$WORK/log" 2>&1 || { cat "$WORK/log" >&2; fail "Apple's tool gave up"; }

DATA="$WORK/Metadata.appintents/extract.actionsdata"
[ -s "$DATA" ] || { cat "$WORK/log" >&2; fail "nothing was extracted"; }

# Every action in the source is in it, and so is what lists them in Spotlight.
FOUND="$(plutil -extract actions raw -o - "$DATA")"
ACTIONS="$(sed -n 's/^struct \([A-Za-z]*\): AppIntent {$/\1/p' "$SOURCES"/*.swift)"
[ -n "$ACTIONS" ] || fail "no action found in $SOURCES to compare with"
for NAME in $ACTIONS; do
  grep -qx "$NAME" <<< "$FOUND" || { cat "$WORK/log" >&2; fail "$NAME is in the source and not in the metadata"; }
done
[ "$(plutil -extract autoShortcuts raw -o - "$DATA")" -gt 0 ] || fail "no App Shortcuts: Spotlight would list nothing"

# And every type it names is one in the program: macOS starts an action by it.
nm "$BINARY" | awk '{ print $NF }' > "$WORK/symbols"
TYPES="$(grep -o '"[A-Za-z]*angled[A-Za-z]*Name"[ ]*:[ ]*"[^"]*"' "$DATA" | sed 's/.*"\([^"]*\)"$/\1/' | sort -u)"
[ -n "$TYPES" ] || fail "the metadata names no types"
for TYPE in $TYPES; do
  grep -qxF "_\$s${TYPE}Mn" "$WORK/symbols" || fail "the metadata names $TYPE, which isn't in $BINARY"
done

rm -rf "$RESOURCES/Metadata.appintents"
cp -R "$WORK/Metadata.appintents" "$RESOURCES/"
echo "app-intents: $(wc -w <<< "$ACTIONS" | tr -d ' ') actions in Shortcuts and Spotlight, $(wc -w <<< "$TYPES" | tr -d ' ') types found in the program"
