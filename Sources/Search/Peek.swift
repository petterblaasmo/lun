import SwiftUI
import WebKit

// A peek at a link, Arc's way: a modified click opens its page in a panel
// over the one you are reading, which stays where it was underneath. Escape,
// a click beside the panel or its cross puts it away; its other button keeps
// it, as a tab beside this one, loaded as it is.
//
// The link's right-click menu says it too, Peek at Link. Shift-click is the
// click, unless Preferences.peekClick says another; every text that names it
// reads that.
//
// The page is a tab of its own, only not in the row: keeping it is moving
// it there, with nothing loaded twice.
//
// One way in, showPeek, and two out: closePeek puts it away, and keepPeek
// grows it to the place it will have and lands it there as the tab.

/// A peek being kept, growing on the way. Its own id tells one from the
/// next: what waits for it to be over asks whether it is still this one.
struct PeekGrowth: Equatable {
    let id = UUID()
    /// Where its page will be once it is a tab, in the window from the top
    /// left (PaneStage.place). None: all the room the peek has.
    let place: CGRect?
}

/// Where a peek was asked for. It comes out of the link that was pressed and
/// goes back to it, so the eye that was on the link is where it begins.
struct PeekOrigin: Equatable {
    /// The press, in the window from the top left. None for a peek nobody
    /// pressed for just now: a page's own window, a script's.
    var press: CGPoint?

    /// How old a press can be and still be the one that asked.
    static let fresh: TimeInterval = 2

    init(press: CGPoint? = nil) { self.press = press }

    /// The window's last press, if it is new enough (Browser.lastPress).
    init(last: (at: CGPoint, time: CFTimeInterval)?, now: CFTimeInterval = CACurrentMediaTime()) {
        press = last.flatMap { now - $0.time < Self.fresh ? $0.at : nil }
    }

    /// The point of the panel at `panel` in the window that stays put as it
    /// comes and goes, as a share of it: the press, or the point nearest it
    /// for a press beside the panel. Its middle with none.
    func anchor(in panel: CGRect) -> UnitPoint {
        guard let press, panel.width > 0, panel.height > 0 else { return .center }
        return UnitPoint(x: min(1, max(0, (press.x - panel.minX) / panel.width)),
                         y: min(1, max(0, (press.y - panel.minY) / panel.height)))
    }
}

/// A peek waiting on the tab it was opened from while another tab's is the
/// one up (Browser.parkedPeeks), with where it came from, which it still goes
/// back to.
struct ParkedPeek {
    let page: Tab
    let origin: PeekOrigin
}

extension Browser {
    /// Every peeked page this window has: the one up or hidden, and those
    /// waiting on other tabs.
    var allPeekPages: [Tab] {
        parkedPeeks.values.map(\.page) + [peekTab].compactMap { $0 }
    }

    /// The peek opened from a tab, in front or waiting: whose icon it wears.
    func peek(of tab: Tab) -> Tab? {
        peekFrom == tab.id ? peekTab : parkedPeeks[tab.id]?.page
    }

    /// The peeked page a web view is, in front or waiting.
    func peekPage(of webView: WKWebView) -> Tab? {
        allPeekPages.first { $0.built === webView }
    }

    /// Shown. With Settings › Keyboard & Mouse › Peek stays with its tab on,
    /// only while the tab it was opened from is on screen: another tab
    /// hides it, and coming back shows it again. Off, another tab puts it
    /// away (see select), so a peek is always in front.
    var peekInFront: Bool {
        guard peekTab != nil else { return false }
        guard prefs.peekStays, let peekFrom else { return true }
        return visibleTabIDs.contains(peekFrom)
    }

