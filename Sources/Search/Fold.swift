import SwiftUI
import WebKit

// The column of tabs, folded away with ⌘S.
//
// The column is two hundred and some points the page never gets back, even
// while all you do is read. Folded, the page takes the whole window. The tabs
// are one push against its edge away: the column slides out over the
// page, the same column with the same rows, and goes again once the pointer
// leaves it. A short grace before it goes, so a hand that overshoots on the
// way back in doesn't lose it.
//
// The traffic lights go with it. They live in the column's corner, and left
// alone over a page they sit on top of whatever the page put in its own
// corner — a logo, a menu button. They come back with the column when it
// slides out, which is also where the window is dragged from.
//
// Unless the address is above the page (Toolbar). That row stays when the
// column goes, so there is a place for them that is nothing of the page's:
// its start. The column slides out from under them there and they stay
// where they are, the row making room, but for the few points up to the
// row's own middle (#1380). Out over the page again, a column on the left
// covers the row's start, and has them back in its own corner; one on the
// right leaves them in the row. Coming from a column on the right, or from
// the column of icons, where they stand one above the other, they can't
// stay: the same three buttons fade out there and in here (see LightsRide).
//
// Folding lasts as long as you leave it: each window's fold is written
// down with the window (windows.json) and comes back with it at the next
// launch and with ⇧⌘T, as Safari and Arc keep a hidden sidebar hidden
// (idea 738). A new window folds as the one it came from. Switching
// between the column and the strip still brings the tabs back out.
//
// Unless that is the reason: Settings can keep the column folded for good,
// Arc's way, and then the fold is where it rests, at launch and after every
// change of layout. ⌘S still brings it out to stay, and puts it away again.
// Folded like that, the edge is met far more often by a hand on its way
// somewhere else — the Dock, the window beside — than by one reaching for
// the tabs, so the column waits for the pointer to settle there a moment
// before it comes. Folded by hand with ⌘S, it comes at once, as it always did.
//
// The edge isn't only where the pointer stops. A hand flung at it, with the
// window away from the screen's own edge, sails past it off the window, and
// was never seen at the edge at all. Just past the edge counts as the edge,
// if the pointer got there from the window, not from beyond, and once it
// rests there a moment: a pointer only crossing to a display on that side
// goes on through. And while the column is out, a pointer just past the
// edge is still on it. Faster still, the pointer goes from the page to
// well past the edge between two of its moves: with the column folded by
// hand, leaving the window through its side counts as reaching the edge,
// as in Zen, and the column waits a moment for the pointer to come back
// (idea 1144). Not with the window against the screen's edge, where the
// pointer stops at the edge anyway.
//
// While a tab's address is being typed into its row, the column stays out:
// the pointer drifting off it is no reason to take the field away.
//
// The strip across the top folds the same way: up out of the window, the
// page taking the full height, and back down over the page when the pointer
// rests against the top edge. There the edge is crossed on every trip to the
// menu bar just above, so the strip always waits for the pointer to settle.
//
// In full screen macOS has that edge too: its menu bar and the bar with the
// window's buttons come down over it, and push the strip under them
// (FullScreenReveal). So there the very top brings the strip out along with
// them, it stays while the pointer crosses them on its way down to it, and
// once they go up again and the strip with them, the pointer is given the
// way back up to where it went (#1713).

extension Browser {
    /// The tabs are out of the window, and the page has their room.
    ///
    /// With Settings' "Page makes room for the sidebar" on, not while the
    /// folded column is out for a look (`peeking`): it stands beside the
    /// page then, exactly as a column that isn't folded does, and the page
    /// has made room for it. Off, as it comes, it is out over the page as a
    /// card (`columnFloats`), and the page keeps the whole window. The strip
    /// across the top comes out over the page either way.
    var tabsAway: Bool {
        folded && !(peeking && layout.sidebar && prefs.sideMakesRoom)
    }

    /// The folded column comes out over the page as a card of its own, a
    /// gap in from the window's edges (see Fold). The lights stand that gap
    /// in with it (Fold.lightsInset), out or away, and the title bar's band
    /// is that much taller for them (Lights.keep's `drop`). Not where the
    /// page makes room for it instead (`tabsAway`), and not while it fades
    /// beside the page (`fadesDocked`): folded already, it took the card's
    /// gap and round corners at once, eight points to the side as it went.
    var columnFloats: Bool {
        folded && !frontFillsHere && asCards && !prefs.sideMakesRoom && !(fadeHeld && fadesDocked)
    }

    /// The row above the page has the window's buttons at its start: the
    /// column away and the row still up (see Toolbar). Not in full
    /// screen, where macOS shows them in a bar of its own.
    var rowKeepsLights: Bool {
        tabsAway && layout.toolbar && !fullScreen && fillingTab == nil
    }

    /// The buttons are there now, rather than in the column's corner: until
    /// a column on the left comes out over the row's start. Beside the page
    /// (`tabsAway`), the column has them in its corner as when docked.
    var lightsInRow: Bool {
        rowKeepsLights && (prefs.sideMakesRoom || !peeking || prefs.sidePosition == .right)
    }

    /// ⌘S. The column, or the strip across the top, out of the way, or back.
    func toggleFold() {
        FirstWeek.shared.used(.fold)
        // Asked to keep the tabs in sight: the column goes to icons only and
        // back to its titles, the layout Settings calls Icons only, and is
        // not folded away. One folded before the switch was turned on comes
        // out first, as it always did.
        if layout.shrinks, !folded {
            // Narrowed to the strip by its edge: the titles come back, as
            // pulling the edge out would bring them.
            // The other spaces' rows, kept out of sight for a swipe, out of
            // the column while its width glides: laid out again with it,
            // with three spaces of 25 tabs the column moved on every other
            // frame at best (idea 927, since 1.0.16: frames 20 ms apart at
            // 120 Hz, 8 with one space). Made again once it rests, as after
            // the edge is let go (SideBar.pages).
            turnTicket += 1
            let ticket = turnTicket
            if !columnTurning { columnTurning = true }
            withAnimation(Motion.glide) {
                if layout.narrowStrip { prefs.narrowed = false } else { prefs.sideIcons.toggle() }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + Motion.glideRested) { [weak self] in
                guard let self, ticket == self.turnTicket else { return }
                self.columnTurning = false
            }
            return
        }
        // Pressed again: they are on their way back, or it has been learnt.
        takeBack(about: Browser.foldLine)
        // Out beside the page already (the pointer at the edge brought it):
        // it only stays. Nothing on screen moves, and one still on its way
        // out goes on as it was.
        if folded, peeking, layout.sidebar, prefs.sideMakesRoom {
            if foldingAway {
                foldTicket += 1
                foldingAway = false
            }
            leaveOnGlass(false)
            var still = Transaction()
            still.disablesAnimations = true
            // In this order: between the two, the tabs aren't away.
            withTransaction(still) {
                folded = false
                peeking = false
            }
            return
        }
        // Out over the page already, the strip or the column as a card: it
        // stays where it is, beside the page now. Put away first and then
        // brought out, it went for a frame — the page bare where it had
        // been, the window's buttons over it — and slid out again.
        if folded, peeking {
            foldTicket += 1
            holdPage(out: true)
            moveColumn(out: true, docking: true) {
                self.peeking = false
                self.folded = false
            }
            return
        }
        // Only if it was out: set at all, every row of the column is built
        // again, 30 of them with 30 tabs, before the slide starts.
        if peeking { peeking = false }
        if !folded, !foldingAway { sayFolded() }
        slideTabs(out: folded) { self.folded.toggle() }
    }

    /// Said, or known without being said: once for the person, whatever
    /// window it was in.
    static let foldTold = "fold.told"
    private static let foldLine = "fold"

    /// The first time the tabs are put away, ever, a line says what brings
    /// them back. ⌘S is Save everywhere else: pressed by mistake, it left a
    /// window with no tabs and no buttons, launch after launch, and nothing
    /// to say why (Search #2835, #1793). Not to someone whose window opens
    /// folded: they know (Browser's launch). Longer up than most lines: this
    /// one is read, not glanced at.
    private func sayFolded() {
        guard !isPopup, !frontFillsHere, !Store.settings.bool(forKey: Browser.foldTold) else { return }
        Store.settings.set(true, forKey: Browser.foldTold)
        announce(Browser.foldedLine(sidebar: sidebar, key: ShortcutStore.shared.key(for: "view.fold")),
                 about: Browser.foldLine, stay: 4)
    }

    /// With the key as it is now, or where the menus have it with none.
    static func foldedLine(sidebar: Bool, key: KeyCombo?) -> String {
        sidebar ? "Sidebar hidden. \(key?.display ?? "View › Show Sidebar") brings it back"
            : "Tabs hidden. \(key?.display ?? "View › Show Tab Bar") brings them back"
    }

    /// The layout already on, picked again in Settings: whoever looks for
    /// their tabs there gets them back, as the reporter of Search #2835
    /// tried to. Not a column Settings keeps out of sight.
    static func showTabs() {
        for browser in Browsers.all where browser.folded && !(browser.sidebar && browser.prefs.sideHides) {
            browser.toggleFold()
        }
    }

    /// The tabs brought back beside the page (`out`) or put away, by
    /// `change`, and the pages on screen given what they leave: ⌘S, and the
    /// folded column out for a look and back (see peek). `whole`: the
    /// pages laid out at their new size at once and carried there
    /// (PageRide.whole).
    private func slideTabs(out: Bool, whole: Bool = false, _ change: @escaping () -> Void) {
        foldTicket += 1
        // Going away, however the column or the strip moves, what a page
        // grows into is in its own colour until WebKit has drawn it there
        // (see cover). Called off, it shrinks back and the cover goes. Pages
        // that go with the slide have their stage's own (PageRide), and so
        // do those the column fades over (PinnedDrawing).
        if !out, !foldingAway, !ridesFold, !(layout.sidebar && Motion.fadesColumn) { Browser.cover(shownPages) }
        let sliding = shownPages
        sliding.forEach { FoldCover.sliding.add($0) }
        let slid = foldTicket
        DispatchQueue.main.asyncAfter(deadline: .now() + Motion.glideRested) { [weak self] in
            guard self?.foldTicket == slid else { return }
            sliding.forEach { FoldCover.sliding.remove($0) }
        }
        // Asked back before the column went: it stays.
        if foldingAway {
            foldingAway = false
            leaveOnGlass(false)
            return
        }
        // On glass, the column keeps it until it has gone (columnGlass).
        if layout.sidebar, glassy { leaveOnGlass(!out) }
        // Going away, the page grows with the column's slide (PageRide).
        // Under Reduce Motion, where the column goes at once, the
        // page is given the column's room first, and the column goes only
        // once WebKit has drawn the page at that size: gone before the page
        // was drawn, its place was a flat band of the page's ground until
        // WebKit caught up (idea 1254). Not when it fades instead
        // (Motion.fadesColumn): the page has its room at once, and the
        // column stands over it until it is drawn (moveColumn).
        let pages = shownPages
        if !out, layout.sidebar, Motion.reduced, !Motion.fadesColumn, !pages.isEmpty {
            let ticket = foldTicket
            foldingAway = true
            Browser.drawn(pages, within: Browser.drawnWithin) { [weak self] in
                guard let self, ticket == self.foldTicket, self.foldingAway else { return }
                self.moveColumn(out: false) {
                    self.foldingAway = false
                    change()
                }
                self.leaveOnGlass(false, after: Motion.columnAway + 0.1)
            }
            return
        }
        holdPage(out: out, whole: whole)
        // Laid out whole too: what is on the page goes with the column, and
        // on the quick spring it has over the page went 128 points in 95 ms.
        moveColumn(out: out, docking: true, change)
        if !out, leavingOnGlass {
            // Fading, it may first have waited for the page.
            leaveOnGlass(false, after: Motion.reduced ? Browser.drawnWithin + Motion.columnAway + 0.1 : Motion.foldRested(out: false))
        }
    }

