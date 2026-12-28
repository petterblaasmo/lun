#!/usr/bin/env python3
"""What the Chrome Web Store has of the four password managers Lun tests
every night: which version, and the package itself.

    python3 scripts/password_manager_store.py    the current version of each

Read by Tests/password_managers.py. Asked the way Lun asks for an extension
you add (Crx.swift): as the Chrome version Lun says it is, and as somebody
who pressed a button, since the store gives a background check an older
answer while a new version is being rolled out. Nothing is said about who
asks, and nothing here signs in.

A package is only ever data to this script: its hash is held against the one
the store gave, and it is saved, never opened. Lun unpacks it, after checking
the signature against the extension's id as it does for everybody.
"""

from __future__ import annotations

import hashlib
import re
import sys
import urllib.error
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BASE = "https://clients2.google.com/service/update2/crx"
PAGE = "https://chromewebstore.google.com/detail/"
# Where the store may send for a package.
HOSTS = ("clients2.google.com", "clients2.googleusercontent.com")
# A package is 14 to 35 MB (Dec 2026).
MOST = 200_000_000
TRIES = 3


@dataclass(frozen=True)
class Manager:
    key: str
    name: str
    # Its id in the store. 27 Dec 2026: each one's store page has the name
    # below, and 1Password's and Proton's own download pages link to it.
    id: str

    @property
    def page(self) -> str:
        return PAGE + self.id


MANAGERS = (
    Manager("1password", "1Password", "aeblfdkhhhdcdjpifhhbdiojplfjncoa"),
    Manager("bitwarden", "Bitwarden", "nngceckbapebfimnlniiiahkandclblb"),
    Manager("protonpass", "Proton Pass", "ghmbeldphafepmbegfdlkpapadhbakde"),
    Manager("dashlane", "Dashlane", "fdjamakpfbbddfjaooikfcpapjohcfmg"),
)


class Unreachable(Exception):
    """The store didn't answer, or not with a package: nothing to test, and
    nothing to blame Lun for."""


@dataclass(frozen=True)
class Offer:
    version: str
    address: str
    sha256: str


def chrome_version() -> str:
    """The Chrome Lun tells the store it is, read from Lun's own source."""
    found = re.search(r'static let chromeVersion = "([\d.]+)"', (ROOT / "Sources/Search/Crx.swift").read_text())
    if not found:
        raise SystemExit("Crx.swift no longer names chromeVersion: scripts/password_manager_store.py reads it there")
    return found.group(1)


def question(id: str, chrome: str) -> str:
    """The address that says which version the store has of `id`."""
    return BASE + "?" + urllib.parse.urlencode({
        "response": "updatecheck", "os": "mac", "prod": "chromecrx", "prodversion": chrome,
        "acceptformat": "crx3", "x": f"id={id}&v=0&installsource=ondemand&uc",
    })


def offer(answer: str | bytes, id: str) -> Offer:
    """The store's answer about `id`, or Unreachable with what is wrong with
    it: taken down, no version for this Chrome, or not the store's XML."""
    try:
        root = ET.fromstring(answer)
    except ET.ParseError as error:
        raise Unreachable(f"the store's answer isn't XML: {error}") from None
    apps = [node for node in root.iter() if node.tag.rpartition("}")[2] == "app" and node.get("appid") == id]
    if not apps:
        raise Unreachable("the store's answer doesn't name it")
    app = apps[0]
    if app.get("status") != "ok":
        raise Unreachable(f"the store says {app.get('status')}")
    check = next((node for node in app if node.tag.rpartition("}")[2] == "updatecheck"), None)
    if check is None or check.get("status") != "ok":
        raise Unreachable(f"the store offers no version ({check.get('status') if check is not None else 'no answer'})")
    version, address, sha256 = (check.get(name) or "" for name in ("version", "codebase", "hash_sha256"))
    if not re.fullmatch(r"\d+(\.\d+){0,3}", version):
        raise Unreachable(f"the store's version isn't one: {version[:40]!r}")
    parts = urllib.parse.urlsplit(address)
    if parts.scheme != "https" or parts.hostname not in HOSTS:
        raise Unreachable(f"the package isn't at the store: {parts.hostname}")
    if not re.fullmatch(r"[0-9a-f]{64}", sha256):
        raise Unreachable("the store gave no hash for the package")
    return Offer(version, address, sha256)


def same_version(one: str, other: str) -> bool:
    """Whether two versions are the same one, as Chrome counts: a part left
    out is a 0 (the store says 1.46.0 of what a package calls 1.46.0.0)."""
    def parts(version: str) -> list[int]:
        numbers = [int(n) for n in version.split(".")]
        while numbers and numbers[-1] == 0:
            numbers.pop()
        return numbers
    try:
        return parts(one) == parts(other)
    except ValueError:
        return False


def fetch(address: str, limit: int = MOST) -> bytes:
    """What is at `address`, tried a few times."""
    said = ""
    for _ in range(TRIES):
        try:
            with urllib.request.urlopen(address, timeout=60) as reply:
                data = reply.read(limit + 1)
            if len(data) > limit:
                raise Unreachable(f"over {limit} bytes")
            return data
        except (urllib.error.URLError, OSError) as error:
            said = str(error)
    raise Unreachable(said)


def current(manager: Manager) -> Offer:
    return offer(fetch(question(manager.id, chrome_version()), 1_000_000), manager.id)


def download(found: Offer, folder: Path) -> Path:
    """The package, saved alone in `folder`, a new one, once its hash is the
    one the store gave."""
    data = fetch(found.address)
    if hashlib.sha256(data).hexdigest() != found.sha256:
        raise Unreachable("the package isn't the one the store described (its hash differs)")
    folder.mkdir(parents=True)
    path = folder / "package.crx"
    path.write_bytes(data)
    return path


if __name__ == "__main__":
    missing = 0
    for manager in MANAGERS:
        try:
            print(f"{manager.name:12} {current(manager).version}")
        except Unreachable as error:
            missing += 1
            print(f"{manager.name:12} couldn't be asked about: {error}")
    sys.exit(1 if missing else 0)
