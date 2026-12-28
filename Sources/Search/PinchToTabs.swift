import AppKit
import Combine
import SwiftUI
import WebKit

// Two fingers together on a page, and it shrinks into its own card among all
// the tabs, as in Safari. The grid is the one Show All Tabs opens
// (TabSwitcher.showAll), and is left just as that leaves it: this only
// carries the page there under the fingers, and back.
//
// The one hard question, as with a swipe (Swipe.swift), is whether the pinch
// is the page's. A map, a drawing board or a design tool zooms with it, and
// must keep it. The page is asked by being handed the pinch: WebKit gives
// every step to the page first, and hands back what the page didn't take
// through `_gestureEventWasNotHandledByWebCore:`, which is where its own zoom
// begins. So a pinch is taken only once the page has handed back both its
// beginning and the fingers coming together. Tried with pages that keep it in
// different ways (Tests/pinch_to_tabs.py): one that prevents gesturestart
// hands back every step but the first, one that prevents only gesturechange,
// or the wheel with ⌃ WebKit makes of a pinch, only the first. Neither is
// taken from, and a page too busy to answer isn't either.
//
// WebKit is told of the beginning only when the pinch is to be its own. It
// would otherwise zoom from there on without asking the page again, and the
// page would stretch under WebKit and shrink under this at once.

/// One pinch, from the fingers down to the fingers up: whose it is, how far
/// the page has come, and where letting go leaves it. Only numbers, for a
/// test to go through.
struct TabsPinch: Equatable {
    enum Place { case page, grid }

    enum Owner {
        /// The page hasn't handed it back, or the fingers have hardly moved.
        case asking
        /// Taken: the page is carried by it.
        case ours
        /// WebKit's, for its zoom: the fingers spread.
        case webkit
        /// Ours, and nothing left to carry: the grid was put away meanwhile.
        /// The rest of it goes nowhere.
        case over
    }

    /// How far the fingers have to go before it means anything, together and
    /// apart, in the trackpad's own measure (1 is the size they began at).
    static let together: CGFloat = 0.02
    static let apart: CGFloat = 0.01
    /// As far as counts, let go there: a third nearer each other. What
    /// spreading them on a peek takes to open it (PageView.peekOpens).
    static let arms: CGFloat = 0.3
    /// The page is in its card. Short of where the fingers meet, or nobody
    /// would see it get there.
    static let lands: CGFloat = 0.7
    /// Caught on its way, a page turns round for less.
    static let turns: CGFloat = 0.06

    /// Where letting go without having moved leaves the page.
    let origin: Place
    private(set) var owner: Owner
    /// How far the fingers have come together, below nought when apart.
    private(set) var closed: CGFloat = 0
    /// How far the page had come as this began: 0 in its place, 1 in its
    /// card.
    private let from: CGFloat
    private let needs: CGFloat
    /// How far the fingers had gone as it was taken. The page sets off from
    /// there: nothing jumps, however long the answer took.
    private var taken: CGFloat = 0

    /// From a page in its place, or a grid that is up.
    init(from origin: Place) {
        self.origin = origin
        owner = .asking
        from = origin == .page ? 0 : 1
        needs = TabsPinch.arms
    }

    /// Of a page on its way to `origin`, caught where it is seen.
    init(catching shown: CGFloat, to origin: Place) {
        self.origin = origin
        owner = .ours
        from = min(1, max(0, shown))
        needs = TabsPinch.turns
    }

    /// The fingers moved: `amount` as an NSEvent has it, above nought apart.
    mutating func move(by amount: CGFloat) { closed -= amount }

    /// How far they have gone away from `origin`.
    var away: CGFloat { origin == .page ? closed : -closed }
    /// Far enough that way to be meant.
    var sets: Bool { away >= (origin == .page ? TabsPinch.together : TabsPinch.apart) }
    /// The other way instead: a page to be zoomed.
    var turnsBack: Bool { away <= -(origin == .page ? TabsPinch.apart : TabsPinch.together) }

    mutating func take() {
        owner = .ours
        taken = away
    }
    mutating func leave() { owner = .webkit }
    mutating func drop() { owner = .over }

    /// Where the page is: 0 in its place, 1 in its card. Straight with the
    /// fingers, from where it was taken to where it lands.
    var progress: CGFloat {
        let left = max(TabsPinch.arms, TabsPinch.lands - taken)
        let way = (away - taken) / left
        return min(1, max(0, from + (origin == .page ? way : -way)))
    }

    /// Let go now, it goes to the other place than it came from.
    var armed: Bool { owner == .ours && away >= needs }
    var goal: Place { armed == (origin == .page) ? .grid : .page }
}

/// Where the page is drawn between its place and its card.
enum PinchPath {
    /// What a card keeps round its picture, and has under it for the title
    /// (TabSwitcherOverlay.card).
    static let margin: CGFloat = 8
    static let title: CGFloat = 39
    static let corner: CGFloat = 6