    /// The column slides, and the pages beside it go with it (PageRide).
    /// Not under Reduce Motion, where it fades and the page has its room at
    /// once.
    private var ridesFold: Bool {
        !Motion.reduced && prefs.splitView
    }

    /// The window's stage held at one size while the column slides
    /// (ContentView's stage): the larger of the two, the column's room gone,
    /// so SwiftUI lays it out once, as the slide starts going away or ends
    /// coming back. The pages in it are placed and sized by the stage
    /// itself meanwhile, each at the pace WebKit draws it (PageRide).
    func holdPage(out: Bool, whole: Bool = false) {
        guard !Motion.reduced else { return }
        holdTicket += 1
        let ticket = holdTicket
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { foldHold.start(keeping: out, whole: whole) }
        DispatchQueue.main.asyncAfter(deadline: .now() + Motion.foldRested(out: out)) { [weak self] in
            guard let self, ticket == self.holdTicket else { return }
            withTransaction(still) { self.foldHold.end() }
        }
    }

    /// `change`, which brings the column out (`out`) or puts it away, on
    /// the column's motion: its slide (Motion.folding), or under Reduce
    /// Motion a fade where it stands (Motion.fadesColumn). Fading, the
    /// column is held in its place (`fadeHeld`) while its opacity goes, and
    /// only then sent off the window's edge, where it waits for the next
    /// time; coming back, it is put in its place, still clear (`fadeComes`),
    /// a turn before it fades in.
    ///
    /// `change` is made before this returns, either way: what asks about the
    /// column straight after gets the answer as it now is. Made a turn later,
    /// it was made after what came in between: out for a look and in again
    /// at once, the column stayed out.
    ///
    /// Nothing else moves: the page takes or gives its room at once. What
    /// WebKit has yet to draw of it is then where the column stands
    /// (PinnedDrawing), so the column stands there, whole, until the page
    /// is drawn (`fadeWaits`), or for `drawnWithin`: fading sooner, it
    /// showed a flat band of the page's ground in its place (idea 1254).
    /// `docking`: the slide that takes the page along (Motion.docking), not
    /// the column or the strip out over a page that stays.
    func moveColumn(out: Bool, docking: Bool = false, _ change: @escaping () -> Void) {
        guard layout.sidebar, Motion.fadesColumn else {
            withAnimation(docking ? Motion.docking(out: out) : Motion.folding(out: out)) { change() }
            return
        }
        fadeTicket += 1
        let ticket = fadeTicket
        // Turned back halfway, or before it had begun: it stands there
        // already, and goes on from how much of it shows.
        let there = fadeHeld && fadesDocked == docking
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            if !there {
                fadeHeld = true
                fadesDocked = docking
            }
            if out {
                // Only one that is gone: out over the page and now beside
                // it, or still waiting to go, it stands there in full.
                if !there, folded, !peeking, !fadeWaits { fadeComes = true }
            } else if !fadeComes {
                fadeWaits = true
            }
        }
        // Only the column's opacity is animated, by its own modifier (see
        // Fold), as `lightsOff` changes there: in a turn of its own, or it
        // would go with the change above, which nothing may animate.
        if out {
            withTransaction(Transaction()) {
                if fadeWaits { fadeWaits = false }
                change()
                if there, fadeComes { fadeComes = false }
            }
            if fadeComes {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.fadeComes else { return }
                    withTransaction(Transaction()) { self.fadeComes = false }
                }
            }
            fadeEnds(ticket)
            return
        }
        let go: @MainActor () -> Void = { [weak self] in
            guard let self, ticket == self.fadeTicket else { return }
            withTransaction(Transaction()) { self.fadeWaits = false }
            self.fadeEnds(ticket)
        }
        // Out over a page that keeps its room, there is nothing to wait for.
        let pages = docking ? shownPages : []
        if pages.isEmpty {
            DispatchQueue.main.async { go() }
        } else {
            // Asked before the page is given its room: it goes by its size.
            Browser.drawn(pages, within: Browser.drawnWithin, go)
        }
        withTransaction(Transaction()) {
            change()
            // Sent away before it had begun to show: it stays clear.
            if fadeComes { fadeComes = false }
        }
    }

    /// The column faded, `ticket`'s fade being the last asked for: let go
    /// of, away or in its place as `folded` says.
    private func fadeEnds(_ ticket: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + Motion.fade + 0.05) { [weak self] in
            guard let self, ticket == self.fadeTicket else { return }
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { self.fadeHeld = false }
        }
    }

    /// How long the column waits for WebKit to draw the page at its new
    /// size (`drawn`): a page busy for longer has it go all the same.
    static let drawnWithin: TimeInterval = 0.12

    /// The pages on screen beside the column: the one in front, and its
    /// other half in Split View.
    var shownPages: [WKWebView] {
        guard let active else { return [] }
        // Not `tabs`: a local of that name is in scope in its own closure,
        // which Swift 6.3 rejects as captured before it is declared.
        let shown = activeSplit.map { pair in pair.tabs.compactMap { id in tabs.first { $0.id == id } } } ?? [active]
        return shown.compactMap { $0.isWeb && !$0.asleep && !$0.floating ? $0.built : nil }
    }

    /// `done` once each of `pages` has its new size and WebKit has put it
    /// on screen drawn at that size — its next presentation after the
    /// resize, asked of its private side — or after `within` seconds,
    /// whichever is first: a WebKit without that question, or a page too
    /// busy to answer, holds nothing up for long.
    static func drawn(_ pages: [WKWebView], within: TimeInterval, _ done: @escaping @MainActor () -> Void) {
        var finished = false
        let finish = {
            guard !finished else { return }
            finished = true
            done()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + within) { MainActor.assumeIsolated { finish() } }
        // Asked before the layout that resizes them, the next presentation
        // is the one already on its way, at the old size.
        let sizes = pages.map(\.frame.size)
        func resized() {
            guard !finished else { return }
            guard zip(pages, sizes).contains(where: { $0.frame.size != $1 }) else {
                DispatchQueue.main.async { MainActor.assumeIsolated { resized() } }
                return
            }
            presented(pages, finish)
        }
        DispatchQueue.main.async { MainActor.assumeIsolated { resized() } }
    }

    /// What each of `pages` grows into, once its size changes, covered in
    /// the page's own colour until WebKit has drawn it at that size.
    ///
    /// WebKit draws a page that has grown at its old size until its web
    /// process has laid it out again, and the rest of the view shows the web
    /// view's own ground: black or white with the theme, the column's width
    /// across. A page waited for (see `drawn`) is ready before the column
    /// moves; one busy for longer than that wait — a large app, a page that
    /// does work on resize — had the bar slide into the window on the far
    /// side and stay there until it was ready (idea 737, seen frame by
    /// frame at 250 ms). Reduce Motion and the strip across the top, which
    /// give the page its room at once, showed it too. The cover lies over
    /// only what the page hasn't drawn, in the colour WebKit gives the
    /// page's surround, and goes once the page has been put on screen at
    /// its new size, or after a second whatever happens.
    static func cover(_ pages: [WKWebView]) {
        guard !pages.isEmpty else { return }
        let sizes = pages.map(\.frame.size)
        let until = CFAbsoluteTimeGetCurrent() + 0.25
        // Covered here, so the stage leaves them be (PaneStage.backPages).
        pages.forEach { FoldCover.coming.add($0) }
        func resized() {
            let grown = zip(pages, sizes).filter { page, size in
                page.frame.width > size.width + 0.5 || page.frame.height > size.height + 0.5
            }
            guard !grown.isEmpty else {
                guard CFAbsoluteTimeGetCurrent() < until,
                      zip(pages, sizes).allSatisfy({ $0.frame.size == $1 }) else {
                    pages.forEach { FoldCover.coming.remove($0) }
                    return
                }
                DispatchQueue.main.async { MainActor.assumeIsolated { resized() } }
                return
            }
            pages.forEach { FoldCover.coming.remove($0) }
            var covers: [NSView] = []
            for (page, old) in grown {
                for rect in undrawn(page, old: old) {
                    let cover = FoldCover(frame: rect)
                    cover.wantsLayer = true
                    cover.layer?.backgroundColor = page.underPageBackgroundColor.cgColor
                    page.addSubview(cover)
                    covers.append(cover)
                }
            }
            Bench.foldCovers = covers.count
            var gone = false
            let remove = {
                guard !gone else { return }
                gone = true
                covers.forEach { $0.removeFromSuperview() }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { MainActor.assumeIsolated { remove() } }
            presented(grown.map(\.0), remove)
        }
        DispatchQueue.main.async { MainActor.assumeIsolated { resized() } }
    }

    /// The part of `page`, now larger than `old`, that WebKit has yet to
    /// draw: past the old width, and below the old height. Its drawing
    /// keeps to the top left corner.
    static func undrawn(_ page: NSView, old: CGSize) -> [CGRect] {
        let size = page.bounds.size
        var rects: [CGRect] = []
        if size.width > old.width {
            rects.append(CGRect(x: old.width, y: 0, width: size.width - old.width, height: size.height))
        }
        if size.height > old.height {
            let tall = size.height - old.height
            rects.append(CGRect(x: 0, y: page.isFlipped ? old.height : 0, width: min(old.width, size.width), height: tall))
        }
        return rects
    }

    private static func presented(_ pages: [WKWebView], _ finish: @escaping @MainActor () -> Void) {
        var left = pages.count
        let ask = NSSelectorFromString("_doAfterNextPresentationUpdate:")
        for page in pages {
            guard page.responds(to: ask), let imp = page.method(for: ask) else { continue }
            typealias Then = @convention(block) () -> Void
            typealias After = @convention(c) (AnyObject, Selector, Then) -> Void
            let then: Then = { [page] in
                MainActor.assumeIsolated {
                    Web.keepPastCallback(page)
                    left -= 1
                    if left == 0 { finish() }
                }
            }
            unsafeBitCast(imp, to: After.self)(page, ask, then)
        }
    }

    /// The folded column out over the page, or back in. With "Page makes
    /// room for the sidebar" on, out for a look beside the page, which
    /// makes room for it as for ⌘S, or away again. The strip comes out over
    /// the page either way.
    func peek(_ out: Bool) {
        guard layout.sidebar, folded, prefs.sideMakesRoom else {
            if out, leavingOnGlass { leaveOnGlass(false) }
            moveColumn(out: out) { self.peeking = out }
            return
        }
        // Asked for what it is already doing, it goes on doing it. Waiting
        // to go (`foldingAway`), it can still be asked back.
        guard out ? !peeking || foldingAway : peeking && !foldingAway else { return }
        slideTabs(out: out, whole: true) { self.peeking = out }
    }

    /// View › Hide Sidebar, as it reads now: the column, or the strip.
    var foldTitle: String {
        if layout.shrinks, !folded { return prefs.sideIcons ? "Show Sidebar Titles" : "Show Sidebar as Icons Only" }
        return "\(folded ? "Show" : "Hide") \(sidebar ? "Sidebar" : "Tab Bar")"
    }

    /// View › Show Sidebar Briefly, right under it. Hide only while folded,
    /// when the line above says Show: the two never read the same.
    var peekColumnTitle: String {
        let tabs = sidebar ? "Sidebar" : "Tab Bar"
        return folded && peekHeld ? "Hide \(tabs)" : "Show \(tabs) Briefly"
    }

    /// View › Show Sidebar Briefly: the folded column out from the
    /// keyboard, as the pointer at the edge brings it, nothing docked — for
    /// a hand on the keys, or a Dock on the same edge (#301). The pointer
    /// leaving it is no reason for it to go, or it went at the first move
    /// of a hand that had not been near it: a click on the page, a tab
    /// picked, Esc or the key again puts it away.
    func peekColumn() {
        if peekHeld { return putPeekAway() }
        guard canPeekColumn else { return }
        peekHeld = true
        if !peeking { peek(true) }
    }

    /// The column its key brought out, back in.
    func putPeekAway() {
        guard peekHeld else { return }
        peekHeld = false
        peek(false)
    }

    /// Whether the key has a column to bring out, or one of its own to put
    /// away: folded, and not taken over by a page filling the screen.
    var canPeekColumn: Bool {
        peekHeld || (folded && !frontFillsHere)
    }

    /// Whether `point`, in the window's own coordinates, is where the folded
    /// column or strip lies once it is out.
    func columnLies(at point: NSPoint) -> Bool {
        guard let size = window?.contentView?.bounds.size else { return false }
        // Pushed down with the menu bar in full screen, and nothing of the
        // page's is in reach under that.
        if !layout.sidebar { return point.y >= size.height - layout.strip - revealPush }
        // A floating card stands a gap in, its edge to pull just past it.
        let reach = layout.columnWidth + (asCards && !prefs.sideMakesRoom ? Metrics.cardGap + 5 : 0)
        return prefs.sidePosition == .right ? point.x >= size.width - reach : point.x <= reach
    }

    /// A page filling the screen in front of this window. With
    /// Preferences.keepsWindow, one settled in a Space of its own isn't, once
    /// this window's Space is the one in view: the window is whole again, to
    /// be used beside the video.
    func fillsHere(_ tab: Tab) -> Bool {
        guard tab.immersed else { return false }
        guard prefs.keepsWindow, let window, tab.built?.fullscreenState == .inFullscreen else { return true }
        return !window.isOnActiveSpace
    }

    /// The tab in front is such a page. Not while an agent's page is watched over it: the window's own
    /// sidebar and bars stayed away for a video nobody could see, and the
    /// sidebar couldn't be brought out at all.
    var frontFillsHere: Bool { !watchingAgent && active.map(fillsHere) ?? false }

    /// The page on screen that is one: the tab in front, or its other half
    /// in Split View.
    var fillingTab: Tab? {
        if watchingAgent { return nil }
        if prefs.splitView, let split = activeSplit,
           let filling = tabs.first(where: { split.contains($0.id) && fillsHere($0) }) {
            return filling
        }
        return active.flatMap { fillsHere($0) ? $0 : nil }
    }

    /// Whether something of the window's lies over `page` at `point`, in the
    /// window's own coordinates: a peek over the page in front (not over its
    /// own), the address field or a panel over it, the Find bar, or the
    /// folded column or strip out over the page. The page then
    /// hears nothing of the pointer there (see PageView.underCover). The
    /// column's edge while it is away, and the column sliding back in,
    /// cover the page from the pointer's moves but not from a `press`.
    func covers(_ page: NSView, at point: NSPoint, press: Bool = false) -> Bool {
        guard let window, page.window === window else { return false }
        if peekInFront, let peek = peekTab, peek.built !== page { return true }
        // The address field raised over the page in front, by ⌘L or by ⌘T's
        // floating field, dims all of that page and only that page: with
        // Split View on, the other pane is still there to point at.
        if editing, let active, !active.isBlank, active.built === page { return true }
        // What comes over the whole window: the ⌃Tab switcher, the hidden
        // elements' list and a site's style (a click beside either puts it
        // away), and Welcome.
        if tabSwitcher.visible || boosting != nil || welcoming { return true }
        // The Find bar is a pill over one corner of the page: whatever a
        // click there would land on decides. Asking the window costs far more
        // than the flags above, so only while the bar is open.
        if finding, let frame = window.contentView?.superview,
           let hit = frame.hitTest(frame.convert(point, from: nil)),
           hit !== page, !hit.isDescendant(of: page) {
            return true
        }
        guard folded, !frontFillsHere, let size = window.contentView?.bounds.size else { return false }
        // Back, forward and the address, down from the top edge (EdgeBar).
        if edgeBar.shown, EdgeBar.frame(in: size).contains(CGPoint(x: point.x, y: size.height - point.y)) { return true }
        let right = layout.sidebar && prefs.sidePosition == .right
        // Out, or still sliding back in: where it lies.
        if peeking { return columnLies(at: point) }
        guard !press else { return false }
        if ProcessInfo.processInfo.systemUptime < columnGoneAt { return columnLies(at: point) }
        // Away: the edge that brings it out. The pointer waits there for
        // the column, and a page's own menu along that edge (Gmail's rail
        // opens on hover) is not to stir for a column on its way (idea
        // 1048). Not in full screen's corner, which doesn't bring it
        // (Fold.follow).
        if !layout.sidebar { return point.y >= size.height - Fold.edge }
        if window.styleMask.contains(.fullScreen), size.height - point.y < Fold.fullScreenCorner { return false }
        let zone = prefs.sideHides ? Fold.hiddenEdge : Fold.edge
        guard right ? point.x >= size.width - zone : point.x < zone else { return false }
        // Off the very edge, over something the page has to press there
        // (Airtable's button 6 points in): the page's, hover and all
        // (idea 1308). Plain page in the band stays covered (Gmail's rail).
        if prefs.sideHides, (right ? size.width - point.x : point.x) >= Fold.trueEdge,
           EdgeAsk.pageHas(window, at: point) == true { return false }
        return true
    }
}

