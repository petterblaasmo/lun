import AppKit
import SwiftUI

// The window as glass, as Arc and Zen have it: the ground the page's card
// and the column sit on lets what is behind the window through, blurred,
// under a tint and a grain. Only for whoever turns it on (Settings ›
// Appearance › Window › Glass); off, nothing here is drawn and the window
// is as opaque as it always was.
//
// In either layout. The glass is laid once, under everything, as the
// window's ground; the column and the bookmarks bar, which paint a ground
// of their own, leave it out while there is glass, and the page stays as
// opaque as it always is. Not in full screen, where there is nothing
// behind the window to see, and not for a column on its way off the window
// (see glassUnder), which slides over the page, where the desktop would show
// through the page.
//
// The layers, bottom up: the Mac's own blur of what is behind the window
// (none under a page that covers it, see GlassPanes),
// the dark layer (black, none unless asked for, so titles read over a
// bright desktop; only in a dark window, whose titles are light), the tint and the grain. The tint is the space's own colour or gradient:
// the wash the column, the strip and the bars lay over a solid ground is
// far too faint to read on glass, so on glass they leave it out and the
// glass wears the colour instead, once, under all of them. Transparency
// takes the colour off, down to the glass alone; the blur is always whole.
// Transparency, Dark Layer and Grain are chosen where the colour is, in the
// space's Colour… (see SpaceLookPicker), and hold for every space; with
// spaces off, in the same picker in Settings › Appearance.

extension Browser {
    /// Whether this window is glass right now.
    var glassy: Bool { prefs.glass && !fullScreen }

    /// Whether the column lies on the glass, and so leaves out a ground of
    /// its own: whenever it stands beside the page, and not once it is away.
    var glassUnder: Bool { glassy && !tabsAway }

    /// The column on its way off the glass with ⌘S, over the page that
    /// already has its room, sliding or fading: it brings the glass along,
    /// a pane of its own. Left to the window's, it had none while the page
    /// waited to be drawn, and the page, white, showed through it; folded,
    /// mid-slide, it took the opaque ground of a column that is away, and
    /// snapped from glass to a flat colour (idea 1317). Frosted either
    /// way: Liquid Glass of its own would bend the page under it.
    var columnGlass: Bool { glassy && leavingOnGlass }

    /// Whether the column lays its own opaque ground and wash.
    var columnGround: Bool { !glassUnder && !columnGlass }

    /// The glass a panel floating over the page wears (⌘L's and ⌘K's field
    /// and the list under it, the ⌃Tab switcher): the window's, Liquid or
    /// frosted as Glass › Style has it; none while the window isn't glass.
    var panelGlass: GlassStyle? { glassy ? prefs.glassStyle : nil }

    /// The column wearing the glass while it leaves, or back to what it
    /// wears at rest: at once, or `after` the slide.
    func leaveOnGlass(_ on: Bool, after delay: TimeInterval = 0) {
        leaveTicket += 1
        let ticket = leaveTicket
        let set = { [weak self] in
            guard let self, ticket == self.leaveTicket, self.leavingOnGlass != on else { return }
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { self.leavingOnGlass = on }
        }
        if delay <= 0 { set() } else { DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated { set() } } }
    }

    /// Whether the window is marked opaque to the window server. Glass is
    /// clear, so the Mac's blur shows behind it. An opaque window in full
    /// screen on a display faster than 60 Hz (ProMotion) lets the window
    /// server scan it out directly at a variable rate, which froze every
    /// animation on the Mac, the Dock's and other apps' too, until a banner
    /// or anything else floating over it made it composite again (#2002).
    /// Not opaque there, it keeps compositing; the ground stays solid.
    nonisolated static func prefersOpaqueBacking(glassy: Bool, fullScreen: Bool, maxRefreshRate: Int) -> Bool {
        guard !glassy else { return false }
        if fullScreen, maxRefreshRate > 60 { return false }
        return true
    }

    /// The window under the views: clear for glass, otherwise the colour of
    /// the ground, so a resize or a slide never shows another colour at the
    /// edge for a frame. `maxRefreshRate`: its screen's, unless a test says.
    func paintGround(_ window: NSWindow?, maxRefreshRate: Int? = nil) {
        guard let window else { return }
        let rate = maxRefreshRate ?? window.screen?.maximumFramesPerSecond ?? NSScreen.main?.maximumFramesPerSecond ?? 60
        let inFullScreen = fullScreen || window.styleMask.contains(.fullScreen)
        window.isOpaque = Self.prefersOpaqueBacking(glassy: glassy, fullScreen: inFullScreen, maxRefreshRate: rate)
        if glassy {
            window.backgroundColor = .clear
        } else {
            window.backgroundColor = asCards || standsOnCard ? Palette.NS.frame : Palette.NS.ground
        }
    }
}

