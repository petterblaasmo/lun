#!/bin/bash
# Lun Dev: a copy of Lun to work on while it runs. Save a file and it is
# built again and reopened, with the tabs it had, on the page you were on.
#
#   ./dev.sh             build, open, and rebuild and reopen on every save
#   ./dev.sh once        build and open, then stop watching
#   ./dev.sh fresh       the same as ./dev.sh, its world wiped first
#   ./dev.sh stop        quit Lun Dev
#   SEARCH_CONFIG=release ./dev.sh
#                        optimised, for timing or anything that lags: a
#                        debug build is several times slower to draw
#
# It lives in a world of its own (SEARCH_PROBE=dev, see fresh.sh): its own
# settings, tabs, history and sign-ins, in "Lun (dev)". The Lun you use is
# never touched, and the two run side by side. Being a test world, a few
# things are answered for you rather than asked, as in the tests: a file
# picker comes back cancelled, and a link for another app opens nothing.
#
# The yellow icon and the name "Lun-dev" in the Dock and ⌘Tab tell it from
# the real one. The app is build/dev/Lun.app; build/Lun.app, which the tests
# and fresh.sh open, is left alone. Nothing to install: a save is seen by
# looking for newer files once a second.
set -euo pipefail

cd "$(dirname "$0")"

WORLD=dev
APP="build/dev/Lun.app"
CONFIG="${SEARCH_CONFIG:-debug}"
STAMP="build/dev/.built"
LOG="build/dev/build.log"
MODE="${1:-watch}"
case "$MODE" in
  watch|once|fresh|stop) ;;
  *) echo "usage: ./dev.sh [once|fresh|stop]" >&2; exit 1 ;;
esac

# The dev copy's process, found by its own binary's path: every dev build
# on this Mac has the same bundle identifier, so asking by identifier could
# reach another checkout's.
running() {
  pgrep -f "$PWD/$APP/Contents/MacOS/Lun" || true
}

stop() {
  local pids
  pids="$(running)"
  [ -z "$pids" ] && return 0
  # TERM, as a quit would: the session is saved within moments of every
  # change (Browsers.saveSoon), so the tabs come back on the next open.
  kill -TERM $pids 2>/dev/null || true
  for _ in $(seq 1 50); do
    [ -z "$(running)" ] && return 0
    sleep 0.1
  done
  kill -KILL $(running) 2>/dev/null || true
}

build() {
  local started=$SECONDS
  mkdir -p build/dev
  # Marked before building, so a save made while it builds is seen after.
  touch "$STAMP.next"
  echo "building ($CONFIG)…"
  if SEARCH_DEV=1 SEARCH_FEATURE=dev SEARCH_APP="$APP" ./build.sh "$CONFIG" > "$LOG" 2>&1; then
    mv "$STAMP.next" "$STAMP"
    echo "built in $((SECONDS - started)) s"
    return 0
  fi
  # The compiler's own words, not the whole log: the errors and a line
  # either side.
  grep -E -A2 "error:" "$LOG" | head -40 || tail -20 "$LOG"
  echo "build failed: Lun Dev keeps running as it was (full log: $LOG)"
  mv "$STAMP.next" "$STAMP"
  return 1
}

launch() {
  stop
  open -n --env SEARCH_PROBE="$WORLD" "$APP"
  echo "opened Lun Dev"
}

if [ "$MODE" = stop ]; then
  stop
  exit 0
fi

if [ "$MODE" = fresh ]; then
  stop
  rm -rf "$HOME/Library/Application Support/Lun ($WORLD)"
  # Store.probeStore's identifiers for a named world: FNV-1a of its name.
  SUITE="com.lunbrowser.lun.test.$WORLD"
  HASH=2166136261
  for ((i = 0; i < ${#WORLD}; i++)); do
    HASH=$(( ((HASH ^ $(printf '%d' "'${WORLD:i:1}")) * 16777619) & 0xFFFFFFFF ))
  done
  STORE=$(printf '5E4C%04X-%04X-4000-8000-000000000001' $((HASH >> 16)) $((HASH & 0xFFFF)))
  defaults delete "$SUITE" 2>/dev/null || true
  rm -rf "$HOME/Library/WebKit/com.lunbrowser.lun.dev/WebsiteDataStore/$STORE"
  echo "world \"$WORLD\" wiped"
fi

build || { [ -d "$APP" ] || exit 1; }
launch
[ "$MODE" = once ] && exit 0

echo "watching Sources for saves (Ctrl-C to stop watching; Lun Dev stays open)"
while true; do
  sleep 1
  changed="$(find Sources Package.swift WhatsNew Autoconsent Mermaid Icon -newer "$STAMP" -type f \
    ! -name '.*' -print -quit 2>/dev/null || true)"
  [ -z "$changed" ] && continue
  # A save often comes as several writes, or a few files at once: wait
  # until nothing has changed for a moment.
  sleep 0.5
  echo "changed: ${changed#./}"
  build && launch
done