/// What the page under the hidden column's edge band has there, asked as
/// the pointer comes into the band (idea 1308): the same question the band
/// along the top asks (PageUnder) — a field, a button, a link, something
/// with a hand for a pointer, text. One question out at a time; the last
/// answer is kept for the point it was asked at, and the box it named.
@MainActor
enum EdgeAsk {
    private static var answer: (window: ObjectIdentifier, at: NSPoint, box: NSRect?)?
    private static var out: (point: NSPoint, since: TimeInterval)?
    private static var next: (window: NSWindow, point: NSPoint)?
    private static var ticket = 0

    /// What the page has said of `point` (the window's): true, something of
    /// its own to press there; false, nothing; nil, not asked or not yet.
    static func pageHas(_ window: NSWindow, at point: NSPoint) -> Bool? {
        guard let answer, answer.window == ObjectIdentifier(window) else { return nil }
        if let box = answer.box { return box.insetBy(dx: -0.5, dy: -0.5).contains(point) ? true : nil }
        return hypot(answer.at.x - point.x, answer.at.y - point.y) <= 3 ? false : nil
    }

    /// Asks the page under `point`, unless its answer is in already. Once it
    /// says it has something there and the pointer is still on it, the page
    /// is handed the move it was kept from, so it lights up under a pointer
    /// that hasn't moved since.
    static func ask(_ window: NSWindow, at point: NSPoint, then: (@MainActor () -> Void)? = nil) {
        guard pageHas(window, at: point) == nil else { then?(); return }
        // One at a time, but not behind a page that never answers.
        if out != nil, !late { next = (window, point); return }
        out = (point, ProcessInfo.processInfo.systemUptime)
        ticket &+= 1
        let mine = ticket
        PageUnder.ask(in: window, at: point) { [weak window] web, box in
            if mine == ticket { out = nil }
            guard let window else { return }
            answer = (ObjectIdentifier(window), point, box)
            if box != nil, let page = web as? PageView, page.covered,
               let move = NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [],
                                             timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil,
                                             eventNumber: 0, clickCount: 0, pressure: 0) {
                page.mouseMoved(with: move)
            }
            then?()
            if let waiting = next {
                next = nil
                ask(waiting.window, at: waiting.point)
            }
        }
    }

    /// Whether a question has been out longer than the edge waits.
    static var late: Bool {
        guard let out else { return false }
        return ProcessInfo.processInfo.systemUptime - out.since > Fold.askWait
    }
}

/// Over the window: the column, beside the page or folded away, and the
/// strip while it is folded; out once the pointer is at the window's chosen
/// side, the page making room, or at its top edge, over the page.
struct Fold: View {
    @ObservedObject var browser: Browser
    /// Where this window has its tabs (#502).
    private var layout: TabLayout { browser.layout }
    @ObservedObject var prefs: Preferences
    /// The column's width while its edge is held, for the page beside it
    /// (see HeldEdges).
    var onDrag: (CGFloat?) -> Void = { _ in }
    /// The window's bars lie over the page along the top, brought down in
    /// full screen: what the page has there is under them, not to press.
    var underBars = false

    /// The column going back in, a moment after the pointer left it.
    @State private var leaving: DispatchWorkItem?
    /// The column coming out, once the pointer has settled on the edge.
    @State private var arriving: DispatchWorkItem?
    /// The pointer is over the column.
    @State private var inside = false
    @State private var pointer = Pointer()
    @Environment(\.displayScale) private var displayScale

    /// How near the edge the pointer has to be.
    static let edge: CGFloat = 6
    /// For a column hidden for good, which waits for the pointer to settle
    /// (see dwell): a wider edge to find, as a hand reaches for it (#1279).
    /// A band of 10 points stayed hard to catch for a pointer arriving fast
    /// at the side (a user's report); a press in the band still reaches the
    /// page until the column is out (Browser.covers).
    static let hiddenEdge: CGFloat = 28
    /// The window's very edge, inside that band. A page's own buttons lie
    /// in the band too, Airtable's collapsed sidebar 6–12 points in: there
    /// the pointer was kept from the page (no hover), and resting on the
    /// button for the dwell brought the column out over it, which then took
    /// the click (idea 1308). Off this edge, where the page says it has
    /// something to press (EdgeAsk), the band is the page's: it hears the
    /// pointer, and the column comes only from the edge itself.
    static let trueEdge: CGFloat = 4
    /// How long the edge waits for the page's answer before leaving the
    /// band to it: a page too busy to say keeps its band, the edge itself
    /// still brings the column.
    static let askWait: TimeInterval = 0.25

