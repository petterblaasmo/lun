import AppKit
import Combine
import SwiftUI
import WebKit

// The window's stage: one AppKit view that holds every page on screen, one
// to four, and is never rebuilt — not from one tab to the next, not from one
// page to two or more. Each page keeps a StageView of its own (see
// Stage.swift), so everything that stage learned about taking a page back
// holds here too.
//
// The dividers are this view's own: one between each two pages, each follows
// the pointer, lays the pages out as it goes, and tells the split once, when
// the button comes up. Nothing is
// published while it moves — not to the window, the row or the menus.

/// The stage, for SwiftUI. Its identity never changes; what it shows does.
struct PaneStageView: NSViewRepresentable {
    let tabs: [Tab]
    let split: TabSplit?
    let focused: Tab.ID?
    let commit: (UUID, [Double]) -> Void
    let focus: (Tab) -> Void
    let frames: ([Tab.ID: CGRect]) -> Void
    let action: (PaneStage.Action) -> Void
    let hover: (Tab.ID?) -> Void
    var find: Browser? = nil
    /// The accounts hanging from the sign-in box the caret is in, if any.
    var accounts: (browser: Browser, asked: Browser.Suggesting)? = nil
    /// Apple Passwords' code card, hanging from the same box, if it is up.
    var pairing: (browser: Browser, pairing: Browser.ApplePairing)? = nil
    /// Each page's corners, as a card (see CardEdge).
    var corner: CGFloat = 0
    /// The rows above the pages are in their colour (see PaneStage.joined).
    var joined = false
    /// A bar lies along the pages' top (StageView.barsAbove).
    var barsAbove = false
    /// The page filling the screen, if one is (see SplitStage.immersed).
    var immersed: Tab.ID? = nil
    /// Told as a page starts to lean under a swipe, and once it is back.
    var leans: (Bool) -> Void = { _ in }

    func makeNSView(context: Context) -> PaneStage { PaneStage() }

    func updateNSView(_ stage: PaneStage, context: Context) {
        stage.corner = corner
        stage.joined = joined
        stage.barsAbove = barsAbove
        stage.immersedID = immersed
        stage.tint = context.environment.spaceTint
        stage.onCommit = commit
        stage.onFocus = focus
        stage.onFrames = frames
        stage.onAction = action
        stage.onHover = hover
        stage.onLeans = leans
        stage.show(tabs, split: split, focused: focused)
        stage.showFind(find)
        stage.showAccounts(accounts)
        stage.showPairing(pairing)
    }
}

final class PaneStage: NSView {
    /// Each page's corners, as a card (see CardEdge): with the tabs down the
    /// side, each page on the stage is a card of its own, with the window's
    /// ground in the gutter between two.
    var corner: CGFloat = 0 {
        didSet {
            guard corner != oldValue else { return }
            for slot in slots { slot.corner = corner }
            paint()
            needsLayout = true
        }
    }
    /// The rows above the pages are in the page's colour, one surface with
    /// it (PageColour.swift): no page is round at the top against them, or
    /// the window's ground showed as two notches in the colour (#1701).
    /// Kept here and handed to each slot as it is made. The card's own word
    /// (`clip`'s squareTop) reaches only the slots there are when it comes,
    /// and none until the window next moves its card if it came before the
    /// window did (CardClip's Rider).
    var joined = false {
        didSet {
            guard joined != oldValue else { return }
            squareTops()
            needsLayout = true
        }
    }
    /// The card's top square, under the row above it (`clip`).
    private var squareTop = false
    /// Square against the rows above them: only the pages at the stage's
    /// top. One lying under another has all its corners.
    private func squareTops() {
        for (index, slot) in slots.enumerated() {
            let top = index == 0 || axis == .horizontal || !paired
            slot.squaresTop = squareTop && top
            slot.joined = joined && top
            slot.barsAbove = barsAbove && top
        }
    }
    /// The space's colour (StageView.tint).
    var tint: Color? {
        didSet { if tint != oldValue { for slot in slots { slot.tint = tint } } }
    }
    /// A bar lies along the pages' top (StageView.barsAbove). Kept here and
    /// handed to each slot as it is made, as `joined` is.
    var barsAbove = false {
        didSet { if barsAbove != oldValue { squareTops() } }
    }
    /// The ground under each page's card, a layer of the stage's own behind
    /// the page — never the page's, which is cut to its corners. It cast a
    /// soft shadow round the card, which read as a blurred grey ring where
    /// the white of the page met the window's grey: the card's edge is the
    /// slot's own hairline, one pixel wide, and nothing soft.
    private var shadows: [CALayer] = []

    /// The window's card as ⌘S moves the column (ContentView's CardClip):
    /// how much smaller it is than this stage, across and down from the
    /// top left, and its corners. The pages are laid out once at their new
    /// size and cut to the card on each frame, so their edges never run
    /// past the window's.
    private var cardSize: (() -> CGSize)?
    private var cardCorner: CGFloat?
    /// The top the bars cover in full screen (StageView.cardCut).
    private var cardCut: CGFloat = 0
    /// The card in the stage's middle across, or from its leading edge
    /// (CardClip.centred).
    private var cardCentred = true
    /// The card's top left in the stage while ⌘S holds the page
    /// (CardClip.laid), rather than in its middle across, at its top.
    private var cardAt: CGPoint?

    /// ⌘S sliding the column: where the card is at this frame, and where it
    /// is going, in from this stage's edges. The pages are laid out in the
    /// card rather than in the stage, and go with it (PageRide).
    struct Ride {
        let now: NSEdgeInsets
        let goal: NSEdgeInsets
        /// The pages given their size at `goal` at once (PageRide.whole).
        var whole = false
        /// How far the edge furthest from its place has yet to go.
        var far: CGFloat {
            max(abs(now.left - goal.left), abs(now.right - goal.right), abs(now.top - goal.top), abs(now.bottom - goal.bottom))
        }
    }
    private var ride: Ride?
    /// How far the card had to go as the slide began.
    private var rideFrom: CGFloat = 0
    /// PageRide.pace, from the card's last two frames, and the last one.
    private var ridePace: CGFloat = 0
    private var rideLast: (at: CFTimeInterval, far: CGFloat)?

    private static func inset(_ bounds: CGRect, _ by: NSEdgeInsets) -> CGRect {
        CGRect(x: bounds.minX + by.left, y: bounds.minY + by.top,
               width: max(0, bounds.width - by.left - by.right), height: max(0, bounds.height - by.top - by.bottom))
    }

    func clip(card: (() -> CGSize)?, corner: CGFloat, squareTop: Bool = false, centred: Bool = true, cut: CGFloat = 0,
              at: CGPoint? = nil, ride: Ride? = nil) {
        if let ride {
            // Turned back on the way, laid out whole, it is a slide of its
            // own from there.
            if self.ride.map({ ride.whole && !NSEdgeInsetsEqual($0.goal, ride.goal) }) ?? true {
                (rideFrom, ridePace, rideLast) = (0, 0, nil)
            }
            rideFrom = max(rideFrom, ride.far)
            let now = CACurrentMediaTime()
            if let last = rideLast, now - last.at > 0.004, ride.far > 0 {
                let speed = max(0, last.far - ride.far) / (now - last.at)
                ridePace = speed / ride.far
                rideLast = (now, ride.far)
            } else if rideLast == nil {
                rideLast = (now, ride.far)
            }
        }
        self.ride = ride
        cardCentred = centred
        cardAt = at
        cardSize = card
        cardCut = max(0, cut)
        self.squareTop = squareTop
        squareTops()
        cardCorner = corner
        // In this pass's layout, once the stage is where this frame has it
        // (see StageView.clip).
        needsLayout = true
    }

