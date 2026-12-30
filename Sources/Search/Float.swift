import AppKit
import WebKit

// A video that keeps playing after you have gone somewhere else, in a small
// window that stays above everything — other tabs, and other apps.
//
// WebKit will not hand a video to the system's picture-in-picture without a
// real click on the page, and nothing the app does counts as one. Chromium is
// looser, which is why this works elsewhere and refused here.
//
// So the engine is not asked. The page itself is moved: everything but the
// video is made invisible, the video is stretched to fill the viewport, and the
// whole web view is lifted out of the window and into a small floating one. The
// video never stops, because it is the same page it always was — it has only
// changed windows.
//
// And, wherever it can, the page keeps the size it had in its tab: the little
// window shows the part of it the picture is in, scaled to the window by the
// view around it (see `kept`). A page that can't is given the window's shape
// instead, about as large as it was (see `laid`), and scaled the same way: it
// is laid out again by WebKit, and has to be covered with a still of the
// video until that is done, going out and coming back.

@MainActor
final class Float {
    private var panel: NSPanel?
    private var controls: Controls?
    private weak var page: NSView?

    /// Asked to go away. The browser does the bookkeeping and calls back into
    /// `drop` — there is one way this window closes, and it is not this class
    /// quietly tidying up behind everyone's back. Two paths to closing is how
    /// it stayed on screen after the page had already gone home.
    var onClose: (() -> Void)?
    /// Bring the window forward and go to the tab it came from.
    var onReturn: (() -> Void)?
    /// Stop or start the video. Answers with whether it is playing now.
    var onPlayPause: ((@escaping (Bool) -> Void) -> Void)?
    /// Step over the bit you missed, or back to it.
    var onSkip: ((Double) -> Void)?
    /// To a place in it, in seconds, by the line along the foot: still held,
    /// or let go of there. Answers once the page has heard.
    var onSeek: ((Double, Bool, @escaping () -> Void) -> Void)?
    /// Asked every half second while the pointer is over the window, for the
    /// line along the foot: how far through, whether it plays, and how long
    /// it is, nought for one with no end.
    var onProgress: ((@escaping (Double, Bool, Double) -> Void) -> Void)?
    /// Asked every half second while the window is up: whether the video
    /// has gone from its page (Isolate.gone), and the window with it.
    var onGone: ((@escaping (Bool) -> Void) -> Void)?
    /// A call's microphone or camera button, pressed: paused if it is live,
    /// or live again.
    var onDevice: ((Device) -> Void)?

    enum Device { case microphone, camera }

    /// The devices of the call somebody's picture floats from, as WebKit has
    /// them; nil for an ordinary video. The call's buttons are drawn from it.
    var devices: Tab.Capture? {
        didSet { controls?.devices = devices }
    }

    private var ticker: Timer?

    var showing: Bool { panel != nil }

    /// Over the page while it is still laid out for the tab it came from: the
    /// video's last frame there, or the window's black where there is none.
    /// Until then the window showed that old layout, the video a fraction of
    /// itself in one corner, and then the video jumped to fill it.
    private var cover: NSView?
    private let settling = Settling()

    /// Whether the cover is up, and whether it shows a frame of the video
    /// (see `film float` in Bench.swift).
    var covered: Bool { cover != nil }
    var coveredByStill: Bool { cover?.layer?.contents != nil }

    /// Whether the page in the window kept its tab's size (see `kept`), and
    /// whether the window is up but not shown yet, the frame or two until
    /// the page is drawn in it. For the bench.
    private(set) var keeps = false
    private(set) var unseen = false
    /// Whether the page is shown scaled, behind a cutout, and keeps the size
    /// it has whatever the window's.
    private var scaled = false
    /// The window itself, for the bench and the tests.
    var benchWindow: NSWindow? { panel }
    /// How the page was sized by its superview before it came here.
    private var resizing: NSView.AutoresizingMask = []

    /// A test run's bench has every page laid out in the window's shape, as
    /// one that can't keep its own size is (see `film float` in Bench.swift).
    static var benchFits = false

    /// For the bench: the size of the page's view, and where the whole of
    /// that view is in the window, from the window's top left, as the views
    /// have it and as the layers that are drawn do.
    func benchShows() -> (page: NSSize, views: NSRect, layers: NSRect)? {
        guard let page, let ground = panel?.contentView, let layer = page.layer, let top = ground.layer else { return nil }
        func down(_ rect: NSRect) -> NSRect {
            NSRect(x: rect.minX, y: ground.bounds.height - rect.maxY, width: rect.width, height: rect.height)
        }
        return (page.bounds.size, down(page.convert(page.bounds, to: ground)), down(layer.convert(layer.bounds, to: top)))
    }

    /// Where a test run's bench opens the window instead: off every screen,
    /// at the size it would have had, and not remembered (see `film float`
    /// in Bench.swift). Nil everywhere else.
    static var benchAway: NSPoint?

    /// Two fingers flick the window to a corner instead of pushing it
    /// along (Settings › General). Off unless asked for.
    static var flicks = false

    /// A button that tucks the window into a corner (Settings › Browsing).
    /// Off unless asked for. The window up now hears a change at once.
    static weak var shown: Float?
    static var minimizes = false {
        didSet { shown?.controls?.offerMinimize(minimizes) }
    }

    /// The minimize button, pressed with no pointer. For the bench.
    func benchTuck() { controls?.benchMinimize() }

    /// Where a flick sends the window, a margin in from the edges of
    /// `area`. A swipe clearly both ways — between about 22° and 68° — takes
    /// it to the corner it points at; a straighter one along its stronger
    /// direction, against whichever of the other two edges it is nearer.
    nonisolated static func corner(for frame: NSRect, in area: NSRect, toward way: CGVector, margin: CGFloat = 12) -> NSPoint {
        let left = area.minX + margin, right = area.maxX - margin - frame.width
        let bottom = area.minY + margin, top = area.maxY - margin - frame.height
        let across = abs(way.dx), up = abs(way.dy)
        let x = way.dx > 0 ? right : left, y = way.dy > 0 ? top : bottom
        if min(across, up) >= 0.4 * max(across, up) { return NSPoint(x: x, y: y) }
        if across >= up { return NSPoint(x: x, y: frame.midY > area.midY ? top : bottom) }
        return NSPoint(x: frame.midX > area.midX ? right : left, y: y)
    }

    /// Where docking leaves the window: off the side of `area`, but for a
    /// sliver to bring it back by.
    nonisolated static func docked(_ frame: NSRect, right: Bool, in area: NSRect, sliver: CGFloat = 10) -> NSPoint {
        NSPoint(x: right ? area.maxX - sliver : area.minX - frame.width + sliver, y: frame.minY)
    }

    /// Where a dragged window lands: wherever the pointer takes it, but held
    /// inside `area`, so pulled at a side it stops flush against it instead
    /// of slipping off the screen (#872). Too big to fit, its top left
    /// stays in view.
    nonisolated static func kept(_ frame: NSRect, in area: NSRect) -> NSPoint {
        NSPoint(
            x: max(area.minX, min(frame.minX, area.maxX - frame.width)),
            y: min(area.maxY - frame.height, max(frame.minY, area.minY))
        )
    }

    /// Where on a screen a dragged window may go: all of it but the menu
    /// bar, `margin` in from the edges. The Dock is no wall: the window can
    /// go behind it, as other windows do.
    nonisolated static func room(frame: NSRect, visible: NSRect, margin: CGFloat = 6) -> NSRect {
        NSRect(x: frame.minX, y: frame.minY, width: frame.width, height: visible.maxY - frame.minY)
            .insetBy(dx: margin, dy: margin)
    }

    /// Whether a window dragged to `moved`, and kept at `spot` on `screen`,
    /// is pushed at an edge with another display past it, alongside the
    /// window: it is then on its way over there, and not to be held (#1398).
    nonisolated static func crossing(_ moved: NSRect, kept spot: NSPoint, from screen: NSRect, screens: [NSRect]) -> Bool {
        var beyond: [NSRect] = []
        if moved.minX > spot.x { beyond.append(NSRect(x: screen.maxX, y: moved.minY, width: 2, height: moved.height)) }
        if moved.minX < spot.x { beyond.append(NSRect(x: screen.minX - 2, y: moved.minY, width: 2, height: moved.height)) }
        if moved.minY > spot.y { beyond.append(NSRect(x: moved.minX, y: screen.maxY, width: moved.width, height: 2)) }
        if moved.minY < spot.y { beyond.append(NSRect(x: moved.minX, y: screen.minY - 2, width: moved.width, height: 2)) }
        return beyond.contains { strip in screens.contains { $0 != screen && $0.intersects(strip) } }
    }

    /// How far past where it is kept a window pulled `over` that far goes:
    /// at once a little, then less and less, never past `reach`, the way a
    /// scroll view gives at its end. Let go, it springs back.
    nonisolated static func stretch(_ over: CGFloat, reach: CGFloat = 28) -> CGFloat {
        guard over != 0 else { return 0 }
        return copysign(reach * (1 - exp(-0.55 * abs(over) / reach)), over)
    }

    /// Whether the window can go into that side of `area`, one of `screens`:
    /// not where another screen carries on, where it would only slide onto
    /// that one instead.
    nonisolated static func dockable(_ frame: NSRect, right: Bool, in area: NSRect, screens: [NSRect]) -> Bool {
        let beyond = NSRect(x: right ? area.maxX : area.minX - frame.width, y: frame.minY, width: frame.width, height: frame.height)
        return !screens.contains { !$0.contains(area) && $0.intersects(beyond) }
    }

    /// Screens a test run's bench makes up, far off the real ones, for the
    /// window to flick and dock about (see `float` in Bench.swift). Nil
    /// everywhere else.
    static var benchScreens: [NSRect]?

    /// How far two fingers go, with flicks on, before the window flies to a
    /// corner: at once past `flickAt`, or as they lift past `nudge`. A swipe
    /// shorter than that has only placed the window, point for point.
    nonisolated static let flickAt: CGFloat = 120
    nonisolated static let nudge: CGFloat = 20

    /// Whether a swipe this long is a flick, now or as the fingers lift.
    nonisolated static func flies(_ swipe: CGVector, lifted: Bool) -> Bool {
        let length = hypot(swipe.dx, swipe.dy)
        return length > flickAt || (lifted && length > nudge)
    }

    /// The window on its way to a place, on a spring about it, each way for
    /// itself: where it is and how fast it goes at any moment. It sets off
    /// at a speed of its own, the hand's or the one it had, so that neither
    /// letting go of it nor turning it round stops it first.
    struct Flight {
        let to: NSPoint
        let from: NSPoint
        /// As it sets off, in points a second.
        let speed: CGVector
        let start: CFTimeInterval
        /// Back out from a side: a little past its place, and back to it.
        var bounces = false

        /// Where it is, how fast it goes, and whether it is there: that is
        /// when it has settled, not after a set time, which would cut a long
        /// way short with a jump at the end.
        func at(_ now: CFTimeInterval) -> (place: NSPoint, speed: CGVector, there: Bool) {
            let t = CGFloat(max(0, now - start))
            let longest = bounces ? Motion.flingBack.within : Motion.fling.within
            guard t < longest else { return (to, .zero, true) }
            let across = one(from.x - to.x, speed.dx, after: t)
            let up = one(from.y - to.y, speed.dy, after: t)
            guard !settled(across) || !settled(up) else { return (to, .zero, true) }
            return (NSPoint(x: to.x + across.off, y: to.y + up.off), CGVector(dx: across.speed, dy: up.speed), false)
        }

        /// One way of it: how far off its place it is, and how fast it goes,
        /// `t` seconds after it was `x` off and went at `v`.
        private func one(_ x: CGFloat, _ v: CGFloat, after t: CGFloat) -> (off: CGFloat, speed: CGFloat) {
            if bounces {
                // Underdamped: past the place, and back to it.
                let pull = Motion.flingBack.pull, damping = Motion.flingBack.damping
                let turn = pull * sqrt(1 - damping * damping)
                let fade = exp(-damping * pull * t)
                let c = cos(turn * t), s = sin(turn * t)
                let swing = (v + damping * pull * x) / turn
                let back = (damping * pull * v + pull * pull * x) / turn
                return (fade * (x * c + swing * s), fade * (v * c - back * s))
            }
            let pull = Motion.fling.pull
            let fade = exp(-pull * t)
            let push = v + pull * x
            let off = (x + push * t) * fade
            // Thrown harder than the spring would have it, it is at its
            // corner sooner and is held there, rather than off the screen
            // and back: as the rows are (SwipeGlide.travel).
            guard off * x > 0 else { return (0, 0) }
            return (off, (v - pull * push * t) * fade)
        }

        /// Within half a point of its place for good: a spring never swings
        /// wider again than its speed and how far off it is allow.
        private func settled(_ way: (off: CGFloat, speed: CGFloat)) -> Bool {
            hypot(way.off, way.speed / (bounces ? Motion.flingBack.pull : Motion.fling.pull)) < 0.5
        }
    }

    /// How much of a pinch is taken at a time. Where every step lays the
    /// page out again, a fiftieth: below what an eye reads as a jump, and an
    /// order of magnitude less work than a step an event. Where the page
    /// keeps its size and only the window's scale changes, a step costs
    /// nothing, and the window follows the fingers.
    nonisolated static let coarsePinch: CGFloat = 0.02
    nonisolated static let finePinch: CGFloat = 0.002

