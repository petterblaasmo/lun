import SwiftUI

// The address above the page, with the tabs down a side (#235): the row the
// tabs across the top have under them (AddressRow), back, forward and reload
// before the address and the page's own buttons after it, and the
// extensions at its end. Off unless asked for (Settings › Appearance ›
// Window › Address bar above the page). The column gives up its address,
// its three buttons and the extensions while the row has them, so each is
// in one place only: an extension's popup hangs from the one button there
// is (ExtensionSlot). Downloads too: at the column's foot its button went
// with the column, and the list had nothing in the window to hang from.
//
// With the page as a card, the row is the card's first row, as it is under
// the tabs across the top: the card starts above it and the page's own edge
// is the line between the two (ContentView.rowsInCard). Its middle is on
// the lights' line, so it reads as one title bar with the column's top row.
// Edge to edge it has its own ground and is as tall as the address and
// a little air (#396). It stays when the column folds away (⌘S), which is
// what it is for: the page's address and the way back with no column in
// the window, where the card from the top edge came down for them before
// (EdgeBar, which keeps away while this row is up). The window's buttons
// stay too, at its start, with the row's own after them (#1380). A page
// filling the screen takes it away.

struct Toolbar: View {
    @ObservedObject var browser: Browser
    @ObservedObject var prefs: Preferences
    /// The first row of the page's card, which draws the ground and the
    /// edge; otherwise on its own ground, a hairline under it.
    var inCard = false
    /// The column folded away has left the window's buttons at the row's
    /// start (Browser.rowKeepsLights): back, forward and reload come after
    /// them, as far from them as in the column.
    var lights = false
    /// In the page's colour, with the choice on (ContentView.joined).
    var tints = false
    /// The bookmarks bar is between it and the page.
    var overBar = false

    private var lightsRoom: CGFloat { lights ? Metrics.sideLights : 0 }

    /// Edge to edge: the 28-point address and four points above and below,
    /// as Arc's row is. As tall as the column's top row (Metrics.strip) it
    /// had ten above and below, and read as a toolbar, not a line (#396).
    static let height: CGFloat = 36
    /// Inside the card, from the card's top down, centred on the lights'
    /// line as the column's top row is. The row is only ever drawn with the
    /// tabs down a side, so it is that strip's.
    static var inCard: CGFloat { 2 * (Metrics.strip(sidebar: true, compact: false) / 2 - Metrics.cardGap) }

    /// The page the row takes its colour from (PageColour.swift): the one in
    /// front, in Split View the one with the keys, whose address this is.
    private var tinted: Tab? { tints ? browser.active : nil }
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let more = contrast == .increased
        InPageColour(tint: tinted?.tint) { colour in row(colour, more: more) }
            // The choice turned on, or a tab come to whose colour isn't known.
            .onChange(of: tinted?.id, initial: true) { tinted.map { $0.tint.refresh($0.built) } }
    }

    private func row(_ colour: PageColour?, more: Bool) -> some View {
        let greys = colour.map { Greys.on($0, more: more) } ?? .white
        return HStack(spacing: 2) {
            AddressRow(browser: browser, movesWindow: true, greys: greys)
                // Its suggestions hang over the page below.
                .zIndex(1)
            FetchDoor(browser: browser, fetches: browser.fetches)
            // The puzzle before the pinned ones: it waits for the pointer,
            // as the site controls in the address do (Wakes).
            ExtensionSlot(browser: browser, edge: .bottom, puzzle: !prefs.hidesExtensionsDoor, puzzleFirst: true)
        }
        // At rest the address and the pinned extensions; the site controls
        // and the puzzle under the pointer, as in the column (AddressLine).
        .modifier(Wakes(browser: browser))
        .padding(.leading, lightsRoom)
        .padding(.horizontal, 8)
        .frame(height: inCard ? Toolbar.inCard : Toolbar.height)
        // The padding at either end is title bar all the way down: nothing
        // there to press (#396) but the window's buttons, which answer first.
        .background {
            HStack(spacing: 0) {
                DragStrip().frame(width: 8 + lightsRoom)
                Spacer(minLength: 0)
                DragStrip().frame(width: 8)
            }
        }
        .frame(maxWidth: .infinity)
        // Title bar above and below the row's controls, as the column's top
        // row is: a press there moves the window and a double-click does
        // what the title bar's does. The band the controls sit in is theirs;
        // the address in it moves the window too, carried off (DragOrClick).
        .background(DragStrip(reserved: .greatestFiniteMagnitude, band: 30))
        // The page's colour, over the row's own ground and the line under it.
        .background { if let colour { PageGroundAbove(colour: colour, inCard: inCard, foot: !overBar) } }
        .background {
            if !inCard {
                ZStack(alignment: .bottom) {
                    // On glass the window's ground shows through (Glass.swift).
                    if !browser.glassy {
                        Palette.ground
                        // The space's wash carried on under it, as under the
                        // bookmarks bar.
                        SpaceWash(look: browser.wash, following: browser)
                    }
                    // Under the row, not over it: the suggestions hang
                    // across this line and on down over the page.
                    Rectangle().fill(Palette.hairline).frame(height: 1)
                }
                // The whole row's height, ground or none: on glass the line
                // is all the stack holds, and a background centres what it
                // is given, so a stack one point tall drew it across the
                // middle of the row (#357).
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
        }
        .environment(\.greys, greys)
    }
}

/// Watches a page's colour, which is its tab's, for a row above it. The row
/// stays the same view whatever the colour and whichever the tab, so an
/// address being typed isn't lost to one.
struct InPageColour<Row: View>: View {
    @ObservedObject private var tint: PageTint
    private let row: (PageColour?) -> Row

    init(tint: PageTint?, @ViewBuilder row: @escaping (PageColour?) -> Row) {
        self.tint = tint ?? .none
        self.row = row
    }

    var body: some View { row(tint.colour) }
}

/// The page's colour under a row above it, one surface with the page. In the
/// card it has the card's edge down its sides, drawn over it as over the
/// page's own, and as the card's first row its round corners. The last row
/// before the page goes a pixel on over the page's top, whose colour it has:
/// the page's own edge was a line across the colour in a dark window, and as
/// ⌘S slides the column the ground showed between two pixels there.
///
/// One view in the card and out of it, or the edge it had stayed where it
/// was and faded while the card slid on.
struct PageGroundAbove: View {
    let colour: PageColour
    let inCard: Bool
    /// The card's first row, and its last before the page.
    var head = true
    var foot = true
    @Environment(\.displayScale) private var scale

    var body: some View {
        let corner = inCard && head ? Metrics.cardRadius : 0
        let line = 1 / max(scale, 1)
        let shape = UnevenRoundedRectangle(topLeadingRadius: corner, topTrailingRadius: corner, style: .continuous)
        let edge = Palette.cardEdge.opacity(inCard ? 1 : 0)
        shape
            .fill(colour.color)
            // Only the edges that are the card's: past where this meets
            // another row or the page, and cut there.
            .overlay {
                shape
                    .strokeBorder(edge, lineWidth: line)
                    .padding(.bottom, -line)
                    .padding(.top, head ? 0 : -line)
                    .clipShape(Rectangle())
            }
            .padding(.bottom, foot ? -line : 0)
            .allowsHitTesting(false)
    }
}
