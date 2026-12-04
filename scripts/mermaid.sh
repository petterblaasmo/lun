#!/bin/bash
# Mermaid (github.com/mermaid-js/mermaid, MIT), as published on npm and
# unchanged, into Mermaid/: the one-file build reading mode runs to draw a
# markdown file's ```mermaid blocks (dist/mermaid.min.js), its licence and
# which release it is from. Lun's side is Sources/Search/Diagrams.swift.
#
# Run by hand, never by the app: Lun fetches nothing. Afterwards run
# `swift test --filter "SearchTests\.ReaderDiagramTests"`, which draws with
# the new file, and say the new version in THIRD_PARTY_NOTICES.md.
#
#   scripts/mermaid.sh            the latest release
#   scripts/mermaid.sh 12.3.0     that one
set -euo pipefail
cd "$(dirname "$0")/../Mermaid"
WANT="${1:-latest}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
(cd "$TMP" && npm pack --silent "mermaid@$WANT" > /dev/null && tar xzf ./*.tgz)
cp "$TMP/package/dist/mermaid.min.js" mermaid.js
cp "$TMP/package/LICENSE" LICENSE
python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["version"])' "$TMP/package/package.json" > VERSION
echo "mermaid $(cat VERSION)"