    /// The window `was`, made `width` wide. Its shape is kept: a video
    /// window that can be squashed is a video window showing bars. `shape`
    /// is that shape where the window has one of its own: the frame's is in
    /// whole points, and taken from it the shape drifted a little with
    /// every step of a pinch. No narrower than `least`, and no larger than
    /// fits whole, both ways, in most of a screen `area` in size: by its
    /// width alone, a window on a wide screen grew taller than the screen.
    /// About `anchor`, the place under the pointer stays under it; without
    /// one, the top left stays.
    nonisolated static func sized(_ was: NSRect, to width: CGFloat, around anchor: NSPoint? = nil,
                                  shape: NSSize? = nil, least: CGFloat, within area: NSSize) -> NSRect {
        guard was.width > 0, was.height > 0 else { return was }
        let shape = shape.flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil } ?? was.size
        let most = min(area.width, area.height * shape.width / shape.height) * 0.85
        let wide = max(least, min(width, most))
        let tall = wide * shape.height / shape.width
        guard let anchor else {
            return NSRect(x: was.minX, y: was.maxY - tall, width: wide, height: tall)
        }
        // Where the pointer sits within the window, as a fraction, kept at
        // the same fraction of the new one.
        let across = (anchor.x - was.minX) / was.width
        let up = (anchor.y - was.minY) / was.height
        return NSRect(x: anchor.x - across * wide, y: anchor.y - up * tall, width: wide, height: tall)
    }

    /// A corner of the window, to size it by with a mouse.
    enum Corner: CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight
        var left: Bool { self == .topLeft || self == .bottomLeft }
        var top: Bool { self == .topLeft || self == .topRight }

        /// The corner of `frame` across from this one, which stays where it
        /// is while this one is dragged.
        func across(of frame: NSRect) -> NSPoint {
            NSPoint(x: left ? frame.maxX : frame.minX, y: top ? frame.minY : frame.maxY)
        }
    }

    /// How far in from a corner a press sizes the window rather than moves
    /// it. The one corner that did, 22 points of it, was half under the
    /// window's own rounding: a mouse rarely caught it.
    nonisolated static let cornerReach: CGFloat = 32

    /// The corner of `bounds` that `point` is at, if any. Up is up.
    nonisolated static func corner(at point: NSPoint, in bounds: NSRect) -> Corner? {
        let left = point.x < bounds.minX + cornerReach, right = point.x > bounds.maxX - cornerReach
        let bottom = point.y < bounds.minY + cornerReach, top = point.y > bounds.maxY - cornerReach
        guard bounds.contains(point), left != right, top != bottom else { return nil }
        return top ? (left ? .topLeft : .topRight) : (left ? .bottomLeft : .bottomRight)
    }

    /// Where the line along the foot is taken hold of, for a window of
    /// `bounds`: between the two corners, which size the window, and above
    /// the bottom edge, whose last 3 points macOS keeps for sizing it too.
    /// Higher than the line drawn in its middle, which is no target.
    nonisolated static func lineStrip(in bounds: NSRect) -> NSRect {
        NSRect(x: bounds.minX + cornerReach, y: bounds.minY + 4, width: max(0, bounds.width - 2 * cornerReach), height: 20)
    }

    /// How far through the video `x` is on that line, nought to one. Past an
    /// end of it is that end.
    nonisolated static func through(at x: CGFloat, along strip: NSRect) -> Double {
        guard strip.width > 0 else { return 0 }
        return min(1, max(0, (x - strip.minX) / strip.width))
    }

    /// A place in a video, as its player writes it: 4:05, 1:02:09.
    nonisolated static func clock(_ seconds: Double) -> String {
        let whole = seconds.isFinite ? Int(max(0, seconds)) : 0
        let (hours, minutes, rest) = (whole / 3600, whole / 60 % 60, whole % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }

    /// How wide the window `was` is asked to be with `corner` dragged by
    /// `pull`: by whichever way the pointer has gone further, across or up
    /// and down, so a corner pulled straight down sizes it too.
    nonisolated static func pulled(_ was: NSRect, by corner: Corner, _ pull: CGVector) -> CGFloat {
        guard was.height > 0 else { return was.width }
        let across = corner.left ? -pull.dx : pull.dx
        let along = (corner.top ? pull.dy : -pull.dy) * was.width / was.height
        return was.width + (abs(across) >= abs(along) ? across : along)
    }

    /// The pointer over a corner: the two-headed arrow along its diagonal.
    /// Before macOS 15 there is none to ask for, and it is the cross it was.
    static func pointer(for corner: Corner) -> NSCursor {
        guard #available(macOS 15, *) else { return .crosshair }
        switch corner {
        case .topLeft: return .frameResize(position: .topLeft, directions: .all)
        case .topRight: return .frameResize(position: .topRight, directions: .all)
        case .bottomLeft: return .frameResize(position: .bottomLeft, directions: .all)
        case .bottomRight: return .frameResize(position: .bottomRight, directions: .all)
        }
    }

    /// `frame` in whole points, its top edge where it was to the nearest
    /// one. A window's frame is taken out to the pixels around it when it
    /// isn't on them, a point or so wider at a time, or two on a screen
    /// with a pixel to the point: a pinch taken in fine steps then grew
    /// faster than the fingers went, and barely shrank at all.
    nonisolated static func whole(_ frame: NSRect) -> NSRect {
        let wide = frame.width.rounded(), tall = frame.height.rounded()
        return NSRect(x: frame.minX.rounded(), y: frame.maxY.rounded() - tall, width: wide, height: tall)
    }

    /// The part of its page a window of `shape` shows: around the video's
    /// `picture`, of the window's shape, and no larger than holds the
    /// picture whole. In the page's own points, down from its top left. It
    /// may run past the page's edges: the page around the picture is black,
    /// and so is the window behind it.
    nonisolated static func crop(around picture: NSRect, shape: NSSize) -> NSRect? {
        guard picture.width > 0, picture.height > 0, shape.width > 0, shape.height > 0 else { return nil }
        let across = max(picture.width, picture.height * shape.width / shape.height)
        let down = across * shape.height / shape.width
        return NSRect(x: picture.midX - across / 2, y: picture.midY - down / 2, width: across, height: down)
    }

    /// Where the video's picture is in its page's view, if the page can
    /// stay the size it is while it floats; nil if it has to be laid out in
    /// the window's shape (see `laid`). `picture` and `page` are what the
    /// page said of itself as it was isolated (Isolate.on), in its own
    /// pixels, `zoom` points each. Only for the page as it is now: an answer can come
    /// after its view was resized. And not for a page pinched larger, whose
    /// view shows a part of the page and not all of it.
    nonisolated static func kept(picture: [Double], page: [Double], zoom: CGFloat, magnification: CGFloat, view: NSSize) -> NSRect? {
        guard picture.count == 4, page.count == 2,
              (picture + page).allSatisfy(\.isFinite), zoom.isFinite, zoom > 0,
              abs(magnification - 1) < 0.001, view.width > 0, view.height > 0,
              abs(page[0] * zoom - view.width) <= max(1, zoom), abs(page[1] * zoom - view.height) <= max(1, zoom)
        else { return nil }
        let rect = NSRect(x: picture[0] * zoom, y: picture[1] * zoom, width: picture[2] * zoom, height: picture[3] * zoom)
        guard rect.width >= 1, rect.height >= 1,
              NSRect(origin: .zero, size: view).insetBy(dx: -2, dy: -2).contains(rect) else { return nil }
        return rect
    }

    /// The size a page that can't keep its own is laid out at: the window's
    /// `shape`, as large as it goes in the size the page had in its `tab`,
    /// in whole points, and never smaller than the window. Laid out at the
    /// window's own size, a player that fits its stream to its box measured
    /// one of 440 by 247, and half a minute on had gone down to the smallest
    /// picture it had, where in its tab, or keeping its size out here, it
    /// stayed on the best.
    nonisolated static func laid(shape: NSSize, within tab: NSSize) -> NSSize {
        guard shape.width > 0, shape.height > 0 else { return shape }
        let by = max(1, min(tab.width / shape.width, tab.height / shape.height))
        return NSSize(width: (shape.width * by).rounded(), height: (shape.height * by).rounded())
    }

    /// The same, from the page's answer and its view.
    static func kept(_ answer: Any?, in web: WKWebView) -> NSRect? {
        guard !benchFits, let found = answer as? [String: Any], found["kept"] as? Bool == true else { return nil }
        return kept(
            picture: (found["alone"] as? [NSNumber] ?? []).map(\.doubleValue),
            page: (found["page"] as? [NSNumber] ?? []).map(\.doubleValue),
            zoom: web.pageZoom, magnification: web.magnification, view: web.bounds.size
        )
    }

    /// A trackpad pinch goes to the window with the keys, not to the one
    /// under the fingers, and this window takes the keys only when clicked:
    /// a pinch over it went to the browser window behind, and zoomed the
    /// page there instead of sizing this. So pinches are looked at on their
    /// way in, and one that begins over a floating window is that window's
    /// until the fingers lift.
    private static var pinchWatch: Any?
    private static weak var pinched: Panel?
    /// A pinch begun over a floating window is its to the end, even if the
    /// window closes under the fingers: the page behind would otherwise get
    /// the rest of a pinch it never saw begin.
    private static var steering = false

    private static func watchPinches() {
        guard pinchWatch == nil else { return }
        pinchWatch = NSEvent.addLocalMonitorForEvents(matching: .magnify) { event in
            MainActor.assumeIsolated { steer(event) } ? nil : event
        }
    }

    /// Whether `event`, a pinch, was a floating window's, and went to it.
    static func steer(_ event: NSEvent) -> Bool {
        if event.phase.contains(.began) || event.phase.isEmpty {
            let spot = event.window.map { $0.convertPoint(toScreen: event.locationInWindow) } ?? NSEvent.mouseLocation
            // The window on top there: an alert or a popover over the
            // floating window is the one pinched.
            // Of Lun's own, front to back: with Lun in front the pinch is
            // one of its windows' whatever else is on screen.
            pinched = (NSWindow.windowNumbers(options: []) ?? []).lazy
                .compactMap { NSApp.window(withWindowNumber: $0.intValue) }
                .first { $0.isVisible && !$0.ignoresMouseEvents && $0.frame.contains(spot) } as? Panel
            steering = pinched != nil
        }
        guard steering else { return false }
        pinched?.onPinch?(event)
        if event.phase.isEmpty || !event.phase.isDisjoint(with: [.ended, .cancelled]) {
            steering = false
            pinched = nil
        }
        return true
    }

    /// `still`: the video as it was in its tab, cut out of a picture of the
    /// page with the rest of it hidden (see `still(of:picture:page:)`),
    /// shown until the page is laid out at this window's size.
    ///
    /// `picture`: where the video's picture is in the page's view, down
    /// from its top left, for a page that keeps its size (see `kept`). The
    /// window shows that part of it, and there is nothing to cover.
    ///
    /// `devices`: the picture is of somebody on a call (see `devices`).
    func lift(_ page: NSView, still: NSImage? = nil, picture: NSRect? = nil, devices: Tab.Capture? = nil) {
        guard panel == nil else { return }
        self.page = page
        self.devices = devices

        let size = NSSize(width: 440, height: 247)
        let screen = NSScreen.main?.visibleFrame ?? .zero
        // Where it was last, at the size it was, if a screen still shows it;
        // otherwise the bottom right of this one.
        var spot = Float.remembered ?? NSRect(
            x: screen.maxX - size.width - 24,
            y: screen.minY + 24,
            width: size.width,
            height: size.height
        )
        if let away = Float.benchAway { spot.origin = away }
        let crop = (page is WKWebView ? picture : nil).flatMap { Float.crop(around: $0, shape: spot.size) }
        keeps = crop != nil
        resizing = page.autoresizingMask
        let home = page.frame.size

        let panel = Panel(
            contentRect: spot,
            styleMask: [.borderless, .resizable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        // Above every ordinary window, this app's and everyone else's, and
        // present on whichever desktop you happen to be looking at.
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        // No shadow. A window with one is composited by WindowServer on every
        // frame of the video; without it the video can go straight to the
        // display, as it does in a tab. Measured on 1080p and 4K YouTube:
        // WindowServer's GPU time 28% with the shadow, 16–20% without, 22%
        // playing in the tab.
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        // The bench's, off every screen, is left out when a probe is hidden.
        panel.canHide = Float.benchAway == nil
        panel.aspectRatio = size
        // Kept once a move or a resize is over, not on each step of one: at
        // the end of a resize by its edges, as it closes (see drop), and as
        // the app quits with it open, which closes nothing.
        let keep: (Notification.Name, AnyObject) -> NSObjectProtocol = { name, object in
            NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    if let frame = self?.restingFrame { Float.remembered = frame }
                }
            }
        }
        keeping = [
            keep(NSWindow.didEndLiveResizeNotification, panel),
            keep(NSApplication.willTerminateNotification, NSApp),
        ]
        panel.minSize = NSSize(width: 260, height: 146)

        // At the size the window opens at. Built at the default size and
        // then stretched to a remembered one, the page was laid out twice,
        // and the first frames of video filled only part of the window
        // (#257).
        let ground = NSView(frame: NSRect(origin: .zero, size: spot.size))
        ground.wantsLayer = true
        ground.layer?.backgroundColor = NSColor.black.cgColor
        ground.layer?.cornerRadius = 14
        ground.layer?.masksToBounds = true

        // WebKit puts its own pinch recogniser on a web view, and a gesture
        // recogniser is consulted before the responder chain is. With it left
        // on, every pinch aimed at this window went into zooming the page
        // inside it instead of sizing the window. It comes back on landing.
        (page as? WKWebView)?.allowsMagnification = false

        page.removeFromSuperview()
        if let crop {
            // The page at the size it had in its tab, placed so that the
            // part around the picture is what the cutout shows. WebKit is
            // never told of another size: nothing is laid out again here, as
            // the window is resized, or back in the tab, and the video's own
            // picture, drawn by another of WebKit's processes, is never
            // drawn anew. The live video is what the window opens on.
            let cutout = Cutout(frame: ground.bounds, showing: crop.size)
            cutout.autoresizingMask = [.width, .height]
            page.autoresizingMask = []
            page.setFrameOrigin(NSPoint(x: -crop.minX, y: crop.maxY - page.frame.height))
            cutout.addSubview(page)
            ground.addSubview(cutout)
            scaled = true
            // The isolation was asked for a moment ago, and what the page's
            // view holds may still be the page as it was before: the window
            // waits unseen, a frame or two, until the video alone is drawn
            // in it (see uncover). All but clear, and not quite: WebKit
            // draws nothing in a window it is told nobody can see, and a
            // window wholly clear is one macOS may count as that.
            panel.alphaValue = 0.01
            unseen = true
        } else {
            if page is WKWebView {
                // In the window's shape, at about the size it had in its
                // tab (see `laid`), and all of it shown, scaled to the
                // window as the part of a page that keeps its size is. Laid
                // out once here, and not again as the window is resized.
                let size = Float.laid(shape: spot.size, within: page.frame.size)
                let cutout = Cutout(frame: ground.bounds, showing: size)
                cutout.autoresizingMask = [.width, .height]
                page.autoresizingMask = []
                page.frame = NSRect(origin: .zero, size: size)
                cutout.addSubview(page)
                ground.addSubview(cutout)
                scaled = true
            } else {
                page.frame = ground.bounds
                page.autoresizingMask = [.width, .height]
                ground.addSubview(page)
            }

            // WebKit takes a moment to lay a page out at a new size, a third
            // of a second for YouTube's, and shows the layout it had
            // meanwhile. The still covers that moment, fitted as the video
            // itself will be.
            let cover = NSView(frame: ground.bounds)
            cover.wantsLayer = true
            cover.layer?.backgroundColor = NSColor.black.cgColor
            cover.layer?.contents = still?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            cover.layer?.contentsGravity = .resizeAspect
            cover.autoresizingMask = [.width, .height]
            ground.addSubview(cover)
            self.cover = cover
        }

        let controls = Controls(frame: ground.bounds)
        controls.fine = scaled
        controls.autoresizingMask = [.width, .height]
        controls.onClose = { [weak self] in self?.onClose?() }
        controls.onReturn = { [weak self] in self?.onReturn?() }
        controls.onPlayPause = { [weak self] in
            self?.onPlayPause? { playing in
                self?.controls?.playing = playing
            }
        }
        controls.onSkip = { [weak self] seconds in self?.onSkip?(seconds) }
        controls.onSeek = { [weak self] seconds, held, heard in self?.onSeek?(seconds, held, heard) }
        controls.onDevice = { [weak self] device in self?.onDevice?(device) }
        controls.devices = devices
        // Which way a press goes is told in another app too, where a call is
        // most often talked over.
        panel.allowsToolTipsWhenApplicationIsInactive = devices != nil
        // Brought up to date as the pointer arrives, being asked for only
        // while it is there.
        controls.onEnter = { [weak self] in self?.refreshControls() }
        ground.addSubview(controls)
        self.controls = controls
        panel.onPinch = { [weak controls] event in controls?.magnify(with: event) }
        Float.watchPinches()

        panel.contentView = ground
        panel.orderFrontRegardless()
        self.panel = panel
        Float.shown = self

        // Off once the page has drawn a frame at the size it has here with the
        // video alone in it, and never later than the limit: a page that
        // stops answering does not leave the window frozen. A page that
        // keeps its size has only to be drawn with the video alone, at the
        // size it already is: a frame or two for a page of little, a tenth
        // of a second for YouTube's, which takes that long to hide the rest
        // of itself.
        if let web = page as? WKWebView {
            let zoom = max(web.pageZoom, 0.1)
            // Kept, as far as the page can tell, whenever it is the size
            // it was: in a tab of the window's own shape, one laid out for
            // the window is too.
            let laid = web.bounds.size
            web.evaluateInSearch(Isolate.fits(width: laid.width / zoom, height: laid.height / zoom, kept: laid == home))
            settling.watch(web, within: 0.8) { [weak self] in self?.uncover() }
        } else {
            uncover()
        }

        ticker = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                // Gone without drop(): twice a second for ever otherwise.
                guard let self else { return timer.invalidate() }

                // A window that no longer holds the page has nothing to show
                // and no reason to exist. Something else took the page back —
                // and rather than hunt every path that could, this makes it
                // impossible for the empty black rectangle to outlive it by
                // more than half a second.
                if self.page?.isDescendant(of: ground) != true {
                    self.onClose?()
                    return
                }

                // The bar and the pause button are drawn only while the
                // pointer is over the window: asked then, not every half
                // second for a page nobody is looking at. VoiceOver reads
                // the line without a pointer anywhere near.
                if self.controls?.isNear == true || NSWorkspace.shared.isVoiceOverEnabled { self.refreshControls() }

                // A video that ended or went closes its window, rather than
                // leave the page's black in it (idea 923).
                self.onGone? { [weak self] gone in
                    guard gone, let self, self.panel != nil, self.page?.isDescendant(of: ground) == true else { return }
                    self.onClose?()
                }
            }
        }
    }

    /// How far through the video is, and whether it plays, for the controls.
    private func refreshControls() {
        guard devices == nil else { return }
        let asked = controls?.seeks
        onProgress? { [weak self] through, playing, length in
            // Asked before the line was last moved: the answer is where the
            // video was, and would throw the line back there.
            guard let controls = self?.controls, controls.seeks == asked else { return }
            controls.follow(through, of: length, playing: playing)
        }
    }

    /// The window's last place and size, kept across closing it and quitting,
    /// and given back only while a screen still shows most of it.
    private static var remembered: NSRect? {
        get {
            guard let text = Store.settings.string(forKey: "float.frame") else { return nil }
            let frame = NSRectFromString(text)
            let shown = NSScreen.screens.contains {
                let seen = $0.visibleFrame.intersection(frame)
                return seen.width * seen.height > 0.6 * frame.width * frame.height
            }
            return frame.width > 100 && shown ? frame : nil
        }
        set {
            guard benchAway == nil else { return }
            Store.settings.set(newValue.map(NSStringFromRect), forKey: "float.frame")
        }
    }

    private var keeping: [NSObjectProtocol] = []

    /// Where the window is, or was before it was docked at a side: a docked
    /// window is kept as it was, not as the sliver it is.
    private var restingFrame: NSRect? {
        guard let panel else { return nil }
        if let home = controls?.tuckedFrom { return home }
        guard let home = controls?.dockedFrom else { return panel.frame }
        return NSRect(origin: home, size: panel.frame.size)
    }

    /// Puts the page down and closes. Whoever owns the page takes it back on
    /// their next layout.
    func drop() {
        guard let panel else { return }
        // Closed with the line in hand: let go of, or the video would stay
        // stopped as it is while it is dragged.
        controls?.letGoOfLine()
        settling.stop()
        cover = nil
        if let frame = restingFrame { Float.remembered = frame }
        keeping.forEach(NotificationCenter.default.removeObserver)
        keeping = []
        ticker?.invalidate()
        ticker = nil
        if Float.shown === self { Float.shown = nil }
        (page as? WKWebView)?.allowsMagnification = true
        page?.removeFromSuperview()
        // Sized by whoever takes it back as it was before it came here; one
        // that kept its size is still the size it had there.
        if scaled { page?.autoresizingMask = resizing }
        scaled = false
        keeps = false
        unseen = false
        page = nil
        controls = nil
        devices = nil
        panel.orderOut(nil)
        panel.close()
        self.panel = nil
    }

    /// The live page from under the still. A short fade, for the frames of
    /// film that went by while it was up. A page that kept its size had no
    /// still over it: its window, unseen until now, is shown.
    private func uncover() {
        if unseen {
            unseen = false
            panel?.alphaValue = 1
        }
        guard let cover else { return }
        self.cover = nil
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = Motion.duration(.reveal)
            cover.animator().alphaValue = 0
        }, completionHandler: {
            cover.removeFromSuperview()
        })
    }

    /// The video's picture, cut out of a picture of its whole page. `picture`
    /// is where the video's picture sits in the page, and `page` the page's
    /// size, both in the page's own pixels. Nil unless nearly all of it was
    /// on screen: half a video, stretched to fill the window, is not the
    /// video.
    static func still(of shot: NSImage, picture: [Double], page: [Double]) -> NSImage? {
        guard picture.count == 4, page.count == 2, page[0] > 0, page[1] > 0,
              picture[2] > 0, picture[3] > 0,
              let whole = shot.cgImage(forProposedRect: nil, context: nil, hints: nil)
        else { return nil }
        let box = CGRect(x: picture[0], y: picture[1], width: picture[2], height: picture[3])
        let seen = box.intersection(CGRect(x: 0, y: 0, width: page[0], height: page[1]))
        guard !seen.isNull, seen.width * seen.height >= 0.95 * box.width * box.height else { return nil }
        // An image's rows run down from the top, as a page's do.
        let scale = CGFloat(whole.width) / page[0]
        let cut = CGRect(x: seen.minX * scale, y: seen.minY * scale, width: seen.width * scale, height: seen.height * scale)
            .integral.intersection(CGRect(x: 0, y: 0, width: whole.width, height: whole.height))
        guard let part = whole.cropping(to: cut) else { return nil }
        return NSImage(cgImage: part, size: NSSize(width: seen.width, height: seen.height))
    }

    /// What a small window of video needs, and nothing else: a way out, a way
    /// back, and, when Settings asks, a way to tuck it small. A way to stop
    /// it, and a way to step over the bit you missed. On a call, which has
    /// nothing to stop or step in, its microphone and camera instead.
    ///
    /// Out of sight until the pointer is over the window — the whole point of
    /// this window is the picture.
    final class Controls: NSView {
        var onClose: (() -> Void)?
        var onReturn: (() -> Void)?
        var onPlayPause: (() -> Void)?
        var onSkip: ((Double) -> Void)?
        var onSeek: ((Double, Bool, @escaping () -> Void) -> Void)?
        var onEnter: (() -> Void)?
        var onDevice: ((Device) -> Void)?

        /// A call's (Float.devices): what is live, and what is paused. Only
        /// ever what WebKit says, never what a press asked for: a microphone
        /// shown paused is paused.
        var devices: Tab.Capture? {
            didSet { if devices != oldValue { arrange() } }
        }

        var playing = true {
            didSet { pause.image = glyph(playing ? "pause.fill" : "play.fill", 17) }
        }

        /// How far through the video is, nought to one, and how long, in
        /// seconds: the line along the foot. Not while the line is in hand:
        /// it knows better, and the video stands still for it, not paused.
        func follow(_ through: Double, of length: Double, playing: Bool) {
            guard held == nil else { return }
            self.playing = playing
            line.length = length
            line.through = through
            // One with no end, a live stream, has nowhere to go to, and no line.
            if line.isHidden != (lineless || length <= 0) { arrange() }
        }

        private let close = NSButton()
        private let tuck = NSButton()
        private let back = NSButton()
        private let pause = NSButton()
        private let rewind = NSButton()
        private let forward = NSButton()
        private let microphone = NSButton()
        private let camera = NSButton()
        private let scrim = CAGradientLayer()
        private let line = Line()
        /// Where the line is being taken, over it.
        private let time = NSTextField(labelWithString: "")
        private var near = false
        /// Whether the pointer is over the window, where the controls show.
        var isNear: Bool { near }

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true

            // A wash at the top and bottom, so white buttons hold against a
            // bright frame of film without covering it.
            scrim.colors = [
                NSColor(white: 0, alpha: 0.45).cgColor,
                NSColor(white: 0, alpha: 0).cgColor,
                NSColor(white: 0, alpha: 0).cgColor,
                NSColor(white: 0, alpha: 0.5).cgColor,
            ]
            scrim.locations = [0, 0.28, 0.66, 1]
            scrim.opacity = 0
            layer?.addSublayer(scrim)

            dress(close, "xmark", 11, round: 15, action: #selector(pressedClose))
            dress(tuck, "minus", 11, round: 15, action: #selector(pressedMinimize))
            tuck.isHidden = !Float.minimizes
            dress(back, "arrow.up.forward", 12, round: 15, action: #selector(pressedReturn))
            dress(rewind, "gobackward.15", 15, round: 19, action: #selector(pressedRewind))
            dress(pause, "pause.fill", 17, round: 25, action: #selector(pressedPause))
            dress(forward, "goforward.15", 15, round: 19, action: #selector(pressedForward))
            dress(microphone, "mic.fill", 17, round: 22, action: #selector(pressedMicrophone))
            dress(camera, "video.fill", 16, round: 22, action: #selector(pressedCamera))
            arrange()

            line.alphaValue = 0
            line.onStep = { [weak self] seconds in self?.step(seconds) }
            addSubview(line)
            time.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
            time.textColor = .white
            time.alignment = .center
            time.wantsLayer = true
            time.layer?.backgroundColor = NSColor(white: 0.1, alpha: 0.55).cgColor
            time.layer?.cornerRadius = 7
            time.isHidden = true
            // The line itself says it to VoiceOver.
            time.setAccessibilityElement(false)
            addSubview(time)
            buttons.forEach { $0.alphaValue = 0 }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        private var buttons: [NSButton] { [close, tuck, back, rewind, pause, forward, microphone, camera] }

        private func dress(
            _ button: NSButton,
            _ symbol: String,
            _ size: CGFloat,
            round: CGFloat,
            action: Selector
        ) {
            button.image = glyph(symbol, size)
            button.isBordered = false
            button.bezelStyle = .regularSquare
            button.imagePosition = .imageOnly
            button.target = self
            button.action = action
            button.wantsLayer = true
            button.layer?.backgroundColor = NSColor(white: 0.1, alpha: 0.55).cgColor
            button.layer?.cornerRadius = round
            addSubview(button)
        }

        /// Which buttons there are: a video's or a call's, and of a call's
        /// only those for what its page uses. Tucked small, a video keeps
        /// none of its own; a call keeps both, since a microphone paused out
        /// here has to be brought back out here.
        private func arrange() {
            let small = tuckedFrom != nil, call = devices != nil
            for part in [rewind, pause, forward] { part.isHidden = small || call }
            line.isHidden = lineless || line.length <= 0
            show(microphone, devices?.microphone, "mic", 17, "Microphone")
            show(camera, devices?.camera, "video", 16, "Camera")
            close.toolTip = call ? "Close (You Stay on the Call)" : nil
            back.toolTip = call ? "Back to Tab" : nil
            for button in [close, back] { button.setAccessibilityLabel(button.toolTip) }
            needsLayout = true
        }

        /// Whether this is a window without a line, whatever it plays.
        private var lineless: Bool { tuckedFrom != nil || devices != nil }

        /// One device's button. Paused, it is struck through and turned
        /// round, dark on white: told at a glance, over any picture. In the
        /// words of the tab's own mark (CaptureSign).
        private func show(_ button: NSButton, _ state: WKMediaCaptureState?, _ symbol: String, _ size: CGFloat, _ name: String) {
            let live = state == .active
            button.isHidden = state == nil || state == WKMediaCaptureState.none
            button.image = glyph(live ? "\(symbol).fill" : "\(symbol).slash.fill", size, live ? .white : .black)
            button.layer?.backgroundColor = NSColor(white: live ? 0.1 : 1, alpha: live ? 0.55 : 0.92).cgColor
            button.toolTip = live ? "Pause \(name)" : "Resume \(name)"
            button.setAccessibilityLabel(button.toolTip)
        }

        private func glyph(_ name: String, _ size: CGFloat, _ colour: NSColor = .white) -> NSImage? {
            let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
            let look = NSImage.SymbolConfiguration(pointSize: size, weight: .medium)
                .applying(.init(paletteColors: [colour]))
            return image?.withSymbolConfiguration(look)
        }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            scrim.frame = bounds
            CATransaction.commit()

            close.frame = NSRect(x: 14, y: bounds.height - 44, width: 30, height: 30)
            tuck.frame = NSRect(x: 52, y: bounds.height - 44, width: 30, height: 30)
            back.frame = NSRect(x: bounds.width - 44, y: bounds.height - 44, width: 30, height: 30)

            let middle = bounds.midY - 25
            pause.frame = NSRect(x: bounds.midX - 25, y: middle, width: 50, height: 50)
            rewind.frame = NSRect(x: bounds.midX - 25 - 54, y: middle + 6, width: 38, height: 38)
            forward.frame = NSRect(x: bounds.midX + 25 + 16, y: middle + 6, width: 38, height: 38)

            // A call's, along the foot: in the middle they were over the face.
            let devices = [microphone, camera].filter { !$0.isHidden }
            var x = bounds.midX - (CGFloat(devices.count) * 44 + CGFloat(max(0, devices.count - 1)) * 16) / 2
            for button in devices {
                button.frame = NSRect(x: x, y: 14, width: 44, height: 44)
                x += 60
            }

            line.frame = Float.lineStrip(in: bounds)
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(
                NSTrackingArea(
                    rect: bounds,
                    options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                    owner: self
                )
            )
        }

        override func mouseEntered(with event: NSEvent) {
            strayed = false
            fade(to: 1)
            onEnter?()
        }
        override func mouseExited(with event: NSEvent) {
            NSCursor.arrow.set()
            // The line in hand goes on past the window's edge.
            strayed = held != nil
            guard !strayed else { return }
            line.lit = false
            fade(to: 0)
        }

        /// Set as the pointer moves, not by cursor rects: those are the key
        /// window's, and this one rarely is.
        override func mouseMoved(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            pointer(at: point).set()
            line.lit = onLine(point)
        }

        /// The pointer for a place in the window: over a corner that sizes
        /// it, which way; anywhere else the arrow.
        func pointer(at point: NSPoint) -> NSCursor {
            sizing(at: point).map(Float.pointer) ?? .arrow
        }

        private func fade(to value: CGFloat) {
            near = value > 0
            NSAnimationContext.runAnimationGroup { context in
                context.duration = Motion.duration(.reveal)
                buttons.forEach { $0.animator().alphaValue = value }
                line.animator().alphaValue = value
            }
            CATransaction.begin()
            CATransaction.setAnimationDuration(Motion.duration(.reveal))
            scrim.opacity = Swift.Float(value)
            CATransaction.commit()
        }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        /// Everything reaches this layer.
        ///
        /// isMovableByWindowBackground never worked here: the window's whole
        /// background is a web view, and a web view swallows every drag before
        /// the window sees it. So every gesture is taken here, above it.
        override func hitTest(_ point: NSPoint) -> NSView? {
            let inside = convert(point, from: superview)
            if near {
                for button in buttons where !button.isHidden && button.frame.contains(inside) {
                    return button
                }
            }
            return self
        }

        // MARK: - moving and sizing

        private var grab = NSPoint.zero
        private var origin = NSRect.zero
        private var stretching: Float.Corner?

        /// The corner a press at `point` would size the window by. None
        /// under a button, which is pressed instead, nor on the sliver of a
        /// docked window, which a click brings back.
        private func sizing(at point: NSPoint) -> Float.Corner? {
            guard docked == nil, superview.map({ hitTest(convert(point, to: $0)) === self }) ?? true else { return nil }
            return Float.corner(at: point, in: bounds)
        }

        /// Whether a press at `point` takes hold of the line.
        private func onLine(_ point: NSPoint) -> Bool {
            docked == nil && !line.isHidden && line.frame.contains(point)
        }

        /// Where the line was pressed, while the button is down on it.
        private var held: NSPoint?
        /// Whether it has been pulled along since, more than a click's shake.
        private var pulled = false
        /// Whether the pointer left the window with the line in hand.
        private var strayed = false
        /// Counts the line's moves, to tell an answer from before one.
        private(set) var seeks = 0
        /// One question to the page at a time, and whether the line has moved
        /// on since the one it has: a page slow to answer is not sent every
        /// step of the drag, only where it has got to.
        private var asking = false, moved = false

        /// The line to `x`, and the video with it, as it goes.
        private func seek(to x: CGFloat) {
            line.through = Float.through(at: x, along: line.frame)
            time.stringValue = Float.clock(line.through * line.length)
            let size = time.fittingSize, wide = size.width + 10
            let at = line.frame.minX + line.frame.width * line.through
            time.frame = NSRect(x: min(max(at - wide / 2, 8), bounds.width - 8 - wide).rounded(),
                                y: line.frame.maxY + 2, width: wide, height: size.height)
            time.isHidden = false
            ask()
        }

        private func ask() {
            seeks += 1
            let to = line.through * line.length
            guard pulled else { onSeek?(to, false) {}; return }
            guard !asking else { moved = true; return }
            asking = true
            moved = false
            onSeek?(to, true) { [weak self] in
                guard let self else { return }
                asking = false
                if moved, held != nil { ask() }
            }
        }

        /// Let go of, by the hand or because the window goes. A click has
        /// been where it goes since it was pressed.
        func letGoOfLine() {
            guard held != nil else { return }
            held = nil
            time.isHidden = true
            if pulled {
                pulled = false
                ask()
            }
            if strayed {
                strayed = false
                line.lit = false
                fade(to: 0)
            }
        }

        /// By VoiceOver, as far as the two buttons step.
        private func step(_ seconds: Double) {
            guard held == nil, line.length > 0 else { return }
            line.through = min(1, max(0, line.through + seconds / line.length))
            ask()
            NSAccessibility.post(element: line, notification: .valueChanged)
        }

        override func mouseDown(with event: NSEvent) {
            press(at: convert(event.locationInWindow, from: nil), pointer: NSEvent.mouseLocation)
        }

        override func mouseDragged(with event: NSEvent) {
            drag(to: NSEvent.mouseLocation)
        }

        override func mouseUp(with event: NSEvent) {
            hand = NSEvent.mouseLocation
            release()
        }

        /// The button down at `point` in the window, with the pointer at
        /// `pointer` on screen. Apart from the event, so a test can press.
        func press(at point: NSPoint, pointer: NSPoint) {
            guard let window else { return }
            // A click on the sliver of a docked window brings it back.
            if docked != nil {
                undock()
                ignoringDrag = true
                return
            }
            ignoringDrag = false
            carried = false
            stopGlide()
            caught = nil
            grab = pointer
            hand = pointer
            origin = window.frame
            stretching = sizing(at: point)
            keptAt = nil
            if stretching == nil, onLine(point) {
                held = point
                line.lit = true
                seek(to: point.x)
                return
            }
            if stretching == nil {
                // Read once a drag, not on every step of it.
                rooms = (Float.benchScreens.map { $0.map { ($0, $0) } }
                    ?? NSScreen.screens.map { ($0.frame, $0.visibleFrame) })
                    .map { (screen: $0.0, area: Float.room(frame: $0.0, visible: $0.1)) }
            }
        }

        /// The screens a drag can take the window to, read as it starts.
        private var rooms: [(screen: NSRect, area: NSRect)] = []
        /// Where the drag keeps the window, short of how far it is stretched.
        private var keptAt: NSPoint?
        /// Where the pointer was last.
        private var hand = NSPoint.zero
        /// Whether the drag has gone over an edge between two displays,
        /// where no screen holds the window until it is let go.
        private var carried = false

        /// The pointer, still down, now at `now` on screen: the window goes
        /// with it, or the corner it was pressed at does, the one across
        /// from it staying where it is.
        func drag(to now: NSPoint) {
            guard let window, !ignoringDrag else { return }
            hand = now
            if let held {
                let along = now.x - grab.x
                guard pulled || abs(along) >= 2 else { return }
                pulled = true
                return seek(to: held.x + along)
            }
            let dx = now.x - grab.x
            let dy = now.y - grab.y

            guard let corner = stretching else {
                let moved = origin.offsetBy(dx: dx, dy: dy)
                if carried { return carry(to: moved.origin) }
                // The screen the pointer is on holds it, so it follows the
                // pointer from one display to the next.
                guard let room = room() else {
                    window.setFrameOrigin(moved.origin)
                    return
                }
                let spot = Float.kept(moved, in: room.area)
                if Float.crossing(moved, kept: spot, from: room.screen, screens: rooms.map(\.screen)) {
                    return carry(to: moved.origin)
                }
                keptAt = spot
                window.setFrameOrigin(NSPoint(
                    x: spot.x + Float.stretch(moved.minX - spot.x),
                    y: spot.y + Float.stretch(moved.minY - spot.y)
                ))
                return
            }
            resize(to: Float.pulled(origin, by: corner, CGVector(dx: dx, dy: dy)), from: origin, around: corner.across(of: origin))
        }

        /// The screen the pointer is on, or else the one the window is on.
        private func room() -> (screen: NSRect, area: NSRect)? {
            let middle = window.map { NSPoint(x: $0.frame.midX, y: $0.frame.midY) } ?? hand
            return rooms.first { NSMouseInRect(hand, $0.screen, false) } ?? rooms.first { $0.screen.contains(middle) }
        }

        /// Over an edge between two displays the drag is the system's, as any
        /// window's is: only then is the part on the display the window
        /// isn't on yet drawn at all, faintly.
        private func carry(to spot: NSPoint) {
            guard let window else { return }
            let began = !carried
            carried = true
            keptAt = nil
            // On made-up screens there is no pointer for the system to
            // follow: the window is put where it would have it.
            guard Float.benchScreens == nil, let held = held(in: window) else { return window.setFrameOrigin(spot) }
            guard began else { return }
            window.setFrameOrigin(spot)
            window.performDrag(with: held)
            landWhenLetGo()
        }

        /// The pointer at the place in the window it was pressed at. The
        /// system keeps the window there under it, and the last event says
        /// where it was before the window was moved: off by as much as the
        /// edge had held it back.
        func held(in window: NSWindow) -> NSEvent? {
            NSEvent.mouseEvent(
                with: .leftMouseDragged, location: NSPoint(x: grab.x - origin.minX, y: grab.y - origin.minY),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            )
        }

        /// The system's drag doesn't say when it is over, nor does the
        /// button always come up here after one: looked for until it has.
        private func landWhenLetGo() {
            guard carried else { return }
            guard NSEvent.pressedMouseButtons & 1 == 0 else {
                let look = Timer(timeInterval: 1.0 / 60, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated { self?.landWhenLetGo() }
                }
                RunLoop.main.add(look, forMode: .common)
                return
            }
            hand = NSEvent.mouseLocation
            release()
        }

        /// The button let go. Stretched past an edge, the window springs
        /// back in, a little past where it stays, and settles; between two
        /// displays, wholly onto the one the pointer is on. Apart from the
        /// event, so a test can let go.
        func release() {
            if held != nil { return letGoOfLine() }
            if carried, let window, let room = room() {
                keptAt = Float.kept(window.frame, in: room.area)
            }
            carried = false
            if let spot = keptAt, let window, window.frame.origin != spot {
                glide(to: spot, bouncing: true)
            }
            keptAt = nil
        }

        /// Two fingers on the trackpad move the window. There is nothing to
        /// scroll here — the window holds one picture — so the gesture is free
        /// to mean the thing you actually want it to mean.
        ///
        /// And the pointer travels with it. Moving the window alone leaves the
        /// cursor behind: it drifts towards the edge, falls out, and the window
        /// stops answering mid-gesture. Carrying it keeps it at the same place
        /// in the frame, so the window can be pushed as far as the screen goes.
        override func scrollWheel(with event: NSEvent) {
            guard let window else { return }
            // Only while fingers are actually down. Letting the glide continue
            // would fling the pointer across the screen after them.
            guard event.momentumPhase == [] else { return }
            if Float.flicks { return flickWheel(with: event) }
            // Docked, and flicks turned off since: out first, where it was.
            if docked != nil { return undock() }

            let dx = event.scrollingDeltaX
            let dy = event.scrollingDeltaY
            guard dx != 0 || dy != 0 else { return }

            let spot = window.frame.origin
            window.setFrameOrigin(NSPoint(x: spot.x + dx, y: spot.y - dy))
            carryPointer(to: NSPoint(x: NSEvent.mouseLocation.x + dx, y: NSEvent.mouseLocation.y - dy))
        }

        /// The pointer, put at `spot` on screen. Never a test run's: its
        /// windows are off every screen, and the pointer is somebody's.
        private func carryPointer(to spot: NSPoint) {
            // Screen coordinates run up from the bottom, the cursor's run down
            // from the top of the first display.
            guard !Controls.staged, let ground = NSScreen.screens.first else { return }
            CGWarpMouseCursorPosition(CGPoint(x: spot.x, y: ground.frame.height - spot.y))
            // Without this the pointer and the physical trackpad stay parted
            // for a moment, and the next flick arrives from the wrong place.
            CGAssociateMouseAndMouseCursorPosition(1)
        }

        /// A test run's window, off every screen, with no pointer over it.
        private static var staged: Bool { Float.benchAway != nil || Float.benchScreens != nil || Store.testing }

        /// Two fingers flick the window to a corner, as in Dia and Arc: a
        /// swipe up takes it to the top on the side it is on, a swipe left to
        /// the left at the height it is at, a diagonal one to that corner —
        /// one move a swipe, however long the swipe. Dragging it anywhere is
        /// still the click's.
        ///
        /// Until it flies, the window is under the fingers, point for point,
        /// and a swipe too short to be a flick leaves it where they put it:
        /// a corner is rarely quite where a video is wanted, and with flicks
        /// on there was no way to move it a little but to click and drag.
        private var swipe: CGVector = .zero
        private var flicked = false
        /// Whether this swipe has the window under the fingers. Not one at a
        /// docked window, nor at one on its way that it didn't catch.
        private var placing = false
        /// The flight the fingers laid on the window stopped it in, until
        /// they lift: let be, it goes on.
        private var caught: Flight?
        /// Where the fingers had got to lately, for how fast they were going
        /// as they let go (fingerSpeed).
        private var trail: [(at: CFTimeInterval, swipe: CGVector)] = []
        /// Where the pointer was as the swipe began. It rides with the
        /// window while it is placed, so that the window stays the one the
        /// fingers are talking to, and is put back as the window flies off,
        /// which leaves it where a flick always left it.
        private var pointerFrom: NSPoint = .zero
        /// For a wheel, which has no gesture to belong to: one flick a turn.
        private var lastWheelFlick = Date.distantPast

        private func flickWheel(with event: NSEvent) {
            // Which way the fingers went, on screen: with natural scrolling
            // the deltas run with the fingers, without it against them.
            let sign: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
            let step = CGVector(dx: sign * event.scrollingDeltaX, dy: -sign * event.scrollingDeltaY)

            if event.phase == [] {
                // A mouse's wheel: every turn is a flick, a moment apart.
                guard Date().timeIntervalSince(lastWheelFlick) > 0.4, step != .zero else { return }
                lastWheelFlick = Date()
                if docked != nil {
                    if inward(step) { undock() }
                } else if let side = against(), outward(step, from: side) {
                    dock(side)
                } else {
                    flick(step)
                }
                return
            }
            // Two fingers laid on the trackpad, before they move.
            if event.phase.contains(.mayBegin) { return catchFlight() }
            if event.phase.contains(.began) {
                catchFlight()
                trail = []
                swipe = .zero
                flicked = false
                pulling = nil
                sinking = false
                pullFrom = window?.frame.origin ?? .zero
                placing = docked == nil && flight == nil
                pointerFrom = NSEvent.mouseLocation
            }
            swipe.dx += step.dx
            swipe.dy += step.dy
            let lifted = event.phase.contains(.ended) || event.phase.contains(.cancelled)
            // By when the event was, not when it is read: several read at
            // once, after a wait, are not a fast hand. A made-up one has no
            // time of its own.
            let now = event.timestamp > 0 ? event.timestamp : CACurrentMediaTime()
            if !lifted { trail.append((now, swipe)) }
            trail.removeAll { now - $0.at > 0.08 }

            // Docked: a swipe back towards the middle brings it out.
            if docked != nil {
                if !flicked, inward(swipe), abs(swipe.dx) > 24 || lifted {
                    flicked = true
                    undock()
                }
                if lifted {
                    swipe = .zero
                    flicked = false
                }
                return
            }

            // Against a side, and swiped at it: it gives, heavily, under the
            // fingers, and on lifting either goes into the side — only a
            // sliver left — or springs back out. The side it was against as
            // the swipe began: placed, it is wherever the fingers have it.
            let side = against(placing ? rest : nil)
            if pulling == nil, !flicked, let side, outward(swipe, from: side), abs(swipe.dx) > 6 {
                pulling = side
                if placing { carryPointer(to: pointerFrom) }
                placing = false
                // A spring still settling from the last one would pull the
                // other way, a frame at a time.
                stopGlide()
            }
            if pulling != nil {
                window?.setFrameOrigin(NSPoint(x: pullFrom.x + swipe.dx * Controls.give, y: pullFrom.y))
                // It gives so heavily that far enough can't be seen.
                if docks != sinking {
                    sinking = docks
                    Touch.tap(sinking ? .latch : .unlatch)
                }
                // The window moves out from under the pointer as it gives, and
                // the fingers lifting can then be told to whatever is under
                // it instead: if nothing more comes, the pull is over anyway.
                settling?.cancel()
                let settle = DispatchWorkItem { [weak self] in self?.letGo() }
                settling = settle
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: settle)
                if lifted {
                    // At the window's own speed, a third of the fingers'.
                    pace = CGVector(dx: fingerSpeed().dx * Controls.give, dy: 0)
                    letGo()
                }
                return
            }
            // Read from the whole swipe, as the fingers lift: a swipe often
            // sets off along one side before it turns diagonal, and read
            // early it went the wrong way. A long one doesn't wait.
            if !flicked, Float.flies(swipe, lifted: lifted) {
                flicked = true
                // To the corner it would have gone to from where it rested.
                let from = placing ? rest : nil
                if placing {
                    carryPointer(to: pointerFrom)
                    // Away from where the fingers have it by now, and on at
                    // their speed: from rest, it stopped as it was let go.
                    window?.setFrameOrigin(NSPoint(x: pullFrom.x + swipe.dx, y: pullFrom.y + swipe.dy))
                    pace = fingerSpeed()
                }
                placing = false
                flick(swipe, from: from)
            } else if placing, !flicked, !(side.map { outward(swipe, from: $0) } ?? false) {
                // Not at the side it is against: the first of a pull at it
                // would move it out, and the pull then take it back.
                window?.setFrameOrigin(NSPoint(x: pullFrom.x + swipe.dx, y: pullFrom.y + swipe.dy))
                carryPointer(to: NSPoint(x: pointerFrom.x + swipe.dx, y: pointerFrom.y + swipe.dy))
            }
            if lifted {
                // Caught and let be: on to where it was going. Two fingers
                // that only rested a moment would otherwise leave it halfway.
                // Moved at all, it is where they put it.
                if let caught, swipe == .zero { glide(to: caught.to, bouncing: caught.bounces) }
                caught = nil
                swipe = .zero
                flicked = false
                placing = false
            }
        }

        /// Fingers laid on the window while it flies catch it: it stands
        /// still under them, to be placed or flung on from there. Not on its
        /// way into a side, which a swipe brings it back from. Nor once it
        /// has flown out from under the pointer it leaves behind: it would
        /// stop where the rest of the gesture may not reach it.
        private func catchFlight() {
            guard let flight, docked == nil, let window,
                  Controls.staged || window.frame.contains(NSEvent.mouseLocation) else { return }
            stopGlide()
            caught = flight
        }

        /// How fast the fingers were going over their last moves, on screen.
        private func fingerSpeed() -> CGVector {
            CGVector(
                dx: SpaceSwipe.speed(over: trail.map { (at: $0.at, x: $0.swipe.dx) }),
                dy: SpaceSwipe.speed(over: trail.map { (at: $0.at, x: $0.swipe.dy) })
            )
        }

        /// The window where it was as the swipe began.
        private var rest: NSRect? {
            window.map { NSRect(origin: pullFrom, size: $0.frame.size) }
        }

        // Docking at a side, as in Dia: a strong swipe at the side the window
        // is against slides it off, leaving a sliver to bring it back by.
        enum Side { case left, right }
        private(set) var docked: Side?
        /// Where it was before it docked: where it goes back to.
        private(set) var dockedFrom: NSPoint?
        private var pulling: Side?
        /// Whether the hand has been told that letting go docks it.
        private var sinking = false
        /// Pulled far enough at the side that letting go puts it in there.
        private var docks: Bool {
            pulling.map { outward(swipe, from: $0) && abs(swipe.dx) >= Controls.dockAt } ?? false
        }
        private var pullFrom: NSPoint = .zero
        private var ignoringDrag = false
        /// How much of it stays on screen, docked.
        static let sliver: CGFloat = 10
        /// How far the fingers go at the side before letting go docks it.
        static let dockAt: CGFloat = 90
        /// How much the window gives under the fingers while pulled at a side.
        static let give: CGFloat = 0.35

        /// The usable part of the screen the window is on.
        private var area: NSRect? {
            if let made = Float.benchScreens, let window {
                let middle = NSPoint(x: window.frame.midX, y: window.frame.midY)
                return made.first { $0.contains(middle) } ?? made.first
            }
            return (window?.screen ?? NSScreen.main)?.visibleFrame
        }

        /// The side the window is up against, if it is, and if it can go
        /// into it. `at`: where it was, for one moved since.
        private func against(_ at: NSRect? = nil) -> Side? {
            guard let frame = at ?? window?.frame, let area else { return nil }
            let screens = Float.benchScreens ?? NSScreen.screens.map(\.frame)
            if frame.maxX >= area.maxX - 16,
               Float.dockable(frame, right: true, in: area, screens: screens) { return .right }
            if frame.minX <= area.minX + 16,
               Float.dockable(frame, right: false, in: area, screens: screens) { return .left }
            return nil
        }

        /// Clearly sideways, and at that side.
        private func outward(_ way: CGVector, from side: Side) -> Bool {
            abs(way.dx) > abs(way.dy) * 1.2 && (side == .right ? way.dx > 0 : way.dx < 0)
        }

        /// Back towards the middle from the side it is docked at.
        private func inward(_ way: CGVector) -> Bool {
            guard let docked else { return false }
            return abs(way.dx) > abs(way.dy) && (docked == .right ? way.dx < 0 : way.dx > 0)
        }

        private var settling: DispatchWorkItem?

        /// A pull at a side over: into the side, or back out.
        private func letGo() {
            settling?.cancel()
            settling = nil
            // Caught as it came back out, and pulled again: its place is
            // still the one it was on its way to, not where it was caught.
            if pulling != nil, let caught, caught.bounces { pullFrom = caught.to }
            guard let side = pulling else { return }
            if docks {
                dock(side, from: pullFrom)
            } else {
                glide(to: pullFrom, bouncing: true)
            }
            pulling = nil
            sinking = false
            swipe = .zero
            flicked = false
        }

        private func dock(_ side: Side, from origin: NSPoint? = nil) {
            guard let window, let area else { return }
            dockedFrom = origin ?? window.frame.origin
            docked = side
            glide(to: Float.docked(window.frame, right: side == .right, in: area, sliver: Controls.sliver))
        }

        private func undock() {
            guard let window else { return }
            let back = dockedFrom ?? window.frame.origin
            docked = nil
            dockedFrom = nil
            glide(to: back, bouncing: true)
        }

        /// To the corner the swipe points at, a margin in from the edges of
        /// the screen's usable part. `from`: where the window was before
        /// the swipe placed it, which is what the corner is read from.
        private func flick(_ way: CGVector, from: NSRect? = nil) {
            guard let window, let area else { return }
            let target = Float.corner(for: from ?? window.frame, in: area, toward: way)
            guard target != window.frame.origin else { return stopGlide() }
            glide(to: target)
        }

        // The glide, a frame at a time off the display's own refresh — 120
        // a second on a ProMotion screen, where AppKit's window animation
        // stepped at 60 — on a spring (Flight).
        private var gliding: CADisplayLink?
        /// The flight under way, for a test to follow.
        private(set) var flight: Flight?
        /// How fast the window goes by itself, or is let go of: what the
        /// next flight sets off at. Nothing while it stands still.
        private var pace: CGVector = .zero

        private func glide(to target: NSPoint, bouncing: Bool = false) {
            guard let window else { return }
            caught = nil
            // Under Reduce Motion it is simply there, as the rows are after
            // a swipe between spaces.
            guard !Motion.reduced else {
                stopGlide()
                window.setFrameOrigin(target)
                return
            }
            flight = Flight(to: target, from: window.frame.origin, speed: pace, start: CACurrentMediaTime(), bounces: bouncing)
            if window.screen == nil {
                // On no screen — the bench's window, off every one — there
                // is no display to keep time by: a clock does instead.
                ticking = ticking ?? Timer.scheduledTimer(withTimeInterval: 1.0 / 120, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.glideStep() }
                }
            } else if gliding == nil {
                let link = displayLink(target: self, selector: #selector(glideStep(_:)))
                // As fast as the screen goes, as the rows are (SwipeGlide):
                // left to choose, the system steps it at 60 or less.
                link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
                link.add(to: .main, forMode: .common)
                gliding = link
            }
        }

        private var ticking: Timer?

        /// Where it is to be as the frame is shown, not as it is asked for.
        @objc private func glideStep(_ link: CADisplayLink) { glideStep(at: link.targetTimestamp) }

        /// Apart from the display, so a test can step it.
        func glideStep(at now: CFTimeInterval = CACurrentMediaTime()) {
            guard let window, let flight else { stopGlide(); return }
            let (place, speed, there) = flight.at(now)
            window.setFrameOrigin(place)
            pace = speed
            if there { stopGlide() }
        }

        private func stopGlide() {
            gliding?.invalidate()
            gliding = nil
            ticking?.invalidate()
            ticking = nil
            flight = nil
            pace = .zero
        }

        /// A pinch sizes it about the pointer: whatever is under your fingers
        /// stays under your fingers, and the rest grows away from it. Sizing
        /// about the centre instead makes the picture slide sideways under a
        /// hand that never moved, which is what felt wrong.
        private var pinching: CGFloat = 0
        /// How wide the pinch has the window, to a fraction of a point. The
        /// window's own width is in whole points: taken from that, a fine
        /// step was a whole point or nothing.
        private var pinchedTo: CGFloat = 0
        /// Whether the page in the window keeps its size whatever the
        /// window's (see Float.kept, Float.laid): a pinch is then taken in
        /// fine steps.
        var fine = false

        override func magnify(with event: NSEvent) {
            // Docked, only a sliver of it is on screen: nothing there to
            // size, and sizing it would pull part of it back out at the side.
            guard let window, docked == nil else { return }
            if event.phase.contains(.began) {
                pinching = 0
                // Flung, and caught by the two fingers that now pinch it: it
                // doesn't set off again under them as the scroll that began
                // with them is called off.
                if (caught ?? flight)?.bounces == false {
                    stopGlide()
                    caught = nil
                }
            }
            pinching += event.magnification

            // Every event would mean a window resize, a web view relayout and a
            // video re-fit sixty times a second, which is the stutter: taken
            // in steps (see Float.coarsePinch). What is left of a pinch as
            // the fingers lift is taken too: without it the smallest pinch
            // did nothing, and none ended quite where the fingers had it.
            let over = !event.phase.isDisjoint(with: [.ended, .cancelled])
            guard abs(pinching) > (fine ? Float.finePinch : Float.coarsePinch) || (over && pinching != 0) else { return }
            // From the window as it is, unless it is where the last step
            // left it: at its least or its most, it is held there.
            if abs(pinchedTo - window.frame.width) > 1 { pinchedTo = window.frame.width }
            pinchedTo *= 1 + pinching
            pinching = 0
            // About the pointer, which a test run's window has none over.
            let hand = NSEvent.mouseLocation
            resize(
                to: pinchedTo,
                from: window.frame,
                around: window.frame.contains(hand) ? hand : NSPoint(x: window.frame.midX, y: window.frame.midY)
            )
        }

        private func resize(to width: CGFloat, from was: NSRect, around anchor: NSPoint? = nil) {
            guard let window, was.width > 0 else { return }
            // Not display: true — asking for an immediate redraw on every step
            // is what makes a live resize stutter. The next frame is soon
            // enough.
            window.setFrame(
                Float.whole(Float.sized(was, to: width, around: anchor, shape: window.aspectRatio, least: window.minSize.width,
                                        within: area?.size ?? NSSize(width: 1600, height: 1000))),
                display: false
            )
        }

        /// The frame before it was tucked, so closing remembers that size,
        /// and a click on the button brings it back.
        private(set) var tuckedFrom: NSRect?
        private var tuckedMin: NSSize?

        /// The minimize button, when Settings has it on. Off, and already
        /// tucked: it comes back out, and the button goes.
        func offerMinimize(_ on: Bool) {
            tuck.isHidden = !on
            if !on, tuckedFrom != nil { untuck() }
        }

        /// For the bench, which has no pointer: the button's own action.
        func benchMinimize() {
            offerMinimize(true)
            pressedMinimize()
        }

        private func tuckAway() {
            guard let window, tuckedFrom == nil, window.frame.width > 230 else { return }
            tuckedFrom = window.frame
            tuckedMin = window.minSize
            let wide: CGFloat = 220
            let tall = wide * window.frame.height / max(window.frame.width, 1)
            window.minSize = NSSize(width: wide, height: tall)
            var target = NSRect(x: window.frame.maxX - wide, y: window.frame.minY, width: wide, height: tall)
            if let area {
                target.origin.x = min(max(area.minX, target.minX), area.maxX - wide)
                target.origin.y = min(max(area.minY, target.minY), area.maxY - tall)
            }
            tuck.image = glyph("plus", 11)
            arrange()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = Motion.tuck
                window.animator().setFrame(target, display: false)
            }
        }

        private func untuck() {
            guard let window, let home = tuckedFrom else { return }
            let min = tuckedMin ?? NSSize(width: 260, height: 146)
            tuckedFrom = nil
            tuckedMin = nil
            tuck.image = glyph("minus", 11)
            arrange()
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = Motion.tuck
                window.animator().setFrame(home, display: false)
            }, completionHandler: {
                window.minSize = min
            })
        }

        @objc private func pressedMinimize() {
            if tuckedFrom != nil { untuck() } else { tuckAway() }
        }

        @objc private func pressedClose() { onClose?() }
        @objc private func pressedReturn() { onReturn?() }
        @objc private func pressedRewind() { onSkip?(-15) }
        @objc private func pressedForward() { onSkip?(15) }
        @objc private func pressedMicrophone() { onDevice?(.microphone) }
        @objc private func pressedCamera() { onDevice?(.camera) }
        @objc private func pressedPause() {
            playing.toggle()
            onPlayPause?()
        }

        /// How far through, along the foot. Quiet enough to ignore, until
        /// the pointer is on it. A press on it is the controls' to take, as
        /// every other is.
        final class Line: NSView {
            var through: Double = 0 {
                didSet { if through != oldValue { place() } }
            }
            /// How long the video is, in seconds; nought for one with no end.
            var length: Double = 0
            /// Thicker, under the pointer and in the hand.
            var lit = false {
                didSet { if lit != oldValue { place(moving: true) } }
            }
            /// VoiceOver's step along it, in seconds.
            var onStep: ((Double) -> Void)?

            private let track = CALayer(), done = CALayer()

            override init(frame: NSRect) {
                super.init(frame: frame)
                wantsLayer = true
                track.backgroundColor = NSColor(white: 1, alpha: 0.3).cgColor
                done.backgroundColor = NSColor(white: 1, alpha: 0.9).cgColor
                track.masksToBounds = true
                track.addSublayer(done)
                layer?.addSublayer(track)
                setAccessibilityElement(true)
                setAccessibilityRole(.slider)
                setAccessibilityLabel("Position")
                setAccessibilityOrientation(.horizontal)
                setAccessibilityMinValue(0)
                setAccessibilityMaxValue(1)
            }

            @available(*, unavailable)
            required init?(coder: NSCoder) { fatalError() }

            override func layout() {
                super.layout()
                place()
            }

            private func place(moving: Bool = false) {
                let tall: CGFloat = lit ? 7 : 3
                CATransaction.begin()
                CATransaction.setDisableActions(!moving || Motion.duration(.quick) == 0)
                CATransaction.setAnimationDuration(Motion.duration(.quick))
                CATransaction.setAnimationTimingFunction(Motion.timing(.quick))
                track.frame = NSRect(x: 0, y: bounds.midY - tall / 2, width: bounds.width, height: tall)
                track.cornerRadius = tall / 2
                done.frame = NSRect(x: 0, y: 0, width: bounds.width * through, height: tall)
                CATransaction.commit()
            }

            override func hitTest(_ point: NSPoint) -> NSView? { nil }

            override func accessibilityValue() -> Any? { through }
            override func accessibilityValueDescription() -> String? {
                "\(Float.clock(through * length)) of \(Float.clock(length))"
            }
            override func accessibilityPerformIncrement() -> Bool { onStep?(15); return true }
            override func accessibilityPerformDecrement() -> Bool { onStep?(-15); return true }
        }
    }
}

/// Sites people go to to watch, where the site card offers Don't Float
/// Videos Here even before anything plays (SiteCard's `grounded`).
///
/// It no longer decides what floats on its own: Isolate.real does, on any
/// site, by the video itself (heard, big enough, longer than a loop, not a
/// preview). Only these sites' videos floated before, and Video.js, Plyr or
/// a broadcaster's own player stayed in their tab (idea 1248).
enum Players {
    /// A host suffix, and for a few shops that also stream, the path that
    /// separates the film from the product page.
    private static let known: [(host: String, path: String?)] = [
        ("youtube.com", nil), ("youtu.be", nil), ("netflix.com", nil),
        ("primevideo.com", nil), ("amazon.com", "/gp/video"), ("amazon.fr", "/gp/video"),
        ("amazon.co.uk", "/gp/video"), ("amazon.de", "/gp/video"),
        ("disneyplus.com", nil), ("tv.apple.com", nil), ("twitch.tv", nil),
        ("vimeo.com", nil), ("dailymotion.com", nil), ("max.com", nil), ("hbomax.com", nil),
        ("canalplus.com", nil), ("mycanal.fr", nil), ("arte.tv", nil), ("france.tv", nil),
        ("tf1.fr", nil), ("6play.fr", nil), ("crunchyroll.com", nil), ("plex.tv", nil),
        ("peacocktv.com", nil), ("hulu.com", nil), ("paramountplus.com", nil),
        ("molotov.tv", nil), ("ocs.fr", nil), ("mubi.com", nil), ("criterionchannel.com", nil),
        ("ted.com", nil), ("nebula.tv", nil), ("curiositystream.com", nil),
    ]

    /// Hosts a test run's bench counts as players' (see `film float` in
    /// Bench.swift). Empty everywhere else.
    static var benchHosts: Set<String> = []

    static func knows(_ url: URL?) -> Bool {
        guard let url, let host = url.host()?.lowercased() else { return false }
        if benchHosts.contains(host) { return true }
        let path = url.path().lowercased()
        return known.contains { entry in
            guard host == entry.host || host.hasSuffix("." + entry.host) else { return false }
            guard let needle = entry.path else { return true }
            return path.hasPrefix(needle)
        }
    }
}

/// Sites whose videos never float out on their own: the site card's Don't
/// Float Videos Here (#267). Only switching tabs or apps is held back; ⇧⌘P
/// still lifts one by hand. Kept by host, as a site's sound is, and
/// forgotten with the other site choices (Browser.forgetCaptureChoices).
enum Grounded {
    static let prefix = "nofloat."

    static func holds(_ host: String) -> Bool {
        Store.settings.bool(forKey: prefix + host)
    }

    /// Off keeps nothing, as Autoplay's does.
    static func set(_ on: Bool, for host: String) {
        if on {
            Store.settings.set(true, forKey: prefix + host)
        } else {
            Store.settings.removeObject(forKey: prefix + host)
        }
    }
}

/// A panel that takes key status without bringing the whole app forward.
///
/// Borderless windows refuse to become key by default, and a window that never
/// becomes key is a window the system stops routing gestures to.
private final class Panel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    /// A pinch over it, whichever window macOS sent it to (see Float.steer).
    var onPinch: ((NSEvent) -> Void)?
}

/// A part of a page, or all of it, shown at whatever size this view is. The
/// page inside keeps the size it has; this view's own points are the
/// page's, `showing` of them across and down from its corner, however large
/// it is in the window. Sizing the window changes how large a point of the page
/// is drawn and nothing else: WebKit is never asked to lay the page out
/// again.
private final class Cutout: NSView {
    private let showing: NSSize

    init(frame: NSRect, showing: NSSize) {
        self.showing = showing
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        // The page stays where it was put, whatever size this is.
        autoresizesSubviews = false
        show()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// A view given a new size keeps its scale, and so shows more or less
    /// of what is in it: the same part is asked for again.
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        show()
    }

    /// The part, whole and in the middle, a point of it as wide as it is
    /// tall: a window not quite the part's shape, as one in whole points
    /// rarely is, shows a sliver more of the black around it and never the
    /// picture squashed.
    private func show() {
        guard frame.width > 0, frame.height > 0, showing.width > 0, showing.height > 0 else { return }
        let by = min(frame.width / showing.width, frame.height / showing.height)
        let seen = NSSize(width: frame.width / by, height: frame.height / by)
        setBoundsSize(seen)
        setBoundsOrigin(NSPoint(x: (showing.width - seen.width) / 2, y: (showing.height - seen.height) / 2))
    }
}

/// Waits for a page moved between the tab and the floating window to settle
/// where it now is (`Isolate.fits` going out, `Isolate.off` coming back), so
/// that what covers it meanwhile comes off once, onto the page as it will
/// stay. The page is asked as often as the screen draws, one question at a
/// time, since an answer from JavaScript comes back once and not when
/// something changes; and whatever it says, the wait is over at the limit.
@MainActor
final class Settling {
    private var clock: Timer?
    private var then: (() -> Void)?
    private var asking = false
    private var drawn = false

    func watch(_ web: WKWebView, within limit: TimeInterval, then: @escaping () -> Void) {
        stop()
        self.then = then
        let began = CACurrentMediaTime()
        let clock = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self, weak web] timer in
            MainActor.assumeIsolated {
                guard let self, self.clock === timer else { return }
                guard let web, CACurrentMediaTime() - began < limit else { return self.end() }
                // The page is drawn as it will stay: only the videos' own
                // pictures are left to catch up, which this side can see.
                if self.drawn {
                    if Settling.picturesFit(web) { self.end() }
                    return
                }
                guard !self.asking else { return }
                self.asking = true
                web.evaluateInSearch(Isolate.settled) { answer in
                    MainActor.assumeIsolated {
                        guard self.clock === timer else { return }
                        guard (answer as? Bool) == true else {
                            self.asking = false
                            return
                        }
                        // Laid out as it will stay, and drawn so by the page;
                        // over once that frame is on screen too, video and
                        // all. Nothing more is asked meanwhile.
                        Settling.afterDrawing(web) {
                            guard self.clock === timer else { return }
                            self.drawn = true
                            if Settling.picturesFit(web) { self.end() }
                        }
                    }
                }
            }
        }
        // Common modes: a landing begun by a click in the floating window is
        // still waited for while the pointer holds something down.
        RunLoop.main.add(clock, forMode: .common)
        self.clock = clock
    }

    /// Once the page's view has shown what the page has drawn so far: WebKit
    /// draws in the page's own process and hands it to this one a moment
    /// later. At once where WebKit has no way to say.
    private static func afterDrawing(_ web: WKWebView, _ then: @escaping () -> Void) {
        let selector = NSSelectorFromString("_doAfterNextPresentationUpdate:")
        guard web.responds(to: selector) else { return then() }
        typealias Call = @convention(c) (AnyObject, Selector, @escaping @convention(block) () -> Void) -> Void
        unsafeBitCast(web.method(for: selector), to: Call.self)(web, selector) {
            MainActor.assumeIsolated { Web.keepPastCallback(web); then() }
        }
    }

    /// Whether every video in the page is drawn at the size it is shown.
    /// WebKit draws a video's picture in another of its processes, into a
    /// layer of its own inside the room the page gives it, and when the
    /// room changes size it stretches the old picture to fill it until that
    /// process draws again at the new size, a third of a second on. A
    /// player that keeps its video small for longer than that while it
    /// finds its feet (landing, Isolate.off) has its picture redrawn small,
    /// and then stretched back up: blurred, or in part of its room, until
    /// drawn once more. The layers are WebKit's own and unnamed outside it,
    /// so where they can't be found there is nothing to wait for.
    private static func picturesFit(_ web: WKWebView) -> Bool {
        func fits(_ layer: CALayer) -> Bool {
            if String(describing: type(of: layer)) == "WebAVPlayerLayer" {
                for host in layer.sublayers ?? [] where String(describing: type(of: host)) == "CALayerHost" {
                    if abs(host.bounds.width - layer.bounds.width) > 2 || abs(host.bounds.height - layer.bounds.height) > 2 {
                        return false
                    }
                }
            }
            return (layer.sublayers ?? []).allSatisfy(fits)
        }
        return web.layer.map(fits) ?? true
    }

    /// Over now, whatever the page says: what was waiting is done.
    func end() {
        let then = self.then
        stop()
        then?()
    }

    /// Over, and nothing done: whatever was covered went with its window.
    func stop() {
        clock?.invalidate()
        clock = nil
        then = nil
        asking = false
        drawn = false
    }
}