    /// A peek hidden behind another tab (see peekInFront) is out of sight,
    /// so it plays and hears nothing: its video and sound wait, its camera
    /// and microphone are muted, and all of it goes on when it is in front
    /// again, with any question it asked meanwhile (see ask(from:)). A
    /// camera or microphone question already up for it is answered no:
    /// left over the tab in front, it would pass for that tab's. Told
    /// whenever the tab in front, the pairs, Split View or the setting
    /// changes.
    func followPeek() {
        guard let page = peekTab else { return }
        let shown = peekInFront
        // In front, it is the tab extensions find there; hidden, it isn't.
        if #available(macOS 15.4, *) { Extensions.of(profileID).settle(self) }
        if shown {
            hush(page, false)
            peekSeen = page.id
            // Asleep since, as a tab left as long would be, or its page went
            // while it was hidden (pageProcessEnded): back now.
            if !page.wake(), page.stale { page.revive() }
        } else {
            leavePeek(page)
        }
        if shown, let held = heldDialogs.removeValue(forKey: page.id) {
            DispatchQueue.main.async { held.forEach { $0.present() } }
        }
    }

    /// A peek's page gone out of sight, hidden or waiting on its tab: it
    /// plays, hears and asks nothing, and is left from now on.
    private func leavePeek(_ page: Tab) {
        hush(page, true)
        settleCapture(for: page)
        if let web = page.built { cancelDisplay(for: web) }
        guard peekSeen == page.id else { return }
        peekSeen = nil
        page.touch()
    }

    /// The tab in front changed. One with a peek of its own waiting has it
    /// back, and the one that was up waits on its own tab in turn: every tab
    /// keeps the peek opened from it, and one is up at a time. A tab with
    /// none leaves the last one where it is, hidden (see peekInFront).
    func switchPeeks(to id: Tab.ID) {
        guard peekFrom != id, parkedPeeks[id] != nil else { return }
        // One on its way to being a tab gets there first (see landPeek).
        guard peekGrowth == nil else { return }
        parkPeek()
        guard let waiting = parkedPeeks.removeValue(forKey: id) else { return }
        peekOrigin = waiting.origin
        peekTab = waiting.page
        peekFrom = id
    }

    /// The peek that is up put aside, to wait on the tab it was opened from.
    private func parkPeek() {
        guard let page = peekTab, let from = peekFrom else { return }
        parkedPeeks[from] = ParkedPeek(page: page, origin: peekOrigin)
        peekTab = nil
        peekFrom = nil
        peekGrowth = nil
        peekPinch = 0
        leavePeek(page)
    }

    /// A peek's page made to wait, or to go on: what it plays and hears.
    private func hush(_ page: Tab, _ quiet: Bool) {
        guard let web = page.built else { return }
        web.setAllMediaPlaybackSuspended(quiet) {}
        // A view out of its window goes on capturing (see Tab.close).
        // Search mutes capture nowhere else, so unmuting gives back
        // only what this took.
        let from: WKMediaCaptureState = quiet ? .active : .muted
        let to: WKMediaCaptureState = quiet ? .muted : .active
        if web.cameraCaptureState == from { web.setCameraCaptureState(to) {} }
        if web.microphoneCaptureState == from { web.setMicrophoneCaptureState(to) {} }
    }

    /// A page up in the panel, over `tab`: every peek comes in here, in place
    /// of the one that tab had. Another tab's waits on its own tab. Out of
    /// `press`, or of the last one in this window if that was a moment ago.
    private func showPeek(_ page: Tab, over tab: Tab, from press: CGPoint? = nil) {
        if !prefs.peekStays { closeAllPeeks() }
        closePeek(of: tab)
        // On its way to being a tab, behind this one by now: it is one.
        if peekGrowth != nil, !peekInFront { landPeek(beside: false) }
        parkPeek()
        peekOrigin = press.map { PeekOrigin(press: $0) } ?? PeekOrigin(last: lastPress)
        withAnimation(Motion.settle) {
            peekTab = page
            peekFrom = tab.id
        }
        peekSeen = page.id
        // Not in the row, so extensions are told of it here (see openedAside).
        if #available(macOS 15.4, *) { Extensions.of(profileID).openedAside(page, over: self) }
        followFind(another: true)
    }

    /// The tab a link on this page is peeked at from, by the click or by
    /// Peek at Link in its menu. None within a peek, where a link just goes,
    /// nor in a small window, whose page is no tab's.
    func peekOpener(for webView: WKWebView) -> Tab? {
        prefs.peeksLinks && !peekInFront ? tab(for: webView) : nil
    }

