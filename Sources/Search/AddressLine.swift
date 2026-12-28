import AppKit
import SwiftUI

// The address of the page in front, always in sight, for whoever wants it
// (Settings › Appearance › Window › Always show the address bar, #1227,
// #1240), with the site card's button at its end. Off, the address shows
// when you go to change it, with ⌘L. On, it sits
// at the top of the column, as tall as a tab and in line with them, or in a
// row of its own under the tabs across the top (AddressRow). With the tabs
// down a side it can go above the page instead, in that same row with the
// extensions after it (Toolbar.swift).
//
// At rest it says where the page is from, as the tab at rest does
// (AtRestLine): the site in ink, not the whole address in grey, which read
// as a text box nobody meant you to touch. After the site, dim, what the
// page is: its title, as Dia says it (#1635), when it says more than the
// site does; under the pointer the page's path takes its place, and a click
// the whole address, as before. It answers the pointer as a
// button does: a little brighter under it, and lifted off the column once
// clicked.
//
// A click there is ⌘L's editing, in place: the same field, the address in
// it to type over, and the same suggestions hanging under the line rather
// than in the middle of the page (Browser.inlineEdit). The line lifts off
// the column while it is typed in. ⌘L itself still raises its field over
// the page. A click anywhere else puts it away, as Escape does. Search's own
// pages show their own address, and a tab with nothing in it what to type.
//
// It stays where it is on an empty tab and with no tab at all, saying what
// to type: gone there, everything under it in the column moved up and down
// as tabs opened and closed. A click on it then is a click in the field in
// the middle of the window, which is that tab's.

// At rest it is the address and the pinned extensions, nothing else, as in
// Arc: the site controls and the puzzle come under the pointer, and stay
// while one of their cards or lists is up (Wakes). Their room is kept for
// them at rest, so the address doesn't move as they come. A site with a
// Boost keeps its controls in sight, a dot in the space's colour on them
// (SiteDoor): Boost lives in their card now, not on a paintbrush of its own.

enum AddressWidth: String, CaseIterable, Identifiable {
    case small, medium

    var id: String { rawValue }

    var title: String {
        switch self {
        case .small: return "Small"
        case .medium: return "Medium"
        }
    }

    var width: CGFloat {
        switch self {
        case .small: return 220
        case .medium: return 340
        }
    }
}

/// Where the address sits with the tabs down a side (Preferences.addressPlace).
enum AddressPlace: String, CaseIterable, Identifiable {
    case side, page

    var id: String { rawValue }
}

struct AddressLine: View {
    @ObservedObject var browser: Browser
    /// A tab's height in the column; the row's across the top.
    var height: CGFloat = 28
    /// In the column, which cuts off whatever passes its edge: typed in, the
    /// card is drawn by the column instead (AddressCard.Place), out over the
    /// page.
    var inColumn = false
    /// In the row under the tabs across the top (AddressRow): on the page's
    /// own ground, its path always said, and no button of its own.
    var row = false
    /// At the field's far end, after the site card's button, which comes
    /// and goes under the pointer: the pinned extensions and the puzzle, in
    /// the column (ExtensionsAtAddress). After it, so they stay put.
    var trailing: AnyView? = nil
    /// In the row above the page (Toolbar): carried off, a press on it moves
    /// the window rather than editing the address, as Arc's does (#396).
    var movesWindow = false

    /// The size it is said in: a tab title's in the column, and the same
    /// whatever the column has above the page.
    private var size: CGFloat { inColumn ? browser.prefs.sideTitle : 13 }

    /// The line's own coordinates, for what is drawn in it at rest
    /// (DrawnAtRest).
    static let space = "addressLine"

    /// Whether the line last laid out offers the page's title at rest, for
    /// the bench's pictures of the column.
    @MainActor static var benchTitled = false

    /// The bench pictures the line as it is under the pointer.
    @MainActor static var benchHovering = false