    /// Each page cut to the card, and its ground, edge and corners with it.
    private func applyCard() {
        guard let corner = cardCorner else { return }
        let cardShort = cardSize.map { size in
            let card = size()
            return CGSize(width: max(0, bounds.width - card.width), height: max(0, bounds.height - card.height))
        } ?? .zero
        // In the stage's middle across, at its top down (StageView.applyCard),
        // less what the bars cover.
        var card = CGRect(x: cardAt?.x ?? (cardCentred ? cardShort.width / 2 : 0), y: (cardAt?.y ?? 0) + cardCut,
                          width: max(0, bounds.width - cardShort.width),
                          height: max(0, bounds.height - cardShort.height - cardCut))
        if let ride {
            card = Self.inset(bounds, ride.now)
            card.origin.y += cardCut
            card.size.height = max(0, card.height - cardCut)
        }
        let whole = ride != nil && cardCut < 0.25 || cardShort.width < 0.25 && cardShort.height < 0.25 && cardCut < 0.25
            && abs(cardAt?.x ?? 0) < 0.25 && abs(cardAt?.y ?? 0) < 0.25
        let hairline = 1 / max(1, window?.backingScaleFactor ?? 2)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, slot) in slots.enumerated() {
            let seen = slot.frame.intersection(card)
            // What the card leaves off the slot's top is cut there; the rest
            // of what it is short goes from the foot, as ever.
            let cut = seen.isNull ? 0 : seen.minY - slot.frame.minY
            let short = seen.isNull ? .zero
                : CGSize(width: slot.frame.width - seen.width, height: slot.frame.height - seen.height - cut)
            slot.clip(short: short, corner: corner, from: seen.isNull ? 0 : seen.minX - slot.frame.minX, cut: cut)
            // The edge would be cut on the card's far sides: none while
            // the card is short of the page.
            slot.hairline = corner > 0 && whole ? hairline : 0
            if index < shadows.count {
                let shadow = shadows[index]
                if !seen.isNull { lay(shadow, under: slot, seen: seen) }
                shadow.cornerRadius = corner
            }
        }
        CATransaction.commit()
    }
    var onCommit: ((UUID, [Double]) -> Void)?
    var onFocus: ((Tab) -> Void)?
    /// Where each page is, from the top left, each time that changes — never
    /// while the divider is being dragged.
    var onFrames: (([Tab.ID: CGRect]) -> Void)?
    /// The divider's menu.
    var onAction: ((Action) -> Void)?
    /// The page under the pointer, as it changes; nil off the stage.
    var onHover: ((Tab.ID?) -> Void)?
    /// A page leans under a swipe, or none does any more (StageView.lean).
    var onLeans: ((Bool) -> Void)?
    private var hovered: Tab.ID?

    enum Action { case swap, rotate, even, separate, closeBoth, scrollTogether }

    /// Between the pages: room for the divider, and to keep it off the left
    /// page's scroll bar.
    static let gutter: CGFloat = 7
    /// Narrower than this, a page is no use: the pair shows the focused page
    /// alone until there is room again, and stays a pair.
    static let narrowest: CGFloat = 250
    /// And lower than this, of pages one above the other.
    static let lowest: CGFloat = 160
    /// How close to even the divider has to come to settle there.
    static let snap: CGFloat = 15
    /// And how far past it the pointer goes before it lets go.
    static let unsnap: CGFloat = 20

    fileprivate var tabs: [Tab] = []
    fileprivate var split: TabSplit?
    private var focused: Tab.ID?
    private var findBar: FindHost?
    private var findWidth: CGFloat?
    /// The bar coming next was over a peek, which is now the page here
    /// (Browser.landPeek): in its place at once.
    var findStands = false

    /// The controls belong to the stage so they stay above WebKit, below
    /// window panels, and follow every layout of the focused page. Kept
    /// until the bar has faded; ⌘F before then has the same one turn round.
    func showFind(_ browser: Browser?) {
        defer { findStands = false }
        guard let browser else {
            findBar?.go(to: Motion.barOut, on: .quick) { [weak self] in
                self?.findBar?.removeFromSuperview()
                self?.findBar = nil
                self?.findWidth = nil
            }
            return
        }
        let bar: FindHost
        if let findBar {
            bar = findBar
        } else {
            bar = FindHost(rootView: FindBar(browser: browser))
            bar.rootView.onPillFrame = { [weak bar] in bar?.pillFrame = $0 }
            findBar = bar
            addSubview(bar, positioned: .above, relativeTo: nil)
        }
        // Closed and opened again, the words are new ones (FindState).
        if bar.rootView.seeking !== browser.seeking {
            var view = FindBar(browser: browser, availableWidth: findWidth)
            view.onPillFrame = bar.rootView.onPillFrame
            bar.rootView = view
        }
        if findStands { bar.stand() } else { bar.come(from: Motion.barIn, on: .settle) }
        needsLayout = true
    }

    private var accountList: AccountHost?
    private var accountsFor: Tab.ID?
    private var pairingCard: PairingHost?
    private var pairingFor: Tab.ID?

    /// Apple Passwords' code card under a sign-in box (ApplePairingCard),
    /// above the pages for the reason the accounts are.
    func showPairing(_ pairing: (browser: Browser, pairing: Browser.ApplePairing)?) {
        guard let pairing else {
            pairingCard?.go(to: Motion.hung, on: .reveal) { [weak self] in
                self?.pairingCard?.removeFromSuperview()
                self?.pairingCard = nil
                self?.pairingFor = nil
            }
            return
        }
        let view = ApplePairingCard(browser: pairing.browser, apple: pairing.browser.applePasswords, pairing: pairing.pairing)
        if pairingCard == nil {
            let host = PairingHost(rootView: FromTopLeft(content: view))
            host.sizingOptions = []
            pairingCard = host
            addSubview(host, positioned: .above, relativeTo: nil)
        }
        guard let host = pairingCard else { return }
        host.rootView = FromTopLeft(content: view)
        host.spot = pairing.pairing.spot
        pairingFor = pairing.pairing.tab
        host.come(from: Motion.hung, on: .quick)
        needsLayout = true
    }

    /// The accounts under a sign-in box, for the same reason: drawn by
    /// SwiftUI over the stage, they were under WebKit's pages and never
    /// seen, though the list was up and a click on the box did nothing.
    func showAccounts(_ accounts: (browser: Browser, asked: Browser.Suggesting)?) {
        guard let accounts else {
            accountList?.go(to: Motion.hung, on: .reveal) { [weak self] in
                self?.accountList?.removeFromSuperview()
                self?.accountList = nil
                self?.accountsFor = nil
            }
            return
        }
        var view = AccountList(browser: accounts.browser, asked: accounts.asked)
        if accountList == nil {
            let host = AccountHost(rootView: FromTopLeft(content: view))
            host.sizingOptions = []
            accountList = host
            addSubview(host, positioned: .above, relativeTo: nil)
        }
        guard let host = accountList else { return }
        view.onFrame = { [weak host] in host?.card = $0 }
        host.spot = accounts.asked.spot
        host.rootView = FromTopLeft(content: view)
        accountsFor = accounts.asked.tab
        host.come(from: Motion.hung, on: .quick)
        needsLayout = true
    }
    fileprivate var slots: [StageView] = []
    /// Between the first two pages: always there, so what is laid over or
    /// under the pages has one place to be put against.
    fileprivate let divider = PaneDivider()
    /// Between the second and third, the third and fourth, as there are pages.
    private var moreDividers: [PaneDivider] = []
    /// Each divider, the one after page `index` at `index`.
    fileprivate var dividers: [PaneDivider] { [divider] + moreDividers }
    private var watching: [AnyCancellable] = []
    private var devWatch: AnyCancellable?
    private var watched: [ObjectIdentifier] = []
    private var queued = false
    private var monitor: Any?
    private var told: [Tab.ID: CGRect] = [:]
    /// Where the pages are while a divider is held (see dividerMoved).
    private var held: [Tab.ID: CGRect] = [:]
    /// The pages whose own background is off for a resize, and when it
    /// comes back (see backPages).
    private let unbacked = NSHashTable<WKWebView>.weakObjects()
    private var rebacking: DispatchWorkItem?

    /// Each page's share while a divider is held; nil otherwise.
    private var live: [Double]?
    /// The divider held: the one after this page.
    private var liveIndex = 0
    private var snapped = false
    /// Just let go of: the pair then told of it is no move to show.
    fileprivate var dragged = false
    /// A page already drawn where it is about to be, over the stage (a peek
    /// kept beside its page, Browser.landPeek): coming in is no move to show.
    var arrived: Tab.ID?
    /// Which change is the latest: what ends an older one leaves it alone.
    fileprivate var generation = 0
    /// The pages as they were before a move, over them while they slide.
    fileprivate var pictures: [NSView] = []
    /// What slides now, where each started and where it is going.
    fileprivate var motionLog: [(NSView, CGRect, CGRect)] = []
    /// A move to show once the pages are laid out where they go.
    private var pending: Pending?
    /// The page of a tab just closed, as it was last drawn (keepClosing).
    fileprivate var closing: [Tab.ID: PageGhost] = [:]

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        divider.stage = self
        addSubview(divider)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
    }

    /// AppKit asks for this again at any time, after `paint` too.
    override func updateLayer() {
        paintGround()
    }

    // MARK: - what is shown

    func show(_ tabs: [Tab], split: TabSplit?, focused: Tab.ID?) {
        // A change the eye should follow — a page arriving beside another,
        // one leaving, the two swapping, the divider moving by itself — is
        // shown moving (see `animate`). Anything else, a tab switch among
        // them, is a cut, as it always was.
        defer { closing = [:] }
        guard let move = motion(to: tabs, split: split), window != nil else {
            // The same pages again — SwiftUI asking once more — leave a move
            // under way alone; different ones cut it short.
            if tabs.map(\.id) != self.tabs.map(\.id) || split?.sizes != self.split?.sizes || split?.axis != self.split?.axis { endMove() }
            return apply(tabs, split: split, focused: focused)
        }
        // Where they are this moment, a move turned back half way included,
        // and as they are drawn there. A change not laid out yet is still to
        // be seen, and what is on screen is what it started from.
        let before = pending?.before ?? placed()
        let drawings = pending?.drawings ?? drawings(of: self.tabs.filter { before[$0.id] != nil })
        endMove()
        apply(tabs, split: split, focused: focused)
        // Shown at the end of the layout that puts the pages in their new
        // places, so the first frame of them is the first of the move.
        pending = Pending(move: move, before: before, drawings: drawings)
    }

    private func apply(_ tabs: [Tab], split: TabSplit?, focused: Tab.ID?) {
        if devWatch == nil {
            // A site turned in or out of Developer Mode: its page's line.
            // And an agent come into one of your tabs, or gone: its line.
            devWatch = DevMode.shared.objectWillChange.merge(with: Shared.prefs.$developerLocal.map { _ in () },
                                                             AgentControl.shared.$lined.map { _ in () })
                .sink { [weak self] _ in
                    self?.queue()
                    for slot in self?.slots ?? [] { slot.needsLayout = true }
                }
        }
        let ids = tabs.map(ObjectIdentifier.init)
        if ids != watched {
            watched = ids
            // A tab going from blank to a page, to sleep or to the floating
            // window changes what its slot holds; the tab says so, not the
            // window. Put right once per turn of the run loop, however many
            // of its values changed in it.
            watching = tabs.map { tab in
                tab.objectWillChange.sink { [weak self] _ in self?.queue() }
            }
        }
        self.tabs = tabs
        self.split = split
        self.focused = focused
        if live != nil, split == nil || live?.count != tabs.count { live = nil }
        refill()
    }

    private func queue() {
        guard !queued else { return }
        queued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            queued = false
            refill()
        }
    }

    /// The page a tab puts on the stage: none while it is blank, one of
    /// Search's own pages, asleep or floating, as Page decides it (see
    /// Stage.swift).
    private func page(_ tab: Tab) -> NSView? {
        !tab.isWeb || tab.asleep || tab.floating ? nil : tab.web
    }

    private func refill() {
        while slots.count < tabs.count {
            let slot = StageView()
            slot.corner = corner
            slot.joined = joined
            slot.losing = { [weak self, weak slot] page in
                if let slot { self?.keepClosing(page, in: slot) }
            }
            slot.tint = tint
            slot.barsAbove = barsAbove
            slot.onLeans = { [weak self] in self?.leansChanged() }
            addSubview(slot, positioned: .below, relativeTo: divider)
            slots.append(slot)
            let shadow = CALayer()
            shadow.actions = ["bounds": NSNull(), "position": NSNull(), "hidden": NSNull()]
            layer?.insertSublayer(shadow, at: 0)
            shadows.append(shadow)
        }
        while moreDividers.count < max(0, tabs.count - 2) {
            let more = PaneDivider()
            more.stage = self
            more.index = moreDividers.count + 1
            more.card = corner > 0
            addSubview(more, positioned: .above, relativeTo: divider)
            moreDividers.append(more)
        }
        // Which page each slot holds is put right with where the slots are,
        // in layout(), not here: told from SwiftUI's update, a page filling
        // the screen took the other one off a frame before the stage grew
        // to give it the room.
        paint()
        needsLayout = true
        watchClicks()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        paint()
    }

    /// The pages' own ground behind them, and none round cards: it showed as
    /// four square specks outside their round corners. None while a page
    /// leans either: behind that one is the window's, and the pages beside
    /// it and what parts them have theirs each.
    private func paintGround() {
        layer?.backgroundColor = (corner > 0 || leaning ? NSColor.clear : Palette.NS.ground).cgColor
    }

    /// The cards' edges and shadows, in this appearance's colours; nothing
    /// without corners, where the pages fill the stage as they always did.
    private func paint() {
        let card = corner > 0
        for line in dividers { line.card = card }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let edge = Palette.NS.paneEdge.cgColor
            let ground = Palette.NS.ground.cgColor
            paintGround()
            for line in dividers { line.layer?.backgroundColor = !card && leaning ? ground : nil }
            let hairline = 1 / max(1, window?.backingScaleFactor ?? 2)
            for slot in slots {
                slot.layer?.borderColor = edge
                slot.hairline = card ? hairline : 0
            }
            for (index, shadow) in shadows.enumerated() {
                lay(shadow, under: slots[index], seen: slots[index].frame)
                shadow.backgroundColor = ground
                shadow.cornerRadius = corner
                shadow.cornerCurve = .continuous
            }
        }
    }

    /// A page's ground where it is seen of the stage. One that leans has
    /// its own with it (StageView.lean); edge to edge, what is left of the
    /// stage's is under the line at that page's foot (DevFoot).
    private func lay(_ ground: CALayer, under slot: StageView, seen: CGRect) {
        let foot = CGRect(x: slot.frame.minX, y: slot.frame.maxY, width: slot.frame.width,
                          height: max(0, bounds.maxY - slot.frame.maxY))
        ground.frame = slot.leans ? foot : seen
        ground.isHidden = slot.isHidden || (slot.leans ? corner > 0 || foot.height == 0 : corner == 0 && !leaning)
    }

    /// A page leans, or the last one is still on its way back.
    private var leaning = false
    private func leansChanged() {
        let was = leaning
        leaning = slots.contains { $0.leans }
        paint()
        // Cut to the card as ⌘S has it, if it has.
        if ride != nil { needsLayout = true }
        if leaning != was { onLeans?(leaning) }
    }

    /// What each slot was last told to show.
    private var fed: [ObjectIdentifier?] = []

    /// Each slot its page, told only when that changes: which pages are on
    /// screen depends on the tabs and on the room, and both can change.
    private func feed() {
        while fed.count < slots.count { fed.append(nil) }
        for (index, slot) in slots.enumerated() {
            let wanted = index < tabs.count && shown(index) ? page(tabs[index]) : nil
            let id = wanted.map(ObjectIdentifier.init)
            guard fed[index] != id else { continue }
            fed[index] = id
            slot.show(wanted)
        }
    }

    // MARK: - where things go

    /// Each page's share, as it is drawn now.
    private var shares: [Double] {
        if let live, live.count == tabs.count { return live }
        if let sizes = split?.sizes, sizes.count == tabs.count { return sizes }
        return TabSplit.even(tabs.count)
    }

    /// Where the pages are laid out: the stage, or the card as ⌘S slides it.
    private var area: CGRect { ride.map { Self.inset(bounds, $0.now) } ?? bounds }
    /// Where that is once the slide is over.
    private var goalArea: CGRect { ride.map { Self.inset(bounds, $0.goal) } ?? bounds }

    /// The way the pages lie.
    fileprivate var axis: TabSplit.Axis { split?.axis ?? .horizontal }

    /// Room for `count` pages, none narrower than `narrowest`, or lower
    /// than `lowest` one above the other: on ⌘S's way and at its end both,
    /// or two pages in a window with room for them only while the column is
    /// away were given widths below zero.
    func fits(_ count: Int, lying axis: TabSplit.Axis? = nil) -> Bool {
        let axis = axis ?? self.axis
        return axis.fits(count, in: area.size) && axis.fits(count, in: goalArea.size)
    }

    /// Whether the pages have room the other way (Browser.rotateSplit).
    fileprivate var turns: Bool { tabs.count >= 2 && fits(tabs.count, lying: axis.turned) }

    /// Two or more pages at once, with room enough for all.
    private var paired: Bool {
        tabs.count >= 2 && immersed == nil && fits(tabs.count)
    }

    /// A page lent to WebKit's full screen window: its slot has the stage.
    /// As the window says it, with its chrome, not from the tab: read from
    /// the tab, the other page went (or came back) a turn before the column
    /// and the card did, one more jump.
    var immersedID: Tab.ID? = nil {
        didSet { if immersedID != oldValue { needsLayout = true } }
    }
    fileprivate var immersed: Int? { immersedID.flatMap { id in tabs.firstIndex { $0.id == id } } }

    /// Whether the page in this slot is on screen.
    private func shown(_ index: Int) -> Bool {
        if tabs.count < 2 { return true }
        if let immersed { return index == immersed }
        if fits(tabs.count) || bounds.width == 0 { return true }
        return tabs[index].id == (focused ?? tabs[0].id)
    }

    override func layout() {
        super.layout()
        let area = self.area
        var frames: [CGRect] = Array(repeating: .zero, count: tabs.count)
        var grew = false // see backPages
        let lines = dividers
        // Each page's place once the slide is over.
        let goals = paired ? places(in: goalArea) : tabs.map { _ in goalArea }
        if paired {
            frames = places(in: area)
            for (index, line) in lines.enumerated() {
                line.isHidden = index >= tabs.count - 1
                guard !line.isHidden else { continue }
                line.lies = axis == .vertical
                line.frame = axis.part(of: area, from: axis.start(frames[index + 1]) - axis.start(area) - Self.gutter,
                                       length: Self.gutter)
            }
        } else {
            for index in tabs.indices where shown(index) { frames[index] = area }
            for line in lines { line.isHidden = true }
        }
        let whole = frames
        // Developer Mode's status line under a page whose site is in it
        // (DevStatus.swift): the page that much shorter, and SwiftUI draws
        // the line in the room left — not while the page fills the screen,
        // nor on one too short to spare it.
        for index in tabs.indices { frames[index].size.height = height(of: tabs[index], in: frames[index].height) }
        for (index, slot) in slots.enumerated() {
            let frame = index < frames.count ? frames[index] : .zero
            let visible = index < tabs.count && shown(index) && frame.width > 0
            slot.isHidden = !visible
            // Grown, by a page not already covered for it by ⌘S's cover,
            // nor by its stage as it slides with the column.
            if visible, slot.frame.width > 0,
               frame.width > slot.frame.width + 0.5 || frame.height > slot.frame.height + 0.5,
               !((page(tabs[index]) as? WKWebView).map { FoldCover.coming.contains($0) || FoldCover.sliding.contains($0) } ?? false) {
                grew = true
            }
            if let ride, visible {
                slot.ride(PageRide(goal: CGSize(width: goals[index].width,
                                                height: goals[index].height - (whole[index].height - frame.height)),
                                   left: rideFrom > 1 ? min(1, ride.far / rideFrom) : 0,
                                   leading: abs(ride.now.left) + abs(ride.goal.left) > abs(ride.now.right) + abs(ride.goal.right),
                                   pace: ridePace, whole: ride.whole))
            } else {
                slot.ride(nil)
            }
            if slot.frame != frame { slot.frame = frame }
            if index < shadows.count {
                lay(shadows[index], under: slot, seen: frame)
            }
            // No line round the page the keys go to: as a card or edge to
            // edge, it read as a stray frame on one page of two (Drice,
            // 18 Nov 2026). The page clicked last is the one they go to.
        }
        squareTops()
        applyCard()
        // A window made too narrow for two takes the other page off, and
        // gives it back once there is room.
        feed()
        if grew { backPages() }
        if let bar = findBar {
            let page = focused.flatMap { id in tabs.firstIndex { $0.id == id } }
                .flatMap { frames.indices.contains($0) ? frames[$0] : nil }
            bar.isHidden = page == nil || page?.width == 0
            if let page, page.width > 0 {
                if findWidth != page.width {
                    findWidth = page.width
                    bar.rootView.availableWidth = page.width
                }
                let width = min(FindHost.room.width, page.width)
                bar.frame = CGRect(x: page.maxX - width, y: page.minY,
                                   width: width, height: min(FindHost.room.height, page.height))
            }
        }
        if let host = pairingCard {
            // As the accounts below: over the page the box is on.
            let page = pairingFor.flatMap { id in tabs.firstIndex { $0.id == id } }
                .flatMap { frames.indices.contains($0) ? frames[$0] : nil }
            host.isHidden = page == nil || page?.width == 0
            if let page, host.frame != page { host.frame = page }
        }
        if let host = accountList {
            // Over the page the box is on, as large as it: the list places
            // itself under the box from that page's top-left.
            let page = accountsFor.flatMap { id in tabs.firstIndex { $0.id == id } }
                .flatMap { frames.indices.contains($0) ? frames[$0] : nil }
            host.isHidden = page == nil || page?.width == 0
            if let page, host.frame != page { host.frame = page }
        }
        if let pending {
            self.pending = nil
            animate(pending)
        }
        var now: [Tab.ID: CGRect] = [:]
        for (index, tab) in tabs.enumerated() where shown(index) { now[tab.id] = frames[index] }
        // While a divider is held, kept for dividerMoved, which tells
        // SwiftUI only when it draws one of the pages.
        guard live == nil else { held = now; return }
        // Nor each frame of ⌘S's slide, but for a page SwiftUI draws, which
        // is placed from these.
        if ride != nil, !tabs.indices.contains(where: { shown($0) && page(tabs[$0]) == nil }) { return }
        if now != told {
            told = now
            let frames = now
            DispatchQueue.main.async { [weak self] in self?.onFrames?(frames) }
        }
    }

    /// Where `tab`'s page would be in the window, from its top left, if the
    /// stage showed it now: alone, or as one of `split`. What a peek being
    /// kept grows to before it is on the stage (Browser.keepPeek), so it is
    /// worked out as layout() places the pages. None where `split` has no
    /// room, and the stage would show one page of it alone.
    func place(for tab: Tab, in split: TabSplit? = nil) -> CGRect? {
        guard let content = window?.contentView else { return nil }
        var frame = goalArea
        if let split {
            guard let index = split.tabs.firstIndex(of: tab.id), immersedID == nil,
                  fits(split.tabs.count, lying: split.axis) else { return nil }
            let room = split.axis.room(for: split.tabs.count, in: frame.size)
            let lengths = Self.lengths(split.sizes, room: room, lying: split.axis)
            let start = lengths[..<index].reduce(0, +) + CGFloat(index) * Self.gutter
            frame = split.axis.part(of: frame, from: start, length: lengths[index])
        }
        frame.size.height = height(of: tab, in: frame.height)
        guard frame.width > 0, frame.height > 0 else { return nil }
        let seen = convert(frame, to: nil)
        return CGRect(x: seen.minX, y: content.bounds.height - seen.maxY, width: seen.width, height: seen.height)
    }

    /// A page's height in a slot `height` tall, less the status line it has.
    private func height(of tab: Tab, in height: CGFloat) -> CGFloat {
        guard footed(tab) else { return height }
        let room = DevFoot.room(tab)
        return height > room + DevStatusLine.height * 3 ? height - room : height
    }

    /// Whether a page has the status line under it.
    private func footed(_ tab: Tab) -> Bool {
        tab.id != immersedID && page(tab) != nil && DevFoot.footed(tab)
    }

    /// The pages' width between the dividers, or their height.
    private var room: CGFloat { axis.room(for: tabs.count, in: area.size) }

    /// Neither page under the axis' least while both are on screen.
    private static func clampFirst(_ first: CGFloat, room: CGFloat, lying axis: TabSplit.Axis) -> CGFloat {
        min(max(first, axis.least), room - axis.least)
    }

    /// Each page's place in `area`, one after the other the way they lie.
    private func places(in area: CGRect) -> [CGRect] {
        var start: CGFloat = 0
        return lengths(room: axis.room(for: tabs.count, in: area.size)).map { length in
            defer { start += length + Self.gutter }
            return axis.part(of: area, from: start, length: length)
        }
    }

    /// Each page's width (or height) from its share, none under the axis'
    /// least: what a page under it is short is taken from the others, in
    /// proportion to what they have over it. Of two, the first page's
    /// share clamped, as it always was.
    private func lengths(room: CGFloat) -> [CGFloat] { Self.lengths(shares, room: room, lying: axis) }
    private static func lengths(_ shares: [Double], room: CGFloat, lying axis: TabSplit.Axis) -> [CGFloat] {
        let least = axis.least
        if shares.count == 2 {
            let first = clampFirst(room * CGFloat(shares[0]), room: room, lying: axis)
            return [first, room - first]
        }
        let lengths = shares.map { room * CGFloat($0) }
        let short = lengths.reduce(0) { $0 + max(0, least - $1) }
        guard short > 0 else { return lengths }
        let spare = lengths.reduce(0) { $0 + max(0, $1 - least) }
        guard spare > 0 else { return Array(repeating: room / CGFloat(lengths.count), count: lengths.count) }
        return lengths.map { $0 < least ? least : $0 - ($0 - least) / spare * short }
    }

    /// The width of each page's card in a stage this big, or its height
    /// where they lie one above the other, or nil where one page has it all:
    /// what a peek dims (PeekDimming).
    static func cards(_ shares: [Double], lying axis: TabSplit.Axis, in stage: CGSize) -> [CGFloat]? {
        guard shares.count > 1, axis.fits(shares.count, in: stage) else { return nil }
        return lengths(shares, room: axis.room(for: shares.count, in: stage), lying: axis)
    }

    // MARK: - a divider, held

    fileprivate func dividerBegan(_ index: Int) {
        guard index + 1 < tabs.count else { return }
        let room = self.room
        // Of three or four, as drawn, so the pages don't jump when the hand
        // first moves; of two, as kept, as it always was.
        live = tabs.count > 2 && room > 0 ? lengths(room: room).map { Double($0 / room) } : shares
        liveIndex = index
        let pair = live![index] + live![index + 1]
        snapped = abs(live![index] - pair / 2) < 0.0001
    }

    fileprivate func dividerMoved(to point: CGPoint) {
        guard var shares = live, liveIndex + 1 < shares.count else { return }
        let room = self.room
        guard room > 0 else { return }
        let index = liveIndex
        // The two pages either side of it share their room between them;
        // the others stay as they are.
        let start = CGFloat(shares[..<index].reduce(0, +)) * room + CGFloat(index) * Self.gutter
        let both = CGFloat(shares[index] + shares[index + 1]) * room
        var reach = Self.clampFirst(axis.along(point) - axis.start(area) - Self.gutter / 2 - start, room: both, lying: axis)
        let even = both / 2
        if snapped {
            if abs(reach - even) > Self.unsnap { snapped = false } else { reach = even }
        } else if abs(reach - even) <= Self.snap {
            snapped = true
            reach = even
            Touch.tap(.notch)
        }
        let first = Double(reach / room)
        let second = Double((both - reach) / room)
        guard first != shares[index] else { return }
        shares[index] = first
        shares[index + 1] = tabs.count == 2 ? 1 - first : second
        live = shares
        // Laid out now, not on the next pass: the pages are to keep up with
        // the hand.
        needsLayout = true
        layoutSubtreeIfNeeded()
        // A page SwiftUI draws (Settings, History, an empty page) has
        // no view on the stage to resize: it's placed from the frames the
        // stage tells, which waited for the button to come up, so it kept
        // its old width while the divider moved off and left the ground in
        // between. Told now, as the stage lays out, it follows the hand.
        // Two web pages tell nothing, as before.
        if held != told, tabs.indices.contains(where: { shown($0) && page(tabs[$0]) == nil }) {
            told = held
            onFrames?(held)
        }
    }

    fileprivate func dividerEnded() {
        guard let shares = live else { return }
        let id = split?.id
        live = nil
        // Already where the hand left it: the split being told is no move.
        dragged = true
        needsLayout = true
        if let id { onCommit?(id, shares) }
    }

    // MARK: - the pages' own colour behind them while they resize

    /// Behind each page while the stage's pages change size — the divider
    /// held, the window resized, the column's edge let go — the page's own colour,
    /// until half a second after the last change. WebKit draws a page at its
    /// new size a frame or more after its view is resized, and the room it
    /// hadn't drawn yet showed the web view's own background, dark grey in
    /// dark mode: a strip at a white page's edge chasing the hand. That
    /// background is WebKit's to draw and has no public switch on macOS, so
    /// it's turned off with `_setDrawsBackground:` (private, checked for
    /// first) and the stage's slot shows `underPageBackgroundColor` there
    /// instead, as Safari does. Nothing runs while nothing resizes.
    ///
    /// Only for a page that grows: one that shrinks has nothing undrawn. And
    /// not for ⌘S, whose own covers lie over the room a page grows into
    /// (Browser.cover, PinnedDrawing). Switched off and on, the background had WebKit paint
    /// the whole page twice and the page drawn clear, blended over what is
    /// under it, all through the column's slide, and the window server
    /// stuttered over it (idea 847: 1.0.16).
    private func backPages() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            for (index, slot) in slots.enumerated() {
                let web = index < tabs.count ? page(tabs[index]) as? WKWebView : nil
                slot.layer?.backgroundColor = web?.underPageBackgroundColor.cgColor
                if let web, !unbacked.contains(web), Self.drawsBackground(web, false) { unbacked.add(web) }
            }
        }
        rebacking?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.unbackPages() }
        rebacking = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    /// Each page drawing its own background again, as it always does.
    private func unbackPages() {
        rebacking?.cancel()
        rebacking = nil
        for web in unbacked.allObjects { _ = Self.drawsBackground(web, true) }
        unbacked.removeAllObjects()
        for slot in slots { slot.layer?.backgroundColor = nil }
    }

    /// WebKit's switch for the background a web view draws where its page
    /// isn't drawn; false where this WebKit doesn't have it.
    private static func drawsBackground(_ web: WKWebView, _ on: Bool) -> Bool {
        guard web.responds(to: NSSelectorFromString("_setDrawsBackground:")) else { return false }
        web.setValue(on, forKey: "drawsBackground")
        return true
    }

    /// Double-clicked, or asked by VoiceOver: the two pages either side of
    /// divider `index` made even, or the line between them a step either
    /// way. Of two, the whole stage.
    fileprivate func setShare(_ fraction: Double, at index: Int = 0) {
        guard let id = split?.id, index + 1 < tabs.count else { return }
        var shares = self.shares
        if shares.count == 2 {
            onCommit?(id, TabSplit.clamp([fraction, 1 - fraction]))
            return
        }
        let before = shares[..<index].reduce(0, +)
        let both = shares[index] + shares[index + 1]
        let least = TabSplit.least(shares.count)
        let first = min(max(fraction - before, least), both - least)
        shares[index] = first
        shares[index + 1] = both - first
        onCommit?(id, TabSplit.clamp(shares))
    }

    /// Where divider `index` stands, as a share of the stage from its left,
    /// or from its top.
    fileprivate func currentShare(at index: Int = 0) -> Double {
        shares.prefix(index + 1).reduce(0, +)
    }

    /// Where the two pages either side of divider `index` would be even.
    fileprivate func evenShare(at index: Int) -> Double {
        let shares = self.shares
        guard index + 1 < shares.count else { return 0.5 }
        return shares[..<index].reduce(0, +) + (shares[index] + shares[index + 1]) / 2
    }

    fileprivate var pageCount: Int { tabs.count }

    fileprivate func act(_ action: Action) { onAction?(action) }
    /// Whether the split shown scrolls as one: the divider's menu ticks it.
    fileprivate var scrollsTogether: Bool { split?.scrollsTogether ?? false }

    // MARK: - a click on a page focuses it

    /// With two pages up, a click in the one without the keys gives them to
    /// it, and is still the page's click. Watched rather than taken: the
    /// click belongs to WebKit.
    private func watchClicks() {
        let wanted = tabs.count >= 2 && window != nil
        if wanted, monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
                self?.clicked(event)
                return event
            }
        } else if !wanted, let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    private func clicked(_ event: NSEvent) {
        guard let window, event.window === window, paired else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.contains(point) else { return }
        // What is over the stage — the field, the find bar, a panel — is not
        // the page: a click there moves nothing.
        if let hit = window.contentView?.hitTest(event.locationInWindow), hit !== self,
           !hit.isDescendant(of: self) { return }
        for (index, slot) in slots.enumerated() where index < tabs.count && slot.frame.contains(point) {
            let tab = tabs[index]
            guard tab.id != focused else { return }
            DispatchQueue.main.async { [weak self] in self?.onFocus?(tab) }
            return
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        watchClicks()
    }

    /// Keeps `stages` pointing only at the window the stage is in.
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { unbackPages() } // see backPages
        if let window, Self.stages.object(forKey: window) === self { Self.stages.removeObject(forKey: window) }
        if let newWindow { Self.stages.setObject(self, forKey: newWindow) }
    }

    /// Each window's stage, so a tab switch can reach it before SwiftUI does.
    static let stages = NSMapTable<NSWindow, PaneStage>.weakToWeakObjects()

    /// Puts the picked tab on the stage right away instead of waiting for
    /// SwiftUI to update the whole window. WebKit paints the page meanwhile,
    /// and both still reach the screen in the same frame. Only one page
    /// replacing another is handled here. Everything else is left to SwiftUI.
    func show(now tab: Tab, fading: Bool = false) {
        guard window != nil, tabs.count == 1, split == nil, immersedID == nil, page(tab) != nil else { return }
        // Another space's page: the one going fades into it, as the rows
        // slide, rather than giving way to it in a single frame.
        if fading, !Motion.reduced, tabs.first !== tab, let layer {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = Motion.spaceFade
            fade.timingFunction = Motion.timing(.dissolve)
            layer.add(fade, forKey: "space")
        }
        // The usual way in, so a move under way is cut short as any change of
        // pages cuts it: one page to another is never a move.
        show([tab], split: nil, focused: tab.id)
        layoutSubtreeIfNeeded()
    }

    // MARK: - the page under the pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited,
                                                              .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        let point = convert(event.locationInWindow, from: nil)
        let under = paired ? slots.indices.first { $0 < tabs.count && slots[$0].frame.contains(point) }.map { tabs[$0].id } : nil
        hover(under)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        hover(nil)
    }

    private func hover(_ id: Tab.ID?) {
        guard hovered != id else { return }
        hovered = id
        onHover?(id)
    }
}

