# Sync

How Lun on the Mac keeps open tabs, the places it visited last, pins,
bookmarks and a few settings in iCloud, and what an iPhone app would have to follow to share them. There
is no iPhone app yet; the format is written down so one can be made.

On by default on the iPhone and for new Mac installs; existing Mac users
are offered it (the Mac's What's New). Either way it's switched in
Settings ("Sync with iCloud"). A device that has it off simply doesn't
take part.

For now (29 Nov 2026) the Mac starts it only where somebody turned the
switch on, in a build that can sync: off on the welcome, not offered, and
a choice made in a build that couldn't sync is not taken up
(`SyncDefault.asksFirst`). Until two Macs have been tried against iCloud.

## Where

- CloudKit container `iCloud.com.lunbrowser.lun`, the **private**
  database: the person's own iCloud. Nothing goes through a server of ours
  and nobody but the person can read it.
- One custom zone: `Search` (owner: current user).
- `CKSyncEngine` on both sides (iOS 17+, macOS 14+).
- CloudKit environment: **Production** on both, debug builds included, so
  every build sees the same data. (The schema is created in Development
  once, then deployed to Production in the CloudKit Console.)
- On the Mac, only the **Personal** profile syncs. Other profiles stay on
  that Mac.

## Records

One record type, `Item`. Its record name says what it holds:

| Record name | Holds (JSON) | Written by |
|---|---|---|
| `device.<device-uuid>` | `DeviceTabs`: this device's open tabs | that device only |
| `history.<device-uuid>` | `DeviceHistory`: the places this device visited last | that device only |
| `pins.<space-uuid>` | `[PinDef]`: one space's pins, in order | any device |
| `bookmarks` | `[Bookmark]`: the whole tree | any device |
| `spaces` | `[Space]`: the Mac's spaces | the Mac |
| `pinfolders.<space-uuid>` | `[PinFolder]`: one space's pin folders (see "Pin folders") | any device |
| `settings` | `SharedSettings` | any device |

Fields of every `Item`:

- `encryptedValues["data"]`: `Data`, the JSON. End-to-end encrypted.
- `at`: `Date`, when the device that wrote it changed it. Not encrypted;
  it says nothing about the content.

No other fields, ever: a field in production can't be taken back. New
things get new record names, not new fields.

## Shapes

The Mac's own `Codable` types, so its files and the records are the same
JSON. Unknown keys are ignored on read; missing optional keys are nil.

```
PinDef        { id: UUID, letter: String, home: String, title: String, name: String? }
Bookmark      { id: UUID, title: String, url: String?, children: [Bookmark]? }   // url nil = folder
Space         { id: UUID, name: String, colour: Int, icon: String?, ... }        // the Mac's Space
DeviceTabs    { name: String, platform: "ios" | "macos", at: Date, tabs: [{ url: String, title: String, group: UUID? }],
                groups: [{ id: UUID, name: String, colour: Int?, collapsed: Bool? }]? }
SharedSettings{ engine: String?, custom: String?, suggest: String?, look: String? } // Engine / Look raw values
DeviceHistory { name: String, at: Date, places: [{ url: String, title: String, count: Int, last: Date }] }
PinFolder     { id: UUID, name: String, parent: UUID?, feed: String?, pinsAbove: [UUID]? }
```

- Dates are JSONEncoder's default (seconds since 2001, a number).
- The first space is `00000000-0000-0000-0000-000000000001`; the iPhone shows
  that space's pins unless another is chosen.
- `DeviceTabs.tabs`: ordinary web pages only, no pinned tabs (pins travel as
  pins), **never private tabs**. The Mac sends every window's tabs of every
  space as one list.
- `DeviceTabs.groups` and `tabs[].group` (optional, from the Mac since
  1.0.20): the tab groups the open tabs are in, by name, colour number and
  folded state; a group's tabs are the pages naming it, in `tabs`' order.
  Both are absent when no tab is in a group, or groups are off there, so
  such a device writes the JSON it always has. A device that doesn't know
  them reads the tabs as before, in one list; only a device's own app ever
  writes its `device.` record, so nothing else can drop them. A `group` the
  list doesn't have means none.
- `DeviceTabs.name`: the device's own name as the person knows it (the Mac's
  computer name). The other side shows it ("On Drice's MacBook Pro"). `at`
  is when the list was written; a device writes again only when `tabs` or
  `name` changed, never for `at` alone.
