import AppKit
import SwiftUI

// The tab you are on under a pane of Liquid Glass (Settings › Appearance ›
// Tabs › Liquid Glass tab), from macOS 26. Off unless turned on; off, the
// live tab wears its grey and glides from row to row as it always has.
//
// On, the live tab's grey is left out, its reading fill kept, and the
// ground still says where it is (LiveMatch, LiveLensKey). A pane of glass
// is laid under the rows in its place, so the tab's icon and title stand
// on the glass, sharp, and so do the ones it passes on its way. It is held
// to the room the rows scroll in, so a tab scrolled out of sight takes its
// glass with it, never over the pins or the foot.
//
// Only the tabs of the column with titles and of the row across the top:
// a pinned square, the column as icons only and two pages split keep the
// grey they have.
//
// The pane is moved by a spring of its own (LensMotion) rather than by an
// animation, so that one sent on to another tab halfway keeps its speed. It
// keeps its shape on the way and stops at its tab without going past: it
// used to stretch, overshoot and bend the titles it crossed, and on every
// switch that was what you saw rather than the tab. Standing still, it
// stays on its tab as the rows scroll; caught mid-glide by a scroll, it
// carries on to where its tab now is. To another space it doesn't travel:
// it is there, as the grey is (LivePill.id). With Reduce Motion on it
// doesn't move at all. The clock runs only while it
// moves, from the screen the window is on.

extension EnvironmentValues {
    /// Whether the live tab is a pane of Liquid Glass (see LiquidTab.swift).
    var liquidTabs: Bool {
        get { self[LiquidTabsKey.self] }
        set { self[LiquidTabsKey.self] = newValue }
    }
}

private struct LiquidTabsKey: EnvironmentKey {
    static let defaultValue = false
}

enum LiquidTab {
    /// Liquid Glass is the Mac's from macOS 26; before that the setting
    /// isn't offered.
    static var available: Bool {
        if #available(macOS 26, *) { return true }
        return false
    }

    /// How far past the room the glass may reach where it spills (liveLens):
    /// more than its rim, less than the column's margin beside the rows
    /// (Metrics.sideInset) or the top row's room above and below its tabs.
    static let spill: CGFloat = 4

    /// The edges the glass reaches past, from the ways it spills.
    static func reach(_ spills: Axis.Set) -> Edge.Set {
        var edges: Edge.Set = []
        if spills.contains(.horizontal) { edges.formUnion(.horizontal) }
        if spills.contains(.vertical) { edges.formUnion(.vertical) }
        return edges
    }
}

/// Where a live tab's ground is, said by the ground itself.
struct LiveLensMark {
    let tab: AnyHashable
    let anchor: Anchor<CGRect>
}

/// Every live ground in a row of tabs, the one on screen among them. A
/// space swiped in brings its own live tab along for a moment; the lens
/// keeps to the window's (LiveLens.active).
struct LiveLensKey: PreferenceKey {
    static let defaultValue: [LiveLensMark] = []
    static func reduce(value: inout [LiveLensMark], nextValue: () -> [LiveLensMark]) {
        value.append(contentsOf: nextValue())
    }
}

extension View {
    /// The live tab's glass, under the rows, held to this view's bounds:
    /// the room the rows scroll in. Across the way the rows don't scroll
    /// (`spills`) it may reach a few points past them: a tab as wide as the room had its glass's rim shaved off a
    /// point at each end, jagged, and whole again only while pressed in
    /// (#1055).
    func liveLens(_ browser: Browser, motion: LensMotion, spills: Axis.Set = []) -> some View {
        backgroundPreferenceValue(LiveLensKey.self) { marks in
            if !marks.isEmpty {
                LiveLens(marks: marks, active: browser.activeID, space: browser.spaceID, motion: motion, spills: spills)
            }
        }
    }
}

/// The pane, laid under the rows.
private struct LiveLens: View {
    let marks: [LiveLensMark]
    /// The window's live tab, and its space.
    let active: AnyHashable?
    let space: AnyHashable
    /// The row's spring, which the pane aims and follows.
    @ObservedObject var motion: LensMotion
    /// The ways it may reach past the room (liveLens).
    var spills: Axis.Set = []

    private struct Aim: Equatable {
        let rect: CGRect
        let tab: AnyHashable
        let space: AnyHashable
    }

    var body: some View {
        GeometryReader { geo in
            if let mark = marks.first(where: { $0.tab == active }) ?? marks.first {
                let aim = Aim(rect: geo[mark.anchor], tab: mark.tab, space: space)
                LiquidPane(cornerRadius: 10, motion: motion)
                    .frame(width: max(0, motion.frame.width), height: max(0, motion.frame.height))
                    .position(x: motion.frame.midX, y: motion.frame.midY)
                    .opacity(motion.frame == .zero ? 0 : 1)
                    .onAppear { motion.aim(aim.rect, tab: aim.tab, space: aim.space) }
                    .onChange(of: aim) { _, now in motion.aim(now.rect, tab: now.tab, space: now.space) }
            }
        }
        .mask { Rectangle().padding(LiquidTab.reach(spills), -LiquidTab.spill) }
        .allowsHitTesting(false)
    }
}