/// Between two pages: a narrow gutter that takes the pointer, with a small
/// pill in its middle (see Grip) — faint at rest, longer and darker under the
/// pointer and while held. As cards, the gap is what parts the pages; edge to
/// edge, a hairline down the gutter does. Dragged, the pages follow it;
/// double-clicked, they are made even. It never takes the keys: the page
/// keeps them.
final class PaneDivider: NSView {
    weak var stage: PaneStage?
    /// The page it follows: the first divider is after the first page.
    var index = 0
    /// The pages are cards (see PaneStage.paint): no hairline then.
    var card = false {
        didSet { if card != oldValue { needsDisplay = true } }
    }
    /// It lies down, between two pages one above the other.
    var lies = false {
        didSet {
            guard lies != oldValue else { return }
            needsLayout = true
            window?.invalidateCursorRects(for: self)
        }
    }
    private var cursor: NSCursor { lies ? .resizeUpDown : .resizeLeftRight }

    private let pill = CALayer()
    private let seam = CALayer()
    private var hovering = false
    private var dwell: DispatchWorkItem?
    private var dragging = false
    private var lit: Bool { hovering || dragging }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var wantsUpdateLayer: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(seam)
        layer?.addSublayer(pill)
        for part in [pill, seam] {
            part.actions = ["bounds": NSNull(), "position": NSNull(), "backgroundColor": NSNull(), "hidden": NSNull()]
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateLayer() {
        paint()
    }

    private func paint() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            pill.backgroundColor = (lit ? Palette.NS.muted : Palette.NS.faint).cgColor
            seam.backgroundColor = Palette.NS.hairline.cgColor
        }
        seam.isHidden = card
    }

    override func layout() {
        super.layout()
        place()
    }

    private func place() {
        let length = min(lies ? bounds.width : bounds.height, lit ? Grip.lit : Grip.rest)
        let size = lies ? CGSize(width: length, height: Grip.width) : CGSize(width: Grip.width, height: length)
        pill.frame = CGRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2,
                            width: size.width, height: size.height)
        pill.cornerRadius = Grip.width / 2
        seam.frame = lies ? CGRect(x: 0, y: (bounds.height - 1) / 2, width: bounds.width, height: 1)
            : CGRect(x: (bounds.width - 1) / 2, y: 0, width: 1, height: bounds.height)
    }

    private func light(_ on: Bool) {
        guard hovering != on else { return }
        hovering = on
        // Only this change moves; the pill keeps still while the window or
        // the pages are being resized.
        let still = pill.actions
        pill.actions = nil
        CATransaction.begin()
        CATransaction.setAnimationDuration(Motion.duration(.quick))
        CATransaction.setAnimationTimingFunction(Motion.timing(.quick))
        place()
        paint()
        CATransaction.commit()
        pill.actions = still
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: cursor)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        // A moment's rest first, so passing over it doesn't flicker.
        dwell?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.light(true) }
        dwell = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: work)
    }

    override func mouseExited(with event: NSEvent) {
        dwell?.cancel()
        if !dragging { light(false) }
    }

    override func mouseDown(with event: NSEvent) {
        guard let stage else { return }
        if event.clickCount == 2 {
            stage.setShare(stage.evenShare(at: index), at: index)
            return
        }
        dragging = true
        dwell?.cancel()
        light(true)
        stage.dividerBegan(index)
    }

    override func mouseDragged(with event: NSEvent) {
        guard dragging, let stage else { return }
        cursor.set()
        stage.dividerMoved(to: stage.convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        guard dragging else { return }
        dragging = false
        stage?.dividerEnded()
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        hovering = !inside
        light(inside)
    }

    // MARK: - its menu

    /// What can be done with the pair, from the page area itself: the tabs
    /// may be folded away.
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let all = (stage?.pageCount ?? 2) > 2 ? "Close All" : "Close Both"
        // Rotate: side by side to one above the other, and back.
        for (title, action) in [("Swap Pages", PaneStage.Action.swap), ("Rotate", .rotate), ("Even Out", .even),
                                ("Separate", .separate), (all, .closeBoth)] {
            let item = NSMenuItem(title: title, action: #selector(chose(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = action
            item.isEnabled = action != .rotate || stage?.turns != false
            menu.addItem(item)
            if action == .even { menu.addItem(.separator()) }
        }
        // This split's own, ticked while it is on (Browser.toggleScrollTogether).
        menu.addItem(.separator())
        let together = NSMenuItem(title: "Scroll Together", action: #selector(chose(_:)), keyEquivalent: "")
        together.target = self
        together.representedObject = PaneStage.Action.scrollTogether
        together.state = stage?.scrollsTogether == true ? .on : .off
        menu.addItem(together)
        return menu
    }

    @objc private func chose(_ item: NSMenuItem) {
        guard let action = item.representedObject as? PaneStage.Action else { return }
        stage?.act(action)
    }

    // MARK: - VoiceOver

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .splitter }
    override func accessibilityLabel() -> String? { "Divider between the pages" }
    override func accessibilityOrientation() -> NSAccessibilityOrientation { lies ? .horizontal : .vertical }
    override func accessibilityValue() -> Any? { Int(((stage?.currentShare(at: index) ?? 0.5) * 100).rounded()) }
    override func accessibilityPerformIncrement() -> Bool {
        stage.map { $0.setShare($0.currentShare(at: index) + 0.05, at: index) } != nil
    }
    override func accessibilityPerformDecrement() -> Bool {
        stage.map { $0.setShare($0.currentShare(at: index) - 0.05, at: index) } != nil
    }
}

