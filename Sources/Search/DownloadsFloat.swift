import AppKit
import Combine
import SwiftUI

// Downloads by its button (Settings › Downloads › Open Downloads): the
// side panel's card, as wide as the panel is and as tall as what it lists,
// up to half the window's height, floating beside the button instead of
// taking room from the page.
// Its own small window, as the site card's is (SiteCard.swift): it never
// takes the keys, so the page keeps them, and a click on the card is only a
// click. It grows in from the button's corner and shrinks back into it,
// fading; at once with Reduce Motion. It goes with a click anywhere else,
// Escape, the button again, or Search going to the back.
@MainActor
enum DownloadsFloat {
    private static var panel: Panel?
    private static var presence: Presence?
    /// One on its way out, still fading: taken away at once if another
    /// comes in meanwhile.
    private static var leaving: Panel?
    private static weak var owner: Browser?
    private static weak var anchor: NSView?
    private static var edge: Edge = .bottom
    private static var watches: [Any] = []
    /// The list changing while the card is in: it grows or shrinks to it.
    private static var listening: [AnyCancellable] = []
    private static var monitor: Any?

    /// Beside `button`, in `browser`'s window. `edge`: the side of the button
    /// it stands on — under a button in the row, beside one in the column.
    static func show(_ browser: Browser, from button: NSView, edge: Edge) {
        guard let window = button.window else { return }
        if let shown = owner, shown !== browser { shown.downloadsHanging = false }
        hide()
        owner = browser
        anchor = button
        self.edge = edge

        let presence = Presence()
        let host = FirstClick(rootView: content(browser, edge: edge, presence: presence))
        let panel = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                          backing: .buffered, defer: false)
        panel.contentView = host
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // The card's own shadow, drawn inside the window's margin, grows
        // and fades with it; the window's would be worked out once, at the
        // card's smallest.
        panel.hasShadow = false
        panel.becomesKeyOnlyIfNeeded = true
        // The window's frame is moved by place() alone, once, animated:
        // the hosting view must not also resize it to the card's ideal size
        // as the list changes, which made the two fight.
        host.sizingOptions = []
        panel.hidesOnDeactivate = true
        panel.appearance = window.appearance
        self.panel = panel
        self.presence = presence
        place()
        window.addChildWindow(panel, ordered: .above)
        // A download coming in or the list cleared: the card's height
        // follows. Published before the change, so measured after it.
        let relayout: (Any) -> Void = { _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { if self.presence === presence { place(animated: true) } } }
        }
        listening = [browser.loot.$kept.dropFirst().sink(receiveValue: relayout),
                     browser.fetches.$entries.dropFirst().sink(receiveValue: relayout)]
        // In, from the next frame: the first one draws it as it starts.
        DispatchQueue.main.async {
            guard self.presence === presence else { return }
            withAnimation(Motion.settle) { presence.shown = true }
        }

        let center = NotificationCenter.default
        watches = [
            center.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { _ in
                MainActor.assumeIsolated { place() }
            },
            center.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
                MainActor.assumeIsolated { owner?.downloadsHanging = false }
            },
            center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { owner?.downloadsHanging = false }
            },
        ]
        // A click anywhere but the card and its own button, or Escape. The
        // button is left to itself: it closes the card by toggling, and
        // closing here first would only have it open again.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { event in
            guard let panel = DownloadsFloat.panel else { return event }
            if event.type == .keyDown {
                guard event.keyCode == 53 else { return event }
                owner?.downloadsHanging = false
                return nil
            }
            if event.window === panel { return event }
            if let anchor, event.window === anchor.window,
               anchor.convert(anchor.bounds, to: nil).contains(event.locationInWindow) { return event }
            owner?.downloadsHanging = false
            return event
        }
    }

    /// Away: shrinking back into the button as it fades, or at once —
    /// another card coming in, a window closing, Reduce Motion.
    static func hide(animated: Bool = false) {
        watches.forEach(NotificationCenter.default.removeObserver)
        watches = []
        listening = []
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if let leaving { take(leaving) }
        leaving = nil
        if let panel {
            if animated, let presence, let out = Motion.quick {
                // Clicks go through it while it fades: it is already gone.
                panel.ignoresMouseEvents = true
                leaving = panel
                withAnimation(out) { presence.shown = false }
                // As long as the fade it waits for, whatever that is set to.
                DispatchQueue.main.asyncAfter(deadline: .now() + Motion.duration(.quick)) {
                    guard leaving === panel else { return }
                    take(panel)
                    leaving = nil
                }
            } else {
                take(panel)
            }
        }
        panel = nil
        presence = nil
        owner = nil
    }

    private static func take(_ panel: Panel) {
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    /// Only the one shown for `browser`: another window's card stays.
    static func hide(for browser: Browser, animated: Bool = false) {
        guard owner === browser else { return }
        hide(animated: animated)
    }

    /// The card's corner nearest the button, which it grows from.
    static func corner(_ edge: Edge) -> UnitPoint {
        switch edge {
        case .bottom: return .topTrailing
        case .trailing: return .bottomLeading
        case .leading: return .bottomTrailing
        case .top: return .bottomLeading
        }
    }

    /// Room around the card, inside its window, for its shadow and for it
    /// to grow into. Toward the button only the gap between them, so the
    /// window, margin and all, reaches the button's edge and never lies over
    /// it to take the click meant for it. None there cut the card's shadow
    /// and edge off flat on that side: its left, beside the column.
    static let margin: CGFloat = 24

    /// What the card keeps from its button, which is also the window's margin
    /// on that side: the card's shadow (radius 9, which reaches about 17 points) fades out inside it.
    /// At the column's 8 points it was cut off flat at the window's edge.
    static let nearGap: CGFloat = 18

    static func insets(_ edge: Edge) -> EdgeInsets {
        let near = nearGap
        return EdgeInsets(top: edge == .bottom ? near : margin, leading: edge == .trailing ? near : margin,
                          bottom: edge == .top ? near : margin, trailing: edge == .leading ? near : margin)
    }

    /// Beside the button, as wide as the side panel and as tall as what it
    /// lists, up to half the window's height: under a button in the row,
    /// its right edge with the button's; beside one at the column's foot,
    /// level with its bottom, on the side away from the column's edge; over
    /// the Library's, its left edge with the button's, clear of the spaces
    /// in the same row. Kept
    /// inside the window and its screen, and never over the button: short
    /// of room on the button's side, it is smaller rather than pushed back
    /// onto it.
    private static func place(animated: Bool = false) {
        guard let panel, let anchor, let window = anchor.window, let owner else { return }
        let gap = Metrics.cardGap
        let button = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        var room = window.convertToScreen(window.contentLayoutRect).insetBy(dx: gap, dy: gap)
        if let screen = window.screen?.visibleFrame { room = room.intersection(screen) }
        let windowHeight = window.contentLayoutRect.height
        let widest = layout(edge: edge, button: button, room: room, width: owner.prefs.sidePanelWidth,
                            windowHeight: windowHeight)
        let spot = layout(edge: edge, button: button, room: room, width: owner.prefs.sidePanelWidth,
                          windowHeight: windowHeight, content: height(of: owner, width: widest.card.width))
        move(panel, to: spot.window, animated: animated)
    }

    /// One animation of the window's frame, by Core Animation, while the
    /// card inside only follows the window's size: its content has no
    /// animation of its own to compete with it (a height animated by
    /// SwiftUI and a frame set every pass together was the jank).
    static func move(_ panel: NSWindow, to frame: NSRect, animated: Bool) {
        guard animated, !Motion.reduced, panel.isVisible, panel.frame != frame else {
            panel.setFrame(frame, display: true)
            return
        }
        // Its own group and time, tuned for a window's frame (idea 897).
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.resize
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().setFrame(frame, display: true)
        }
    }

    /// How tall the card would be to show all it lists, at `width`.
    static func height(of browser: Browser, width: CGFloat) -> CGFloat {
        let measure = NSHostingView(rootView: card(browser)
            .frame(width: width)
            .fixedSize(horizontal: false, vertical: true))
        return measure.fittingSize.height
    }

    /// Where the card goes, and its window with the margin around it, in
    /// screen points. Apart from the window so the rule — never over the
    /// button — can be checked for every edge and every squeeze. `content`:
    /// how tall the card would be to show everything (nil: as tall as it
    /// may be).
    static func layout(edge: Edge, button: NSRect, room: NSRect, width asked: CGFloat,
                       windowHeight: CGFloat, content: CGFloat? = nil) -> (card: NSRect, window: NSRect) {
        let gap = nearGap
        let least: CGFloat = 120
        var width = min(asked, max(240, room.width))
        // As tall as what it lists, up to half the window; at most, enough
        // for its title, two downloads and its foot in a short window.
        let most = max(170, windowHeight / 2)
        var height = min(content.map { min($0.rounded(.up), most) } ?? most, room.height)
        var card = NSRect.zero
        switch edge {
        case .bottom:
            height = max(least, min(height, button.minY - gap - room.minY))
            card = NSRect(x: button.maxX - width, y: button.minY - gap - height, width: width, height: height)
            card.origin.x = max(min(card.minX, room.maxX - width), room.minX)
        case .top:
            height = max(least, min(height, room.maxY - button.maxY - gap))
            // Over the button at the column's leading end, the Library's:
            // out from it, over the page.
            card = NSRect(x: button.minX, y: button.maxY + gap, width: width, height: height)
            card.origin.x = max(min(card.minX, room.maxX - width), room.minX)
        case .trailing:
            width = max(least, min(width, room.maxX - button.maxX - gap))
            card = NSRect(x: button.maxX + gap, y: button.minY, width: width, height: height)
            card.origin.y = max(min(card.minY, room.maxY - height), room.minY)
        case .leading:
            width = max(least, min(width, button.minX - gap - room.minX))
            card = NSRect(x: button.minX - gap - width, y: button.minY, width: width, height: height)
            card.origin.y = max(min(card.minY, room.maxY - height), room.minY)
        }
        let edges = insets(edge)
        let window = NSRect(x: card.minX - edges.leading, y: card.minY - edges.bottom,
                            width: card.width + edges.leading + edges.trailing,
                            height: card.height + edges.top + edges.bottom)
        return (card, window)
    }

    /// What the card's window shows: the card, grown and faded by
    /// `presence`, inside the window's margin.
    static func content(_ browser: Browser, edge: Edge, presence: Presence) -> AnyView {
        AnyView(Arrival(presence: presence, edge: edge) { card(browser) })
    }

    /// The side panel's Downloads, as a card of the site card's kind: its
    /// corner and hairline edge (SiteCard.swift), on the column's own ground.
    static func card(_ browser: Browser) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.panel, style: .continuous)
        return DownloadsPanel(browser: browser, loot: browser.loot, compact: true, floating: true,
                              close: { browser.downloadsHanging = false })
            // As tall as the card, as the side panel's list is.
            .environment(\.asTab, true)
            .environment(\.asksSitesForIcons, !browser.isPrivate)
            .clipShape(shape)
            .background { Ground(browser: browser).clipShape(shape) }
            .overlay(shape.strokeBorder(Palette.rule, lineWidth: 0.5))
    }

    /// What the column is drawn on, the space's colour and all (Side.swift):
    /// the card comes out of the column's button and wears what it wears.
    /// The plain raised grey read as another app's beside a coloured column.
    /// Its own window is outside the browser's, so the wash's strength is
    /// handed down here as the window hands it to its own views (App.swift).
    private struct Ground: View {
        @ObservedObject var browser: Browser

        var body: some View {
            ZStack {
                if browser.glassy {
                    // The glass wears the colour itself, as the column's
                    // folded out over the page does.
                    GlassGround(browser, frosted: true)
                } else {
                    browser.asCards ? Palette.frame : Palette.ground
                    SpaceWash(browser)
                }
            }
            .environment(\.washStrength, browser.washStrength)
        }
    }

    /// Whether the card is in, for it to grow and fade by.
    @MainActor
    final class Presence: ObservableObject {
        @Published var shown = false
    }

    /// The card, grown from its corner by the button and faded in, inside
    /// the window's margin.
    private struct Arrival<Card: View>: View {
        @ObservedObject var presence: Presence
        let edge: Edge
        @ViewBuilder let card: () -> Card

        var body: some View {
            card()
                // Its own, not an elevation: the window is 24 points larger
                // than the card (margin), less than .float's shadow needs.
                .shadow(color: .black.opacity(0.12), radius: 9, y: 3)
                .scaleEffect(presence.shown ? 1 : 0.9, anchor: DownloadsFloat.corner(edge))
                .opacity(presence.shown ? 1 : 0)
                .padding(DownloadsFloat.insets(edge))
        }
    }

    /// The card's window while it is in, for the bench (Tests/downloads_hover.py).
    static var shown: NSWindow? { panel }

    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    /// Takes the first click though its window never becomes key, and tells
    /// the card's browser the pointer came onto it or left (DownloadsHover):
    /// the window's margin too, which reaches the button, so the way across
    /// from the button never leaves both.
    private final class FirstClick: NSHostingView<AnyView> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.filter { $0.owner === self && $0.userInfo?["card"] != nil }.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                                           owner: self, userInfo: ["card": true]))
        }

        override func mouseEntered(with event: NSEvent) {
            super.mouseEntered(with: event)
            DownloadsFloat.owner?.downloadsHover.cardEntered()
        }

        override func mouseExited(with event: NSEvent) {
            super.mouseExited(with: event)
            DownloadsFloat.owner?.downloadsHover.cardExited()
        }
    }
}