enum Isolate {
    /// The videos WebKit paused itself as the page went out of sight, for
    /// `on` and NativePiP to take for playing. WebKit pauses a silent video
    /// the moment nobody can see its page, and plays it again once somebody
    /// can. Another desktop hides the window at once, and by the time Search
    /// hears it has been left (Browser.appLeft) a muted video is paused, so
    /// nothing floated; another app leaves the window on screen and the
    /// video playing. Taken out all the same, it plays again in the little
    /// window, or in picture in picture. One paused while the page could be
    /// seen was paused by hand, and stays where it is.
    static let watch = """
    (function () {
      if (window.__officeFloatUnseen) return;
      var stopped = new WeakSet();
      document.addEventListener('pause', function (e) {
        if (e.isTrusted && document.visibilityState === 'hidden') stopped.add(e.target);
      }, true);
      // Seen again: WebKit has played its own again by now, and one still
      // paused was paused by hand while out of sight, with the media keys.
      document.addEventListener('visibilitychange', function () {
        if (document.visibilityState === 'visible') stopped = new WeakSet();
      }, true);
      window.__officeFloatUnseen = function (v) { return v.paused && stopped.has(v); };
      // The videos heard playing, for `real`: one muted since still counts.
      var heard = new WeakSet();
      function listen(e) {
        var v = e.target;
        if (v && v.tagName === 'VIDEO' && !v.paused && !v.muted && v.volume > 0) heard.add(v);
      }
      ['play', 'playing', 'volumechange'].forEach(function (name) {
        document.addEventListener(name, listen, true);
      });
      window.__officeFloatHeard = function (v) { return heard.has(v) || (!v.muted && v.volume > 0); };
    })();
    """