    var body: some View {
        // The tab says when its address changes; the browser only which tab.
        if let tab = browser.active {
            Shown(browser: browser, tab: tab, height: height, size: size, inColumn: inColumn, row: row, trailing: trailing,
                  movesWindow: movesWindow).id(tab.id)
        } else {
            Empty(browser: browser, height: height, size: size, row: row, trailing: trailing, movesWindow: movesWindow)
        }
    }

    /// What an empty line says, there to be typed over.
    private struct Ask: View {
        @Environment(\.greys) private var greys

        var body: some View {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(greys.muted)
            Text("Search or enter address")
                .foregroundStyle(greys.muted)
                .lineLimit(1)
        }
    }

    /// With no tab in front: the line as it stands on an empty one, and a
    /// click on it a new tab.
    private struct Empty: View {
        let browser: Browser
        let height: CGFloat
        let size: CGFloat
        let row: Bool
        let trailing: AnyView?
        let movesWindow: Bool
        @Environment(\.greys) private var greys
        @State private var hovering = false

        var body: some View {
            HStack(spacing: 6) {
                Ask()
                Spacer(minLength: 0)
                if let trailing { trailing }
            }
            .font(.system(size: size))
            .padding(.leading, row ? 8 : 12)
            .padding(.trailing, trailing == nil ? 12 : 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: height)
            .background(row ? (hovering ? greys.hover : .clear) : hovering ? greys.pinLive : greys.tile, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .overlay { if movesWindow { DragOrClick { browser.newTab() } } }
            .onTapGesture { browser.newTab() }
            .animation(Motion.quick, value: hovering)
            .modifier(Wakes(browser: browser, hovering: hovering))
            .accessibilityElement()
            .accessibilityLabel("Search or enter address")
            .accessibilityAddTraits(.isButton)
        }
    }

    private struct Shown: View {
        @ObservedObject var browser: Browser
        @ObservedObject var tab: Tab
        let height: CGFloat
        let size: CGFloat
        let inColumn: Bool
        let row: Bool
        let trailing: AnyView?
        let movesWindow: Bool
        @Environment(\.greys) private var greys
        /// For the dev mark, a site in Developer Mode.
        @ObservedObject private var mode = DevMode.shared
        @Environment(\.puzzleEndsAddress) private var puzzleEnds
        /// The line and its site button, for the site card to hang under.
        @State private var line = ViewAnchor.Box()
        @State private var options = ViewAnchor.Box()
        @State private var hovering = false
        @State private var width: CGFloat = 0
        /// Where the buttons drawn at rest after the address start, and how
        /// wide the line's content is: the title may run up to the first
        /// of them, or to the end.
        @State private var drawn: [CGFloat] = []
        @State private var content: CGFloat = 0
        @State private var titleStart: CGFloat = 0
        /// The site as laid out, and as wide as it is whole: cut, it is
        /// said alone, the title left for the tab below. The site is what
        /// can be trusted, and it reads whole before anything else.
        @State private var site: CGFloat = 0
        @State private var siteWhole: CGFloat = 0
        private var siteCut: Bool { site < siteWhole - 0.5 }
        private var titleOffered: Bool { !lit && !row && !siteCut && titled != nil }
        private var reach: CGFloat { min(content, (drawn.min() ?? .infinity) - 6) }

        private var url: URL? { tab.page?.url ?? tab.address }
        private var rest: AtRest? { AtRest.of(url) }
        /// What follows the site, said under the pointer: the page's own path.
        private var path: String? {
            guard let url, url.scheme == "http" || url.scheme == "https" else { return nil }
            let path = url.path() + (url.query().map { "?" + $0 } ?? "")
            return path.isEmpty || path == "/" ? nil : path.removingPercentEncoding ?? path
        }
        /// What the page is, said after the site at rest (AtRest.beside):
        /// the page's own title, once the page it belongs to has arrived. A
        /// tab on its way somewhere still has the last page's title, which
        /// mustn't be said beside the next one's site.
        private var titled: String? {
            guard let rest, AtRest.of(tab.restAddress) == rest else { return nil }
            return rest.beside(tab.title)
        }
        private var lit: Bool { hovering || AddressLine.benchHovering }
        /// A site in Developer Mode, marked in the field (DevMark).
        private var dev: Bool { tab.page == nil && mode.isOn(tab) }
        private var editing: Bool { browser.editingInline }

