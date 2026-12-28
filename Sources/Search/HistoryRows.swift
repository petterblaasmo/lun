import AppKit
import SwiftUI

// The History page's list as it is drawn: the days and their pages, the line
// under them while some are chosen, and what takes the keys for them.

/// The list and the line under it. Apart from the page around it, so that
/// what else the window has to say doesn't have every line gone through.
struct HistoryRows: View {
    @ObservedObject var listing: HistoryListing

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollViewReader { scroller in
                // Lazy: only the lines in view are made. Two thousand of
                // them, each with its icon, took the panel a third of a
                // second to open, and scrolling redrew them all.
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(listing.lines) { line in
                            switch line.kind {
                            case .day(let day, let date):
                                ListHeading(day, detail: date.isEmpty ? nil : date)
                                    .padding(.top, line.id == listing.lines.first?.id ? 0 : 20)
                                    .padding(.bottom, 4)
                            case .trace(let trace):
                                Watched(trace: trace, listing: listing, picking: listing.picking)
                                    .onAppear { listing.appeared(trace.key) }
                            }
                        }
                    }
                    .padding(.bottom, 2)
                }
                .listHeight(420)
                .background { HistoryKeys(listing: listing) { scroller.scrollTo(listing.sight(of: $0)) } }
                // Another search's list from its top, not from as far down
                // as the last one was read.
                .onChange(of: listing.turn) { _, _ in
                    if let top = listing.lines.first?.id { scroller.scrollTo(top, anchor: .top) }
                }
            }
            Chosen(listing: listing, picking: listing.picking)
        }
    }

    /// A row and what is chosen, so that a tick draws the rows it changes
    /// and not the rest.
    private struct Watched: View {
        let trace: History.Trace
        let listing: HistoryListing
        @ObservedObject var picking: HistoryPicking

        var body: some View {
            Row(trace: trace, listing: listing, chosen: picking.pick.chosen.contains(trace.key),
                aimed: picking.hasKeys && picking.pick.cursor == trace.key)
        }
    }

    /// One line. A title, where it came from, and when — the three things you
    /// scan for, in the order you scan them.
    private struct Row: View {
        let trace: History.Trace
        let listing: HistoryListing
        let chosen: Bool
        /// The arrows are on it.
        let aimed: Bool

        @State private var hovering = false

        var body: some View {
            let lit = hovering || aimed
            // The row is the button that opens the visit; forgetting it is
            // a cross at its end, beside the count and the time and not in
            // their place: a red Remove stood where they had been as soon
            // as the pointer came.
            RowButton(hovering: .constant(lit), selected: chosen, ground: true) {
                listing.click(trace, HistoryClick(TabClick.flags))
            } label: {
                HStack(spacing: 10) {
                    RowIcon(url: trace.url, size: 16)
                        .opacity(lit || chosen ? 0 : 1)
                    Text(trace.name)
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .layoutPriority(1)
                    Text(Address.withoutWWW(trace.address))
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 8)
                    if trace.count > 1 {
                        Text("\(trace.count) visits")
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.muted)
                            .padding(.horizontal, 8)
                            .frame(height: 18)
                            .background(Palette.fill, in: Capsule())
                            .fixedSize()
                    }
                    Text(When.clock(trace.last))
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                        .monospacedDigit()
                        .fixedSize()
                }
                .padding(.leading, 14)
                .frame(height: Metrics.pageRow)
            } trailing: {
                // Its room is kept while it is out of sight, so the time
                // doesn't step aside for it.
                IconButton("xmark", label: "Remove from History", glyph: 9, weight: .semibold, size: 22) { listing.forget([trace.key]) }
                    .opacity(hovering ? 1 : 0)
                    .padding(.leading, 4)
                    .padding(.trailing, 8)
            }
            // Where the site's icon is, a tick while the pointer or the keys
            // are on the row. Over the button, not in it, so each takes its
            // own click.
            .overlay(alignment: .leading) {
                Choose(title: trace.name, on: chosen, shown: lit || chosen) {
                    listing.tick(trace, range: HistoryClick(TabClick.flags) == .range)
                }
            }
            // The arrows' row told from one that is only chosen.
            .overlay {
                if aimed {
                    RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                        .strokeBorder(Palette.ring, lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .hovers($hovering)
            // Behind the list, in front with ⇧, as on Back and on a bookmark.
            .overlay { MiddleClick { listing.click(trace, Rewind.held.contains(.shift) ? .front : .behind) } }
            .contextMenu { RowMenu(trace: trace, listing: listing, picking: listing.picking) }
        }
    }

    /// The tick a row is chosen by. There to be pressed, by VoiceOver too,
    /// before it is seen.
    private struct Choose: View {
        let title: String
        let on: Bool
        let shown: Bool
        let act: () -> Void

        @State private var hovering = false

        var body: some View {
            Button(action: act) {
                Tick(on: on, lit: hovering)
                    .opacity(shown ? 1 : 0)
                    // The icon's sixteen points, and the row's edge to the
                    // title to land on.
                    .frame(width: 32, height: Metrics.pageRow)
                    .contentShape(Rectangle())
            }
            .buttonStyle(Gives(to: 0.88))
            .hovers($hovering)
            .padding(.leading, 6)
            .accessibilityLabel("Select \(title)")
            .accessibilityValue(on ? "Ticked" : "Not ticked")
            .accessibilityAddTraits(.isToggle)
        }
    }

    /// SwiftUI keeps a row's menu once made: it watches what it is about, or
    /// it would say Forget This Page with three of them chosen since.
    private struct RowMenu: View {
        let trace: History.Trace
        let listing: HistoryListing
        @ObservedObject var picking: HistoryPicking

        var body: some View { BookmarkActions.Lines(entries: listing.entries(for: trace)) }
    }

    /// Under the list while pages are chosen: how many, and what is done
    /// with all of them.
    private struct Chosen: View {
        let listing: HistoryListing
        @ObservedObject var picking: HistoryPicking

        var body: some View {
            let count = picking.pick.chosen.count
            VStack(spacing: 0) {
                if count > 0 {
                    HStack(spacing: 8) {
                        Text(HistoryRows.said(count))
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.muted)
                            .monospacedDigit()
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Pill("Open") { listing.press(.open(.here), rows: 0) }
                        Pill("Copy") { listing.copy(listing.chosen) }
                        Pill("Remove", tint: Palette.danger) { listing.press(.remove, rows: 0) }
                    }
                    // In line with the rows' icons and their crosses.
                    .padding(.leading, 14)
                    .padding(.trailing, 8)
                    .padding(.top, 12)
                    .transition(.opacity)
                }
            }
            .animation(Motion.quick, value: count > 0)
        }
    }

    static func said(_ count: Int) -> String { count == 1 ? "1 page selected" : "\(count.formatted()) pages selected" }
}