    /// The picture on a card, both in the window. A card scrolled out of the
    /// panel, a grid of more tabs than fit, is met at the panel's edge.
    static func picture(on card: CGRect, in panel: CGRect) -> CGRect {
        var picture = CGRect(x: card.minX + margin, y: card.minY + margin,
                             width: max(1, card.width - 2 * margin), height: max(1, card.height - title))
        guard panel.height > picture.height else { return picture }
        picture.origin.y = min(max(picture.minY, panel.minY), panel.maxY - picture.height)
        return picture
    }

    /// Half of it, for one page of a pair, as the card has the two.
    static func half(of picture: CGRect, first: Bool) -> CGRect {
        let width = (picture.width - 2) / 2
        return CGRect(x: first ? picture.minX : picture.maxX - width, y: picture.minY, width: width, height: picture.height)
    }

    static func between(_ a: CGFloat, _ b: CGFloat, _ progress: CGFloat) -> CGFloat { a + (b - a) * progress }

    static func between(_ place: CGRect, _ card: CGRect, _ progress: CGFloat) -> CGRect {
        CGRect(x: between(place.minX, card.minX, progress), y: between(place.minY, card.minY, progress),
               width: between(place.width, card.width, progress), height: between(place.height, card.height, progress))
    }

    /// How much is seen of the empty place the page leaves. The page is still
    /// there, under the grid's ground, and has to be back by the time its
    /// card is reached, since Show All Tabs has it there. It comes over the
    /// last of the way, the grid all but whole by then: any sooner, the page
    /// was seen twice, once in the hand and once at its full size through
    /// the thin cards.
    static func empty(_ progress: CGFloat) -> CGFloat { 1 - pow(progress, 6) }

    /// A page off its place casts a shadow. In its place, and in its card, it
    /// lies flat.
    static func lifted(_ progress: CGFloat) -> CGFloat { min(1, 6 * progress, 6 * (1 - progress)) }

    /// The ring of the card picked, over the last half of the way: round a page
    /// that has only just let go of its place it is a frame, and nothing it
    /// has there.
    static func ring(_ progress: CGFloat) -> CGFloat { max(0, 2 * progress - 1) }

    /// Where a pair's pages stand in `area`, by their shares.
    static func panes(_ sizes: [Double], _ axis: TabSplit.Axis, in area: CGRect) -> [CGRect] {
        var at: CGFloat = 0
        return sizes.map { size in
            defer { at += CGFloat(size) }
            return axis == .horizontal
                ? CGRect(x: area.minX + area.width * at, y: area.minY, width: area.width * CGFloat(size), height: area.height)
                : CGRect(x: area.minX, y: area.minY + area.height * at, width: area.width, height: area.height * CGFloat(size))
        }
    }
}

/// A window's pinch: heard, asked about, and drawn.
@MainActor
final class PinchToTabs: ObservableObject {
    /// The pages on their way, and the card they belong to.
    struct Flight {
        struct Page: Identifiable {
            enum Drawing {
                /// The page's own layers (PageGhost): sharp, video and all,
                /// and there at once.
                case layers(PageGhost)
                /// A picture, or the tab's mark while there is none, as on
                /// its card.
                case picture(NSImage?)
            }
            let tab: Tab
            var id: Tab.ID { tab.id }
            var drawing: Drawing
            /// Where it is in the window as a page.
            let place: CGRect
            /// Where its picture is on the card.
            var card: CGRect
            /// The first of a pair, or the last; nil for a page by itself.
            var first: Bool?
            /// Between the two of a split of more, which its card doesn't
            /// picture: it goes along and fades.
            var extra = false
        }
        var pages: [Page]
        let picked: Tab.ID
        /// The card's place is known. Until the grid is laid out it isn't.
        var aimed = false
        /// Another tab than the one on screen, there now: what was carried
        /// is held over the page until it has drawn itself, and fades.
        var arrived = false
        var fades = false
    }

    /// The window's stage as ContentView has it: held, not watched.
    struct Stage {
        var insets = EdgeInsets()
        var corner: CGFloat = 0
        /// Rows of the window's own stand over the page on its card.
        var squareTop = false
    }

    @Published private(set) var flight: Flight?
    /// How far the page has come, which is how much is seen of the grid too:
    /// all of it whenever nothing is on its way.
    @Published private(set) var progress: CGFloat = 1
    var stage = Stage()