    /// Which videos float out on their own, set just before `on` looks
    /// (Browser.lift, NativePiP.script): one somebody is watching, and not
    /// whatever else plays on the page. YouTube's home page plays a muted
    /// preview of the thumbnail under the pointer, and leaving the tab
    /// floated that, then a black window once the preview ended (idea 923).
    /// As Safari (main content: audio, about 400×300 or more) and Chrome or
    /// Arc (audible in the last two seconds, unmuted) ask: heard, now or
    /// earlier and muted since by hand; big enough to be watched; longer
    /// than a loop; and not a preview in a link or a thumbnail. ⇧⌘P sets
    /// nothing and still lifts any video playing.
    ///
    /// On a call (Call), never your own picture. And leaving its tab, the
    /// picture of somebody else floats heard or not, at any size but a
    /// speck: call sites play it muted, with the sound somewhere else.
    static let real = """
    (function (call) {
    window.__officeFloatOnly = function (v) {
      var theirs = call && window.__officeFloatTheirs ? window.__officeFloatTheirs(v) : null;
      if (theirs === false) return false;
      if (theirs && call === 'leaving') {
        var box = v.getBoundingClientRect();
        return v.videoWidth > 0 && box.width * box.height >= 96 * 54
          && v.srcObject.getVideoTracks().some(function (t) { return !t.muted && t.readyState === 'live'; })
          && (!v.checkVisibility || v.checkVisibility({ opacityProperty: true, visibilityProperty: true }));
      }
      var heard = window.__officeFloatHeard ? window.__officeFloatHeard(v) : (!v.muted && v.volume > 0);
      if (!heard) return false;
      if (isFinite(v.duration) && v.duration > 0 && v.duration < 10) return false;
      var b = v.getBoundingClientRect();
      if (v.videoWidth > 0 && b.width > 0 && b.height > 0 && b.width * b.height < 320 * 180) return false;
      for (var up = v; up && up !== document.body && up !== document.documentElement; up = up.parentElement) {
        if (up !== v && up.tagName === 'A' && up.hasAttribute('href')) return false;
        var name = up.tagName + ' ' + (up.id || '') + ' ' + (typeof up.className === 'string' ? up.className : '');
        if (/(^|[\\s_-])(preview|thumbnail)(?=$|[\\s_-])/i.test(name) || /(^|[\\s_-])(preview|thumbnail)[A-Z]/.test(name)) return false;
      }
      return true;
    };
    })(window.__officeFloatCall);
    """