    /// A modified click on a link, from a tab in the row, or its menu's Peek
    /// at Link, with where that menu was opened as `press`.
    func peek(_ url: URL, from tab: Tab, at press: CGPoint? = nil) {
        if tab.pin != nil, let host = url.host()?.lowercased() { tab.peeked = (Vault.registrable(host), Date()) }
        // On the window's space, as the other new tabs are, so a peek has the
        // same sign-ins as the tab it came from rather than the front
        // window's; a private tab's peek is private, with a store of its own.
        let page = Tab(shy: tab.shy,
                       configuration: Web.configuration(shy: tab.shy, space: spaceID))
        prepare(page)
        page.go(to: url)
        showPeek(page, over: tab, from: press)
    }

    /// A plain click in a pin, on a link to another site, with Settings ›
    /// Tabs › Open links from pins in a peek on: Arc's way, the link opens
    /// in a peek and the pin stays the page it was pinned for. Links within
    /// the site go as they always have, so moving about Gmail or Notion
    /// stays in the pin.
    func peeksFromPin(_ url: URL, in tab: Tab, on page: URL?) -> Bool {
        guard prefs.pinsPeek, tab.pin != nil, !peekInFront, Browser.peekable(url),
              let there = url.host()?.lowercased(),
              let here = page?.host()?.lowercased()
        else { return false }
        return there != here && Vault.registrable(there) != Vault.registrable(here)
    }

