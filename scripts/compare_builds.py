#!/usr/bin/env python3
"""Says whether two builds of Lun are the same code.

    python3 scripts/compare_builds.py /Applications/Lun.app build/Lun.app

The first is the one people download, the second one built again from the
same commit (docs/BUILD.md). It writes what it found, in Markdown, and ends
with 0 when they are the same and 1 when they are not.

Two builds of one commit are never the same files: each is signed, and
carries its own build number, and one built here is a dev build with an icon
and a name of its own. So the parts are compared instead. In the three
executables: every section, code and data; what each loads and from where;
and every address the system fills in when it starts. Then every other file.
What may differ is named below, with its reason; anything else counts.

One difference in the code is looked through. The linker sometimes makes two
slots for one function (objc_msgSend, called from everywhere), and which of
the two a stub reads changes from build to build. A stub is therefore
compared by the function it ends up in, not by the slot it reads.
"""

from __future__ import annotations

import hashlib
import plistlib
import re
import struct
import subprocess
import sys
from pathlib import Path

EXECUTABLES = {
    "Contents/MacOS/Lun": "the app",
    "Contents/Helpers/lun": "`lun`, what a coding agent runs",
    "Contents/PlugIns/LunDockTile.docktileplugin/Contents/MacOS/LunDockTile": "the Dock icon's plug-in",
}
STUBS = {"__TEXT,__stubs", "__TEXT,__objc_stubs"}
# Everything else that differs between a release and a build of your own.
MAY_DIFFER = {
    r"Contents/_CodeSignature/.*": "the signature",
    r"Contents/embedded\.provisionprofile": "Apple's permission for a release",
    r"Contents/PlugIns/LunDockTile\.docktileplugin/Contents/_CodeSignature/.*": "the signature",
    r"Contents/Resources/(AppIcon\.icns|Assets\.car)": "a dev build's icon is yellow",
    r"Contents/Resources/en\.lproj/InfoPlist\.strings": "a dev build's name",
}
# And in Info.plist: the build number, and what makes a dev build an app of
# its own to macOS, which no link or file is ever handed to (build.sh).
MAY_DIFFER_IN_PLIST = {
    "CFBundleVersion", "CFBundleIdentifier", "LSHasLocalizedDisplayName", "CFBundleURLTypes",
    "CFBundleDocumentTypes", "UTExportedTypeDeclarations", "NSUserActivityTypes",
}


def said(*command: str) -> list[str]:
    """A tool's lines, without the first, which names the file."""
    return subprocess.run(command, capture_output=True, text=True, check=True).stdout.splitlines()[1:]


def load_commands(path: Path) -> list[str]:
    """`otool -l`, less what signing and the UUID change."""
    kept, command, segment = [], "", ""
    for line in said("otool", "-l", str(path)):
        word = line.split()
        if line.startswith("Load command"):
            command = segment = ""
        elif word[:1] == ["cmd"]:
            command = word[1]
        elif word[:1] == ["segname"]:
            segment = word[1]
        signed = command == "LC_CODE_SIGNATURE" and word[:1] in (["dataoff"], ["datasize"])
        grown = command == "LC_SEGMENT_64" and segment == "__LINKEDIT" and word[:1] in (["vmsize"], ["filesize"])
        if not (signed or grown or word[:1] == ["uuid"]):
            kept.append(line)
    return kept


def sections(path: Path) -> dict[str, tuple[int, bytes]]:
    """Each section's address and bytes; one that is only room has its size."""
    data, found = path.read_bytes(), {}
    for block in "\n".join(said("otool", "-l", str(path))).split("Section\n")[1:]:
        value = {k: v for k, v in re.findall(r"^\s*(sectname|segname|addr|size|offset) (\S+)", block, re.M)[:5]}
        size, offset = int(value["size"], 16), int(value["offset"])
        body = data[offset:offset + size] if offset else b"%d empty" % size
        found[f"{value['segname']},{value['sectname']}"] = (int(value["addr"], 16), body)
    return found


def fixups(path: Path) -> dict[int, str]:
    """What the system writes at each address when the binary starts."""
    lines = (line.split(None, 3) for line in said("dyld_info", "-fixups", str(path)))
    return {int(line[2], 16): line[3] for line in lines if len(line) == 4 and line[2].startswith("0x")}


