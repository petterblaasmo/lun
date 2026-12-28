# Sync

How Lun on the Mac and Lun on the iPhone
([petterblaasmo/lun-ios](https://github.com/petterblaasmo/lun-ios)) share
open tabs, the places a Mac visited last, pins, bookmarks and a few settings
through iCloud. An iPad runs the iPhone's app, and is meant by "the iPhone"
here.

This is the only copy of the page; the iPhone's repository links to it. A
change to a shape or a rule is made here first, then in the apps. What the
iPhone doesn't do yet says so: "(Mac; the iPhone should)". How two lists are
put together is in `Tests/sync-cases` too, as JSON for the tests of both apps
to run: the Mac's do, the iPhone's should.

For now (since 29 Nov 2026) neither app starts it by itself: each only where
somebody turned its switch on, in a build that can sync ("Sync with iCloud"
in Settings, on the Mac in the welcome too, where it starts off). A choice
made on a Mac in a build that couldn't sync is not taken up, nor is a switch
left on by an iPhone build from before (`SyncDefault.asksFirst` in both).
Until two devices have been tried against iCloud. A device that has it off
simply doesn't take part.

## Where

- CloudKit container `iCloud.com.lunbrowser.lun`, the **private**
  database: the person's own iCloud. Nothing goes through a server of ours.
  Nobody who makes Lun can read it, and with Advanced Data Protection on for
  the person's Apple Account, neither can Apple.
- One custom zone: `Search` (owner: current user).
- `CKSyncEngine` on both sides (iOS 17+, macOS 14+).
- CloudKit environment: **Production** on both, debug builds included, so
  every build sees the same data. (The schema is created in Development
  once, then deployed to Production in the CloudKit Console.)
- Only the **Personal** profile syncs, on the Mac and on the iPhone. Other
  profiles stay on their device. The iPhone sends Personal's tabs also while
  another profile is in front.

## Records

One record type, `Item`. Its record name says what it holds:

| Record name | Holds (JSON) | Written by |
|---|---|---|
| `device.<device-uuid>` | `DeviceTabs`: this device's open tabs | that device only |
| `history.<device-uuid>` | `DeviceHistory`: the places this Mac visited last | that Mac only |
| `pins.<space-uuid>` | `[PinDef]`: one space's pins, in order | any device |
| `bookmarks` | `[Bookmark]`: the whole tree, or its first part (see "Big bookmark lists") | any device |
| `bookmarks.2`, `bookmarks.3`… | `[Bookmark]`: the next parts of a tree too big for one record | any device |
| `spaces` | `[Space]`: the Mac's spaces | the Mac |
| `pinfolders.<space-uuid>` | `[PinFolder]`: one space's pin folders (see "Pin folders") | any device; today the Mac |
| `settings` | `SharedSettings` | any device |

Fields of every `Item`:

- `encryptedValues["data"]`: `Data`, the JSON. End-to-end encrypted once the
  person has Advanced Data Protection on. Without it, Apple holds the keys
  ([Apple](https://support.apple.com/102651)).
- `at`: `Date`, when the device that wrote it changed it. Not encrypted;
  it says nothing about the content.

No other fields, ever: a field in production can't be taken back. New
things get new record names, not new fields.

## Shapes

The Mac's own `Codable` types, so its files and the records are the same
JSON. Unknown keys are ignored on read; missing optional keys are nil.

```
PinDef         { id: UUID, letter: String, home: String, title: String, titled: Bool?, name: String?,
                 listed: Bool?, folder: UUID?, pair: UUID? }
PinFolder      { id: UUID, name: String, parent: UUID?, feed: String?, pinsAbove: [UUID]? }
Bookmark       { id: UUID, title: String, url: String?, children: [Bookmark]? }   // url nil = folder
Space          { id: UUID, name: String, colour: Int, icon: String?, ownColour: String?, gradient: SpaceGradient?,
                 strength: String?, dial: Double?, grain: Double?, appearance: String?, sharesSignIns: Bool? }
SpaceGradient  { colours: [String], angle: Double, grain: Bool }
DeviceTabs     { name: String, platform: "ios" | "macos", at: Date, tabs: [Page], groups: [Group]? }
Page           { url: String, title: String, group: UUID? }
Group          { id: UUID, name: String, colour: Int?, collapsed: Bool?, parent: UUID? }
DeviceHistory  { name: String, at: Date, places: [Place] }
Place          { url: String, title: String, count: Int, last: Date }
SharedSettings { engine: String?, custom: String?, suggest: String?, look: String? }   // Engine / Look raw values
```

- Dates are JSONEncoder's default (seconds since 2001, a number).
- **`…0001`** below is `00000000-0000-0000-0000-000000000001`, the space a new
  Mac install starts with and the one there was before spaces. It needn't be
  the first in `spaces`, nor in it at all: on the Mac any space can be moved,
  and any but the only one deleted. With this one gone, Personal's home is
  another.
- The iPhone shows the pins of one space: the first in `spaces`, unless
  another is chosen (`…0001`, until it has read a `spaces`). With its "Pins
  from the Mac" off it neither shows nor writes any.
- `DeviceTabs.tabs`: ordinary web pages only, no pinned tabs (pins travel as
  pins), **never private tabs**. The Mac sends every window's tabs of every
  space as one list.
- `DeviceTabs.groups` and `tabs[].group` (optional, from the Mac): the tab
  groups the open tabs are in, by name, colour number and folded state, and
  the group holding each (`parent`, absent at the top); a group's tabs are the
  pages naming it, in `tabs`' order. Both are absent when no tab is in a
  group, or groups are off there. A device that doesn't know them, as the
  iPhone, reads the tabs in one list; only a device's own app ever writes its
  `device.` record, so nothing else can drop them. A `group` the list doesn't
  have means none.
- `DeviceTabs.name`: on the Mac the computer's name, as the person knows it;
  on the iPhone "iPhone" or "iPad". The other side shows it ("On Drice's
  MacBook Pro"). `at` is when the list was written; a device writes again only
  when `tabs`, `groups` or `name` changed, never for `at` alone.
- **Fields a device doesn't know ride along.** A pin, a folder, a bookmark, a
  space or `settings` may carry more than the fields above, or than a device
  knows (the iPhone doesn't know a pin's `titled` and `pair`). A device that
  writes one starts from the last version it read and changes only the fields
  it owns; anything else is kept as it was. The iPhone does for pins, and
  should for bookmarks (lun-ios#134) and `settings`.
- `PinDef.listed` and `PinDef.folder` (optional, from the Mac): the pin is a
  row rather than a square, and the pin folder that holds it (see "Pin
  folders"). A list in which no pin has either says nothing of rows: it came
  from a device that has none, and the Mac keeps how it shows its own. In any
  other, a pin without them is a square, in no folder. So one that is cleared
  is written as JSON `null`, read as absent: with the last row made a square
  the list would otherwise say nothing. Left out of a pin that never had them.
- `PinDef.pair` (optional, from the Mac): the pins of one split view, pinned
  as a split, have the same `pair`. Only which pins share one counts: a Mac's
  windows give a split new ids, so a record keeps the one it has while the
  same pins are in it. The iPhone keeps it untouched and shows each as a pin
  of its own.
- `PinDef.stacked` (optional, from the Mac): `true` on every pin of a split
  whose pages lie one above the other, the first pin's on top. Left out,
  they are side by side.
- `PinDef.pairName` (optional, from the Mac): that split's own name, the
  same on every pin of it; without it the split has none. It counts only
  when all the pins sharing a `pair` carry the same one: a device that
  doesn't know it keeps it on a pin it takes out of its split.
- A pin's `title` is the one it was pinned with; a device doesn't rewrite it
  from the page's current title. `titled` (optional, from the Mac) says it is
  the pin's own; without it the Mac takes the title once more from the page
  the pin was made at.
- `Space.sharesSignIns` is taken with a space a Mac doesn't have, and never
  changes one it has. The iPhone reads a space's `id`, `name` and `icon`.
- Engine values: `google duckduckgo bing ecosia startpage kagi brave qwant
  custom`. Look values: `light dark system`. An unknown value is ignored.
- `DeviceHistory.places` (from the Mac since 0.3.1): the Mac's newest places,
  newest first, at most 500; ordinary web pages only, never a private tab's,
  and only the Personal profile's shared history (never a space signed out of
  the others). `count` is how many times it was visited there, `last` when
  last. Only that device writes it, at most every five minutes while browsing
  and at once when its history is cleared (then with fewer places, or none).
  The other Macs read it and offer its places in the address field ("Visited
  on …"); they never merge it into their own history, so a clearing on one
  device can't come back from another. A device clearing its history also
  stops offering the other devices' places from that time, on itself. The
  iPhone neither writes nor reads the record.
- `SharedSettings.suggest`: a custom engine's suggestions address, optional:
  https, with `%s` where the words go. Empty or absent, and a custom engine
  has none, as before. It may be on a different host than `custom`.

## Big bookmark lists

A record can't be over about 1 MB (CloudKit), and a big import (a few
thousand pages) is past that: the save fails and nothing goes up. So a big
tree goes up in parts:

- `bookmarks` is always the first part, in the shape it always had: a list
  of `Bookmark`. The next parts are `bookmarks.2`, `bookmarks.3`…, the same
  shape. A tree that fits is the one `bookmarks` record.
- The tree is cut in reading order (depth first), each part filled up to
  **700,000 bytes** (compact JSON, sorted keys, slashes unescaped) before
  the next starts. A folder that continues in the next part is there again,
  with the **same `id` and `title`** and the rest of its children.
- **When to cut.** A tree is first cut over 900,000 bytes, because a Lun that
  knows only `bookmarks` shows only what is in the first part; one that is
  already in parts is cut over 700,000.
- **Reading.** A device reads **every** `bookmarks` / `bookmarks.N` record it
  has as one tree: parts in numeric order, folders with the same `id` merged,
  a bookmark that is in two parts once. The records of one fetch are read
  together, never one after the other.
- **Writing.** A device sends only the parts whose JSON differs from the last
  it wrote or read, and nothing when its tree equals the tree the records
  say, however they were cut (so two devices that cut a little differently
  never answer each other forever). When the tree gets shorter the parts
  above the last one are written as an empty list (`[]`), and a reader takes
  one another device deleted the same way. A save over a version the writer
  hasn't read is refused; a deletion isn't, and would take what another
  device had just put there.
- A part missing between two others, or one that can't be read, says
  nothing about what was in it: nothing is taken for deleted.
- **The iPhone at 0.6.0** cuts a tree over 700,000 bytes whether or not it is
  in parts, reads the records of a fetch one after the other, and deletes the
  parts above the last. lun-ios#134 gives it the rules above.

## Pin folders

A space's pinned rows can be in folders, as in Arc's pinned list; folders
hold rows and other folders. Which folder a pin is in is the pin's own
(`PinDef.folder`, in `pins.<space>`); the folders themselves are in
`pinfolders.<space>`. The iPhone draws them, and writes none yet.

- **Only rows go in a folder.** A pin with `listed` true and a `folder`
  is drawn in that folder; a square (`listed` absent or false) is drawn
  with the squares, whatever its `folder` says. A pin naming a folder the
  record doesn't have, or a live folder, is at the top of the rows.
- **The tree as it can be trusted.** A folder whose `parent` is missing,
  is itself, is a live folder, or would hold itself through others (a
  loop) is at the top. A second folder with an id already seen is
  ignored.
- **Order (`pinsAbove`).** At each level the pins keep their own order,
  the rows' order in `pins.<space>`; the folders keep theirs, the
  record's. Each folder stands under the last of its `pinsAbove` (the pins
  of its level drawn above it) still in that level, and never above the
  folder before it. A folder with none, or `pinsAbove` absent, is above
  every pin of its level.
- **Live folders (`feed`).** A folder with a `feed` (a web feed's
  address) is filled from that feed, not by hand: it holds no pin and no
  folder. Its posts are fetched by each device itself and never written to
  the record. A device that can't show them may show the folder as a line
  that opens the feed's address.
- **Each device's own:** whether a folder is folded, and a live folder's
  posts. Neither is in the record.
- **Writing it.** A device merges the record by folder `id` (below) and keeps
  the keys it doesn't know. Joining, iCloud's folders come first, then this
  device's not already there by `id`. An empty `pinfolders.<space>` is nothing
  (see "Nothing is never where a device starts").

## Rules

- **Latest wins, per record**, but for `spaces`, `pins.<space>`,
  `pinfolders.<space>` and `bookmarks`, which are merged (below). A change
  sets `at` to now or, if that is later, a second after the version it goes
  over, so a device whose clock is behind is heard (Mac; the iPhone should:
  it sets it to now). A version of a merged record that iCloud took before
  the one the device last read or wrote (a fetch that set out before its own
  save landed) is passed over: what the device just added isn't in it, and
  nobody deleted it. A record that arrives with an older `at` than the local
  one is ignored and the local one is sent again. A `serverRecordChanged`
  conflict keeps whichever has the newer `at`. Not while the device is still
  joining for that record (below).
- **`spaces` merges space by space (Mac).** A `spaces` list from another
  device, fetched or handed back with a `serverRecordChanged` conflict, is
  met with the Mac's own against the list iCloud last had as far as the Mac
  knows (the last one it read, or the last one iCloud took from it; on a Mac
  updated from 0.1.12, the last list it read or wrote, unless that one is
  still unsent): a space made on either side stays, one deleted on either
  side goes, changed on the other or not, one changed on one side keeps that
  change, and one changed on both is the newer list's, the whole of it. The
  order is that of the side that moved them, and the other device's when both
  did. When that differs from the list that came, it goes up, stamped now.
  The record's shape is unchanged; the iPhone never writes `spaces`. A
  deleted space brought back on the Mac (File › Bring Back a Space) is a new
  one: it, its pins and its pin folders have new `id`s.
  - **A lost list deletes nothing.** When **two or more** of the spaces the
    Mac has are in that list iCloud last had and missing from the one that
    comes (`…0001` never counts), or it has no spaces at all, it was lost.
    What it adds and changes is taken, nothing is deleted, the order stays
    the Mac's, and the Mac's list goes up again, stamped after the one that
    came. One space missing was deleted, also when that leaves `…0001`
    alone.
  - **Two deletions never leave none.** With one deleted on each Mac, and no
    other, the list would be empty: both stay, on both, with their pins.
  - The price: two spaces deleted while another Mac was away, or faster than
    it reads, come back from that Mac. They are deleted again one at a time.
  - **`…0001`, deleted on one Mac, comes back from another.** Deleting it
    moves Personal's home on that Mac alone. A Mac with its home still there
    takes the rest of the list, keeps `…0001` and sends it up again, so it is
    back on both, with its pins. It is gone once it has been deleted on each.
    A known limit: nothing is lost by it.
- **Pins and pin folders merge one by one (Mac; the iPhone should).** Taking
  the latest list whole lost a pin made on a device that was offline, and
  closed its page, when another device changed any pin of that space after
  it. A `pins.<space>` or `pinfolders.<space>` from another device, fetched
  or handed back with a `serverRecordChanged` conflict, is met with the
  device's own by `id`, against its **base**, as bookmarks are (below): the
  list iCloud last had as far as the device knows, per record.
  - What either side added stays. What is in the base, missing on one side
    and unchanged on the other was unpinned or deleted, and goes. A change
    beats that; a pin's `title` alone is none, nor is a place in the order or
    a folder's `pinsAbove`.
  - Of a pin, each of these is a change of its own: its page (`home` with
    `title`; another `home` beats a new title for the old one), its
    `letter`, its `name`, where it is (`listed` with `folder`), its split
    (which pins share its `pair`, never the id alone, with the split's
    `size`, `stacked` and `pairName`). Of a folder: its
    `name`, its `parent`, its `feed`, its `pinsAbove`. One changed on both
    sides is the newer list's. The order is the newer list's, unless only the
    other side moved things about; the other side's new ones come after the
    one they follow there.
  - The same page pinned on both sides since the base is one pin, the one
    from iCloud: one for one, so a page pinned twice on one side stays twice.
    An open tab of the other goes over to it.
  - A folder kept with the one holding it deleted is at the top, as is one of
    two each moved into the other.
  - **A lost list takes nothing away**, and **with no base nothing was
    deleted**, as for bookmarks: at least three, and at least half, of the
    base missing (pins by `id` and by address, folders by `id`). A Mac
    updated from 0.6.14 or earlier takes the records it last read or wrote
    as its base, but for those still unsent. At launch its own list is
    tested the same way, and a lost one is filled from the last record.
  - `pinsAbove` that names pins, and none the space has, says nothing about
    where the folder stands: the device keeps its own place and leaves the
    record's as it is. (An older Lun on the Mac named its tabs there, whose
    ids were new at each launch.) Absent is above every pin.
  - When the result differs from the list that came it goes up, stamped as
    any change. The pins of a space the device doesn't have yet are kept,
    and taken whole when the space comes.
- **`bookmarks` merges bookmark by bookmark (Mac; the iPhone should:
  lun-ios#134).** Taking the latest list whole let a phone that had lost its
  own clear every other device's with the one page it bookmarked next (#1743).
  A list from another device, fetched or handed back with a
  `serverRecordChanged` conflict, is met with the device's own against its
  **base**: the list iCloud last had as far as the device knows, kept per
  record between launches (the last one it read, or the last one iCloud took
  from it; never one still on its way up).
  - What either side added stays. What is in the base, missing on one side
    and unchanged on the other was deleted, and goes. An edit or a move
    beats a deletion; what is kept from a deleted folder goes to the top. Two
    folders each moved into the other are as the newer list has them.
  - `title`, `url` and the folder it is in are each a change of their own;
    one changed on both sides is the newer list's. The order is as for pins.
  - The same address bookmarked on both sides since the base is one
    bookmark, the one from iCloud.
  - **A lost list deletes nothing.** When at least **three** bookmarks, and
    at least **half**, of the base are missing from a list that comes (by
    `id` and by address; folders aren't counted), it was lost or is an old
    one. What it adds and changes is taken and nothing is deleted, and a page
    it has under a new `id` stays the one everybody had. An empty list is no
    exception, so emptying a list of three or more on one device doesn't
    empty the others: it comes back there.
  - **With no base nothing was deleted**: joining, sync turned off and on
    again and another account forget the base, and the two lists are added
    together. A device updated from before the base was kept (a Mac's 0.6.11,
    an iPhone's 0.6.0) takes the records it last read or wrote as its base,
    but for one still unsent.
  - When the result differs from the list that came it goes up, stamped now
    or, if that is later, a second after the version it goes over: a device
    that takes the latest whole must take this one, whatever its clock
    says, or it would send its own again. When it doesn't differ nothing
    goes up.
  - **At launch** the same test is made of the device's own list against the
    last one read or written: a lost one, or an empty one, is filled from
    that before anything is sent. Fewer missing were deleted just before the
    app ended.
- **Until every device merges, one of two changes can still be lost.** The
  iPhone takes the latest `pins.<space>` whole, and at 0.6.0 `bookmarks` as
  well. When it and another device have each changed such a list since they
  last met, one of the two changes can go on every device, and none can put
  that right for it. Both sides have to be updated.
- **Copied before sync merges (Mac).** Before its first merge (joining, or
  the first launch of a version that merges pins) and before each one that
  takes a pin or a pin folder away, the Mac copies its files of spaces, pins
  and pin folders to `Backups/synced` in its own folder, the last 30 of
  each, none when the newest is the same. If they can't be copied no pin and
  no folder is taken away. They are cleared as its other `Backups` are, and
  never synced.
- **Kept before sync deletes (Mac; the iPhone should: lun-ios#134).** Before
  bookmarks are taken from a device's list because another device's lacks
  them, the list as it was is written to a file on that device, and if it
  can't be nothing is deleted. The last five are kept, and none is written
  when one of the five already has every bookmark about to go. The Mac's are in
  `Bookmarks Before Sync` in its own folder, as bookmarks pages that Bring
  Things Over › File… reads; the iPhone's are `bookmarks.before-<time>.json`
  beside its `bookmarks.json`, at 0.6.0 one each time, and with nothing held
  back when one can't be written. They are never synced.
- **Joining merges.** Each time sync is turned on, a device fetches first,
  and joins only once that fetch has succeeded: after a failed fetch it writes
  nothing and tries again later. Pins (per space; on the iPhone, the space it
  shows) and bookmarks already on the device are added to what's in iCloud
  (matched by `id`, then by address), and a Mac's spaces and pin folders (by
  `id`), and the union goes up. Settings: iCloud's win. Nothing is written
  over before that first fetch.
- **A join is over, record by record, when iCloud has taken the device's
  first write of it.** That first write (the union a device sends on
  joining, or a record it writes having read none, because iCloud had
  none yet) may cross another device's: two devices turned on at the same
  moment each read iCloud before the other's records are there. Until
  the server accepts it, a version of that record from another device,
  fetched or handed back with a `serverRecordChanged` conflict, is merged
  with the device's own as joining merges, whatever the two stamps say,
  and the union, stamped now, goes up over the version just read. When
  the union is that version, nothing goes up and the join is over for the
  record. From then on the rules above hold. Taking the later stamp here would
  lose everything the other device had, which nobody removed. A device
  keeps which records it is still joining for between launches.
- **Nothing is never where a device starts.** "Nothing" is an empty
  `pins.<space>`, `pinfolders.<space>` or `bookmarks`; a `spaces` that is
  `…0001` alone, as a new install makes it (`name` "Personal", `colour` 0, no
  other field); and `settings` as a new install has them. A device writes
  nothing only over a record it has read or written, and only when the person
  removed the last one on it while the app was running: unpinned the last
  pin, deleted the last bookmark or folder, closed the last other space, put
  the settings back. With nothing and no record it writes no record: a
  missing record reads as nothing. A device that finds nothing of its own
  where the record, as it last read or wrote it, has something (a new
  install's empty store, a file it couldn't read) didn't remove it: it takes
  the record's before it sends anything, as a device joining does. So does
  one whose spaces, pins or folders didn't read and are back as an older copy
  on it had them (the Mac's `Backups`): that list isn't nothing, and is no
  more what it last had. Nothing is stamped like anything else, so sent by
  mistake it is the latest, and takes away all that a reader can't tell for a
  lost list (above): a space with its tabs and sign-ins, up to two pins,
  folders or bookmarks, and on a device that takes a list whole every one.
  Nothing in the record can tell which kind it is. So a removal made just
  before the app quits is stamped and kept then, and sent when it next runs:
  unsent, it would read at that launch as a store that didn't load.
- **What iCloud refuses is offered again (Mac; the iPhone should: it does at
  its next launch).** A save it says no to (a full iCloud, a record too big)
  is let go of by `CKSyncEngine`. The Mac keeps the record as unsent and
  offers it again after 15 minutes, then after twice as long each time, at
  most four hours, and at each launch: always after a fetch, and with the
  `at` it had, so what another device chose since wins. Settings names the
  list until it is in. A save counts for the version that was saved: one of
  an older list doesn't settle a newer one written meanwhile.
- **A version a device can't read isn't written over (Mac; the iPhone
  should).** A `spaces`, `pins.<space>`, `pinfolders.<space>`, `bookmarks` or
  `settings` record whose JSON the app can't decode, or with no `data`, came
  from a newer one.
  The Mac applies nothing from it, keeps its own version unsent, and says so
  in Settings. It sends again once it has read a version it understands: a
  later one, or that same one after an update.
- **No echo.** Each app keeps the last JSON it wrote or read per record, in
  its own canonical encoding (sorted keys), and sends only when the new
  JSON differs.
- **Turning sync off** deletes this device's `device.<uuid>` and a Mac's
  `history.<uuid>`, so its tabs and places leave the other devices.
  Everything else stays.
- **"Delete Lun's data from iCloud"** deletes the zone, for every device.
  A device that sees the zone gone **turns its sync off** (and says why);
  it doesn't recreate the zone or put its data back. What's on each device
  stays. The iPhone does this when a fetch says the zone is gone; when a save
  is refused for it (`zoneNotFound`) it makes the zone and saves again, which
  can put the deleted data back. It must not, and should follow the rest of
  this as the Mac does:
  - **Only a device new to that iCloud makes the zone**: one that has never
    read or written a record there, once its first fetch has succeeded. When
    iCloud won't make it, `zoneNotFound` doesn't mean deleted: sync stays on,
    says why, and asks again as for a refused record. Any other device takes
    back a zone still waiting to be made, in the state kept from an earlier
    run. After another account is signed in to, the device is new again.
  - **Gone** is `zoneNotFound`, and `userDeletedZone` (deleted in iCloud's
    own settings).
  - **Deleted, and made again by another device** while this one was away is
    the same: sync turns off, and nothing goes up. Told by a record no
    device deletes by itself (`spaces`, `settings`, `bookmarks`,
    `pins.<space>`, `pinfolders.<space>`): the server doesn't know one this
    device has read or written (`unknownItem`), or has one created after
    it. The others are deleted by themselves (`device.<uuid>`,
    `history.<uuid>`, `bookmarks.N`), and are sent again as new.
  - **The deletion isn't done until iCloud says so.** Asked for offline, it
    leaves sync off here and the data in iCloud: Settings says it is still
    there, and Delete can be pressed again. It is never tried again by
    itself, as another device may have started again since.
- **Spaces.** A space deleted on the Mac leaves `spaces`. Its `pins.<space>`
  and `pinfolders.<space>` may stay in iCloud; they're ignored. An iPhone
  showing a space that's gone falls back to the first in `spaces`.
- **Pins shown in every space stay on each Mac.** One moved there from a
  space stays in that space's record, by its `id` or as the same `home`, so
  the other devices keep it. It leaves the record when it is unpinned there.
- **Mac only, not in this contract:** the shared pins themselves (above), the
  folder sync (mutually exclusive with this one), a space's downloads folder.
- **A space's proxy stays on this Mac.** It is kept in the Mac's own
  settings and keychain, never on `Space`: nothing of it is in `spaces`.
- **Passwords, site data, private tabs, and history beyond each device's
  own last places: never synced.**

## Where this lives

- Mac, in `Sources/Search`: `ICloudSync.swift` (CloudKit, the shapes, what goes
  up and what comes in, and how spaces merge), `BookmarkMerge.swift` (the
  bookmarks' parts and merge), `PinMerge.swift` (the pins' and pin folders'
  merge), `Backups.swift` and `KeptBookmarks.swift` (the copies made first) and
  `SyncDefault.swift` (who has it on).
- iPhone, in `Sources`: `Sync.swift` (CloudKit, the shapes, bookmarks),
  `SyncRules.swift` (when nothing goes up, and joining), `PinTree.swift` (the
  pin folders) and `SyncDefault.swift`. With lun-ios#134 also
  `BookmarkMerge.swift`, the Mac's file byte for byte, `ICloudMerge.swift`
  (what that stands on), `KeptBookmarks.swift` and `SyncEngine.swift`
  (CloudKit).
- Both: the cases in `Tests/sync-cases`, run on the Mac by `SyncCasesTests`.

## Examples

`device.6F1C…` (an iPhone):

```json
{"at":785164000,"name":"iPhone","platform":"ios","tabs":[{"title":"Example Domain","url":"https://example.com/"}]}
```

`pins.00000000-0000-0000-0000-000000000001`:

```json
[{"home":"https://mail.google.com/","id":"0E4B…","letter":"M","title":"Inbox"},
 {"folder":"…","home":"https://github.com/","id":"7A2D…","letter":"G","listed":true,"title":"GitHub"}]
```

(The second pin is a row in a folder, as only the Mac makes them; the iPhone
shows it so and keeps the fields as they are.)

`bookmarks`:

```json
[{"id":"…","title":"Reading","children":[{"id":"…","title":"Example","url":"https://example.com/"}]},
 {"id":"…","title":"Example","url":"https://example.com/"}]
```

`spaces`:

```json
[{"id":"00000000-0000-0000-0000-000000000001","name":"Personal","colour":0,"icon":"house"},
 {"id":"…","name":"Work","colour":3,"icon":"briefcase"}]
```

`settings`:

```json
{"custom":"","engine":"duckduckgo","look":"system","suggest":""}
```