    private weak var browser: Browser?
    private(set) var pinch: TabsPinch?
    private var fingers = false
    /// The page being asked, until the next pinch: its answers can come
    /// after the fingers are gone.
    private weak var page: PageView?
    /// The pinch's beginning, handed back by the page and kept from WebKit.
    private var held: NSEvent?
    /// Waiting for a picture of a page whose layers were too many to copy.
    private var waiting = false
    /// Where the page on its way is going.
    private var bound: TabsPinch.Place = .page
    private var turn = 0
    /// The rest of the way, once the fingers are gone.
    private var glide: PinchGlide?
    /// Where the page was a moment ago, for the speed it is let go at.
    private var mark: (at: CGFloat, when: CFTimeInterval)?
    private var speed: CGFloat = 0
    private var putAway: AnyCancellable?

    init(browser: Browser) {
        self.browser = browser
        // Escape, a click outside, a card taken, the window left: the grid
        // goes, and nothing is carried to where it was.
        putAway = browser.tabSwitcher.$overview.dropFirst().sink { [weak self] up in
            MainActor.assumeIsolated { if !up { self?.dropped() } }
        }
    }

    // MARK: - the fingers

    /// Every pinch on its way in. The steps of one that is taken are heard
    /// here, whatever lies under the pointer by then: the grid is over the
    /// page as soon as it starts.
    static func listen() { _ = monitor }
    private static let monitor: Any? = NSEvent.addLocalMonitorForEvents(matching: .magnify) { event in
        MainActor.assumeIsolated { hears(event) } ? nil : event
    }

    private static func hears(_ event: NSEvent) -> Bool {
        guard let window = event.window, let browser = Browsers.all.first(where: { $0.window === window }) else { return false }
        // A pinch goes to the window with the keys, wherever the pointer is:
        // one over a floating video is the video's (Float.steer).
        if event.phase.contains(.began),
           NSWindow.windowNumber(at: window.convertPoint(toScreen: event.locationInWindow),
                                 belowWindowWithWindowNumber: 0) != window.windowNumber { return false }
        return browser.pinch.hears(event)
    }

    /// A step of a pinch over this window. True when it is no page's: of a
    /// page on its way, over the grid, or over a tab with no page in it.
    func hears(_ event: NSEvent) -> Bool {
        let height = browser?.window?.contentView?.bounds.height ?? 0
        return hears(event.phase, by: event.magnification,
                     at: CGPoint(x: event.locationInWindow.x, y: height - event.locationInWindow.y))
    }

    func hears(_ phase: NSEvent.Phase, by amount: CGFloat, at point: CGPoint) -> Bool {
        if phase.contains(.began) {
            start(nil)
            if let flight, !flight.arrived {
                // In the middle of its way: held there, and it goes on from
                // there with the fingers.
                turn += 1
                glide?.stop()
                pinch = TabsPinch(catching: progress, to: bound)
            } else if let browser, browser.tabSwitcher.overview {
                over = point
                pinch = TabsPinch(from: .grid)
            } else if let browser, let tab = browser.active, !tab.isWeb, browser.activeSplit == nil, free, area.contains(point) {
                // A new tab or one of Lun's own pages: nothing there takes a
                // pinch, and there is nobody to ask.
                pinch = TabsPinch(from: .page)
            }
            return pinch != nil
        }
        guard fingers, let pinch, page == nil || pinch.owner == .ours || pinch.owner == .over else { return false }
        step(phase, by: amount)
        return true
    }

    /// Where the fingers were as they came down on the grid.
    private var over = CGPoint.zero

    /// The window whose page is being asked.
    private static weak var asking: PinchToTabs?

    /// A step of a pinch on `page`, on its way there. True when it isn't to
    /// go to the page: the pinch is taken.
    static func keeps(_ event: NSEvent, on page: PageView) -> Bool {
        if event.phase.contains(.began) {
            page.endPinch()
            asking = PageView.answersPinches ? Browsers.all.first { $0.pinch.stands(page) }?.pinch : nil
            asking?.start(page)
            return false
        }
        guard let asking, asking.page === page, asking.fingers else { return false }
        return asking.step(event.phase, by: event.magnification)
    }

    /// What `page` handed back. True when it isn't to go on to WebKit.
    static func takes(_ event: NSEvent, from page: PageView) -> Bool {
        guard let asking, asking.page === page else { return false }
        return asking.handedBack(event.phase.contains(.began) ? event : nil)
    }

    private func start(_ page: PageView?) {
        self.page = page
        pinch = page == nil ? nil : TabsPinch(from: .page)
        held = nil
        waiting = false
        fingers = true
        mark = nil
        speed = 0
    }

    /// The front page, or one of the pair in front, at its own size and with
    /// nothing over it: a pinch on it can lead to the grid.
    private func stands(_ page: PageView) -> Bool {
        guard let browser, browser.window != nil, page.window === browser.window,
              page.allowsMagnification, page.magnification <= 1.001, free,
              let tab = browser.tabs.first(where: { $0.built === page }) else { return false }
        // WebKit's viewer zooms a PDF out with a pinch.
        return browser.visibleTabIDs.contains(tab.id) && !tab.showsPDF
    }

