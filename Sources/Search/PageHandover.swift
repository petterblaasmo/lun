import AppKit
import WebKit

// One live page for each tab (#475). With Same tabs in every window on, each
// window holds its own Tab for each open tab (Twins.swift). Picked in a
// second window, that window's Tab built a second copy of the page: a video
// started over, a half-filled form came back empty, and memory doubled.
// Arc keeps one live page and moves it to the window that shows it; so does
// Lun now, with what Move to Window already does.
//
// A window picking a tab whose page is live in another window doesn't load
// it again: the two windows trade their Tabs for it. The live one comes
// here, at this window's place in the row; this window's own, asleep, goes
// there, at the live one's place, at the same page and history. Nothing is
// reloaded, and nothing is lost: the web view is the same object.
//
// - The other window isn't showing it: it is taken.
// - The other window is showing it: the window you are looking at takes it,
//   and the other shows a quiet card over the page's last picture, with
//   Show Here to take it back.
// - Except a page that is being typed into, is in a call, or is playing:
//   that one isn't taken from the window showing it. This window shows the
//   card instead, and Show Here takes it then, asked for.
// - And never a page something in its window hangs on, which a move would
//   break: full screen, picture in picture, the floating video, a peek, a
//   question or dialog up, Web Inspector or a developer tools package, the
//   find bar, an agent's handle or watch window. The card waits, and Show
//   Here brings that window forward on it.
//
// Never a private window's (Browser.mirrors), a bench or agent tab, or one
// of Lun's own pages (Browser.twinnable).

/// Where a tab picked in one window gets its page from, given every other
/// window's live page for it.
enum PageHandover: Equatable {
    /// Its own: none live elsewhere, or none it may take.
    case own
    /// The live page at this place among the holders, traded for.
    case take(Int)
    /// A card over the page's picture: the live page at this place stays.
    case wait(Int)

    /// A window changed which of its pages are on screen: the others'
    /// cards look again (Browser.elsewhereChanged).
    static let shown = Notification.Name("LunHandoverShown")

    /// A live page in another window, as the hand-over sees it.
    struct Holder: Equatable {
        /// On screen in its window.
        var shown: Bool
        /// Something in its window hangs on it, which a move would break.
        var held: Bool
        /// Being typed into, in a call, or playing.
        var busy: Bool
    }

    /// `asked`: Show Here, pressed. A page out of sight is taken first, as
    /// nobody loses it; then one on screen, the window you are looking at
    /// getting it, unless it is busy and Show Here wasn't asked. Otherwise
    /// the card, for the one on screen first.
    static func decide(_ holders: [Holder], asked: Bool = false) -> PageHandover {
        if let at = holders.firstIndex(where: { !$0.shown && !$0.held }) { return .take(at) }
        if let at = holders.firstIndex(where: { $0.shown && !$0.held && (asked || !$0.busy) }) { return .take(at) }
        if let at = holders.firstIndex(where: \.shown) ?? holders.indices.first { return .wait(at) }
        return .own
    }
}

extension Browser {
    /// A page of this window hung on by something here, which moving it to
    /// another window would break.
    func keeps(_ tab: Tab) -> Bool {
        if tab.bench || tab.shy || tab.agent || tab.agentWorking || tab.immersed || tab.floating { return true }
        if floating == tab.id || pictured == tab.id || peek(of: tab) != nil || editingTab == tab.id { return true }
        if let web = tab.built, web.fullscreenState != .notInFullscreen || Self.inspecting(web) { return true }
        if DevToolsPackages.busy(tab) { return true }
        if heldDialogs[tab.id]?.isEmpty == false || paneQuestions.contains(where: { $0.tab == tab.id })
            || certificateAsks.contains(where: { $0.tab == tab.id }) || ShownQuestion.isUp(for: tab.id) || asks(tab) { return true }
        if finding, visibleTabIDs.contains(tab.id) { return true }
        if AgentControl.shared.knows(tab.id) || AgentWatch.shared.state(tab.id)["shown"] as? Bool == true { return true }
        return false
    }

