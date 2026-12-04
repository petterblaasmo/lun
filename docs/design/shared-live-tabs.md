# One live page per tab across windows (#475)

A design note, not built yet. With Settings › Tabs › Same tabs in every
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

Petter's rule: no new Settings switch. The issue asks for "independent" and
"shared" to be a choice. Two options to decide on:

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
