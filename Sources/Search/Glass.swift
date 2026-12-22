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
// behind the window to see, and not for a folded column (see glassUnder),
// which is out over the page when it shows at all, where the desktop would
// show through the page.
//
// The layers, bottom up: the Mac's own blur of what is behind the window,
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
    /// its own: not while it is folded, when it is out over the page
    /// whenever it shows, sliding out or back in included.
    var glassUnder: Bool { glassy && !folded }

    /// The column on its way off the glass with ⌘S, over the page that
    /// already has its room, sliding or fading: it brings the glass along,
    /// a pane of its own. Left to the window's, it had none while the page
    /// waited to be drawn, and the page, white, showed through it; folded,
    /// mid-slide, it took the opaque ground of a column out over the page,
    /// and snapped from glass to a flat colour (idea 1317). Frosted either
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
            BehindWindow()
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
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .underWindowBackground
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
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
