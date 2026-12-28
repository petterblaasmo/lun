import AppKit
import SwiftUI

/// The card a tab off its row is carried as: the row itself, as near as it
/// reads, held where the hand took it. Worked out apart from the panel that
/// draws it, so the tests can hold it. On the screen, y going up.
struct LiftCard: Equatable {
    /// Narrower, an icon's tile or a tab in a full row, no title is left to
    /// read; wider, it hides the page it would be let go on.
    static let widths: ClosedRange<CGFloat> = 140...240

    let size: CGSize
    /// Where the hand has it, from its top left corner, y going down.
    let hold: CGPoint

    /// `row`: where its row is drawn. `taken`: where the hand took it. With
    /// no row to go by, the card it always was.
    init(row: CGRect?, taken: CGPoint) {
        guard let row, row.width > 0, row.height > 0 else {
            size = CGSize(width: 180, height: 30)
            hold = CGPoint(x: 30, y: 15)
            return
        }
        size = CGSize(width: min(max(row.width, LiftCard.widths.lowerBound), LiftCard.widths.upperBound), height: row.height)
        // On a row wider than its card, as far along the card as it was
        // along the row; on a narrower one, the same way in from its start,
        // where the icon is.
        let along = (taken.x - row.minX) * min(1, size.width / row.width)
        hold = CGPoint(x: min(max(along, 0), size.width), y: min(max(row.maxY - taken.y, 0), size.height))
    }

    /// Its place with the hand at `point`.
    func frame(at point: CGPoint) -> CGRect {
        CGRect(x: point.x - hold.x, y: point.y + hold.y - size.height, width: size.width, height: size.height)
    }
}

/// A tab carried off its row. The row can't follow the hand there: it is
/// drawn inside the tabs' own run and window, and a drag that left them
/// showed nothing until it was let go (see Browser.dragOut). This is a small
/// window of its own that goes with the pointer instead, the tab's icon and
/// title on a card like its row (LiftCard), picked up as it comes off it.
/// Let go where nothing takes it, it goes back to the row's place; taken by
/// another window, or a split, it fades as that comes.
///
/// It lies over every window, so it never outlives the hand: a carry whose
/// end is never heard, or whose window closes, puts it down (watch).
@MainActor
final class TabLift {
    static let shared = TabLift()

    enum Doing { case nothing, carried, home, fading }

    /// The card in the hand.
    private var panel: Panel?
    private var card: LiftCard?
    /// The one let go of, on its way home or fading: a panel of its own, so
    /// that another tab picked up meanwhile is carried by a new one.
    private var flight: Flight?
    private var watching: Timer?
    /// The button was up when last looked at (watch).
    private var released = false
    private var closing: NSObjectProtocol?

    private struct Flight {
        let id = UUID()
        let panel: Panel
        var doing: Doing
        /// Where it goes, on the screen.
        var to: CGRect?
        /// Its row takes over again: called once, whatever comes of it.
        var landed: (() -> Void)?
    }

    private init() {}

