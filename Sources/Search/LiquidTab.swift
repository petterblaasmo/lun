import AppKit
import SwiftUI

// The tab you are on under a pane of Liquid Glass (Settings › Appearance ›
// Tabs › Liquid Glass tab), from macOS 26. Off unless turned on; off, the
// live tab wears its grey and glides from row to row as it always has.
//
// On, the live tab's grey is left out, its reading fill kept, and the
// ground still says where it is (LiveMatch, LiveLensKey). A pane of glass
// is laid under the rows in its place, so the tab's icon and title stand
// on the glass, sharp. It is held to the room the rows scroll in, so a tab
// scrolled out of sight takes its glass with it, never over the pins or
// the foot.
//
// Only the tabs of the column with titles and of the row across the top:
// a pinned square, the column as icons only and two pages split keep the
// grey they have.
//
// The glass doesn't cross the tabs between. The tab picked gets a pane of
// its own, which fades in a few points short of its place, on the side the
// last tab was, and settles into it; the last tab's pane fades where it is,
// drifting a little the same way (LensPanes, LensArrival). Crossing the
// rows, stretched and wobbling or not, it was the glass you saw on every
// switch rather than the tab. Once there it stays on its tab as the rows
// scroll. In another space it is simply there, as the grey is
// (LivePill.id), and so it is under Reduce Motion.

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
    /// (`spills`) it may reach a few points past them: a tab as wide as the
    /// room had its glass's rim shaved off a point at each end, jagged, and
    /// whole again only while pressed in (#1055).
    func liveLens(_ browser: Browser, panes: LensPanes, spills: Axis.Set = []) -> some View {
        backgroundPreferenceValue(LiveLensKey.self) { marks in
            // With no live tab here (a pin picked), the last pane still has
            // its fade to finish.
            if !marks.isEmpty || !panes.all.isEmpty {
                LiveLens(marks: marks, active: browser.activeID, space: browser.spaceID, panes: panes, spills: spills)
            }
        }
    }
}

/// The panes, laid under the rows.
private struct LiveLens: View {
    let marks: [LiveLensMark]
    /// The window's live tab, and its space.
    let active: AnyHashable?
    let space: AnyHashable
    @ObservedObject var panes: LensPanes
    /// The ways it may reach past the room (liveLens).
    var spills: Axis.Set = []

    private struct Aim: Equatable {
        let rect: CGRect
        let tab: AnyHashable
        let space: AnyHashable
    }

    var body: some View {
        GeometryReader { geo in
            let mark = marks.first(where: { $0.tab == active }) ?? marks.first
            let aim = mark.map { Aim(rect: geo[$0.anchor], tab: $0.tab, space: space) }
            ZStack {
                ForEach(panes.all) { pane in
                    let rect = pane.left ?? (aim?.tab == pane.tab ? aim?.rect : nil) ?? panes.rect
                    LiquidPane(cornerRadius: 10)
                        .frame(width: max(0, rect.width), height: max(0, rect.height))
                        .modifier(LensArrival(from: pane.from, leaving: pane.leaving))
                        .position(x: rect.midX, y: rect.midY)
                }
            }
            // Where the pane is follows its row at once; only its arrival
            // and its leaving (LensArrival, further in) take time.
            .transaction { $0.animation = nil }
            .onChange(of: aim, initial: true) { _, aim in
                if let aim { panes.aim(aim.rect, tab: aim.tab, space: aim.space) } else { panes.leave() }
            }
        }
        .mask { Rectangle().padding(LiquidTab.reach(spills), -LiquidTab.spill) }
        .allowsHitTesting(false)
    }
}

/// The panes of one row of tabs: the live tab's, and for a moment the one
/// of the tab just left.
@MainActor
final class LensPanes: ObservableObject {
    struct Pane: Identifiable, Equatable {
        let id: Int
        let tab: AnyHashable
        /// The way it comes in from, a unit along one axis: where the last
        /// tab was. Nought where there was none. Nil where it is simply
        /// there.
        let from: CGSize?
        /// The way it goes, once it is leaving, and where it was then.
        var leaving: CGSize?
        var left: CGRect?
    }

    @Published private(set) var all: [Pane] = []
    /// Where the live tab's pane is. Not published: the pane reads its row's
    /// place itself, and a scroll would have laid the column out again at
    /// every step.
    private(set) var rect: CGRect = .zero

    private var space: AnyHashable?
    private var made = 0