/// The keys for the list: a view of AppKit's own behind it, given them when a
/// row is chosen or by ↓ from the search field. While the field has them they
/// are the field's, Delete and ⌘A too, and nothing here hears them; and Edit ›
/// Select All, Copy and Delete find the list as they find a text field.
struct HistoryKeys: NSViewRepresentable {
    let listing: HistoryListing
    /// The arrows went to a page, which is to be in sight.
    let moved: (String) -> Void

    func makeNSView(context: Context) -> Catch { Catch() }

    func updateNSView(_ view: Catch, context: Context) {
        view.listing = listing
        view.moved = moved
        listing.keys = view
    }

    final class Catch: NSView, NSUserInterfaceValidations {
        weak var listing: HistoryListing?
        var moved: (String) -> Void = { _ in }

        override var acceptsFirstResponder: Bool { true }

        /// It is behind the rows, and no click is for it.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func becomeFirstResponder() -> Bool {
            guard let listing else { return false }
            // Come to with Tab: the keys need a row to be on.
            if listing.picking.pick.cursor == nil { _ = listing.picking.pick.move(1, choosing: false, in: listing.order) }
            listing.picking.hasKeys = true
            return true
        }

        override func resignFirstResponder() -> Bool {
            listing?.picking.hasKeys = false
            return true
        }

        /// Taken down with the keys still its own: nobody tells it to let go.
        override func viewWillMove(toWindow new: NSWindow?) {
            super.viewWillMove(toWindow: new)
            guard new == nil, let picking = listing?.picking, picking.hasKeys else { return }
            // Not while SwiftUI is still taking it down.
            DispatchQueue.main.async { [weak self] in if self?.window == nil { picking.hasKeys = false } }
        }

        override func keyDown(with event: NSEvent) {
            guard let key = HistoryKey(code: event.keyCode, characters: event.charactersIgnoringModifiers, flags: event.modifierFlags) else {
                return super.keyDown(with: event)
            }
            press(key)
        }

        private func press(_ key: HistoryKey) {
            guard let listing else { return }
            listing.press(key, rows: Int(bounds.height / Metrics.pageRow))
            guard let cursor = listing.picking.pick.cursor else { return }
            switch key {
            case .move, .remove:
                moved(cursor)
                say(cursor)
            default: break
            }
        }

        /// The arrows move no focus VoiceOver follows, so the row is said.
        private func say(_ key: String) {
            guard NSWorkspace.shared.isVoiceOverEnabled, let listing, let trace = listing.traces[key] else { return }
            let chosen = listing.picking.pick.chosen.contains(key)
            AccessibilityNotification.Announcement(chosen ? "\(trace.name), selected" : trace.name).post()
        }

        /// Escape while pages are chosen, for the window to give it here
        /// first where it would otherwise be taken (ContentView.take).
        func letGo() -> Bool {
            guard let listing, !listing.picking.pick.chosen.isEmpty else { return false }
            press(.letGo)
            return true
        }

        // MARK: - the Edit menu

        @objc override func selectAll(_ sender: Any?) { press(.all) }
        @objc func copy(_ sender: Any?) { listing.map { $0.copy($0.subject) } }
        @objc func delete(_ sender: Any?) { press(.remove) }

        func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
            guard let listing else { return false }
            switch item.action {
            case #selector(selectAll(_:)): return !listing.order.isEmpty
            case #selector(copy(_:)), #selector(delete(_:)): return !listing.subject.isEmpty
            default: return true
            }
        }
    }
}