/// The glass the card and the column sit on, tinted with the space's
/// colour or gradient (its menu › Colour…), or the plain ground for a space
/// with none, as much as Transparency leaves, under the Grain.
struct GlassGround: View {
    @ObservedObject var prefs: Preferences
    let look: SpaceLook?
    /// The Mac's frosted blur whatever the style (see Browser.columnGlass).
    var frosted = false
    /// The two pages a swipe has in sight, the one's tint going over into
    /// the other's with the rows, as SpaceWash has them (SwipeBlend).
    @ObservedObject private var blend: SwipeBlend
    private let toward: SwipeToward
    private let spaces: [Space]
    /// A drag on the colour picker of the space this wears (SpaceWash).
    @ObservedObject private var draft: LookDraft
    private let washing: UUID?
    @Environment(\.washStrength) private var strength
    @Environment(\.washRoom) private var room
    @Environment(\.colorScheme) private var scheme

    /// The colour at Transparency nought: as much as there can be and the
    /// window still reads as glass rather than as a painted one.
    static let mostTint = 0.31
    /// Grain at one: past the gradient's faint grain, and no further than
    /// still reads as glass rather than as noise.
    static let mostGrain = 0.113

    /// How much black lies on the glass: what is asked for in a dark window,
    /// none in a light one, whose titles are black and went under it. What
    /// is asked for is kept, so it is back when the window is dark again.
    static func darkLayer(_ asked: Double, dark: Bool) -> Double { dark ? asked : 0 }

    /// One look alone, whatever a swipe does.
    init(prefs: Preferences, look: SpaceLook?) {
        self.prefs = prefs
        self.look = look
        blend = .still
        toward = .still
        spaces = []
        draft = .none
        washing = nil
    }

    init(_ browser: Browser, frosted: Bool = false) {
        prefs = browser.prefs
        look = browser.wash
        self.frosted = frosted
        blend = browser.swipeBlend
        toward = browser.swipeToward
        spaces = browser.spaces
        draft = browser.lookDraft
        washing = browser.washSpaceID
    }

    var body: some View {
        let ends = blend.ends
        // The glass has a grain of its own, for every space alike: the
        // space's isn't laid on it.
        let worn = draft.worn(washing).map { ($0.look, $0.strength, 0.0) } ?? (look, strength, 0)
        let near = ends.map { SwipeEnds.worn($0.near, in: spaces) } ?? worn
        // The same on both sides: nothing to fade (SpaceWash).
        let far = ends.map { SwipeEnds.worn($0.far, in: spaces) }.flatMap { $0 == near ? nil : $0 }
        let clear = (1 - prefs.glassClear) * Self.mostTint
        ZStack {
            // The blur is always whole; Transparency takes the colour off it,
            // down to the glass alone.
            material
            // Under the colour, so a space keeps its hue on darker glass, and
            // the same for every space, so a swipe leaves it be. Nought
            // draws nothing at all. By the scheme the titles' ink goes by:
            // the window's own, whether the space's, the app's or the Mac's.
            let black = Self.darkLayer(prefs.glassDark, dark: scheme == .dark)
            if black > 0 { Color.black.opacity(black) }
            tint(near)
                .opacity(clear)
                .modifier(SwipeWeight(toward: far == nil ? .still : toward, side: far == nil ? nil : .near, under: clear))
            if let far {
                tint(far)
                    .opacity(clear)
                    .modifier(SwipeWeight(toward: toward, side: .far))
            }
            if prefs.glassGrain > 0 {
                GrainTiles(quarters: 4)
                    .opacity(prefs.glassGrain * Self.mostGrain)
            }
        }
        .allowsHitTesting(false)
        // From one pair of pages to the next with the rows, as SpaceWash.
        .transaction(value: ends) { $0.animation = nil }
        .animation(Motion.quick, value: worn.0)
    }