        var body: some View {
            HStack(spacing: 6) {
                if let title = tab.page?.title {
                    // One of Lun's own pages: its name.
                    Text(title).foregroundStyle(greys.ink).lineLimit(1)
                } else if let rest {
                    if rest.kind == .notSecure {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(greys.warning)
                            .help("Not secure")
                            .accessibilityLabel("Not secure")
                    }
                    HStack(spacing: 0) {
                        AtRestLine(rest: rest, size: size, ink: greys.ink, dim: greys.muted, says: false, weight: .regular)
                            .layoutPriority(1)
                            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { site = $0 }
                            // Its whole width, uncut, to tell when it is cut.
                            .background {
                                AtRestLine(rest: rest, size: size, ink: greys.ink, dim: greys.muted, says: false, weight: .regular)
                                    .fixedSize()
                                    .hidden()
                                    .accessibilityHidden(true)
                                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { siteWhole = $0 }
                            }
                        if lit || row, let path {
                            Text(path)
                                .foregroundStyle(greys.muted)
                                .lineLimit(1)
                                .fixedSize()
                                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                                .clipped()
                                .mask {
                                    HStack(spacing: 0) {
                                        Rectangle()
                                        LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 16)
                                    }
                                }
                        } else if !lit, !row, !siteCut, let titled {
                            // Out over the room kept for the buttons that
                            // wait for the pointer, while they wait: under
                            // it the path takes the title's place anyway.
                            Overhang(reach: reach - titleStart) {
                                TitleBeside(title: titled, dim: greys.muted)
                            }
                            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(AddressLine.space)).minX } action: { titleStart = $0 }
                        }
                    }
                    // Dropped in a Finder folder it is a .webloc (#1529).
                    // Above the page a press carried off moves the window.
                    .dragsAddress(of: tab, when: !movesWindow)
                } else {
                    Ask()
                }
                Spacer(minLength: 0)
                if row, dev {
                    // No room of its own in a row: at its end, and gone
                    // under the pointer for the rest of the address.
                    DevMark().opacity(lit ? 0 : 1)
                }
                if tab.isWeb, !row {
                    // The site card (#1240), for a page on the web: its
                    // room kept at rest, the button itself under the
                    // pointer or for a boosted site (SiteDoor).
                    SiteDoor(browser: browser, tab: tab) { siteCard() }
                        .background(ViewAnchor(box: options))
                }
                if let trailing { trailing }
            }
            .coordinateSpace(name: AddressLine.space)
            .onChange(of: titleOffered, initial: true) { AddressLine.benchTitled = titleOffered }
            .onPreferenceChange(DrawnAtRest.self) { drawn = $0 }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { content = $0 }
            // A quiet mark, not the status line's "dev" chip: a filled pill
            // crowded the address in a narrow column (127.0.0.1 cut to
            // "12….0.1"). The status line under the page has the rest
            // (DevStatus.swift).
            .environment(\.devMarkSlot, !dev || row ? .none : puzzleEnds ? .puzzle : .door)
            .font(.system(size: size))
            .padding(.leading, row ? 8 : 12)
            .padding(.trailing, trailing != nil || tab.isWeb && !row ? 4 : 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: height)
            .background(row ? (lit ? greys.hover : .clear) : lit ? greys.pinLive : greys.tile, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            // Under the card while it is open, which takes its place.
            .opacity(editing ? 0 : 1)
            .animation(Motion.quick, value: lit)
            .background(ViewAnchor(box: line))
            .contentShape(Rectangle())
            .hovers($hovering)
            .modifier(Wakes(browser: browser, hovering: hovering))
            // Not while the card is open over it, which takes its own presses.
            .overlay { if movesWindow { DragOrClick(armed: !editing) { press() } } }
            .onTapGesture { press() }
            .keepsOwnAddress(of: tab, in: browser, when: inColumn)
            .shortcutHelp("Type an address or a search", "file.openAddress")
            // The button waits for the pointer.
            .contextMenu {
                if tab.isWeb { Button("Site Settings…") { siteCard() } }
                // The page's link to another device or app, as from its tab (Sharing.swift).
                if let link = tab.shareLink { ShareLink(item: link) { Text("Share…") } }
            }
            // Where the column is to draw the card.
            .anchorPreference(key: AddressCard.Place.self, value: .bounds) { editing && inColumn ? $0 : nil }
            // Across the top nothing cuts it off: it opens where it is.
            .overlay(alignment: .topLeading) {
                if editing && !inColumn {
                    AddressCard(browser: browser, height: height, width: min(width, Metrics.fieldWidth), line: min(width, Metrics.fieldWidth))
                        // A card of its own over the row, not on its colour.
                        .environment(\.greys, .white)
                }
            }
            .animation(editing ? Motion.settle : Motion.quick, value: editing)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        }

