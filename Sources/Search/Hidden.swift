import SwiftUI

/// What you have taken off this site, and the way back: Boost's Zap.
///
/// A list of selectors is not something anyone can read. So resting the pointer
/// on a row puts that one thing back on the page, outlined, and scrolls to it —
/// you decide what to restore by looking at it, not by decoding its name.
struct ZapList: View {
    @ObservedObject var browser: Browser
    /// The list itself, watched too: a row restored leaves it at once rather
    /// than when the browser next changes (idea 1064).
    @ObservedObject private var curtain: Curtain

    init(browser: Browser) {
        self.browser = browser
        self.curtain = browser.curtain
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Pill("Hide something", filled: true) { browser.toggleHiding() }
                    .shortcutHelp("Hide Something", "view.hide")
                Spacer(minLength: 8)
                if !browser.hereVeils.isEmpty {
                    Quick("Put everything back") { browser.restoreAll() }
                }
            }
            if browser.hereVeils.isEmpty {
                Text("Nothing is hidden on this site.")
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.muted)
                    .padding(.leading, 2)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Caption("Rest on a line to see it on the page")
                    ScrollView(showsIndicators: false) {
                        Card {
                            ForEach(Array(browser.hereVeils.enumerated()), id: \.element.id) { index, veil in
                                if index > 0 { Rule() }
                                Row(
                                    veil: veil,
                                    peek: { browser.peek(veil) },
                                    restore: { browser.restore(veil) }
                                )
                            }
                        }
                        .padding(.bottom, 2)
                    }
                    .frame(maxHeight: 280)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private struct Row: View {
        let veil: Veil
        let peek: () -> Void
        let restore: () -> Void

        @State private var hovering = false

        var body: some View {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(veil.label)
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if let note = veil.note, !note.isEmpty {
                        Text(note)
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.muted)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)

                // There at rest, greyer: out of sight until the pointer
                // came, nothing said the row could be put back, and the
                // keyboard never brought the pointer.
                Quick("Put back", tint: hovering ? Palette.ink : Palette.muted, act: restore)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(hovering ? Palette.fillHover : .clear)
            .contentShape(Rectangle())
            .onHover { inside in
                hovering = inside
                if inside { peek() }
            }
            .animation(Motion.quick, value: hovering)
        }
    }
}

/// Boost in its place over the page: a top corner, or wherever it was last
/// dragged in this window. A drag anywhere on it that isn't a control moves
/// it, kept inside the window.
struct BoostPlace: View {
    @ObservedObject var browser: Browser
    let host: String
    /// From the window's top to the panel's.
    var top: CGFloat
    /// The corner picked as it opened, kept while it is up: putting rows
    /// back mustn't send it across the window.
    @State private var opened: Bool
    @State private var drag: CGSize = .zero

    struct Spot { var leading: Bool; var offset: CGSize }

    static let width: CGFloat = 268, margin: CGFloat = 14
    /// Zap's list and Code's editor want more room than the pad and faces.
    static let wide: CGFloat = 340

    init(browser: Browser, host: String, top: CGFloat) {
        self.browser = browser
        self.host = host
        self.top = top
        _opened = State(initialValue: Self.leading(for: browser.hereVeils))
    }

    /// Where the panel opens: the top left when more of what was hidden here
    /// sat on the right of the page, as noted when it was hidden, so the
    /// panel isn't over the very thing a row brings back; else the top right.
    static func leading(for veils: [Veil]) -> Bool {
        let sides = veils.compactMap { $0.note?.split(separator: " ").last }
        return sides.filter { $0 == "right" }.count > sides.filter { $0 == "left" }.count
    }

    var body: some View {
        GeometryReader { room in
            let spot = browser.boostSpot ?? Spot(leading: opened, offset: .zero)
            BoostPanel(browser: browser, host: host)
                .gesture(
                    DragGesture(minimumDistance: 3, coordinateSpace: .global)
                        .onChanged { drag = $0.translation }
                        .onEnded { end in
                            browser.boostSpot = Spot(leading: spot.leading,
                                                     offset: Self.kept(spot, moved: end.translation, in: room.size, top: top))
                            drag = .zero
                        }
                )
                .offset(Self.kept(spot, moved: drag, in: room.size, top: top))
                .padding(.top, top)
                .padding(spot.leading ? .leading : .trailing, Self.margin)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: spot.leading ? .topLeading : .topTrailing)
        }
    }

    /// The offset from its corner, moved, with the panel still in the room:
    /// across to the other edge at most, and its top never above the window's
    /// nor lower than a title's height from the bottom.
    static func kept(_ spot: Spot, moved: CGSize, in room: CGSize, top: CGFloat = 0) -> CGSize {
        // Kept in by its widest, so a page it opens never goes off the edge.
        let across = max(0, room.width - wide - 2 * margin)
        let x = spot.offset.width + moved.width, y = spot.offset.height + moved.height
        return CGSize(width: spot.leading ? min(max(x, 0), across) : min(max(x, -across), 0),
                      height: min(max(y, -top), max(0, room.height - top - 60)))
    }
}