    /// Whether the column hidden for good comes for the pointer resting
    /// `distance` points in from its edge, the page having said `pageHas`
    /// of what lies there (nil: not yet). True to come, false not to,
    /// nil to wait for the page.
    static func edgeComes(distance: CGFloat, pageHas: Bool?) -> Bool? {
        guard distance >= trueEdge else { return true }
        guard let pageHas else { return nil }
        return !pageHas
    }

    /// How far past the window's edge, on the column's side, the pointer
    /// still counts as on it.
    static let overshoot: CGFloat = 48
    /// How long a column brought out by a pointer flung off the window
    /// through its edge (see flung) waits for the pointer to come back.
    private static let flingHold: TimeInterval = 0.6
    /// The grace before the column goes back in. With the time the slide
    /// takes to start, the column begins to go as soon after the pointer
    /// leaves as Dia's does. Arc doesn't wait at all, which loses the column
    /// to a hand that overshoots on the way back in.
    private static let grace: TimeInterval = 0.065
    /// How far down from the top, in full screen, the edge leaves the
    /// window's buttons alone: the menu bar and the title bar macOS brings
    /// down with it.
    static let fullScreenCorner: CGFloat = 60
    /// The band along the top that is the title bar over the page. At 8
    /// it was hard to find with the pointer; 12 is still under a page's
    /// own first line of anything to click.
    static let top: CGFloat = 12
    /// How long the pointer rests on the edge before a column hidden for
    /// good, or the strip across the top, comes out: a hand on its way
    /// crosses the edge in a frame or two, and anything longer was felt as
    /// a wait (#1279; the strip's 0.15 s too, idea 1253). The strip's edge
    /// is also the way to the menu bar: its wait starts again for as long
    /// as the pointer is still rising (see rising), so a pointer only
    /// grazing it on the way up doesn't bring it out.
    static let dwell: TimeInterval = 0.05

    /// Whether the edge brings the column (or the strip) out with these
    /// mouse buttons down: not while the left one is held. The edge is
    /// watched on drags too, and a drag in the page that reached it — a
    /// text selection, cells, a row, or a page's own sidebar along the same
    /// edge pulled open (Airtable's lies 6 points in) — had the column slide
    /// out over it on the way.
    static func edgeBrings(pressed buttons: Int) -> Bool { buttons & 1 == 0 }

    /// Whether the pointer, from `last` to `point` in the window's own
    /// coordinates, is still going up: on its way past the strip's edge to
    /// the menu bar rather than come to rest on it. Against the screen's
    /// top, in full screen or a window under the menu bar's own edge, it
    /// can't rise any further, and the wait runs.
    static func rising(from last: NSPoint?, to point: NSPoint) -> Bool {
        guard let last else { return false }
        return point.y > last.y
    }

    /// Whether `point`, in the coordinates of a window of `size` in full
    /// screen, is at its top edge or over it, no further down than `reach`.
    /// Against the screen's top the pointer is a hair past the window, and
    /// on a Mac with a notch well past it, beside the camera, where the menu
    /// bar comes; `screenTop` is where the screen ends. What lies there is
    /// macOS's, not the window's, so it is never asked what is under the
    /// pointer, only whether the window is the one in `front`.
    static func atMenuBar(_ point: NSPoint, size: CGSize, screenTop: CGFloat, front: Bool, reach: CGFloat) -> Bool {
        front && point.x >= 0 && point.x < size.width && point.y <= screenTop && size.height - point.y < reach
    }

    /// How far down the strip, `strip` tall and out over the page, is held
    /// to reach for a pointer `distance` from the window's top: as far as
    /// the menu bar pushes it (`push`), and as far as it did (`was`) until
    /// the pointer is on it where it lies now. Without that the menu bar,
    /// gone up as the pointer left it for a tab, took the strip from under
    /// the pointer, which then counted as off it.
    static func lowered(was: CGFloat, push: CGFloat, distance: CGFloat, strip: CGFloat) -> CGFloat {
        distance >= push && distance < push + strip ? push : max(was, push)
    }