// MARK: - moving, not jumping

extension PaneStage {
    enum Move: Equatable {
        /// A page coming in beside the one on screen.
        case enter(Tab.ID)
        /// One of two going, the other taking the room.
        case leave(Tab.ID)
        case swap
        /// The divider moved by itself: evened out, or from VoiceOver.
        case resize
        /// From side by side to one above the other, or back.
        case turn
    }

    /// What the change from what is shown to `tabs` is, to the eye; nil for
    /// a cut.
    fileprivate func motion(to next: [Tab], split next2: TabSplit?) -> Move? {
        let old = tabs.map(\.id), new = next.map(\.id)
        defer {
            dragged = false
            arrived = nil
        }
        // Room for them the way they lay and the way they will.
        let most = max(2, old.count, new.count)
        let lay = old.count > 1 ? axis : nil, lies = new.count > 1 ? next2?.axis ?? .horizontal : nil
        guard [lay, lies].compactMap({ $0 }).allSatisfy({ fits(most, lying: $0) }), immersedID == nil, !old.isEmpty else { return nil }
        // One page more, the others as they were: the new one arriving.
        if new.count == old.count + 1, old.allSatisfy(new.contains), let other = new.first(where: { !old.contains($0) }) {
            return arrived == other ? nil : .enter(other)
        }
        // One page fewer: that one going, the others taking its room.
        if old.count >= 2, new.count == old.count - 1, new.allSatisfy(old.contains),
           let other = old.first(where: { !new.contains($0) }) {
            return .leave(other)
        }
        if old.count >= 2, lay != lies, Set(old) == Set(new) { return .turn }
        if old.count >= 2, old == Array(new.reversed()) { return .swap }
        if old.count >= 2, old == new, !dragged, let was = split, let now = next2, was.id == now.id,
           was.sizes.count == now.sizes.count, zip(was.sizes, now.sizes).contains(where: { abs($0 - $1) > 0.001 }) {
            return .resize
        }
        return nil
    }

