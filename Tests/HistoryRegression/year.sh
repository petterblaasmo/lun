#!/bin/sh
# LongHistoryTests without the app: the history's own files and the stubs
# beside this one are built as a small module called Search, and the test
# class runs against it under xctest. About ten seconds.
#
#   year.sh            the tests
#   year.sh program …  Year.swift instead: kill and measure (see there)
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
here="$repo_root/Tests/HistoryRegression"
work=$(mktemp -d "${TMPDIR:-/tmp}/lun-year.XXXXXX")
trap 'rm -rf "$work"' EXIT HUP INT TERM
sources=$(sed "s|^|$repo_root/Sources/Search/|" "$here/sources")

if [ "${1:-}" = program ]; then
  shift
  swiftc -O -swift-version 5 -parse-as-library $sources "$here/Stubs.swift" "$here/Year.swift" -o "$work/year"
  SEARCH_HISTORY_TEST_ROOT="$work/store" "$work/year" "$@"
  exit
fi

platform=$(xcrun --show-sdk-platform-path)
frameworks="$platform/Developer/Library/Frameworks"
libraries="$platform/Developer/usr/lib"
bundle="$work/Year.xctest/Contents"
mkdir -p "$bundle/MacOS"
swiftc -swift-version 5 -parse-as-library -enable-testing -emit-library -emit-module \
  -module-name Search -emit-module-path "$work/Search.swiftmodule" \
  $sources "$here/Stubs.swift" -o "$work/libSearch.dylib" -Xlinker -install_name -Xlinker "$work/libSearch.dylib"
printf 'import Search\nimport Foundation\nenum TestWorld { static func enter() { setenv("SEARCH_HISTORY_TEST_ROOT", "%s/store", 1) } }\n' "$work" > "$work/TestWorld.swift"
swiftc -swift-version 5 -parse-as-library -module-name Year -emit-library -Xlinker -bundle \
  -I "$work" -L "$work" -lSearch -F "$frameworks" -I "$libraries" -L "$libraries" -framework XCTest \
  -Xlinker -rpath -Xlinker "$frameworks" -Xlinker -rpath -Xlinker "$libraries" \
  "$work/TestWorld.swift" "$repo_root/Tests/SearchTests/LongHistoryTests.swift" -o "$bundle/MacOS/Year"
cat > "$bundle/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleExecutable</key><string>Year</string><key>CFBundleIdentifier</key><string>com.lunbrowser.year</string><key>CFBundlePackageType</key><string>BNDL</string></dict></plist>
P
xcrun xctest "$@" "$work/Year.xctest"