    /// Whether a click from a pin's page at `page` to `url` takes it to
    /// another page that belongs in a tab of its own, with Links from pinned
    /// tabs open in a new tab on: a web page, not the same one with another
    /// #fragment, and not a sign-in, which a site expects in the tab it
    /// started from (its own /login, accounts.google.com from Gmail).
    static func leavesPin(_ url: URL, from page: URL?) -> Bool {
        guard peekable(url), let host = url.host()?.lowercased() else { return false }
        if let page, var here = URLComponents(url: page, resolvingAgainstBaseURL: false),
           var there = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            here.fragment = nil
            there.fragment = nil
            if here.url == there.url { return false }
        }
        let signIn = ["login", "log-in", "log_in", "logon", "signin", "sign-in", "sign_in", "signon",
                      "logout", "log-out", "signout", "sign-out", "auth", "oauth", "oauth2", "sso", "saml", "authorize"]
        let first = host.split(separator: ".").first.map(String.init) ?? ""
        if signIn.contains(first) || ["accounts", "account", "id", "idp"].contains(first) { return false }
        let parts = url.path.lowercased().split(separator: "/").map(String.init)
        return !parts.contains { part in
            signIn.contains(part) || signIn.contains { part.hasPrefix($0 + ".") }
        }
    }

    /// What a pin may open in a peek, and what a link's menu offers one for:
    /// a web page, never about:blank, data:, blob: or anything else a page
    /// can name, which take the tab path.
    static func peekable(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased() ?? "") && url.host() != nil
    }

    /// A new window a pin's page asked for on a click, in the peek: built on
    /// the configuration WebKit hands over, whose view is given back to it,
    /// so the page loads into it and the one that asked keeps it as its
    /// opener. The click was checked before (see createWebViewWith).
    func peekWindow(_ configuration: WKWebViewConfiguration, from tab: Tab, going url: URL) -> Tab {
        let page = Tab(shy: tab.shy, configuration: configuration)
        prepare(page)
        page.opener = tab.id
        page.setAddressOptimistically(url)
        if let host = url.host()?.lowercased() { tab.peeked = (Vault.registrable(host), Date()) }
        showPeek(page, over: tab)
        return page
    }

    /// A pin's page going after a link it just peeked at, by script: Google's
    /// results do, when the click didn't take the page away by itself. The
    /// peek already has it, and the pin stays.
    func followsPeek(_ url: URL, in tab: Tab) -> Bool {
        guard prefs.pinsPeek, tab.pin != nil, let peeked = tab.peeked,
              Date().timeIntervalSince(peeked.at) < 3,
              let host = url.host()?.lowercased()
        else { return false }
        return Vault.registrable(host) == peeked.site
    }

    /// Put away: the page goes with the panel. Also on its way to being a
    /// tab, which it then never is (see keepPeek).
    func closePeek() {
        guard let page = peekTab else { return }
        withAnimation(Motion.quick) {
            peekTab = nil
            peekFrom = nil
            peekGrowth = nil
            peekPinch = 0
        }
        letGo(ofPeek: page)
        followFind(another: true)
    }

    /// A tab's own peek, up, hidden or waiting, goes with it.
    func closePeek(of tab: Tab) {
        if peekFrom == tab.id { closePeek() }
        if let waiting = parkedPeeks.removeValue(forKey: tab.id) { letGo(ofPeek: waiting.page) }
    }

    /// One waiting on a tab, by its page. False when it is none of them.
    func closeParkedPeek(_ page: Tab) -> Bool {
        guard let from = parkedPeeks.first(where: { $0.value.page === page })?.key else { return false }
        parkedPeeks[from] = nil
        letGo(ofPeek: page)
        return true
    }

    /// Every peek waiting on a tab.
    func closeParkedPeeks() {
        let waiting = parkedPeeks.values.map(\.page)
        guard !waiting.isEmpty else { return }
        parkedPeeks = [:]
        for page in waiting { letGo(ofPeek: page) }
    }

    /// The one up and every one waiting.
    func closeAllPeeks() {
        closePeek()
        closeParkedPeeks()
    }

    /// A peeked page gone for good, with what it was asking.
    private func letGo(ofPeek page: Tab) {
        heldDialogs.removeValue(forKey: page.id)?.forEach { $0.dismiss() }
        dropCertificateAsks(for: page.id)
        settleCapture(for: page)
        if let web = page.built { cancelDisplay(for: web) }
        guard (page.built?.superview as? StageView)?.window != nil else { return page.close() }
        // Heard and asking no more, and closed once the panel is gone: closed
        // at once, what drew in to the link was an empty card.
        hush(page, true)
        page.built?.navigationDelegate = nil
        page.built?.uiDelegate = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + Motion.duration(.quick)) { page.close() }
    }

    /// Kept, by ⌘O, ⌘↩, its button or a pinch: the panel grows to the place
    /// its page will have, and once there it is the tab, in place, the zoom
    /// seen to its end. With Split View on, `beside` keeps it in a pair with
    /// the page it was opened from — the page and what it linked to, side by
    /// side — and it grows to its half. `instant`: a tab at once, as when
    /// nothing should move, or behind another tab where nobody would see it.
    /// Asked again on the way, it is already being kept.
    func keepPeek(beside: Bool = false, instant: Bool = false) {
        guard peekTab != nil, peekGrowth == nil else { return }
        let length = Motion.duration(.settle)
        guard !instant, peekInFront, length > 0 else { return landPeek(beside: beside) }
        let growth = PeekGrowth(place: peekPlace(beside: beside))
        withAnimation(Motion.settle) {
            peekGrowth = growth
            peekPinch = 0
        }
        // Put away on the way there, and perhaps another opened since: only
        // the one this was asked for.
        DispatchQueue.main.asyncAfter(deadline: .now() + length) { [weak self] in
            guard let self, self.peekGrowth == growth else { return }
            self.landPeek(beside: beside)
        }
    }

    /// The tab a peek was opened from, which in a pair need not be the one
    /// in front: kept, it goes beside that one, in its group.
    private var peekSource: Tab? {
        peekFrom.flatMap { id in tabs.first { $0.id == id } } ?? active
    }

    /// Where the peek's page will be once it is kept, as the stage will have
    /// it: its share of the split it makes, or the whole page, with no split
    /// to be had or no room for one.
    private func peekPlace(beside: Bool) -> CGRect? {
        guard let page = peekTab, let window, let stage = PaneStage.stages.object(forKey: window) else { return nil }
        let split = beside ? peekSource.flatMap { splitWith(page, beside: $0) } : nil
        return split.flatMap { stage.place(for: page, in: $0) } ?? stage.place(for: page)
    }

    /// The split `pair` would make of a page not in the row yet, to the right
    /// of `tab`. A pin's page leaves the split its pin is in (see splittable).
    private func splitWith(_ page: Tab, beside tab: Tab) -> TabSplit? {
        guard prefs.splitView, !page.bench, !tab.bench, page.shy == tab.shy else { return nil }
        guard tab.pin == nil, var there = split(for: tab) else { return TabSplit(left: tab.id, right: page.id) }
        return there.insert(page.id, beside: tab.id) ? there : nil
    }

    /// The peek in the row, as a tab in front: beside the one it was opened
    /// from, or in a pair with it. Another tab picked while it grew stays in
    /// front, and the peek is a tab behind it, as a link opened behind is.
    private func landPeek(beside: Bool) {
        guard let page = peekTab else { return }
        let seen = peekInFront, grown = peekGrowth != nil
        let from = peekSource
        let place = seen ? placeForNew() : placeForLink(from: from)
        // The find bar over it is over the tab from here on, where it is.
        if seen, finding {
            seeking.takesKeys = seeking.hasKeys
            if let window { PaneStage.stages.object(forKey: window)?.findStands = true }
        }
        page.errand.used = true
        // Kept from a grouped tab, it joins that group, as a link opened
        // from there does (see open).
        if prefs.usesTabGroups, !page.shy, let from { page.groupID = from.groupID }
        // The panel is laid out once more before it goes.
        if let web = page.built { (web.superview as? StageView)?.handOver(web) }
        // Where it will be already, or never going to move: no fade and no
        // shrink on the way from the one to the other.
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            peekTab = nil
            peekFrom = nil
            peekGrowth = nil
            peekPinch = 0
        }
        insert(page, at: place)
        guard seen else {
            hush(page, false)
            tabSwitcher.openedBehind(page.id)
            // The tab picked while it grew may have a peek of its own.
            if let activeID { switchPeeks(to: activeID) }
            return followPeek()
        }
        if beside, prefs.splitView, let from, canJoin(page, beside: from) {
            if grown, let window { PaneStage.stages.object(forKey: window)?.arrived = page.id }
            pair(page, with: from, onLeft: false)
        } else {
            select(page)
        }
    }
}