    /// Whether a page has Web Inspector up. WebKit answers only through
    /// names outside its public framework, asked for before use.
    private static func inspecting(_ web: WKWebView) -> Bool {
        let get = NSSelectorFromString("_inspector")
        guard web.responds(to: get), let inspector = web.perform(get)?.takeUnretainedValue() as? NSObject else { return false }
        let visible = NSSelectorFromString("isVisible")
        guard inspector.responds(to: visible) else { return false }
        typealias Getter = @convention(c) (AnyObject, Selector) -> Bool
        return unsafeBitCast(inspector.method(for: visible), to: Getter.self)(inspector, visible)
    }

    /// The other windows' live pages for a tab of this window with none of
    /// its own, each with its window. Only between windows of one profile
    /// listing the same tabs, with the same sign-ins.
    func holders(of tab: Tab) -> [(browser: Browser, tab: Tab)] {
        guard mirrors, twinsJoined, tab.built == nil, twinnable(tab), let id = tab.twinID else { return [] }
        return twins(of: id).filter { other, twin in
            other.mirrors && twin.built != nil && twin.store === tab.store && other.twinnable(twin)
        }
    }

    /// A live page in this window, as another window's hand-over sees it.
    func holder(_ tab: Tab) -> PageHandover.Holder {
        PageHandover.Holder(shown: isOpen && visibleTabIDs.contains(tab.id), held: keeps(tab),
                        busy: tab.typing || tab.holdsTyped || tab.onCall || tab.noisy || tab.playingVideo || tab.recording)
    }

    /// A tab picked here (select): the tab to show, the live page from
    /// another window when there is one to take, and whether it waits on
    /// the card instead, not to be woken.
    func handOver(_ tab: Tab) -> (tab: Tab, waits: Bool) {
        let live = holders(of: tab)
        guard !live.isEmpty, !keeps(tab) else {
            tab.elsewhere = nil
            return (tab, false)
        }
        switch PageHandover.decide(live.map { $0.browser.holder($0.tab) }) {
        case .own:
            tab.elsewhere = nil
            return (tab, false)
        case .take(let at):
            guard exchange(tab, with: live[at].tab, in: live[at].browser) else { return (tab, false) }
            return (live[at].tab, false)
        case .wait(let at):
            wait(tab, on: live[at].tab)
            return (tab, true)
        }
    }

    /// A tab come on screen here other than by being picked, as a space
    /// comes back: the live page from another window in its place, or the
    /// card; otherwise it wakes, as before.
    func wakeOnScreen(_ tab: Tab) {
        let (shown, waits) = handOver(tab)
        if shown !== tab, activeID == tab.id { activeID = shown.id }
        if !waits, !shown.wake() { shown.revive() }
    }

    /// The card's Show Here, or a click on it: the page comes here, even one
    /// busy in the other window. One its window hangs on stays: that window
    /// comes forward, on it. With none live elsewhere any more, this
    /// window's own wakes.
    func showHere(_ tab: Tab) {
        guard tabs.contains(where: { $0 === tab }) else { return }
        let live = holders(of: tab)
        let decided = live.isEmpty ? .own : PageHandover.decide(live.map { $0.browser.holder($0.tab) }, asked: true)
        switch decided {
        case .own:
            wakeOwn(tab)
        case .take(let at):
            take(tab, from: live[at].tab, in: live[at].browser)
        case .wait(let at):
            let (other, theirs) = live[at]
            other.window?.makeKeyAndOrderFront(nil)
            if other.tabs.contains(where: { $0 === theirs }) { other.select(theirs, floatPrevious: false) }
        }
    }