        private func press() {
            // An empty tab's field is the one in the middle of the window.
            if tab.isBlank {
                browser.askFocus()
            } else if !browser.editing {
                browser.edit()
                browser.inlineEdit = true
            }
        }

        private func siteCard() {
            guard let under = line.view else { return }
            SiteCardPanel.toggle(for: tab, in: browser, under: under, button: options.view ?? under)
        }
    }
}

/// The page's title after the site in the address field at rest (#1635): a
/// dot, then the title, dim, faded out where the column is too narrow for
/// all of it, as a tab's title is. With no room for a word of it, none of it
/// is drawn, rather than a dot and nothing after it, and the site stands
/// alone. A title written right to left is cut at its end, which is on its
/// left, so its first words stay.
private struct TitleBeside: View {
    let title: String
    let dim: Color
    /// The least room it is cut to: the dot and a word or so before the
    /// fade.
    private static let least: CGFloat = 40

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                Text(" · ")
                Text(title)
            }
            .lineLimit(1)
            .fixedSize()
            HStack(spacing: 0) {
                Text(" · ").fixedSize()
                if Self.rightToLeft(title) {
                    Text(title).lineLimit(1).truncationMode(.tail)
                } else {
                    FadingLine(text: title)
                }
            }
            .frame(minWidth: 0, idealWidth: Self.least, maxWidth: .infinity, alignment: .leading)
            Color.clear.frame(width: 0, height: 0)
        }
        .foregroundStyle(dim)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }

    /// Whether the first letter of `text` is one written right to left
    /// (Hebrew, Arabic and the scripts near them), as the text's own
    /// direction is decided.
    static func rightToLeft(_ text: String) -> Bool {
        guard let first = text.unicodeScalars.first(where: \.properties.isAlphabetic) else { return false }
        switch first.value {
        case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF: return true
        default: return false
        }
    }
}

/// A view laid out in its slot but given room up to `reach` from where it
/// starts, past the slot's end: the title at rest, over the room the
/// buttons that wait for the pointer keep while they wait. It never asks
/// the row for more than the slot, so nothing else moves for it.
private struct Overhang: Layout {
    let reach: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let size = child.sizeThatFits(widened(proposal))
        return CGSize(width: min(size.width, proposal.width ?? size.width), height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading,
                              proposal: widened(ProposedViewSize(width: bounds.width, height: bounds.height)))
    }

    private func widened(_ proposal: ProposedViewSize) -> ProposedViewSize {
        guard let width = proposal.width, width.isFinite else { return proposal }
        return ProposedViewSize(width: max(width, reach), height: proposal.height)
    }
}

/// Where the things drawn at rest after the address in its line start (a
/// boosted site's controls, a pinned extension, the dev mark in a button's
/// room, a button with the keyboard's focus): the page's title at rest
/// stops short of the first. A button waiting for the pointer says
/// nothing, and its room is the title's.
struct DrawnAtRest: PreferenceKey {
    static let defaultValue: [CGFloat] = []
    static func reduce(value: inout [CGFloat], nextValue: () -> [CGFloat]) { value += nextValue() }
}