/// The peek over the page: the page dimmed around it, and the panel.
struct PeekLayer: View {
    @ObservedObject var browser: Browser
    /// The page's own corners in the window, which a kept peek ends with.
    let corner: CGFloat
    let squareTop: Bool
    /// The window's own ground past the page, at its far side and its foot.
    let gap: CGFloat
    /// The side panel's width beside the page, 0 without it.
    let panel: CGFloat
    /// The tabs are at the right, and the far side is the left.
    let farLeft: Bool

    var body: some View {
        // The room there is for a peek, always here though empty without
        // one: inside the `if` with the panel, nothing would move it in.
        GeometryReader { geo in
            ZStack {
                // The dimming only fades. Grown and shrunk with the panel, its
                // edges travelled across the window as it came (Drice, 24 Sep 2026).
                // Kept, it is gone by the time the panel is the page: left up
                // until then, the whole window lit up at once at the end.
                if browser.peekInFront {
                    PeekDimming(corner: corner, squareTop: squareTop, gap: gap, panel: panel, farLeft: farLeft,
                                across: geo.size.width, shares: browser.activeSplit?.sizes ?? [])
                        .contentShape(Rectangle())
                        .onTapGesture { browser.closePeek() }
                        .opacity(browser.peekGrowth == nil ? 1 : 0)
                        .transition(.opacity)
                }
                if browser.peekInFront, let tab = browser.peekTab {
                    let room = geo.frame(in: .global)
                    PeekPanel(browser: browser, tab: tab, corner: corner, squareTop: squareTop, room: room)
                        .transition(.peek(from: Self.anchor(browser.peekOrigin, in: room)))
                        // Said, or SwiftUI draws it under the dimming as it
                        // goes: the whole page went dark in one frame.
                        .zIndex(1)
                }
            }
        }
    }