    /// Nothing else has the window.
    private var free: Bool {
        guard let browser else { return false }
        return !browser.isPopup && browser.peekTab == nil && browser.fillingTab == nil && !browser.welcoming
            && !browser.veiling && !browser.snapping && browser.boosting == nil && !browser.tabSwitcher.active
    }

    /// The fingers moved, or went. True when they were ours.
    @discardableResult
    private func step(_ phase: NSEvent.Phase, by amount: CGFloat) -> Bool {
        guard var pinch else { return false }
        let was = pinch
        if phase.contains(.changed) {
            pinch.move(by: amount)
            self.pinch = pinch
            switch pinch.owner {
            case .ours:
                if held != nil, pinch.origin == .page, pinch.turnsBack { giveUp() } else { follow(was) }
            case .asking:
                if pinch.turnsBack {
                    // Zoomed from here on, as ever.
                    toWebKit()
                } else if page == nil, pinch.sets {
                    take()
                }
            case .webkit, .over: break
            }
        } else if !phase.isDisjoint(with: [.ended, .cancelled]) {
            fingers = false
            held = nil
            if pinch.owner == .ours {
                self.pinch = nil
                letGo(of: pinch, to: phase.contains(.cancelled) ? pinch.origin : pinch.goal)
            }
        }
        return was.owner == .ours || was.owner == .over
    }

    /// The page handed a step back: the pinch's beginning, or a later one.
    private func handedBack(_ began: NSEvent?) -> Bool {
        guard let pinch else { return true }
        switch pinch.owner {
        case .webkit: return false
        case .ours, .over: return true
        case .asking:
            // Handed back with the fingers gone, there is nothing to do.
            guard fingers else { return true }
            if let began { held = began } else if held != nil, pinch.sets { take() }
            return true
        }
    }

    /// Ours from here.
    private func take() {
        guard let browser, let origin = pinch?.origin else { return }
        // Something came over the page since the fingers came down.
        guard origin == .grid ? browser.tabSwitcher.overview : free else { return }
        pinch?.take()
        page?.losesPinch()
        // The page took its time to answer, and the fingers are there already.
        if pinch?.armed == true { Touch.tap(.latch) }
        // Nothing travels: what the pinch does, it does as it is let go.
        if Motion.reduced { return }
        origin == .page ? raise() : lower()
    }

    /// The fingers moved with the page in them.
    private func follow(_ was: TabsPinch) {
        guard let pinch else { return }
        if pinch.armed != was.armed { Touch.tap(pinch.armed ? .latch : .unlatch) }
        guard flight != nil else { return }
        // The page sets off once its card is laid out, from where the
        // fingers are by then.
        if flight?.aimed == false {
            aim()
            if flight?.aimed == true { self.pinch?.take() }
            return
        }
        aim()
        put(pinch.progress)
        // Over a hundredth of a second and more: steps can come two at once.
        let now = CACurrentMediaTime()
        guard let mark else { return self.mark = (progress, now) }
        guard now - mark.when > 0.01 else { return }
        speed = (progress - mark.at) / (now - mark.when)
        self.mark = (progress, now)
    }

    /// Spread past where they began: the page is back in its place, and it is
    /// WebKit's pinch after all.
    private func giveUp() {
        browser?.tabSwitcher.cancel()
        waiting = false
        toWebKit()
    }

    private func toWebKit() {
        let asked = pinch?.owner == .asking
        pinch?.leave()
        // Its beginning, if the page has answered; or as it does.
        guard let held, let page else { return }
        self.held = nil
        if asked { page.losesPinch() }
        page.endPinch()
        page.pinchToWebKit(held)
    }