    /// A move worked out, waiting for the layout that shows it.
    struct Pending {
        let move: Move
        /// Where each page was, and how it was drawn there.
        let before: [Tab.ID: CGRect]
        let drawings: [Tab.ID: PageGhost]
    }

    /// Where each page on screen is now: on its way, where it has come to.
    fileprivate func placed() -> [Tab.ID: CGRect] {
        var out: [Tab.ID: CGRect] = [:]
        for (index, tab) in tabs.enumerated() where index < slots.count && !slots[index].isHidden {
            let slot = slots[index]
            out[tab.id] = slot.slides ? slot.layer?.presentation().map { convertFromLayer($0.frame) } ?? slot.frame : slot.frame
        }
        return out
    }

    /// The pages as WebKit last drew them: its layers copied (PageGhost),
    /// there at once. A picture asked of WebKit took it a frame or three, or
    /// more than the move was let wait, and then there was no move.
    private func drawings(of pages: [Tab]) -> [Tab.ID: PageGhost] {
        var out = closing
        for tab in pages where out[tab.id] == nil {
            if let web = tab.built, web.window === window, !web.isHidden { out[tab.id] = PaneStage.drawing(web) }
        }
        return out
    }

    private static func drawing(_ web: WKWebView) -> PageGhost? {
        web.layer.flatMap { PageGhost.make(of: $0, drawn: web.bounds.size, laid: web.bounds.width) }
    }

