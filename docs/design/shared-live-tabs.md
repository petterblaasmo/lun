# One live page per tab across windows (#475)

The design record. Built as described under **As built** at the end
(Sources/Search/PageHandover.swift); the rest is the note as it was written
before. With Settings › Tabs › Same tabs in every
window on, each window lists the same open tabs, but each holds its own
`Tab` and its own web view for each (Twins.swift). Picking a tab in a
second window starts a second copy of the page: video starts over, a
half-filled form is empty, and memory doubles. Arc keeps one live page and
moves it to whichever window shows it. This note says how Lun could do the
same with what it already has.

## What Lun already has

- **A live page can change windows.** Move to Window on a tab the windows
  don't share (`Browser.moveToWindow`) takes the `Tab` itself, web view and
  all, out of one row (`detach`) and into another (`receive`, which calls
  `prepare` to point the delegate and hooks at the new window). The page
  keeps playing. Extensions are already told (`context.didMoveTab(_:from:in:)`
  across windows, Extensions.swift).
- **Twins are found by `twinID`,** not by `Tab.id`: `Browser.twins(of:)`,
  `catchUp`, `twinOnScreen`, `showTwin`.
- **A sleeping twin can take another window's place in its page**
  (`catchUp`: history and scroll from `keepsake`). That is what happens today,
  and it is the fallback below.

## The change

Swap the two `Tab` objects instead of making a second page.

When window B picks its twin `b` of a tab whose twin `a` in window A holds a
live page (`a.built != nil`):

1. **A isn't showing `a`** (not in `A.visibleTabIDs`): exchange them. `a`
   goes into B's row at `b`'s index, `b` into A's at `a`'s. Each window then
   `prepare`s the tab it got. B's `activeID` becomes `a.id`. Groups need
   nothing (twins share `groupID`); a split holding either one is left first
   (`leaveSplit`). `b` is asleep, so A spends nothing on it, and if A picks
   it again the same swap brings the page back.
2. **A is showing `a`:** the page goes to B, and A's content area shows a
   quiet card in its place: "Open in another window", with a **Show Here**
   button that swaps it back. This is Arc's behaviour. Until that card
   exists, step 1 alone is a safe first slice: in this case B goes on
   building its own copy, as today.
3. **No live twin anywhere:** unchanged (`catchUp`, then wake).

A new `Browser.exchange(_ mine: Tab, with theirs: Tab, in other: Browser)`
would do the swap, built from the steps `detach` and `receive` already take
but keeping both rows' order, and writing both sessions (`writeSession(now:)`)
so the next launch pairs them up by `twinID` as today.

## What has to follow the page (the risks)

Each of these is keyed by `Tab.id` or by window today, and must move with
the object or be let go first, as `detach` does:

- peek (`peekFrom`), floating tab (`floating`), tab being renamed
  (`editingTab`), held dialogs and permission questions (`heldDialogs`,
  `dropQuestions`, `dropCertificateAsks`): let go in A, as `letGoOfTwin`
  does;
- a page's display link (`cancelDisplay(for:)`), find bar, Web Inspector or
  Developer Tools attached to the view, Picture in Picture, a page in full
  screen: refuse the swap while any of these is up on `a`, and fall back to
  today's copy;
- Sleep.swift's timers and Closing.swift's "left since" are per window and
  read `Tab` state, so they follow the object; `lastLeft` already looks at
  every twin;
- the ⌃Tab switcher's order and pictures are per window (`TabSwitcher`),
  keyed by `Tab.id`: the swapped ids fall out of both and are pictured anew;
- Agent Lab / AgentControl address tabs by id and window: a tab that changed
  windows must answer where it is now.

## Setting

Decided: what Same tabs in every window does. Petter's rule: no new
Settings switch. The issue asks for "independent" and "shared" to be a
choice. The two options were:

- **(Recommended)** make it what Same tabs in every window does. That switch
  is off unless asked for, and whoever turns it on asked for Arc's sidebar.
  The one thing lost is the same tab on screen in two windows at once, which
  Arc doesn't do either.
- Or leave it unbuilt: today's copies, with `catchUp` carrying history and
  scroll across.

## Size

Step 1 with its tests (two `Browser`s in the test world, a twin live in one,
picked in the other: one web view, same object, rows and sessions right) is
about a day. The card for step 2 and the refusals above, another day, then
some hand testing with two windows, video and a form, because the offscreen
tests can't play media.

## As built

- **Who gets the page** is one pure rule, `PageHandover.decide`, over every
  other window's live page for the tab: one out of sight is taken; one on
  screen is taken by the window you are looking at, unless it is busy
  (typed into, `holdsTyped`, a call, sound, video, recording), when this
  window shows the card; one *held* is never moved and this window shows
  the card. Show Here (`asked`) takes a busy page too, and for a held one
  brings that window forward on it.
- **Held** (`Browser.keeps`): full screen, Picture in Picture, the
  floating video, a peek over it, a tab being renamed, a held dialog, a
  permission or certificate question, Web Inspector, a developer tools
  package, the find bar on it, an agent's handle to it or its watch
  window, and bench, agent and private tabs. Rather than refusing to a
  second copy, as the note first had it, these show the card: nothing
  loads twice.
- **The swap** is `Browser.exchange`: each Tab takes the other's place in
  its window's row, its pair (`trade`, `Parked.replaceTab` for a space in
  memory) and its window's front, `prepare` points each at its new window,
  and the sleeping one is first restored at the live one's address and
  history. Extensions read it as a move (`Extensions.follow` sees the id
  in the other window). Both sessions are written.
- **The card** (`Tab.elsewhere`, `ElsewhereCard` in Stage.swift) is drawn
  in the page's place, in a pane too, over the page's last picture
  (`Tab.snapshot` of the live page). Waking the tab takes it away.
- **Cards follow**: a window changing its tabs on screen posts
  `PageHandover.shown`; another window's card whose page is now out of sight
  takes it, and one whose page is live nowhere (its window closed) wakes
  its own. A card never takes a page still on screen elsewhere.
- **Also through the hand-over**: a space come back to (its tabs on
  screen, `wakeOnScreen`) and the other panes of a pair picked.
- **Not yet**: a window closing hands none of its live pages to the
  others: they close with it, and the other windows' tabs for them load
  again, as before.