    private func letGo(of pinch: TabsPinch, to place: TabsPinch.Place) {
        if flight != nil {
            // The fingers were gone before the grid was laid out.
            if flight?.aimed == false {
                bound = place
                let turn = turn
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.turn == turn, self.flight != nil, !self.fingers else { return }
                    self.settle(at: place)
                }
            } else {
                settle(at: place)
            }
        } else if pinch.origin == .page, place == .grid {
            // Reduce Motion, or a page still being pictured: the grid, with
            // nothing carried to it.
            waiting = false
            browser?.showAllTabs()
            guard browser?.tabSwitcher.overview == true, let fade = Motion.dissolve else { return }
            put(0)
            DispatchQueue.main.async { withAnimation(fade) { self.progress = 1 } }
        } else if pinch.origin == .grid, place == .page {
            browser?.commitTabSwitch(picking: picked)
        }
        waiting = false
    }

    // MARK: - the page

    /// Where the page's card lies in the window, for a tab not on screen.
    private var area: CGRect {
        let size = browser?.window?.contentView?.bounds.size ?? .zero
        let room = stage.insets
        return CGRect(x: room.leading, y: room.top, width: max(1, size.width - room.leading - room.trailing),
                      height: max(1, size.height - room.top - room.bottom))
    }

    /// The card to go back to the page of: the one under the pointer, or the
    /// one picked.
    private var picked: Tab.ID? {
        browser.flatMap { $0.tabSwitcher.card(at: over) ?? $0.tabSwitcher.selectedID }
    }

    /// The pages on screen, off to their card.
    private func raise() {
        guard let browser else { return }
        let fronts = browser.tabs.filter { tab in
            browser.visibleTabIDs.contains(tab.id) && tab.built.map { $0.window != nil && $0.window === browser.window } == true
        }
        var drawn: [Tab.ID: Flight.Page.Drawing] = [:]
        var late: [(Tab, PageView)] = []
        for tab in fronts {
            guard let web = tab.built else { continue }
            if let ghost = web.layer.flatMap({ PageGhost.make(of: $0, drawn: web.bounds.size, laid: web.bounds.width) }) {
                drawn[tab.id] = .layers(ghost)
            } else {
                late.append((tab, web))
            }
        }
        guard late.isEmpty else {
            // Too many layers to copy without missing a frame. A picture
            // takes a few, and the page sets off when it is there.
            waiting = true
            let turn = turn
            for (tab, web) in late {
                web.takeSnapshot(with: nil) { [weak self] image, _ in
                    MainActor.assumeIsolated {
                        drawn[tab.id] = .picture(image)
                        guard let self, self.waiting, self.turn == turn, self.fingers, late.allSatisfy({ drawn[$0.0.id] != nil }) else { return }
                        self.waiting = false
                        self.lift(fronts, drawn)
                    }
                }
            }
            return
        }
        lift(fronts, drawn)
    }

    private func lift(_ fronts: [Tab], _ drawn: [Tab.ID: Flight.Page.Drawing]) {
        guard let browser, let window = browser.window, let height = window.contentView?.bounds.height else { return }
        let pair = browser.activeSplit
        guard let picked = pair?.left ?? browser.activeID else { return }
        browser.showAllTabs()
        guard browser.tabSwitcher.overview, browser.tabSwitcher.candidates.contains(picked) else {
            // No card for it.
            browser.tabSwitcher.cancel()
            pinch?.drop()
            return
        }
        let pages = fronts.compactMap { tab -> Flight.Page? in
            guard let web = tab.built, let drawing = drawn[tab.id] else { return nil }
            let box = web.convert(web.bounds, to: nil)
            let place = CGRect(x: box.minX, y: height - box.maxY, width: box.width, height: box.height)
            return carried(tab, drawing, at: place, in: pair)
        }
        flight = Flight(pages: pages, picked: picked)
        browser.tabSwitcher.carriedID = picked
        turn += 1
        put(0)
        aim()
    }

    private func carried(_ tab: Tab, _ drawing: Flight.Page.Drawing, at place: CGRect, in pair: TabSplit?) -> Flight.Page {
        let first: Bool? = pair.flatMap { $0.left == tab.id ? true : $0.right == tab.id ? false : nil }
        // The middle of the window, until its card has a place.
        let middle = CGRect(x: place.midX - 80, y: place.midY - 50, width: 160, height: 100)
        return Flight.Page(tab: tab, drawing: drawing, place: place, card: middle, first: first, extra: pair != nil && first == nil)
    }

    /// The card picked, back to being the page.
    private func lower() {
        guard let browser, let picked, let tab = browser.tabs.first(where: { $0.id == picked }) else { return }
        let pair = browser.split(for: tab)
        var pages: [Flight.Page] = []
        if browser.visibleTabIDs.contains(picked) {
            // The page is still there, under the grid.
            guard let height = browser.window?.contentView?.bounds.height else { return }
            for tab in browser.tabs where browser.visibleTabIDs.contains(tab.id) {
                guard let web = tab.built, web.window != nil, web.window === browser.window else { continue }
                let box = web.convert(web.bounds, to: nil)
                let place = CGRect(x: box.minX, y: height - box.maxY, width: box.width, height: box.height)
                let ghost = web.layer.flatMap { PageGhost.make(of: $0, drawn: web.bounds.size, laid: web.bounds.width) }
                pages.append(carried(tab, ghost.map { .layers($0) } ?? .picture(browser.tabSwitcher.preview(for: tab)), at: place, in: pair))
            }
        } else if let pair {
            for (id, place) in zip(pair.tabs, PinchPath.panes(pair.sizes, pair.axis, in: area)) {
                guard let tab = browser.tabs.first(where: { $0.id == id }) else { continue }
                pages.append(carried(tab, .picture(browser.tabSwitcher.preview(for: tab)), at: place, in: pair))
            }
        } else {
            pages.append(carried(tab, .picture(browser.tabSwitcher.preview(for: tab)), at: area, in: nil))
        }
        flight = Flight(pages: pages, picked: picked)
        browser.tabSwitcher.carriedID = picked
        bound = .grid
        turn += 1
        put(1)
        aim()
        // The card's own picture is as small as the card. A larger one takes
        // over as it comes: the page's, or for a sleeping tab the one kept to
        // wake with. Nothing is woken for it.
        for page in pages {
            guard case .picture(_) = page.drawing, page.tab.isWeb, !page.tab.asleep || page.tab.hasKeptPicture else { continue }
            let address = page.tab.address
            page.tab.preview(width: page.place.width) { [weak self] image in
                guard let self, self.flight?.picked == picked, let image, page.tab.address == address,
                      let at = self.flight?.pages.firstIndex(where: { $0.id == page.id }) else { return }
                self.flight?.pages[at].drawing = .picture(image)
            }
        }
    }

    /// Where the card is now, once the grid has laid it out: it can have
    /// scrolled to it, and have been scrolled since.
    private func aim() {
        guard let flight, let switcher = browser?.tabSwitcher, let card = switcher.cardFrames[flight.picked] else { return }
        let picture = PinchPath.picture(on: card, in: switcher.panelFrame)
        let cards = flight.pages.map { page in page.first.map { PinchPath.half(of: picture, first: $0) } ?? picture }
        guard !flight.aimed || cards != flight.pages.map(\.card) else { return }
        var aimed = flight
        for at in cards.indices { aimed.pages[at].card = cards[at] }
        aimed.aimed = true
        still { self.flight = aimed }
    }

    private func still(_ change: () -> Void) {
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still, change)
    }

    private func put(_ at: CGFloat) { still { progress = min(1, max(0, at)) } }

    /// Let go of: the rest of the way by itself, at the speed the fingers had.
    /// A frame at a time here and not in SwiftUI, which goes on with its own
    /// motion under fingers that take hold of the page again.
    private func settle(at place: TabsPinch.Place) {
        aim()
        bound = place
        turn += 1
        let turn = turn
        let end: CGFloat = place == .grid ? 1 : 0
        let way = progress - end
        // Held still before they went, and there is no speed left. Nor is any
        // of it the other way: a page on its way back sets off back.
        let moving = mark.map { CACurrentMediaTime() - $0.when < 0.05 } == true && speed * way < 0
        let speed = moving ? speed : 0
        glide?.stop()
        guard abs(way) > 0.001, let view = browser?.window?.contentView else {
            put(end)
            return landed(place, turn)
        }
        glide = PinchGlide(on: view) { [weak self] time in
            guard let self, self.turn == turn else { return false }
            guard let left = Motion.left(of: way, speed: speed, after: time) else {
                self.aim()
                self.put(end)
                self.landed(place, turn)
                return false
            }
            self.aim()
            self.put(end + left)
            return true
        }
    }

    private func landed(_ place: TabsPinch.Place, _ turn: Int, tries: Int = 20) {
        guard self.turn == turn, let flight, let browser else { return }
        if place == .grid {
            // The card has to have its own picture before this one goes: a
            // quick pinch is there first.
            let bare = flight.pages.contains { page in
                if case .picture(nil) = page.drawing { return false }
                return !page.extra && browser.tabSwitcher.preview(for: page.tab) == nil
            }
            if bare, tries > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.landed(place, turn, tries: tries - 1) }
                return
            }
            return dropped()
        }
        guard !browser.visibleTabIDs.contains(flight.picked) else { return browser.tabSwitcher.cancel() }
        // Another tab: there is no page under this until it has come.
        still { self.flight?.arrived = true }
        browser.commitTabSwitch(picking: flight.picked)
        put(1)
        guard let fade = Motion.dissolve else { return dropped() }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.turn == turn else { return }
            withAnimation(fade, completionCriteria: .removed) {
                self.flight?.fades = true
            } completion: { [weak self] in
                guard let self, self.turn == turn else { return }
                self.dropped()
            }
        }
    }

    /// Nothing on its way any more, and nothing kept of it.
    private func dropped() {
        // Commit's own putting away of the grid, with the page still held
        // over the one that comes.
        if let flight, flight.arrived, !flight.fades, Motion.dissolve != nil { return }
        guard flight != nil || progress != 1 else { return }
        turn += 1
        glide?.stop()
        still {
            flight = nil
            browser?.tabSwitcher.carriedID = nil
            progress = 1
        }
        if fingers, pinch?.owner == .ours { pinch?.drop() }
    }
}