extension View {
    /// Says where this starts in an address's line while `drawn` (DrawnAtRest).
    func drawnAtRest(_ drawn: Bool) -> some View {
        background {
            if drawn {
                GeometryReader { place in
                    Color.clear.preference(key: DrawnAtRest.self, value: [place.frame(in: .named(AddressLine.space)).minX])
                }
            }
        }
    }
}

/// Whether the row the address is in is awake: under the pointer, or with
/// the site card, Boost or the puzzle's list up. Nil outside such a row,
/// where the buttons that wait for it are always there (the tabs across
/// the top, the column's top row with no address).
private struct AddressAwake: EnvironmentKey {
    static let defaultValue: Bool? = nil
}

extension EnvironmentValues {
    var addressAwake: Bool? {
        get { self[AddressAwake.self] }
        set { self[AddressAwake.self] = newValue }
    }
}

/// Whether the puzzle's list is up, said up to the row it is in (Wakes).
struct PuzzleListed: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

/// The row an address is in, awake while the pointer is over it or one of
/// its cards or lists is up: the site controls and the puzzle in it show
/// then, and at rest only the address and the pinned extensions do.
struct Wakes: ViewModifier {
    @ObservedObject var browser: Browser
    /// Under the pointer, as the row's own hover says.
    var hovering: Bool? = nil
    @ObservedObject private var card = SiteCardPanel.up
    /// A row inside a row that is awake (the address in Toolbar's).
    @Environment(\.addressAwake) private var outer
    @State private var under = false
    @State private var listed = false

    func body(content: Content) -> some View {
        let awake = outer == true || (hovering ?? under) || AddressLine.benchHovering || listed
            || (card.tab != nil && card.tab == browser.activeID) || browser.boosting != nil
        content
            .environment(\.addressAwake, awake)
            .onHover { under = $0 }
            .onPreferenceChange(PuzzleListed.self) { listed = $0 }
    }
}

/// The site's controls, the sliders (#1240): the site card, with Boost
/// first in it. Waits for the pointer in an address's row (Wakes), but
/// stays in sight while its card is up, while it has the keyboard's focus,
/// and for a site that is boosted, with a dot in the space's colour so a
/// boosted site still says so at rest. Hidden, it keeps its room and
/// VoiceOver still finds it.
struct SiteDoor: View {
    @ObservedObject var browser: Browser
    @ObservedObject var tab: Tab
    @ObservedObject var curtain: Curtain
    @ObservedObject var styles: SiteStyles
    let act: () -> Void
    @ObservedObject private var card = SiteCardPanel.up
    @Environment(\.greys) private var greys
    @Environment(\.addressAwake) private var awake
    @Environment(\.devMarkSlot) private var devMark
    @FocusState private var focused: Bool

    init(browser: Browser, tab: Tab, act: @escaping () -> Void) {
        self.browser = browser
        self.tab = tab
        self.curtain = browser.curtain
        self.styles = .shared
        self.act = act
    }

    /// Whether `tab`'s site wears the dot.
    @MainActor static func boosted(_ tab: Tab, curtain: Curtain, styles: SiteStyles) -> Bool {
        BoostDoor.strong(BoostDoor.host(for: tab), curtain: curtain, styles: styles)
    }

    /// Whether it is in sight, in a row awake or not (nil: no such row).
    static func shown(awake: Bool?, boosted: Bool, open: Bool, focused: Bool) -> Bool {
        awake != false || boosted || open || focused
    }

