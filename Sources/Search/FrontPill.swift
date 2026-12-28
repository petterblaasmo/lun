import Combine
import SwiftUI

/// Whether the tab you're on is scrolled out of the column's list, and past
/// which end of it, for its pill there (FrontPill). Worked out from how far
/// the list is scrolled and what its rows' heights add up to, each time the
/// scroll moves; only the pill watches it, and it is told only when the
/// answer changes, so a scroll draws nothing for it.
final class FrontSign: ObservableObject {
    /// A run of the list, down it.
    struct Span: Equatable {
        var y: CGFloat
        var height: CGFloat
        var end: CGFloat { y + height }
        func moved(by dy: CGFloat) -> Span { Span(y: y + dy, height: height) }
    }

    /// Where things lie as the column last made its rows: the bookmarks'
    /// height, the pinned rows' under them, and the tab in front among
    /// those or among the groups and loose rows.
    struct Places: Equatable {
        var marks: CGFloat = 0
        var pins: CGFloat = 0
        var pin: Span?
        var row: Span?
        /// The New Tab row, among the loose rows or under them.
        var newTab: Span?

        var front: Span? { pin?.moved(by: marks) ?? row?.moved(by: marks + pins) }
        var newTabRow: Span? { newTab?.moved(by: marks + pins) }
    }

    @Published private(set) var edge: VerticalEdge?
    /// Kept by the column as it makes its rows (SideBar.listed, loose).
    var places = Places()
    private var top: CGFloat = 0
    private var room: CGFloat = 0
    private var space: UUID?
    /// Until when the scroll moving is the column's own doing.
    private var ownUntil: TimeInterval = 0
    /// How far the tab was past the edge at the scroll's last move.
    private var away: CGFloat = .infinity

    /// The scroll moved: by the hand, unless the column has just sent it to
    /// the tab in front (sent) and it is still on its way there.
    @MainActor func scrolled(to top: CGFloat, room: CGFloat, in space: UUID, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        self.top = top
        self.room = room
        // Another space's rows come into the same scroll, on their own tab.
        guard self.space == space else {
            self.space = space
            return leave()
        }
        let next = FrontSign.edge(places, top: top, room: room)
        let past = next == nil ? 0 : FrontSign.away(places, top: top, room: room)
        defer { away = past }
        if next != nil, now < ownUntil {
            // Further from it than it was: the hand has taken over.
            guard past > away else { return }
            ownUntil = 0
        }
        // Not with a row in the hand: it is what the column is about then.
        show(CarryGuard.count > 0 ? nil : next)
    }

    /// The rows changed under a list that stands still: gone if the tab is
    /// in sight now, or at the other end. Never brought by it.
    @MainActor func settle() {
        if edge != nil { show(FrontSign.edge(places, top: top, room: room)) }
    }

    /// The column scrolls to the tab in front.
    @MainActor func sent(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        ownUntil = now + Motion.glideRested
        away = .infinity
        leave()
    }

    @MainActor func leave() { show(nil) }

    @MainActor private func show(_ next: VerticalEdge?) {
        guard next != edge else { return }
        withAnimation(Motion.settle) { edge = next }
    }

    /// Past which end of the list the tab in front is, all of it, with
    /// `room` of it in sight from `top`. Nil too where the pill would lie on
    /// the New Tab row, and in a list too short to give any of itself up.
    @MainActor static func edge(_ places: Places, top: CGFloat, room: CGFloat) -> VerticalEdge? {
        guard let front = places.front, room.isFinite, room >= 4 * FrontPill.reach else { return nil }
        let edge: VerticalEdge
        if front.end <= top { edge = .top } else if front.y >= top + room { edge = .bottom } else { return nil }
        let pill = edge == .top ? Span(y: top, height: FrontPill.reach) : Span(y: top + room - FrontPill.reach, height: FrontPill.reach)
        if let newTab = places.newTabRow, newTab.y < pill.end, newTab.end > pill.y { return nil }
        return edge
    }

    @MainActor private static func away(_ places: Places, top: CGFloat, room: CGFloat) -> CGFloat {
        guard let front = places.front else { return 0 }
        return max(top - front.end, front.y - (top + room), 0)
    }
}

/// The tab you're on, scrolled out of the column's list: its icon in a small
/// pill at the end it went past, and a click brings it back in sight. Over
/// the list alone, so never over the pinned squares or the foot.
struct FrontPill: View {
    static let height: CGFloat = 26
    /// Its height and the air to the list's end.
    static let reach: CGFloat = height + 6

    @ObservedObject var sign: FrontSign
    let browser: Browser
    /// The column of icons: the icon alone.
    let compact: Bool
    let places: FrontSign.Places
    let go: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            if sign.edge == .top { pill(.top) }
            Spacer(minLength: 0)
            if sign.edge == .bottom { pill(.bottom) }
        }
        .padding(.vertical, FrontPill.reach - FrontPill.height)
        .onChange(of: places) { _, _ in sign.settle() }
    }

    @ViewBuilder
    private func pill(_ edge: VerticalEdge) -> some View {
        if let tab = browser.active {
            Pill(prefs: browser.prefs, tab: tab, edge: edge, compact: compact, go: go)
                .onReceive(CarryGuard.opened) { sign.leave() }
                .transition(.row(from: edge == .top ? .top : .bottom))
        }
    }

    private struct Pill: View {
        @ObservedObject var prefs: Preferences
        @ObservedObject var tab: Tab
        let edge: VerticalEdge
        let compact: Bool
        let go: () -> Void
        @Environment(\.greys) private var greys
        @State private var hovering = false

        var body: some View {
            Button(action: go) {
                HStack(spacing: 5) {
                    if tab.isBlank {
                        Image(systemName: "plus.magnifyingglass")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Palette.ink)
                            .frame(width: 16, height: 16)
                    } else {
                        Mark(icon: prefs.glyph == .icons ? tab.icon : nil, letter: tab.monogram, size: 16,
                             contrast: prefs.highContrastText, globe: prefs.glyph == .icons)
                    }
                    if !compact {
                        Image(systemName: edge == .top ? "chevron.up" : "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(hovering || prefs.highContrastText ? Palette.ink : Palette.muted)
                    }
                }
                .padding(.horizontal, compact ? 5 : 8)
                .frame(height: FrontPill.height)
                // The ground of the row it stands for (LiveGround), on a
                // card: rows pass under it.
                .background(greys.raised, in: Capsule())
                .elevated(.lift, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(Gives(to: 0.94))
            .onHover { hovering = $0 }
            .hoverGround(hovering)
            .help("Show Current Tab")
            .accessibilityLabel("Show Current Tab")
            .accessibilityValue(tab.label)
            // Where it is drawn, and its click, for the bench (`columnscroll`).
            // Test runs only.
            .background {
                if Store.testing {
                    Color.clear
                        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { FrontPill.drawn = ($0, edge, go) }
                        .onDisappear { FrontPill.drawn = nil }
                }
            }
        }
    }

    /// The pill as last drawn, in the window. Test runs only.
    @MainActor static var drawn: (rect: CGRect, edge: VerticalEdge, go: () -> Void)?
}