    /// A card shown here, after another window changed which pages it
    /// shows: one whose page that window no longer shows takes it, as
    /// nobody there loses it; one whose page is live nowhere wakes its own.
    /// Never one still on screen there: the window you are looking at has
    /// it, and only Show Here takes it back.
    func elsewhereChanged() {
        guard mirrors, twinsJoined else { return }
        let shown = visibleTabIDs
        for tab in tabs where shown.contains(tab.id) && tab.elsewhere != nil && tab.asleep {
            let live = holders(of: tab)
            guard !live.isEmpty else {
                wakeOwn(tab)
                continue
            }
            if case .take(let at) = PageHandover.decide(live.map { $0.browser.holder($0.tab) }),
               !live[at].browser.visibleTabIDs.contains(live[at].tab.id) {
                take(tab, from: live[at].tab, in: live[at].browser)
            }
        }
    }

    /// The tab on the card, traded for the live page, which takes its place
    /// on screen here: in front, or in its pane.
    private func take(_ tab: Tab, from theirs: Tab, in other: Browser) {
        let front = activeID == tab.id
        guard exchange(tab, with: theirs, in: other) else { return }
        if front {
            select(theirs, floatPrevious: false)
        } else {
            theirs.touch()
            rememberSession()
        }
    }

    private func wakeOwn(_ tab: Tab) {
        tab.elsewhere = nil
        catchUp(tab)
        if !tab.wake() { tab.revive() }
    }

    /// The card goes up over the page's last picture.
    private func wait(_ tab: Tab, on theirs: Tab) {
        if tab.elsewhere == nil { tab.elsewhere = Tab.Elsewhere() }
        picture(theirs, on: tab)
    }

    private func picture(_ page: Tab, on card: Tab) {
        page.snapshot { [weak card] data in
            guard let card, card.elsewhere != nil, let data, let image = NSImage(data: data) else { return }
            card.elsewhere?.picture = image
        }
    }

    /// This window's tab for a page and the other window's live one change
    /// places: each goes into the other's row where the one it replaces
    /// was, in its pair if that was in one, in front there if that was. The
    /// one left behind is put at the live page's address and history first,
    /// so a window that must build it after all starts where it was. Both
    /// windows' sessions are written: they still hold one tab for each twin.
    /// False, and nothing changed, when the live one is nowhere in that
    /// window's rows.
    @discardableResult
    func exchange(_ mine: Tab, with theirs: Tab, in other: Browser) -> Bool {
        guard mine !== theirs, tabs.contains(where: { $0 === mine }) else { return false }
        let row = other.tabs.firstIndex { $0 === theirs }
        let parked = row == nil
            ? other.parked.first { $0.value.tabs.contains { $0 === theirs } }?.key
            : nil
        guard row != nil || parked != nil else { return false }
        let shown = other.isOpen && other.visibleTabIDs.contains(theirs.id)
        if let url = theirs.address {
            mine.restore(url: url, title: theirs.title, name: mine.name, state: theirs.keepsake)
        }
        other.sounding.removeAll { $0 == theirs.id }
        // Here first, then there: a window's extensions read a tab gone from
        // one row and found in another as moved (Extensions.follow).
        trade(mine, for: theirs)
        if row != nil {
            other.trade(theirs, for: mine)
            // Not selected: that would wake it there.
            if other.activeID == theirs.id { other.activeID = mine.id }
        } else if let parked, var kept = other.parked[parked], let at = kept.tabs.firstIndex(where: { $0 === theirs }) {
            kept.replaceTab(at: at, with: mine)
            other.parked[parked] = kept
            other.tabJumps[parked]?.replace(theirs.id, with: mine.id)
        }
        other.prepare(mine)
        prepare(theirs)
        theirs.elsewhere = nil
        mine.elsewhere = nil
        if theirs.noisy || theirs.stilled { heard(theirs, noisy: theirs.noisy, stilled: theirs.stilled) }
        // Taken from a window showing it: that window shows the card.
        if shown { other.wait(mine, on: theirs) }
        if let parked, let kept = other.parked[parked] {
            other.writeSession(now: true, space: parked, row: kept)
        } else {
            other.writeSession(now: true)
        }
        writeSession(now: true)
        return true
    }
}
