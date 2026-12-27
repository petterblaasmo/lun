# Sync cases

How two devices' lists are put together, as JSON the tests of both apps can
run. The rules are in [SYNC.md](../../SYNC.md); a case is one of them with
the answer written out. The Mac runs them in `Tests/SearchTests/SyncCasesTests.swift`.

| File | Lists of |
| --- | --- |
| `bookmarks.json` | `Bookmark` |
| `pins.json` | `PinDef`: one space's |
| `pinfolders.json` | `PinFolder`: one space's |
| `spaces.json` | `Space` |

Each file is a list of cases, and a case has all of these and nothing else:

| Key | |
| --- | --- |
| `name` | What it shows. One of its own in the file. |
| `base` | The list iCloud last had as far as this device knows. `null`: none known. |
| `ours` | This device's list. |
| `theirs` | The list that came from iCloud. |
| `theirsNewer` | Whether `theirs` has the later `at`. |
| `merged` | The record as this device writes it afterwards. |
| `pins` | `pinfolders.json` only: the ids of the pins the space has. |

- **`merged` the same as `theirs`**: nothing goes up.
- **`base` null**: joining comes to the same as merging, so a runner checks
  both.
- **The order counts**, in every list and in `children`.
- **Compare the JSON**, not what the app decoded: with the keys sorted, as
  both apps write it. Then a field nobody knows (`shade` in some cases) has
  to be there, a `null` too (a pin's `listed` and `folder`, once cleared),
  and an absent key has to be absent.
- **Bookmarks** are whole trees, before they are cut into records.
- **Spaces** are what the merge gives. A Mac that still has Personal's home
  in `…0001` puts that space back afterwards.

A rule changes in SYNC.md first, then here, then in the apps. Write `merged`
from the page, never from what the code gave.