    /// A page on a call, camera or microphone in use, as its video is looked
    /// for: its tab left, or anything else (another app, another window, by
    /// hand), where a video floats as it would with no call.
    enum Call: String { case leaving, other }

    /// Said to the page just before `real` and `on`. What tells the pictures
    /// of a call apart comes with it: only a page on a call needs it.
    static func asking(_ call: Call?) -> String {
        guard let call else { return "window.__officeFloatCall = null;" }
        return theirs + "\nwindow.__officeFloatCall = '\(call.rawValue)';"
    }

    private static let theirs = """
    // Whose picture a video of a call shows: somebody else's (true), or one
    // of this page's own (false). Null for a video that isn't live, a film.
    // Told by the track. WebKit names one that came over a connection
    // "remote video", and one from here after its camera; a camera blurred
    // or drawn on first is a canvas's or a generator's, and named for that.
    // Anything not known to be somebody else's counts as your own. Nor one
    // shown mirrored, as only your own is, sent back by the site or not.
    window.__officeFloatTheirs = function (v) {
      var stream = v.srcObject;
      if (!stream || !stream.getVideoTracks) return null;
      var tracks = stream.getVideoTracks();
      for (var i = 0; i < tracks.length; i++) {
        if (tracks[i].label !== 'remote video' || tracks[i].getSettings().deviceId) return false;
      }
      var mirrored = false;
      for (var up = v; up; up = up.parentElement) {
        var look = getComputedStyle(up);
        var m = look.transform && look.transform !== 'none' ? new DOMMatrix(look.transform) : null;
        if (m && m.m11 * m.m22 - m.m12 * m.m21 < 0) mirrored = !mirrored;
        var by = (look.scale || '').split(' ').map(parseFloat);
        if (by.length > 1 && by[0] * by[1] < 0) mirrored = !mirrored;
      }
      return tracks.length > 0 && !mirrored;
    };
    """