    /// The point a panel comes from, as a share of all the `room` it has in
    /// the window: that, not the panel in the middle of it, is what is scaled.
    static func anchor(_ origin: PeekOrigin, in room: CGRect) -> UnitPoint {
        guard room.width > 0, room.height > 0 else { return .center }
        let panel = PeekPanel.rest(in: room.size)
        let share = origin.anchor(in: panel.offsetBy(dx: room.minX, dy: room.minY))
        return UnitPoint(x: (panel.minX + share.x * panel.width) / room.width,
                         y: (panel.minY + share.y * panel.height) / room.height)
    }
}

/// Each page's card dimmed, and the side panel's beside them. The window's
/// ground round them is left as it is on every side: it was darker past the
/// page and under it, and not above it or by the tabs.
struct PeekDimming: View {
    let corner: CGFloat
    let squareTop: Bool
    let gap: CGFloat
    let panel: CGFloat
    let farLeft: Bool
    /// All the room there is, `gap` and `panel` with it.
    let across: CGFloat
    /// Each page's share in Split View, empty with one page.
    let shares: [Double]

    private var spacing: CGFloat { gap > 0 ? gap : 1 }

    var body: some View {
        HStack(spacing: spacing) {
            if panel > 0, farLeft { card.frame(width: panel) }
            pages
            if panel > 0, !farLeft { card.frame(width: panel) }
        }
        .padding(.bottom, gap)
        .padding(farLeft ? .leading : .trailing, gap)
    }

    @ViewBuilder private var pages: some View {
        if corner > 0, let widths = PaneStage.cards(shares, across: across - gap - (panel > 0 ? panel + spacing : 0)) {
            HStack(spacing: PaneStage.gutter) {
                ForEach(widths.indices, id: \.self) { card.frame(width: widths[$0]) }
            }
        } else {
            card
        }
    }

    private var card: some View {
        Metrics.cardOutline(corner, squareTop: squareTop).fill(Palette.scrimDeep)
    }
}

/// The panel itself, in the middle of the page.
struct PeekPanel: View {
    @ObservedObject var browser: Browser
    @ObservedObject var tab: Tab
    let corner: CGFloat
    let squareTop: Bool
    /// All the room there is for it, where that is in the window.
    let room: CGRect
    @Environment(\.displayScale) private var displayScale

    /// The panel's own corners, before it is anything but a peek.
    static let corner: CGFloat = 12

    /// Where the page lies in the room a peek has: in its middle, most of
    /// its width and height, with room at its right for the buttons outside
    /// it. On whole points, so the page is on the screen's pixels.
    static func rest(in room: CGSize) -> CGRect {
        CGRect(x: (room.width * 0.09 + 21).rounded(), y: (room.height * 0.07).rounded(),
               width: max(0, (room.width * 0.82 - 38).rounded()), height: max(0, (room.height * 0.86).rounded()))
    }

    var body: some View {
        let growth = browser.peekGrowth
        let rest = Self.rest(in: room.size)
        let frame = growth.map { Self.place($0, in: room) } ?? rest
        // Grown, it wears the page's corners and its edge and has come
        // down onto the window, so nothing changes when it is the tab.
        let shape = growth == nil ? Metrics.cardOutline(Self.corner) : Metrics.cardOutline(corner, squareTop: squareTop)
        ZStack(alignment: .topLeading) {
            // Solid underneath, as the page in the window is (see
            // Stage): until the page draws its first frame, the
            // panel was only its border over the page behind.
            Page(tab: tab)
                .background(Palette.ground)
                .overlay {
                    if !tab.painted && tab.failure == nil {
                        PeekSkeleton().transition(.opacity.animation(Motion.quick))
                    }
                }
                .clipShape(shape)
                .elevated(.overlay, in: shape, fill: Palette.ground, lift: growth == nil ? 1 : 0)
                .overlay {
                    shape.strokeBorder(Color(nsColor: .labelColor).opacity(CardEdge.edge), lineWidth: 1 / max(displayScale, 1))
                        .opacity(growth != nil && corner > 0 ? 1 : 0)
                        .allowsHitTesting(false)
                }
                .frame(width: frame.width, height: frame.height)
                .offset(x: frame.minX, y: frame.minY)
            PeekFind(browser: browser, finding: browser.finding, page: frame)
            // They stay where they were and are gone at once: the panel
            // grows over them.
            if growth == nil {
                knobs
                    .offset(x: rest.maxX + 10, y: rest.minY)
                    .transition(.opacity.animation(Motion.quick))
            }
        }
        .frame(width: room.width, height: room.height, alignment: .topLeading)
        .scaleEffect(growth == nil ? 1 + 0.04 * browser.peekPinch : 1)
    }