    var body: some View {
        ZStack(alignment: onRight ? .topTrailing : .topLeading) {
            // In the column's mode the page reaches the window's top edge —
            // beside the column, and everywhere once it is folded away — and
            // there was nowhere there to drag the window from, or to
            // double-click to fill the screen: only the column's own corner,
            // gone when folded. A band too thin to be in a page's way stands
            // in for the title bar along the whole top; the column lies over
            // it with its own. The strip across the top, folded away, leaves
            // the page the top edge too, and the same band: there was nothing
            // to take hold of until the strip came down. Unfolded, the strip
            // is its own title bar, and no band lies over its tabs.
            if layout.sidebar || folding, !browser.frontFillsHere {
                // Over the page, which keeps what it has to press there.
                DragStrip(overPage: !underBars)
                    .frame(height: Fold.top)
                    .frame(maxWidth: .infinity)
            }
            if folding, !layout.sidebar {
                // Kept while folded, above the window's top edge, and slid
                // down and back up, as the column is (see below).
                //
                // The row has no ground of its own: in the window it lies on
                // the window's. Out over the page it brings that ground along,
                // as the column does, or the page showed through between the
                // tabs, and the shadow fell from every title and icon rather
                // than from the row's edge.
                TabBar(browser: browser)
                    .modifier(FoldShadow(y: 4, behind: true, strength: browser.peeking ? 1 : 0))
                    .offset(y: browser.peeking ? 0 : -layout.strip)
                    .allowsHitTesting(browser.peeking)
            }
            ZStack(alignment: onRight ? .trailing : .leading) {
                Color.clear.frame(width: 0)
                if layout.sidebar {
                    // The one column, beside the page or folded away: ⌘S
                    // slides it rather than trading it for another. Two
                    // columns, one beside the page and one here for the fold,
                    // had every row built four times over on each ⌘S, 130 to
                    // 165ms of the main thread with 30 tabs before the slide's
                    // first frame, against a slide of 150ms (measured
                    // 2026-11-06, bench foldtime).
                    //
                    // Kept while folded, off the window's edge, and slid out
                    // and back rather than made anew each time. Made anew,
                    // every row was built again on every peek, about 60ms of
                    // the main thread before the first frame, so the column
                    // came out late; and a pointer turning back met a new
                    // column rather than the one on its way in. It stays in
                    // accessibility while away: taken out of it as it went
                    // and put back as it came, its rows had the window's
                    // whole accessibility tree rebuilt each time, up to
                    // 120ms of the main thread with the slide waiting.
                    //
                    // Its shadow falls from a ground laid under it, as the
                    // strip's does. Cast by the column itself, it was drawn
                    // again from every row, icon and title on each frame of
                    // the slide, the column's full height over: in full
                    // screen, the whole screen's, and the slide lagged there.
                    // The column's own ground is opaque, so it is the same
                    // rectangle either way. It wears the window's ground, as
                    // it does beside the page's card (see CardEdge), or its
                    // own white where the page is no card.
                    // Away exactly when the lights are, which ride with it.
                    SideBar(browser: browser, prefs: prefs, onFrame: browser.asCards,
                            corner: floating ? Metrics.cardRadius : 0, onDrag: { [pointer, onDrag] width in
                        pointer.edgeHeld = width != nil
                        onDrag(width)
                    })
                        .frame(maxHeight: .infinity, alignment: .top)
                        .modifier(FoldShadow(x: onRight ? -4 : 4, behind: true,
                                             strength: overPage ? 1 : 0,
                                             ground: browser.columnGround, corner: floating ? Metrics.cardRadius : 0))
                        // Folded away beside a page that is a card, the
                        // page has the whole window, and the column comes
                        // out over it as a card of its own, as Arc's does:
                        // clear of the window's edges, its corners round.
                        .padding(onRight ? .trailing : .leading, floating ? Metrics.cardGap : 0)
                        .padding(.vertical, floating ? Metrics.cardGap : 0)
                        // Faded rather than slid under Reduce Motion
                        // (Browser.moveColumn).
                        .animation(Motion.columnFade) { column in
                            column.opacity(lightsOff && Motion.fadesColumn ? 0 : 1)
                        }
                        .modifier(PixelOffset(offset: CGSize(width: columnOffset, height: 0), scale: displayScale))
                        // The window's buttons ride the column's own frames:
                        // on an animation of Core Animation's they ran ahead
                        // of it by a frame or two each way (see LightsRide).
                        .modifier(LightsRide(browser: browser, offset: lightsOffset, inset: lightsInset, row: browser.lightsInRow ? 1 : 0,
                                             away: columnAway, trades: tradesLights, rides: ridesLights))
                        .allowsHitTesting(!lightsOff)
                        .transition(.move(edge: onRight ? .trailing : .leading))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity,
                   alignment: onRight ? .trailing : .leading)
            // As the page beside it moves (see ContentView).
            .animation(Motion.glide, value: layout.sidebar)
            .animation(Motion.glide, value: prefs.sidePosition)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity,
               alignment: onRight ? .topTrailing : .topLeading)
        .ignoresSafeArea()
        .onAppear {
            hideLights()
            watch()
            OpenMenus.watch()
        }
        .onDisappear {
            resetPending()
            pointer.stop()
        }
        // A column folded for good is folded before there is a window to
        // hide the lights of; they go once there is one.
        .background(WindowSetup { window in
            // Not a window a trade (Browsers.rehost) has given the other
            // browser since: its buttons and pointer are that one's.
            if Browsers.tradedAway(window, from: browser) { return }
            if let bar = window.standardWindowButton(.closeButton)?.superview {
                bar.isHidden = lightsHidden && !window.styleMask.contains(.fullScreen)
                // And in their place, which nothing slides them to: opened
                // folded, or in a window whose last browser was (a trade).
                hideLights(in: window)
            }
            pointer.window = window
            watch()
        })
        // Slid with the column, they are placed frame by frame there
        // (LightsRide): placed here as well, they stood at the slide's end
        // for its first frame.
        .onChange(of: lightsHidden ? nil : lightsInset) { _, _ in if !ridesLights { hideLights() } }
        // Into full screen, the buttons are given back to macOS; out of it,
        // they go the way the fold says again.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { note in
            if (note.object as? NSWindow) === browser.window { hideLights() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { note in
            if (note.object as? NSWindow) === browser.window { hideLights() }
        }
        .onChange(of: folding) { _, _ in
            resetPending()
            watch()
        }
        // Back to the strip and then to the column again: the column comes
        // back as it rests — whole, not folded from a time nobody remembers,
        // unless Settings says it rests folded.
        .onChange(of: layout.sidebar) { _, _ in
            resetPending()
            browser.folded = layout.sidebar && prefs.sideHides
            browser.peeking = false
        }
        .onChange(of: prefs.sidePosition) { _, _ in
            resetPending()
            browser.peeking = false
            // This window's own bar: every window hears the change, and each
            // had set the front window's by its own fold, the last one
            // deciding. In full screen the buttons are macOS's to show (see
            // hideLights); hidden here, they were missing from the bar that
            // comes down with the menu bar until the column next came out.
            if let window = browser.window, let bar = window.standardWindowButton(.closeButton)?.superview {
                if browser.lightsInRow, !window.styleMask.contains(.fullScreen) {
                    settleLights(bar, in: window)
                } else {
                    Fold.reset(bar, hidden: lightsOff && !window.styleMask.contains(.fullScreen))
                }
            }
        }
        .onChange(of: layout.columnWidth) { _, _ in
            if browser.folded { hideLights() }
        }
        .onChange(of: prefs.sideHides) { _, hides in
            resetPending()
            guard layout.sidebar else { return }
            browser.peeking = false
            browser.moveColumn(out: !hides) { browser.folded = hides }
        }
        // The address typed into a row is done with, and the pointer went
        // elsewhere while it was: the column goes the way it would have.
        .onChange(of: browser.editingTab) { _, editing in
            if editing == nil, !inside, browser.peeking { peek(false) }
        }
        // The bookmarks list closed with the pointer elsewhere: the same.
        .onChange(of: browser.bookmarksOpen) { _, open in
            if !open, !inside, browser.peeking { peek(false) }
        }
        // And the Library, off its door in the column of icons.
        .onReceive(browser.librarySlide.$hangs.dropFirst()) { hangs in
            if !hangs, !inside, browser.peeking { peek(false) }
        }
        // And the address bar, typed in and closed.
        .onChange(of: browser.editingInline) { _, open in
            if !open, !inside, browser.peeking, !holding { peek(false) }
        }
        // A menu put away with the pointer off the tabs, and the site card:
        // where the pointer is decides again, without it having to move.
        // A turn later, once the menu is no longer counted.
        .onReceive(NotificationCenter.default.publisher(for: NSMenu.didEndTrackingNotification)) { _ in
            guard browser.peeking else { return }
            DispatchQueue.main.async { follow() }
        }
        .onReceive(SiteCardPanel.up.$tab.dropFirst()) { tab in
            if tab == nil, browser.peeking { DispatchQueue.main.async { follow() } }
        }
    }

    /// Something opened from the column, still open: the bookmarks list, the
    /// extensions menu, any menu (OpenMenus), the site card. Folding the
    /// column would take it along, or leave it hanging from nothing, so it
    /// holds the column out wherever the pointer has gone, on the way to a
    /// bookmark over the page included (#88). The address bar being typed in
    /// is the same: it stays until it is closed.
    private var holding: Bool {
        if browser.bookmarksOpen || browser.librarySlide.hangs || browser.editingInline || browser.peekHeld { return true }
        if #available(macOS 15.4, *), Extensions.of(browser.profileID).menuOpen { return true }
        return [OpenMenus.from, SiteCardPanel.from(in: browser.window)].contains { $0.map(onTabs) == true }
    }

    /// Whether `screen`, a point on the screen, is on the column or the
    /// strip as it stands out over the page.
    private func onTabs(_ screen: NSPoint) -> Bool {
        guard let window = browser.window else { return false }
        let point = window.convertPoint(fromScreen: screen)
        let size = window.frame.size
        guard point.x >= 0, point.x <= size.width, point.y >= 0, point.y <= size.height else { return false }
        guard layout.sidebar else { return size.height - point.y <= layout.strip + pointer.lowered }
        let distance = onRight ? size.width - point.x : point.x
        return distance <= layout.columnWidth + (floating ? Metrics.cardGap : 0)
    }

    /// Folded, and not taken over by a page filling the screen.
    private var folding: Bool {
        browser.folded && !browser.frontFillsHere
    }

    /// The column gone, or going. Fading, it stands there whole until the
    /// page under it is drawn, and comes back a turn after it is out
    /// (Browser.moveColumn).
    private var lightsOff: Bool {
        browser.fadeComes || browser.folded && !browser.peeking && !browser.fadeWaits
    }

    /// The column out over the page, its shadow on it: for a look, and
    /// until it has faded where it fades, or the shadow was gone before it.
    private var overPage: Bool {
        browser.tabsAway && (browser.peeking || browser.fadeHeld && !browser.fadesDocked)
    }

    /// The window's buttons out of sight: gone with the column, and no row
    /// above the page to be in.
    private var lightsHidden: Bool {
        lightsOff && !browser.lightsInRow
    }

    /// The column out over the page as a floating card (see body).
    private var floating: Bool {
        browser.columnFloats
    }

    /// The card stands a gap in from the window's edges. The lights ride in
    /// its corner as they do in the docked column. Down is −y in the title bar.
    static func lightsInset(floating: Bool, right: Bool, gap: CGFloat) -> CGSize {
        floating ? CGSize(width: right ? -gap : gap, height: -gap) : .zero
    }

    /// Up from the column's line to the middle of the row above the page,
    /// which is slimmer than the column's top row (Toolbar.height).
    static var rowInset: CGSize {
        CGSize(width: 0, height: (Metrics.strip(sidebar: true, compact: false) - Toolbar.height) / 2)
    }

    private var lightsInset: CGSize {
        browser.lightsInRow ? Fold.rowInset : Fold.lightsInset(floating: layout.sidebar && floating, right: onRight, gap: Metrics.cardGap)
    }

    /// How far the column is slid off the window's edge: all of it, the
    /// floating card's gap included.
    private var columnOffset: CGFloat {
        guard lightsOff, !browser.fadeHeld else { return 0 }
        return columnAway
    }

    /// The lights' own slide: the column's, but where the row above the
    /// page keeps them and the column leaves them standing.
    private var lightsOffset: CGFloat {
        browser.lightsInRow && !tradesLights ? 0 : columnOffset
    }

    /// The column has the lights somewhere the row can't: at the window's
    /// other side, or one above the other.
    private var tradesLights: Bool {
        onRight || layout.iconColumn
    }

    /// The column's offset wholly off the window's edge.
    private var columnAway: CGFloat {
        let away = layout.columnWidth + (floating ? Metrics.cardGap : 0)
        return onRight ? away : -away
    }

    /// The lights slide with the column, frame by frame (LightsRide): with
    /// the column down the side, out of full screen, where it slides.
    private var ridesLights: Bool {
        layout.sidebar && !Motion.fadesColumn && !inFullScreen
    }

    private var inFullScreen: Bool {
        browser.window?.styleMask.contains(.fullScreen) == true
    }

    private var onRight: Bool {
        layout.sidebar && prefs.sidePosition == .right
    }

    private func resetPending() {
        arriving?.cancel()
        arriving = nil
        leaving?.cancel()
        leaving = nil
        inside = false
    }

    /// The pointer is watched only while there is something folded for it
    /// to bring out; the rest of the time no move of it costs anything.
    private func watch() {
        if folding {
            // Let go of while the column is out beside the page, it may go
            // now (see follow). Not to bring it: a selection dragged to the
            // edge ends there too.
            pointer.start({ follow() }, released: { if prefs.sideMakesRoom, browser.peeking { follow() } })
        } else {
            pointer.stop()
        }
    }

    /// Opens or closes the column from the pointer's actual position, on
    /// every move. Hover events weren't enough: a view that appears under a
    /// still pointer never gets "entered", so it never gets "exited" either,
    /// and after a few quick opens and closes the column stayed open, or the
    /// edge stopped opening it.
    private func follow() {
        guard folding, let window = pointer.window, window.isVisible else { return pass() }
        let screen = BenchSeams.pointer ?? NSEvent.mouseLocation
        let point = window.convertPoint(fromScreen: screen)
        let size = window.frame.size
        let inWindow = point.x >= 0 && point.x < size.width && point.y >= 0 && point.y < size.height
        // Distance from the column's edge for the column, from the top for
        // the strip.
        let distance = layout.sidebar ? (onRight ? size.width - point.x : point.x) : size.height - point.y
        // Just past the column's edge, beside the window rather than above
        // or below it, come off the window to get there, and not on the Dock
        // or the menu bar.
        let past = onRight ? point.x - size.width : -point.x
        let beside = layout.sidebar && past > 0 && past < Fold.overshoot
            && point.y >= 0 && point.y < size.height
        let overshot = beside && pointer.crossing
            && NSScreen.screens.contains { $0.visibleFrame.contains(screen) }
        pointer.crossing = inWindow || overshot
        let last = pointer.last
        pointer.last = point
        let now = ProcessInfo.processInfo.systemUptime
        // Flung off the window through the column's edge (idea 1144): out at
        // once, as the edge would have brought it had the pointer been seen
        // there. Only with the column folded by hand, which comes at once
        // from its edge; one hidden for good waits for the pointer to settle.
        // Not while dragging something out of the window, and not with the
        // window against its screen's edge, where the pointer stops at the
        // edge itself or goes on to the display beyond (left as it was).
        let flung = layout.sidebar && !prefs.sideHides && !browser.peeking
            && NSEvent.pressedMouseButtons == 0
            && Fold.flung(from: last, to: point, size: size, right: onRight)
            && !Fold.againstScreenEdge(window, right: onRight)
            && last.map { NSWindow.windowNumber(at: window.convertPoint(toScreen: $0), belowWindowWithWindowNumber: 0) } == window.windowNumber
        if flung { pointer.flungUntil = now + Fold.flingHold }
        // Flung out, the column waits a moment for the pointer to come back,
        // while it is still beside the window on that side.
        let flingHeld = layout.sidebar && now < pointer.flungUntil && past > 0
            && point.y >= 0 && point.y < size.height
        let frontColumn = Fold.frontColumn(sidebar: layout.sidebar, key: window.isKeyWindow, main: window.isMainWindow)
        // The strip's edge in full screen, which macOS's menu bar covers. Out,
        // the strip is kept by all that came down with the menu bar.
        let screenTop = window.convertPoint(fromScreen: NSPoint(x: 0, y: window.screen?.frame.maxY ?? window.frame.maxY)).y
        let atMenuBar = !layout.sidebar && inFullScreen && Fold.atMenuBar(
            point, size: size, screenTop: screenTop,
            front: window.isKeyWindow || window.isMainWindow || BenchSeams.pointer != nil,
            reach: browser.peeking ? max(Fold.edge, browser.revealInset) : Fold.edge)
        pointer.lowered = layout.sidebar || !browser.peeking ? 0
            : Fold.lowered(was: pointer.lowered, push: browser.revealPush, distance: distance, strip: layout.strip)
        if browser.peeking {
            pass()
            // Where the pointer is decides for the column in front, as at
            // its edge below. Still ask what's under it: a popover opened
            // from the column holds it out even past its width.
            let top = Fold.windowNumber(at: screen, over: window)
            let onWindow = frontColumn || top == window.windowNumber
            let onOwnPanel = top != window.windowNumber && NSApp.windows.contains { $0.windowNumber == top }
            // Floating, the column stands a gap in from the edge, and its
            // edge to pull reaches half its width past it.
            let reach = layout.sidebar ? layout.columnWidth + (floating ? Metrics.cardGap + 5 : 0) : layout.strip + pointer.lowered
            // An extension's popup hangs from its button in the column: the
            // column stays out while it is up, or the popup is left hanging
            // from nothing (see ExtensionPopup).
            let popup = if #available(macOS 15.4, *) { ExtensionPopup.shared.isUp } else { false }
            // The edge held: the column stays out for the whole drag. Measured
            // against the width saved before it, or the strip's, the pointer
            // counted as off the column halfway and it slid away (#1462).
            // Once on the column, a little past its edge is on it still.
            let over = atMenuBar || onOwnPanel || popup || holding || pointer.edgeHeld || overshot || flingHeld
                || (onWindow && inWindow && Fold.onColumn(distance: distance, reach: reach, was: inside && layout.sidebar))
            if over != inside { inside = over }
            // Beside the page, not while the button is down: the page moves
            // over as the column goes, and a link pressed just off it was no
            // longer under the pointer when it was let go. A tab carried out
            // of the column has it stay for the same length.
            let pressing = layout.sidebar && prefs.sideMakesRoom && NSEvent.pressedMouseButtons & 1 != 0
            peek(over || pressing)
        } else if browser.lightsInRow, !onRight, Fold.besideLights(size.height - point.y) {
            // On the way to the window's buttons, at the row's start: the
            // column came out over them there, as in full screen's corner.
            pass()
        } else if atMenuBar || inWindow, distance < (layout.sidebar && prefs.sideHides ? Fold.hiddenEdge : Fold.edge),
                  // Not with the button held: a drag in the page, a text
                  // selection or Airtable's own sidebar edge pulled, came
                  // to the edge and the column slid out over it mid-drag.
                  Fold.edgeBrings(pressed: NSEvent.pressedMouseButtons),
                  // In full screen, not from the corner where macOS brings
                  // the window's buttons down with the menu bar: the column
                  // came out over them there, on the way to the red one (#241).
                  !(layout.sidebar && window.styleMask.contains(.fullScreen) && size.height - point.y < Fold.fullScreenCorner) {
            // Ask what's under the pointer only when the column's window
            // isn't in front: another app's window over it shouldn't bring
            // it out. In front, a window manager's floating panel can
            // cover the screen's outermost points without covering the column,
            // so position decides, even with picture in picture over the edge.
            guard atMenuBar || frontColumn || Fold.windowNumber(at: screen, over: window) == window.windowNumber
            else { return pass() }
            if !layout.sidebar, Fold.rising(from: last, to: point) { pass() }
            // Off the very edge of a column hidden for good: ask the page
            // what is there before the dwell is out (idea 1308).
            if layout.sidebar, prefs.sideHides, distance >= Fold.trueEdge { EdgeAsk.ask(window, at: point) }
            if arriving == nil { arrive() }
        } else if flung {
            pass()
            peek(true)
            // Gone in again once the hold is over, should the pointer not
            // move again before then.
            DispatchQueue.main.asyncAfter(deadline: .now() + Fold.flingHold + 0.01) { follow() }
        } else if overshot {
            // Off the window, so whatever is under the pointer isn't it. The
            // wait starts again with every move: the column comes once the
            // pointer stops, not while it is on its way somewhere else.
            // Unless it is pinned against the screen's own edge, with no
            // display beyond: it has nowhere else to be going. A window kept
            // off the screen's edge by a tiling window manager's gaps
            // otherwise always waited here, and a hand still settling after
            // the fling started the wait again with every move. Not with the
            // Dock hidden on that side, which the same push brings out.
            let further = NSPoint(x: screen.x + (onRight ? 1 : -1), y: screen.y)
            if NSScreen.screens.contains(where: { NSMouseInRect(further, $0.frame, false) })
                || Fold.dockHides(right: onRight) {
                arrive(resting: true)
            } else {
                pass()
                peek(true)
            }
        } else {
            pass()
        }
    }

    /// Whether the left edge, `down` points from the window's top, is beside
    /// its buttons in the row above the page (Browser.lightsInRow): the edge
    /// leaves that corner alone.
    static func besideLights(_ down: CGFloat) -> Bool {
        down < Toolbar.height
    }

    /// The window under the pointer at `screen`. The bench's pointer is over
    /// a window staged off every screen, which macOS finds nothing at.
    private static func windowNumber(at screen: NSPoint, over window: NSWindow) -> Int {
        BenchSeams.pointer == nil ? NSWindow.windowNumber(at: screen, belowWindowWithWindowNumber: 0) : window.windowNumber
    }

    static func frontColumn(sidebar: Bool, key: Bool, main: Bool) -> Bool {
        sidebar && (key || main)
    }

    /// Whether a pointer `distance` from the window's edge is on a column
    /// that reaches `reach` from it, out over the page. Once on it (`was`)
    /// it is on it a little past its edge too (Metrics.columnSlack): the
    /// column went the moment the pointer was past its width, and aiming
    /// at a row's close button, a few points too far slid it away from
    /// under the hand. Coming from the page it is on the column at its
    /// width only, as before, so the slack never brings or keeps a column
    /// the pointer wasn't on.
    static func onColumn(distance: CGFloat, reach: CGFloat, was: Bool) -> Bool {
        distance < reach + (was ? Metrics.columnSlack : 0)
    }

    /// Whether a move of the pointer from `last` to `point`, both in the
    /// window's own coordinates, left the window through the column's
    /// side (`right`, or the left): from inside the window to past that
    /// edge, crossing its line between the window's top and bottom. Between
    /// two samples of a fast hand the pointer can go from the page to well
    /// past the edge, and was never seen at the edge or just past it at
    /// all (idea 1144). Zen counts the crossing, and so does this.
    static func flung(from last: NSPoint?, to point: NSPoint, size: CGSize, right: Bool) -> Bool {
        guard let last, last.x >= 0, last.x < size.width, last.y >= 0, last.y < size.height else { return false }
        let edge = right ? size.width : 0
        let past = right ? point.x - size.width : -point.x
        guard past > 0, point.x != last.x else { return false }
        // Where the move crossed the edge's line: within the window's height,
        // not off its top or bottom corner on the way somewhere above or below.
        let t = (edge - last.x) / (point.x - last.x)
        let y = last.y + (point.y - last.y) * t
        return y >= 0 && y < size.height
    }

    /// Whether the window's `right` (or left) side lies on its screen's own
    /// edge, or past it.
    static func againstScreenEdge(_ window: NSWindow, right: Bool) -> Bool {
        guard let screen = window.screen?.frame else { return true }
        return right ? window.frame.maxX >= screen.maxX - 1 : window.frame.minX <= screen.minX + 1
    }

    /// Whether the Dock hides on the screen's `right` (or left) edge, and
    /// comes out there when the pointer pushes against it.
    static func dockHides(right: Bool) -> Bool {
        guard let dock = UserDefaults(suiteName: "com.apple.dock"), dock.bool(forKey: "autohide") else { return false }
        return dock.string(forKey: "orientation") == (right ? "right" : "left")
    }

    /// The pointer on the edge: out at once, or after the dwell when the
    /// column is folded for good, and always for the strip, whose edge is
    /// the way to the menu bar, and for the pointer just past the edge.
    /// Where the page makes room for the column, always after the dwell: a
    /// pointer only crossing the edge is no reason to move what is being
    /// read.
    private func arrive(resting: Bool = false, after wait: TimeInterval = Fold.dwell) {
        guard resting || !layout.sidebar || prefs.sideHides || prefs.sideMakesRoom else { return peek(true) }
        pass()
        let coming = DispatchWorkItem {
            arriving = nil
            // Pressed during the wait: the hand is at work in the page.
            guard resting || Fold.edgeBrings(pressed: NSEvent.pressedMouseButtons) else { return }
            // Off the very edge, over a button of the page's, the band is
            // the page's: the column comes from the edge itself (idea 1308).
            if !resting, layout.sidebar, prefs.sideHides, let window = pointer.window {
                let point = window.convertPoint(fromScreen: NSEvent.mouseLocation)
                let distance = onRight ? window.frame.width - point.x : point.x
                switch Fold.edgeComes(distance: distance, pageHas: EdgeAsk.pageHas(window, at: point)) {
                case false?: return
                case nil:
                    // The page has yet to answer: a moment more, unless it
                    // is too busy to, and the band stays its own.
                    guard !EdgeAsk.late else { return }
                    EdgeAsk.ask(window, at: point)
                    return arrive(after: 0.02)
                case true?: break
                }
            }
            peek(true)
        }
        arriving = coming
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: coming)
    }

    /// The pointer crossed the edge without stopping.
    private func pass() {
        guard let arriving else { return }
        arriving.cancel()
        self.arriving = nil
    }

    /// Out at once; in only once the pointer has stayed away for the grace,
    /// counted from when it left rather than from its latest move.
    private func peek(_ out: Bool) {
        if out {
            if let leaving {
                leaving.cancel()
                self.leaving = nil
            }
            // Beside the page, Browser.peek knows one already on its way.
            guard prefs.sideMakesRoom || !browser.peeking else { return }
            browser.peek(true)
        } else {
            guard leaving == nil else { return }
            let going = DispatchWorkItem {
                leaving = nil
                guard browser.editingTab == nil, !holding else { return }
                // Pressed since, beside the page: once it is let go (see follow).
                guard !layout.sidebar || !prefs.sideMakesRoom || NSEvent.pressedMouseButtons & 1 == 0 else { return }
                browser.peek(false)
            }
            leaving = going
            DispatchQueue.main.asyncAfter(deadline: .now() + Fold.grace, execute: going)
        }
    }

    /// The title bar's own view holds the three buttons and the resting
    /// circles drawn over them while the app is behind (see RestingLights),
    /// so hiding it hides both, and hidden buttons take no clicks.
    private func hideLights(in own: NSWindow? = nil) {
        guard let window = own ?? browser.window, let bar = window.standardWindowButton(.closeButton)?.superview else { return }
        // In full screen the buttons are macOS's to show, in the bar that
        // comes down with the menu bar; hidden or slid away here, they were
        // missing from it, or out of reach behind the column (#241).
        if window.styleMask.contains(.fullScreen) {
            bar.layer?.removeAnimation(forKey: "fold")
            LightsRide.place(bar, offset: 0, hidden: false)
            return
        }
        // The column fades where it stands, and in the row they stay.
        if browser.lightsInRow { return settleLights(bar, in: window) }
        let traded = browser.lightsAtRow && tradesLights
        if browser.lightsAtRow {
            browser.lightsAtRow = false
            Lights.refreshIfMoved(window)
        }
        if layout.sidebar {
            // Ridden frame by frame with the column (LightsRide), unless it fades.
            if Motion.fadesColumn {
                Fold.slide(bar, off: lightsOff, by: layout.columnWidth, right: onRight, inset: lightsInset, anew: traded)
            } else {
                LightsRide.place(bar, offset: columnOffset, inset: lightsInset, hidden: lightsOff)
            }
        } else {
            Fold.slide(bar, off: lightsOff, by: layout.strip, up: true)
        }
    }

    /// The lights in the row above the page at once, nothing sliding. From
    /// a corner they couldn't stay in (`tradesLights`), they fade in there
    /// as the column fades out.
    private func settleLights(_ bar: NSView, in window: NSWindow) {
        let traded = !browser.lightsAtRow && tradesLights
        if !browser.lightsAtRow {
            browser.lightsAtRow = true
            Lights.refreshIfMoved(window)
        }
        if traded, Motion.fadesColumn {
            Fold.slide(bar, off: false, by: 0, inset: Fold.rowInset, anew: true)
        } else {
            Fold.reset(bar, inset: Fold.rowInset, hidden: false)
        }
    }

    /// The window in front's title bar, for the bench.
    static var titlebar: NSView? {
        Links.window?.standardWindowButton(.closeButton)?.superview
    }

    /// Bumped by every slide, so one that was overtaken doesn't hide the
    /// lights on its way out.
    private static var slides = 0

    /// Drop an overtaken slide when the column changes sides.
    static func reset(_ bar: NSView, inset: CGSize = .zero, hidden: Bool) {
        slides += 1
        bar.layer?.removeAnimation(forKey: "fold")
        LightsRide.place(bar, offset: 0, inset: inset, hidden: hidden)
    }

    /// The lights ride with the column, as everything else in its corner
    /// does. Shown or hidden at once, they stood in their place while the
    /// column was still sliding in under them, and vanished before it had
    /// gone. So they come in from the chosen edge and go back off it, on the
    /// column's own spring (Motion.fold, in Core Animation's terms) — from
    /// wherever they are, when the pointer turns back halfway. `up` sends
    /// the strip's lights off the top edge. `anew`: they were somewhere else
    /// in the window until now, so a fade has them come from nothing.
    static func slide(_ bar: NSView, off: Bool, by width: CGFloat, up: Bool = false,
                      right: Bool = false, inset: CGSize = .zero, anew: Bool = false) {
        slides += 1
        let turn = slides
        guard let layer = bar.layer else {
            bar.isHidden = off
            return
        }
        LightsRide.position(bar, layer: layer, offset: 0, inset: inset)
        // Faded in place with the column (Browser.moveColumn), from how much
        // of them shows, read before the fade they are on is let go of:
        // turned back halfway, they blinked.
        if !up, Motion.fadesColumn {
            let from = bar.isHidden || anew ? 0 : (layer.presentation()?.opacity ?? 1)
            let to: Swift.Float = off ? 0 : 1
            layer.removeAnimation(forKey: "fold")
            guard from != to else {
                bar.isHidden = off
                return
            }
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = from
            fade.toValue = to
            fade.duration = Motion.fade
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            fade.fillMode = .forwards
            fade.isRemovedOnCompletion = false
            bar.isHidden = false
            CATransaction.begin()
            CATransaction.setCompletionBlock {
                MainActor.assumeIsolated {
                    guard turn == slides else { return }
                    layer.removeAnimation(forKey: "fold")
                    bar.isHidden = off
                }
            }
            layer.add(fade, forKey: "fold")
            CATransaction.commit()
            return
        }
        // With Reduce Motion on, the column comes and goes at once, and the
        // lights with it.
        if Motion.reduced {
            layer.removeAnimation(forKey: "fold")
            bar.isHidden = off
            return
        }
        // Up is +y in a superview that isn't flipped, -y in one that is.
        let path = up ? "transform.translation.y" : "transform.translation.x"
        let gone: CGFloat = up ? ((bar.superview?.isFlipped ?? false) ? -width : width)
            : (right ? width : -width)
        let other = up ? "transform.translation.x" : "transform.translation.y"
        let moving = layer.animation(forKey: "fold") != nil
        // A slide still running on the other axis — the layout was switched
        // halfway — is simply let go.
        if moving, (layer.animation(forKey: "fold") as? CABasicAnimation)?.keyPath == other {
            layer.removeAnimation(forKey: "fold")
        }
        let still = layer.animation(forKey: "fold") != nil
        let from = still
            ? (layer.presentation()?.value(forKeyPath: path) as? CGFloat ?? 0)
            : (bar.isHidden ? gone : 0)
        let to: CGFloat = off ? gone : 0
        guard from != to else {
            layer.removeAnimation(forKey: "fold")
            bar.isHidden = off
            return
        }
        let spring = Motion.folding(out: !off, keyPath: path)
        spring.fromValue = from
        spring.toValue = to
        spring.fillMode = .forwards
        spring.isRemovedOnCompletion = false
        bar.isHidden = false
        CATransaction.begin()
        CATransaction.setCompletionBlock {
            MainActor.assumeIsolated {
                guard turn == slides else { return }
                layer.removeAnimation(forKey: "fold")
                bar.isHidden = off
            }
        }
        layer.add(spring, forKey: "fold")
        CATransaction.commit()
    }
}

/// The window's buttons, slid off the window's edge with the column and back
/// on the column's own frames. Slid by an animation of Core Animation's of
/// their own on the same spring, they started a frame or two ahead of the
/// column each way, measured frame by frame (Bench foldframes "track"): the
/// column moves on SwiftUI's frames, worked out on the main thread, and
/// Core Animation's ran on without it. Here each frame of the column's
/// offset puts the buttons there too, in the same pass, so they are on
/// screen together, and a stalled frame holds both.
///
/// `row` is how far they have gone over from the column to the row above the
/// page (Browser.lightsInRow), on the same frames. From a column on the left
/// they only move up to the row's middle (`inset`). Where the column has
/// them somewhere the row can't (`trades`), the first half of the way is the
/// column's, fading, and the second the row's, coming in: there is one set
/// of buttons, so never two places at once.
private struct LightsRide: ViewModifier, Animatable {
    let browser: Browser
    var offset: CGFloat
    var inset: CGSize
    var row: CGFloat
    /// The offset wholly off the window's edge, where they are hidden.
    let away: CGFloat
    let trades: Bool
    let rides: Bool

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, CGSize.AnimatableData> {
        get { AnimatablePair(AnimatablePair(offset, row), inset.animatableData) }
        set {
            offset = newValue.first.first
            row = newValue.first.second
            inset.animatableData = newValue.second
        }
    }