    /// `on`, for a video floating out on its own: only one of the `real`.
    static let quietly = real + on

    /// Whether the floated video has gone: taken out of the page, emptied
    /// of its source, hidden with its player, or ended a while ago with
    /// nothing after it. YouTube's preview ended and went, and the window
    /// held the page's black (idea 923). A second's grace for a player
    /// swapping one video for the next (Isolate.on puts the mark back), and
    /// ten after an end, for a player's "up next" to begin.
    static let gone = """
    (function () {
      if (!document.documentElement.classList.contains('office-floating')) {
        window.__officeFloatGone = null;
        return false;
      }
      var art = !!window.__officeFloatArt, theirs = window.__officeFloatCalling;
      function shows(v) {
        return v.isConnected && !v.error && (v.currentSrc || v.srcObject) && v.readyState > 0
          && (art || v.getClientRects().length > 0);
      }
      var v = document.querySelector('video[data-office-float]'), why = null;
      if (!v || !shows(v) || (theirs && !theirs(v))) why = 'gone';
      // Nothing comes up next on a call: hung up, it has only stopped.
      else if (v.ended) why = theirs ? 'gone' : 'ended';
      if (why) {
        var all = document.querySelectorAll('video');
        for (var i = 0; i < all.length; i++) {
          var one = all[i];
          if (one !== v && !one.paused && !one.ended && one.readyState >= 2 && shows(one) && (!theirs || theirs(one))) { why = null; break; }
        }
      }
      var was = window.__officeFloatGone;
      if (!why) { window.__officeFloatGone = null; return false; }
      if (!was || was.why !== why) { window.__officeFloatGone = { why: why, since: Date.now() }; return false; }
      return Date.now() - was.since >= (why === 'ended' ? 10000 : 1000);
    })();
    """