/// The card brought in by resting the pointer on the downloads button, as
/// Arc's downloads shelf is: in after `rest` on the button, away `grace`
/// after the pointer has left both the button and the card, and kept, as a
/// click keeps it, once the pointer goes onto it. A pass over the button on
/// the way elsewhere brings nothing, and nothing comes with no downloads to
/// show. The card's own coming and going is DownloadsFloat's, Reduce Motion
/// and all.
@MainActor
final class DownloadsHover {
    /// About Arc's: long enough that crossing the button shows nothing.
    static let rest: TimeInterval = 0.35
    /// The way across the gap from the button to the card, and a slip off it.
    static let grace: TimeInterval = 0.3

    /// `work` after `delay`, on the main thread; what it hands back calls it off.
    typealias Later = (_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> () -> Void

    static let dispatch: Later = { delay, work in
        let item = DispatchWorkItem { MainActor.assumeIsolated { work() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        return { item.cancel() }
    }

    /// Whether the card may come in: the button shows it, and it has something to list.
    private let canShow: () -> Bool
    private let isShown: () -> Bool
    private let show: () -> Void
    private let hide: () -> Void
    private let later: Later

    private(set) var onButton = false
    private(set) var onCard = false
    /// In by the pointer alone and not kept yet: it goes when the pointer does.
    private(set) var passing = false
    private var coming: (() -> Void)?
    private var going: (() -> Void)?

    init(canShow: @escaping () -> Bool, isShown: @escaping () -> Bool, show: @escaping () -> Void,
         hide: @escaping () -> Void, later: @escaping Later = DownloadsHover.dispatch) {
        self.canShow = canShow
        self.isShown = isShown
        self.show = show
        self.hide = hide
        self.later = later
    }

    /// `browser`'s card, by its button (Settings › Downloads › Open Downloads,
    /// fixed at the card: RetiredSettings).
    convenience init(_ browser: Browser) {
        self.init(
            canShow: { [weak browser] in
                // Not over the Library, which lists them itself.
                guard let browser, browser.prefs.downloadsOpening == .popover, !browser.libraryOpen else { return false }
                return !browser.fetches.entries.isEmpty || !browser.loot.kept.isEmpty
            },
            isShown: { [weak browser] in browser?.downloadsHanging == true },
            show: { [weak browser] in browser?.downloadsHanging = true },
            hide: { [weak browser] in browser?.downloadsHanging = false })
    }

    func buttonEntered() {
        onButton = true
        stopGoing()
        guard !isShown(), canShow() else { return }
        stopComing()
        coming = later(Self.rest) { [weak self] in
            guard let self else { return }
            coming = nil
            guard onButton, !isShown(), canShow() else { return }
            show()
            passing = true
        }
    }

    func buttonExited() {
        onButton = false
        stopComing()
        leaveSoon()
    }

    /// Onto the card: one the pointer brought in is kept from here on.
    func cardEntered() {
        onCard = true
        stopGoing()
        passing = false
    }

    func cardExited() {
        onCard = false
        leaveSoon()
    }

    /// The button clicked. True when the click is taken here: the card the
    /// pointer brought in is kept rather than put away, as the click was
    /// most likely made to open it. Otherwise the click does what it always
    /// has.
    func clicked() -> Bool {
        stopComing()
        guard passing, isShown() else { return false }
        passing = false
        stopGoing()
        return true
    }

    /// The card gone, whoever put it away.
    func closed() {
        passing = false
        stopComing()
        stopGoing()
    }

    private func leaveSoon() {
        guard passing, !onButton, !onCard, going == nil else { return }
        going = later(Self.grace) { [weak self] in
            guard let self else { return }
            going = nil
            guard passing, !onButton, !onCard else { return }
            passing = false
            hide()
        }
    }

    private func stopComing() {
        coming?()
        coming = nil
    }

    private func stopGoing() {
        going?()
        going = nil
    }
}

/// The button's own view, for the card to stand beside, and the pointer
/// coming onto the button and leaving it (`hovered`), for DownloadsHover.
struct ButtonSpot: NSViewRepresentable {
    var hovered: ((Bool) -> Void)?
    let found: (NSView) -> Void

    init(hovered: ((Bool) -> Void)? = nil, found: @escaping (NSView) -> Void) {
        self.hovered = hovered
        self.found = found
    }

    func makeNSView(context: Context) -> Spot {
        let view = Spot()
        view.hovered = hovered
        DispatchQueue.main.async { found(view) }
        return view
    }

    func updateNSView(_ view: Spot, context: Context) {
        view.hovered = hovered
    }

    /// Tracks the pointer as AppKit does, under the button: behind it, it
    /// hears no clicks, and the button's own hover is left to the button.
    final class Spot: NSView {
        var hovered: ((Bool) -> Void)?

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                                           owner: self, userInfo: nil))
        }

        override func mouseEntered(with event: NSEvent) { hovered?(true) }
        override func mouseExited(with event: NSEvent) { hovered?(false) }
    }
}