    @ViewBuilder private var material: some View {
        if !frosted, prefs.glassStyle == .liquid, #available(macOS 26, *) {
            LiquidGlass()
        } else {
            // The window's own ground leaves its pages out of the blur; a
            // pane that lies over the page has all of it.
            BehindWindow(holed: !frosted)
        }
    }

    /// The colour itself, at its full strength: Transparency says how much
    /// of it lies on the glass.
    /// Toned as the wash tones it, at the dial's place, so a space keeps
    /// the hue it has without glass.
    @ViewBuilder private func tint(_ worn: (look: SpaceLook?, strength: SpaceStrength, grain: Double)) -> some View {
        let dark = scheme == .dark
        switch worn.look {
        case .colour(let colour)? where Spaces.wash(colour, dark: dark) != nil:
            Spaces.toned(colour, worn.strength, dark: dark)
        case .own(let lab)?:
            Spaces.toned(lab, worn.strength, dark: dark)
        case .gradient(let gradient)?:
            GeometryReader { geo in
                let ends = gradient.points(frame: geo.frame(in: .global), room: room)
                LinearGradient(stops: gradient.stops(strength: worn.strength, dark: dark), startPoint: ends.start, endPoint: ends.end)
            }
            // Moved on, not built anew, while a drag carries it (SpaceWash).
            .id(draft.worn(washing) != nil ? nil : gradient)
            .transition(.opacity)
        default:
            Palette.frame
        }
    }
}

/// A floating panel's ground on a glass window (Elevated's `glass`): a pane
/// of the window's glass over the page rather than the desktop, Liquid or
/// the Mac's frosted blur of what is under it in the window. Its own colour
/// lies over the pane, part way, so the ink on it reads over any page: a
/// busy page under clear glass lost the muted rows' words. The dark layer
/// isn't laid on it: that is for the desktop, which never shows through a
/// panel, and the panel's own colour already keeps its ink readable.
struct PanelGlass<S: InsettableShape>: View {
    let style: GlassStyle
    let shape: S
    let fill: Color

    /// How much of the panel's own colour lies on the pane. Liquid Glass is
    /// clear, and takes more than the frosted blur, which is milky already.
    static func veil(_ style: GlassStyle) -> Double { style == .liquid ? 0.55 : 0.35 }

    var body: some View {
        ZStack {
            if style == .liquid, #available(macOS 26, *) {
                Color.clear.glassEffect(.regular, in: shape)
            } else {
                WithinWindow().clipShape(shape)
            }
            shape.fill(fill.opacity(Self.veil(style)))
        }
        .allowsHitTesting(false)
    }
}

/// The Mac's frosted blur of what is in the window under it.
private struct WithinWindow: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .withinWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

/// What is behind the window, blurred by the Mac. Kept active when the
/// window isn't key, as Arc keeps it: glass that turned grey whenever
/// another app came forward would be a different window each time.
private struct BehindWindow: NSViewRepresentable {
    var holed = false

    func makeNSView(context: Context) -> NSView { holed ? GlassPanes() : GlassPanes.pane() }

    func updateNSView(_ view: NSView, context: Context) {}
}

/// The window's glass, blurred everywhere but under its pages.
///
/// The blur is the window server's: each time anything over it is drawn
/// again, what is behind the window is read and blurred afresh. Laid whole
/// under the window it was that for the page's whole area, for every frame
/// a page scrolled or played, under a page that hides all of it (upstream:
/// glass with the page as a card lagged on an M1 MacBook Air, the window
/// server first among what used its GPU). So the blur is a row of panes
/// round a hole under each page, and only a band inside the page's edge is
/// still blurred for nobody.
///
/// It looks the same. The panes are one blur to the window server, which
/// shows no seam between them, and a hole is only ever where a page covers
/// it, itself on an opaque ground of the stage's (PaneStage): all of it, not
/// faded, and at rest. As soon as anything moves the blur is whole again,
/// before that frame is drawn, and the holes are cut again only once all
/// has been still a moment.
///
/// A window with no such page has its blur whole, as before: one of the
/// app's own pages, a blank tab, a page that draws no ground of its own, an
/// agent's page in yours. So has Liquid Glass, whose panes each bend the
/// light at their edges and would show every one.
final class GlassPanes: NSView {
    /// How far inside a page the blur goes on, where the glass shows beside
    /// it. The blur mixes in what lies some way from each point, and where a
    /// hole begins there is nothing to mix in: any less, and the gap round
    /// the card changed shade as the hole was cut (at 16, by 22 of 255 over
    /// a hard edge on the desktop; at 32, by 12; at 64, by 1).
    static let reach: CGFloat = 64
    /// And where the page goes to the glass's own edge, with none beside it
    /// to change: past the window's round corners.
    static let flush: CGFloat = 16
    /// How long all must be still before the holes are cut.
    static let calm: TimeInterval = 0.3
    /// A page with less than this left to cut has no hole.
    static let least: CGFloat = 40

