#!/usr/bin/env python3
"""⌘Z undoes a split and a divider let go (#1569), pressed as a key in a
hidden probe.

Build first (`./build.sh`), then `python3 Tests/undo_split.py`. The split
suite's harness: started hidden, nothing shown, everything removed
afterwards. ⌘Z goes through the window's own key handling with the page
holding the keyboard (`keyeq`), as undo_reopens.py presses it, or with the
caret in the app's own field ("field").

Checked: the key takes a pair apart with both tabs open, puts the sizes
back, and takes away the empty page ⌥⌘N made, from the field it has the
caret in. A close after the split is undone first, back into it. Text typed
since is undone in the page's text box or the app's field, the split left,
and a page that takes ⌘Z for itself keeps it.
What each way of making a split leaves behind is in SplitUndoTests.
"""
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402
import undo_reopens as ur  # noqa: E402

sv.use("undo-split")
t = sv.T()


def undo(**f):
    a = sv.cmd({"do": "keyeq", "code": ur.Z, "chars": "z", **f})
    time.sleep(0.6)
    return a


def splits(): return [(s["tabs"], [round(x, 2) for x in s["sizes"]]) for s in sv.sp("state")["splits"]]
def row(): return sv.order(sv.sp("state"))
def front(): return sv.sp("state")["activeID"]


def main():
    try:
        sv.setup(splitView=True, sidebar=True)
        sv.launch()
        a, b, c = [sv.page(n) for n in ("a", "b", "c")]
        for x in sv.sp("state")["tabs"]:
            if x["blank"]:
                sv.sp("close", id=x["id"])
        sv.sp("select", id=a)
        time.sleep(0.4)
        before = row()

        sv.sp("openIn", id=c)
        time.sleep(0.5)
        t.ok("a and c side by side", splits() == [([a, c], [0.5, 0.5])], splits())
        said = undo()
        t.ok("⌘Z takes them apart", splits() == [], (said, splits()))
        t.ok("…both open, where they were, a in front", row() == before and front() == a, (row(), before, front()))
        t.ok("…and says so", said.get("announced") == "Split undone", said)
        undo()
        t.ok("once only: a second ⌘Z changes nothing", row() == before and splits() == [])

        sv.sp("openIn", id=c)
        id = sv.sp("state")["splits"][0]["id"]
        sv.sp("sizes", split=id, sizes=[0.7, 0.3])
        said = undo()
        t.ok("⌘Z puts the divider back", splits() == [([a, c], [0.5, 0.5])], (said, splits()))
        t.ok("…and says so", said.get("announced") == "Resize undone", said)

        # Closed since: the close is the last thing done.
        sv.sp("close", id=c)
        time.sleep(0.4)
        undo()
        now = splits()
        t.ok("a half closed since comes back beside the other", len(now) == 1 and now[0][0][0] == a and len(row()) == 3, (now, row()))
        undo()
        t.ok("…and stays there for another ⌘Z", splits() == now, splits())
        c = now[0][0][1]
        sv.sp("detach", id=a)
        sv.sp("select", id=a)
        before = row()

        # Typed in the page since.
        sv.ev(c, "document.body.innerHTML = '<input id=i>'; document.getElementById('i').focus(); true")
        sv.sp("openIn", id=c)
        time.sleep(0.5)
        sv.ev(c, "document.getElementById('i').focus(); true")
        sv.cmd({"do": "keyeq", "code": 7, "chars": "x"})
        sv.ev(c, "document.execCommand('insertText', false, 'words'); true")
        said = undo()
        t.ok("typed in a page since: ⌘Z is the page's", splits() == [([a, c], [0.5, 0.5])], (said, splits()))
        # A page with an undo of its own, a drawing or a document, has the key.
        sv.ev(c, "document.activeElement.blur();"
                 " addEventListener('keydown', e => { if (e.metaKey && e.key === 'z') e.preventDefault(); }); true")
        id = sv.sp("state")["splits"][0]["id"]
        sv.sp("sizes", split=id, sizes=[0.6, 0.4])
        said = undo()
        t.ok("a page that takes ⌘Z keeps it", splits() == [([a, c], [0.6, 0.4])] and said["firstPass"] == "page", (said, splits()))
        sv.sp("detach", id=a)
        sv.sp("select", id=a)
        before = row()

        # ⌥⌘N: the caret is in the empty page's own field.
        sv.sp("start")
        time.sleep(0.8)
        t.ok("⌥⌘N: an empty page beside a", len(splits()) == 1 and len(row()) == len(before) + 1, splits())
        said = undo(field=True)
        t.ok("⌘Z from its field takes it away again", splits() == [] and row() == before and front() == a, (said, row(), before))
        sv.sp("start")
        time.sleep(0.8)
        sv.cmd({"do": "keyeq", "field": True, "plain": True, "code": 7, "chars": "x"})
        said = undo(field=True)
        t.ok("a letter typed in it: ⌘Z is the field's", said["firstPass"] == "field" and len(splits()) == 1, (said, splits()))
    finally:
        t.done()
        sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