// MARK: - drawn

/// Round the tab switcher's overlay: the empty place under it, and the pages
/// on their way over it.
struct PinchedGrid: ViewModifier {
    @ObservedObject var pinch: PinchToTabs
    let stage: PinchToTabs.Stage

    func body(content: Content) -> some View {
        let _ = (pinch.stage = stage)
        let flight = pinch.flight
        // Held in its place while it fades over the page that has come.
        let progress = flight?.arrived == true ? 0 : pinch.progress
        ZStack {
            if let flight, !flight.arrived {
                PinchFlight(pages: flight.pages, stage: stage, progress: progress, under: true)
            }
            content.opacity(pinch.progress)
            if let flight {
                PinchFlight(pages: flight.pages, stage: stage, progress: progress)
                    .opacity(flight.fades ? 0 : 1)
            }
        }
        .onAppear { PinchToTabs.listen() }
    }
}

/// The pages between their place and their card, or with `under` the places
/// they left.
private struct PinchFlight: View {
    let pages: [PinchToTabs.Flight.Page]
    let stage: PinchToTabs.Stage
    let progress: CGFloat
    var under = false

    var body: some View {
        GeometryReader { geometry in
            // The frames are the window's; this may not start at its corner.
            let corner = geometry.frame(in: .global).origin
            ForEach(pages) { page in
                let at = under ? page.place : PinchPath.between(page.place, page.card, progress)
                Group {
                    if under {
                        shape(0).fill(Palette.ground).opacity(PinchPath.empty(progress))
                    } else {
                        moving(page, at: at)
                    }
                }
                .frame(width: at.width, height: at.height)
                .position(x: at.midX - corner.x, y: at.midY - corner.y)
            }
            if !under, let ring {
                shape(progress).strokeBorder(Palette.ink, lineWidth: 2)
                    .frame(width: ring.width, height: ring.height)
                    .position(x: ring.midX - corner.x, y: ring.midY - corner.y)
                    .opacity(PinchPath.ring(progress))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The ring the card has, being the one picked: one round both of a pair.
    private var ring: CGRect? {
        let pages = pages.filter { !$0.extra }.map { PinchPath.between($0.place, $0.card, progress) }
        return pages.first.map { pages.dropFirst().reduce($0) { $0.union($1) } }
    }

    /// The page's corners, turning into its card's. Where the two of a pair
    /// meet on the card, there are none.
    private func shape(_ progress: CGFloat, of page: PinchToTabs.Flight.Page? = nil) -> UnevenRoundedRectangle {
        func corner(top: Bool, met: Bool) -> CGFloat {
            PinchPath.between(top && stage.squareTop ? 0 : stage.corner, met ? 0 : PinchPath.corner, progress)
        }
        let last = page?.first == false, first = page?.first == true
        return UnevenRoundedRectangle(topLeadingRadius: corner(top: true, met: last), bottomLeadingRadius: corner(top: false, met: last),
                                      bottomTrailingRadius: corner(top: false, met: first), topTrailingRadius: corner(top: true, met: first),
                                      style: .continuous)
    }

    private func moving(_ page: PinchToTabs.Flight.Page, at: CGRect) -> some View {
        let shape = shape(progress, of: page)
        // Filling its frame and cut to it from the middle, as the card has it.
        let scale = max(at.width / max(1, page.place.width), at.height / max(1, page.place.height))
        return ZStack {
            Color.clear
                .elevated(.overlay, in: shape, fill: Palette.ground)
                .opacity(PinchPath.lifted(progress))
            Group {
                switch page.drawing {
                case .layers(let ghost):
                    PinchedLayers(ghost: ghost)
                        .frame(width: page.place.width, height: page.place.height)
                        .scaleEffect(scale)
                        .frame(width: at.width, height: at.height)
                        .background(Palette.ground)
                case .picture(let image?):
                    Image(nsImage: image).resizable().scaledToFill()
                        .frame(width: at.width, height: at.height)
                case .picture(nil):
                    Palette.hover
                        .overlay {
                            Mark(icon: Shared.prefs.glyph == .icons ? page.tab.icon : nil, letter: page.tab.monogram,
                                 size: 26, globe: Shared.prefs.glyph == .icons)
                        }
                }
            }
            .clipShape(shape)
        }
        .opacity(page.extra ? 1 - progress : 1)
    }
}

private struct PinchedLayers: NSViewRepresentable {
    let ghost: PageGhost
    func makeNSView(context: Context) -> PageGhost { ghost }
    func updateNSView(_ view: PageGhost, context: Context) {}
}

/// Frames, for as long as `step` wants another. It is told the time since just
/// before the first one, not since the call: a frame that comes late then
/// doesn't jump, and none stands still.
@MainActor
private final class PinchGlide: NSObject {
    private let step: (TimeInterval) -> Bool
    private var began: CFTimeInterval?
    private var stepped = CACurrentMediaTime()
    private var link: CADisplayLink?
    /// Steps it on when no frame comes: a window that isn't drawn gets none.
    private var watch: Timer?

    init(on view: NSView, step: @escaping (TimeInterval) -> Bool) {
        self.step = step
        super.init()
        let link = view.displayLink(target: self, selector: #selector(frame))
        // Left to choose, the system can step it at 60 on a 120 Hz screen.
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
        let watch = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, CACurrentMediaTime() - self.stepped > 0.05 else { return }
                self.go(at: CACurrentMediaTime())
            }
        }
        // Where the page is goes by the clock, not by how many steps it took.
        watch.tolerance = 0.002
        RunLoop.main.add(watch, forMode: .common)
        self.watch = watch
    }

    func stop() {
        link?.invalidate()
        link = nil
        watch?.invalidate()
        watch = nil
    }

    @objc private func frame(_ link: CADisplayLink) { go(at: link.timestamp, after: link.targetTimestamp - link.timestamp) }

    private func go(at now: CFTimeInterval, after frame: CFTimeInterval = 1.0 / 60) {
        guard link != nil else { return }
        stepped = CACurrentMediaTime()
        let began = began ?? now - frame
        self.began = began
        if !step(max(0, now - began)) { stop() }
    }
}

// MARK: - WebKit's side

extension PageView {
    private static let pinchBack = NSSelectorFromString("_gestureEventWasNotHandledByWebCore:")

    /// Whether this WebKit says what a page did with a pinch. Without that no
    /// pinch is taken.
    static let answersPinches = WKWebView.instancesRespond(to: pinchBack)

    /// WebKit's word that the page left a step of a pinch alone, and where
    /// its own zoom starts. For a pinch it was told the beginning of, WebKit
    /// asks no more, and none of the rest comes here.
    @objc(_gestureEventWasNotHandledByWebCore:)
    func pinchHandedBack(_ event: NSEvent) {
        if let step = event as? PinchStep, step.closes { return PageView.pinched.remove(self) }
        if PinchToTabs.takes(event, from: self) { return }
        if event.phase.contains(.began) { PageView.pinched.add(self) }
        pinchToWebKit(event)
    }

    /// On to WebKit, for its own zoom.
    func pinchToWebKit(_ event: NSEvent) {
        guard PageView.answersPinches, let method = class_getMethodImplementation(WKWebView.self, PageView.pinchBack) else { return }
        typealias Take = @convention(c) (AnyObject, Selector, NSEvent) -> Void
        unsafeBitCast(method, to: Take.self)(self, PageView.pinchBack, event)
    }

    /// Pages that lost a pinch in the middle of it, and don't know that it is
    /// over. WebKit takes the next pinch in such a view for more of that one,
    /// whatever page is there by then: the wheel events it makes of it can't
    /// be prevented, and a map that zooms with those would lose its pinch.
    private static let pinched = NSHashTable<PageView>.weakObjects()
    private static var telling: DispatchWorkItem?

    /// The pinch isn't the page's any more. It is told as soon as this is
    /// done: a step sent from inside pinchHandedBack goes out twice, and
    /// WebKit ends the page's process for the second answer (WebPageProxy's
    /// gestureEventHandlingCompleted, WebKit 21624).
    func losesPinch() {
        PageView.pinched.add(self)
        let tell = DispatchWorkItem { [weak self] in self?.endPinch() }
        PageView.telling = tell
        DispatchQueue.main.async(execute: tell)
    }

    /// Tells it now, if it has lost one and not been told. Not from inside
    /// pinchHandedBack.
    func endPinch() {
        PageView.telling?.cancel()
        PageView.telling = nil
        guard PageView.pinched.contains(self) else { return }
        let middle = convert(CGPoint(x: bounds.midX, y: bounds.midY), to: nil)
        super.magnify(with: PinchStep.make(.ended, at: middle, in: window, closes: true))
    }
}

/// One step of a pinch, as a trackpad would send it: the end a page is told
/// (PageView.endPinch), and all of one for the bench and the tests, which have
/// no fingers.
final class PinchStep: NSEvent {
    private var part: NSEvent.Phase = []
    private var by: CGFloat = 0
    private var spot = NSPoint.zero
    private weak var host: NSWindow?
    private let when = ProcessInfo.processInfo.systemUptime
    /// Tells a page that the pinch it lost is over.
    private(set) var closes = false

    /// `by` above nought apart, as NSEvent has it; `spot` in `window`.
    static func make(_ part: NSEvent.Phase, by: CGFloat = 0, at spot: NSPoint, in window: NSWindow?, closes: Bool = false) -> PinchStep {
        let step = PinchStep()
        step.closes = closes
        step.part = part
        step.by = by
        step.spot = spot
        step.host = window
        return step
    }

    override var type: NSEvent.EventType { .magnify }
    override var phase: NSEvent.Phase { part }
    override var magnification: CGFloat { by }
    override var window: NSWindow? { host }
    override var windowNumber: Int { host?.windowNumber ?? 0 }
    override var locationInWindow: NSPoint { spot }
    override var modifierFlags: NSEvent.ModifierFlags { [] }
    override var timestamp: TimeInterval { when }
}
