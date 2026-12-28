import SwiftUI

extension Browser {
    /// The bar above the page, as asked for the tab on screen and the fold.
    var bookmarksBarForTab: Bool {
        guard prefs.bookmarksBar else { return false }
        // Folded away, the bar goes with the tabs, except on a new tab when
        // it is asked for on new tabs only: there it is the way to the
        // bookmarks with the column out of sight (#1625). With the address
        // above the page, its row stays when the column folds, and the bar
        // stays under it, as in other browsers (#1399).
        if tabsAway, !layout.toolbar {
            return layout.sidebar && prefs.bookmarksNewTabOnly && active?.isBlank == true
        }
        return !prefs.bookmarksNewTabOnly || (active?.isBlank ?? true)
    }
}

// The bookmarks bar: the top of the bookmarks, in a thin row above the page,
// as Chrome and Safari have one. A folder opens as a menu. What the row can't
// hold goes into a » at its end, a menu of the rest, as in Chrome and Safari
// (idea 958): the row once scrolled sideways, with nothing to show it did,
// and only a trackpad could scroll it.
//
// Off unless asked for — Settings › Tabs, or Bookmarks › Show Bookmarks Bar
// — since the page gives up a strip of its height to it. It goes with the
// tabs when they fold away (⌘S), except under the address's row above the
// page, which stays, and on a new tab with Show the bookmarks bar only on new
// tabs. A video filling the screen takes the bar away.
//
// Icons only (idea 980), also off unless asked for: every bookmark as its
// icon alone, its name on hover, as Edge's "Show icons only" and Vivaldi's
// "Icon only" do, rather than emptying each one's name (idea 334). Folders
// keep their names: every folder has the same icon, so a row of them would
// be a row of guesses, where a site's icon tells one from another.
//
// Each one can be dragged along the bar to a new place, as in Chrome and
// Safari (#512): a line shows where it will go, and a folder's middle takes
// it in. The bar is the bookmarks' top level, so this is the same order as
// the Bookmarks page and the column show.

struct BookmarksBar: View {
    @ObservedObject var browser: Browser
    let bookmarks: Bookmarks
    /// On the window's ground, above the page's card, with the tabs down the
    /// side: the ground's colour and no line of its own, the card's edge
    /// being the line (see CardEdge).
    var onFrame = false
    /// The page's colour, with the row above in it too (PageColour.swift),
    /// and whether the two are the page's card's first rows.
    var page: PageColour? = nil
    var inCard = false
    /// A drag drawn as under way, for the pictures of it: what is carried
    /// and where it would land.
    var carried: (id: Bookmark.ID, aim: BookmarkOutline.Aim)? = nil

    static let height: CGFloat = 30
    /// The space between two on the bar, and the air at its ends.
    static let gap: CGFloat = 2
    static let air: CGFloat = 10
    /// The » at the end, and the space before it.
    static let more: CGFloat = 22 + 4

    /// Each one's width as laid out, by id.
    @State private var widths: [Bookmark.ID: CGFloat] = [:]
    /// The bar's own width.
    @State private var room: CGFloat = 0
    /// The one being dragged along the bar, and where it would land.
    @State private var dragging: Bookmark.ID?
    @State private var aimed: BookmarkOutline.Aim?

    /// Where a drop lands on one, by how far across it the pointer is: the
    /// left half before it, the right half after. A folder's middle half
    /// takes it in, so its ends are still a place beside it.
    static func zone(at x: CGFloat, width: CGFloat, isFolder: Bool) -> BookmarkOutline.Zone {
        let part = x / max(width, 1)
        guard isFolder else { return part < 0.5 ? .before : .after }
        return part < 0.25 ? .before : part > 0.75 ? .after : .into
    }

