#!/usr/bin/env bash
# Opens the test app on screen, for what has to be tried by hand.
set -euo pipefail
cd "$(dirname "$0")"
app="bin/x64/Release/net10.0-windows10.0.26100.0/win-x64/LunTest.exe"
[ -x "$app" ] || ./build.sh
"$app" &