    /// The place a growing peek is going to, in a room that is at `room` in
    /// the window.
    static func place(_ growth: PeekGrowth, in room: CGRect) -> CGRect {
        growth.place?.offsetBy(dx: -room.minX, dy: -room.minY) ?? CGRect(origin: .zero, size: room.size)
    }

    private var knobs: some View {
        VStack(spacing: 8) {
            Knob("xmark", help: "Close (esc)") { browser.closePeek() }
            // ⌥ on it keeps the page beside this one, with Split
            // View on, as the button under it does.
            Knob("arrow.up.left.and.arrow.down.right", help: "Open as a tab (⌘O or ⌘↩)") {
                browser.keepPeek(beside: NSEvent.modifierFlags.contains(.option))
            }
            if browser.prefs.splitView {
                Knob("rectangle.split.2x1", help: "Keep beside this page (⌥⌘↩)") { browser.keepPeek(beside: true) }
            }
        }
    }

    private struct Knob: View {
        let symbol: String
        let help: String
        let act: () -> Void
        @State private var hovering = false

        init(_ symbol: String, help: String, act: @escaping () -> Void) {
            self.symbol = symbol
            self.help = help
            self.act = act
        }

        var body: some View {
            Button(action: act) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .frame(width: 28, height: 28)
                    .background(hovering ? Palette.hover : Palette.ground, in: Circle())
                    .overlay(Circle().strokeBorder(Palette.hairline, lineWidth: 1))
                    .contentShape(Circle())
            }
            // On the page's own ground with an edge, so drawn here and not
            // as an IconButton; it gives and has a name as one does.
            .buttonStyle(Gives(to: 0.88))
            .accessibilityLabel(help)
            .help(help)
            .hovers($hovering)
        }
    }
}

/// Find on Page, in the corner of the peek it looks in: where the stage has
/// it over a tab's page (PaneStage.showFind), sliding as far.
private struct PeekFind: View {
    let browser: Browser
    let finding: Bool
    let page: CGRect

    var body: some View {
        let width = min(FindHost.room.width, page.width)
        ZStack {
            if finding {
                FindOver(browser: browser, pageWidth: page.width).transition(.findBar)
            }
        }
        .frame(width: width, height: min(FindHost.room.height, page.height))
        .offset(x: page.maxX - width, y: page.minY)
        .animation(finding ? Motion.settle : Motion.quick, value: finding)
    }
}

/// The peek's icon, worn by the tab it was opened from while it is up,
/// hidden or waiting: on a square's or an icon's corner, at the end of a row.
/// The letter of its site until the icon comes in.
struct PeekBadge: View {
    @ObservedObject var page: Tab
    var size: CGFloat = 16

    var body: some View {
        Mark(icon: page.icon, letter: page.monogram, size: size * 0.7)
            .frame(width: size, height: size)
            .elevated(.lift, in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous), fill: Palette.ground)
            .allowsHitTesting(false)
            .transition(.pop)
    }
}

/// What the peek shows until its page draws: the shape of a page — a bar
/// along the top, a heading, a picture, lines of text — in the faintest of
/// the window's own greys, with a light passing over it. Quick pages never
/// show it: it comes in only after a moment.
///
/// The light is moved by Core Animation: a perpetual SwiftUI animation lays
/// out the window every frame, even if the page never finishes loading.
/// Without motion, as the Mac's accessibility settings can ask, it is still.
struct PeekSkeleton: View {
    /// Unset in the app so the Mac's setting is read as the bones appear.
    var reducedMotion: Bool? = nil