    /// `id` dropped on `node`, the one at `index` on the bar. The bar is the
    /// top level, so before and after are places there.
    static func land(_ id: Bookmark.ID, on node: Bookmark, at index: Int, _ zone: BookmarkOutline.Zone, in bookmarks: Bookmarks) {
        switch zone {
        case .before: bookmarks.move(id, into: nil, at: index)
        case .after: bookmarks.move(id, into: nil, at: index + 1)
        case .into: bookmarks.move(id, into: node.id)
        }
    }

    /// How many, from the first, the bar holds in `room`, given their
    /// widths: all of them if they fit, or as many as fit beside the ».
    static func fit(_ widths: [CGFloat], room: CGFloat) -> Int {
        let open = room - 2 * air
        let all = widths.reduce(0, +) + gap * CGFloat(max(widths.count - 1, 0))
        guard all > open else { return widths.count }
        var end: CGFloat = 0
        for (index, width) in widths.enumerated() {
            end += (index == 0 ? 0 : gap) + width
            if end > open - more { return index }
        }
        return widths.count
    }

    @Environment(\.colorSchemeContrast) private var contrast
    private var greys: Greys { page.map { Greys.on($0, more: contrast == .increased) } ?? .white }

    var body: some View {
        let _ = Bench.count("bar")
        let roots = bookmarks.roots
        let shown = room > 0 ? BookmarksBar.fit(roots.map { widths[$0.id] ?? 0 }, room: room) : roots.count
        let hidden = Array(roots.dropFirst(shown))
        let _ = Bench.barHides(browser, hidden)
        // The row over the bar rather than in it: a row longer than the
        // window leaves the bar as wide as the window, held at its start.
        Color.clear.overlay(alignment: .leading) {
            HStack(spacing: BookmarksBar.gap) {
                ForEach(Array(roots.enumerated()), id: \.element.id) { index, node in
                    Item(node: node, iconsOnly: browser.prefs.bookmarksIconsOnly) {
                        if node.isFolder {
                            BookmarkMenu.shared.popUp(node)
                        } else if let text = node.url, let url = URL(string: text) {
                            browser.openBookmark(url)
                        }
                    }
                    .overlay {
                        // A middle-click: a bookmark in a new tab behind, a
                        // folder's bookmarks each in one (idea 959), as Brave
                        // and Firefox do; a folder's ⌘-click too, as Chrome
                        // does. A plain click still opens its menu, and a
                        // bookmark's ⌘-click is its own (openBookmark).
                        if let url = node.url.flatMap(URL.init(string:)) {
                            MiddleClick { browser.pickBookmark(url, inNewTab: true) }
                        } else if node.isFolder {
                            MiddleClick(command: true) { browser.openAll(node) }
                        }
                    }
                    .contextMenu { BookmarkActions(browser: browser, bookmarks: bookmarks, node: node) }
                    .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) {
                        widths[node.id] = $0.width
                        Bench.barLaid(node.id, $0)
                    }
                    .background {
                        if aimed == BookmarkOutline.Aim(id: node.id, zone: .into) {
                            RoundedRectangle(cornerRadius: 6, style: .continuous).fill(greys.over)
                        }
                    }
                    .overlay(alignment: aimed?.zone == .after ? .trailing : .leading) {
                        if aimed?.id == node.id, let zone = aimed?.zone, zone != .into {
                            // In the gap beside it, where it will go.
                            Capsule()
                                .fill(greys.ink.opacity(0.55))
                                .frame(width: 2, height: 18)
                                .offset(x: (zone == .after ? 1 : -1) * (BookmarksBar.gap / 2 + 1))
                        }
                    }
                    .onDrag {
                        dragging = node.id
                        settleWhenLetGo()
                        return NSItemProvider(object: node.id.uuidString as NSString)
                    }
                    .onDrop(of: [.text], delegate: Spot(
                        width: widths[node.id] ?? 1,
                        isFolder: node.isFolder,
                        allowed: { dragging != nil && dragging != node.id },
                        aim: { zone in
                            let aim = zone.map { BookmarkOutline.Aim(id: node.id, zone: $0) }
                            if aim != aimed { aimed = aim }
                        },
                        land: { zone in
                            guard let id = dragging else { return false }
                            aimed = nil
                            dragging = nil
                            withAnimation(Motion.settle) { BookmarksBar.land(id, on: node, at: index, zone, in: bookmarks) }
                            return true
                        }
                    ))
                    .opacity(index < shown ? (dragging == node.id ? 0.4 : 1) : 0)
                    .allowsHitTesting(index < shown)
                    .accessibilityHidden(index >= shown)
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, BookmarksBar.air)
        }
        .clipped()
        .overlay(alignment: .trailing) {
            if !hidden.isEmpty {
                More { BookmarkMenu.shared.popUp(hidden, title: "More Bookmarks") }
                    .padding(.trailing, BookmarksBar.air - 4)
            }
        }
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { room = $0 }
        .frame(height: BookmarksBar.height)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .contextMenu {
            Button("New Bookmark…") { bookmarks.askNew() }
            Button("New Folder…") { bookmarks.askNewFolder(in: nil) }
            Divider()
            Toggle("Show Icons Only", isOn: Binding(
                get: { browser.prefs.bookmarksIconsOnly },
                set: { browser.prefs.bookmarksIconsOnly = $0 }))
            Button("Show Bookmarks…") { browser.bookmarking = true }
            Button("Hide Bookmarks Bar") {
                withAnimation(Motion.glide) { browser.prefs.bookmarksBar = false }
            }
        }
        .background {
            ZStack {
                // On glass the window's ground, colour and all, shows
                // through (Glass.swift).
                if !browser.glassy { onFrame ? Palette.frame : Palette.ground }
                // The tabs' wash carried on under them, or the colour
                // stopped at the bar's edge.
                if !browser.glassy { SpaceWash(browser) }
                // In the card, one surface with a deep page under it, as
                // the address row above is (DeepUnder).
                if !browser.glassy, !onFrame { DeepUnder(browser: browser) }
                if let page { PageGroundAbove(colour: page, inCard: inCard, head: false) }
            }
        }
        .overlay(alignment: .bottom) {
            if !onFrame, page == nil { Rectangle().fill(Palette.hairline).frame(height: 1) }
        }
        .environment(\.greys, greys)
        .onAppear {
            if let carried { dragging = carried.id; aimed = carried.aim }
        }
    }