    /// A tab of the pair closed or put down: its page leaves the slot before
    /// the stage hears of it, so how it was drawn is kept from here, for the
    /// pages left to slide over. Not a page the stage itself moves from one
    /// slot to another, which its tab still has.
    fileprivate func keepClosing(_ page: NSView, in slot: StageView) {
        guard paired, !slot.isHidden, let web = page as? WKWebView,
              let index = slots.firstIndex(where: { $0 === slot }), index < tabs.count, tabs[index].built !== web else { return }
        let id = tabs[index].id
        closing[id] = PaneStage.drawing(web)
        // Its turn comes with this one; not kept for a page that left alone.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.closing[id] = nil }
    }

    /// The change shown as one move, on ⌘S's own spring (Motion.docking).
    /// The pages are laid out once, where they go, never frame by frame, and
    /// slide there from where they were, each cut to its card on the way: so
    /// what arrives is the page itself, in its place, with nothing to jump
    /// or give way at the end. Over it goes how it was drawn before, with
    /// the same top left corner, and that fades as they move: at once where
    /// the page grows, so it opens out with its own content, and near the
    /// end where it makes room, or its far side would be bare all the way.
    ///
    /// Opening and closing are the same move either way. The page on screen
    /// slides aside to uncover the one coming, already in its place, and
    /// back over the one going, which stands still.
    ///
    /// Nothing here knows which way the pages lie: only where each was and is.
    private func animate(_ pending: Pending) {
        let before = pending.before, after = placed()
        let reduced = Motion.reduced
        let ticket = generation
        // Over what SwiftUI draws in the pages' places, a new tab's empty
        // page above all: that is uncovered as any other page is.
        let host: NSView = window.flatMap { PaneCurtain.all.object(forKey: $0) } ?? self
        var sliding: [(slot: StageView, start: CGRect)] = []
        for (index, tab) in tabs.enumerated() where index < slots.count {
            if let start = before[tab.id], after[tab.id] != nil, page(tab) != nil { sliding.append((slots[index], start)) }
        }
        for (id, drawing) in pending.drawings {
            guard let start = before[id] else { continue }
            let end = after[id]
            // The one going stays under those that take its room, and over
            // the dividers: a divider is uncovered with its page.
            let under = end == nil && !reduced
            let into = under ? self : host
            let slot = tabs.firstIndex { $0.id == id }.flatMap { slots.indices.contains($0) ? slots[$0] : nil }
            let old = OldPage(drawing, in: into.convert(reduced ? start : end ?? start, from: self),
                              like: (slot ?? slots.first)?.layer)
            if under { addSubview(old, positioned: .above, relativeTo: dividers.last) } else { into.addSubview(old) }
            pictures.append(old)
            if !reduced, end != nil { slide(old, from: into.convert(start, from: self)) }
            let fade = { [weak self, weak old] (wait: TimeInterval) in
                guard let old else { return }
                self?.fade(old, after: wait)
            }
            let began = CACurrentMediaTime()
            if let end, !reduced, let web = tabs.first(where: { $0.id == id }).flatMap({ page($0) as? WKWebView }) {
                let grows = end.width > start.width + 0.5 || end.height > start.height + 0.5
                // Not before WebKit has drawn it, or it came in tile by tile.
                whenDrawn(web, at: end.size) { fade(grows ? 0 : max(0, began + Motion.panes - CACurrentMediaTime())) }
            } else {
                fade(Motion.panes)
            }
        }
        if case .enter(let id) = pending.move, let index = tabs.firstIndex(where: { $0.id == id }), index < slots.count,
           reduced || sliding.isEmpty {
            // Nothing slides aside for it: under Reduce Motion, or beside a
            // page SwiftUI draws, which is in its new place at once.
            slots[index].alphaValue = 0
            NSAnimationContext.runAnimationGroup { context in
                context.duration = reduced ? Motion.duration(.reveal) : Motion.duration(.settle)
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                slots[index].animator().alphaValue = 1
            }
            for line in dividers where !line.isHidden {
                line.alphaValue = 0
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = Motion.duration(.quick)
                    line.animator().alphaValue = 1
                }
            }
        }
        guard !reduced, !sliding.isEmpty else { return }
        for (index, tab) in tabs.enumerated() where index < slots.count && slots[index].layer?.backgroundColor == nil {
            // Where WebKit has yet to draw, the page's own colour (backPages).
            guard let web = page(tab) as? WKWebView else { continue }
            effectiveAppearance.performAsCurrentDrawingAppearance {
                slots[index].layer?.backgroundColor = web.underPageBackgroundColor.cgColor
            }
        }
        // Over the page they uncover or cover, and what hangs over a page
        // over them all.
        for card in [findBar, accountList, pairingCard] as [NSView?] { card?.layer?.zPosition = 2 }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated { if let self, ticket == self.generation { self.endMove() } }
        }
        for (slot, start) in sliding {
            slot.slides = true
            slot.layer?.zPosition = 1
            motionLog.append((slot, start, slot.frame))
            slide(slot, from: start)
        }
        CATransaction.commit()
    }

    /// `view`, in its place already, shown sliding there from `start`: its
    /// edges on the way, and what is in it kept to its top left corner. Added
    /// to where it is laid out, which may change meanwhile.
    private func slide(_ view: NSView, from start: CGRect) {
        guard let layer = view.layer, let stage = view.superview else { return }
        let from = stage.convertToLayer(start), to = stage.convertToLayer(view.frame)
        let all = view.convertToLayer(view.bounds)
        let seen = view.convertToLayer(CGRect(x: 0, y: view.isFlipped ? 0 : view.bounds.height - start.height,
                                              width: start.width, height: start.height))
        let anchor = layer.anchorPoint
        let place = Motion.docking(keyPath: "position")
        place.fromValue = NSValue(point: CGPoint(x: from.minX - to.minX + anchor.x * (from.width - to.width),
                                                 y: from.minY - to.minY + anchor.y * (from.height - to.height)))
        place.toValue = NSValue(point: .zero)
        // The corner and the size on their own, never "bounds" whole: a page
        // that grows starts out smaller than it is, and the window server
        // turns a rectangle of less than no width over, with its far side as
        // the corner. The page came in from half a window away.
        let corner = Motion.docking(keyPath: "bounds.origin"), room = Motion.docking(keyPath: "bounds.size")
        corner.fromValue = NSValue(point: CGPoint(x: seen.minX - all.minX, y: seen.minY - all.minY))
        corner.toValue = NSValue(point: .zero)
        room.fromValue = NSValue(size: CGSize(width: seen.width - all.width, height: seen.height - all.height))
        room.toValue = NSValue(size: .zero)
        for (key, animation) in [("place", place), ("corner", corner), ("room", room)] {
            animation.isAdditive = true
            // Where it was until it sets off, never a glimpse of the end.
            animation.fillMode = .backwards
            animation.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
            layer.add(animation, forKey: "slide.\(key)")
        }
    }

    /// A page's old drawing faded out over the page, and gone after it.
    private func fade(_ old: NSView, after wait: TimeInterval) {
        guard old.superview != nil, let layer = old.layer else { return }
        let gone = { [weak self, weak old] in
            old?.removeFromSuperview()
            self?.pictures.removeAll { $0 === old }
        }
        let length = Motion.duration(.reveal)
        guard length > 0 else { return gone() }
        CATransaction.begin()
        CATransaction.setCompletionBlock { MainActor.assumeIsolated { gone() } }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + wait
        fade.duration = length
        fade.timingFunction = Motion.timing(.reveal)
        // Seen until it begins, and not again once it is over.
        fade.fillMode = .both
        fade.isRemovedOnCompletion = false
        layer.add(fade, forKey: "fade")
        CATransaction.commit()
    }

    /// Calls back once WebKit has drawn `web` at `size`, or after a third of
    /// a second: the layer it cuts the page to takes the size in the same
    /// commit as the drawing (PinnedDrawing.drawing).
    private func whenDrawn(_ web: WKWebView, at size: CGSize, _ then: @escaping @MainActor () -> Void) {
        var watched: [NSKeyValueObservation] = []
        var called = false
        let call = {
            guard !called else { return }
            called = true
            watched.forEach { $0.invalidate() }
            watched = []
            then()
        }
        let look = { [weak web] in
            guard !called, let root = web?.layer, let clip = web.flatMap(PinnedDrawing.frameClip) else { return }
            let seen = PinnedDrawing.drawing(clip)
            let drawn = root.convert(seen.bounds, from: seen).size
            if abs(drawn.width - size.width) < 1, abs(drawn.height - size.height) < 1 { call() }
        }
        if let clip = PinnedDrawing.frameClip(web) {
            // Its other layers follow in the same commit: looked at after it.
            watched = [clip, PinnedDrawing.drawing(clip)].map { layer in
                layer.observe(\.bounds) { _, _ in DispatchQueue.main.async { MainActor.assumeIsolated { look() } } }
            }
        }
        // The size it has: nothing to wait for.
        DispatchQueue.main.async { look() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.33) { call() }
    }

    /// The move over, or cut short: the pages in their places, nothing over
    /// them and nothing of the move left on them.
    fileprivate func endMove() {
        generation += 1
        pending = nil
        for view in pictures { view.removeFromSuperview() }
        pictures.removeAll()
        motionLog.removeAll()
        for slot in slots where slot.slides {
            for key in ["place", "corner", "room"] { slot.layer?.removeAnimation(forKey: "slide.\(key)") }
            slot.layer?.zPosition = 0
            slot.slides = false
        }
        // Unless a page is growing for another reason too (backPages).
        if rebacking == nil { for slot in slots { slot.layer?.backgroundColor = nil } }
    }

    /// Each divider on screen, in the stage from its top-left: for the bench.
    var dividerFrames: [[Double]] {
        dividers.filter { !$0.isHidden && $0.superview != nil }.map { line in
            [line.frame.minX, line.frame.minY, line.frame.width, line.frame.height].map { Double($0) }
        }
    }

    /// Where each page is drawn this moment and where it is laid out, and the
    /// pictures over them: for the bench (SplitFrames).
    var moment: [String: Any] {
        func box(_ r: CGRect) -> [Double] { [r.minX, r.minY, r.width, r.height].map { (Double($0) * 100).rounded() / 100 } }
        var pages: [[String: Any]] = []
        // A change not laid out yet has moved nothing on screen.
        for (index, tab) in tabs.enumerated() where pending == nil && index < slots.count && !slots[index].isHidden {
            let layer = slots[index].layer
            pages.append(["id": tab.id.uuidString.prefix(8).lowercased(), "laid": box(slots[index].frame),
                          "drawn": box(drawn(slots[index])),
                          "opacity": Double(layer?.presentation()?.opacity ?? 1)])
        }
        return ["pages": pages, "pictures": pictures.map { view in
            ["drawn": box(drawn(view)), "opacity": Double(view.layer?.presentation()?.opacity ?? 1)] as [String: Any]
        }]
    }

    /// Where a page or a picture is drawn this moment, in the stage from
    /// its top left.
    private func drawn(_ view: NSView) -> CGRect {
        guard let on = view.superview, let now = view.layer?.presentation()?.frame else { return view.frame }
        return convert(on.convertFromLayer(now), from: on)
    }

    /// The pages moving now, where each started and where it is going, and
    /// where it is this moment: for the bench.
    var motionNow: [[String: [Double]]] {
        motionLog.compactMap { view, start, end in
            guard view.superview != nil else { return nil }
            let now = drawn(view)
            func box(_ r: CGRect) -> [Double] { [r.minX, r.minY, r.width, r.height].map { Double($0) } }
            return ["from": box(start), "to": box(end), "now": box(now)]
        }
    }
}