    /// Everything but the video, out of the way. Visibility is inherited, so
    /// hiding the body and turning it back on for the video alone leaves the
    /// player's own machinery running untouched — which is what keeps the
    /// stream alive where cutting the DOM about would kill it.
    static let on = """
    (function () {
      var videos = document.querySelectorAll('video');
      var unseen = window.__officeFloatUnseen || function () { return false; };
      // Floating out on its own, only a video somebody watches (see real).
      var only = window.__officeFloatOnly;
      window.__officeFloatOnly = null;
      // On a call, by hand too, your own picture only where there is no
      // other to float.
      var theirs = window.__officeFloatCall && window.__officeFloatTheirs, mine = null, own = 0;
      window.__officeFloatCall = null;
      // A video with a picture to show, before one without: YouTube Music
      // plays a song through a video that is hidden, or has no picture at
      // all, and shows the album's cover beside it. Floated as a video, the
      // window showed whatever of the player was left, its buttons and tabs.
      function pictured(v) {
        var b = v.getBoundingClientRect();
        return v.videoWidth > 0 && v.videoHeight > 0 && b.width > 0 && b.height > 0;
      }
      var best = null, area = 0, blind = null, most = 0;
      for (var i = 0; i < videos.length; i++) {
        var v = videos[i];
        if ((v.paused && !unseen(v)) || v.ended || v.readyState < 2) continue;
        if (only && !only(v)) continue;
        var box = v.getBoundingClientRect();
        if (theirs && theirs(v) === false) {
          if (pictured(v) && box.width * box.height >= own) { own = box.width * box.height; mine = v; }
        } else if (!pictured(v)) {
          if (box.width * box.height >= most) { most = box.width * box.height; blind = v; }
        } else if (box.width * box.height >= area) { area = box.width * box.height; best = v; }
      }
      best = best || mine;
      // Somebody's picture on a call: it stays somebody's for as long as it
      // is out (remark, gone).
      theirs = window.__officeFloatCalling = theirs && best && theirs(best) ? theirs : null;
      // Such a song floats as its cover: the one the page gives the system
      // for Now Playing, or else the largest picture in its player. With
      // neither there is nothing to show, and nothing floats.
      var art = document.getElementById('office-float-art');
      if (art) art.remove();
      window.__officeFloatArt = null;
      if (!best && blind) {
        var cover = coverOf(blind);
        if (!cover) return 'none';
        best = blind;
        art = document.createElement('img');
        art.id = 'office-float-art';
        art.alt = '';
        art.src = cover;
        document.body.appendChild(art);
        window.__officeFloatArt = function () {
          var now = coverOf(best);
          if (now && art.getAttribute('src') !== now) art.src = now;
        };
      }
      function coverOf(v) {
        try {
          var meta = navigator.mediaSession && navigator.mediaSession.metadata;
          var list = meta && meta.artwork ? Array.prototype.slice.call(meta.artwork) : [];
          var pick = null, side = -1;
          for (var a = 0; a < list.length; a++) {
            var n = parseInt(String(list[a].sizes || '0').split('x')[0], 10) || 0;
            if (list[a].src && n > side) { side = n; pick = list[a].src; }
          }
          if (pick) return pick;
        } catch (e) {}
        for (var up = v.parentElement; up && up !== document.body && up !== document.documentElement; up = up.parentElement) {
          var found = null, big = 64 * 64, imgs = up.querySelectorAll('img');
          for (var k = 0; k < imgs.length; k++) {
            var r = imgs[k].getBoundingClientRect(), s = getComputedStyle(imgs[k]);
            if (!imgs[k].currentSrc || s.visibility !== 'visible' || s.opacity === '0') continue;
            if (r.width * r.height >= big) { big = r.width * r.height; found = imgs[k].currentSrc; }
          }
          if (found) return found;
        }
        return null;
      }
      if (!best) return 'none';

      var r = best.getBoundingClientRect(), vw = best.videoWidth, vh = best.videoHeight;
      // Where the video was in the page, at what size of page, for the
      // landing to wait for (see off). Not while the last float is still
      // landing: the page isn't as it was yet, and the place it is going
      // back to is the one kept from before. And whether Twitch's chat was
      // open, for opening it again (see off).
      var wait = window.__officeFloatWait;
      if (!window.__officeFloatHome || !(window.__officeFloatLanding || (wait && wait.landing && !wait.settled))) {
        window.__officeFloatHome = {
          box: [r.left + scrollX, r.top + scrollY, r.width, r.height],
          size: [best.offsetWidth, best.offsetHeight],
          wide: innerWidth, high: innerHeight,
          chat: !!document.querySelector('.right-column:not(.right-column--collapsed) [data-a-target="right-column__toggle-collapse-btn"]')
        };
      }
      var size = window.__officeFloatHome.size;
      // And the picture in it, as `contain` fits it. Twitch's player, in its
      // Studio mode, gives the video the page's whole height and draws the
      // picture in the middle of it, between black bars: scaled whole, the
      // bars took up the little window, and the picture a part of it.
      var shown = size;
      if (vw && vh && size[0] && size[1]) {
        var within = Math.min(size[0] / vw, size[1] / vh);
        shown = [vw * within, vh * within];
      }

      // A landing still waiting for its tab is called off: the page is out
      // again.
      window.__officeFloatLanding = null;
      window.__officeFloatWait = null;
      best.setAttribute('data-office-float', '');
      var sheet = document.getElementById('office-float');
      if (!sheet) {
        sheet = document.createElement('style');
        sheet.id = 'office-float';
        (document.head || document.documentElement).appendChild(sheet);
      }
      sheet.textContent = [
        'html.office-floating, html.office-floating body {',
        'background:#000 !important; overflow:hidden !important; margin:0 !important}',
        'html.office-floating body > * { visibility:hidden !important }',
        // And everything else, ancestors of the video aside: a part that
        // makes itself visible again comes back whatever its ancestors say.
        // YouTube Music's do — its top bar, side drawer, the page's content
        // and the player bar at the foot, fixed and above the player — and
        // floating a music video from a playlist, the little window showed
        // them over the video, the player bar's buttons stacked (idea 933).
        'html.office-floating body *:not([data-office-float]):not(:has([data-office-float])):not(#office-float-art)',
        ':not(.player-timedtext):not(.player-timedtext *) { visibility:hidden !important }',
        // And what a page keeps outside its body. A consent manager hangs
        // its banner on the root itself, beside the body, in a shadow of its
        // own (Vimeo's does): none of the rules for the body reached it, and
        // it lay over the video in the little window, or filled it. Clear
        // as well as hidden: what is inside a shadow can make itself
        // visible again, and nothing in there undoes its host's opacity.
        'html.office-floating > *:not(head):not(body):not([data-office-float]):not(:has([data-office-float])) {',
        'visibility:hidden !important; opacity:0 !important; pointer-events:none !important}',
        'html.office-floating [data-office-float] {',
        'visibility:visible !important; position:fixed !important;',
        'left:0 !important; top:0 !important; right:0 !important; bottom:0 !important;',
        'width:100vw !important; height:100vh !important;',
        'max-width:none !important; max-height:none !important;',
        // The player's own box and clipping must not cut off the floating picture.
        'min-width:0 !important; min-height:0 !important; margin:0 !important; padding:0 !important; border:0 !important;',
        'clip-path:none !important; mask:none !important; -webkit-mask:none !important;',
        // Players such as Netflix center the element with a translation.
        // With our top/left at zero, that moves it out of the floating window.
        'transform:none !important; translate:none !important; rotate:none !important; scale:none !important;',
        'opacity:1 !important; object-fit:contain !important; z-index:2147483647 !important}',
        // Better, where WebKit can divide one length by another: the video
        // keeps the size it had in its tab, and is only scaled to the
        // window, its picture as large as it goes whole and in the middle,
        // and whatever is around the picture off the window's edges. Made the
        // window's size, its picture is redrawn at that size by another of
        // WebKit's processes a third of a second after everything else, and
        // until then it showed at its old size shrunk with the page, in a
        // part of the window, before growing to fill it.
        size[0] && size[1] ? [
          '@supports (scale: calc(100vw / 1px)) {',
          'html.office-floating [data-office-float] {',
          '--office-float-by: min(calc(100vw / ' + shown[0] + 'px), calc(100vh / ' + shown[1] + 'px));',
          'right:auto !important; bottom:auto !important; margin:0 !important; box-sizing:border-box !important;',
          'width:' + size[0] + 'px !important; height:' + size[1] + 'px !important;',
          'min-width:0 !important; min-height:0 !important; transform-origin:0 0 !important;',
          'transform:translate(calc((100vw - ' + size[0] + 'px * var(--office-float-by)) / 2),',
          ' calc((100vh - ' + size[1] + 'px * var(--office-float-by)) / 2)) scale(var(--office-float-by)) !important}}'
        ].join('') : '',
        // Netflix renders timed text after the video, in a layer of its own
        // beside it or one level up. Keep it above the video without
        // exposing the rest of the player.
        'html.office-floating [data-office-float] ~ .player-timedtext,',
        'html.office-floating :has(> [data-office-float]) > .player-timedtext,',
        'html.office-floating :has([data-office-float]) > .player-timedtext {',
        'visibility:visible !important; z-index:2147483647 !important}',
        // Fixed or not, the video is still cut to the box of any ancestor
        // that clips — YouTube's player does — and in a window this small
        // that box sits partly or wholly off screen, more so on a page that
        // was scrolled. That was the black window.
        'html.office-floating body :has([data-office-float]) {',
        'overflow:visible !important;',
        // And fixed is only fixed to the window while no ancestor makes a
        // box of its own for it: a transform, a filter, containment, a
        // perspective, a backdrop, a container query — Twitch's player has
        // some — and the video was placed and sized inside that box instead,
        // part of it or none of it in the window. An ancestor drawn only
        // when on screen (content-visibility) wasn't drawn at all once the
        // rest of the page was hidden, and one faded out hid the video too.
        'transform:none !important; translate:none !important; rotate:none !important; scale:none !important;',
        'filter:none !important; backdrop-filter:none !important; -webkit-backdrop-filter:none !important;',
        'perspective:none !important; contain:none !important; container-type:normal !important;',
        'will-change:auto !important; content-visibility:visible !important;',
        // A transform on its way somewhere wins over all of this until it
        // gets there: YouTube Music's player slides up over the page, and
        // left before it had, or out of sight, where it never moves, the
        // video was a window's height below the little window.
        'transition:none !important; animation:none !important;',
        'clip-path:none !important; mask:none !important; -webkit-mask:none !important;',
        'opacity:1 !important}',
        // The player's own controls would sit under ours, and two sets of
        // buttons on one small window is one set too many.
        'html.office-floating [data-office-float]::-webkit-media-controls {',
        'display:none !important}',
        // A song's cover, over the whole window and whatever is under it.
        'html.office-floating #office-float-art {',
        'visibility:visible !important; display:block !important; position:fixed !important;',
        'left:0 !important; top:0 !important; width:100vw !important; height:100vh !important;',
        'margin:0 !important; padding:0 !important; border:0 !important; background:#000 !important;',
        'object-fit:contain !important; opacity:1 !important; transform:none !important;',
        'z-index:2147483647 !important; pointer-events:none !important}',
        'html:not(.office-floating) #office-float-art { display:none !important}'
      ].join('');
      document.documentElement.classList.add('office-floating');

      // The mark has to be defended.
      //
      // Everything but the marked element is hidden, so the moment a player
      // rebuilds its DOM — and they all do, on a quality change, an ad break,
      // a React re-render — the mark goes with the old element and the window
      // turns pure black while still holding a perfectly live page. That is the
      // black rectangle, and it is not an orphaned window at all.
      //
      // So the mark is put back on whatever is playing now, for as long as
      // the page is out: when a video starts to play, within a quarter of a
      // second of the page's elements changing or the mark being taken off
      // (a player rebuilding itself does both), and every two seconds for a
      // page that does neither. It was every quarter of a second whether
      // anything had changed or not.
      if (window.__officeFloatUnwatch) window.__officeFloatUnwatch();
      clearInterval(window.__officeFloatWatch);
      var remark = function () {
        // The next song's cover, once the page has it.
        if (window.__officeFloatArt) window.__officeFloatArt();
        // A call site shows whoever talks in one video, and you in it once
        // the others have left: taken off as that begins.
        var held = document.querySelector('[data-office-float]');
        if (held && theirs && !theirs(held)) {
          held.removeAttribute('data-office-float');
          held = null;
        }
        if (held) return;
        var again = null, most = 0;
        var all = document.querySelectorAll('video');
        for (var j = 0; j < all.length; j++) {
          var one = all[j];
          if (one.paused || one.ended || one.readyState < 2 || (theirs && !theirs(one))) continue;
          var shape = one.getBoundingClientRect();
          if (shape.width * shape.height >= most) {
            most = shape.width * shape.height;
            again = one;
          }
        }
        if (again) again.setAttribute('data-office-float', '');
      };
      var queued = null;
      var changes = new MutationObserver(function () {
        if (!queued) queued = setTimeout(function () { queued = null; remark(); }, 250);
      });
      changes.observe(document.documentElement, {
        childList: true, subtree: true, attributes: true, attributeFilter: ['data-office-float']
      });
      // And the root's class. Discord writes its root's class whole from its
      // own state, and as its page lost the keys to the little window it
      // wrote it again without this one: every rule above went with it, and
      // the window showed the whole page, laid out at its size (#1469). Put
      // back before the next frame is drawn, not on the quarter second.
      var root = document.documentElement;
      var rooted = new MutationObserver(function () {
        if (!root.classList.contains('office-floating')) root.classList.add('office-floating');
      });
      rooted.observe(root, { attributes: true, attributeFilter: ['class'] });
      // Media events don't bubble: caught on the way down.
      var heralds = theirs ? ['playing', 'emptied', 'loadedmetadata'] : ['playing'];
      heralds.forEach(function (name) { document.addEventListener(name, remark, true); });
      window.__officeFloatWatch = setInterval(remark, 2000);
      window.__officeFloatUnwatch = function () {
        changes.disconnect();
        rooted.disconnect();
        clearTimeout(queued);
        heralds.forEach(function (name) { document.removeEventListener(name, remark, true); });
        window.__officeFloatUnwatch = null;
      };

      // Where the picture is once the rest of the page is out of the way,
      // as large as it goes whole and in the middle, for cutting it out of a
      // picture of the page taken then (Float.still, Browser.lift).
      // A cover has no frame to cut out yet: the window's black until it is in.
      if (window.__officeFloatArt) return { floating: true, page: [innerWidth, innerHeight] };
      var whole = shown[0] && shown[1] ? shown : [vw, vh];
      var by = Math.min(innerWidth / whole[0], innerHeight / whole[1]) || 0;
      var alone = [(innerWidth - whole[0] * by) / 2, (innerHeight - whole[1] * by) / 2, whole[0] * by, whole[1] * by];
      // Whether the page can stay the size it is while it floats, the part
      // of it around the picture shown at the window's size (Float.kept):
      // only where the picture is, as the page lays it out now, where it
      // was worked out to be, and can be seen. A player whose styles get
      // the better of these is laid out at the window's size, as before.
      var now = best.getBoundingClientRect(), fit = vw && vh ? Math.min(now.width / vw, now.height / vh) : 0;
      var real = fit ? [now.left + (now.width - vw * fit) / 2, now.top + (now.height - vh * fit) / 2, vw * fit, vh * fit]
        : [now.left, now.top, now.width, now.height];
      var kept = alone[2] > 0 && alone[3] > 0 && getComputedStyle(best).objectPosition === '50% 50%';
      for (var q = 0; q < 4; q++) if (!isFinite(alone[q]) || Math.abs(alone[q] - real[q]) > 2) kept = false;
      if (kept && best.checkVisibility && !best.checkVisibility({ contentVisibilityAuto: true, opacityProperty: true, visibilityProperty: true })) kept = false;
      return { floating: true, alone: alone, kept: kept, page: [innerWidth, innerHeight], call: !!theirs };
    })();
    """