    /// The light: a step above the shapes' grey toward the ground in light,
    /// and away from it in dark, so it reads as a sheen in both.
    static let light = NSColor(name: nil) { appearance in
        NSColor(white: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? 0.225 : 0.975, alpha: 1)
    }

    @State private var shown = false

    var body: some View {
        GeometryReader { geo in
            let width = min(geo.size.width - 64, 760)
            ZStack {
                Palette.ground
                if shown {
                    ZStack {
                        Bones(width: width).foregroundStyle(Palette.wash).drawingGroup()
                        if !(reducedMotion ?? Motion.reduced) {
                            PeekSweep()
                                .mask(Bones(width: width))
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
                    .transition(.opacity)
                }
            }
        }
        .allowsHitTesting(false)
        .task {
            try? await Task.sleep(for: .milliseconds(150))
            withAnimation(Motion.dissolve) { shown = true }
        }
    }

    /// The shapes, filled with whatever is in front: a page laid out at
    /// `width`, centred, from the top.
    private struct Bones: View {
        let width: CGFloat

        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Circle().frame(width: 22, height: 22)
                    bar(96, 10)
                    Spacer(minLength: 0)
                    bar(44, 8); bar(52, 8); bar(36, 8)
                }
                .padding(.bottom, 44)
                bar(width * 0.72, 22).padding(.bottom, 12)
                bar(width * 0.46, 22).padding(.bottom, 18)
                HStack(spacing: 8) {
                    Circle().frame(width: 16, height: 16)
                    bar(120, 8)
                }
                .padding(.bottom, 26)
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .frame(width: width, height: width * 0.36)
                    .padding(.bottom, 28)
                ForEach(Array([1, 0.97, 0.93, 0.98, 0.62].enumerated()), id: \.offset) { _, part in
                    bar(width * part, 9).padding(.bottom, 14)
                }
                Color.clear.frame(height: 14)
                ForEach(Array([0.95, 1, 0.84].enumerated()), id: \.offset) { _, part in
                    bar(width * part, 9).padding(.bottom, 14)
                }
            }
            .frame(width: width, alignment: .leading)
            .padding(.top, 28)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }

        private func bar(_ length: CGFloat, _ height: CGFloat) -> some View {
            Capsule().frame(width: max(0, length), height: height)
        }
    }
}

/// A light passing over the bones, without waking SwiftUI for each frame.
struct PeekSweep: NSViewRepresentable {
    func makeNSView(context: Context) -> SweepView { SweepView() }
    func updateNSView(_ view: SweepView, context: Context) {}

    final class SweepView: NSView {
        private let gradient = CAGradientLayer()

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            gradient.startPoint = CGPoint(x: 0, y: 0.5)
            gradient.endPoint = CGPoint(x: 1, y: 0.5)
            gradient.locations = [0, 0.5, 1]
            layer?.addSublayer(gradient)
        }

        required init?(coder: NSCoder) { nil }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            effectiveAppearance.performAsCurrentDrawingAppearance {
                let light = PeekSkeleton.light
                gradient.colors = [light.withAlphaComponent(0).cgColor, light.cgColor, light.withAlphaComponent(0).cgColor]
            }
        }

        override func layout() {
            super.layout()
            let sizeChanged = gradient.bounds.size != CGSize(width: bounds.width * 0.6, height: bounds.height)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            gradient.frame = CGRect(x: bounds.width * 0.2, y: 0, width: bounds.width * 0.6, height: bounds.height)
            CATransaction.commit()
            if sizeChanged { animate() }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            viewDidChangeEffectiveAppearance()
            animate()
        }

        private func animate() {
            gradient.removeAnimation(forKey: "sweep")
            guard window != nil, bounds.width > 0 else { return }
            let sweep = CABasicAnimation(keyPath: "position.x")
            sweep.fromValue = bounds.width * -0.3
            sweep.toValue = bounds.width * 1.3
            // Not shown at all where nothing should move (PeekSkeleton).
            if let sweep = Motion.loop(.sweep, sweep) { gradient.add(sweep, forKey: "sweep") }
        }
    }
}