    /// Under way, for the tests.
    var carrying: Bool { panel?.model.tab != nil }
    /// Which tab it shows, for the tests.
    var shown: Tab.ID? { panel?.model.tab?.id }
    /// What it draws, for the tests: in the hand, or let go of.
    var content: NSView? { (carrying ? panel : flight?.panel ?? panel)?.contentView }
    /// What it is doing, for the tests.
    var doing: Doing { carrying ? .carried : flight?.doing ?? .nothing }
    /// The card on the screen, its shadow left out, for the tests.
    var frame: CGRect? { (carrying ? panel : flight?.panel)?.card }
    /// Where it is going, let go of, for the tests.
    var going: CGRect? { flight?.to }
    /// Whether the button that carries it is still down. A test's hand
    /// presses no button, so it stands in for it here.
    var pressed: () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 }

    /// Goes with the hand at `point`. `from`: the card, asked for once, as
    /// it comes off its row. `across`: off the row across the top.
    func carry(_ tab: Tab, browser: Browser, at point: NSPoint, across: Bool, from: () -> LiftCard) {
        if panel?.model.tab?.id != tab.id {
            put(flying: true)
            pick(tab, browser: browser, as: from(), look: Look(in: browser, across: across))
        }
        guard let panel, let card else { return }
        // Carried onto the page, it gives the front back (TabDrag), and its
        // row's title is no longer the one in front's.
        let front = browser.activeID == tab.id
        if panel.model.front != front { panel.model.front = front }
        panel.place(card.frame(at: point))
        if !panel.isVisible { panel.orderFront(nil) }
    }

    /// Back on its row, or that row gone: it is simply not there any more.
    /// `flying`: nor is one let go of a moment ago, on its way back.
    func put(flying: Bool = false) {
        if flying { land(at: nil) }
        guard carrying else { return }
        unwatch()
        panel?.orderOut(nil)
        panel?.model.tab = nil
    }

    /// Let go, and taken elsewhere: it fades as what took it comes.
    func leave() {
        guard carrying else { return }
        fly(.fading, landed: nil)
        fade()
    }

    /// Let go where nothing took it, or called off: back to `place`, its
    /// row's on the screen, by the hand's way. `landed` is called once, when
    /// the row is to be seen again. Its place out of sight, or with Reduce
    /// Motion on, it fades where it is and the row shows at once.
    func goHome(_ place: (Tab) -> CGRect?, landed: @escaping () -> Void) {
        guard carrying, let tab = panel?.model.tab else { return landed() }
        guard let place = place(tab), Motion.duration(.glide) > 0 else {
            leave()
            return landed()
        }
        fly(.home, to: place, landed: landed)
        guard let flight else { return }
        let panel = flight.panel
        panel.widen(to: place.size)
        Motion.run(.glide) { panel.animator().setFrame(panel.frame(for: place), display: true) }
        withAnimation(Motion.glide) {
            panel.model.up = false
            panel.model.size = place.size
        }
        // Timed here, not by the animation's end: that never comes for a
        // window whose app is hidden meanwhile, and the row would stay away.
        DispatchQueue.main.asyncAfter(deadline: .now() + Motion.duration(.glide)) { [weak self] in
            self?.land(at: flight.id)
        }
    }

    // MARK: - picked up

    private func pick(_ tab: Tab, browser: Browser, as card: LiftCard, look: Look) {
        self.card = card
        let panel = panel ?? Panel()
        self.panel = panel
        panel.appearance = browser.window?.appearance
        let model = panel.model
        model.tab = tab
        model.look = look
        model.size = card.size
        model.hold = UnitPoint(x: card.hold.x / card.size.width, y: card.hold.y / card.size.height)
        model.up = false
        // A turn later, for it to be seen flat on its row first.
        DispatchQueue.main.async { withAnimation(Motion.quick) { model.up = true } }
        watch(browser)
    }

    /// While it is in the hand: its window closing takes it away; and the
    /// button found up with no end heard (looked at twice, so the end has
    /// had its turn) ends the carry as CarryGuard does at the next press.
    private func watch(_ browser: Browser) {
        unwatch()
        if let window = browser.window {
            closing = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.put(flying: true) }
            }
        }
        guard pressed() else { return }
        released = false
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let before = self.released
                self.released = !self.pressed()
                guard before, self.released else { return }
                CarryGuard.endAll()
                self.put()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        watching = timer
    }

    private func unwatch() {
        watching?.invalidate()
        watching = nil
        if let closing { NotificationCenter.default.removeObserver(closing) }
        closing = nil
    }

    // MARK: - let go

    /// The card in the hand let go of: from here on it is this flight's.
    private func fly(_ doing: Doing, to place: CGRect? = nil, landed: (() -> Void)?) {
        guard carrying, let panel else { return }
        land(at: nil)
        unwatch()
        self.panel = nil
        flight = Flight(panel: panel, doing: doing, to: place, landed: landed)
    }

    /// Home: the row is there again, under the card fading off it. Any
    /// flight (nil), cut short: its card gone at once.
    private func land(at id: UUID?) {
        guard let flight, id == nil || flight.id == id else { return }
        self.flight?.landed = nil
        flight.landed?()
        if id == nil {
            flight.panel.orderOut(nil)
            self.flight = nil
        } else {
            if let place = flight.to { flight.panel.setFrame(flight.panel.frame(for: place), display: true) }
            fade()
        }
    }

    private func fade() {
        guard let flight else { return }
        self.flight?.doing = .fading
        Motion.run(.reveal) { flight.panel.animator().alphaValue = 0 }
        DispatchQueue.main.asyncAfter(deadline: .now() + Motion.duration(.reveal)) { [weak self] in
            flight.panel.orderOut(nil)
            if self?.flight?.id == flight.id { self?.flight = nil }
        }
    }

    // MARK: - drawn

    /// The row's own measures, so that the card is seen to be the row.
    fileprivate struct Look {
        var icons = true
        var mark: CGFloat = Metrics.tabMark
        var lead: CGFloat = Metrics.tabLead
        var gap: CGFloat = Metrics.tabSpacing
        var title: CGFloat = 13

        init() {}

        @MainActor init(in browser: Browser, across: Bool) {
            icons = browser.prefs.glyph == .icons
            guard !across else { return }
            mark = browser.prefs.roomyTabs ? 18 : 16
            lead = browser.layout.iconColumn ? (Metrics.iconTile - mark) / 2 : 10
            gap = 8
            title = browser.prefs.sideTitle
        }
    }

    fileprivate final class Model: ObservableObject {
        @Published var tab: Tab?
        @Published var size = CGSize.zero
        /// Picked up: a little larger, and its shadow under it.
        @Published var up = false
        /// The tab in front, its title heavier.
        @Published var front = false
        var look = Look()
        /// The hand on the card, which it grows from.
        var hold = UnitPoint.center
    }

    /// The card, with room round it for its shadow and what it grows by.
    private final class Panel: NSPanel {
        static let margin: CGFloat = 32
        let model = Model()

        init() {
            super.init(contentRect: NSRect(x: 0, y: 0, width: 1, height: 1),
                       styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
            becomesKeyOnlyIfNeeded = true
            hidesOnDeactivate = false
            ignoresMouseEvents = true
            isOpaque = false
            backgroundColor = .clear
            hasShadow = false
            isReleasedWhenClosed = false
            animationBehavior = .none
            level = .floating
            collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle, .transient]
            let host = NSHostingView(rootView: Lifted(model: model).padding(Panel.margin)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading))
            host.sizingOptions = []
            contentView = host
        }

        /// The card's own frame, its top left corner a margin in.
        var card: CGRect {
            CGRect(x: frame.minX + Panel.margin, y: frame.maxY - Panel.margin - model.size.height,
                   width: model.size.width, height: model.size.height)
        }

        /// The panel's frame for the card at `card`, no smaller than it is.
        func frame(for card: CGRect) -> CGRect {
            let size = CGSize(width: max(frame.width, card.width + 2 * Panel.margin),
                              height: max(frame.height, card.height + 2 * Panel.margin))
            return CGRect(x: card.minX - Panel.margin, y: card.maxY + Panel.margin - size.height, width: size.width, height: size.height)
        }

        func place(_ card: CGRect) {
            let size = CGSize(width: card.width + 2 * Panel.margin, height: card.height + 2 * Panel.margin)
            let origin = CGPoint(x: card.minX - Panel.margin, y: card.maxY + Panel.margin - size.height)
            if frame.size == size { setFrameOrigin(origin) } else { setFrame(CGRect(origin: origin, size: size), display: true) }
        }

        /// Room for a card of `size` before it grows to that, where it is.
        func widen(to size: CGSize) {
            let now = card
            let wanted = frame(for: CGRect(x: now.minX, y: now.maxY - size.height, width: size.width, height: size.height))
            if wanted.size != frame.size { setFrame(wanted, display: true) }
        }

        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }
}

private struct Lifted: View {
    /// How much larger it is in the hand than in its row.
    static let lift: CGFloat = 1.03

    @ObservedObject var model: TabLift.Model

    var body: some View {
        if let tab = model.tab {
            Face(tab: tab, look: model.look, front: model.front, size: model.size)
                .carriedShadow(model.up)
                .scaleEffect(model.up ? Lifted.lift : 1, anchor: model.hold)
        }
    }

    private struct Face: View {
        @ObservedObject var tab: Tab
        let look: TabLift.Look
        let front: Bool
        let size: CGSize

        var body: some View {
            HStack(spacing: look.gap) {
                if !tab.isBlank || look.icons {
                    Mark(icon: look.icons ? tab.icon : nil, letter: tab.monogram, size: look.mark, globe: look.icons)
                }
                FadingLine(text: tab.label)
                    .font(.system(size: look.title, weight: front ? .medium : .regular))
                    .foregroundStyle(Palette.ink)
            }
            .padding(.horizontal, look.lead)
            .frame(width: size.width, height: size.height, alignment: .leading)
            .background(Palette.ground)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Palette.hairline, lineWidth: 1)
            }
        }
    }
}