    var body: some View {
        let boosted = SiteDoor.boosted(tab, curtain: curtain, styles: styles)
        let open = card.tab == tab.id
        let shown = SiteDoor.shown(awake: awake, boosted: boosted, open: open, focused: focused)
        Door(icon: "slider.horizontal.3", on: open, help: "Site Settings", act: act)
            .focused($focused)
            .overlay(alignment: .topTrailing) {
                if boosted {
                    Circle()
                        .fill(greys.accent(browser.washSpace.tint))
                        .frame(width: 6, height: 6)
                        .padding(2)
                        .allowsHitTesting(false)
                }
            }
            .accessibilityValue(boosted ? "Boosted" : "")
            .opacity(shown ? 1 : 0)
            // The dev mark in its room while it is away (DevMarkSlot).
            .background { if devMark == .door { DevMark().opacity(shown ? 0 : 1) } }
            .animation(Motion.quick, value: shown)
            .drawnAtRest(shown || devMark == .door)
    }
}

/// The site controls for the tab in front, hanging their card from
/// themselves: in a row of doors with no address to have them (the tabs
/// across the top with no address row, the column's top row).
struct SiteDoorHere: View {
    @ObservedObject var browser: Browser
    @State private var here = ViewAnchor.Box()

    var body: some View {
        if let tab = browser.active, tab.isWeb {
            SiteDoor(browser: browser, tab: tab) {
                guard let view = here.view else { return }
                SiteCardPanel.toggle(for: tab, in: browser, under: view, button: view)
            }
            .background(ViewAnchor(box: here))
        }
    }
}

/// With the tabs across the top, the row under them: back, forward and
/// reload, the page's address, and what is done with the page most. The first
/// row of the page's card, on its ground.
struct AddressRow: View {
    @ObservedObject var browser: Browser
    /// Above the page with the tabs down a side (Toolbar): the address and
    /// the air after the three doors move the window too (#396).
    var movesWindow = false
    /// What it is drawn with: another ground's in the page's colour.
    var greys = Greys.white
    private var bookmarks: Bookmarks { browser.bookmarks }

    var body: some View {
        HStack(spacing: 2) {
            if browser.prefs.helmDoors > 0 {
                Helm(browser: browser)
                    .padding(.trailing, 6)
                    .background(alignment: .trailing) { if movesWindow { DragStrip().frame(width: 6) } }
            }
            AddressLine(browser: browser, height: 28, row: true, movesWindow: movesWindow)
                .frame(maxWidth: .infinity, alignment: .leading)
                .zIndex(1)
            if let tab = browser.active, tab.isWeb {
                Page(browser: browser, tab: tab, kept: tab.address.map { bookmarks.bookmark(for: $0) != nil } ?? false)
            }
        }
        // The site controls wait for the pointer here too (Wakes).
        .modifier(Wakes(browser: browser))
        .environment(\.greys, greys)
    }

    /// Watches the tab: its address changes with nothing of the browser's.
    private struct Page: View {
        let browser: Browser
        @ObservedObject var tab: Tab
        let kept: Bool
        @State private var here = ViewAnchor.Box()

        var body: some View {
            HStack(spacing: 2) {
                Door(icon: kept ? "bookmark.fill" : "bookmark", help: kept ? "Edit Bookmark" : "Bookmark This Page", shortcut: "bookmarks.add") {
                    browser.bookmarkCurrent()
                }
                if browser.prefs.splitView {
                    Door(icon: "rectangle.split.2x1", help: "Open in Split View", shortcut: "tabs.split") { browser.splitKey() }
                }
                Door(icon: "link", help: "Copy Address", shortcut: "tabs.copyAddress") { browser.copyAddress() }
                // At the row's right end: the card hangs back from it, to
                // stay over the window (#773).
                SiteDoor(browser: browser, tab: tab) {
                    guard let view = here.view else { return }
                    SiteCardPanel.toggle(for: tab, in: browser, under: view, button: view, trailing: true)
                }
                .background(ViewAnchor(box: here))
            }
        }
    }
}

/// The address bar typed in: the field and its suggestions in one card, as
/// a command bar is, half as wide again as the line it opens from and so
/// partly out over the page (AddressCard.width).
struct AddressCard: View {
    @ObservedObject var browser: Browser
    /// What is typed and what answers it, which the browser doesn't publish.
    @ObservedObject private var typing: FieldState
    /// The line's height, which the card's field row is a little taller than.
    let height: CGFloat
    let width: CGFloat
    /// The line's own width, which the card keeps until something is typed.
    let line: CGFloat
    /// The size the line says the address in, kept until then too.
    let size: CGFloat