    /// Whether the page has settled where it now is: see `fits` and `off`,
    /// which set what this reads.
    static let settled = "!!(window.__officeFloatWait && window.__officeFloatWait.settled)"

    /// Out in the floating window: settled once the page is laid out at the
    /// size it has there, CSS pixels, with the video alone in it. Checked as
    /// each frame is drawn, so the frame it answers for is drawn so too.
    /// `kept`: the page keeps the size it had in its tab, which is the size
    /// given here, and is told so for its way back (see off).
    static func fits(width: Double, height: Double, kept: Bool = false) -> String {
        """
        (function () {
          window.__officeFloatKept = \(kept);
          var wait = window.__officeFloatWait = { settled: false }, began = Date.now();
          (function frame() {
            if (window.__officeFloatWait !== wait || Date.now() - began > 3000) return;
            var on = document.documentElement.classList.contains('office-floating');
            if (on && Math.abs(innerWidth - \(width)) <= 2 && Math.abs(innerHeight - \(height)) <= 2) {
              wait.settled = true;
              return;
            }
            requestAnimationFrame(frame);
          })();
          return true;
        })();
        """
    }

    /// Stop or start it, and say which it is now.
    /// Step over the bit you missed, or back to it.
    static func skip(_ seconds: Double) -> String {
        """
        (function () {
          var video = document.querySelector('[data-office-float]')
            || document.querySelector('video');
          if (!video) return false;
          video.currentTime = Math.max(0, video.currentTime + (\(seconds)));
          return true;
        })();
        """
    }

    /// To a place in it, by the line in the window. While it is held the
    /// video stands still, as in its own player, and is sent to one place at
    /// a time: moved on meanwhile, it goes to the latest once it is there.
    /// Never to the very end, which a player takes for having been watched
    /// and goes on to the next.
    static func seek(to seconds: Double, held: Bool) -> String {
        """
        (function () {
          var drag = window.__officeFloatDrag;
          var video = drag ? drag.video : document.querySelector('[data-office-float]')
            || document.querySelector('video');
          if (!video || !isFinite(video.duration)) return false;
          var to = Math.max(0, Math.min(\(seconds), video.duration - 0.5));
          if (!\(held)) {
            window.__officeFloatDrag = null;
            if (drag) video.removeEventListener('seeked', drag.next);
            video.currentTime = to;
            if (drag && drag.played) video.play().catch(function () {});
            return true;
          }
          if (!drag) {
            drag = window.__officeFloatDrag = { video: video, played: false, still: false, to: null };
            // Stopped only between two places: WebKit, told to pause as it
            // sets off for one, may never get there.
            drag.go = function (to) {
              drag.to = null;
              if (!drag.still) {
                drag.still = true;
                drag.played = !video.paused;
                if (drag.played) video.pause();
              }
              video.currentTime = to;
            };
            drag.next = function () { if (drag.to !== null) drag.go(drag.to); };
            video.addEventListener('seeked', drag.next);
          }
          if (video.seeking) drag.to = to; else drag.go(to);
          return true;
        })();
        """
    }

    /// How far through, whether it is running, and how long it is: nought
    /// for a live stream, which has no end. WebKit gives one no length, some
    /// players a made-up one of years, and YouTube how long it has been on,
    /// with a mark on its clock.
    static let where_ = """
    (function () {
      var video = document.querySelector('[data-office-float]')
        || document.querySelector('video');
      if (!video || !video.duration) return [0, true, 0];
      var player = video.closest('.html5-video-player');
      if (!(video.duration < 1e7) || (player && player.querySelector('.ytp-time-display.ytp-live'))) return [0, !video.paused, 0];
      return [video.currentTime / video.duration, !video.paused, video.duration];
    })();
    """

    static let toggle = """
    (function () {
      var video = document.querySelector('[data-office-float]')
        || document.querySelector('video');
      if (!video) return true;
      if (video.paused) { video.play(); } else { video.pause(); }
      return !video.paused;
    })();
    """

    /// Everything back as it was — once the page is back in its tab and laid
    /// out at the tab's size. Put back at once, while the page still had
    /// the little window's size, the player fitted the video to that, and
    /// the tab's first frames could show it so: YouTube's, 720×240 in a
    /// 720×405 window, dropped to a strip before it grew again (#257).
    static let off = """
    (function () {
      // The engine may have put the video in its own floating window as well —
      // some players ask for that themselves. Leaving one and not the other
      // leaves you with two.
      try {
        var out = document.querySelector('video[data-office-float]')
          || document.querySelector('video');
        if (out) {
          if (out.webkitPresentationMode === 'picture-in-picture') {
            out.webkitSetPresentationMode('inline');
          }
          if (document.pictureInPictureElement && document.exitPictureInPicture) {
            document.exitPictureInPicture();
          }
        }
      } catch (e) {}

      var root = document.documentElement;
      // Whether the page kept its tab's size while it was out (see fits):
      // nothing in it was laid out for the little window, and nothing has
      // to be laid out again.
      var kept = !!window.__officeFloatKept;
      window.__officeFloatKept = false;
      var landing = window.__officeFloatLanding = {};
      var wait = window.__officeFloatWait = { settled: false, landing: true };
      function put() {
        // Floated again in the meantime: that is the float's now.
        if (window.__officeFloatLanding !== landing) return;
        window.__officeFloatLanding = null;
        if (window.__officeFloatUnwatch) window.__officeFloatUnwatch();
        clearInterval(window.__officeFloatWatch);
        window.__officeFloatWatch = null;
        root.classList.remove('office-floating');
        var sheet = document.getElementById('office-float');
        if (sheet) sheet.textContent = '';
        var video = document.querySelector('[data-office-float]');
        if (video) video.removeAttribute('data-office-float');
        var art = document.getElementById('office-float-art');
        if (art) art.remove();
        window.__officeFloatArt = null;
        settle(video);
        reopen();
        redraw(video);
      }
      // Put back while its tab wasn't in front (the little window closed
      // from another tab), the video was sized to the tab again only as the
      // tab came back, and WebKit went on drawing its picture at the little
      // window's size, in the corner of the player, until something built
      // it anew: full screen, or a reload. Taken out of the layout for a
      // frame once its tab is in front, it is drawn at its own size.
      function redraw(video) {
        // Never drawn at another size, where the page kept its own.
        if (kept || document.visibilityState !== 'hidden') return;
        document.addEventListener('visibilitychange', function seen() {
          if (document.visibilityState !== 'visible') return;
          document.removeEventListener('visibilitychange', seen);
          // Laid out at the tab's size first.
          requestAnimationFrame(function () {
            requestAnimationFrame(function () {
              if (root.classList.contains('office-floating')) return;
              var v = video && video.isConnected ? video : document.querySelector('video');
              if (!v) return;
              var shown = v.style.display;
              v.style.display = 'none';
              requestAnimationFrame(function () { v.style.display = shown; });
            });
          });
        });
      }
      // Twitch, in its Studio mode, folds its chat away in a page as narrow as
      // the little window, and opens it again only when asked: back in its
      // tab, the chat stayed shut. Asked here, if it was open as the video
      // went out, once the page is the tab's size again.
      function reopen() {
        var home = window.__officeFloatHome;
        if (!home || !home.chat || root.classList.contains('office-floating')) return;
        if (!kept && innerWidth === wide && innerHeight === high) {
          // Put back by the clock, its tab not in front: once it is.
          addEventListener('resize', function again() {
            removeEventListener('resize', again);
            reopen();
          });
          return;
        }
        var shut = document.querySelector('.right-column--collapsed [data-a-target="right-column__toggle-collapse-btn"]');
        if (shut) shut.click();
      }
      // The tab covers the page with a picture of it as it was left, until
      // it is that again (Browser.land). Put back, the page still has the
      // player at the size it was given in the little window, and a player
      // such as YouTube's measures again on a clock of its own, half a
      // second later. So: settled once the video is back where it was, at
      // the size it was, in a page of the size it was, looked at as each
      // frame is drawn. A window resized meanwhile has no such place to go
      // back to, and settles once the video has kept still for 0.3 s.
      function settle(video) {
        var home = window.__officeFloatHome, began = Date.now(), last = null, still = 0;
        function near(a, b) {
          for (var i = 0; i < 4; i++) if (Math.abs(a[i] - b[i]) > 2) return false;
          return true;
        }
        function done() { wait.settled = true; }
        (function frame() {
          if (window.__officeFloatWait !== wait) return;
          var v = video && video.isConnected ? video : document.querySelector('video');
          if (!home || !v || Date.now() - began > 3000) return done();
          var r = v.getBoundingClientRect(), box = [r.left + scrollX, r.top + scrollY, r.width, r.height];
          if (innerWidth === home.wide && innerHeight === home.high) {
            if (near(box, home.box)) return done();
          } else {
            still = last && near(box, last) ? still || Date.now() : 0;
            last = box;
            if (still && Date.now() - still >= 300) return done();
          }
          requestAnimationFrame(frame);
        })();
      }
      // Each frame until the page is laid out at another size than the
      // little window's — the tab's — and its player has had that frame's
      // resize to fit the video to it. A page not drawn, its tab no longer
      // the one in front, is put back by the clock.
      // A page that kept its size has no other size to wait for: only to be
      // drawn in its tab again. Two frames on: one may still be owed from
      // the little window, and a page in no window draws none.
      var wide = innerWidth, high = innerHeight, began = Date.now();
      if (kept) requestAnimationFrame(function () { requestAnimationFrame(put); });
      else (function frame() {
        if (window.__officeFloatLanding !== landing) return;
        if (innerWidth !== wide || innerHeight !== high || Date.now() - began > 400) return put();
        requestAnimationFrame(frame);
      })();
      setTimeout(put, 1000);
      return 'landing';
    })();
    """
}