    /// SwiftUI says when one lands on the bar, not when it is let go
    /// anywhere else or the drag is called off, which would leave the line
    /// and the faded one where they were (as BookmarkOutline found, #391).
    /// The button coming up says it.
    private func settleWhenLetGo() {
        let aimed = $aimed, dragging = $dragging
        Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { timer in
            guard NSEvent.pressedMouseButtons & 1 == 0 else { return }
            timer.invalidate()
            MainActor.assumeIsolated {
                aimed.wrappedValue = nil
                dragging.wrappedValue = nil
            }
        }
    }

    /// One on the bar as a place to drop: which side of it, or into a
    /// folder, by where the pointer is across its width. Only a drag that
    /// began on this bar is taken; text from a page dragged over it isn't.
    private struct Spot: DropDelegate {
        let width: CGFloat
        let isFolder: Bool
        let allowed: () -> Bool
        let aim: (BookmarkOutline.Zone?) -> Void
        let land: (BookmarkOutline.Zone) -> Bool

        func validateDrop(info: DropInfo) -> Bool { allowed() }

        func dropUpdated(info: DropInfo) -> DropProposal? {
            guard allowed() else {
                aim(nil)
                return DropProposal(operation: .forbidden)
            }
            aim(BookmarksBar.zone(at: info.location.x, width: width, isFolder: isFolder))
            return DropProposal(operation: .move)
        }

        func dropExited(info: DropInfo) { aim(nil) }

        func performDrop(info: DropInfo) -> Bool {
            guard allowed() else { return false }
            return land(BookmarksBar.zone(at: info.location.x, width: width, isFolder: isFolder))
        }
    }