    func body(content: Content) -> some View {
        let atRow = row >= 0.5
        content.background(LightsRider(browser: browser, atRow: atRow, offset: atRow ? 0 : offset, inset: inset,
                                       opacity: trades ? min(1, abs(2 * row - 1)) : 1,
                                       hidden: !atRow && abs(offset) >= abs(away) - 0.5, rides: rides))
    }

    /// The buttons' bar at `offset`, out of sight once wholly off the edge.
    @MainActor static func place(_ bar: NSView, offset: CGFloat, inset: CGSize = .zero, opacity: CGFloat = 1, hidden: Bool) {
        if bar.alphaValue != opacity { bar.alphaValue = opacity }
        guard let layer = bar.layer else {
            bar.isHidden = hidden
            return
        }
        layer.removeAnimation(forKey: "fold")
        position(bar, layer: layer, offset: offset, inset: inset)
        if bar.isHidden != hidden { bar.isHidden = hidden }
    }

    @MainActor static func position(_ bar: NSView, layer: CALayer, offset: CGFloat, inset: CGSize) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // The slide is the layer's. The inset stays when the slide ends, so
        // AppKit needs it too: slid on the layer alone, a button took its
        // clicks a gap away from where it was drawn. No view's frame moves.
        let origin = NSPoint(x: -inset.width, y: -inset.height)
        if bar.bounds.origin != origin { bar.setBoundsOrigin(origin) }
        layer.setAffineTransform(CGAffineTransform(translationX: offset, y: 0))
        CATransaction.commit()
    }
}