- **Fields a device doesn't know ride along.** A `PinDef` may carry more
  than the five fields above (the Mac's `listed`, `folder`, …). A device
  that rewrites a pin starts from the last version it read and changes only
  the fields it owns; anything else is kept as it was. A missing field
  means "unchanged", not "cleared".
- `PinDef.listed` and `PinDef.folder` (optional, from the Mac): the pin is a
  row rather than a square, and the pin folder that holds it (see "Pin
  folders"). A device that clears one on a pin it rewrites, and doesn't
  own the field, writes it as JSON `null`: `null` means cleared, and a
  reader takes it as absent (not a row, in no folder). Left out, it is
  unchanged, as above. The Mac, which owns both, leaves them out when
  clear.
- `PinDef.pair` (optional, from the Mac): a split view pinned as a split.
  The iPhone keeps it untouched on write-back and opens the pin's `home`,
  the split's first page.
- A pin's `title` is the one it was pinned with; a device doesn't rewrite it
  from the page's current title.
- Engine values: `google duckduckgo bing ecosia startpage kagi brave qwant
  custom`. Look values: `light dark system`. An unknown value is ignored.
- `DeviceHistory.places` (from the Mac since 0.3.1): the device's newest
  places, newest first, at most 500; ordinary web pages only, never a
  private tab's, and on the Mac only the Personal profile's shared history
  (never a space signed out of the others). `count` is how many times it
  was visited there, `last` when last. Only that device writes it, at most
  every five minutes while browsing and at once when its history is
  cleared (then with fewer places, or none). The other devices read it and
  offer its places in the address field ("Visited on …"); they never merge
  it into their own history, so a clearing on one device can't come back
  from another. A device clearing its history also stops offering the
  other devices' places from that time, on itself. A device that doesn't
  know the record keeps it and passes it over.
- `SharedSettings.suggest`: a custom engine's suggestions address, optional:
  https, with `%s` where the words go. Empty or absent, and a custom engine
  has none, as before. It may be on a different host than `custom`.

## Pin folders

A space's pinned rows can be in folders, as in Arc's pinned list; folders
hold rows and other folders. Which folder a pin is in is the pin's own
(`PinDef.folder`, in `pins.<space>`); the folders themselves are in
`pinfolders.<space>`.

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
- **Any device writes it.** A device writing `pinfolders.<space>` starts
  from the last version it read and merges by folder `id`: it changes only
  the folders it changed, and in each only the fields it owns; keys it
  doesn't know, `feed` and `pinsAbove` ride along as they were unless it
  changes them. A folder it removed leaves the list; one another device
  added that it never read stays. Joining, iCloud's folders come first,
  then this device's not already there by `id`. An empty
  `pinfolders.<space>` is nothing (see "Nothing is never where a device
  starts").

## Rules

- **Latest wins, per record.** A change sets `at` to now. A record that
  arrives with an older `at` than the local one is ignored and the local
  one is sent again. A `serverRecordChanged` conflict keeps whichever has
  the newer `at`. Not while the device is still joining for that record
  (below).
- **`spaces` merges space by space (Mac).** A `spaces` list from another
  device, fetched or handed back with a `serverRecordChanged` conflict, is
  met with the Mac's own against the list iCloud last had as far as the Mac
  knows (the last one it read, or the last one iCloud took from it; on a
  Mac updated from 0.1.12, the last list it read or wrote, unless that one
  is still unsent): a space
  made on either side stays, one deleted on either side goes, one changed
  on one side keeps that change, and one changed on both is the newer
  list's. When that differs from the list that came, it goes up, stamped
  now. The record's shape is unchanged; the iPhone never writes `spaces`.
- **Joining merges.** The first time a device turns sync on, it fetches
  everything first, and joins only once that fetch has succeeded: after a
  failed fetch it writes nothing and tries again later. Pins (per space) and bookmarks already on the device
  are added to what's in iCloud (matched by `id`, then by address) and the
  union goes up. Settings: iCloud's win. Nothing is written over before
  that first fetch.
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
  record. From then on latest wins. Taking the later stamp here would
  lose everything the other device had, which nobody removed. A device
  keeps which records it is still joining for between launches.
- **Nothing is never where a device starts.** "Nothing" is an empty
  `pins.<space>`, `pinfolders.<space>` or `bookmarks`; a `spaces` that is
  the first space alone, as a new install makes it (`name` "Personal",
  `colour` 0, no other field); and `settings` as a new install has them. A
  device writes nothing only over a record it has read or written, and
  only when the person removed the last one on it while the app was
  running: unpinned the last pin, deleted the last bookmark or folder,
  closed the last other space, put the settings back. With nothing and no
  record it writes no record: a missing record reads as nothing. A device
  that finds nothing of its own where the record, as it last read or wrote
  it, has something (a new install's empty store, a file it couldn't read)
  didn't remove it: it takes the record's before it sends anything, as a
  device joining does. Nothing is stamped like anything else, so sent by
  mistake it is the latest and clears that record everywhere, and for
  `spaces` every Mac then deletes the spaces it no longer lists, their tabs
  and sign-ins with them; nothing in the record can tell the devices that
  read it which kind it is. So a removal made just before the app quits is
  stamped and kept then, and sent when it next runs: unsent, it would read
  at that launch as a store that didn't load.
- **No echo.** Each app keeps the last JSON it wrote or read per record, in
  its own canonical encoding (sorted keys), and sends only when the new
  JSON differs.
- **Turning sync off** deletes this device's `device.<uuid>` and
  `history.<uuid>` records, so its tabs and places leave the other
  devices. Everything else stays.
- **"Delete Lun's data from iCloud"** deletes the zone, for every device.
  A device that sees the zone gone **turns its sync off** (and says why);
  it doesn't recreate the zone or put its data back. What's on each device
  stays.
- **Spaces.** A space deleted on the Mac leaves `spaces`; the first space is
  never deleted. Its `pins.<space>` record may stay in iCloud; it's ignored.
  An iPhone showing a space that's gone falls back to the first.
- **Mac only, not in this contract:** pins shown in every space (shared
  pins), the folder sync (mutually exclusive with this one), a space's
  downloads folder.
- **A space's proxy stays on this Mac.** It is kept in the Mac's own
  settings and keychain, never on `Space`: nothing of it is in `spaces`.
- **Passwords, site data, private tabs, and history beyond each device's
  own last places: never synced.**

## Where this lives

- iPhone: `Sources/Sync.swift` (engine, shapes, bookmarks, the two lists).
- Mac: `Sources/Search/ICloudSync.swift` (engine, shapes, merge), and
  `Sources/Search/SyncDefault.swift` (on for a new install once its welcome
  is left, with the switch in sight on the welcome's first page; an install
  from before keeps what it had and is offered it first on the What's New
  card). The same page lives in both repositories.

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

(The second pin carries Mac-only fields; the iPhone keeps them as they are.)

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