    /// The » at the bar's end, when some don't fit: a menu of those.
    struct More: View {
        let act: () -> Void
        @Environment(\.greys) private var greys
        @State private var hovering = false

        var body: some View {
            Button(action: act) {
                Image(systemName: "chevron.right.2")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(hovering ? greys.ink : greys.quiet)
                    .frame(width: 22, height: 22)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hovering ? greys.over : .clear))
                    .contentShape(Rectangle())
            }
            .buttonStyle(Gives(to: 0.9))
            .hovers($hovering)
            .help("More bookmarks")
            .accessibilityLabel("More Bookmarks")
        }
    }

    /// One on the bar. A bookmark without a name is its icon alone, in a
    /// square as tall as the others, its address on hover; with icons only
    /// (idea 980) every bookmark is, its name on hover.
    struct Item: View {
        let node: Bookmark
        var iconsOnly = false
        let act: () -> Void
        @Environment(\.greys) private var greys
        @State private var hovering = false

        /// Its icon alone: renamed to nothing, or every bookmark with icons
        /// only. A folder keeps its name.
        static func bare(_ node: Bookmark, iconsOnly: Bool) -> Bool {
            node.unnamed || (iconsOnly && !node.isFolder)
        }

        /// What hovering it says: with icons only its name (or, without one,
        /// its address); otherwise its address, as before.
        static func tip(_ node: Bookmark, iconsOnly: Bool) -> String {
            iconsOnly && !node.isFolder ? node.label : (node.url ?? node.title)
        }

        var body: some View {
            let bare = Item.bare(node, iconsOnly: iconsOnly)
            HStack(spacing: 6) {
                if node.isFolder {
                    Image(systemName: "folder")
                        .font(.system(size: 10.5))
                        .foregroundStyle(greys.quiet)
                } else {
                    Mark(icon: Favicons.shared.cached(for: node.address), letter: String((node.host ?? "•").prefix(1)).uppercased(), size: 13)
                }
                if !bare {
                    Text(node.title)
                        .font(.system(size: 12))
                        .foregroundStyle(greys.ink)
                        .lineLimit(1)
                        .frame(maxWidth: 150, alignment: .leading)
                        .fixedSize(horizontal: true, vertical: false)
                }
                if node.isFolder {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 7.5, weight: .semibold))
                        .foregroundStyle(greys.quiet)
                }
            }
            .padding(.horizontal, bare ? 0 : 8)
            .frame(minWidth: bare ? 22 : nil)
            .frame(height: 22)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hovering ? greys.over : .clear))
            .contentShape(Rectangle())
            .pressed(to: 0.96, act)
            .hovers($hovering)
            .help(Item.tip(node, iconsOnly: iconsOnly))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(node.label)
            .accessibilityAddTraits(node.isFolder ? .isButton : .isLink)
        }
    }
}

/// What a right-click on a bookmark or a folder offers, on the bar above the
/// page and in the column alike (SideBookmarks), in the list under the
/// bookmark button and on the Bookmarks page (BookmarkOutline, #1802), and
/// on a bookmark in a folder's menu or the bar's » (BookmarkMenu, #339).
/// One list of entries, drawn by SwiftUI as a context menu or made into an
/// NSMenu for the menus AppKit draws, so no place offers less than another.
struct BookmarkActions: View {
    let browser: Browser
    let bookmarks: Bookmarks
    let node: Bookmark
    /// A folder made inside `node`, for a list that opens `node` to show it.
    var made: (Bookmark.ID) -> Void = { _ in }

    /// One line of the menu.
    enum Entry {
        case button(String, destructive: Bool = false, enabled: Bool = true, run: @MainActor () -> Void)
        case line
        case menu(String, [Entry])
    }

    /// Whether `node` sits in a folder rather than at the top level, so
    /// Move to can take it out.
    static func inFolder(_ node: Bookmark, _ roots: [Bookmark]) -> Bool {
        !roots.contains { $0.id == node.id }
    }

