"""The app a probe opens is a dev build, never a copy of the real Lun.

A build under Lun's own identifier (what goes in a DMG) is the browser to
macOS wherever it lies, and opening one, even hidden, has Launch Services
keep it: a link clicked in another app then goes to it instead of the Lun
in Applications, and is lost in its test world. Every probe opens
build/Lun.app through here, or asks here first.
"""

import plistlib
import sys
from pathlib import Path

OWN = "com.lunbrowser.lun"
DEV = "com.lunbrowser.lun.dev"


def identifier(app) -> str:
    """The bundle identifier of the app at `app`, or "" if there is none."""
    try:
        return plistlib.loads((Path(app) / "Contents" / "Info.plist").read_bytes()).get("CFBundleIdentifier", "")
    except (OSError, plistlib.InvalidFileException):
        return ""


def check(app) -> None:
    """Stops the probe rather than open a copy of the real Lun."""
    if identifier(app) == OWN:
        sys.exit(f"{app} has Lun's own identifier ({OWN}): opened, it takes the links meant for the Lun "
                 "in Applications. Build a dev build first (./build.sh) and run this again.")


def webkit(app) -> str:
    """Where WebKit keeps the stores of the app at `app`: a folder named
    for its identifier."""
    return str(Path.home() / "Library" / "WebKit" / (identifier(app) or DEV))