/// How a page was drawn before the pages moved, in a card like the page's
/// own: over the page while it slides to its place, or, of the page going, in
/// the place it had (PaneStage.animate). Only its edges move; what is in it
/// is WebKit's own drawing, kept to its top left corner.
private final class OldPage: NSView {
    init(_ drawing: PageGhost, in frame: CGRect, like card: CALayer?) {
        super.init(frame: frame)
        wantsLayer = true
        autoresizesSubviews = false
        layer?.masksToBounds = true
        layer?.cornerCurve = .continuous
        if let card {
            layer?.cornerRadius = card.cornerRadius
            layer?.maskedCorners = card.maskedCorners
            layer?.borderWidth = card.borderWidth
            layer?.borderColor = card.borderColor
        }
        drawing.frame = CGRect(x: 0, y: bounds.height - drawing.size.height, width: drawing.size.width, height: drawing.size.height)
        addSubview(drawing)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Over what SwiftUI draws on the pages (SplitStage): where the pages' old
/// drawings go while they slide. An empty page is SwiftUI's, over the stage,
/// and stood there whole from the first frame, with the page making room for
/// it sliding away underneath, unseen.
final class PaneCurtain: NSView {
    /// Each window's, for its stage to find.
    static let all = NSMapTable<NSWindow, PaneCurtain>.weakToWeakObjects()

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if let window, Self.all.object(forKey: window) === self { Self.all.removeObject(forKey: window) }
        if let newWindow { Self.all.setObject(self, forKey: newWindow) }
    }
}

struct PaneCurtainView: NSViewRepresentable {
    func makeNSView(context: Context) -> PaneCurtain { PaneCurtain() }
    func updateNSView(_ view: PaneCurtain, context: Context) {}
}

/// The find bar's box over the page's corner is wider and taller than its
/// pill; a press where the pill isn't goes to the page under it, rather than
/// to the box, which would have kept the click or carried the window off.
final class FindHost: SlidingHost<FindBar> {
    /// The most of the page's corner it takes.
    static let room = CGSize(width: 440, height: 60)
    var pillFrame = CGRect.zero

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Native controls keep their own hits while SwiftUI animates the pill.
        let hit = super.hitTest(point)
        guard hit === self else { return hit }
        let inside = convert(point, from: superview)
        // SwiftUI buttons can be hit on the hosting view itself.
        return Capsule().path(in: pillFrame).contains(inside) ? hit : nil
    }
}