    var body: some View {
        Lines(entries: entries)
    }

    /// The same entries as a menu AppKit shows, for a bookmark in a menu of
    /// its own, where no SwiftUI context menu can be had.
    var menu: NSMenu {
        BookmarkActions.menu(entries, title: node.title)
    }

    var entries: [Entry] {
        if node.isFolder { return folderEntries(node) }
        guard let url = node.url.flatMap(URL.init(string:)) else { return [] }
        return bookmarkEntries(node, url)
    }

    func bookmarkEntries(_ node: Bookmark, _ url: URL) -> [Entry] {
        var out: [Entry] = [
            .button("Open in New Tab") { browser.pickBookmark(url, inNewTab: true) },
            .button("Open in New Window") { browser.openInNewWindow([url]) },
        ]
        if browser.prefs.splitView {
            out.append(.button("Open in Split View") { browser.openInSplit(url) })
        }
        out += [
            .button("Open in Private Window") { Browsers.newPrivateWindow(opening: url) },
        ]
        out += OtherBrowsers.entries(url, in: browser)
        out += [
            .line,
            .button("Rename…") { bookmarks.askRename(node) },
            .button("Edit Address…") { bookmarks.askAddress(node) },
            .button("Copy Link") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url.absoluteString, forType: .string)
            },
            .line,
        ]
        out += moveEntries(node)
        out.append(.button("Remove", destructive: true) { bookmarks.askRemove(node) })
        return out
    }

    func folderEntries(_ node: Bookmark) -> [Entry] {
        let urls = (node.children ?? []).compactMap { $0.url.flatMap(URL.init(string:)) }
        let some = !urls.isEmpty
        var out: [Entry] = [
            .button("Open All in New Tabs", enabled: some) { browser.openAll(node) },
            .button("Open All in New Window", enabled: some) { browser.openInNewWindow(urls) },
        ]
        if browser.prefs.usesTabGroups {
            out.append(.button("Open All in Tab Group", enabled: some) { browser.openInTabGroup(urls, named: node.title) })
        }
        let made = made
        out += [
            .line,
            .button("Rename…") { bookmarks.askRename(node) },
            .button("New Bookmark Inside…") { bookmarks.askNew(in: node.id) },
            .button("New Folder Inside…") { bookmarks.askNewFolder(in: node.id, made: made) },
            .line,
        ]
        out += moveEntries(node)
        out.append(.button("Remove", destructive: true) { bookmarks.askRemove(node) })
        return out
    }

    /// Move to, when there is anywhere to move it: out of its folder, as
    /// the lists' own menus always offered, and into any folder not in it.
    func moveEntries(_ node: Bookmark) -> [Entry] {
        let targets = Bookmarks.folders(bookmarks.roots).filter { !Bookmarks.holds($0.node.id, node) }
        let inFolder = BookmarkActions.inFolder(node, bookmarks.roots)
        guard !targets.isEmpty || inFolder else { return [] }
        var into: [Entry] = []
        if inFolder {
            into.append(.button("Top Level") { bookmarks.move(node.id, into: nil) })
            if !targets.isEmpty { into.append(.line) }
        }
        for target in targets {
            let id = target.node.id
            into.append(.button(String(repeating: "   ", count: target.depth) + target.node.title) {
                bookmarks.move(node.id, into: id)
            })
        }
        return [.menu("Move to", into)]
    }

    /// The entries as a menu AppKit draws. It has no red for a destructive
    /// item, so Remove reads as the others do there, as in Finder's menus.
    static func menu(_ entries: [Entry], title: String) -> NSMenu {
        let menu = NSMenu(title: title)
        // An entry says itself whether it can be picked.
        menu.autoenablesItems = false
        for entry in entries {
            switch entry {
            case let .button(title, _, enabled, run):
                let item = Run(title: title, run: run)
                item.isEnabled = enabled
                menu.addItem(item)
            case .line:
                menu.addItem(.separator())
            case let .menu(title, kids):
                let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                item.submenu = BookmarkActions.menu(kids, title: title)
                menu.addItem(item)
            }
        }
        return menu
    }

    /// The entries as SwiftUI's context menu draws them.
    private struct Lines: View {
        let entries: [Entry]

        var body: some View {
            ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                switch entry {
                case let .button(title, destructive, enabled, run):
                    Button(title, role: destructive ? .destructive : nil, action: run)
                        .disabled(!enabled)
                case .line:
                    Divider()
                case let .menu(title, kids):
                    Menu(title) { Lines(entries: kids) }
                }
            }
        }
    }

    /// A menu row that runs its entry's closure, its own target.
    private final class Run: NSMenuItem {
        private let run: @MainActor () -> Void

        init(title: String, run: @escaping @MainActor () -> Void) {
            self.run = run
            super.init(title: title, action: #selector(fire), keyEquivalent: "")
            target = self
        }

        required init(coder: NSCoder) { fatalError() }

        // AppKit sends a menu's actions on the main thread.
        @objc private func fire() { MainActor.assumeIsolated { run() } }
    }
}

