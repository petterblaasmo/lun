#!/usr/bin/env python3
"""Tabs picked in the column (⌘- or ⇧-click), then ⇧⌘C: every picked tab's
address is copied, one per line in tab order, as the right-click menu's Copy
Addresses does, not only the page in front's (#1386, upstream Search #2337).

Build first (`./build.sh`), then `python3 Tests/copy_picked_addresses.py`. It
uses the split suite's harness: started hidden, no window made or shown,
everything removed afterwards. `split pick` makes the ⌘-clicks the column
makes, and ⇧⌘C is pressed as a real key. From the first `copyaddress` on, the
app copies to a pasteboard of the bench's own (Browser.addressBoard), which
`copyaddress` reads: the Mac's clipboard is never touched. `copyaddress` by
"button" and "menu" run what the address row's link button and the right-click
menu's item run.
"""
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

# A world of its own (see use()).
sv.use("copy-picked")


def by(how): return sv.cmd({"do": "copyaddress", "by": how})
def names(text): return [x.rsplit("/", 1)[-1] for x in text.split("\n")]


def key():
    by("read")  # empties the board, and has ⇧⌘C copy there
    sv.cmd({"do": "press", "code": 8, "chars": "C", "mods": ["cmd", "shift"]})
    # The page has its turn at the key first, and hands it back in its time.
    for _ in range(25):
        time.sleep(0.2)
        got = by("read")["copied"]
        if got: return got
    return ""


def case(t):
    sv.setup(sidebar=True, **{"tabs.groups": False}); sv.launch()
    a = sv.page("a"); b = sv.page("b"); c = sv.page("c"); d = sv.page("d")
    sv.sp("select", id=b)
    got = key()
    t.ok("nothing picked: ⇧⌘C copies the page in front", names(got) == ["b"], got)

    # Picked out of order; b, in front, is picked by the first ⌘-click.
    st = sv.sp("pick", ids=[b, d, a])
    t.ok("picked: a, b and d", sorted(st["selected"]) == sorted([a, b, d]), st["selected"])
    got = key()
    t.ok("⇧⌘C copies a, b and d, in tab order", names(got) == ["a", "b", "d"], got)
    said = sv.sp("state")
    t.ok("it says how many", said["announced"] == "3 addresses copied", said["announced"])
    t.ok("the pick stays, b in front", sorted(said["selected"]) == sorted([a, b, d]) and said["activeID"] == b,
         (said["selected"], said["activeID"]))
    menu = by("menu")["copied"]
    t.ok("the same text as Copy Addresses", got == menu, (got, menu))
    got = by("button")["copied"]
    t.ok("the link button copies only its page", names(got) == ["b"], got)

    # `pick` ⌘-clicks the one in front out again when it isn't asked for.
    st = sv.sp("pick", ids=[a, c])
    t.ok("picked: a and c, not b in front", sorted(st["selected"]) == sorted([a, c]) and st["activeID"] == b,
         (st["selected"], st["activeID"]))
    got = key()
    t.ok("⇧⌘C copies a and c, not b", names(got) == ["a", "c"], got)

    sv.sp("select", id=c)
    got = key()
    t.ok("the pick gone: the page in front again", names(got) == ["c"], got)


def main():
    t = sv.T()
    try:
        case(t)
    except Exception as error:
        t.ok("ran to the end", False, error)
    finally:
        sv.finish()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