    /// One above, one below, and one either side of each page there can be:
    /// made once, so none has to be, with its first frame still to come, as
    /// the blur is made whole. Those not needed have no size.
    private let panes = (0..<TabSplit.most + 3).map { _ in GlassPanes.pane() }
    /// The holes there are now, in this view; none while the blur is whole.
    private(set) var holes: [CGRect] = []
    /// The pages that could have one, as last seen.
    private var seen: [CGRect] = []
    /// When the holes may be cut, and whether anything is waiting for it.
    private var due: CFTimeInterval = 0
    private var waiting = false
    private var watch: CFRunLoopObserver?
    private static let all = NSHashTable<GlassPanes>.weakObjects()

    static func pane() -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .underWindowBackground
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for pane in panes { addSubview(pane) }
        Self.all.add(self)
        lay([])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    // MARK: - where the holes go

    /// A hole inside each of `pages`, from the leading one on, all from one
    /// height to another so that the panes between them are; none at all
    /// where that can't be. On whole points, or two panes met between two
    /// pixels with a line of neither.
    static func holes(for pages: [CGRect], in bounds: CGRect) -> [CGRect] {
        func inside(_ gap: CGFloat) -> CGFloat { gap < 1 ? flush : reach }
        let cuts = pages.compactMap { page -> CGRect? in
            let page = page.intersection(bounds)
            guard !page.isNull else { return nil }
            let left = (page.minX + inside(page.minX - bounds.minX)).rounded(.up)
            let right = (page.maxX - inside(bounds.maxX - page.maxX)).rounded(.down)
            let top = (page.minY + inside(page.minY - bounds.minY)).rounded(.up)
            let bottom = (page.maxY - inside(bounds.maxY - page.maxY)).rounded(.down)
            guard right - left > least, bottom - top > least else { return nil }
            return CGRect(x: left, y: top, width: right - left, height: bottom - top)
        }.sorted { $0.minX < $1.minX }
        guard let top = cuts.map(\.minY).max(), let bottom = cuts.map(\.maxY).min(), bottom - top > least,
              cuts.count <= TabSplit.most, zip(cuts, cuts.dropFirst()).allSatisfy({ $0.maxX < $1.minX }) else { return [] }
        return cuts.map { CGRect(x: $0.minX, y: top, width: $0.width, height: bottom - top) }
    }