/// The bookmarks bar at the top of the column (Settings › Appearance › Tabs
/// › Show the bookmarks bar in the sidebar), in every space, before the pinned rows:
/// a row for each bookmark and folder on the bar, and a line under them.
/// A bookmark goes to the tab already open for it, where the bar opens
/// another (Browser.openSideBookmark); a folder opens as the bar's menu.
/// With the column icons only, each is a tile, its name the
/// tooltip. With the bar's own Show Icons Only, the bookmarks between two
/// folders are tiles side by side, as many as fit across, and the folders
/// keep their rows and names, as on the bar.
struct SideBookmarks: View {
    let browser: Browser
    /// Where this window has its tabs (#502).
    private var layout: TabLayout { browser.layout }
    @ObservedObject var prefs: Preferences
    let bookmarks: Bookmarks
    var compact = false
    /// Whether it draws its line under it: not with the column's keep line
    /// (KeepLine) straight after, nothing between them, where the two read
    /// as one line drawn twice (idea 1255).
    var lined = true
    /// The width the column has for it, inside its margins: how many tiles
    /// go across with icons only.
    var room: CGFloat = 0

    private static let gap: CGFloat = 2
    /// The line under them, and the air either side of it.
    private static let line: CGFloat = 1 + 2 * 6

    /// How tall it is drawn, for the column's sums (SideBar.rowsEnd), which
    /// can't wait for a measurement.
    static func height(_ count: Int, row: CGFloat, lined: Bool = true) -> CGFloat {
        count == 0 ? 0 : CGFloat(count) * row + CGFloat(count - 1) * gap + (lined ? line : 0)
    }

    /// What it draws, line by line, each a row's height: a row for each
    /// bookmark and folder; with icons only (`tiles`), the bookmarks between
    /// two folders share lines of square tiles, `row` wide, as many as fit
    /// in `room`, in the bar's order. A line of tiles holds no folder.
    static func lines(_ roots: [Bookmark], tiles: Bool, room: CGFloat, row: CGFloat) -> [[Bookmark]] {
        guard tiles else { return roots.map { [$0] } }
        let across = max(1, Int((room + gap) / (row + gap)))
        var lines: [[Bookmark]] = []
        var run: [Bookmark] = []
        for node in roots {
            if node.isFolder {
                if !run.isEmpty { lines.append(run); run = [] }
                lines.append([node])
            } else {
                run.append(node)
                if run.count == across { lines.append(run); run = [] }
            }
        }
        if !run.isEmpty { lines.append(run) }
        return lines
    }

    /// Show Icons Only, in the column: not with the column icons only,
    /// where every bookmark is a tile already.
    static func tiles(_ prefs: Preferences, compact: Bool) -> Bool {
        prefs.bookmarksIconsOnly && !compact
    }