/// A card that places itself by its offset from the page's top-left, in a
/// host as large as the page. A hosting view centres what it holds: the
/// card alone, offset from the centre, came out down and to the right of
/// its box — off the page for a box half way down — and the click meant for
/// it went to the page. Pinned to the top-left, the offset is from there.
struct FromTopLeft<Content: View>: View {
    static var space: String { "PaneStage.card" }
    let content: Content

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .coordinateSpace(.named(Self.space))
    }
}

/// The accounts' box is the whole page, so the list can hang anywhere on it;
/// the list itself is a small card under the sign-in box. A press on the
/// card picks an account; anywhere else it is the page's, as if the box
/// weren't there — the sign-in box itself above all.
/// The code card's host: as large as the page, but only the card takes a
/// click; the rest of the page is the page's.
final class PairingHost: SlidingHost<FromTopLeft<ApplePairingCard>> {
    /// The sign-in box, from the page's top-left (Browser.ApplePairing.spot).
    var spot = CGRect.zero

    override func hitTest(_ point: NSPoint) -> NSView? {
        let inside = convert(point, from: superview)
        // Where ApplePairingCard puts itself: under the box, as wide as it
        // within 240–360, about as tall as its two lines and its field.
        let card = CGRect(x: spot.minX, y: spot.maxY + 6, width: max(240, min(360, spot.width)), height: 110)
        return card.contains(inside) ? super.hitTest(point) : nil
    }
}

final class AccountHost: SlidingHost<FromTopLeft<AccountList>> {
    /// The sign-in box, from the page's top-left (Browser.Suggesting.spot).
    var spot = CGRect.zero
    /// Where the card is drawn, from the host's top-left (AccountList.onFrame).
    var card = CGRect.zero
    /// The list up now, for the bench.
    static weak var shown: AccountHost?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { Self.shown = self }
    }

    // Never the keys' view: a press on a row leaves the caret in the page's
    // box, as Safari's list does, so no blur of the box can take the list
    // down under the hand before the row's click is through.
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let inside = convert(point, from: superview)
        // Only the card, where it really is.
        return RoundedRectangle(cornerRadius: 10, style: .continuous).path(in: card).contains(inside)
            ? super.hitTest(point) : nil
    }
}

/// The accounts under a sign-in box and Apple Passwords' code card over a
/// page that isn't on a PaneStage: a site's sized pop-up (PopupWindowView).
/// Drawn by SwiftUI over the page, they were under WebKit's page there, as
/// they once were over the stage (#667): the list was up, nobody saw it,
/// and a click under the box went to the page (idea 1107). Each is a host
/// of its own, laid over the page as large as it, taking a click only on
/// its card.
struct CardsOverPage: View {
    @ObservedObject var browser: Browser
    let tab: Tab.ID

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let asked = browser.suggestionShown, asked.tab == tab {
                AccountsOver(browser: browser, asked: asked)
            }
            if let pairing = browser.applePairing, pairing.tab == tab {
                PairingOver(browser: browser, pairing: pairing)
            }
        }
    }
}

/// The find bar over a page that isn't on a PaneStage, a peek's (PeekFind):
/// in a host of its own there too, so it is over WebKit's page, and a press
/// beside its pill is the page's.
struct FindOver: NSViewRepresentable {
    let browser: Browser
    let pageWidth: CGFloat

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: FindHost, context: Context) -> CGSize? {
        guard let width = proposal.width, let height = proposal.height, width.isFinite, height.isFinite else { return nil }
        return CGSize(width: width, height: height)
    }

    func makeNSView(context: Context) -> FindHost {
        let host = FindHost(rootView: FindBar(browser: browser, availableWidth: pageWidth))
        host.sizingOptions = []
        host.rootView.onPillFrame = { [weak host] in host?.pillFrame = $0 }
        return host
    }

    func updateNSView(_ host: FindHost, context: Context) {
        // Closed, it keeps the words it had while it fades (FindState).
        guard browser.finding, host.rootView.seeking !== browser.seeking || host.rootView.availableWidth != pageWidth else { return }
        var bar = FindBar(browser: browser, availableWidth: pageWidth)
        bar.onPillFrame = host.rootView.onPillFrame
        host.rootView = bar
    }
}

private struct AccountsOver: NSViewRepresentable {
    let browser: Browser
    let asked: Browser.Suggesting

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: AccountHost, context: Context) -> CGSize? {
        guard let width = proposal.width, let height = proposal.height, width.isFinite, height.isFinite else { return nil }
        return CGSize(width: width, height: height)
    }

    func makeNSView(context: Context) -> AccountHost {
        let host = AccountHost(rootView: FromTopLeft(content: AccountList(browser: browser, asked: asked)))
        host.sizingOptions = []
        return host
    }

    func updateNSView(_ host: AccountHost, context: Context) {
        var view = AccountList(browser: browser, asked: asked)
        view.onFrame = { [weak host] in host?.card = $0 }
        host.spot = asked.spot
        host.rootView = FromTopLeft(content: view)
    }
}

private struct PairingOver: NSViewRepresentable {
    let browser: Browser
    let pairing: Browser.ApplePairing

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: PairingHost, context: Context) -> CGSize? {
        guard let width = proposal.width, let height = proposal.height, width.isFinite, height.isFinite else { return nil }
        return CGSize(width: width, height: height)
    }

    func makeNSView(context: Context) -> PairingHost {
        let host = PairingHost(rootView: FromTopLeft(content: card))
        host.sizingOptions = []
        return host
    }

    func updateNSView(_ host: PairingHost, context: Context) {
        host.rootView = FromTopLeft(content: card)
        host.spot = pairing.spot
    }

    private var card: ApplePairingCard {
        ApplePairingCard(browser: browser, apple: browser.applePasswords, pairing: pairing)
    }
}

extension PaneStage {
    /// The account list's card and its host, in the window, from its
    /// top-left: for the bench, which asks whether the card hangs under the
    /// box it was drawn for.
    static func accountCard() -> (card: CGRect, host: CGRect)? {
        guard let host = AccountHost.shown, !host.leaving, let window = host.window, !host.isHidden else { return nil }
        func top(_ r: CGRect) -> CGRect {
            let w = host.convert(r, to: nil)
            return CGRect(x: w.minX, y: window.frame.height - w.maxY, width: w.width, height: w.height)
        }
        return (top(host.card), top(host.bounds))
    }
}