/// The glass's spring: its middle and its size, each pulled toward where the
/// live tab is, with a speed of its own. One for each row of tabs.
@MainActor
final class LensMotion: NSObject, ObservableObject {
    @Published private(set) var frame: CGRect = .zero
    /// The pane's own view, for a clock from the screen it is on. A pane
    /// made anew mid-glide (the rows grown into a scroll) takes the clock
    /// along once it is in the window: left on the old pane, gone from the
    /// window, it never ticked again, and the glass waited on it for good,
    /// standing where it was while the rows scrolled under it (#1514).
    weak var view: NSView? {
        didSet {
            guard view !== oldValue, link != nil else { return }
            link?.invalidate()
            link = nil
            start()
        }
    }

    private var tab: AnyHashable?
    private var space: AnyHashable?
    /// midX, midY, width, height: where it is, where it is going, how fast.
    private var at = [Double](repeating: 0, count: 4)
    private var to = [Double](repeating: 0, count: 4)
    private var speed = [Double](repeating: 0, count: 4)
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0

    func aim(_ rect: CGRect, tab: AnyHashable, space: AnyHashable) {
        let target = [Double(rect.midX), Double(rect.midY), Double(rect.width), Double(rect.height)]
        let glides = self.tab != nil && self.space == space && !Motion.reduced
            && (link != nil || self.tab != tab)
        self.tab = tab
        self.space = space
        to = target
        // The first time, the same tab carried by a scroll or a resize while
        // the glass stands still, another space, or anything at all under
        // Reduce Motion: it is simply there.
        guard glides else {
            link?.invalidate()
            link = nil
            at = target
            speed = [0, 0, 0, 0]
            show()
            return
        }
        if link == nil { start() }
    }

    private func start() {
        guard let view else {
            at = to
            show()
            return
        }
        last = 0
        let link = view.displayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func step(_ link: CADisplayLink) {
        let now = link.timestamp
        let dt = last == 0 ? 1.0 / 120 : min(1.0 / 30, now - last)
        last = now
        var resting = true
        for i in 0..<4 {
            (at[i], speed[i]) = Self.travel(from: at[i], to: to[i], speed: speed[i], after: dt)
            if abs(to[i] - at[i]) > 0.25 || abs(speed[i]) > 4 { resting = false }
        }
        if resting {
            at = to
            speed = [0, 0, 0, 0]
            link.invalidate()
            self.link = nil
        }
        show()
    }

    /// Where it is and how fast after `dt` seconds, worked out whole rather
    /// than added up, so a late frame leaves it where it would have been.
    nonisolated static func travel(from at: Double, to: Double, speed: Double, after dt: Double) -> (at: Double, speed: Double) {
        let off = at - to
        let drive = (speed + Motion.lensPull * off) * dt
        let left = exp(-Motion.lensPull * dt)
        return (to + (off + drive) * left, (speed - Motion.lensPull * drive) * left)
    }

    private func show() {
        frame = CGRect(x: at[0] - at[2] / 2, y: at[1] - at[3] / 2, width: at[2], height: at[3])
    }
}

/// One pane of Liquid Glass, clear so the title over it still reads. Only
/// ever asked for where there is Liquid Glass (ContentView's liquidTabs).
private struct LiquidPane: View {
    let cornerRadius: CGFloat
    /// The spring the pane lends its view to, for its clock.
    let motion: LensMotion

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if #available(macOS 26, *) {
            // Clear glass on a light column all but vanished: in light mode
            // the pane gets a faint tint and a hairline edge, as dark mode's glass already reads by its own (idea 843).
            let light = scheme == .light
            LiquidPaneView(cornerRadius: cornerRadius, motion: motion, light: light)
                .overlay {
                    if light {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(Color.black.opacity(0.12), lineWidth: 0.5)
                    }
                }
        }
    }
}

@available(macOS 26, *)
private struct LiquidPaneView: NSViewRepresentable {
    let cornerRadius: CGFloat
    let motion: LensMotion
    var light = false

    func makeNSView(context: Context) -> Glass {
        let view = Glass()
        view.style = .clear
        view.cornerRadius = cornerRadius
        view.tintColor = light ? LiquidPaneView.lightTint : nil
        view.motion = motion
        return view
    }

    func updateNSView(_ view: Glass, context: Context) {
        view.cornerRadius = cornerRadius
        view.tintColor = light ? LiquidPaneView.lightTint : nil
        view.motion = motion
    }

    /// The pane lends itself to the spring as it comes into the window, not
    /// as it is made or updated: a new pane is made before it is in one,
    /// and the old one, still there a moment longer, was updated after it
    /// and took the clock back with it as it went.
    final class Glass: NSGlassEffectView {
        weak var motion: LensMotion?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { motion?.view = self }
        }
    }

    /// A breath of grey, under the glass's own light: the tab stands out of
    /// a white column without becoming the old grey pill.
    static let lightTint = NSColor(white: 0, alpha: 0.07)
}