/// Where LightsRide reaches the window: updated with every frame of the
/// offset it is handed.
private struct LightsRider: NSViewRepresentable {
    let browser: Browser
    let atRow: Bool
    let offset: CGFloat
    let inset: CGSize
    let opacity: CGFloat
    let hidden: Bool
    let rides: Bool

    func makeNSView(context: Context) -> NSView { Rider() }

    func updateNSView(_ view: NSView, context: Context) {
        guard rides, let window = view.window, !window.styleMask.contains(.fullScreen),
              let bar = window.standardWindowButton(.closeButton)?.superview else { return }
        if browser.lightsAtRow != atRow {
            browser.lightsAtRow = atRow
            Lights.refreshIfMoved(window)
        }
        LightsRide.place(bar, offset: offset, inset: inset, opacity: opacity, hidden: hidden)
    }

    private final class Rider: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// The shadow the column or the strip casts over the page while it is out.
/// It draws past their edge, where a slide by their own size doesn't take
/// it: sliding away, the column was gone and its shadow still lay along the
/// window's edge, until it vanished at once (#441). So it goes with the
/// slide, from full to nothing, and is gone when they are. The slide itself
/// stays their size: the window's buttons ride in the column's corner by
/// exactly that much.
private struct FoldShadow: ViewModifier {
    var x: CGFloat = 0
    var y: CGFloat = 0
    /// Cast from a ground laid behind: the strip has no ground of its own,
    /// and a shadow from the row itself fell from every title and icon.
    /// Combined with the slide, this comes first and the offset second: the
    /// offset moves only what it wraps, and a ground laid outside it
    /// stayed where the column or the strip had been, a blank band over the
    /// page until the slide was over.
    var behind = false
    var strength: Double = 1
    /// Left out where the window's glass is to show through (see Glass.swift).
    var ground = true
    /// Round, for the column floating over the page as a card.
    var corner: CGFloat = 0

    func body(content: Content) -> some View {
        let color = Color.black.opacity(0.14 * strength)
        if behind {
            content.background {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(ground ? Palette.ground : Color.clear)
                    .shadow(color: color, radius: 20, x: x, y: y)
            }
        } else {
            content.shadow(color: color, radius: 20, x: x, y: y)
        }
    }
}

/// The pointer's moves, wherever it goes, while something is folded: over
/// this app's windows, and over everything else while another app is in
/// front, since the edge is still the edge with Search behind.
@MainActor
private final class Pointer {
    weak var window: NSWindow?
    /// The pointer is over the window, or just went off the column's edge from
    /// it and hasn't gone further.
    var crossing = false
    /// Where the pointer was at the move before, in the window's own
    /// coordinates.
    var last: NSPoint?
    /// Until when a column brought out by a fling off the window's edge
    /// stays out for the pointer to come back (see Fold.flung).
    var flungUntil: TimeInterval = 0
    /// How far the strip out over the page is held to be pushed down by the
    /// menu bar in full screen (see Fold.lowered).
    var lowered: CGFloat = 0
    /// The column's edge is held: its width is the drag's, not yet saved,
    /// and the pointer can be anywhere along the drag (#1462).
    var edgeHeld = false
    private var local: Any?
    private var global: Any?
    /// The window's own say on mouse-moved events, given back when the
    /// watch ends.
    private var accepted = false

