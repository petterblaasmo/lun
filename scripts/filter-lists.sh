#!/bin/bash
# EasyList and EasyPrivacy, by The EasyList authors (https://easylist.to/),
# whole and unchanged into FilterLists/, with which release they are from.
# Lun uses them under CC BY-SA 3.0, which asks for exactly that: the files as
# they come, headers and all, with credit. Never edit them; what Lun does with
# a rule is in Sources/Search/FilterRules.swift.
#
# Run by hand, before a release, so a new Lun starts with fresh ones; between
# releases each Lun asks for newer ones itself (FilterListNews.swift), and goes
# by whichever is newest. Afterwards run
# `swift test --filter "SearchTests\.FilterRulesTests"`, which reads the new
# files and says so if they hold a kind of rule Lun hasn't met, and say the
# new version in THIRD_PARTY_NOTICES.md.
#
#   scripts/filter-lists.sh
set -euo pipefail
cd "$(dirname "$0")/../FilterLists"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
VERSIONS=""
for LIST in easylist:EasyList easyprivacy:EasyPrivacy; do
  FILE="${LIST%%:*}.txt"; TITLE="${LIST##*:}"
  curl --proto '=https' -fsSL --compressed "https://easylist.to/easylist/$FILE" -o "$TMP/$FILE"
  # The whole list, not half of one or a page about an outage.
  HEAD="$(head -20 "$TMP/$FILE")"
  VERSION="$(sed -n 's/^! Version: \([0-9]\{12\}\)$/\1/p' <<< "$HEAD")"
  if ! grep -q "^\[Adblock Plus" <<< "$HEAD" || ! grep -qx "! Title: $TITLE" <<< "$HEAD" \
     || ! grep -q "^! Licence: https://easylist.to/" <<< "$HEAD" || [ -z "$VERSION" ] \
     || [ "$(wc -l < "$TMP/$FILE")" -lt 40000 ]; then
    echo "$FILE isn't $TITLE as it should be; nothing was changed" >&2
    exit 1
  fi
  VERSIONS+="$TITLE $VERSION"$'\n'
done
cp "$TMP/easylist.txt" "$TMP/easyprivacy.txt" .
printf '%s' "$VERSIONS" > VERSION
cat VERSION