    /// What is left of `bounds` round `holes`: above and below them all the
    /// way across, and between those one before, between and after them.
    static func around(_ holes: [CGRect], in bounds: CGRect) -> [CGRect] {
        guard let first = holes.first else { return [bounds] }
        var parts = [CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: first.minY - bounds.minY),
                     CGRect(x: bounds.minX, y: first.maxY, width: bounds.width, height: bounds.maxY - first.maxY)]
        var x = bounds.minX
        for hole in holes {
            parts.append(CGRect(x: x, y: first.minY, width: hole.minX - x, height: first.height))
            x = hole.maxX
        }
        parts.append(CGRect(x: x, y: first.minY, width: bounds.maxX - x, height: first.height))
        return parts
    }

    /// The panes put round `holes`, in one go: on its own way there, a pane
    /// would leave the glass clear behind it.
    private func lay(_ holes: [CGRect]) {
        self.holes = holes
        let parts = Self.around(holes, in: bounds)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            context.allowsImplicitAnimation = false
            CATransaction.setDisableActions(true)
            for (index, pane) in panes.enumerated() {
                let part = index < parts.count ? parts[index] : .zero
                if pane.frame != part { pane.frame = part }
            }
        }
    }

    // MARK: - when

    /// Something moves, or is about to: whole now, holes once it is still.
    func unsettle() {
        // Whole or not: born with no size, the blur has to take the view's
        // at once, or the window opened clear and stayed so until the holes
        // were cut (upstream #2081).
        if !holes.isEmpty || panes[0].frame != bounds { lay([]) }
        due = CACurrentMediaTime() + Self.calm
        wait()
    }

    /// One wait at a time, however often it is put off: a slide puts it off
    /// at every frame.
    private func wait() {
        guard !waiting, window != nil else { return }
        waiting = true
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.01, due - CACurrentMediaTime())) { [weak self] in
            guard let self else { return }
            waiting = false
            guard window != nil else { return }
            guard CACurrentMediaTime() >= due - 0.001 else { return wait() }
            seen = pages
            lay(Self.holes(for: seen, in: bounds))
        }
    }

    /// The pages that cover the glass for good, where they are drawn.
    private var pages: [CGRect] {
        window.flatMap { PaneStage.stages.object(forKey: $0) }?.solid(in: self) ?? []
    }

    /// Whether they are where they were.
    private func look() {
        let now = pages
        guard now != seen else { return }
        seen = now
        unsettle()
    }

    /// The glass of `window`, whole at once.
    static func unsettle(_ window: NSWindow?) {
        for glass in here(window) { glass.unsettle() }
    }

    /// The pages of `window` were just laid out, which Core Animation has the
    /// views do after the glass's own look before a frame (`watch`).
    static func look(_ window: NSWindow?) {
        for glass in here(window) { glass.look() }
    }

    private static func here(_ window: NSWindow?) -> [GlassPanes] {
        guard all.count > 0, let window else { return [] }
        return all.allObjects.filter { $0.window === window }
    }

    override func setFrameSize(_ size: NSSize) {
        let was = bounds.size
        super.setFrameSize(size)
        if bounds.size != was { unsettle() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let watch {
            CFRunLoopObserverInvalidate(watch)
            self.watch = nil
        }
        guard window != nil else { return }
        // Looked at before every frame rather than told by all that can move
        // a page, fade it or put another in its place: one that forgot would
        // leave the desktop to be seen through the window. After the
        // stage's own at the end of a turn (PinnedDrawing), before Core
        // Animation's.
        watch = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 1_950_000) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.look() }
        }
        if let watch { CFRunLoopAddObserver(CFRunLoopGetMain(), watch, .commonModes) }
        unsettle()
    }

    /// For the bench: the glass in a window, its holes, its panes, and how
    /// much of it is blurred.
    static func report(_ window: NSWindow?) -> [[String: Any]] {
        func box(_ r: CGRect) -> [Double] { [r.minX, r.minY, r.width, r.height].map { Double($0) } }
        return here(window).map { glass in
            let parts = glass.panes.map(\.frame).filter { !$0.isEmpty }
            let whole = glass.bounds.width * glass.bounds.height
            return ["bounds": box(glass.bounds), "holes": glass.holes.map(box), "pages": glass.pages.map(box), "panes": parts.map(box),
                    "blurred": whole > 0 ? Double(parts.reduce(0) { $0 + $1.width * $1.height } / whole) : 0]
        }
    }

    /// Where the holes are in the window, from its top left, for the bench.
    static func holes(_ window: NSWindow) -> [CGRect] {
        here(window).flatMap { glass in glass.holes.map { glass.convert($0, to: nil) } }
            .map { CGRect(x: $0.minX, y: window.frame.height - $0.maxY, width: $0.width, height: $0.height) }
    }
}

/// The glass's kind: the Mac's frosted blur, or Liquid Glass.
enum GlassStyle: String, CaseIterable, Identifiable {
    case frosted, liquid

    var id: String { rawValue }

    var title: String {
        switch self {
        case .frosted: return "Frosted"
        case .liquid: return "Liquid"
        }
    }

    /// Liquid Glass is the Mac's from macOS 26; before that there is only
    /// frosted, and the choice isn't offered.
    static var liquidAvailable: Bool {
        if #available(macOS 26, *) { return true }
        return false
    }
}

/// Liquid Glass, macOS 26's: one pane of it under the whole window, square
/// at its edges, which the window's own corners round.
@available(macOS 26, *)
private struct LiquidGlass: NSViewRepresentable {
    func makeNSView(context: Context) -> NSGlassEffectView {
        let view = NSGlassEffectView()
        view.style = .regular
        view.cornerRadius = 0
        return view
    }

    func updateNSView(_ view: NSGlassEffectView, context: Context) {}
}