def resolved(address: int, body: bytes, slots: dict[int, str]) -> list:
    """arm64 stubs, with each slot they read replaced by what is in it."""
    words = struct.unpack(f"<{len(body) // 4}I", body[:len(body) // 4 * 4])
    out, i = [], 0
    while i < len(words):
        here, after = words[i], words[i + 1] if i + 1 < len(words) else 0
        # adrp x, page; ldr x, [x, #offset]
        if here & 0x9F000000 == 0x90000000 and after & 0xFFC00000 == 0xF9400000 and (after >> 5) & 31 == here & 31:
            pages = (here >> 5 & 0x7FFFF) << 2 | here >> 29 & 3
            pages -= (pages & 1 << 20) << 1
            slot = (address + i * 4 & ~0xFFF) + (pages << 12) + (after >> 10 & 0xFFF) * 8
            out.append((here & 31, after & 31, slots.get(slot, hex(slot))))
            i += 2
        else:
            out.append(here)
            i += 1
    return out


def executable(one: Path, other: Path) -> tuple[list[str], str]:
    """What differs, and a line on what was compared."""
    wrong = []
    a, b = sections(one), sections(other)
    x, y = fixups(one), fixups(other)
    arm = "arm64" in subprocess.run(["lipo", "-archs", str(one)], capture_output=True, text=True).stdout.split()
    if load_commands(one) != load_commands(other):
        wrong.append("what it loads, or how it is laid out")
    if x != y:
        wrong.append("the addresses filled in at the start")
    same = through = 0
    for name in sorted(a.keys() | b.keys()):
        if a.get(name) == b.get(name):
            same += 1
        elif arm and name in STUBS and name in a and name in b and resolved(*a[name], x) == resolved(*b[name], y):
            through += 1
        else:
            wrong.append(f"section `{name}`")
    code = len(a.get("__TEXT,__text", (0, b""))[1])
    line = f"{same} of {len(a.keys() | b.keys())} sections equal, byte for byte, {code:,} bytes of code among them"
    if through:
        line += f"; {through} equal but for which of two slots for the same function a stub reads"
    return wrong, line


def files(app: Path) -> dict[str, str]:
    return {str(p.relative_to(app)): hashlib.sha256(p.read_bytes()).hexdigest()
            for p in sorted(app.rglob("*")) if p.is_file() and not p.is_symlink()}


def reason(path: str, one: Path, other: Path) -> str | None:
    """Why this file may differ, or None when nothing says it may."""
    if path.endswith("/Info.plist") and (one / path).is_file() and (other / path).is_file():
        a, b = (plistlib.loads((app / path).read_bytes()) for app in (one, other))
        keys = {key for key in a.keys() | b.keys() if a.get(key) != b.get(key)}
        return None if keys - MAY_DIFFER_IN_PLIST else ", ".join(sorted(keys))
    return next((why for pattern, why in MAY_DIFFER.items() if re.fullmatch(pattern, path)), None)


def main() -> int:
    if len(sys.argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    one, other = Path(sys.argv[1]), Path(sys.argv[2])
    good, rows = True, []
    for path, name in EXECUTABLES.items():
        wrong, line = executable(one / path, other / path)
        good &= not wrong
        rows.append(f"| {name} | {'**differs**: ' + ', '.join(wrong) + '. ' if wrong else 'the same. '}{line} |")
    a, b = files(one), files(other)
    differ = [p for p in sorted(a.keys() | b.keys()) if a.get(p) != b.get(p) and p not in EXECUTABLES]
    why = {p: reason(p, one, other) for p in differ}
    unexplained = [p for p in differ if not why[p]]
    good &= not unexplained
    alike = len((a.keys() | b.keys()) - EXECUTABLES.keys()) - len(differ)
    rows.append(f"| the other files | {'**differs**: ' + ', '.join(f'`{p}`' for p in unexplained) + '. ' if unexplained else 'the same. '}"
                f"{alike} files equal |")
    print("The same code." if good else "**Not the same code.**")
    print("\n| | |\n|---|---|")
    print("\n".join(rows))
    print("\nDifferent on purpose:\n")
    for path in differ:
        if why[path]:
            print(f"- `{path}`: {why[path]}")
    return 0 if good else 1


if __name__ == "__main__":
    sys.exit(main())
