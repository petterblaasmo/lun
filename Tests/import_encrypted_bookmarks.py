#!/usr/bin/env python3
"""Brave's encrypted bookmarks (#1570), brought into a hidden probe.

Build first (`./build.sh`), then
`/usr/bin/python3 Tests/import_encrypted_bookmarks.py`.

A made-up Brave profile in this world's own Import/ folder (Chromium.base):
"EncryptedBookmarks2" as Brave 1.101 and later writes it (v10, AES-128-CBC,
the SHA-256 of the JSON before the JSON) and the out-of-date "Bookmarks" it
leaves beside it. The key comes from the profile's own "Safe Storage" file,
never the keychain. No window is shown.

LUN_PICTURES keeps a picture of the import sheet, light and dark.
"""
import hashlib
import json
import os
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("import-encrypted-bookmarks")
PICTURES = os.environ.get("LUN_PICTURES")
KEY = "brave-key"


def marks(*names):
    kids = [{"type": "url", "name": name, "url": f"https://{name.lower()}.example/"} for name in names]
    return json.dumps({"roots": {"bookmark_bar": {"children": kids}, "other": {"children": []}}}).encode()


def wrapped(plain, passphrase):
    """v10 + AES-128-CBC under sixteen spaces, the content's hash first."""
    key = hashlib.pbkdf2_hmac("sha1", passphrase.encode(), b"saltysalt", 1003, 16)
    return b"v10" + subprocess.run(["openssl", "enc", "-aes-128-cbc", "-K", key.hex(), "-iv", "20" * 16],
                                   input=hashlib.sha256(plain).digest() + plain, capture_output=True, check=True).stdout


def main():
    t = sv.T()
    try:
        sv.setup()
        root = Path(sv.SUPPORT) / "Import/BraveSoftware/Brave-Browser"
        profile = root / "Default"
        profile.mkdir(parents=True)
        (profile / "Bookmarks").write_bytes(marks("Stale"))
        (profile / "EncryptedBookmarks2").write_bytes(wrapped(marks("Kettle", "Harbour", "Atlas"), KEY))
        sv.launch()

        seen = sv.cmd({"do": "import-preview"})
        counts = next(b["counts"] for b in seen["browsers"] if b["name"] == "Brave")
        t.ok("the sheet knows they are there, and doesn't count the old ones", counts["bookmarks"] == 0 and counts.get("marksAskKey") is True, counts)
        t.ok("counting asked for no key", seen.get("keyAskedEver") == 0, seen.get("keyAskedEver"))

        if PICTURES:
            os.makedirs(PICTURES, exist_ok=True)
            sv.cmd({"do": "resize", "width": 900, "height": 760, "steps": 1})
            sv.page("page")
            for look in ("light", "dark"):
                sv.cmd({"do": "ui", "look": look, "import": "Brave"}); time.sleep(1.5)
                sv.cmd({"do": "layershot", "path": f"{PICTURES}/brave-{look}", "frames": 1, "stage": True, "wide": True})
            sv.cmd({"do": "ui", "look": "light", "import": "off"}); time.sleep(0.5)

        out = sv.cmd({"do": "import", "from": "Brave", "what": ["bookmarks"]}).get("bookmarks", {})
        t.ok("with no key, nothing comes, the old ones least of all", out.get("added") == 0 and out.get("total") == 0, out)

        (root / "Safe Storage").write_text(KEY)
        out = sv.cmd({"do": "import", "from": "Brave", "what": ["bookmarks"]}).get("bookmarks", {})
        t.ok("with the key, the current ones came", out.get("added") == 3 and "Stale" not in json.dumps(out), out)
        out = sv.cmd({"do": "import", "from": "Brave", "what": ["bookmarks"]}).get("bookmarks", {})
        t.ok("and not twice", out.get("added") == 0 and out.get("already") == 3, out)
    finally:
        t.done()
        sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