    var body: some View {
        let tiles = SideBookmarks.tiles(prefs, compact: compact)
        let lines = SideBookmarks.lines(bookmarks.roots, tiles: tiles, room: room, row: layout.sideRow)
        VStack(spacing: 0) {
            VStack(alignment: compact ? .center : .leading, spacing: SideBookmarks.gap) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    if tiles, let first = line.first, !first.isFolder {
                        HStack(spacing: SideBookmarks.gap) {
                            ForEach(line) { node in
                                Row(browser: browser, prefs: prefs, bookmarks: bookmarks, node: node, compact: false, tile: true)
                            }
                        }
                    } else {
                        ForEach(line) { node in
                            Row(browser: browser, prefs: prefs, bookmarks: bookmarks, node: node, compact: compact)
                        }
                    }
                }
            }
            if lined {
                Rectangle()
                    .fill(Palette.hairline)
                    .frame(height: 1)
                    // As wide as the column's own lines (KeepLine).
                    .padding(.horizontal, compact ? 8 : 10)
                    .padding(.vertical, 6)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private struct Row: View {
        @Environment(\.greys) private var greys
        let browser: Browser
        /// Where this window has its tabs (#502).
        private var layout: TabLayout { browser.layout }
        @ObservedObject var prefs: Preferences
        let bookmarks: Bookmarks
        let node: Bookmark
        let compact: Bool
        /// One of a line of tiles (Show Icons Only): its icon alone, its
        /// name on hover.
        var tile = false
        @State private var hovering = false

        private var url: URL? { node.url.flatMap(URL.init(string:)) }
        private var title: String { node.unnamed ? (node.host ?? node.title) : node.title }

        var body: some View {
            Group {
                if compact {
                    mark.frame(width: Metrics.iconTile, height: Metrics.iconTile)
                } else if tile {
                    mark.frame(width: layout.sideRow, height: layout.sideRow)
                } else {
                    HStack(spacing: 8) {
                        mark.frame(width: prefs.sideMark - 1)
                        Text(title)
                            .font(.system(size: prefs.sideTitle))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 0)
                        if node.isFolder {
                            // Opens as a menu, as on the bar: not a folder
                            // that folds open in place, as the pinned ones do.
                            Image(systemName: "chevron.right")
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundStyle(Palette.muted)
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(height: layout.sideRow)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .foregroundStyle(prefs.highContrastText || hovering ? Palette.ink : Palette.soft)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(hovering ? greys.hover : .clear))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .pressed {
                if node.isFolder {
                    BookmarkMenu.shared.popUp(node, inSidebar: true)
                } else if let url {
                    browser.openSideBookmark(url)
                }
            }
            .overlay {
                if let url {
                    MiddleClick { browser.pickBookmark(url, inNewTab: true) }
                } else if node.isFolder {
                    MiddleClick(command: true) { browser.openAll(node) }
                }
            }
            .hovers($hovering)
            .contextMenu { BookmarkActions(browser: browser, bookmarks: bookmarks, node: node) }
            .help(compact ? title : tile ? BookmarksBar.Item.tip(node, iconsOnly: true) : (node.url ?? node.title))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityAddTraits(node.isFolder ? .isButton : .isLink)
        }

        @ViewBuilder
        private var mark: some View {
            if node.isFolder {
                Image(systemName: "folder")
                    .font(.system(size: compact ? 12 : 11))
                    .foregroundStyle(Palette.muted)
            } else {
                // Letters or icons, as the tabs show them; a tile its icon,
                // as on the bar.
                Mark(icon: tile || prefs.glyph == .icons ? Favicons.shared.cached(for: node.address) : nil,
                     letter: String((node.host ?? "•").prefix(1)).uppercased(), size: compact ? 16 : tile ? 15 : prefs.sideMark - 1)
            }
        }
    }
}