    init(browser: Browser, height: CGFloat, width: CGFloat, line: CGFloat, size: CGFloat = 13) {
        self.browser = browser
        self.typing = browser.typing
        self.height = height
        self.width = width
        self.line = line
        self.size = size
    }

    /// The card's width for a line this wide, in a window this wide: half
    /// as wide again as the line, so about half a column's width of it lies
    /// out over the page. As wide as the field in the middle of the window
    /// it covered a third of the page for an address typed in the column.
    /// Never narrower than a row of its list needs.
    static func width(for line: CGFloat, window: CGFloat? = nil) -> CGFloat {
        let wanted = min(Metrics.fieldWidth, max(AddressCard.least, (line * 1.5).rounded()))
        return max(line, min(wanted, (window ?? .infinity) - 2 * Metrics.sideInset))
    }

    /// The narrowest its list can be read at: an icon, a title, where it is.
    static let least: CGFloat = 320

    /// The icon of the place Return would go to, or the glass.
    private var lead: NSImage? {
        guard let picked = browser.picked ?? (browser.ending != nil ? 0 : nil), browser.offers.indices.contains(picked) else { return nil }
        let offer = browser.offers[picked]
        switch offer.kind {
        case .search, .suggested, .searched, .command: return nil
        default: return Favicons.shared.cached(for: offer.url)
        }
    }

    /// Opened and not typed in yet: the address selected, the ring round it.
    private var untouched: Bool { browser.offers.isEmpty && browser.siteOffer == nil && browser.switcherNote == nil }

    @State private var frame: CGRect = .zero
    @State private var clicks: Any?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if !untouched {
                    if let lead {
                        Mark(icon: lead, letter: "", size: 16)
                    } else {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 13))
                            .foregroundStyle(Palette.muted)
                            .frame(width: 16)
                    }
                }
                AddressField(browser: browser, size: untouched ? size : 15)
            }
            .padding(.horizontal, untouched ? 12 : 16)
            .frame(height: untouched ? max(height, 32) : 48)
            Omnibox(browser: browser, over: false, listOnly: width)
        }
        .frame(width: untouched ? line : width, alignment: .top)
        .elevated(.float, in: RoundedRectangle(cornerRadius: untouched ? 10 : 16, style: .continuous), glass: browser.panelGlass)
        .overlay {
            if untouched {
                // Three points out from the field, so three rounder (Radius).
                RoundedRectangle(cornerRadius: Radius.card + 3, style: .continuous)
                    .strokeBorder(Palette.accent(browser.washSpace.tint), lineWidth: 2)
                    .padding(-3)
                    .allowsHitTesting(false)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .transition(.card(from: .topLeading))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
        .onAppear { watch(true) }
        .onDisappear { watch(false) }
    }

    /// While it is open, a click anywhere but the card puts it away, as
    /// Escape does; the click goes on to whatever it was for.
    private func watch(_ on: Bool) {
        if let clicks { NSEvent.removeMonitor(clicks) }
        clicks = nil
        guard on else { return }
        clicks = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            MainActor.assumeIsolated {
                guard browser.editingInline, let view = event.window?.contentView else { return }
                let at = event.locationInWindow
                let point = CGPoint(x: at.x, y: view.bounds.height - at.y)
                guard !frame.contains(point) else { return }
                browser.dismiss()
            }
            return event
        }
    }

    /// Where the line is in the column, for the column to draw the card over
    /// it past its own edge (see SideBar).
    struct Place: PreferenceKey {
        static let defaultValue: Anchor<CGRect>? = nil
        static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
            value = value ?? nextValue()
        }
    }
}

/// The AppKit view under a SwiftUI one, for a window to hang beside it.
private struct ViewAnchor: NSViewRepresentable {
    final class Box { weak var view: NSView? }
    let box: Box

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        box.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { box.view = view }
}