    func aim(_ rect: CGRect, tab: AnyHashable, space: AnyHashable) {
        defer {
            self.rect = rect
            self.space = space
        }
        let live = all.last.flatMap { $0.leaving == nil ? $0 : nil }
        // The same tab, carried by a scroll or a resize.
        if live?.tab == tab, self.space == space { return }
        made += 1
        // The first time, another space, or anything at all under Reduce
        // Motion: it is simply there.
        guard self.space == space, !Motion.reduced else {
            all = [Pane(id: made, tab: tab, from: nil)]
            return
        }
        let way = live == nil ? .zero : Self.way(from: self.rect, to: rect)
        leave(toward: way)
        all.append(Pane(id: made, tab: tab, from: CGSize(width: -way.width, height: -way.height)))
    }

    /// The live tab's pane fades where it is: for the next one, `way` from
    /// it, or with no live tab in this row any more.
    func leave(toward way: CGSize = .zero) {
        guard let last = all.indices.last, all[last].leaving == nil else { return }
        guard !Motion.reduced else {
            all = []
            return
        }
        var now = all
        now[last].leaving = way
        now[last].left = rect
        // Tabs gone through quickly leave one pane behind them, not a trail.
        all = Array(now.suffix(1 + LensPanes.trail))
        let id = now[last].id
        DispatchQueue.main.asyncAfter(deadline: .now() + Motion.lensGone) { [weak self] in
            self?.all.removeAll { $0.id == id }
        }
    }

    /// How many panes may still be fading besides the one just left.
    private static let trail = 1

    /// The way from one tab to another: along the column or the row across
    /// the top, whichever is further.
    nonisolated static func way(from: CGRect, to: CGRect) -> CGSize {
        let x = to.midX - from.midX, y = to.midY - from.midY
        if x == 0 && y == 0 { return .zero }
        return abs(y) >= abs(x) ? CGSize(width: 0, height: y < 0 ? -1 : 1) : CGSize(width: x < 0 ? -1 : 1, height: 0)
    }
}

/// A pane coming to its tab and going from it: faded in a few points short
/// of its place and settled into it, then faded out drifting on.
private struct LensArrival: ViewModifier {
    let from: CGSize?
    let leaving: CGSize?

    private enum Stage { case coming, here, going }
    @State private var come = false

    private var stage: Stage { leaving != nil ? .going : come || from == nil ? .here : .coming }

    private var offset: CGSize {
        switch stage {
        case .coming: return CGSize(width: (from?.width ?? 0) * Motion.lensIn.short, height: (from?.height ?? 0) * Motion.lensIn.short)
        case .here: return .zero
        case .going: return CGSize(width: (leaving?.width ?? 0) * Motion.lensOut.past, height: (leaving?.height ?? 0) * Motion.lensOut.past)
        }
    }

    private var scale: CGFloat {
        switch stage {
        case .coming: return Motion.lensIn.scale
        case .here: return 1
        case .going: return Motion.lensOut.scale
        }
    }

    func body(content: Content) -> some View {
        content
            .scaleEffect(scale)
            .offset(offset)
            .animation(stage == .going ? Motion.lensFadeOut : Motion.lensSettle, value: stage)
            .opacity(stage == .here ? 1 : 0)
            .animation(stage == .going ? Motion.lensFadeOut : Motion.lensFadeIn, value: stage)
            .onAppear { come = true }
    }
}

/// One pane of Liquid Glass, clear so the title over it still reads. Only
/// ever asked for where there is Liquid Glass (ContentView's liquidTabs).
private struct LiquidPane: View {
    let cornerRadius: CGFloat

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if #available(macOS 26, *) {
            // Clear glass on a light column all but vanished: in light mode
            // the pane gets a faint tint and a hairline edge, as dark mode's glass already reads by its own (idea 843).
            let light = scheme == .light
            LiquidPaneView(cornerRadius: cornerRadius, light: light)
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
    var light = false

    func makeNSView(context: Context) -> NSGlassEffectView {
        let view = NSGlassEffectView()
        view.style = .clear
        view.cornerRadius = cornerRadius
        view.tintColor = light ? LiquidPaneView.lightTint : nil
        return view
    }

    func updateNSView(_ view: NSGlassEffectView, context: Context) {
        view.cornerRadius = cornerRadius
        view.tintColor = light ? LiquidPaneView.lightTint : nil
    }

    /// A breath of grey, under the glass's own light: the tab stands out of
    /// a white column without becoming the old grey pill.
    static let lightTint = NSColor(white: 0, alpha: 0.07)
}