    func start(_ moved: @escaping @MainActor () -> Void, released: @escaping @MainActor () -> Void) {
        guard local == nil, let window else { return }
        crossing = false
        last = nil
        flungUntil = 0
        lowered = 0
        // The pointer's moves reach the monitor wherever it is over the
        // window, not only over what tracks it — for as long as the watch
        // lasts, and no longer.
        accepted = window.acceptsMouseMovedEvents
        window.acceptsMouseMovedEvents = true
        let moves: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .leftMouseUp]
        local = NSEvent.addLocalMonitorForEvents(matching: moves) { event in
            // The page hears the button come up before it is moved.
            if event.type == .leftMouseUp {
                DispatchQueue.main.async { MainActor.assumeIsolated { released() } }
            } else {
                MainActor.assumeIsolated { moved() }
            }
            return event
        }
        global = NSEvent.addGlobalMonitorForEvents(matching: moves) { event in
            MainActor.assumeIsolated { event.type == .leftMouseUp ? released() : moved() }
        }
    }

    func stop() {
        guard local != nil || global != nil else { return }
        if let local { NSEvent.removeMonitor(local) }
        if let global { NSEvent.removeMonitor(global) }
        local = nil
        global = nil
        window?.acceptsMouseMovedEvents = accepted
    }
}

/// What a page has yet to draw while it grows (see Browser.cover): its
/// own colour, never in the way of the pointer.
class FoldCover: NSView {
    /// Pages about to grow with ⌘S, whose new room a cover is coming for:
    /// the stage doesn't clear their ground for it as well (see
    /// PaneStage.backPages).
    @MainActor static let coming = NSHashTable<WKWebView>.weakObjects()
    /// Pages laid out again at every frame of ⌘S's slide, what they have
    /// yet to draw covered by their stage meanwhile (PinnedDrawing): their
    /// own ground isn't turned off for it either (see PaneStage.backPages).
    @MainActor static let sliding = NSHashTable<WKWebView>.weakObjects()

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var isOpaque: Bool { true }
}

/// The loading line (idea 269, #1650): a line along the page's top, as far
/// as WebKit says the page has come and slowly on between its steps
/// (LoadingCourse), only until there is something to read (PageArrival):
/// WebKit's own measure waits for the last image and tracker, and a page
/// already there to read read as stuck. First only with the tabs folded
/// away, where the ring on the tab was out of sight; with the tabs in sight
/// too since 98550e04. Drawn by a layer watching the view, so the page's
/// progress never makes SwiftUI lay anything out again.
struct LoadingLine: NSViewRepresentable {
    let web: WKWebView?
    /// The space's colour (Palette.accent).
    var tint: Color? = nil

    func makeNSView(context: Context) -> LineView { LineView() }
    func updateNSView(_ view: LineView, context: Context) {
        view.tint = tint
        view.watch(web)
    }
    static func dismantleNSView(_ view: LineView, coordinator: ()) { view.watch(nil) }

    final class LineView: NSView {
        private let line = CALayer()
        private var watched: [NSKeyValueObservation] = []
        private weak var web: WKWebView?
        /// The page's load the line is of (PageView.loadNumber).
        private var load = 0
        private var course = LoadingCourse()
        /// What the bench reads: shown, and how far along by WebKit's word.
        private(set) var shown = false
        private(set) var fraction: Double = 0
        private static let across = "transform.scale.x"
        private static let lit = 0.9
        var tint: Color? {
            didSet { if tint != oldValue { paint() } }
        }

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            paint()
            line.anchorPoint = .zero
            layer?.addSublayer(line)
            draw()
        }

        required init?(coder: NSCoder) { nil }

        /// Seen, never pressed.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override var isFlipped: Bool { true }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            paint()
        }

        /// A layer's colour is fixed when set: set again for a dark window,
        /// where ink is light.
        private func paint() {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                line.backgroundColor = NSColor(Palette.accent(tint)).cgColor
            }
        }

        func watch(_ next: WKWebView?) {
            guard next !== web || (next == nil && !watched.isEmpty) else { return }
            if shown { (web as? PageView)?.lineLeft = course.place(at: CACurrentMediaTime()) }
            watched = []
            web = next
            shown = false
            fraction = 0
            course = LoadingCourse()
            draw()
            guard let next else { return }
            let changed: @Sendable () -> Void = { [weak self] in MainActor.assumeIsolated { self?.follow() } }
            watched = [
                next.observe(\.estimatedProgress, options: [.new]) { _, _ in changed() },
                next.observe(\.isLoading, options: [.new]) { _, _ in changed() },
            ]
            if let page = next as? PageView {
                watched += [
                    page.observe(\.readable, options: [.new]) { _, _ in changed() },
                    page.observe(\.loadNumber, options: [.new]) { _, _ in changed() },
                ]
            }
            // A tab gone to while it loads: as far as its page has come at
            // once, not run there from the left.
            follow(from: max((next as? PageView)?.lineLeft ?? 0, next.estimatedProgress))
        }

        /// What the page says now, taken up. A load that has just begun
        /// starts from the left, or `from` where it was already under way.
        private func follow(from place: Double? = nil) {
            guard let web else { return }
            let page = web as? PageView
            guard web.isLoading, page?.readable != true else {
                if shown { end() }
                return
            }
            let number = page?.loadNumber ?? 0
            let begins = !shown || number != load
            if begins {
                shown = true
                load = number
                if let place { course.start(at: place) } else { course.start(stale: web.estimatedProgress) }
            }
            let seen = inSight
            let goes = course.step(web.estimatedProgress, now: CACurrentMediaTime(),
                                   runs: seen ? Motion.lineRuns : 0, creeps: seen ? Motion.lineCreeps : 0)
            fraction = course.reached
            if begins || goes { draw() }
        }

        /// Run to the end, then fade, as a line that just stopped halfway
        /// reads as a page that didn't come.
        private func end() {
            shown = false
            fraction = 1
            let seen = inSight
            course.finish(now: CACurrentMediaTime(), runs: seen ? Motion.lineRuns : 0)
            draw()
            guard seen, let fade = Motion.through("opacity", from: LineView.lit, [
                .init(to: LineView.lit, takes: Motion.lineRuns), .init(to: 0, takes: Motion.lineFades),
            ]) else { return }
            line.add(fade, forKey: "fade")
        }

        /// The course handed to the layer, in place of the one before.
        private func draw() {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            line.removeAllAnimations()
            line.opacity = shown ? Swift.Float(LineView.lit) : 0
            line.setValue(course.end, forKeyPath: LineView.across)
            if let move = Motion.through(LineView.across, from: course.from, course.legs) {
                move.beginTime = line.convertTime(course.began, from: nil)
                line.add(move, forKey: "run")
            }
            CATransaction.commit()
        }

        /// As wide as the page and scaled to how far along it is, so a
        /// window made wider or narrower leaves its move as it was.
        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            line.bounds = CGRect(x: 0, y: 0, width: bounds.width, height: Metrics.loadingLine)
            CATransaction.commit()
        }

        // MARK: nothing runs where nobody sees it

        private var inSight: Bool {
            window?.occlusionState.contains(.visible) == true && !isHiddenOrHasHiddenAncestor
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let seen = NSWindow.didChangeOcclusionStateNotification
            NotificationCenter.default.removeObserver(self, name: seen, object: nil)
            if let window { NotificationCenter.default.addObserver(self, selector: #selector(sightChanged), name: seen, object: window) }
            sightChanged()
        }

        override func viewDidHide() {
            super.viewDidHide()
            sightChanged()
        }

        override func viewDidUnhide() {
            super.viewDidUnhide()
            sightChanged()
        }

        @objc private func sightChanged() {
            if inSight { return follow() }
            course.rest(now: CACurrentMediaTime())
            draw()
        }

        // MARK: what the bench reads

        /// Where the line really is on screen, how much of it shows, and
        /// whether anything moves it: the presentation's word, not the
        /// course's.
        var drawn: (at: Double, opacity: Double, moves: Bool) {
            let layer = line.presentation() ?? line
            return ((layer.value(forKeyPath: LineView.across) as? NSNumber)?.doubleValue ?? 0,
                    Double(layer.opacity), line.animationKeys()?.isEmpty == false)
        }
    }
}

/// The loading line for the tab in front, following its view as it is
/// built, woken or let go.
struct TabLoadingLine: View {
    @ObservedObject var tab: Tab
    /// Not read: a view built or let go says nothing itself, and is always
    /// followed by the load it was built for starting, or ending.
    @ObservedObject var nav: Navigation
    var tint: Color? = nil

    var body: some View {
        LoadingLine(web: tab.isWeb ? tab.built : nil, tint: tint)
            .frame(height: Metrics.loadingLine)
            .allowsHitTesting(false)
    }
}

/// The window's stage held at one size while ⌘S slides the column
/// (Browser.holdPage), or the side panel slides (Browser.slidePanel), its
/// pages going with the card inside it (PageRide).
///
/// Coming back, the page keeps the room it was laid out at before the
/// column started, which the stage writes down each time it is laid out
/// (`laid`): taken here, before the column moves, the page is never laid
/// out at the column's room on the way, and nothing is worked out twice.
/// Set from the stage once the column had moved, the window was laid out a
/// second time in the press's first frame, 12 ms before the slide could
/// start. Going away, the page takes its room at once, the column's gone.
@MainActor
final class FoldHold: ObservableObject {
    @Published private(set) var on = false
    /// The room and far gap the page keeps while held, or nil for its own.
    private(set) var room: CGSize?
    private(set) var far: CGFloat?
    /// The same of the side panel's room, as it opens (Browser.slidePanel).
    private(set) var panel: CGFloat?
    /// What the side panel closed on, drawn in it until it has slid away,
    /// and what is to be done then.
    private(set) var closing: SidePanelContent?
    private var closed: (() -> Void)?
    /// Where the stage last laid the page out: the room it left the chrome,
    /// the far gap and the side panel's room. Written as it is laid out,
    /// never published.
    var laid: (room: CGSize, far: CGFloat, panel: CGFloat) = (.zero, 0, 0)

    /// The pages are laid out at their new size at once (PageRide.whole).
    private(set) var whole = false

    func start(keeping: Bool, whole: Bool = false) {
        room = keeping ? laid.room : nil
        far = keeping ? laid.far : nil
        self.whole = whole
        if !on { on = true }
    }

    /// The side panel opening, the page kept as wide as it is until it has;
    /// or `closing`, the page its room at once. What ⌘S holds, if it is
    /// under way, is left as it is: the page has the larger of its sizes on
    /// either side.
    func startPanel(closing content: SidePanelContent? = nil, then done: (() -> Void)? = nil) {
        gone()
        panel = done == nil ? laid.panel : nil
        closing = content
        closed = done
        if !on { on = true }
    }

    /// The panel out of the window, or back in it before it was.
    private func gone() {
        let done = closed
        closing = nil
        closed = nil
        done?()
    }

    func end() {
        gone()
        room = nil
        far = nil
        panel = nil
        whole = false
        if on { on = false }
    }
}
