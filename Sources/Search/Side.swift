import SwiftUI

/// The column's and the side panel's widths while an edge of theirs is held,
/// for the page beside them: it follows the pointer from here, and the
/// settings are written once, when the edge is let go. Each window has its
/// own, so only the window being pulled moves until then.
final class HeldEdges: ObservableObject {
    @Published var side: CGFloat?
    @Published var panel: CGFloat?
}

/// The tabs, down either side instead of across the top.
///
/// The same pieces as the strip — the grey that slides to the tab you picked,
/// the pinned squares, the cross that appears under the pointer — laid out the
/// other way. The traffic lights keep their corner; the column starts under
/// them and the page takes the whole height beside it.
struct SideBar: View {
    @ObservedObject var browser: Browser
    /// Where this window has its tabs (#502).
    private var layout: TabLayout { browser.layout }
    @ObservedObject var prefs: Preferences
    @ObservedObject private var agents = AgentControl.shared
    @ObservedObject private var agentsDone = AgentDone.shared
    @ObservedObject private var updater = Updater.shared
    @ObservedObject private var launches = LaunchNotice.shared
    /// Its card's height, as its words come over as many lines as they need.
    @State private var launchHeight: CGFloat = 0
    @ObservedObject private var week = DefaultForAWeek.shared
    @Environment(\.colorScheme) private var colourScheme
    /// On the window's ground, beside the page's card (see CardEdge): the
    /// ground's colour and no edge of its own, the card's edge being the line.
    var onFrame = false
    /// Round, folded out over the page as a floating card (see Fold): the
    /// column's own ground cut to it. Only the ground is cut, not the
    /// column, whose edge to pull stands just past it.
    var corner: CGFloat = 0
    /// The greys for that ground, handed down to every row, pin and door.
    private var greys: Greys { onFrame ? .frame : .white }

    /// The live tab's glass, when it is glass (LiquidTab.swift).
    @StateObject private var lens = LensPanes()

    @State private var landing = false
    /// The width the column had when the edge was picked up.
    @State private var grabbed: CGFloat?
    /// The width while the edge is held. The setting is written once, when
    /// it is let go: written on every step, each one was a write to the
    /// settings and a change heard by every window and all that is in it.
    @State private var live: CGFloat?
    /// How far past its widest or narrowest the held edge stands
    /// (EdgeGive.swift): `live` stays the limit.
    @State private var give: CGFloat = 0
    /// Which of the edge's ways back is the last.
    @State private var easing = 0
    @Environment(\.displayScale) private var displayScale
    /// The width while the edge is held, nil once it is let go, for the page
    /// beside the column to follow (see HeldEdges).
    var onDrag: (CGFloat?) -> Void = { _ in }
    @State private var onEdge = false

    /// A square carried along the grid, and where it would stay
    /// (Browser.gridPlace): the grid is drawn with it there, and the row
    /// moves once, when it is let go.
    @State private var squarePlace: (tab: Tab.ID, place: Int)?

    /// A tab carried over the pins, or a pin over the tabs, and where it
    /// would land (see PinDrop).
    @State private var crossing: PinDrop.Crossing?
    /// Where the blocks are, for working that out.
    @State private var frames = ColumnFrames()
    /// Where each line of the pinned rows is, with pin folders drawn.
    @State private var pinLineFrames = PinLineFrames()
    /// Where a pin carried among the folders would go (see PinTree.place).
    @State private var folderDrop: PinTree.Place?
    /// The pinned row carried among the folders' lines, while it is: the
    /// place it would go is shown by a ghost there, as a loose row's is,
    /// and it keeps no room of its own (foldered).
    @State private var folderCarry: UUID?
    /// A folder carried by its heading, while it is: it and all it holds
    /// give their room up to a ghost where it would go (foldered).
    @State private var folderMoving: UUID?
    /// Where a folder carried by its heading would go (PinTree.folderPlace).
    @State private var folderMove: PinTree.FolderPlace?
    /// Another space's button at the foot that a folder carried by its
    /// heading is over: let go there, it moves to that space (#1471).
    @State private var folderSpace: UUID?
    /// Whether this space's rows fit under the pins without scrolling: set
    /// only when the answer changes, from the room under the pins and what
    /// the rows add up to, which are kept where changing them draws nothing.
    @State private var fits = true
    /// The pinned extensions' rows under the address, as laid out: what
    /// the rows below it start after (rowsEnd).
    @State private var extensionRows: CGFloat = 0
    /// The card at the foot after a week with Lun, as laid out: a narrow
    /// column has its two answers one under the other.
    @State private var weekHeight: CGFloat = 0
    /// The space whose row the scroll last went to: another one is a space
    /// coming in, not a tab picked (see the rows' onChange).
    @State private var scrolledSpace: UUID?
    @State private var room = Room()
    fileprivate final class Room {
        var height: CGFloat = .infinity
        var needed: CGFloat = 0
        /// The rows' own height, the bookmarks over them included, as last
        /// laid out.
        var drawn: CGFloat = 0
        /// The tab in front, the room and whether the rows were the taller
        /// ones when they last fitted in a room measured: the column on
        /// screen, a plain stack at its top.
        var fitted: (active: Tab.ID?, height: CGFloat, roomy: Bool)?
        /// When a space last came into the scroll (the rows' onChange).
        var arrived: Date?
        /// The tab in front, scrolled out of sight (FrontPill).
        let sign = FrontSign()
    }

    /// A tab's line: taller while the Mac's text size is larger.
    private var rowHeight: CGFloat { layout.sideRow }
    /// The column's width: the setting, or where the edge is while it is held.
    private var width: CGFloat { live ?? layout.columnWidth }
    /// The air beside the rows; icons only, what centres the tiles in their
    /// own width.
    private var inset: CGFloat { layout.iconColumn ? (Metrics.iconColumn - Metrics.iconTile) / 2 : Metrics.sideInset }
    private static let gap: CGFloat = 2
    private static let groupInset: CGFloat = 4
    private static let square: CGFloat = 32
    private static let pinGap: CGFloat = 6
    /// Between the pinned squares and the rows.
    private static let underPins: CGFloat = 16

    private var onRight: Bool { prefs.sidePosition == .right }
    /// Icons only (SideIcons.swift): tiles for rows, a fixed width, the
    /// lights and the three doors stacked at the top.
    private var icons: Bool { layout.iconColumn }
    /// The strip the column narrows to (Preferences.narrowStrip): icons
    /// only without back, forward and reload, and its edge still there to
    /// pull it back out.
    private var strip: Bool { layout.narrowStrip }
    /// The strip's buttons under the lights, before the pins, with Buttons
    /// at the top; otherwise at its foot, after the tabs.
    private var stripUp: Bool { strip && prefs.doorsUp }
    /// The foot's doors one above the other, and the margin under them.
    private var stackedDoors: CGFloat {
        let counted = CGFloat(SideFoot.doors(layout, spaces: SpaceButtons.count(prefs, browser.everySpace))) * 28 + 8
        // With pinned extensions stacked over the puzzle (#1045), what
        // the foot measures is the more.
        return max(counted, layout.toolbar ? 0 : stackedFoot)
    }
    /// The stacked foot's height as drawn, with icons only (foot).
    @State private var stackedFoot: CGFloat = 0
    /// With icons only, the band the stacked lights take: gone in full
    /// screen, with them.
    private var lightsBand: CGFloat { browser.fullScreen ? 8 : Metrics.iconLights }
    /// The lights' row with titles: its band, or in full screen with
    /// nothing left in it (SideBar.rowEmpty) the air lightsBand leaves.
    private var lightsRow: CGFloat {
        SideBar.rowEmpty(layout, width: width, fullScreen: browser.fullScreen, doorsUp: doorsTop) ? lightsBand : layout.strip
    }
    /// What sits above the pins: the lights' band, and with icons only the
    /// three doors under it.
    private var top: CGFloat {
        !icons ? lightsRow + (helmBelow ? SideBar.helmRow : 0)
            : !strip ? lightsBand + (layout.toolbar ? 0 : Metrics.helmDoors(layout) + 8)
            : lightsBand + (stripUp ? stackedDoors : 0)
    }
    private var innerEdge: Alignment { onRight ? .leading : .trailing }

    /// The window's buttons' corner: gone in full screen, where macOS takes
    /// them away, and back, forward and reload move up to the edge (idea 184).
    private var lights: CGFloat {
        SideBar.lights(width, fullScreen: browser.fullScreen, fold: fold, prefs: layout)
    }
    /// The fold door, where it fits (SideBar.folds).
    private var fold: Bool { SideBar.folds(layout, width: width, fullScreen: browser.fullScreen) }

    /// Back, forward and reload in a row of their own under the lights: the
    /// column too narrow for them beside the lights (SideBar.helmBelow).
    private var helmBelow: Bool { !icons && SideBar.helmBelow(width, fullScreen: browser.fullScreen, prefs: layout) }
    /// What of the lights' row back, forward and reload take: nothing, gone
    /// down to their own row.
    private var rowHelm: CGFloat { helmBelow ? 0 : Metrics.helm(layout) }

    /// What is left of the lights' row right of back, forward and reload.
    private var beyondHelm: CGFloat { SideBar.beyondHelm(width, fullScreen: browser.fullScreen, fold: fold, prefs: layout) }
    /// The room right of the helm at the width let go at, for the doors up
    /// there: how many pinned extensions show, not changing under the pointer.
    private var upRoom: CGFloat {
        max(SideBar.beyondHelm(layout.columnWidth, fullScreen: browser.fullScreen,
                               fold: SideBar.folds(layout, width: layout.columnWidth, fullScreen: browser.fullScreen), prefs: layout), SideFoot.keptWidth(layout, spaces: SpaceButtons.count(prefs, browser.everySpace)))
    }
    private var doorsUp: Bool { SideBar.doorsUp(layout, width: width, fullScreen: browser.fullScreen, spaces: SpaceButtons.count(prefs, browser.everySpace)) }
    /// Where the extensions are, with the foot in use; up with the doors
    /// otherwise.
    private var extensionsPlace: ExtensionsPlace {
        doorsFoot ? SideBar.extensionsPlace(layout, width: width, fullScreen: browser.fullScreen) : .elsewhere
    }
    /// The extensions right of reload: the room they have there.
    private var extensionsTop: Int? {
        if case .top(let room) = extensionsPlace { return room }
        return nil
    }
    /// The run right of reload the extensions may take, for the title bar
    /// to leave to their clicks.
    private var extensionsTopWidth: CGFloat {
        guard let room = extensionsTop else { return 0 }
        return CGFloat(room + (prefs.hidesExtensionsDoor ? 0 : 1)) * ExtensionSlot.step + 2
    }
    /// Where the doors are: up in the lights' row or down at the foot. Not
    /// doorsUp itself: while the edge is held, the doors up there stay up as
    /// it pushes them under the helm, and only go once they are under it
    /// all; let go, they stay only if they fit (settleDoors).
    @State private var drawnUp: Bool?
    private var doorsTop: Bool { drawnUp ?? doorsUp }
    private var doorsFoot: Bool { !doorsTop }
    /// Room past what the doors need before, with the edge held, they come
    /// back up: on the line itself, they went up and down with the pointer.
    private static let doorsSlack: CGFloat = 12
    /// One end going, quickly, and the other coming after it, slower: at
    /// once, both were half there together and the doors blinked. Short and
    /// plain, so it is seen to happen and not watched. The rows' end makes
    /// room back down at this pace too.
    private static var doorsOut: Animation? {
        Motion.quick
    }
    /// The top fading back in, after the foot has gone.
    private static var doorsIn: Animation? {
        Motion.slow?.delay(0.1)
    }
    /// The foot rising from under the column's edge with the rows' end:
    /// soft to start and to stop, so the rise itself is what is seen.
    private static var footIn: Animation? {
        Motion.slow
    }
    /// The foot's height in a row: its doors and the margin beneath.
    private static let footBox: CGFloat = 26 + 10
    /// How far the strip's edge is pulled before the titles come back.
    static let stripPull: CGFloat = 24

    /// The edge held where it would make the column `wanted` wide: the width
    /// to draw it at, any width from the least to the most, as Chrome's
    /// vertical tabs give; or, narrowing to icons and pulled on past the
    /// least to the line, the strip (no width held; the strip's is fixed) —
    /// the same in either direction while it is held. Between the line and
    /// the least the column stays at the least, and within usualHold of its
    /// usual width it stays at that, coming from either side.
    static func held(_ wanted: CGFloat, narrows: Bool) -> (narrow: Bool, width: CGFloat?) {
        if narrows, wanted < Metrics.narrowLine { return (true, nil) }
        if abs(wanted - Metrics.side) <= usualHold { return (false, Metrics.side) }
        return (false, min(Metrics.sideMax, max(Metrics.sideMin, wanted)))
    }

    /// How near its usual width the column is held at it, so that width can
    /// be found again by hand. No more: it is also how far the edge can be
    /// from the pointer, and so how far it moves at once as the hold lets go.
    static let usualHold: CGFloat = 5

    /// The least room the lights keep with back, forward and reload beside
    /// them: what they had at 176, the column's least width before it went
    /// down to sideMin.
    static let lightsBeside: CGFloat = 176 - 2 * Metrics.sideInset - Metrics.helmDoors
    /// The row back, forward and reload have under the lights when they go
    /// there: the doors, and the air under them before the first row.
    static let helmRow: CGFloat = 32
    /// Whether back, forward and reload go down to a row of their own under
    /// the lights: the column too narrow for them beside the lights, as it
    /// is under 176. In full screen, with no lights, they keep the row; with
    /// none of them shown, or up above the page, there is nothing to move.
    @MainActor static func helmBelow(_ width: CGFloat, fullScreen: Bool, prefs: TabLayout) -> Bool {
        let doors = Metrics.helmDoors(prefs)
        return !fullScreen && doors > 0 && width - 2 * Metrics.sideInset - doors < lightsBeside
    }
    /// Back, forward and reload's doors as the lights' row has them: none
    /// when they have gone down under it.
    @MainActor static func rowHelmDoors(_ width: CGFloat, fullScreen: Bool, prefs: TabLayout) -> CGFloat {
        helmBelow(width, fullScreen: fullScreen, prefs: prefs) ? 0 : Metrics.helmDoors(prefs)
    }

    /// `prefs`: back, forward and reload as Settings leaves them (idea 815).
    @MainActor static func beyondHelm(_ width: CGFloat, fullScreen: Bool, fold: Bool = false, prefs: TabLayout) -> CGFloat {
        width - 2 * Metrics.sideInset - lights(width, fullScreen: fullScreen, fold: fold, prefs: prefs) - foldDoor(fold)
            - (helmBelow(width, fullScreen: fullScreen, prefs: prefs) ? 0 : Metrics.helm(prefs))
    }
    /// The room left of the fold door, or of back, forward and reload, for
    /// the window's buttons: what the row has after the doors, up to
    /// sideLights. Not counting the fold door, it ran 30 points past the
    /// column's end once narrowed, and the column, centred, slid its rows
    /// off the left and the door under the zoom button (idea 1010).
    @MainActor static func lights(_ width: CGFloat, fullScreen: Bool, fold: Bool, prefs: TabLayout) -> CGFloat {
        fullScreen ? 0 : max(0, min(Metrics.sideLights, width - 2 * Metrics.sideInset - rowHelmDoors(width, fullScreen: fullScreen, prefs: prefs) - foldDoor(fold)))
    }
    /// The fold door, when asked for, only where it fits clear of the zoom
    /// button (Metrics.sideLightsLeast): narrower, it goes, as Safari's does,
    /// and ⌘S and the column's menu still fold the column.
    @MainActor static func folds(_ prefs: TabLayout, width: CGFloat, fullScreen: Bool) -> Bool {
        guard prefs.foldButton else { return false }
        let room = width - 2 * Metrics.sideInset - rowHelmDoors(width, fullScreen: fullScreen, prefs: prefs) - foldDoor(true)
        // In full screen the lights are gone: the fold door and the three
        // doors share the row alone, and at the least width the three fill
        // it, so the fold door gives way there as it does beside the lights.
        return fullScreen ? room >= 0 : room >= Metrics.sideLightsLeast
    }
    /// The lights' row in full screen with nothing left in it: the lights
    /// gone with macOS's, no fold door, back, forward and reload up above
    /// the page (or none of them shown) and nothing right of them. It goes
    /// then, as the column of icons' band does, and the pins start at the
    /// top rather than under an empty band (#1094).
    @MainActor static func rowEmpty(_ prefs: TabLayout, width: CGFloat, fullScreen: Bool, doorsUp: Bool) -> Bool {
        guard fullScreen, !doorsUp, Metrics.helmDoors(prefs) == 0,
              !folds(prefs, width: width, fullScreen: true) else { return false }
        if case .top = extensionsPlace(prefs, width: width, fullScreen: true) { return false }
        return true
    }
    /// The door that folds the column away, between the lights and back
    /// (FoldDoor), when it is asked for: one door and the air after it.
    static func foldDoor(_ shown: Bool) -> CGFloat { shown ? 26 + 4 : 0 }
    /// The foot's doors up in the lights' row (Preferences.doorsUp): only
    /// with titles, and only where the doors that always show fit there —
    /// downloads counted whether running or not, so a download starting
    /// doesn't send them all back down.
    @MainActor static func doorsUp(_ prefs: TabLayout, width: CGFloat, fullScreen: Bool, spaces: Int = 0) -> Bool {
        prefs.doorsUp && prefs.sidebar && !prefs.iconColumn
            && !helmBelow(width, fullScreen: fullScreen, prefs: prefs)
            && beyondHelm(width, fullScreen: fullScreen, fold: folds(prefs, width: width, fullScreen: fullScreen), prefs: prefs) >= SideFoot.keptWidth(prefs, spaces: spaces)
    }

    /// Where the pinned extensions and the puzzle are while the foot is in
    /// use (with Buttons at the top and room up there, they are up with the
    /// doors). Out of the foot, as Arc has them, so the foot is Bookmarks,
    /// the spaces and Downloads: by the address in the column, or, with no
    /// address there, at the far end of the top row, right of reload. Where
    /// that row has no room even for the site controls and the puzzle, at
    /// the foot as before, without the site controls (a click on the tab's
    /// address and its menu still have the site card, ⌥⌘B Boost).
    enum ExtensionsPlace: Equatable {
        /// In the row above the page (Toolbar), which has them already.
        case elsewhere
        case address
        /// Right of reload: this many pinned ones beside the puzzle, the
        /// rest in its list.
        case top(room: Int)
        case foot
    }

    @MainActor static func extensionsPlace(_ prefs: TabLayout, width: CGFloat, fullScreen: Bool) -> ExtensionsPlace {
        if prefs.toolbar { return .elsewhere }
        // The column of icons has no room beside anything: its foot keeps them.
        if !prefs.sidebar || prefs.iconColumn { return .foot }
        if prefs.addressLine { return .address }
        // Back, forward and reload gone down a row under the lights: right
        // of reload is down there too, with no room beside them.
        if helmBelow(width, fullScreen: fullScreen, prefs: prefs) { return .foot }
        let free = beyondHelm(width, fullScreen: fullScreen, fold: folds(prefs, width: width, fullScreen: fullScreen), prefs: prefs)
        let doors = Int(((free + 2) / ExtensionSlot.step).rounded(.down))
        // The site controls and the puzzle come first; the pinned ones get
        // what they leave.
        let fixed = ExtensionsAtAddress.site + (prefs.hidesExtensionsDoor ? 0 : 1)
        return doors >= fixed ? .top(room: doors - fixed) : .foot
    }

    var body: some View {
        let _ = Bench.count("sidebar")
        ZStack(alignment: .top) {
            // Not under the card for a new space: it isn't made of views that
            // would take the click first.
            // A right-click anywhere in the column with nothing of its own
            // there — under the tabs, between groups, the band at the top,
            // round the foot's buttons — brings up the column's menu.
            // Nor under the Library.
            LibrarySided(slide: browser.librarySlide) { place in
                let covered = browser.makingSpace || (place == .open && !icons)
                DragStrip(reserved: 0, below: covered ? .greatestFiniteMagnitude : rowsEnd, onDoubleClick: browser.newTab,
                          menu: covered ? nil : columnMenu)
            }

            // The band the lights sit in is this mode's title bar: the window
            // is dragged by it and a double-click fills the screen with it,
            // everywhere but over the three doors, which take their own
            // clicks. The lights are the title bar's own and answer first.
            if icons {
                DragStrip(menu: columnMenu)
                    .frame(height: lightsBand)
            } else {
                HStack(spacing: 0) {
                    DragStrip(menu: columnMenu)
                        .frame(width: Metrics.sideInset + lights)
                    // Back, forward and reload's, as tall as they are: above
                    // and below them the band is still title bar.
                    DragStrip(reserved: SideBar.foldDoor(fold) + (doorsTop ? rowHelm : 0), band: 30, menu: columnMenu)
                        .frame(width: SideBar.foldDoor(fold) + (doorsTop ? rowHelm : 0))
                    // The doors, when they are up here, at its far end; back,
                    // forward and reload otherwise.
                    DragStrip(trailing: doorsTop ? upRoom + Metrics.sideInset : rowHelm + extensionsTopWidth + Metrics.sideInset, menu: columnMenu)
                }
                .frame(height: lightsRow)
            }

            VStack(alignment: .leading, spacing: 0) {
                // The traffic lights' corner, with back, forward and reload
                // sitting right of them — the same three doors as the top
                // bar, moved beside the lights since there's no far end of a
                // row to put them at in this mode.
                if icons {
                    // The lights stacked in their band (Lights, vertical),
                    // the three doors one above the other under them.
                    Color.clear.frame(height: lightsBand)
                    if stripUp {
                        foot
                    } else if !strip, !layout.toolbar {
                        Helm(browser: browser, vertical: true)
                            .frame(maxWidth: .infinity)
                            .padding(.bottom, 8)
                    }
                } else {
                    HStack(spacing: 0) {
                        Color.clear.frame(width: lights)
                        if fold {
                            FoldDoor(browser: browser, right: prefs.sidePosition == .right)
                                .padding(.trailing, SideBar.foldDoor(true) - 26)
                                .transition(.opacity)
                        }
                        // At the far end of the row, unless the doors are.
                        if !doorsTop { Spacer(minLength: 0) }
                        // Gone up to the row above the page, with the address,
                        // or down to its own row under the lights: it fades
                        // between the two as the rows move.
                        if !layout.toolbar, !helmBelow { Helm(browser: browser).transition(.opacity) }
                        // With no address in the column to stand by. The
                        // air Metrics.helm counts after reload, then them.
                        if let room = extensionsTop {
                            HStack(spacing: 2) {
                                // No address up here to have them (SiteDoor).
                                SiteDoorHere(browser: browser)
                                ExtensionSlot(browser: browser, edge: .bottom, room: room, puzzle: !prefs.hidesExtensionsDoor)
                            }
                            .padding(.leading, 4)
                        }
                        if doorsTop { Spacer(minLength: 0) }
                    }
                    .frame(height: lightsRow)
                    // The fold door coming and going, and the room the lights
                    // take widening by its door, on the column's own glide: it
                    // went at once and the lights with it, a step under a
                    // pointer that was still moving.
                    .animation(Motion.glide, value: fold)
                    // At the column's far end, fading out as the foot rises,
                    // and back (settleDoors). Laid over the row, the width
                    // let go at, not the one held: sized to the edge as it
                    // moved, they were laid out again at every frame of it.
                    .overlay(alignment: .trailing) {
                        if prefs.doorsUp {
                            SideFoot(browser: browser, prefs: prefs, fetches: browser.fetches, up: true, live: doorsTop, width: upRoom)
                                .fixedSize()
                                .opacity(doorsTop ? 1 : 0)
                                .animation(doorsTop ? SideBar.doorsIn : SideBar.doorsOut, value: doorsTop)
                                .allowsHitTesting(doorsTop)
                                .accessibilityHidden(!doorsTop)
                        }
                    }
                    // Too narrow for them beside the lights: back, forward
                    // and reload in a row of their own under them, at the
                    // row's far end where they sit beside the lights, as a
                    // narrow toolbar wraps.
                    if helmBelow {
                        HStack(spacing: 0) {
                            Spacer(minLength: 0)
                            Helm(browser: browser)
                        }
                        .frame(height: SideBar.helmRow, alignment: .top)
                        // In from under the lights, as the rows make room.
                        .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    // The page's address, when it is to be in sight here and
                    // not above the page (Toolbar): on an empty tab too, where
                    // it says what to type, so the rows under it stay where
                    // they are.
                    if prefs.addressLine && !layout.toolbar {
                        let atAddress = extensionsPlace == .address
                        let field = width - 2 * Metrics.sideInset
                        AddressLine(browser: browser, height: layout.sideRow, inColumn: true,
                                    trailing: atAddress ? AnyView(ExtensionsAtAddress(browser: browser, width: field, beside: true,
                                                                                     puzzle: !prefs.hidesExtensionsDoor)) : nil)
                            .environment(\.puzzleEndsAddress, DevMarkSlot.puzzleEnds(atAddress: atAddress, hidden: prefs.hidesExtensionsDoor))
                            .padding(.bottom, 12)
                            // Its suggestions hang over the rows below.
                            .zIndex(1)
                        if atAddress {
                            ExtensionsAtAddress(browser: browser, width: field, beside: false, puzzle: !prefs.hidesExtensionsDoor)
                                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { extensionRows = $0 }
                        }
                    }
                }

                // The spaces side by side, as pages: two fingers sideways move
                // the one on screen and the next one together, the next one
                // coming in as this one goes, with nothing between them.
                pages

                Spacer(minLength: 0)
            }
            .padding(.horizontal, inset)
            // Back, forward and reload going down under the lights or back
            // up beside them as the edge passes 176, and the rows moving down
            // with them: on the column's own glide, so a drag across the
            // threshold moves the buttons and the rows together, rather than
            // stepping while the pointer is still moving.
            .animation(Motion.glide, value: helmBelow)
            // Clear of the foot, which sits over the sidebar's bottom edge,
            // and of what plays in another tab, over the foot.
            // The rows' end with the foot, as it rises and goes: this inset
            // alone animated, not the rows under it, which only take it.
            .animation(doorsFoot ? SideBar.footIn : SideBar.doorsOut) {
                $0.modifier(EndInset(bottom: footHeight))
            }
            .padding(.bottom, CGFloat(browser.players.count) * (rowHeight + SideBar.playerGap)
                     + (agentHere && !icons ? agentCards : 0)
                     + (agentDoneHere ? AgentDoneStatus.height(in: browser, row: rowHeight) + SideBar.playerGap : 0)
                     + noticeRoom
                     + launchRoom)

            VStack(spacing: 0) {
                Spacer()
                // The coding agents allowed in this window: a card and Stop
                // for each, in the column rather than over the page
                // (AgentBanner).
                if agentHere, !icons {
                    AgentStatus(browser: browser, style: .row, spacing: SideBar.playerGap)
                        .padding(.horizontal, Metrics.sideInset)
                        .padding(.bottom, SideBar.playerGap)
                        .transition(.opacity)
                }
                // Its card once it's done, with the pages it left.
                if agentDoneHere {
                    AgentDoneStatus(browser: browser, style: .row)
                        .padding(.horizontal, Metrics.sideInset)
                        .padding(.bottom, SideBar.playerGap)
                        .transition(.opacity)
                }
                // One row for each tab playing out of sight, the newest on top.
                ForEach(browser.players, id: \.id) { tab in
                    PlayerRow(browser: browser, prefs: prefs, tab: tab)
                        .padding(.horizontal, Metrics.sideInset)
                        .padding(.bottom, SideBar.playerGap)
                        .transition(.opacity)
                }
                // How the last launches went, if there is anything to say of
                // it (LaunchNotice). As tall as its words make it.
                if launches.shown != nil {
                    LaunchNoticeRow(prefs: prefs, icons: icons)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { launchHeight = $0 }
                        .padding(.horizontal, icons ? 0 : Metrics.sideInset)
                        .padding(.bottom, SideBar.playerGap)
                        .transition(.opacity)
                }
                // A newer Search waiting: "Update ready" and Restart, just
                // above the doors (UpdateNotice).
                if updateHere {
                    UpdateNoticeRow(prefs: prefs, layout: browser.layout)
                        .padding(.horizontal, Metrics.sideInset)
                        .padding(.bottom, SideBar.playerGap)
                        .transition(.opacity)
                } else if let had = weekHere {
                    // Lun the default browser for a week: keep it, or go
                    // back (DefaultForAWeek).
                    DefaultWeekCard(had: had, size: prefs.sideTitle, keep: week.keep) { week.goBack(in: browser) }
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { weekHeight = $0 }
                        .padding(.horizontal, Metrics.sideInset)
                        .padding(.bottom, SideBar.playerGap)
                        .transition(.opacity)
                }
                // Up from under the column's edge as the top goes, with the
                // rows' end: moved, not resized, as the edge held resizes it
                // every frame; by Rise, as a plain offset only jumped there.
                // Going, its room shuts at once and it is gone with it.
                // The strip's buttons are up under the lights instead.
                if !stripUp {
                    foot
                        // As far as the rows' end moves (10 to footBox), so the
                        // two go up together, the doors just under the edge.
                        .modifier(Rise(y: doorsFoot ? 0 : SideBar.footBox - 10))
                        .animation(SideBar.footIn, value: doorsFoot)
                        .frame(height: icons ? nil : doorsFoot ? SideBar.footBox : 0, alignment: .top)
                        .clipped()
                        .transaction(value: doorsFoot) { $0.animation = nil }
                        .allowsHitTesting(doorsFoot)
                        .accessibilityHidden(!doorsFoot)
                }
            }
            // The agent's card and "Update ready" come and go on a fade:
            // each had the transition and nothing to carry it.
            .animation(Motion.settle, value: agentHere)
            .animation(Motion.settle, value: agentDoneHere)
            .animation(Motion.settle, value: updateHere)
            .animation(Motion.settle, value: launches.shown)
            .animation(Motion.settle, value: weekHere)
        }
        .onChange(of: width) { _, _ in settleDoors() }
        .onChange(of: live == nil) { _, _ in settleDoors() }
        // Bench "edgetime": the edge held at a width, or let go (nil).
        .onReceive(NotificationCenter.default.publisher(for: Bench.edgeHeld)) { note in
            guard Store.testing else { return }
            guard let wanted = note.object as? CGFloat else { return letGo() }
            if grabbed == nil { grabbed = layout.columnWidth }
            pull(to: wanted)
        }
        .onChange(of: doorsUp) { was, _ in
            // Where they were drawn, kept from here on: left to doorsUp,
            // they were already at the other end by the time settleDoors
            // looked, and went there without moving.
            if drawnUp == nil, !icons, prefs.doorsUp, layout.sidebar {
                drawnUp = was
            }
            settleDoors()
        }
        .onChange(of: icons) { _, _ in
            // Into icons only or out of it, the doors are simply where they go.
            drawnUp = nil
        }
        .environment(\.greys, greys)
        .environment(\.spaceTint, browser.washSpace.tint)
        .frame(width: width)
        // What the edge gives past the limits is margin, drawn and not laid
        // out: wider, the rows stay at the window's side; narrower, their
        // icons stay whole and what is cut is past the titles' ends.
        .frame(width: width + give, alignment: give > 0 && onRight ? .trailing : .leading)
        .frame(maxHeight: .infinity)
        // ⌘S to icons only while the edge is held takes the edge away, and
        // its gesture ends without onEnded: let go of the held width too.
        .onChange(of: icons) { _, now in
            // Narrowed to the strip by the edge itself: still held.
            guard now, live != nil, !strip else { return }
            freeEdge()
        }
        // Gone while the edge is held (hidden, or the pane changed), the
        // gesture never ends: let go of the held width, or the page stays
        // laid out at it until the next pull.
        .onDisappear {
            guard live != nil else { return }
            freeEdge()
        }
        // Rows on their way to or from another space stay in the column.
        .clipped()
        .onAppear { SpaceSwipe.shared.start(for: browser) }
        .background {
            ZStack {
                // On glass the window's ground shows through (Glass.swift).
                if browser.columnGlass {
                    GlassGround(browser, frosted: true)
                } else if browser.columnGround {
                    onFrame ? Palette.frame : Palette.ground
                }
                if landing { greys.hover }
                // The space's colour, if it has one: over the ground, so the
                // column stays opaque and folded out over the page it brings
                // the same wash along. On glass the glass wears it.
                if browser.columnGround { SpaceWash(browser) }
                if prefs.splitView {
                    SplitDropZone(browser: browser, tab: nil, kind: .strip)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        }
        .overlay(alignment: innerEdge) {
            if !onFrame { Rectangle().fill(Palette.hairline).frame(width: 1) }
        }
        // A fixed width with icons only: nothing to pull. The strip keeps
        // its edge, to be pulled back out to titles.
        .overlay(alignment: innerEdge) { if !icons || strip { edge } }
        // The address bar typed in opens wider than the column, partly out
        // over the page (AddressCard), so it is drawn here, past the clip and over the
        // column's edge, where the line is: from its leading edge, or its trailing one on the right.
        .overlayPreferenceValue(AddressCard.Place.self) { place in
            GeometryReader { geometry in
                if let place, browser.editingInline {
                    let line = geometry[place]
                    let width = AddressCard.width(for: line.width)
                    AddressCard(browser: browser, height: layout.sideRow, width: width, line: line.width, size: prefs.sideTitle)
                        .offset(x: prefs.sidePosition == .right ? line.maxX - width : line.minX, y: line.minY)
                }
            }
        }
        .overlay(alignment: .topLeading) {
            SpringLight(browser: browser) { place in springSpots().first { $0.place == place }?.rect }
        }
        .coordinateSpace(name: "side")
        .onDrop(of: TabsDrop.types, delegate: TabsDrop(browser: browser, landing: $landing, place: groupPlace,
                                                       spot: { point in springSpots().first { $0.rect.contains(point) }?.place },
                                                       group: groupLevel))
        // Another space's row comes in all at once, as a swipe lands it
        // (SpaceSwipe.slide): the glide and settle below, made for a tab or
        // two moving, took every row of both spaces out and in, the longer
        // the row the slower. Inside them, so it has the last word; and
        // over the rows' own, so a row given another space's tab (see
        // Browser.rowKey) takes it at once, rather than fading its title
        // over and the ground of the tab in front out.
        .transaction(value: browser.spaceID) {
            $0.animation = nil
            $0.disablesAnimations = true
        }
        .animation(Motion.quick, value: landing)
        .animation(Motion.quick, value: browser.players.map(\.id))
        // A pick moves nothing but the rows a folded group or folder shows it
        // in: its ground is there at once (LiveTurn).
        .animation(Motion.glide, value: browser.rowsTurned)
        .animation(Motion.glide, value: browser.editingTab)
        .animation(Motion.settle, value: browser.tabs.map(\.id))
        .animation(Motion.settle, value: browser.pinnedCount)
        // The last square made the first row changes nothing in the row's
        // order; only how many of each there are.
        .animation(Motion.settle, value: browser.listedPins.count)
    }

    /// The column's menu, for a right-click where nothing else has one.
    private var columnMenu: () -> NSMenu? {
        let browser = self.browser
        return { [weak browser] in browser.map { ColumnMenu.make(for: $0) } }
    }

    /// The column's edge: pull it to make the column wider or narrower,
    /// double-click it to put it back. The whole edge takes the pointer; on
    /// it, a small pill shows in the middle (see Grip) so the edge says it
    /// can be taken before it is. Edge to edge, the pill sits on the page's
    /// hairline; as cards, in the gap before the page. The pointer and the
    /// pull are taken by a view of AppKit's own laid over it (EdgeHandle),
    /// so the left-right arrows stay for as long as the edge is held.
    private var edge: some View {
        EdgeGrip(lit: onEdge || grabbed != nil)
            .offset(x: onFrame ? 0 : onRight ? -4 : 4)
            .frame(width: 9)
            .frame(maxHeight: .infinity)
            .overlay(EdgeHandle(
                hover: { onEdge = $0 },
                pulled: { across in
                    // Taken from the strip, as if a little short of the
                    // line: a short pull brings the titles back, where
                    // the strip's own width would need a long one.
                    if grabbed == nil { grabbed = strip ? Metrics.narrowLine - SideBar.stripPull : layout.columnWidth }
                    let delta = onRight ? -across : across
                    pull(to: (grabbed ?? layout.columnWidth) + delta)
                },
                ended: letGo,
                twice: {
                    // Still on its way back from a pull: from here instead.
                    if live != nil { freeEdge() }
                    withAnimation(Motion.settle) {
                        prefs.narrowed = false
                        prefs.sideWidth = Metrics.side
                    }
                }))
            .animation(Motion.quick, value: onEdge)
    }

    /// The edge held where it would make the column `wanted` wide.
    private func pull(to wanted: CGFloat) {
        let held = SideBar.held(wanted, narrows: prefs.narrowsToIcons)
        if held.narrow != prefs.narrowed, prefs.narrowsToIcons {
            Touch.tap(held.narrow ? .latch : .unlatch)
            // The strip comes and goes on the column's own
            // glide: its width, the rows and the foot with
            // it. Set at once, the column went from the least
            // width to the strip in a frame while the pointer
            // was still pulling it.
            withAnimation(Motion.glide) {
                prefs.narrowed = held.narrow
                live = held.width
                give = 0
                onDrag(live)
            }
        } else {
            // As its usual width or a limit takes hold, not while it holds.
            if SideBar.tells(from: live ?? layout.columnWidth, to: held.width, narrows: prefs.narrowsToIcons) { Touch.tap(.notch) }
            live = held.width
            give = SideBar.give(wanted, narrows: prefs.narrowsToIcons, scale: displayScale)
            onDrag(live.map { $0 + give })
        }
    }

    /// The edge let go: the width kept, never past the limits. Held past one,
    /// it comes back to it first. The page and the other spaces' rows wait
    /// for that, laid out again only once nothing moves.
    private func letGo() {
        if let live { prefs.sideWidth = live }
        grabbed = nil
        guard let live, give != 0 else { return freeEdge() }
        easing += 1
        let mine = easing
        withAnimation(Motion.glide, completionCriteria: .logicallyComplete) {
            give = 0
            onDrag(live)
        } completion: {
            // Not taken again on its way back.
            guard mine == easing, grabbed == nil else { return }
            freeEdge()
        }
    }

    /// Nothing holds the edge any more.
    private func freeEdge() {
        live = nil
        give = 0
        grabbed = nil
        onDrag(nil)
    }

    // MARK: - the spaces, as pages

    /// Where the space on screen sits among them: one past the last while
    /// the card for a new one is up.
    private var spaceAt: Int {
        browser.makingSpace ? browser.spaces.count : (browser.spaces.firstIndex { $0.id == browser.spaceID } ?? 0)
    }

    private var pages: some View {
        ZStack(alignment: .topLeading) {
            // Standing still, out of sight while a swipe moves this space's
            // rows in the map in its place (others): every row of a long
            // space moved a frame at a time, all its views were placed
            // again at each, and the rows lagged the fingers.
            // The card for a new space moves itself: there is none in the map.
            if browser.makingSpace {
                page(spaceAt)
                    .modifier(SwipeShift(offset: browser.spaceSwipeOffset, across: true))
            } else {
                page(spaceAt)
                    .modifier(SwipeHides(side: browser.swipeSide))
                    .modifier(LibraryHides(slide: browser.librarySlide, shows: !icons))
            }
            // Apart from this space's own rows: those, made again as the
            // swipe set off and as it ended, held the rows back from the
            // fingers for up to a tenth of a second.
            //
            // Not while the edge is held: out of sight then, as no swipe
            // comes, every space's rows in it were laid out again at each
            // width the edge went through, and it lagged the pointer (Bench
            // "edgetime": a frame in ten 30–120ms, now 12ms). Made again as
            // it is let go, in the time the column's own rows take anyway.
            // Nor while ⌘S takes the column to icons only or back
            // (Browser.columnTurning), for the same reason (idea 927).
            if live == nil, !browser.columnTurning {
                ZStack(alignment: .topLeading) {
                    SwipeSided(side: browser.mapDrawn) { _ in others }
                    SwipeSided(side: browser.besideDrawn) { _ in beyond }
                }
                    // On the window's ground the column has no edge of its
                    // own: its rows' margin is the gutter before the page's
                    // card. Cut only at the column's edge, the rows passing
                    // by crossed that gutter, the lifted pin in front with
                    // them, up against the card. The map is only in sight
                    // while it moves, so nothing at rest is cut.
                    .clipShape(RowsBand(inset: onFrame && corner == 0 ? inset : 0))
            }
        }
        // The card for a new space, with its field, only while the fingers
        // bring it. Over the pages, not among them: among them, each swipe's
        // start laid them all out again.
        .overlay(alignment: .topLeading) {
            SwipeCard(side: browser.swipeSide, browser: browser, at: spaceAt, width: width)
        }
        // How far there is to go for it, at the edge it comes from: a disc
        // that is all that draws again as the fingers go (CardDisc). Not
        // in the column of icons, which is no wider than the disc.
        .overlay(alignment: .trailing) {
            if !icons { CardDisc(pull: browser.cardPull) }
        }
            // The pages are the column's whole width, each with its own margin.
            .padding(.horizontal, -inset)
            // The room there is, and never more: another space's rows, drawn
            // whole while they pass, run on past the foot rather than making the
            // column taller than the window. With no minimum, a long space coming
            // in made it so, and the column, centred, lost its top and its foot
            // until the swipe was done (#1024).
            .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
            // The Library, the page before the first space, in all the room
            // the rows have. Not in the column of icons, too narrow for it.
            .overlay(alignment: .topLeading) {
                if !icons {
                    LibraryPage(browser: browser, slide: browser.librarySlide, width: width, inset: inset)
                        .clipShape(RowsBand(inset: onFrame && corner == 0 ? inset : 0))
                        .padding(.horizontal, -inset)
                }
            }
    }

    /// The map: every space's rows, for the swipe to move along. Drawn
    /// again only as its spaces' rows change or a space comes out of its
    /// order (Browser.mapDrawn), not as a swipe sets off: all its pages made
    /// again then, the rows started a few frames late.
    private var others: some View {
        let width = self.width
        let offset = browser.spaceSwipeOffset
        let at = spaceAt
        return ZStack(alignment: .topLeading) {
            // The map: every space's rows, this one's too, each made once
            // and kept out of sight, side by side in the spaces' order, the
            // swipe moving along them (SpaceSwipe.bring). Made as one came in
            // instead, beside the space landed on, they were built in the
            // step that took it — up to a third of a second in which nothing
            // answered — and for a space further along, in the first step of
            // the slide too. Only those in sight are moved (SwipeShift's
            // park); the rest stand still out of sight, not drawn again at
            // every frame of a slide.
            ForEach(Array(browser.spaces.enumerated()), id: \.element.id) { index, space in
                mapPage(space.id)
                    .modifier(SwipeShift(offset: offset, by: CGFloat(browser.mapSlot(index, from: at)) * width,
                                         across: true, park: width))
                    .accessibilityHidden(true)
            }
        }
    }

    /// The other profiles' spaces beside this window's first and last
    /// (Browser.neighbour), a page before and after them in the map: the
    /// fingers carry them in as they do this profile's, and the window
    /// that comes in draws the one it replaced beside its own, so its rows
    /// go on out as the new ones come (SpaceSwipe.leave). Drawn again only
    /// as the window comes on screen (Browser.besideDrawn).
    private var beyond: some View {
        let width = self.width
        let offset = browser.spaceSwipeOffset
        let at = spaceAt
        return ZStack(alignment: .topLeading) {
            ForEach([-1, 1], id: \.self) { step in
                // The Library has the place before the rows (placeLibrary).
                if step > 0 || browser.librarySlide.place != .moving, let other = browser.neighbour(step) {
                    let slot = step > 0 ? browser.spaces.count - at : -1 - at
                    mapPage(other.space, row: other.row, owner: other.owner)
                        .modifier(SwipeShift(offset: offset, by: CGFloat(slot) * width, across: true, park: width))
                        .accessibilityHidden(true)
                }
            }
        }
    }

    /// A space's rows in the map (pages), as the swipe draws them: this
    /// space's as they are, scrolled as the column is, another's as it was
    /// left, another profile's as `owner`, its window, has them. No glass
    /// lies under its tab in front (LiveTurn).
    private func mapPage(_ space: UUID, row other: Parked? = nil, owner: Browser? = nil) -> some View {
        let _ = Bench.count("map")
        let here = other == nil && space == browser.spaceID
        let row = other ?? browser.arrivingRow(space)
        // Only when it isn't scrolled where the map would draw it anyway,
        // as it is once it has come: told every time, its rows in sight were
        // all made again as a swipe set off.
        let scrolled = here ? browser.mapScroll(fits: fits) : nil
        if here { browser.mapDrew = (fits, scrolled) }
        // Another profile's with its own bookmarks over them, none for one
        // with no window yet.
        let marks = other == nil ? browser.bookmarks : owner?.bookmarks
        return preview(row, space: space, scrolled: scrolled, marks: marks)
            .padding(.horizontal, inset)
            .frame(width: width, alignment: .topLeading)
            .environment(\.inSpaceMap, true)
    }

    /// One space's page: the rows on screen, another space's rows as they
    /// were left, or past the last the card for a new one.
    @ViewBuilder
    private func page(_ index: Int) -> some View {
        Group {
            if index == browser.spaces.count {
                // Icons only, the column is too narrow for the card: it
                // comes over the page instead (ContentView, idea 835), and
                // the column holds the new space's place.
                if icons {
                    Color.clear.frame(maxHeight: .infinity)
                } else {
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        NewSpaceCard(browser: browser)
                    }
                    .frame(maxHeight: .infinity)
                }
            } else if browser.spaces[index].id == browser.spaceID {
                VStack(alignment: .leading, spacing: 0) {
                    if !browser.squarePins.isEmpty || ghostSquare != nil {
                        pinned
                            .padding(.bottom, SideBar.underPins)
                            // A square carried down over the rows passes
                            // over them, not under.
                            .zIndex(carriedPin ? 1 : 0)
                    }
                    // A row too long for the window scrolls between the pins
                    // and the foot, rather than running under the lights at one
                    // end and the foot at the other. While it fits it stays a
                    // plain stack, and the space under it is still the
                    // window's to be dragged by. Inside the page: the swipe
                    // between spaces moves the page, scroll and all.
                    //
                    // One or the other, from the room measured beside what
                    // the rows add up to, rather than both kept for
                    // ViewThatFits to choose between: the one it didn't show
                    // was built again on every change of layout in the one it
                    // did, every row of it each time the pointer crossed a
                    // row (Bench "hoversweep": 22 rows a crossing, not 2).
                    //
                    // The bookmarks count as rows here (marked): held still
                    // over the scroll, a long list of them left the tabs a
                    // few lines at the foot to scroll in (#1706).
                    let marks = marksHeight
                    let needed = marks + rowsHeight
                    let _ = room.sign.places.marks = marks
                    // Known now, for fitsNow: onChange tells it a pass late.
                    let _ = room.needed = needed
                    Group {
                        if fitsNow {
                            marked.onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                                room.drawn = $0
                                refit()
                            }
                        } else {
                            ScrollViewReader { proxy in
                                // Without scroll indicators: the tab column stays quiet
                                // and distraction-free, matching other vertical-tab browsers.
                                // The wheel and the trackpad still scroll smoothly.
                                ScrollView(.vertical, showsIndicators: false) {
                                    marked.onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                                        room.drawn = $0
                                        refit()
                                        settleArrival(proxy)
                                    }
                                    // How far it is scrolled, for its rows
                                    // in the map to be drawn the same (mapPage).
                                    .onGeometryChange(for: CGFloat.self) { -$0.frame(in: .named("scroll")).minY } action: {
                                        browser.columnScrolled = (browser.spaceID, $0)
                                        room.sign.scrolled(to: $0, room: room.height, in: browser.spaceID)
                                    }
                                    .id(SideBar.topMark)
                                }
                                .coordinateSpace(name: "scroll")
                                // The room or the rows settling just after a
                                // space came in (its pins, the foot, a row
                                // grown): its tab in front kept in the middle,
                                // not left under the foot.
                                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _ in
                                    settleArrival(proxy)
                                }
                                // The tab you go to is the tab you see — ⌘1–⌘9,
                                // ⇧⌘], a link opening beside the one on screen.
                                // And the space: a pin that stays in front into
                                // the next one is the same tab.
                                .onChange(of: [browser.spaceID, browser.activeID]) {
                                    let id = browser.activeID
                                    // Another space's row is in this same scroll,
                                    // which was still where the last space was
                                    // left: it came in there and then glided down
                                    // to its tab. It comes in on its tab, as it
                                    // does the first time (onAppear).
                                    let arrived = scrolledSpace != browser.spaceID
                                    scrolledSpace = browser.spaceID
                                    guard let id else { return }
                                    let representative = browser.activeSplit?.left ?? id
                                    if arrived {
                                        arrive(proxy, at: representative)
                                        // Again a turn later: its rows are placed by
                                        // what they add up to (loose), and the mark
                                        // asked for at once could still be where the
                                        // last space had it.
                                        DispatchQueue.main.async {
                                            guard browser.activeID == id else { return }
                                            arrive(proxy, at: representative)
                                        }
                                        room.arrived = Date()
                                        return
                                    }
                                    // Without the glide on a test run: a hidden
                                    // probe's window draws no frames, and the
                                    // scroll stopped where its first one left it.
                                    withAnimation(Store.testing ? nil : Motion.glide) { scroll(proxy, to: representative) }
                                }
                                // Still seen when tabs were gathered in groups
                                // above it (TidyTabs.swift).
                                .onReceive(NotificationCenter.default.publisher(for: TidyTabs.grouped, object: browser)) { _ in
                                    guard let id = browser.activeSplit?.left ?? browser.activeID else { return }
                                    withAnimation(Store.testing ? nil : Motion.glide) { scroll(proxy, to: id) }
                                }
                                // Every row taller or shorter at once (the
                                // Mac's text size): the tab you are on stays
                                // in sight, where the scroll kept its place
                                // in points and showed other tabs there.
                                .onChange(of: prefs.roomyTabs) {
                                    guard !icons, let id = browser.activeSplit?.left ?? browser.activeID else { return }
                                    withAnimation(Store.testing ? nil : Motion.glide) { scroll(proxy, to: id) }
                                    scrollOnceStill(proxy)
                                }
                                // A turn of the run loop later, as the row across
                                // the top does it (TabBar.reveal): the folded
                                // column comes out mid-animation, and asked at
                                // once, before the rows had their height, the
                                // scroll could be dropped and the tab you were on
                                // left out of sight.
                                //
                                // Not when the rows grew past the same room
                                // under the tab you were already on, a folder
                                // opened: the stack was at its top, and
                                // the scroll that takes over starts there too,
                                // where Arc leaves it (a folder opened is
                                // opened in place). Grown past it because
                                // every row did (the Mac's text size), the
                                // tab is gone to.
                                .onAppear {
                                    room.sign.leave()
                                    scrolledSpace = browser.spaceID
                                    let grew = room.fitted.map { $0.roomy != prefs.roomyTabs } ?? false
                                    let stayed = !grew
                                        && room.fitted.map { $0.active == browser.activeID && $0.height == room.height } ?? false
                                    room.fitted = nil
                                    if grew { scrollOnceStill(proxy) }
                                    guard !stayed, let id = browser.activeID else { return }
                                    // At once too, so a space whose row has just
                                    // grown too long to fit doesn't show its top
                                    // for a frame; the turn later is for when
                                    // this one is dropped.
                                    scroll(proxy, to: browser.activeSplit?.left ?? id, anchor: .center)
                                    DispatchQueue.main.async {
                                        scroll(proxy, to: browser.activeSplit?.left ?? id, anchor: .center)
                                    }
                                }
                                // The tab you're on, scrolled away: its sign
                                // at the end it went past, and the way back.
                                .overlay {
                                    FrontPill(sign: room.sign, browser: browser, compact: icons, places: room.sign.places) {
                                        guard let id = browser.activeSplit?.left ?? browser.activeID else { return }
                                        withAnimation(Store.testing ? nil : Motion.glide) { scroll(proxy, to: id, anchor: .center) }
                                    }
                                }
                            }
                        }
                    }
                    // The whole room under the pins, and never more, to be
                    // measured: a minimum of nothing, so a plain stack taller
                    // than the room runs on past its foot rather than making
                    // the room as tall as itself. With no minimum, the room
                    // measured was whatever the rows asked for once they ran
                    // past the window, so a sum a few points short (two for
                    // every folded group) kept the plain stack for good; and
                    // the column, as tall as its rows, stood centred over the
                    // window where nothing holds it at the top — folded away
                    // and out over the page — its top out of reach, with
                    // nothing to scroll it back by (idea 443). A window
                    // changing size, or a tab opened or closed, builds
                    // nothing until the rows stop fitting or start: what the
                    // rows add up to decides at once, what they measure a
                    // frame later, the larger of the two winning.
                    .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
                    // The live tab as a pane of Liquid Glass, held to the
                    // room (LiquidTab.swift). Nothing unless it is on.
                    .liveLens(browser, panes: lens, spills: .horizontal)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                        room.height = $0
                        refit()
                    }
                    .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named("column")) }) { [frames] in frames.room = $0 }
                    .onChange(of: needed, initial: true) { _, needed in
                        room.needed = needed
                        refit()
                    }
                }
                // Every block measured in one space, for a tab carried
                // from one to another (see PinDrop).
                .onGeometryChange(for: CGPoint.self, of: { $0.frame(in: .global).origin }) { [frames] in frames.origin = $0 }
                .onGeometryChange(for: CGPoint.self, of: { $0.frame(in: .named("side")).origin }) { [frames] in frames.side = $0 }
                .coordinateSpace(name: "column")
                .animation(Motion.settle, value: crossing)
            } else {
                preview(browser.arrivingRow(browser.spaces[index].id),
                        space: browser.spaces[index].id, marks: browser.bookmarks)
            }
        }
        .padding(.horizontal, inset)
        .frame(width: width, alignment: .topLeading)
    }

    /// The rows under the bookmarks bar, with it in the column: one list,
    /// which scrolls as one once it is taller than the room (preview draws
    /// the same).
    private var marked: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsMarks {
                SideBookmarks(browser: browser, prefs: prefs, bookmarks: browser.bookmarks, compact: icons, lined: marksLined, room: marksRoom)
            }
            rows
        }
    }

    /// Whether the rows are drawn whole, unscrolled: as last measured,
    /// unless what they add up to is already past the room. `fits` follows
    /// a pass late, and a space of a thousand rows coming in (brought in
    /// from Arc, or gone to from a short one) was drawn whole for that
    /// pass, every row made: 4 s held (#1190). Not measured yet, at
    /// launch, the room is no taller than the screen.
    private var fitsNow: Bool {
        let height = room.height.isFinite ? room.height : NSScreen.screens.map(\.frame.height).max() ?? .infinity
        return fits && room.needed <= height
    }

    private func refit() {
        let now = max(room.needed, room.drawn) <= room.height
        if now, room.height.isFinite { room.fitted = (browser.activeID, room.height, prefs.roomyTabs) }
        if Store.testing { SideBar.measured = ["room": room.height, "needed": room.needed, "drawn": room.drawn, "fits": now ? 1 : 0] }
        if fits != now { fits = now }
    }

    /// What the column last measured, for the bench (`columnscroll`). Test runs only.
    @MainActor static var measured: [String: CGFloat] = [:]
    /// The tab in front's row as last drawn, in the window. Test runs only.
    @MainActor static let liveRows = LivePlaces()
    /// The New tab row as last drawn, in the window. Test runs only.
    @MainActor static var newTabRow: CGRect?
    /// What the scrolled rows last drew of their plan (loose). Test runs only.
    @MainActor static var window: [String: CGFloat] = [:]
    /// The plan the rows were last drawn from: each unit's id (a loose
    /// row's row key, "ghost" for the place a carried row would land), top
    /// and height. Test runs only.
    @MainActor static var planned: [(id: AnyHashable, y: CGFloat, height: CGFloat)] = []
    /// Where each tab of a group was last laid out, in the rows' space (not
    /// where a carried one is drawn at the hand). Test runs only.
    @MainActor static var drawnMembers: [UUID: CGRect] = [:]
    /// The pinned rows' lines as last drawn with folders, for the bench
    /// (`pinfolder`): kind, depth, title, folded. Test runs only.
    @MainActor static var drawnPinLines: [[Any]] = []
    /// Where each of those lines was drawn, in the rows' own space. Test runs only.
    @MainActor static var drawnPinFrames: [UUID: CGRect] = [:]
    /// Where those lines' own space starts down the window. Test runs only.
    @MainActor static var drawnPinTop: CGFloat?
    /// The squares as each window's grid last drew them, one carried where it
    /// would land. By browser: a window left open may draw again at any time.
    /// Test runs only.
    @MainActor static var drawnSquares: [ObjectIdentifier: [UUID]] = [:]
    /// Where the groups and loose rows were last laid out, in the column. Test runs only.
    @MainActor static var drawnRows: CGRect?

    /// Another space's rows, drawn with the same pieces as this one's so the
    /// two read as one column while they pass — and nothing to press until
    /// it is the one on screen.
    /// `marks`: the bookmarks over the rows, nil for none.
    private func preview(_ row: Parked, space: UUID, scrolled at: CGFloat? = nil,
                         marks: Bookmarks?) -> some View {
        let pins = row.tabs.filter { $0.pin != nil && !($0.listed && layout.showsPinRows) }
        let listed = layout.showsPinRows ? row.tabs.filter { $0.pin != nil && $0.listed } : []
        // In their folders, as on screen, with Folders in pinned rows on.
        let folders = layout.showsPinFolders ? PinFolders.folders(space) : []
        let pinLines = folders.isEmpty ? listed.map { PinRowLine.pin($0, depth: 0) }
            : Browser.pinRowLines(listed, folders: folders, showing: row.active)
        let (groups, rest) = row.drawn(groupsOn: prefs.usesTabGroups, splitView: prefs.splitView)
        let keeps = showsLine(kept: pins.count + listed.count + groups.count, listed: listed.count, loose: rest.filter { !$0.isBlank }.count)
        let (lines, tints) = previewLines(row, pins: pinLines, groups: groups, rest: rest, keeps: keeps)
        let cells = pinCells(pins.count)
        // Over the rows and scrolled with them, as the column has them
        // (marked).
        let over = layout.sideBookmarks ? marks.flatMap { $0.isEmpty ? nil : $0 } : nil
        let overLined = !keeps || !pinLines.isEmpty || !groups.isEmpty
        let under = over.map { marksHeight($0, lined: overLined) } ?? 0
        return VStack(alignment: .leading, spacing: 0) {
            if !pins.isEmpty {
                VStack(spacing: 0) {
                    PinGrid(cells: cells) {
                        ForEach(Array(pins.enumerated()), id: \.element.id) { index, tab in
                            PinSquare(browser: browser, prefs: prefs, tab: tab, live: tab.id == row.active,
                                      width: cells[index].width, height: cells[index].height,
                                      tile: layout.showsFavoriteTiles)
                        }
                    }
                }
                .padding(.bottom, SideBar.underPins)
            }
            // Scrolled as the column will be once the space lands, its tab
            // in the middle (see the rows' onChange), and only the lines in
            // sight made: drawn from the top, the column came in at its first
            // tabs and jumped down to the one in front as it landed; drawn
            // whole, its 200 rows were all built as the fingers moved, and
            // the swipe fell behind them.
            GeometryReader { geo in
                let room = geo.size.height
                let whole = lines.last.map { $0.y + $0.height } ?? 0
                let front = lines.first { $0.front }
                let centred = SideBar.centred(front.map { ($0.y, $0.height) }, of: whole, under: under, room: room)
                // How far the rows' own top is past the room's: less than
                // nothing while the bookmarks over them are in sight.
                let past = at ?? centred
                let scrolled = past - under
                let shown = lines.filter { $0.y + $0.height >= scrolled && $0.y <= scrolled + room }
                let _ = { browser.mapScrolled[space] = centred }()
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(shown) { line in
                        previewLine(line, row: row)
                            .padding(.bottom, line.after)
                    }
                }
                .offset(y: (shown.first?.y ?? 0) - scrolled)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(alignment: .topLeading) {
                    ZStack(alignment: .topLeading) {
                        ForEach(tints) { tint in
                            if tint.bottom > scrolled, tint.top < scrolled + room {
                                groupWash(tint.colour)
                                    .frame(width: geo.size.width, height: tint.bottom - tint.top)
                                    .offset(y: tint.top - scrolled)
                            }
                        }
                    }
                }
                // Made whether in sight or not: only moved, so a swipe
                // setting off builds none of them.
                .overlay(alignment: .topLeading) {
                    if let over {
                        SideBookmarks(browser: browser, prefs: prefs, bookmarks: over, compact: icons,
                                      lined: overLined, room: marksRoom)
                            .fixedSize(horizontal: false, vertical: true)
                            .offset(y: -past)
                    }
                }
            }
            .clipped()
        }
        .allowsHitTesting(false)
    }

    /// How far down a space's list the map draws it: its tab in front in
    /// the middle of the room, as the column's scroll goes to it, and never
    /// past either end. `front` and `whole` are the rows' own; `under`, the
    /// height of the bookmarks over them.
    static func centred(_ front: (y: CGFloat, height: CGFloat)?, of whole: CGFloat, under: CGFloat, room: CGFloat) -> CGFloat {
        guard let front else { return 0 }
        return min(max(0, under + front.y + front.height / 2 - room / 2), max(0, under + whole - room))
    }

    /// A line of another space's rows as the swipe draws them, where it lies
    /// among them and the room after it, added up as rowsHeight adds up the
    /// column's own.
    private struct PreviewLine: Identifiable {
        enum Kind { case pin(PinRowLine), heading(TabGroup), tab(Tab, group: TabGroup? = nil), keep, newTab, newTabOnTop }
        let id: AnyHashable
        let kind: Kind
        let y: CGFloat
        let height: CGFloat
        let after: CGFloat
        let front: Bool
    }

    private struct PreviewTint: Identifiable {
        let id: UUID
        let colour: Int
        let top: CGFloat
        let bottom: CGFloat
    }

    private func previewLines(_ row: Parked, pins: [PinRowLine], groups: [Parked.DrawnGroup], rest: [Tab],
                              keeps: Bool) -> ([PreviewLine], [PreviewTint]) {
        let front = row.splits.first { pair in row.active.map(pair.tabs.contains) ?? false }?.left ?? row.active
        let heading = icons ? GroupHeading.compactHeight : GroupHeading.height
        let lines: (Tab) -> CGFloat = { tab in
            CGFloat(self.prefs.splitView ? (row.splits.first { $0.left == tab.id }?.lines ?? 1) : 1)
        }
        var out: [PreviewLine] = []
        var tints: [PreviewTint] = []
        var y: CGFloat = 0
        func add(_ id: AnyHashable, _ kind: PreviewLine.Kind, _ height: CGFloat, after: CGFloat = SideBar.gap, front: Bool = false) {
            out.append(PreviewLine(id: id, kind: kind, y: y, height: height, after: after, front: front))
            y += height + after
        }
        // The pinned rows, one gap apart and one under the last (the rows'
        // own padding, flatListed and foldered); rowsHeight counts another,
        // to spare, which drawn here set every row under them 2 points low.
        for line in pins {
            switch line {
            case .folder: add(line.id, .pin(line), heading)
            case .item: add(line.id, .pin(line), rowHeight)
            case .pin(let tab, _): add(line.id, .pin(line), rowHeight, front: tab.id == front)
            }
        }
        for drawn in groups {
            let top = y
            // A folded group showing none of its tabs still has its empty
            // stack under its heading, and the gap after it.
            add("heading-\(drawn.group.id)", .heading(drawn.group), heading, after: drawn.tabs.isEmpty ? 2 * SideBar.gap : SideBar.gap)
            for tab in drawn.tabs {
                add(tab.id, .tab(tab, group: drawn.group), lines(tab) * rowHeight, front: tab.id == front)
            }
            // The room under a coloured group's last tab, as in the column:
            // without it, all under the group moved down as the space landed.
            let foot = washFoot(drawn.group, rows: !drawn.tabs.isEmpty)
            if let last = out.last, foot > 0 {
                out[out.count - 1] = PreviewLine(id: last.id, kind: last.kind, y: last.y, height: last.height,
                                                 after: last.after + foot, front: last.front)
                y += foot
            }
            if let colour = drawn.group.colour, let last = out.last {
                tints.append(PreviewTint(id: drawn.group.id, colour: colour, top: top, bottom: last.y + last.height + foot))
            }
        }
        if keeps { add("keep", .keep, KeepLine.height) }
        if newTabOnTop { add("new-tab", .newTabOnTop, rowHeight) }
        for tab in rest { add(tab.id, .tab(tab), lines(tab) * rowHeight, front: tab.id == front) }
        // The row that makes another, with its gap above it (newTab).
        guard newTabAtFoot else { return (out, tints) }
        if let last = out.last {
            out[out.count - 1] = PreviewLine(id: last.id, kind: last.kind, y: last.y, height: last.height, after: 0, front: last.front)
            y -= last.after
        }
        add("new-tab", .newTab, rowHeight + SideBar.gap, after: 0)
        return (out, tints)
    }

    @ViewBuilder
    private func previewLine(_ line: PreviewLine, row: Parked) -> some View {
        switch line.kind {
        case .pin(.folder(let folder, let depth)):
            PinFolderHeading(browser: browser, prefs: prefs, folder: folder, depth: depth, compact: icons, interactive: false)
        case .pin(.item(let item, _, let depth)):
            FeedItemRow(browser: browser, prefs: prefs, item: item, depth: depth, compact: icons, interactive: false)
        case .pin(.pin(let tab, let depth)):
            if icons {
                IconTile(browser: browser, prefs: prefs, tab: tab, live: tab.id == row.active,
                         close: {}, interactive: false)
            } else {
                SideRow(browser: browser, prefs: prefs, tab: tab, live: tab.id == row.active,
                        close: {}, interactive: false)
                    .padding(.leading, Metrics.nestInset(depth))
            }
        case .heading(let group):
            GroupHeading(browser: browser, group: group, compact: icons)
                .padding(.leading, icons ? 0 : Metrics.nestInset(GroupTree.depth(of: group.id, in: row.groups ?? [])))
        case .tab(let tab, let group):
            // Set in under its heading and dimmed when it holds no page, as
            // the column's own rows are (groupRows, SideRow.putAway), so
            // nothing moves or brightens as the space lands. Only a coloured
            // group's rows were set in here, with no inset in a plain one,
            // and none of them was dimmed: the space's own groups decided
            // that, and another space's tab is in none of them (idea 955).
            rowItem(tab, tabs: row.tabs, splits: row.splits, activeID: row.active,
                    interactive: false, close: {}, grouped: group != nil)
                .padding(.leading, group != nil && !icons ? 14 : 0)
                .padding(.trailing, group.map(groupRowInset) ?? 0)
                .padding(.leading, icons ? 0 : group.map { Metrics.nestInset(GroupTree.depth(of: $0.id, in: row.groups ?? [])) } ?? 0)
        case .keep:
            KeepLine(clears: false) {}
        // By the tab in front in this row, not in the space on screen: from
        // a page to a space on an empty tab, "New Tab" stood there twice
        // until it landed.
        case .newTab:
            newTabButton(taken: row.tabs.contains { $0.id == row.active && $0.isBlank })
                .padding(.top, SideBar.gap)
        case .newTabOnTop:
            newTabButton(taken: row.tabs.contains { $0.id == row.active && $0.isBlank })
        }
    }

    /// Where the rows stop and the window's own drag area starts. Added up
    /// from what was drawn rather than measured: a measurement would arrive a
    /// frame late, and for one frame the whole column would drag the window.
    private var rowsEnd: CGFloat {
        let pins = browser.squarePins.count
        let pinBlock = pins == 0 ? 0 : (pinCells(pins).map(\.maxY).max() ?? 0) + SideBar.underPins
        return top + (extensionsPlace == .address ? extensionRows : 0) + pinBlock + marksHeight + rowsHeight
    }

    /// The bookmarks bar in the column (SideBookmarks), when it is there.
    private var showsMarks: Bool { layout.sideBookmarks && !browser.bookmarks.isEmpty }
    /// The column's width inside its margins: how many bookmark tiles go
    /// across with icons only.
    private var marksRoom: CGFloat { width - 2 * inset }
    private var marksHeight: CGFloat {
        showsMarks ? marksHeight(browser.bookmarks, lined: marksLined) : 0
    }
    private func marksHeight(_ marks: Bookmarks, lined: Bool) -> CGFloat {
        let lines = SideBookmarks.lines(marks.roots, tiles: SideBookmarks.tiles(prefs, compact: icons),
                                        room: marksRoom, row: rowHeight)
        return SideBookmarks.height(lines.count, row: rowHeight, lined: lined)
    }
    /// The bookmarks' line under them, unless the keep line comes straight
    /// after: no pinned row, folder or group between (idea 1255). The one
    /// left is the keep line, which has Clear.
    private var marksLined: Bool {
        let between = (layout.showsPinRows && (!browser.listedPins.isEmpty || browser.showsPinFolderRows))
            || (prefs.usesTabGroups && !browser.tabGroups.isEmpty)
        return between || !showsLine(kept: keptCount, listed: browser.listedPins.count,
                                     loose: looseTabs.filter { !$0.isBlank }.count)
    }

    /// The pinned rows, the loose tabs and the row that makes another, added
    /// up the same way, with a few points to spare: what decides whether
    /// they scroll.
    private var rowsHeight: CGFloat {
        // Each of these once: every one walks the whole row.
        let ungroupedTabs = looseTabs
        let listed = browser.listedPins.count
        let ungrouped = ungroupedTabs.count
        let listBlock = listedHeight(listed)
            + (showsLine(kept: keptCount, listed: listed, loose: ungrouped) ? KeepLine.height + SideBar.gap : 0)
        let groups = prefs.usesTabGroups ? browser.shownTabGroups : []
        let grouped = groups.map { browser.visibleTabs(in: $0) }
        let rows = ungroupedTabs + grouped.flatMap { $0 }
        // A split is a line for each page, or one with its name (see
        // SplitTabItem): the lines past the first.
        let pairs = rows.reduce(0) { $0 + max(0, (browser.split(for: $1)?.lines ?? 1) - 1) }
        let heading = icons ? GroupHeading.compactHeight : GroupHeading.height
        // A folded group showing none of its tabs still has its empty stack
        // of them under its heading, and the gap after it.
        let headings = CGFloat(grouped.count) * (heading + SideBar.gap)
            + CGFloat(grouped.filter(\.isEmpty).count) * SideBar.gap
            + zip(groups, grouped).reduce(0) { $0 + washFoot($1.0, rows: !$1.1.isEmpty) }
        let loose = CGFloat(rows.count) * (rowHeight + SideBar.gap) + CGFloat(pairs) * rowHeight + headings
        // Without the New Tab row, a double-click where it was opens one
        // (DragStrip), as under it.
        let newTabRow = prefs.showsNewTabRow ? rowHeight : 0
        return listBlock + loose + newTabRow + 8
    }

    /// The pinned rows' height: each row, or with pin folders each line,
    /// the gap under it, and one more under them all.
    private func listedHeight(_ listed: Int) -> CGFloat {
        guard browser.showsPinFolderRows else {
            return CGFloat(listed) * (rowHeight + SideBar.gap) + (listed > 0 ? SideBar.gap : 0)
        }
        let heading = PinFolderHeading.height(layout, compact: icons)
        let lines = browser.pinRowLines()
        let total = lines.reduce(CGFloat(0)) { sum, line in
            if case .folder = line { return sum + heading + SideBar.gap }
            return sum + rowHeight + SideBar.gap
        }
        return total + (lines.isEmpty ? 0 : SideBar.gap)
    }

    @ViewBuilder
    private func rowItem(
        _ tab: Tab,
        tabs: [Tab],
        splits: [TabSplit],
        activeID: Tab.ID?,
        interactive: Bool,
        close: @escaping () -> Void,
        grouped: Bool? = nil
    ) -> some View {
        let pair = prefs.splitView ? splits.first(where: { $0.left == tab.id }) : nil
        let pages = pair.map { pair in pair.tabs.compactMap { id in tabs.first { $0.id == id } } } ?? []
        if icons {
            if let pair, pages.count >= 2 {
                IconPair(browser: browser, prefs: prefs, pages: pages,
                         live: activeID.map { pair.contains($0) } ?? false,
                         focusedID: activeID, interactive: interactive, name: pair.name)
            } else {
                IconTile(browser: browser, prefs: prefs, tab: tab, live: tab.id == activeID,
                         close: close, interactive: interactive)
            }
        } else if let pair, pages.count >= 2 {
            SplitTabItem(browser: browser, prefs: prefs, pages: pages,
                         width: nil, height: rowHeight,
                         live: activeID.map { pair.contains($0) } ?? false,
                         focusedID: activeID,
                         interactive: interactive, name: pair.name)
                .frame(maxWidth: .infinity)
        } else {
            SideRow(browser: browser, prefs: prefs, tab: tab,
                    live: tab.id == activeID, close: close,
                    interactive: interactive, grouped: grouped)
        }
    }

    /// Each row's place down the column, the gap under it included: a pair
    /// stands as two lines (see Carried). Worked out once for the list.
    private func steps(_ rows: [Tab]) -> [CGFloat] {
        let pairs = prefs.splitView
            ? Dictionary(browser.splits.filter { $0.left != $0.right }.map { ($0.left, $0.lines) }, uniquingKeysWith: { first, _ in first })
            : [:]
        return rows.map { rowHeight * CGFloat(pairs[$0.id] ?? 1) + SideBar.gap }
    }

    // MARK: - the pinned squares

    private var pinnedTabs: [Tab] { browser.squarePins }
    /// Not the empty tab that is only the floating field (#1659).
    private var looseTabs: [Tab] { browser.looseRow.filter { !browser.floatsAlone($0) } }

    /// The line between what is kept and what comes and goes, with the
    /// pinned rows on: over the tabs Clear would close, or under rows with
    /// nothing below them yet. Not with the rows off, nor with nothing on
    /// either side of it: nothing kept above it either — no pin of this
    /// space, square or row, and no group — until the first is pinned
    /// (idea 444), as the row across the top has it (TabBar.showsPinLine).
    /// `loose`: the tabs under it that hold a page. Over nothing but the
    /// empty tab a window starts with, it was a line with nothing to keep
    /// apart (Drice, 18 Nov 2026).
    private func showsLine(kept: Int, listed: Int, loose: Int) -> Bool {
        layout.showsPinRows && kept > 0 && listed + loose > 0
    }

    /// What stands above the line in this space: its pins and its groups.
    private var keptCount: Int {
        browser.squarePins.count + browser.listedPins.count + (prefs.usesTabGroups ? browser.tabGroups.count : 0)
    }

    /// How many squares go in each row: at most four — fewer only when the
    /// column is too narrow for four of the classic width — and as even as
    /// they go, the fuller rows first. Five are three and two, seven four
    /// and three, nine three, three and three, ten four, three and three.
    /// Up to three stay the one row of three places they always were, with
    /// a place or two empty rather than a lonely button the column's width.
    static func pinRows(_ count: Int, most: Int) -> [Int] {
        guard count > 0 else { return [] }
        let most = max(1, most)
        let rows = (count + most - 1) / most
        let base = count / rows
        let extra = count % rows
        return (0..<rows).map { $0 < extra ? base + 1 : base }
    }

    /// Where each square goes, in the order of the row. Each row splits the
    /// column's width between its own squares — the row fills edge to edge,
    /// not each cell on its own — and every row is as tall as the narrowest
    /// cell allows, never taller than the classic square: past that a cell
    /// turns into a wide, short button rather than a bigger icon.
    /// Favorites' tiles have the same rule at their own sizes.
    private func pinCells(_ count: Int) -> [CGRect] {
        SideBar.pinCells(count, room: width - 2 * inset, tiles: layout.showsFavoriteTiles)
    }

    /// The cells for `count` squares across `room`. As Favorites' tiles
    /// (Metrics.favoriteTile), each cell is wider at its least and taller
    /// at its most, so the same width takes fewer to a row: three at the
    /// column's narrowest, four from about its usual width.
    static func pinCells(_ count: Int, room: CGFloat, tiles: Bool) -> [CGRect] {
        let gap = SideBar.pinGap
        let least = tiles ? Metrics.favoriteLeast : SideBar.square
        let tallest = tiles ? Metrics.favoriteTile : SideBar.square
        let fits = Int((room + gap) / (least + gap))
        let rows = SideBar.pinRows(count, most: min(4, max(1, fits)))
        // A row of fewer than three keeps three places.
        let slots = rows.map { rows.count == 1 ? max($0, min(3, fits)) : $0 }
        let widths = slots.map { max(20, (room - CGFloat($0 - 1) * gap) / CGFloat($0)) }
        let height = min(tallest, widths.min() ?? tallest)
        var cells: [CGRect] = []
        for (row, n) in rows.enumerated() {
            for col in 0..<n {
                cells.append(CGRect(x: CGFloat(col) * (widths[row] + gap),
                                    y: CGFloat(row) * (height + gap),
                                    width: widths[row], height: height))
            }
        }
        return cells
    }

    /// The grid itself: fixed-size cells, left-aligned, so a half-empty last
    /// row holds its ground rather than stretching to fill it.
    private var pinned: some View {
        let tabs = squarePlace.map { browser.squares(carrying: $0.tab, to: $0.place) } ?? pinnedTabs
        if Store.testing { SideBar.drawnSquares[ObjectIdentifier(browser)] = tabs.map(\.id) }
        // A tab carried over the grid: one cell more, and the one it
        // would take left open for it.
        let ghost = ghostSquare
        let all = pinCells(tabs.count + (ghost == nil ? 0 : 1))
        let cells = ghost.map { open in all.indices.filter { $0 != open }.map { all[$0] } } ?? all
        let placed = cells + (ghost.map { [all[$0]] } ?? [])
        // Measured in the grid's own space, not the square's: a square that
        // has just been moved to a new cell would otherwise report the drag
        // from where it now is, the target would jump back, and the square
        // would shuttle between two cells for as long as the finger stayed.
        return VStack(spacing: 0) { PinGrid(cells: placed) {
            ForEach(Array(tabs.enumerated()), id: \.element.id) { index, tab in
                PinSquare(
                    browser: browser,
                    prefs: prefs,
                    tab: tab,
                    live: tab.id == browser.markedID,
                    width: cells[index].width,
                    height: cells[index].height,
                    tile: layout.showsFavoriteTiles
                )
                // The hand's travel is the square's own, as a row's is
                // (Carried): a move redraws the one square being carried,
                // not the column (idea 31).
                .modifier(PinCarried(index: index, cells: cells,
                                     cross: { cross(tab, $0, from: .pins) },
                                     land: { land(tab, $0) },
                                     done: { stays in
                                         guard let shown = squarePlace, shown.tab == tab.id else { return }
                                         squarePlace = nil
                                         if stays { browser.moveDisplayedTab(tab, to: shown.place, byHand: true) }
                                     }) { over in
                    squarePlace = browser.gridPlace(tab, over: over).map { (tab.id, $0) }
                })
            }
            if let ghost, let tab = crossingTab {
                PinGhost(tab: tab, width: all[ghost].width, height: all[ghost].height)
            }
        } }
        .coordinateSpace(name: "pins")
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named("column")) }) { [frames] in frames.grid = $0 }
    }

    // MARK: - the rows

    /// The pins kept as rows, under the squares: Arc's pinned list. Each is
    /// a row like any other to look at, carried only among its own kind.
    @ViewBuilder
    private var listed: some View {
        if browser.showsPinFolderRows { foldered } else { flatListed }
    }

    /// The pinned rows in their folders (see PinFolders.swift): each
    /// folder's heading, then what it holds, set in. A row carried among
    /// them goes where it is let go — into the folder whose heading it is
    /// over, or beside the row it is over. A ghost opens where it would go
    /// and the lines make way, as the loose rows do; it keeps no room of
    /// its own. With a mark only, nothing moved until it was let go, and
    /// then every line under it at once. A tab or a square carried in from
    /// elsewhere still has the mark.
    private var foldered: some View {
        // A split pinned whole is one line, drawn at its first page.
        let lines = browser.pinRowLines().filter { line in
            if case .pin(let tab, _) = line { return browser.standsInRow(tab) }
            return true
        }
        if Store.testing { SideBar.drawnPinLines = lines.map(\.described) }
        let heading = PinFolderHeading.height(layout, compact: icons)
        let lineSteps = lines.map { line -> CGFloat in
            switch line {
            case .folder: return heading + SideBar.gap
            case .pin(let tab, _): return rowHeight * CGFloat(browser.split(for: tab)?.lines ?? 1) + SideBar.gap
            case .item: return rowHeight + SideBar.gap
            }
        }
        let move = folderMove
        // A folder carried by its heading: its lines folded away under it,
        // a ghost as tall as them where it would go, the other lines
        // making way, as for a row.
        let moving = folderMoving.flatMap { id in lines.firstIndex { $0.id == id } }
        let movingEnd = moving.map { Self.pastLine($0, in: lines) } ?? 0
        let moveGhost = moving.flatMap { _ in Self.folderMoveGhost(move, lines: lines) }
        let moveHeight = moving.map { lineSteps[$0..<movingEnd].reduce(0, +) - SideBar.gap } ?? 0
        let movingFolder = moving.flatMap { at -> PinFolder? in if case .folder(let folder, _) = lines[at] { folder } else { nil } }
        // One of these rows carried: its ghost, not the mark.
        let carrying = folderCarry.flatMap { id in lines.firstIndex { $0.id == id } }
        let ghost = carrying == nil ? nil : Self.folderGhost(folderDrop, lines: lines)
        let carried = carrying.flatMap { at -> Tab? in if case .pin(let tab, _) = lines[at] { tab } else { nil } }
        let drop = carrying == nil ? folderDrop : PinTree.Place?.none
        let lit = folderDrop.flatMap { $0.anchor == nil ? $0.folder : nil }
        // What the carried folder holds, folded away under it.
        let isHeld = { (index: Int) in moveGhost != nil && moving.map { index > $0 && index < movingEnd } == true }
        // What a folder folding shut holds, closing up under its heading
        // (PinFolderHeading.fold).
        let folding = browser.foldingPinFolders
        let closing = folding.isEmpty ? Set<Int>() : Set(lines.indices.flatMap { index -> Range<Int> in
            guard case .folder(let folder, _) = lines[index], folding.contains(folder.id) else { return index..<index }
            return index + 1..<Self.pastLine(index, in: lines)
        })
        let front = browser.activeSplit?.left ?? browser.activeID
        // Where a ghost opens is a line made, for it to open before.
        let kept = [carrying, moving, ghost?.at, moveGhost?.at].compactMap { $0 }
        let frontLine = lines.firstIndex { $0.id == front }
        signPins(lineSteps, front: frontLine)
        return PinWindow(ids: lines.map(\.id), steps: lineSteps, front: frontLine,
                         kept: kept, space: browser.spaceID, whole: fitsNow, room: room) { pieces in
        RowStack(spacing: SideBar.gap) {
            ForEach(pieces) { piece in
                if !piece.made {
                    pinLinesRoom(lines[piece.lines].map(\.id), steps: piece.lines.map { isHeld($0) ? 0 : lineSteps[$0] })
                } else {
                let index = piece.lines.lowerBound
                let line = lines[index]
                if let ghost, ghost.at == index, let carried { folderGhostRow(carried, depth: ghost.depth) }
                if let moveGhost, moveGhost.at == index, let movingFolder {
                    folderMoveGhostRow(movingFolder, depth: moveGhost.depth, height: moveHeight, heading: heading)
                }
                let held = isHeld(index)
                Group { switch line {
                case .folder(let folder, let depth):
                    PinFolderHeading(browser: browser, prefs: prefs, folder: folder, depth: depth, compact: icons,
                                     target: lit == folder.id
                                        || (move != nil && move?.parent == folder.id && move?.anchor == nil
                                            && !folder.collapsed))
                        .frame(height: moveGhost != nil && moving == index ? 0 : nil, alignment: .top)
                        // A pin carried there goes before it, or after a
                        // folded one, among its level (#539).
                        .overlay(alignment: drop?.after == true ? .bottom : .top) {
                            if let drop, drop.anchor == folder.id {
                                PinFolderMark().offset(y: (drop.after ? 1 : -1) * (SideBar.gap / 2 + 1))
                            }
                        }
                        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named("listed")) }) { [pinLineFrames] in
                            pinLineFrames.rects[folder.id] = $0
                            if Store.testing { SideBar.drawnPinFrames[folder.id] = $0 }
                        }
                        // Carried by its heading, as a pinned row is, and put
                        // down where let go: into a folder, out of one, or
                        // before another (PinTree.folderPlace).
                        .modifier(Carried(index: index, steps: lineSteps, vertical: true, space: "listed",
                                          cross: { folderMoveCross(folder, $0) },
                                          land: { folderMoveLand(folder, $0) }) { _ in })
                case .item(let item, _, let depth):
                    // A live folder's post: opened, never carried.
                    FeedItemRow(browser: browser, prefs: prefs, item: item, depth: depth, compact: icons)
                        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named("listed")) }) { [pinLineFrames] in
                            pinLineFrames.rects[item.id] = $0
                        }
                case .pin(let tab, let depth):
                    // A split pinned whole as a split, as among the tabs.
                    rowItem(tab, tabs: browser.tabs, splits: browser.splits, activeID: browser.markedID,
                            interactive: true, close: { browser.close(tab) })
                        .padding(.leading, icons ? 0 : Metrics.nestInset(depth))
                    // Drawn at the hand from the top of its place (Carried
                    // reads where that is), taking no room there while its
                    // ghost shows where it would go.
                    .frame(height: ghost != nil && carrying == index ? 0 : nil, alignment: .top)
                    .overlay(alignment: drop?.after == true ? .bottom : .top) {
                        if let drop, drop.anchor == tab.id {
                            PinFolderMark().offset(y: (drop.after ? 1 : -1) * (SideBar.gap / 2 + 1))
                        }
                    }
                    .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named("listed")) }) { [pinLineFrames] in
                        pinLineFrames.rects[tab.id] = $0
                        if Store.testing { SideBar.drawnPinFrames[tab.id] = $0 }
                    }
                    // Carried as rows are, but put down only where let go:
                    // its place among the lines is no place in the row.
                    .modifier(Carried(index: index, steps: lineSteps, vertical: true,
                                      space: "listed",
                                      cross: { folderCross(tab, $0) },
                                      land: { folderLand(tab, $0) }, faded: crossing?.tab == tab.id) { _ in })
                } }
                .frame(height: held ? 0 : nil, alignment: .top)
                .opacity(held ? 0 : 1)
                .modifier(Folded(shown: closing.contains(index) ? 0 : 1, height: lineSteps[index] - SideBar.gap))
                // Inside a folder: comes in as the folder opens, the lines
                // under it sliding down with it.
                .transition(Self.lineDepth(line) > 0 ? .folded(lineSteps[index] - SideBar.gap) : .opacity)
                }
            }
            if let ghost, ghost.at >= lines.count, let carried { folderGhostRow(carried, depth: ghost.depth) }
            if let moveGhost, moveGhost.at >= lines.count, let movingFolder {
                folderMoveGhostRow(movingFolder, depth: moveGhost.depth, height: moveHeight, heading: heading)
            }
        }
        }
        .coordinateSpace(name: "listed")
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named("column")) }) { [frames] in frames.listed = $0 }
        .onGeometryChange(for: CGFloat.self, of: { $0.frame(in: .global).minY }) { if Store.testing { SideBar.drawnPinTop = $0 } }
        .padding(.bottom, lines.isEmpty ? 0 : SideBar.gap)
    }

    /// The pinned rows' height and the tab in front's place among them, for
    /// its sign once it is scrolled away (FrontSign).
    private func signPins(_ steps: [CGFloat], front: Int?) {
        room.sign.places.pins = steps.reduce(0, +)
        room.sign.places.pin = front.map { FrontSign.Span(y: steps.prefix($0).reduce(0, +), height: steps[$0] - SideBar.gap) }
    }

    private func folderGhostRow(_ carried: Tab, depth: Int) -> some View {
        RowGhost(tab: carried, height: ghostHeight(carried), size: prefs.sideTitle)
            .padding(.leading, icons ? 0 : Metrics.nestInset(depth))
    }

    /// Where among the lines the ghost of a pinned row carried among them
    /// stands for `place`, and how far in: before the line it would go
    /// beside, or after it and all it holds; into an open folder, after
    /// all it holds; under every line, last at the top. Into a folded
    /// folder, none: its heading is lit.
    static func folderGhost(_ place: PinTree.Place?, lines: [PinRowLine]) -> (at: Int, depth: Int)? {
        guard let place else { return nil }
        let depth = lineDepth
        func past(_ index: Int) -> Int { pastLine(index, in: lines) }
        if let anchor = place.anchor {
            guard let index = lines.firstIndex(where: { $0.id == anchor }) else { return nil }
            return (place.after ? past(index) : index, depth(lines[index]))
        }
        guard let folder = place.folder else { return (lines.count, 0) }
        guard let index = lines.firstIndex(where: { $0.id == folder }),
              case .folder(let found, let at) = lines[index], !found.collapsed else { return nil }
        return (past(index), at + 1)
    }

    static func lineDepth(_ line: PinRowLine) -> Int {
        switch line {
        case .folder(_, let depth), .pin(_, let depth), .item(_, _, let depth): depth
        }
    }

    /// Past the line at `index` and every line inside it.
    static func pastLine(_ index: Int, in lines: [PinRowLine]) -> Int {
        var at = index + 1
        while at < lines.count, lineDepth(lines[at]) > lineDepth(lines[index]) { at += 1 }
        return at
    }

    /// Where the ghost of a folder carried by its heading stands for
    /// `place`, and how far in: before the line it would go beside, or
    /// after it and all it holds; into a folder, after the folders it
    /// holds (PinTree.moving). Into a folded folder, none: its heading is
    /// lit.
    static func folderMoveGhost(_ place: PinTree.FolderPlace?, lines: [PinRowLine]) -> (at: Int, depth: Int)? {
        guard let place else { return nil }
        if let anchor = place.anchor {
            guard let index = lines.firstIndex(where: { $0.id == anchor }) else { return nil }
            return (place.after ? pastLine(index, in: lines) : index, lineDepth(lines[index]))
        }
        // The lines of the level it goes into: all, or the folder's.
        var at = 0, end = lines.count, depth = 0
        if let parent = place.parent {
            guard let index = lines.firstIndex(where: { $0.id == parent }),
                  case .folder(let folder, let level) = lines[index], !folder.collapsed else { return nil }
            (at, end, depth) = (index + 1, pastLine(index, in: lines), level + 1)
        }
        var line = at
        while line < end {
            if case .folder = lines[line], lineDepth(lines[line]) == depth { at = pastLine(line, in: lines) }
            line = pastLine(line, in: lines)
        }
        return (at, depth)
    }

    private func folderMoveGhostRow(_ folder: PinFolder, depth: Int, height: CGFloat, heading: CGFloat) -> some View {
        FolderGhost(folder: folder, height: height, heading: heading, size: prefs.sideTitle)
            .padding(.leading, icons ? 0 : Metrics.nestInset(depth))
    }

    /// Where a pin let go at `y` in the rows' own space would go.
    private func folderPlace(for id: UUID, y: CGFloat) -> PinTree.Place? {
        let measured = measuredPinLines()
        guard let place = PinTree.place(y: y, lines: measured.lines, folders: measured.folders, carrying: id),
              let tab = browser.tabs.first(where: { $0.id == id }) else { return nil }
        return browser.holding(place, for: tab)
    }

    /// The pin folders' lines as measured, for where something let go
    /// among them goes.
    private func measuredPinLines() -> (lines: [(line: PinTree.Line, frame: CGRect)], folders: [UUID: UUID?]) {
        let lines = browser.pinRowLines()
        // While a row is carried among them, where they were when it was
        // picked up: they make way for its ghost, and measured where they
        // are drawn the place under the hand moved with them.
        let rects = pinLineFrames.rest ?? pinLineFrames.rects
        let measured = lines.compactMap { line -> (line: PinTree.Line, frame: CGRect)? in
            guard let rect = rects[line.id] else { return nil }
            switch line {
            case .folder(let folder, let depth): return (.folder(folder, depth: depth), rect)
            case .pin(let tab, let depth): return (.pin(tab.id, depth: depth), rect)
            case .item(let item, let folder, let depth): return (.item(item, folder: folder, depth: depth), rect)
            }
        }
        var folders: [UUID: UUID?] = [:]
        for line in lines { if case .pin(let tab, _) = line { folders[tab.id] = tab.everywhere ? nil : tab.pinFolder } }
        return (measured, folders)
    }

    /// A folder carried by its heading: the place it would go. It stays
    /// among the pinned rows, so no other block takes it.
    private func folderMoveCross(_ folder: PinFolder, _ point: CGPoint) -> Bool {
        if pinLineFrames.rest == nil { pinLineFrames.rest = pinLineFrames.rects }
        let measured = measuredPinLines()
        var place = PinTree.folderPlace(y: point.y, lines: measured.lines, folders: browser.pinFolders,
                                        pinFolder: measured.folders, carrying: folder.id)
        // In the gap between two lines: what was shown stays (folderCross).
        // Over itself or what it holds, nothing.
        if place == nil {
            let lines = browser.pinRowLines()
            let own = lines.firstIndex { $0.id == folder.id }.map { at in
                lines[at..<Self.pastLine(at, in: lines)].compactMap { pinLineFrames.rest?[$0.id] }
                    .reduce(CGRect.null) { $0.union($1) }
            }
            if own.map({ $0.isNull || !($0.minY - SideBar.gap...$0.maxY + SideBar.gap).contains(point.y) }) ?? true {
                place = folderMove
            }
        }
        if folderMoving != folder.id { folderMoving = folder.id }
        // Over another space's button: that space lights up, and no place
        // among the rows shows.
        let over = spaceButton(at: columnPoint(point, from: .listed))
            .flatMap { browser.takesPinFolderToSpace(folder.id, $0) ? $0 : nil }
        if over != folderSpace {
            if folderSpace == nil { Touch.tap(.notch) }
            withAnimation(Motion.settle) { folderSpace = over }
        }
        if over != nil { place = nil }
        if folderMove != place { withAnimation(Motion.settle) { folderMove = place } }
        return true
    }

    private func folderMoveLand(_ folder: PinFolder, _ point: CGPoint?) -> Bool {
        let place = folderMove
        let space = folderSpace
        pinLineFrames.rest = nil
        // Its lines given their room back, the ghost gone and the folder
        // moved in one change, which leaves every line where it was drawn.
        // With the room given back first, the lines under them jumped a
        // place when it was let go and drifted back.
        withAnimation(Motion.settle) {
            folderMoving = nil
            folderMove = nil
            folderSpace = nil
            if point != nil, let space {
                browser.move(pinFolder: folder.id, toSpace: space)
            } else if point != nil, let place {
                browser.movePinFolder(folder.id, to: place)
            }
        }
        return true
    }

    private func showFolderDrop(_ place: PinTree.Place?) {
        if folderDrop != place { withAnimation(Motion.settle) { folderDrop = place } }
    }

    /// A pinned row carried among the folders: over another block, that
    /// block's; here, the place it would go.
    private func folderCross(_ tab: Tab, _ point: CGPoint) -> Bool {
        if pinLineFrames.rest == nil { pinLineFrames.rest = pinLineFrames.rects }
        if cross(tab, point, from: .listed) {
            showFolderDrop(nil)
            return true
        }
        guard browser.takesFolder(tab) else {
            showFolderDrop(nil)
            return false
        }
        var place = folderPlace(for: tab.id, y: point.y)
        // In the gap between two lines, or over a live folder's post: what
        // was shown stays. Given nothing there, the ghost went and came back
        // at every gap the hand crossed. Over its own place, nothing.
        let own = pinLineFrames.rest?[tab.id]
        if place == nil, own.map({ !($0.minY - SideBar.gap...$0.maxY + SideBar.gap).contains(point.y) }) ?? true {
            place = folderDrop
        }
        if folderCarry != tab.id { folderCarry = tab.id }
        showFolderDrop(place)
        return false
    }

    private func folderLand(_ tab: Tab, _ point: CGPoint?) -> Bool {
        let place = folderDrop
        pinLineFrames.rest = nil
        if land(tab, point) {
            folderCarry = nil
            showFolderDrop(nil)
            return true
        }
        // As a folder is let go (folderMoveLand), in one change.
        withAnimation(Motion.settle) {
            folderCarry = nil
            folderDrop = nil
            if point != nil, let place { browser.movePin(tab, to: place) }
        }
        return point != nil && place != nil
    }

    /// The pinned rows as they always were, with no folder to draw.
    private var flatListed: some View {
        // A split pinned whole is one row, drawn at its first page.
        let pins = browser.listedPins.filter { browser.standsInRow($0) }
        let squares = browser.squarePins.count
        // One of these carried along them: its place shown as a loose
        // row's is (columnPlan), counted among the others, so one further
        // on past its own, which it gives up. Moved at every row it passed,
        // each crossing laid the whole window out again, and the rows under
        // the hand jumped.
        let carriedAt = crossing.flatMap { crossing in pins.firstIndex { $0.id == crossing.tab } }
        let ghost: Int? = if case .listed(let at)? = crossing?.target {
            carriedAt.map { at >= $0 ? at + 1 : at } ?? at
        } else {
            nil
        }
        let pinSteps = steps(pins)
        let front = browser.activeSplit?.left ?? browser.activeID
        let frontPin = pins.firstIndex { $0.id == front }
        signPins(pinSteps, front: frontPin)
        return PinWindow(ids: pins.map(\.id), steps: pinSteps, front: frontPin,
                         kept: [carriedAt, ghost].compactMap { $0 }, space: browser.spaceID, whole: fitsNow, room: room) { pieces in
        RowStack(spacing: SideBar.gap) {
            ForEach(pieces) { piece in
                if !piece.made {
                    pinLinesRoom(pins[piece.lines].map(\.id), steps: Array(pinSteps[piece.lines]))
                } else {
                let index = piece.lines.lowerBound
                let tab = pins[index]
                if ghost == index, let carried = crossingTab {
                    RowGhost(tab: carried, height: ghostHeight(carried), size: prefs.sideTitle)
                }
                rowItem(tab, tabs: browser.tabs, splits: browser.splits, activeID: browser.markedID,
                        interactive: true, close: { browser.close(tab) })
                    .frame(height: ghost != nil && carriedAt == index ? 0 : nil, alignment: .top)
                    .onGeometryChange(for: CGRect?.self, of: { Store.testing ? $0.frame(in: .named("listed")) : nil }) {
                        if let rect = $0 { SideBar.drawnPinFrames[tab.id] = rect }
                    }
                    .modifier(Carried(index: index, steps: pinSteps, vertical: true,
                                      space: "listed",
                                      cross: { cross(tab, $0, from: .listed) },
                                      land: { land(tab, $0) }, faded: crossing?.tab == tab.id && !ownPlace(tab),
                                      limit: { browser.pinPlace(tab, at: $0 + squares) - squares },
                                      showPlace: { showPlace(tab, $0, among: index, listed: true) }) {
                        browser.moveDisplayedTab(tab, to: $0 + squares, byHand: true)
                    })
                }
            }
            if let ghost, ghost >= pins.count, let carried = crossingTab {
                RowGhost(tab: carried, height: ghostHeight(carried), size: prefs.sideTitle)
            }
        }
        }
        .coordinateSpace(name: "listed")
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named("column")) }) { [frames] in frames.listed = $0 }
        .onGeometryChange(for: CGFloat.self, of: { $0.frame(in: .global).minY }) { if Store.testing { SideBar.drawnPinTop = $0 } }
        .padding(.bottom, pins.isEmpty && ghost == nil ? 0 : SideBar.gap)
    }

    /// The groups, the line, the New tab row when it is on top and the
    /// loose tabs, each where it lies down the column, added up from the
    /// rows' known heights as a VStack with a gap between each would lay
    /// them out (groupBlock, the rows' steps).
    fileprivate struct ColumnPlan {
        struct Unit: Identifiable {
            enum Kind {
                /// Kept apart from the others' cases (indirect), or every
                /// loose row would be as large as a group. `steps`: each
                /// member's room with the gap under it, worked out once.
                indirect case group(TabGroup, members: [Tab], steps: [CGFloat], ghost: Tab?)
                case keep
                case newTab
                case row(LooseRow)
                case ghost(Tab)
            }
            let id: AnyHashable
            let kind: Kind
            let y: CGFloat
            let height: CGFloat
            /// Of a group several screens tall, what is drawn down the
            /// column (ColumnWindow), and the pass that says so; none, and
            /// the group is drawn whole.
            var bands: [(CGFloat, CGFloat)] = []
            var pass: AnyObject?
        }
        var units: [Unit] = []
        var total: CGFloat = 0
        /// The loose rows' places, as Carried counts them.
        var steps: [CGFloat] = []
        /// The loose tabs in their order, one for each of steps: where a
        /// tab held across another becomes a split with it (Carried.row).
        var loose: [Tab] = []
        /// Where the loose rows start.
        var looseTop: CGFloat = 0
    }

    /// `rest`: as it lies with nothing carried, no ghost opened and no
    /// row giving its room up, which is where a tab carried over the
    /// groups and the loose rows is measured (dropFrames, target): measured
    /// where they are drawn, the place under the hand moved as they made
    /// way, and the ghost went back and forth.
    private func columnPlan(rest: Bool = false) -> ColumnPlan {
        // See the grid: the drag is measured in the column's space, not
        // the row's, so a row that has just moved keeps its bearings.
        // Worked out once, not by every row: each look walks the whole
        // row, and 300 rows asking made redrawing the column quadratic.
        let loose = looseTabs
        let crossing = rest ? nil : self.crossing
        let crossingTab = crossing.flatMap { crossing in browser.tabs.first { $0.id == crossing.tab } }
        let ghostPlace: Int? = if case .loose(let at)? = crossing?.target { at } else { nil }
        // A tab of a group carried out of it, to the loose rows or into
        // another group, where a ghost shows its place: it gives its room
        // in its own group up, as a loose row does among the loose.
        let leaving: Tab.ID? = switch crossing?.target {
        case .loose?, .member?: crossing?.tab
        default: nil
        }
        var plan = ColumnPlan()
        var y: CGFloat = 0
        // The room a ghost opened in a group above the loose rows takes,
        // which a loose row carried into it isn't moved by (below).
        var opened: CGFloat = 0
        // A gap after each unit that takes room: not after a carried row's,
        // which takes none (below).
        var laid = false
        func add(_ id: AnyHashable, _ kind: ColumnPlan.Unit.Kind, _ height: CGFloat) {
            if laid { y += SideBar.gap }
            laid = true
            plan.units.append(ColumnPlan.Unit(id: id, kind: kind, y: y, height: height))
            y += height
        }
        if prefs.usesTabGroups {
            let heading = icons ? GroupHeading.compactHeight : GroupHeading.height
            // A group inside a folded one isn't drawn (shownTabGroups); the
            // folded one shows the tab in front if it is anywhere inside it.
            for group in browser.shownTabGroups {
                let members = browser.visibleTabs(in: group)
                let ghost = crossing?.target == .group(group.id) ? crossingTab : nil
                // A tab carried in from elsewhere: the room its ghost takes
                // (groupRows). One of its own takes the room it leaves.
                let coming: Tab? = if case .member(group.id, _)? = crossing?.target, let carried = crossingTab,
                                      !members.contains(where: { $0.id == carried.id }) { carried } else { nil }
                let places = steps(members)
                let staying = zip(members, places).filter { $0.0.id != leaving || isOwnMember(crossing, of: group.id) }.map(\.1)
                let lines = staying + (ghost != nil ? [rowHeight + SideBar.gap] : [])
                    + (coming.map { [ghostHeight($0) + SideBar.gap] } ?? [])
                opened += coming.map { ghostHeight($0) + (staying.isEmpty && ghost == nil ? 0 : SideBar.gap) } ?? 0
                // Its heading, the gap under it and its rows, each a gap
                // apart: an empty stack of rows still has the gap before it.
                add(group.id, .group(group, members: members, steps: places, ghost: ghost),
                    heading + SideBar.gap + max(0, lines.reduce(0, +) - SideBar.gap)
                        + washFoot(group, rows: !members.isEmpty || ghost != nil))
            }
        }
        // Under the groups: Clear keeps them, as it keeps the pins, so
        // everything above the line is what stays.
        if showsLine(kept: keptCount, listed: browser.listedPins.count, loose: loose.filter { !$0.isBlank }.count) {
            add("keep", .keep, KeepLine.height)
        }
        // Above the loose tabs, where a new one goes with New tab position
        // on Top (Browser.placeForNew): under the groups and the line.
        if newTabOnTop { add("new-tab", .newTab, rowHeight) }
        plan.steps = steps(loose)
        plan.loose = loose
        plan.looseTop = laid ? y + SideBar.gap : 0
        // The place opened is counted among the other rows (Carried.slot):
        // for a row of these carried down past its own, that is one row
        // further on in `loose`, which still holds it. Put before the row
        // at that place, the ghost stood a row short of where the tab
        // landed, and the row it passed made way only at the next.
        let carriedAt = crossing.flatMap { crossing in loose.firstIndex { $0.id == crossing.tab } }
        let ghost = ghostPlace.map { at in carriedAt.map { at >= $0 ? at + 1 : at } ?? at }
        for (index, tab) in loose.enumerated() {
            if ghost == index, let carried = crossingTab { add("ghost", .ghost(carried), ghostHeight(carried)) }
            // Under each tab's row key, not its id: another space's tabs
            // come into these same rows (see Browser.rowKey).
            let key = browser.rowKey(tab)
            let row = ColumnPlan.Unit.Kind.row(LooseRow(id: key, index: index, tab: tab))
            // A row carried among these rows gives its own place up to the
            // one it opened: drawn at the hand, it takes no room where it
            // was, nor the gap under it, and no tab has to move for it until
            // it is let go. With the gap kept, every row under it stood two
            // points lower while it was held, and stepped back when let go.
            // It keeps the place it was picked up from, which Carried draws
            // it off by the hand's travel: given the place it would have
            // among the others, that place moved with a ghost opened above
            // it, and the row, held, jumped a row from the hand and drifted
            // back on the column's spring.
            // Into a group, its ghost there, the same, at the place it was
            // picked up from, not moved down by the ghost's room: moved,
            // it jumped a row up from the hand as it came into the group,
            // and drifted back on the column's spring.
            let entering = if case .member? = crossing?.target { true } else { false }
            if carriedAt == index && (ghost != nil || entering) {
                let picked = plan.looseTop - opened + Carried.leading(of: index, in: plan.steps)
                plan.units.append(ColumnPlan.Unit(id: key, kind: row, y: picked, height: 0))
            } else {
                add(key, row, plan.steps[index] - SideBar.gap)
            }
        }
        if let ghost, ghost >= loose.count, let carried = crossingTab { add("ghost", .ghost(carried), ghostHeight(carried)) }
        plan.total = y
        return plan
    }

    /// `crossing` shows its tab's place among its own group's (showPlace).
    private func isOwnMember(_ crossing: PinDrop.Crossing?, of group: UUID) -> Bool {
        guard case .member(group, _)? = crossing?.target else { return false }
        return true
    }

    /// Where the tab in front (the first page of its pair) is among the
    /// groups and loose rows, in the plan's space: nil when it is a pin,
    /// or in a folded group that hides it.
    private func activeRect(_ plan: ColumnPlan) -> CGRect? {
        guard let id = browser.activeSplit?.left ?? browser.activeID else { return nil }
        let heading = icons ? GroupHeading.compactHeight : GroupHeading.height
        for unit in plan.units {
            switch unit.kind {
            case .row(let row) where row.tab.id == id:
                return CGRect(x: 0, y: unit.y, width: 1, height: unit.height)
            case .group(_, let members, let places, _):
                guard let at = members.firstIndex(where: { $0.id == id }) else { continue }
                let top = unit.y + heading + SideBar.gap + places.prefix(at).reduce(0, +)
                return CGRect(x: 0, y: top, width: 1, height: places[at] - SideBar.gap)
            default:
                continue
            }
        }
        return nil
    }

    /// The room a scrolled column draws its rows for: its own height, or
    /// a tall window's before it is measured.
    static func windowRoom(_ height: CGFloat) -> CGFloat {
        height.isFinite && height > 100 ? height : 1200
    }

    /// How far the scroll moves before the window drawn moves with it: a
    /// sixth of the room, a few rows made and a few let go each time.
    /// Half a room made a dozen at once, ~140 ms at 400 tabs.
    static func windowStep(_ room: CGFloat) -> CGFloat { room / CGFloat(stepsPerRoom) }
    private static let stepsPerRoom = 6

    /// The steps of the run that are drawn with the scroll's top in step
    /// `top`: the room and a step past it either way, and on the way there
    /// and back up to a room's worth of what was just scrolled past, so
    /// that turning round makes no row again. Only the edge the scroll
    /// comes to moves, a step ahead of it. A jump elsewhere starts anew.
    static func drawingWindow(at top: Int, previous: Range<Int>?) -> Range<Int> {
        // The top is rounded down, so the foot can be a step further on.
        let needed = (top - 1)..<(top + stepsPerRoom + 2)
        guard let previous, needed.lowerBound >= previous.lowerBound - 1,
              needed.upperBound <= previous.upperBound + 1 else { return needed }
        let most = needed.count + stepsPerRoom
        if needed.lowerBound < previous.lowerBound {
            return needed.lowerBound..<min(previous.upperBound, needed.lowerBound + most)
        }
        if needed.upperBound > previous.upperBound {
            return max(previous.lowerBound, needed.upperBound - most)..<needed.upperBound
        }
        return previous
    }

    /// What of the run is drawn, down it: `band`'s steps, the scroll's as
    /// drawingWindow gives them, nil when it hasn't said where it is in
    /// these rows; and round `active`, the tab in front, a room either way,
    /// for the scroll to go to it with its neighbours already there. With
    /// neither, the run's top, where the scroll starts.
    static func drawnBands(_ band: Range<Int>?, active: (top: CGFloat, bottom: CGFloat)?, room: CGFloat) -> [(CGFloat, CGFloat)] {
        let step = windowStep(room)
        var bands: [(CGFloat, CGFloat)] = []
        if let band {
            bands.append((CGFloat(band.lowerBound) * step, CGFloat(band.upperBound) * step))
        } else if active == nil {
            bands.append((0, room + 2 * step))
        }
        if let active { bands.append((active.top - room, active.bottom + room)) }
        return bands
    }

    private var loose: some View {
        let plan = columnPlan()
        // Only what is in sight is made, and some way past it, each where
        // it lies down the whole run: every row of the space a live view,
        // each change checked and laid every one of them out again (at 400
        // tabs, picking one took ~170 ms and a space switch over a second;
        // perf-many-tabs). Placed by what their heights add up to, not by a
        // lazy stack's guess: that one's guessed height for rows not yet
        // made was three times too tall, and a tab gone to far down wasn't
        // scrolled to. The band in sight is the window's own (ColumnWindow):
        // as the scroll moves it on, only the window is drawn again, not the
        // column around it and every space's page of the map.
        let active = activeRect(plan)
        room.sign.places.row = active.map { FrontSign.Span(y: $0.minY, height: $0.height) }
        room.sign.places.newTab = newTabOnTop
            ? plan.units.first { if case .newTab = $0.kind { true } else { false } }.map { FrontSign.Span(y: $0.y, height: $0.height) }
            : newTabAtFoot ? FrontSign.Span(y: plan.total + SideBar.gap, height: rowHeight) : nil
        return ZStack(alignment: .top) {
            ColumnWindow(plan: plan, space: browser.spaceID, active: active, whole: fitsNow, room: room) { unit in
                if case .row(let row) = unit.kind {
                    // Placed by Carried, which holds it at the hand.
                    looseRow(row, steps: plan.steps, loose: plan.loose, place: unit.y)
                } else {
                    columnUnit(unit, plan: plan)
                        .alignmentGuide(.top) { _ in -unit.y }
                }
            }
            // Where the scroll goes for the tab in front (scroll): its rows
            // are not all made. Here, not in the window: drawn with the
            // column, it is where the new tab in front is when the column's
            // onChange scrolls to it. In the window, drawn after, the first
            // scroll went to the last space's tab and the column jumped a
            // frame later (space_switch).
            if let active {
                Color.clear
                    .frame(height: active.height)
                    .alignmentGuide(.top) { _ in -active.minY }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .id(SideBar.activeMark)
            }
        }
        .coordinateSpace(name: "rows")
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named("column")) }) { [frames] in
            frames.rows = $0
            if Store.testing { SideBar.drawnRows = $0 }
        }
    }

    /// Pinned lines out of sight (PinWindow): their room alone, as one,
    /// each line's place in it kept as a drawn row's is measured, for a pin
    /// let go among them. `steps`: each line's room with its gap, nothing
    /// for one folded away under a folder carried.
    private func pinLinesRoom(_ ids: [UUID], steps: [CGFloat]) -> some View {
        Color.clear
            .frame(height: max(0, steps.reduce(0, +) - SideBar.gap))
            .accessibilityHidden(true)
            .onGeometryChange(for: PinRoomPlace.self, of: { PinRoomPlace(frame: $0.frame(in: .named("listed")), ids: ids, steps: steps) }) { [pinLineFrames] place in
                var y = place.frame.minY
                for (id, step) in zip(place.ids, place.steps) {
                    let rect = CGRect(x: place.frame.minX, y: y, width: place.frame.width, height: max(0, step - SideBar.gap))
                    pinLineFrames.rects[id] = rect
                    if Store.testing { SideBar.drawnPinFrames[id] = rect }
                    y += step
                }
            }
    }

    /// Where a run of pinned lines out of sight lies, and which they are:
    /// the same room can hold other lines after a change.
    fileprivate struct PinRoomPlace: Equatable {
        let frame: CGRect
        let ids: [UUID]
        let steps: [CGFloat]
    }

    /// A line of the pinned rows or of a group made, or a run of them out
    /// of sight drawn as their room alone (PinWindow, groupRows).
    struct Piece: Identifiable {
        let lines: Range<Int>
        let made: Bool
        let id: AnyHashable
    }

    /// The lines of a run in pieces: those `bands` touch and `kept` made,
    /// each run of the rest one room. `top`: where the first line starts, in
    /// the bands' own space. No bands, and every line is made.
    static func pieces(ids: [UUID], steps: [CGFloat], top: CGFloat = 0, bands: [(CGFloat, CGFloat)]?, kept: [Int]) -> [Piece] {
        guard let bands else { return ids.indices.map { Piece(lines: $0..<$0 + 1, made: true, id: ids[$0]) } }
        let kept = Set(kept)
        var out: [Piece] = []
        var run: Int?
        func close(_ end: Int) {
            guard let start = run else { return }
            // Named for its first line: "room" apart from the line's own.
            out.append(Piece(lines: start..<end, made: false, id: "room \(ids[start])"))
            run = nil
        }
        var y = top
        for (index, step) in steps.enumerated() {
            if kept.contains(index) || bands.contains(where: { y + step >= $0.0 && y <= $0.1 }) {
                close(index)
                out.append(Piece(lines: index..<index + 1, made: true, id: ids[index]))
            } else if run == nil {
                run = index
            }
            y += step
        }
        close(ids.count)
        return out
    }

    /// Whether a group is tall enough for only what is in sight of it to be
    /// drawn: taller than the most the scroll's band draws (drawingWindow)
    /// and the tab in front's room either way put together. A shorter one
    /// the two can cover already, and making its rows as they come in sight
    /// would cost more than it saves.
    static func groupIsWindowed(height: CGFloat, room: CGFloat) -> Bool {
        height > CGFloat(2 * stepsPerRoom + 3) * windowStep(room) + 2 * room
    }

    /// A row of the column as the last pass over it drew it, left alone
    /// while the scroll only changes which rows are drawn, not how one
    /// already there is. A pass is one making of the column's window: the
    /// column making it anew draws every row again, as whatever they read
    /// may have changed, a row keeping its key across spaces among them.
    /// Equatable itself, not wrapped in SwiftUI's EquatableView, which loses
    /// its content's guide for the top.
    fileprivate struct Drawn<Content: View>: View, Equatable {
        /// None: drawn again each time.
        let pass: AnyObject?
        let id: AnyHashable
        /// A tall group's (ColumnPlan.Unit.bands): its own rows change as
        /// they do.
        var bands: [(CGFloat, CGFloat)] = []
        @ViewBuilder let draw: () -> Content

        static func == (a: Self, b: Self) -> Bool {
            a.pass != nil && a.pass === b.pass && a.id == b.id && a.bands.elementsEqual(b.bands, by: ==)
        }

        var body: Content { draw() }
    }

    /// Which of the pinned rows are made, as ColumnWindow has the loose
    /// ones: all while the rows fit; scrolled, those in sight and some way
    /// past, around the tab in front (`front`) for the scroll to go to it
    /// with its neighbours there, and `kept` (a row or folder carried, a
    /// ghost's place) always. Each run of the rest is one room
    /// (pinLinesRoom). With Arc's pinned list brought in, a space can hold
    /// a thousand pinned rows, and every one made was laid out again on
    /// every change: picking a tab took a second, coming back to the space
    /// eighteen (#1190). A room for each line still took half a second.
    fileprivate struct PinWindow<Content: View>: View {
        let ids: [UUID]
        /// Each line's room with the gap under it, in order.
        let steps: [CGFloat]
        let front: Int?
        let kept: [Int]
        let space: UUID
        let whole: Bool
        let room: Room
        @ViewBuilder let content: (_ pieces: [Piece]) -> Content
        @State private var band: (space: UUID, at: Range<Int>)?

        private func pieces() -> [Piece] {
            guard !whole else { return SideBar.pieces(ids: ids, steps: steps, bands: nil, kept: kept) }
            // Where the scroll is, measured from the rows' top. A space
            // just come in is scrolled to its tab in front, so only that
            // one's neighbours until the scroll says (ColumnWindow); with
            // its tab in front elsewhere, it comes in at the top.
            let at = front.map { steps.prefix($0).reduce(0, +) }
            let bands = SideBar.drawnBands(band.flatMap { $0.space == space ? $0.at : nil },
                                           active: front.flatMap { front in at.map { ($0, $0 + steps[front]) } },
                                           room: SideBar.windowRoom(room.height))
            return SideBar.pieces(ids: ids, steps: steps, bands: bands, kept: kept)
        }

        var body: some View {
            content(pieces())
                .onGeometryChange(for: CGFloat.self, of: { -$0.frame(in: .named("scroll")).minY }) { [room, space] top in
                    let now = Int((top / SideBar.windowStep(SideBar.windowRoom(room.height))).rounded(.down))
                    let was = band?.space == space ? band?.at : nil
                    let next = SideBar.drawingWindow(at: now, previous: was)
                    if next != was { band = (space, next) }
                }
        }
    }

    /// The groups and loose rows of the plan that are drawn, with the
    /// scroll's mark for the tab in front: all of them while the rows fit;
    /// scrolled, what is in sight and some way past it either side (band),
    /// and around the tab in front, for the scroll to go to it with its
    /// neighbours already there. The band is kept here, so that the scroll
    /// moving it on draws this again and nothing around it.
    fileprivate struct ColumnWindow<Unit: View>: View {
        let plan: ColumnPlan
        /// Whose rows these are: a band measured in another space's rows is
        /// none of this one's.
        let space: UUID
        let active: CGRect?
        let whole: Bool
        let room: Room
        @ViewBuilder let unit: (ColumnPlan.Unit) -> Unit
        @State private var band: (space: UUID, at: Range<Int>)?

        /// One for each time the column makes this window (Drawn).
        private final class Pass {}
        private let pass = Pass()

        private func shown() -> [ColumnPlan.Unit] {
            guard !whole else { return plan.units }
            let room = SideBar.windowRoom(room.height)
            // Where the scroll is in these rows. A space just come in is
            // scrolled to its tab in front: the band the last space's scroll
            // left drew rows of this one nobody sees (twice the rows made as
            // a space came in), so only that tab's neighbours until the scroll
            // says where it is.
            let bands = SideBar.drawnBands(band.flatMap { $0.space == space ? $0.at : nil },
                                           active: active.map { ($0.minY, $0.maxY) }, room: room)
            return plan.units.compactMap { unit in
                guard bands.contains(where: { unit.y + unit.height >= $0.0 && unit.y <= $0.1 }) else { return nil }
                guard case .group = unit.kind, SideBar.groupIsWindowed(height: unit.height, room: room) else { return unit }
                var tall = unit
                tall.bands = bands
                tall.pass = pass
                return tall
            }
        }

        var body: some View {
            let _ = Bench.count("window")
            let drawn = shown()
            if Store.testing {
                SideBar.window = ["band": CGFloat(band?.at.lowerBound ?? -1), "shown": CGFloat(drawn.count), "units": CGFloat(plan.units.count),
                                  "total": plan.total, "active": active?.minY ?? -1]
                SideBar.planned = plan.units.map { ($0.id, $0.y, $0.height) }
            }
            return ZStack(alignment: .top) {
                Color.clear.frame(height: plan.total)
                ForEach(drawn) { one in Drawn(pass: pass, id: one.id, bands: one.bands) { unit(one) } }
            }
            // How far down the run the scroll is: the band of it drawn, told
            // only as it moves a step on (windowStep).
            .onGeometryChange(for: CGFloat.self, of: { -$0.frame(in: .named("scroll")).minY }) { [room, space] top in
                let now = Int((top / SideBar.windowStep(SideBar.windowRoom(room.height))).rounded(.down))
                let was = band?.space == space ? band?.at : nil
                let next = SideBar.drawingWindow(at: now, previous: was)
                if next != was { band = (space, next) }
            }
        }
    }

    /// Where each group's heading and tabs and each loose tab lie, in the
    /// rows' space, for a tab let go over them: from the plan, as they are
    /// placed, rather than read from every row as it is laid out (each
    /// reader made again with every scroll). Rows not drawn are where they
    /// would be.
    private func dropFrames() -> (groups: [UUID: GroupDropFrame], loose: [UUID: CGRect]) {
        let plan = columnPlan(rest: true)
        let width = frames.rows.width
        let heading = icons ? GroupHeading.compactHeight : GroupHeading.height
        var groups: [UUID: GroupDropFrame] = [:]
        var loose: [UUID: CGRect] = [:]
        for unit in plan.units {
            switch unit.kind {
            case .group(let group, let members, let places, _):
                groups[group.id] = GroupDropFrame(group: group.id, rect: CGRect(x: 0, y: unit.y, width: width, height: heading))
                var y = unit.y + heading + SideBar.gap
                for (member, place) in zip(members, places) {
                    groups[member.id] = GroupDropFrame(group: group.id, tab: member.id,
                                                       rect: CGRect(x: 0, y: y, width: width, height: place - SideBar.gap))
                    y += place
                }
            case .row(let row):
                loose[row.tab.id] = CGRect(x: 0, y: unit.y, width: width, height: unit.height)
            default:
                continue
            }
        }
        return (groups, loose)
    }

    /// Where a tab's row, or its line of a pair's, rests on the screen
    /// (Carried.home): nil where the scroll has it out of sight.
    private func home(_ tab: Tab) -> CGRect? {
        let key = browser.split(for: tab)?.left ?? tab.id
        guard let row = rowRect(key, in: dropFrames()),
              let rect = browser.standing(key, at: row, stacked: true).first(where: { $0.id == tab.id })?.rect,
              frames.room.minY <= rect.midY, rect.midY <= frames.room.maxY else { return nil }
        return browser.onScreen(rect.offsetBy(dx: frames.origin.x, dy: frames.origin.y))
    }

    /// A drawn row, or a group's heading, in the column's space: as wide as
    /// it is drawn, where dropFrames has them all as wide as the rows.
    private func rowRect(_ id: UUID, in drawn: (groups: [UUID: GroupDropFrame], loose: [UUID: CGRect])) -> CGRect? {
        var lead: CGFloat = 0, trail: CGFloat = 0
        let member = drawn.groups[id]
        if let member, !icons, let group = browser.tabGroups.first(where: { $0.id == member.group }) {
            lead = Metrics.nestInset(browser.groupDepth(group.id)) + (member.tab == nil ? 0 : 14)
            trail = member.tab == nil ? 0 : groupRowInset(group)
        }
        guard let rect = member?.rect ?? drawn.loose[id] else { return nil }
        return CGRect(x: rect.minX + lead, y: rect.minY, width: rect.width - lead - trail, height: rect.height)
            .offsetBy(dx: frames.rows.minX, dy: frames.rows.minY)
    }

    /// Where a group carried by its heading goes, let go at `point` of the
    /// sidebar and not on a heading: by its height among the groups, whose
    /// rows are not all drawn (GroupTree.landing).
    private func groupPlace(_ group: UUID, at point: CGPoint) -> GroupPlace? {
        GroupTree.landing(of: group, at: point.y - frames.side.y - frames.rows.minY, spans: groupSpans, in: browser.tabGroups)
    }

    /// The group whose heading or tabs are level with `point` of the sidebar.
    private func groupLevel(_ point: CGPoint) -> UUID? {
        groupSpans.first { $0.run.contains(point.y - frames.side.y - frames.rows.minY) }?.group
    }

    /// What each group drawn takes down the rows, its heading and its tabs.
    private var groupSpans: [(group: UUID, run: ClosedRange<CGFloat>)] {
        columnPlan(rest: true).units.compactMap { unit in
            guard case .group(let group, _, _, _) = unit.kind else { return nil }
            return (group.id, unit.y...(unit.y + unit.height))
        }
    }

    /// Every tab, group and pin folder of the column in sight, and where in
    /// the sidebar: what a drag held over it opens (SpringOpen). Worked out
    /// as the hand moves over them, from the same places as a tab let go
    /// there, so no row has a drop of its own.
    private func springSpots() -> [(place: SpringPlace, rect: CGRect)] {
        var rows: [(place: SpringPlace, rect: CGRect)] = []
        func add(_ id: Tab.ID, _ rect: CGRect) {
            rows += browser.standing(id, at: rect, stacked: true).map { (.tab($0.id), $0.rect) }
        }
        let drawn = dropFrames()
        for id in drawn.loose.keys { if let rect = rowRect(id, in: drawn) { add(id, rect) } }
        for (id, member) in drawn.groups {
            guard let rect = rowRect(id, in: drawn) else { continue }
            if member.tab == nil { rows.append((.group(id), rect)) } else { add(id, rect) }
        }
        if let listed = frames.listed, layout.showsPinRows {
            let at = { (rect: CGRect) in rect.offsetBy(dx: listed.minX, dy: listed.minY) }
            if browser.showsPinFolderRows {
                for (line, rect) in measuredPinLines().lines {
                    switch line {
                    case .folder(let folder, _): rows.append((.pinFolder(folder.id), at(rect)))
                    case .pin(let id, _): add(id, at(rect))
                    case .item: break
                    }
                }
            } else {
                let pins = browser.listedPins.filter { browser.standsInRow($0) }
                var y: CGFloat = 0
                for (pin, step) in zip(pins, steps(pins)) {
                    add(pin.id, at(CGRect(x: 0, y: y, width: listed.width, height: step - SideBar.gap)))
                    y += step
                }
            }
        }
        // What is scrolled out from between the squares and the foot is not
        // under the hand there.
        rows = rows.compactMap { row in
            let shown = row.rect.intersection(frames.room)
            return shown.isEmpty ? nil : (row.place, shown)
        }
        let grid = frames.grid?.origin ?? .zero
        let squares = zip(pinnedTabs, pinCells(pinnedTabs.count)).map { tab, cell in
            (place: SpringPlace.tab(tab.id), rect: cell.offsetBy(dx: grid.x, dy: grid.y))
        }
        return (squares + rows).map { ($0.place, $0.rect.offsetBy(dx: frames.side.x, dy: frames.side.y)) }
    }

    /// Just after a space came into the scroll (room.arrived), a change of
    /// the room or of the rows' height scrolls to its tab in front again.
    private func settleArrival(_ proxy: ScrollViewProxy) {
        guard let at = room.arrived, Date().timeIntervalSince(at) < 0.6,
              let id = browser.activeSplit?.left ?? browser.activeID else { return }
        arrive(proxy, at: id)
    }

    /// Where a space's rows stand as it comes in, as the map drew them
    /// (centred): its tab in front in the middle, or their top under a
    /// square, which is over the scroll and not in it.
    private func arrive(_ proxy: ScrollViewProxy, at id: Tab.ID) {
        if browser.squarePins.contains(where: { $0.id == id }) {
            room.sign.sent()
            proxy.scrollTo(SideBar.topMark, anchor: .top)
        } else {
            scroll(proxy, to: id, anchor: .center)
        }
    }

    /// The scroll's mark for the top of its rows (see arrive).
    static let topMark = "column-top-mark"
    /// The scroll's mark for the tab in front (see loose).
    static let activeMark = "column-active-mark"

    @ViewBuilder
    private func columnUnit(_ unit: ColumnPlan.Unit, plan: ColumnPlan) -> some View {
        switch unit.kind {
        case .group(let group, let members, let places, let ghost):
            groupBlock(group, members: members, places: places, ghost: ghost, unit: unit)
        case .keep:
            KeepLine(clears: !plan.steps.isEmpty) { browser.clearTabs() }
        case .newTab:
            newTabButton
        case .ghost(let carried):
            // A pair's ghost as tall as the pair: drawn a row tall, it left
            // a row's empty room under it.
            RowGhost(tab: carried, height: unit.height, size: prefs.sideTitle)
        case .row(let row):
            looseRow(row, steps: plan.steps, loose: plan.loose, place: unit.y)
        }
    }

    /// A group of the column: its heading and its tabs, on its wash. A
    /// group inside another is set in as a folder inside a folder is
    /// (Metrics.nestInset): its heading under the outer group's tabs. With
    /// icons only there is no room to set it in: each group is its own
    /// bracket, one after another.
    private func groupBlock(_ group: TabGroup, members: [Tab], places: [CGFloat], ghost: Tab?,
                            unit: ColumnPlan.Unit) -> some View {
        VStack(spacing: SideBar.gap) {
            // Its drop frame worked out from the plan (dropFrames), not read.
            GroupHeading(browser: browser, group: group, compact: icons)
            groupRows(group, members: members, places: places, ghost: ghost, unit: unit)
        }
        .padding(.bottom, washFoot(group, rows: !members.isEmpty || ghost != nil))
        .background(alignment: .top) {
            groupWash(group.colour)
                .frame(height: members.isEmpty && ghost == nil
                       ? (icons ? GroupHeading.compactHeight : GroupHeading.height) : nil)
        }
        // A group carried by its heading: the line where it would land,
        // over this block or under all it holds (GroupLanding).
        .overlay { GroupLandingLine(group: group.id) }
        .padding(.leading, icons ? 0 : Metrics.nestInset(browser.groupDepth(group.id)))
    }

    private func looseRow(_ row: LooseRow, steps looseSteps: [CGFloat], loose: [Tab], place: CGFloat) -> some View {
        let index = row.index, tab = row.tab
        // Over its own rows, or a group's, this row's place is shown by a
        // ghost (see columnPlan): it is not faded as a tab crossing the
        // pins is.
        let ghosted = crossing?.tab == tab.id && amongRows
        return rowItem(tab, tabs: browser.tabs, splits: browser.splits,
                       activeID: browser.markedID, interactive: true,
                       close: { browser.closeTab(tab) })
            // Another tab held lying across this one: the split
            // letting go would make.
            .overlay { if prefs.splitView { JoinHint(browser: browser, tab: tab, marked: !icons) } }
            // Positions here are among the loose rows; the pinned block
            // sits in front of them in the real list.
            .modifier(Carried(index: index, steps: looseSteps, vertical: true,
                              space: "rows", onDropTab: { source, point in drop(source, at: point) },
                              groupDestination: { source, point in destination(source, at: point) },
                              outside: { lifted in browser.dragOut(tab, at: TabDrag.shared.pointer(in: browser), tearing: lifted) }, browser: browser, tab: tab,
                              cross: { cross(tab, $0, from: .rows) },
                              land: { land(tab, $0) }, faded: !ghosted && crossing?.tab == tab.id,
                              showPlace: { showPlace(tab, $0, among: index) },
                              row: prefs.splitView ? loose : nil, place: place, home: home) {
                if prefs.usesTabGroups {
                    browser.move(tab, within: nil, to: $0)
                } else {
                    browser.moveDisplayedTab(tab, to: $0 + browser.pinnedCount)
                }
            })
    }

    /// The place a carried row would take among the rows, shown by a ghost
    /// where it would land (columnPlan): the tabs themselves are not moved
    /// until the hand lets go (Carried), so a drag costs the window nothing
    /// a step.
    private func showPlace(_ tab: Tab, _ at: Int, among index: Int, in group: UUID? = nil, listed: Bool = false) {
        let place: PinDrop.Target = listed ? .listed(at) : group.map { .member($0, at) } ?? .loose(at)
        let now: PinDrop.Crossing? = at == index ? nil : PinDrop.Crossing(tab: tab.id, target: place)
        guard now != crossing else { return }
        withAnimation(Motion.settle) { crossing = now }
    }

    private func destination(_ tab: Tab, at point: CGPoint) -> GroupDropTarget? {
        guard prefs.usesTabGroups, tab.pin == nil else { return nil }
        return GroupDropFrames.resolve(point, frames: dropFrames().groups, groups: browser.tabGroups,
                                       excluding: tab.id, vertical: true)
    }

    private func drop(_ tab: Tab, at point: CGPoint) {
        if let target = destination(tab, at: point) {
            browser.move(tab, toGroup: target)
        } else if let out = leaving(tab, at: point) {
            browser.move(tab, outOfGroupBefore: out.before)
        }
    }

    private func leaving(_ tab: Tab, at point: CGPoint) -> LooseDrop? {
        guard prefs.usesTabGroups, tab.pin == nil else { return nil }
        let drawn = dropFrames()
        return GroupDropFrames.leaving(point, frames: drawn.groups, loose: drawn.loose,
                                       groups: browser.tabGroups, source: tab.id, vertical: true)
    }

    /// Where the scroll goes for `id`: the tab in front's mark among the
    /// groups and loose rows, which are made only in sight (loose); a
    /// pinned row under its own id.
    private func scroll(_ proxy: ScrollViewProxy, to id: Tab.ID, anchor: UnitPoint? = nil) {
        room.sign.sent()
        if id == browser.activeSplit?.left ?? browser.activeID, activeRect(columnPlan()) != nil {
            proxy.scrollTo(SideBar.activeMark, anchor: anchor)
        } else {
            proxy.scrollTo(id, anchor: anchor)
        }
    }

    /// The tab in front in sight once every row has glided to another
    /// height (Motion.glide takes about half a second to settle): asked for
    /// while they move, the scroll goes by where they are just then.
    private func scrollOnceStill(_ proxy: ScrollViewProxy) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            guard let id = browser.activeSplit?.left ?? browser.activeID else { return }
            withAnimation(Store.testing ? nil : Motion.glide) { scroll(proxy, to: id) }
        }
    }

    @ViewBuilder
    private func groupWash(_ colour: Int?) -> some View {
        if let colour, let opacity = Spaces.wash(colour, dark: colourScheme == .dark) {
            RoundedRectangle(cornerRadius: icons ? 6 : 9, style: .continuous)
                .fill(Spaces.colours[colour].opacity(opacity))
                .allowsHitTesting(false)
        }
    }

    /// `places`: the members' steps. Of a group several screens tall only
    /// what is in sight is made (unit.bands), as of the loose rows; each
    /// run of the rest is its room alone, so the heading, the wash and every
    /// row are where they were. Indices and steps stay the whole group's.
    private func groupRows(_ group: TabGroup, members: [Tab], places memberSteps: [CGFloat], ghost: Tab?,
                           unit: ColumnPlan.Unit) -> some View {
        let inset = groupRowInset(group)
        // One of its tabs carried along it: the place it would land shown
        // as a loose row's is (columnPlan), counted among the others, so
        // past its own place one further on here, where it still stands.
        // It keeps no room of its own, nor the gap under it (RowStack).
        // A tab of another group, or none, carried over it: the place it
        // would land among these, as the place a pin opens among the
        // loose rows.
        let carriedAt = crossing.flatMap { crossing in members.firstIndex { $0.id == crossing.tab } }
        let place: Int? = if case .member(group.id, let at)? = crossing?.target {
            carriedAt.map { at >= $0 ? at + 1 : at } ?? at
        } else {
            nil
        }
        let carried = place == nil ? nil : crossingTab
        // Its own place given up, the ghost elsewhere: carried out of it.
        let gone: Bool = switch crossing?.target {
        case .loose?: carriedAt != nil
        case .member(let other, _)?: carriedAt != nil && other != group.id
        default: false
        }
        // Always made, wherever the scroll is: the row in the hand, or the
        // drag ends with it, and the one a ghost opens before.
        let kept = [carriedAt, place, frames.held.flatMap { held in members.firstIndex { $0.id == held } }].compactMap { $0 }
        let heading = icons ? GroupHeading.compactHeight : GroupHeading.height
        let pieces = SideBar.pieces(ids: members.map(\.id), steps: memberSteps, top: unit.y + heading + SideBar.gap,
                                    bands: unit.bands.isEmpty ? nil : unit.bands, kept: kept)
        return RowStack(spacing: SideBar.gap) {
            ForEach(pieces) { piece in
                if !piece.made {
                    Color.clear
                        .frame(height: max(0, memberSteps[piece.lines].reduce(0, +) - SideBar.gap))
                        .accessibilityHidden(true)
                } else {
                let index = piece.lines.lowerBound
                let tab = members[index]
                if place == index, let carried { memberGhost(carried, inset: inset) }
                Drawn(pass: unit.pass, id: tab.id) {
                rowItem(tab, tabs: browser.tabs, splits: browser.splits,
                        activeID: browser.markedID, interactive: true,
                        close: { browser.closeTab(tab) })
                    .padding(.leading, icons ? 0 : 14)
                    .padding(.trailing, inset)
                    // Drawn at the hand from the top of its place (Carried
                    // reads where that is), taking no room there.
                    .frame(height: (place != nil || gone) && carriedAt == index ? 0 : nil, alignment: .top)
                    .onGeometryChange(for: CGRect?.self, of: { Store.testing ? $0.frame(in: .named("rows")) : nil }) {
                        if let rect = $0 { SideBar.drawnMembers[tab.id] = rect }
                    }
                    .modifier(Carried(index: index, steps: memberSteps, vertical: true,
                                      space: "rows", onDropTab: { source, point in drop(source, at: point) },
                                      groupDestination: { source, point in destination(source, at: point) },
                                      outside: { lifted in browser.dragOut(tab, at: TabDrag.shared.pointer(in: browser), tearing: lifted) }, browser: browser, tab: tab,
                                      cross: { cross(tab, $0, from: .rows) },
                                      land: { land(tab, $0) }, faded: crossing?.tab == tab.id && !amongRows,
                                      showPlace: { showPlace(tab, $0, among: index, in: group.id) },
                                      holding: { [frames] in frames.held = $0 ? tab.id : nil },
                                      reportsGroup: false, staysIn: { along(group.id, $0) }, home: home) {
                        browser.move(tab, within: group.id, to: $0)
                    })
                }
                }
            }
            if let place, place >= members.count, let carried { memberGhost(carried, inset: inset) }
            // A pin carried over its heading goes in at the end.
            if let carried = ghost {
                RowGhost(tab: carried, height: rowHeight, size: prefs.sideTitle)
                    .padding(.leading, icons ? 0 : 14)
                    .padding(.trailing, inset)
            }
        }
        // With icons only, the group's tiles held by a thin bracket in the
        // margin, rather than set in under a name.
        .overlay(alignment: .leading) {
            if icons && !members.isEmpty { IconGroupBracket(folded: group.collapsed).offset(x: -6) }
        }
    }

    private func memberGhost(_ carried: Tab, inset: CGFloat) -> some View {
        RowGhost(tab: carried, height: ghostHeight(carried), size: prefs.sideTitle)
            .padding(.leading, icons ? 0 : 14)
            .padding(.trailing, inset)
    }

    /// The hand (in the rows' space) level with the group's own run, its
    /// heading and every tab of it: a tab of it carried there moves along
    /// it, its place shown, rather than being let go into a group or out.
    private func along(_ group: UUID, _ point: CGPoint) -> Bool {
        let run = dropFrames().groups.values.filter { $0.group == group }.reduce(CGRect.null) { $0.union($1.rect) }
        return !run.isNull && (run.minY...run.maxY).contains(point.y)
    }

    /// A group's tabs as the column draws them (columnPlan), by its id.
    private func drawnMembers(_ group: UUID) -> [Tab] {
        browser.tabGroups.first { $0.id == group }.map { browser.visibleTabs(in: $0) } ?? []
    }

    private func groupRowInset(_ group: TabGroup) -> CGFloat {
        !icons && Spaces.wash(group.colour, dark: colourScheme == .dark) != nil ? Self.groupInset : 0
    }

    /// Room under a coloured group's last tab, as at its trailing edge:
    /// without it, that tab picked out sat flush on the wash's foot (#1487).
    private func washFoot(_ group: TabGroup, rows: Bool) -> CGFloat {
        rows ? groupRowInset(group) : 0
    }

    // MARK: - carried between the pins and the tabs

    /// The block a carried tab's point is measured in.
    private enum From { case pins, listed, rows }

    /// The place open in the grid, while a tab is carried over it.
    private var ghostSquare: Int? {
        if case .squares(let at)? = crossing?.target { return at }
        return nil
    }

    /// The place shown is among the tabs' rows, a group's or the loose:
    /// a tab carried there is not faded as one over the pins is, its ghost
    /// showing where it would land wherever that is.
    private var amongRows: Bool {
        switch crossing?.target {
        case .loose?, .member?: return true
        default: return false
        }
    }

    /// The place shown is among `tab`'s own rows, by a ghost of its own
    /// (showPlace): a loose row's among the loose, a group's tab's among
    /// its group's. Carried moves it there when it is let go.
    private func ownPlace(_ tab: Tab) -> Bool {
        switch crossing?.target {
        case .loose?: return tab.pin == nil && (!prefs.usesTabGroups || browser.group(of: tab) == nil)
        case .member(let group, _)?: return tab.pin == nil && browser.group(of: tab) == group
        // A pinned row along the rows drawn flat (flatListed).
        case .listed?: return tab.pin != nil && tab.listed && !browser.showsPinFolderRows
        default: return false
        }
    }

    /// The place opened in the loose rows, while one of them is carried over
    /// them: where that row would land, its place taken by a ghost.
    private var ghostPlace: Int? {
        if case .loose(let at)? = crossing?.target { return at }
        return nil
    }

    /// How tall a ghost stands: as tall as a pair's row is.
    private func ghostHeight(_ tab: Tab) -> CGFloat {
        rowHeight * CGFloat(browser.split(for: tab)?.lines ?? 1)
    }

    /// The tab being carried across, while it is.
    private var crossingTab: Tab? {
        crossing.flatMap { crossing in browser.tabs.first { $0.id == crossing.tab } }
    }

    /// A square being carried out over the rows.
    private var carriedPin: Bool {
        guard let crossing, ghostSquare == nil else { return false }
        return browser.tabs.first { $0.id == crossing.tab }.map { $0.pin != nil && !($0.listed && layout.showsPinRows) } ?? false
    }

    private func columnPoint(_ point: CGPoint, from: From) -> CGPoint {
        let origin: CGPoint
        switch from {
        case .pins: origin = frames.grid?.origin ?? .zero
        case .listed: origin = frames.listed?.origin ?? .zero
        case .rows: origin = frames.rows.origin
        }
        return CGPoint(x: point.x + origin.x, y: point.y + origin.y)
    }

    /// Where `tab` would land with the hand at `point` (the column's
    /// space): nil over its own block, where it moves as it always did, or
    /// over one that won't take it — a pair, a private tab.
    private func target(for tab: Tab, at point: CGPoint) -> PinDrop.Target? {
        if let id = spaceTarget(for: tab, at: point) { return .space(id) }
        let squares = browser.squarePins.filter { $0.id != tab.id }
        let gridShown = !squares.isEmpty || ghostSquare != nil
        let rowsOn = layout.showsPinRows
        let listedShown = rowsOn && (!browser.listedPins.isEmpty || isListedGhost || browser.showsPinFolderRows)
        let zone = PinDrop.zone(point, width: width - 2 * inset,
                                gridBottom: gridShown ? frames.grid?.maxY : nil,
                                listed: listedShown ? frames.listed : (rowsOn ? firstRowBand : nil))
        switch zone {
        case .none:
            return nil
        case .squares:
            // A split, pinned or not, goes among the rows only.
            let takes = (tab.pin == nil ? browser.pinsByDrag(tab) : (rowsOn && tab.listed)) && browser.split(for: tab) == nil
            guard takes else { return nil }
            let origin = gridShown ? frames.grid?.origin ?? .zero : .zero
            let slot = PinDrop.gridSlot(CGPoint(x: point.x - origin.x, y: point.y - origin.y),
                                        cells: pinCells(squares.count + 1))
            return .squares(browser.pinSlot(tab, listed: false, proposed: slot))
        case .listed:
            let takes = tab.pin == nil ? browser.pinsByDrag(tab) : !tab.listed
            guard takes, let listed = frames.listed else { return nil }
            let rows = browser.listedPins.filter { $0.id != tab.id }
            let ghost: (Int, CGFloat)? = if case .listed(let at)? = crossing?.target { (at, rowHeight) } else { nil }
            let slot = PinDrop.rowSlot(y: point.y - listed.minY, heights: rows.map { _ in rowHeight },
                                       gap: SideBar.gap, ghost: ghost)
            return .listed(browser.pinSlot(tab, listed: true, proposed: slot))
        case .loose:
            let inRows = CGPoint(x: point.x - frames.rows.minX, y: point.y - frames.rows.minY)
            if tab.pin == nil {
                // A tab over a group not its own goes in where a ghost
                // shows; a group's tab out over the loose rows, among them
                // where a ghost shows, as a pin's does. Along its own rows,
                // its own ghost (showPlace).
                guard prefs.usesTabGroups else { return nil }
                let own = browser.group(of: tab)
                if let into = destination(tab, at: inRows) {
                    guard into.group != own else { return nil }
                    let members = drawnMembers(into.group)
                    let at = into.member.flatMap { id in members.firstIndex { $0.id == id } }
                        .map { into.after ? $0 + 1 : $0 } ?? members.count
                    return .member(into.group, at)
                }
                guard let own, !along(own, inRows) else { return nil }
            } else if prefs.usesTabGroups, let id = dropFrames().groups.values.first(where: { $0.rect.contains(inRows) })?.group {
                return .group(id)
            }
            let loose = looseTabs
            guard !loose.isEmpty else { return .loose(0) }
            // A tab, measured where the rows lie at rest (columnPlan's
            // `rest`); a pin, where they are drawn, its ghost among them.
            let top = frames.rows.minY + columnPlan(rest: tab.pin == nil).looseTop
            let ghost: (Int, CGFloat)? = if tab.pin == nil { nil }
                else if case .loose(let at)? = crossing?.target { (at, rowHeight) } else { nil }
            let heights = loose.map { rowHeight * CGFloat(browser.split(for: $0)?.lines ?? 1) }
            return .loose(PinDrop.rowSlot(y: point.y - top, heights: heights, gap: SideBar.gap, ghost: ghost))
        }
    }

    /// Another space's button at the foot, under the hand, for a tab Move
    /// to Space would take there (#684). Only the foot's buttons: up in
    /// the lights' row they are out of the column's reach.
    private func spaceTarget(for tab: Tab, at point: CGPoint) -> UUID? {
        guard let id = spaceButton(at: point), browser.takesToSpace(tab, id) else { return nil }
        return id
    }

    /// The space whose button at the foot is under `point` (the column's
    /// space), whatever is carried.
    private func spaceButton(at point: CGPoint) -> UUID? {
        guard doorsFoot, !stripUp, !frames.spaces.isEmpty else { return nil }
        let inWindow = CGPoint(x: point.x + frames.origin.x, y: point.y + frames.origin.y)
        return PinDrop.space(at: inWindow, buttons: frames.spaces)
    }

    /// The space whose button lights up for the tab, or the folder, held
    /// over it.
    private var spaceLit: UUID? {
        if case .space(let id)? = crossing?.target { return id }
        return folderSpace
    }

    /// With no pinned row yet, and no folder, their block is drawn at no
    /// height, and the zone took nothing for it: a tab carried there went
    /// among the tabs or the squares, never a row. The band between the
    /// squares and the tabs stands in for it: from the top of the rows down
    /// to the middle of the line over the tabs, when it is the first thing
    /// there, or a few points in otherwise (a group's heading, the first
    /// tab), so a tab nudged at the top of its rows stays one.
    private var firstRowBand: CGRect? {
        guard let listed = frames.listed else { return nil }
        let first = columnPlan().units.first
        let reach: CGFloat = if case .keep? = first?.kind {
            frames.rows.minY - listed.minY + (first?.y ?? 0) + KeepLine.height / 2
        } else {
            PinDrop.gridSlack
        }
        return CGRect(x: listed.minX, y: listed.minY, width: listed.width, height: max(reach, PinDrop.gridSlack))
    }

    private var isListedGhost: Bool {
        if case .listed? = crossing?.target { return true }
        return false
    }

    /// The hand moved: the block it is over shows where the tab would
    /// land, and says so once, by touch, as it starts to. True while it does.
    private func cross(_ tab: Tab, _ point: CGPoint, from: From) -> Bool {
        let at = columnPoint(point, from: from)
        let now = target(for: tab, at: at)
            .map { PinDrop.Crossing(tab: tab.id, target: $0) }
        // Coming into the rows from the squares or the tabs, with folders:
        // the place among them, as a row carried there has it.
        if from != .listed, browser.showsPinFolderRows {
            if case .listed? = now?.target {
                showFolderDrop(folderPlace(for: tab.id, y: at.y - (frames.listed?.minY ?? 0)))
            } else {
                showFolderDrop(nil)
            }
        }
        // Over its own rows a row shows the place it would take by a ghost
        // of its own (showPlace): not a crossing into another block, and
        // not one to clear here. A group's tab among its group's, the same.
        if now == nil, crossing?.tab == tab.id, ownPlace(tab) { return false }
        if now != crossing {
            if crossing == nil, now != nil {
                Touch.tap(.notch)
            }
            withAnimation(Motion.settle) { crossing = now }
        }
        return now != nil
    }

    /// Let go (nil: called off). Where it was shown it would land is where
    /// it lands; true when that was across the line.
    private func land(_ tab: Tab, _ point: CGPoint?) -> Bool {
        let shown = crossing?.tab == tab.id ? crossing?.target : nil
        // A row's place among its own rows, shown by a ghost: Carried moves
        // it there, as it did at each row passed, before anything else the
        // release does (a split, a group, another window).
        if shown != nil, ownPlace(tab) {
            withAnimation(Motion.settle) { crossing = nil }
            return false
        }
        guard point != nil, let shown else {
            if crossing != nil { withAnimation(Motion.settle) { crossing = nil } }
            if folderDrop != nil, crossing == nil { showFolderDrop(nil) }
            return false
        }
        withAnimation(Motion.settle) {
            crossing = nil
            switch shown {
            case .squares(let at): browser.pinDropped(tab, listed: false, at: at)
            case .listed(let at):
                if browser.pinDropped(tab, listed: true, at: at), browser.showsPinFolderRows {
                    if let place = folderDrop { browser.movePin(tab, to: place) } else { browser.arrangePinFolders() }
                }
            case .loose(let at):
                if tab.pin == nil {
                    // Out of its group, where the ghost stood.
                    let loose = looseTabs
                    browser.move(tab, outOfGroupBefore: loose.indices.contains(at) ? loose[at].id : nil)
                } else {
                    browser.unpinDropped(tab, at: at)
                }
            case .group(let id): browser.unpinDropped(tab, at: 0, group: id)
            case .space(let id): browser.drop(tab, onSpace: id)
            case .member(let group, let at):
                // Into another group, where the ghost stood there.
                let members = drawnMembers(group)
                browser.move(tab, toGroup: members.indices.contains(at)
                    ? GroupDropTarget(group: group, member: members[at].id)
                    : GroupDropTarget(group: group, member: members.last?.id, after: !members.isEmpty))
            }
        }
        // The mark among the pinned rows goes with the drop it showed: a tab
        // let go there from the tabs left it standing until the next carry
        // moved it (#1245).
        showFolderDrop(nil)
        return true
    }

    /// The pinned rows, the loose tabs and the row that makes another,
    /// which scroll as one.
    private var rows: some View {
        VStack(alignment: .leading, spacing: 0) {
            listed
            loose
            if newTabAtFoot { newTab }
        }
    }

    /// The foot's door and its margin beneath; with icons only, its doors
    /// one above the other.
    private var footHeight: CGFloat {
        if !doorsFoot || stripUp { return 10 }
        return icons ? stackedDoors : SideBar.footBox
    }
    /// Between what plays in another tab and the foot's doors.
    private static let playerGap: CGFloat = 4
    /// The agents' cards at the column's foot (AgentStatus), each with the
    /// gap above the next.
    private var agentCards: CGFloat {
        AgentStatus.cardsHeight(in: browser, row: rowHeight, gap: SideBar.playerGap)
    }
    /// "Update ready" is showing at the foot (UpdateNotice); not in the
    /// column of icons, where there is no room for its words.
    private var updateHere: Bool { !icons && UpdateNotice.shown(updater, prefs) != nil }
    /// The browser to go back to, on the card after a week with Lun; that
    /// waits for the column to have words too.
    private var weekHere: DefaultForAWeek.Handler? { icons ? nil : week.shown(in: browser) }
    /// What either of the two takes at the foot, with the gap under it.
    private var noticeRoom: CGFloat {
        updateHere ? rowHeight + SideBar.playerGap : weekHere != nil ? weekHeight + SideBar.playerGap : 0
    }
    /// An agent's card is showing in this window (AgentControl): for as
    /// long as it is connected, quiet while it is idle.
    private var agentHere: Bool { !agents.shown(in: browser).isEmpty }
    /// What the line about the last launches takes (LaunchNotice).
    private var launchRoom: CGFloat { launches.shown == nil ? 0 : launchHeight + SideBar.playerGap }
    /// An agent done here (AgentDoneStatus).
    private var agentDoneHere: Bool { !icons && AgentDoneStatus.shown(in: browser) }

    /// The row that makes another: under the last tab, or above the loose
    /// tabs with New tab position on Top, where the tab it makes goes
    /// (#2080). Hidden, it is in neither place.
    private var newTabOnTop: Bool { prefs.showsNewTabRow && prefs.newTabPlace == .top }
    private var newTabAtFoot: Bool { prefs.showsNewTabRow && prefs.newTabPlace != .top }

    /// Under the last tab, with its gap above it.
    private var newTab: some View {
        newTabButton.padding(.top, SideBar.gap)
    }

    /// The row that makes a tab. Out of sight while the tab in front is an
    /// empty one: that row is the new tab, and two rows one over the other
    /// both said "New Tab". Its room is kept, so nothing under the pointer
    /// moves when it goes and comes.
    private var newTabButton: some View { newTabButton(taken: browser.active?.isBlank == true) }

    private func newTabButton(taken: Bool) -> some View {
        Group {
            if icons {
                Quiet(icon: "plus", title: "", height: rowHeight, size: prefs.sideTitle, centred: true) { browser.launch() }
                    .shortcutHelp("New Tab", "file.newTab")
            } else {
                Quiet(icon: "plus", title: "New Tab", height: rowHeight, size: prefs.sideTitle, mark: prefs.sideMark) { browser.launch() }
                    .shortcutHelp("New Tab", "file.newTab")
            }
        }
        .opacity(taken ? 0 : 1)
        .allowsHitTesting(!taken)
        .accessibilityHidden(taken)
        // The column's menu on a right-click, as round it.
        .overlay { RightClick(menu: columnMenu) }
        // Where it is drawn, for the bench (`columnscroll`). Test runs only.
        .background {
            if Store.testing {
                Color.clear
                    .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { SideBar.newTabRow = $0 }
                    .onDisappear { SideBar.newTabRow = nil }
            }
        }
    }

    /// The doors from one end of the column to the other, the top fading
    /// as the foot rises, and back: down once they no longer fit, up once
    /// they do again — with the edge held, a little past that.
    private func settleDoors() {
        guard !icons else { return }
        guard prefs.doorsUp, layout.sidebar else { drawnUp = nil; return }
        let up: Bool
        let kept = SideFoot.keptWidth(layout, spaces: SpaceButtons.count(prefs, browser.everySpace))
        if doorsTop || live == nil {
            up = doorsUp
        } else {
            up = beyondHelm >= kept + SideBar.doorsSlack
        }
        guard up != doorsTop else { return }
        // No withAnimation: each end moves on its own (doorsIn, doorsOut,
        // footIn, EndInset). Animated as a whole, every row was laid out
        // again at each frame of it, and the edge held lagged the pointer.
        drawnUp = up
    }

    /// One small door at the bottom: the settings.
    private var foot: some View {
        SideFoot(browser: browser, prefs: prefs, fetches: browser.fetches, vertical: icons, live: doorsFoot, width: width)
            .environment(\.spaceDrop, SpaceDrop(frames: frames, lit: spaceLit))
            // One above the other, as tall as it is drawn: the pinned
            // extensions among them aren't counted (stackedDoors).
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if icons { stackedFoot = $0 } }
    }

}

/// The row at the bottom of the column. Never wider than the column: wider,
/// the column took its width, and centred in its own frame it slid half the
/// overflow off each side (#535). Up in the lights' row, or at the foot
/// where the top row has no room for them, the space's door, the puzzle,
/// bookmarks and downloads stay put; the pinned extensions that don't fit
/// give way, from the last, and are still in the puzzle's list.
struct SideFoot: View {
    @ObservedObject var browser: Browser
    /// Where this window has its tabs (#502).
    private var layout: TabLayout { browser.layout }
    @ObservedObject var prefs: Preferences
    @ObservedObject var fetches: Fetches
    /// The column of icons: one above the other, centred, the pinned
    /// extensions too, above the puzzle (#1045).
    var vertical = false
    /// Up in the lights' row, right of back, forward and reload, laid out
    /// to its far end: `width` is then what that row has left.
    var up = false
    /// Whether this row is the one drawn; the other is kept, hidden, and must
    /// not take the downloads list's card for itself (see FetchDoor.live).
    var live = true
    /// The column's width, as it is drawn; up, the room right of the helm.
    let width: CGFloat

    var body: some View {
        if vertical {
            VStack(spacing: 2) {
                // An agent connected in this window: a click on it is Stop.
                AgentStatus(browser: browser, style: .icon)
                AgentDoneStatus(browser: browser, style: .icon)
                if !layout.toolbar { ExtensionSlot(browser: browser, edge: outward, puzzle: !prefs.hidesExtensionsDoor, live: live, vertical: true) }
                SpaceButtons(browser: browser, vertical: true)
                if browser.isPrivate { PrivateMark() } else if prefs.usesSpaces && !prefs.showsSpaceButtons { SpaceDot(browser: browser) }
                // Under the spaces, over the profile: the corner the row has
                // it in. As there, it stands for the downloads and the
                // bookmarks too, which had a button each here.
                LibraryDoor(browser: browser, fetches: layout.footDownloads ? fetches : nil, arrowEdge: outward, live: live)
                    .modifier(BookmarkHang(browser: browser, edge: outward))
                    .modifier(LibraryHang(browser: browser, edge: outward))
                if prefs.showsProfileDoor { ProfileBadge(browser: browser) }
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 8)
        } else if up {
            // The foot's order: the space first, the puzzle at the far end.
            // The space's name, after a switch, goes to the foot of the page
            // instead (Browser.switchSpace): beside the dot it would lie
            // over the helm.
            HStack(spacing: 2) {
                if prefs.showsProfileDoor { ProfileBadge(browser: browser) }
                if browser.isPrivate { PrivateMark() } else if prefs.usesSpaces && !prefs.showsSpaceButtons { SpaceDot(browser: browser, names: false) }
                if layout.footDownloads { FetchDoor(browser: browser, fetches: fetches, arrowEdge: .bottom, live: live) }
                if !prefs.hidesBookmarksDoor { BookmarkDoor(browser: browser, arrowEdge: .bottom) }
                LibraryDoor(browser: browser)
                SpaceButtons(browser: browser)
                if !layout.toolbar { ExtensionSlot(browser: browser, edge: .bottom, room: room, puzzle: !prefs.hidesExtensionsDoor, live: live) }
            }
        } else {
            // Three parts, as Arc's foot and Zen's: the Library at one end,
            // which has the bookmarks and the downloads, the spaces in the
            // middle of the column, the + at the other end. The
            // two ends share what the middle leaves equally, so the middle
            // stays centred whatever each end holds. The extensions are by
            // the address or right of reload (SideBar.extensionsPlace).
            let row = SideFoot.row(layout, isPrivate: browser.isPrivate, extensions: extensionsHere, spaceButtons: buttonsShown)
            HStack(spacing: 0) {
                doors(row.lead)
                    .frame(maxWidth: .infinity, alignment: .leading)
                // Laid out first, as wide as it wants up to what leaves
                // each end the room of the longer: left to share the row
                // with the ends, it was offered a third of it, and a button
                // per space and the + squeezed in a column with room.
                doors(row.middle)
                    .frame(maxWidth: max(0, width - 2 * Metrics.sideInset - 2 * endsSpan))
                    .layoutPriority(1)
                doors(row.end)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            // The column's width and never more: wider, with a button per
            // space, the column took the row's width, and centred slid its
            // rows half the overflow off the left (idea 1010).
            .frame(width: max(0, width - 2 * Metrics.sideInset))
            .padding(.horizontal, Metrics.sideInset)
            .padding(.bottom, 10)
        }
    }

    /// The side of the foot the doors' lists open toward: out over the page.
    private var outward: Edge { prefs.sidePosition == .right ? .leading : .trailing }

    /// The extensions at the foot in a row: only where the top row has no
    /// room for them and no address to stand by (SideBar.extensionsPlace).
    private var extensionsHere: Bool {
        SideBar.extensionsPlace(layout, width: width, fullScreen: browser.fullScreen) == .foot
    }

    /// One of the foot's doors, in a row.
    enum Part: Hashable {
        case profile
        /// The Library (Library.swift).
        case library
        /// The private window's mark, the space's dot or a button per space.
        case privateMark, spaceDot, spaces
        case extensions
        /// The + (NewSpaceButton).
        case new
    }

    /// The row's three parts: the leading end, the middle, the trailing end.
    /// `spaceButtons` false: no room for a button per space (buttonsShown),
    /// the dot stands for them.
    @MainActor static func row(_ prefs: TabLayout, isPrivate: Bool, extensions: Bool, spaceButtons: Bool = true) -> (lead: [Part], middle: [Part], end: [Part]) {
        var lead: [Part] = [], middle: [Part] = [], end: [Part] = []
        let buttons = prefs.showsSpaceButtons && spaceButtons
        if prefs.showsProfileDoor { lead.append(.profile) }
        lead.append(.library)
        if isPrivate { middle.append(.privateMark) } else if prefs.usesSpaces && !buttons { middle.append(.spaceDot) }
        if buttons { middle.append(.spaces) }
        if extensions { end.append(.extensions) }
        end.append(.new)
        return (lead, middle, end)
    }

    private func doors(_ parts: [Part]) -> some View {
        HStack(spacing: 2) {
            ForEach(parts, id: \.self) { door($0) }
        }
    }

    @ViewBuilder
    private func door(_ part: Part) -> some View {
        switch part {
        case .profile: ProfileBadge(browser: browser)
        case .library:
            // Downloads above the page have a button of their own there.
            // What hangs off it stands over it, clear of the spaces beside it.
            LibraryDoor(browser: browser, fetches: layout.footDownloads ? fetches : nil, arrowEdge: .top, live: live)
                .modifier(BookmarkHang(browser: browser, edge: .top))
        case .privateMark: PrivateMark()
        case .spaceDot: SpaceDot(browser: browser)
        case .spaces: SpaceButtons(browser: browser, squeezes: true, plus: false)
        case .extensions: ExtensionSlot(browser: browser, edge: outward, room: room, puzzle: !prefs.hidesExtensionsDoor, live: live)
        case .new: NewSpaceButton(browser: browser)
        }
    }

    /// How many doors the foot has, stacked: what the rows stop short of.
    @MainActor static func doors(_ prefs: TabLayout, spaces: Int = 0) -> Int {
        var kept = spaces + 1  // a button per space (SpaceButtons), and the Library
        if prefs.footPuzzle { kept += 1 }  // the puzzle
        if prefs.usesSpaces && !prefs.showsSpaceButtons { kept += 1 }  // the dot
        if prefs.showsProfileDoor { kept += 1 }
        return kept
    }

    /// The doors that always show, and downloads, side by side: what the
    /// lights' row must have to take them (SideBar.doorsUp).
    @MainActor static func keptWidth(_ prefs: TabLayout, spaces: Int = 0) -> CGFloat {
        var kept = (prefs.footDownloads ? 1 : 0) + spaces + 1  // downloads, a button per space and the Library
        if prefs.footPuzzle { kept += 1 }  // the puzzle
        if !prefs.hidesBookmarksDoor { kept += 1 }
        if prefs.usesSpaces && !prefs.showsSpaceButtons { kept += 1 }  // the dot
        if prefs.showsProfileDoor { kept += 1 }
        return CGFloat(kept) * (26 + 2) - 2
    }

    /// A button per space in the foot's row: asked for, and where they fit
    /// in its middle, squeezed to 20 each, with its two ends' doors either
    /// side. Narrower, as the column now goes down to Metrics.sideMin, the
    /// dot stands for them all, as with the buttons turned off: squeezed
    /// past that, they ran off both ends of the column.
    private var buttonsShown: Bool {
        guard prefs.showsSpaceButtons else { return false }
        guard !vertical, !up else { return true }
        let spaces = SpaceButtons.count(prefs, browser.everySpace, plus: false)
        guard spaces > 0 else { return true }
        let row = SideFoot.row(layout, isPrivate: browser.isPrivate, extensions: extensionsHere)
        let middle = CGFloat(spaces) * (20 + 2) - 2 + (row.middle.contains(.privateMark) ? 26 + 2 : 0)
        // The middle is centred, so each end has half of what it leaves.
        return middle + 2 * endsSpan <= width - 2 * Metrics.sideInset
    }

    /// The longer of the row's two ends, as drawn: each end keeps this much
    /// either side of the middle, so the middle stays centred.
    private var endsSpan: CGFloat {
        let row = SideFoot.row(layout, isPrivate: browser.isPrivate, extensions: extensionsHere)
        func drawn(_ part: Part) -> Bool {
            switch part {
            case .extensions: return !prefs.hidesExtensionsDoor
            default: return true
            }
        }
        func span(_ count: Int) -> CGFloat { count == 0 ? 0 : CGFloat(count) * (26 + 2) - 2 }
        return max(span(row.lead.filter(drawn).count), span(row.end.filter(drawn).count))
    }

    /// How many pinned extensions fit beside the doors that stay. Every door
    /// is 26 points, with 2 between them.
    private var room: Int {
        let door: CGFloat = 26 + 2
        let buttons = buttonsShown
        var kept = buttons ? SpaceButtons.count(prefs, browser.everySpace, plus: up) : 0  // the spaces' buttons
        kept += 1  // the Library
        if !up { kept += 1 }  // the +
        if layout.footPuzzle { kept += 1 }  // the puzzle
        if up, !prefs.hidesBookmarksDoor { kept += 1 }
        if prefs.usesSpaces && !buttons { kept += 1 }  // the dot
        if prefs.showsProfileDoor { kept += 1 }
        // Up, downloads keep their place whether running or not.
        if up, layout.footDownloads { kept += 1 }
        let free = (up ? width : width - 2 * Metrics.sideInset) + 2 - CGFloat(kept) * door
        return max(0, Int((free / door).rounded(.down)))
    }
}

/// The pinned squares' grid, every cell laid out at once. A lazy grid makes
/// its cells only once the column is on screen, where the column's slide
/// can't take them along: folded with ⌘S and brought back, the squares stood
/// in place while the column came in beneath them. A dozen squares need no
/// laziness.
struct PinGrid: Layout {
    /// Each square's place, worked out by the column (see pinCells).
    let cells: [CGRect]

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: cells.map(\.maxX).max() ?? 0, height: cells.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (index, subview) in subviews.enumerated() where cells.indices.contains(index) {
            let cell = cells[index]
            subview.place(
                at: CGPoint(x: bounds.minX + cell.minX, y: bounds.minY + cell.minY),
                proposal: ProposedViewSize(width: cell.width, height: cell.height)
            )
        }
    }
}

/// The column's width less `inset` either side, the room the rows stand in,
/// and any height: the pages passing in a swipe cut at the sides alone,
/// their rows running on past the foot as they do.
struct RowsBand: Shape {
    var inset: CGFloat

    func path(in rect: CGRect) -> Path {
        Path(CGRect(x: rect.minX + inset, y: rect.minY - 10_000,
                    width: max(0, rect.width - 2 * inset), height: rect.height + 20_000))
    }
}

/// The ground of the tab in front, as another is picked: the tab picked has
/// its ground in the first frame, and the last one's fades where it was.
/// Nothing crosses the tabs between. It used to glide from the one to the
/// other for a third of a second, on every ⌘1–9 and ⌃Tab, and what the eye
/// followed was the grey rather than the tab (#774).
///
/// The fade is Motion.quick, given by whoever draws the ground
/// (`.animation(_:value:)` on `live`), so another space's rows, which come
/// in with no animation at all, take theirs at once.
struct LiveTurn: ViewModifier {
    @Environment(\.inSpaceMap) private var inMap
    @Environment(\.liquidTabs) private var liquid
    /// The live tab, for the pane of Liquid Glass laid under it instead
    /// (LiquidTab.swift): its ground says where it is. Nil where the grey
    /// stays, as on a pinned square.
    var tab: AnyHashable? = nil

    func body(content: Content) -> some View {
        content
            .anchorPreference(key: LiveLensKey.self, value: .bounds) { anchor in
                // Not from the map of every space's rows, which has a tab in
                // front for each.
                guard liquid, !inMap, let tab else { return [] }
                return [LiveLensMark(tab: tab, anchor: anchor)]
            }
            // The glass comes in and goes its own way (LensPanes), and what
            // is left of the ground, its reading fill, with it.
            .transition(liquid && tab != nil ? .opacity : .ground)
    }
}

/// Where the tabs in front are drawn, for the bench and the tests: by tab,
/// from the view that came last. A tab drawn anew, as it is pinned, comes
/// before its old view goes, and the old one took the new one's place out of
/// the list with it. Test runs only.
@MainActor
final class LivePlaces {
    private var owner: [UUID: UUID] = [:]
    private var frames: [UUID: CGRect] = [:]

    subscript(tab: UUID) -> CGRect? { owner[tab].flatMap { frames[$0] } }

    func appeared(_ tab: UUID, view: UUID) { owner[tab] = view }

    func seen(_ tab: UUID, view: UUID, frame: CGRect) {
        // Measured before it said it appeared: it is the one.
        if owner[tab] == nil { owner[tab] = view }
        frames[view] = frame
    }

    /// Its frame is kept: a view only put away for a moment comes back
    /// where it was, and isn't measured again.
    func gone(_ tab: UUID, view: UUID) {
        if owner[tab] == view { owner[tab] = nil }
    }
}

/// Behind a live ground: where it is, kept in `places`.
struct LivePlace: View {
    let tab: UUID
    let places: LivePlaces
    @State private var me = UUID()

    var body: some View {
        Color.clear
            .onAppear { places.appeared(tab, view: me) }
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { places.seen(tab, view: me, frame: $0) }
            .onDisappear { places.gone(tab, view: me) }
            // Another space's tab come into this place (Browser.rowKey).
            .onChange(of: tab) { was, now in
                places.gone(was, view: me)
                places.appeared(now, view: me)
            }
    }
}

extension EnvironmentValues {
    /// Drawn in the map of every space's rows beside the column
    /// (SideBar.pages), out of sight until a space comes in: not the
    /// column's own rows, for what the glass lies under and the bench counts.
    @Entry var inSpaceMap = false
}

/// A pinned tab as a cell in the block at the top of the column — as wide as
/// its row asks for, but never taller than the classic square, so a row with
/// room to spare turns into a wide, short button rather than a bigger icon.
/// With Favorites on, a larger tile of the same greys (Metrics.favoriteTile).
private struct PinSquare: View, Equatable {
    @Environment(\.greys) private var greys
    /// Drawn in the map of every space's rows, not the column (see SideRow's
    /// editing): its letter is never changed there.
    @Environment(\.inSpaceMap) private var inMap
    let browser: Browser
    @ObservedObject var prefs: Preferences
    @ObservedObject var tab: Tab
    @ObservedObject var nav: Navigation
    let live: Bool
    var width: CGFloat = 32
    var height: CGFloat = 32
    /// One of Favorites' tiles (Preferences.showsFavoriteTiles): its icon
    /// and its corner the tile's own, not grown with the cell.
    var tile = false
    /// Its letter being changed.
    private let lettering: Bool
    private let selected: Bool
    /// Picked with ⌘ or ⇧ along with others: its press leaves the pick be.
    private let pickedAmongOthers: Bool
    /// The peek opened from it, while it is up.
    private let peek: Tab?
    /// Its split's own name (TabSplit.name), said before its title.
    private let splitName: String?

    init(browser: Browser, prefs: Preferences, tab: Tab, live: Bool,
         width: CGFloat = 32, height: CGFloat = 32, tile: Bool = false) {
        self.browser = browser
        self.prefs = prefs
        self.tab = tab
        nav = tab.nav
        self.live = live
        self.width = width
        self.height = height
        self.tile = tile
        lettering = browser.editingPin == tab.id
        selected = browser.selectedTabIDs.contains(tab.id)
        pickedAmongOthers = browser.isPickedAmongOthers(tab)
        peek = browser.peek(of: tab)
        splitName = browser.split(for: tab)?.name
    }

    static func == (a: PinSquare, b: PinSquare) -> Bool {
        a.browser === b.browser && a.prefs === b.prefs && a.tab === b.tab && a.live == b.live
            && a.width == b.width && a.height == b.height && a.tile == b.tile
            && a.lettering == b.lettering && a.selected == b.selected
            && a.pickedAmongOthers == b.pickedAmongOthers && a.peek === b.peek && a.splitName == b.splitName
    }

    @State private var hovering = false
    @State private var selectedOnPress = false

    /// Everything drawn inside scales off the shorter edge — the one that
    /// stays put — so the glyph sits at its usual size, centred, rather than
    /// stretching to chase the width.
    private var scale: CGFloat { min(width, height) }
    /// The icon's box, which the letter and the ring scale from too.
    private var glyph: CGFloat { tile ? Metrics.favoriteIcon : scale * 16 / 32 }
    private var corner: CGFloat { tile ? Radius.card : scale * 10 / 32 }

    /// The square's grey, as `background` paints it: the unread badge's ring.
    private var squareGround: Color {
        if live { return prefs.pinColours ? Palette.raised : greys.raised }
        return selected ? greys.wash : hovering ? greys.tileHover : greys.tile
    }

    /// The pin's letter: full ink with High contrast text, otherwise the
    /// ground's soft grey (see Door) until the square is live or under the
    /// pointer.
    private var pinLetter: Color {
        if live || prefs.highContrastText { return Palette.ink }
        return hovering ? Palette.ink : greys.muted
    }

    var body: some View {
        if inMap {
            // Another space's, ready for a swipe: only its picture (see
            // SideRow's body).
            face.cornerSpeaker(tab, shown: !lettering).transition(.row(from: .center))
        } else {
            controls(face)
        }
    }

    private var face: some View {
        Group {
            if lettering, !inMap {
                PinField(browser: browser, tab: tab)
            } else if nav.loading {
                // Its page on the way, as a row's ring says.
                Ring(size: glyph * 11 / 16)
            } else if prefs.glyph == .icons, let icon = tab.icon {
                Mark(icon: icon, letter: tab.pin ?? "", size: glyph, contrast: prefs.highContrastText)
            } else {
                Text(tab.pin ?? "")
                    .font(.system(size: glyph * 12 / 16, weight: .medium))
                    .foregroundStyle(pinLetter)
            }
        }
        .modifier(NumberInPlace(numbers: browser.tabNumbers, id: tab.id, on: !lettering || inMap))
        .frame(width: glyph, height: glyph)
        // What its page counts as waiting, as a row's title would have said
        // it: from the icon, not the square (UnreadBadge).
        .pinBadge(prefs.showsPinCounts ? tab.unread : nil, of: tab, shown: peek == nil && !lettering,
                  icon: glyph, ring: squareGround, under: browser.tabNumbers)
        .frame(width: width, height: height)
        .background {
            Group {
                if live {
                    // Darker than the resting squares' grey by as much as a live
                    // row is darker than the white it sits on (Drice: the live
                    // pin barely showed among the others).
                    ZStack {
                        LiveGround(radius: corner, solid: prefs.pinColours)
                        // Its icon's colours round it, or grey for a letter
                        // or a symbol (PinColour).
                        if prefs.pinColours {
                            PinRim(icon: prefs.glyph == .icons ? tab.icon : nil, radius: corner)
                        }
                    }
                    .modifier(LiveTurn())
                } else {
                    RoundedRectangle(cornerRadius: corner, style: .continuous)
                        .fill(selected ? greys.wash :
                              hovering ? greys.tileHover : greys.tile)
                        .transition(.resting)
                }
            }
            .animation(Motion.quick, value: live)
        }
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(Palette.ring, lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .topTrailing) {
            // The peek opened from it, while it is up.
            if let page = peek {
                PeekBadge(page: page, size: glyph)
                    .offset(x: scale * 4 / 34, y: -scale * 4 / 34)
            } else {
                // The camera or the microphone live (CaptureSign.swift).
                CaptureDot(tab: tab)
            }
        }
        .animation(Motion.quick, value: peek?.id)
    }

    private func controls(_ content: some View) -> some View {
        content
        .contentShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .modifier(TabPress(enabled: !lettering && !pickedAmongOthers, active: live, selected: $selectedOnPress, again: { opened in
            // A double-click: home, from this square or another (PinDouble).
            guard PinDouble.goesHome(clicks: 2, live: live, opened: opened, wandered: PinDouble.wandered(tab)) else { return }
            browser.clearTabSelection()
            browser.goHome(tab)
        }) {
            browser.clearTabSelection()
            browser.select(tab)
        })
        .modifier(OneClick(double: false) {
            guard !selectedOnPress, !live, TabClick.flags.intersection([.command, .shift, .option]).isEmpty else { return }
            browser.clearTabSelection()
            browser.select(tab)
        })
        .modifier(ModifiedTabClick { browser.extendTabSelection(to: tab, modifiers: $0) })
        .modifier(OptionClick { if !lettering { browser.optionClick(tab) } })
        .cornerSpeaker(tab, shown: !lettering)
        // Put down, like ⌘W: close() is what knows a pin isn't removed.
        .overlay { MiddleClick(tap: true) { browser.close(tab) } }
        .onHover { on in hovering = on }
        // Its answer to the pointer, for the bench (film's "hover"), as a
        // row's is: a hidden probe has no pointer.
        .onAppear { Bench.rowAppeared(tab.id, hover: { hovering = $0 }) }
        .onDisappear { Bench.rowDisappeared(tab.id) }
        // Another space's page draws its squares too: only this space's say
        // where they are.
        .modifier(SiteCardPanel.Square(id: tab.id, on: browser.tabs.contains { $0 === tab }))
        // Its name, and its split's, which a square has no room for. A card with a picture of
        // the page covered the page for a tab only passed over.
        .pinHelp([splitName, tab.label].compactMap { $0 }.joined(separator: "\n"), of: tab)
        .modifier(SpokenTab(tab, in: browser, live: live, editing: lettering, unread: prefs.showsPinCounts ? tab.unread : nil,
                            peeked: peek != nil) { browser.close(tab) })
        .contextMenu { TabMenu(browser: browser, tab: tab, close: { browser.close(tab) }) }
        .animation(nil, value: hovering)
        .transition(.row(from: .center))
    }
}

/// A loose row of the column: the key it is drawn under (Browser.rowKey),
/// its place among the loose rows and the tab in it.
private struct LooseRow: Identifiable {
    let id: Int
    let index: Int
    let tab: Tab
}

/// Whether a grouped row holding no page has its icon dimmed (SideRow.putAway).
enum PutAwayDim {
    static func on(grouped: Bool, asleep: Bool, live: Bool, hovering: Bool) -> Bool {
        grouped && asleep && !live && !hovering
    }
}

/// One tab, as a line in the column.
///
/// It doesn't watch the Browser. The little of it a row shows is read as the
/// column makes the row, and a row is drawn again only when that, its tab or
/// the settings change (==): watching the whole Browser, every row was drawn
/// again for anything that changed in the window. The Browser is kept for
/// what a click on the row does.
private struct SideRow: View, Equatable {
    @Environment(\.liquidTabs) private var liquid
    @Environment(\.greys) private var greys
    let browser: Browser
    /// Where this window has its tabs (#502).
    private var layout: TabLayout { browser.layout }
    @ObservedObject var prefs: Preferences
    @ObservedObject var tab: Tab
    @ObservedObject var nav: Navigation
    let live: Bool
    let close: () -> Void
    var interactive = true
    /// Its address being typed in the row.
    private let editing: Bool
    /// Picked with ⌘ or ⇧.
    private let selected: Bool
    /// Picked along with others: its press leaves the pick be.
    private let pickedAmongOthers: Bool
    /// The peek opened from it, while it is up.
    private let peek: Tab?
    /// Bumped when what was typed in a tab can't be gone to (see Shake).
    private let refusals: Int
    /// Its cross is a minus: closing it puts its page away (Browser.putsAway).
    private let putsAway: Bool
    /// In a group, with groups on: a page put away from it stays a row there.
    private let grouped: Bool
    /// Pinned with its pair: put down, it has no cross to be taken away by (RowEnd).
    private let paired: Bool

    init(browser: Browser, prefs: Preferences, tab: Tab, live: Bool,
         close: @escaping () -> Void, interactive: Bool = true, grouped: Bool? = nil) {
        self.browser = browser
        self.prefs = prefs
        self.tab = tab
        nav = tab.nav
        self.live = live
        self.close = close
        self.interactive = interactive
        // Only the column's own row: the map of every space's rows (SideBar.pages)
        // holds this space's rows too, and a second field there took the keys
        // from this one, which ended the edit as soon as it began.
        editing = interactive && browser.editingTab == tab.id
        selected = browser.selectedTabIDs.contains(tab.id)
        pickedAmongOthers = browser.isPickedAmongOthers(tab)
        peek = browser.peek(of: tab)
        refusals = browser.refusals
        putsAway = browser.putsAway(tab)
        paired = browser.pinnedPair(of: tab) != nil
        // Another space's row in the map says itself: the browser knows
        // only this space's groups.
        self.grouped = prefs.usesTabGroups && (grouped ?? (browser.group(of: tab) != nil))
    }

    /// The close action is left out: it closes the same tab every time.
    static func == (a: SideRow, b: SideRow) -> Bool {
        a.browser === b.browser && a.prefs === b.prefs && a.tab === b.tab && a.live == b.live
            && a.interactive == b.interactive && a.editing == b.editing
            && a.selected == b.selected && a.pickedAmongOthers == b.pickedAmongOthers
            && a.peek === b.peek && a.refusals == b.refusals && a.putsAway == b.putsAway
            && a.grouped == b.grouped && a.paired == b.paired
    }

    @State private var hovering = false
    /// On the cross itself: the rest of the row steps back (TabCross).
    @State private var overCross = false
    @State private var selectedOnPress = false
    @State private var shake: CGFloat = 0
    @State private var pressed = false

    /// The ring or the speaker, which stay for as long as the page loads or
    /// plays (or is muted) and so keep a place of their own at the end of the
    /// row. The cross is only there under the pointer, and takes none.
    private var status: Bool { !editing && (nav.loading || speaker) }
    /// The speaker, which can be pressed, and so steps in beside the cross
    /// under the pointer rather than hiding beneath it as the ring does.
    private var speaker: Bool { !nav.loading && (tab.noisy || tab.muted) }
    /// A row with a peek opened from it: the peek's icon at its end, as on a
    /// square's corner. Said on every tab's, not a pin's alone: it is how a
    /// peek left behind another tab is found again.
    private var peeking: Bool { !editing && peek != nil }
    /// Where the page is, said on the row you're on (Settings › Tabs › Show
    /// the address on the tab you're on).
    private var rest: AtRest? { live && !editing ? AtRest.said(tab.restAddress, always: layout.saysAddressOnTab) : nil }
    private var atRest: Bool { rest != nil }
    /// A pin already put down has nothing left to put down: no minus
    /// (#1050), but a cross that takes the pin away (#302).
    private var end: RowEnd {
        RowEnd.of(pinned: tab.pin != nil, asleep: tab.asleep, paired: paired, putsAway: putsAway)
    }
    private var closable: Bool { end != .none }
    /// A grouped tab holding no page — put away with its minus (Browser.putAway),
    /// put to sleep, or not opened since launch: the row stays, its icon
    /// dimmed as a pin put down is, so the minus is seen to have done
    /// something. The icon alone: the title is there to be read, and dimmed
    /// with it was about 2:1 on the column. Lit under the pointer, as any
    /// other row is.
    /// Read from the tab here, not when the column made the row: the column
    /// isn't drawn again when one of its tabs lets its page go.
    private var putAway: Bool { PutAwayDim.on(grouped: grouped, asleep: tab.asleep, live: live, hovering: hovering) }
    /// Any other tab asleep, with Dim sleeping tabs on: its icon faded until
    /// the pointer is on it. Fixed off (RetiredSettings): asleep or awake, a
    /// row looks the same, as in Arc.
    private var dim: Bool { prefs.dimsSleepingTabs && tab.asleep && !live && !hovering && !putAway }
    /// The cross's key, set into the row's end: laid out 7 points from it.
    private var crossKey: CrossKey { .fitted(height: layout.sideRow, middle: 14.5) }

    var body: some View {
        let _ = Bench.count("row")
        if interactive {
            controls(appearance(withCross))
        } else {
            // One of the map's (SideBar.pages): a picture of the row, ready
            // for a swipe. It takes no click and no pointer, so it carries
            // no gestures, menu, drop target or cross, and is cut at its
            // edges as the row's mask cuts it. What it draws is the row's
            // own (line, appearance), so nothing moves as the space lands.
            appearance(line.clipped())
                .animation(Motion.quick, value: dim)
                .transition(.row(from: .leading))
        }
    }

    /// What the row says, laid out: the same for the column and the map.
    private var line: some View {
        HStack(spacing: 8) {
            let title = HStack(spacing: 8) {
                if editing {
                    TabAddressField(browser: browser, size: prefs.sideTitle - 0.5)
                        .frame(height: prefs.sideMark)
                } else {
                    // The site's icon, or with Letters its letter: beside the
                    // title either way, as Settings says (#919).
                    if !tab.isBlank || prefs.glyph == .icons {
                        Mark(icon: prefs.glyph == .icons ? tab.icon : nil, letter: tab.monogram, size: prefs.sideMark,
                             dim: putAway || dim, contrast: prefs.highContrastText, globe: prefs.glyph == .icons)
                            // A coding agent at work here: a dot on the
                            // icon's corner, the row as it was.
                            .overlay(alignment: .bottomTrailing) { if tab.agent || tab.agentWorking { AgentMark(tab: tab) } }
                            // A pinned row away from its page: the icon takes
                            // it back (PinIconHome).
                            .modifier(PinIconHome(browser: browser, tab: tab, enabled: interactive))
                    }
                    if tab.bench, !tab.agent {
                        // A script's tab, not yours.
                        Image(systemName: "flask")
                            .font(.system(size: 9))
                            .foregroundStyle(colour.opacity(0.7))
                            .help("Opened by a script")
                    }
                    if tab.shy {
                        Image(systemName: "eye.slash")
                            .font(.system(size: 9))
                            .foregroundStyle(colour.opacity(0.7))
                    }
                    if tab.recording {
                        // An extension recording from this page (RecordingIndicator).
                        Image(systemName: "record.circle")
                            .font(.system(size: 10))
                            .foregroundStyle(colour.opacity(0.8))
                            .help("Recording")
                    }
                    // Each sign only while there is something to say: the
                    // row watches the tab already, and each of them watched
                    // it again, in every row.
                    //
                    // The camera and the microphone the page has, each to
                    // pause (CaptureSign.swift).
                    if CaptureSign.count(tab) > 0 { CaptureSign(tab: tab, colour: colour) }
                    // A window the page asked for was refused (BlockedPopups).
                    if !tab.blockedPopups.isEmpty { PopupSign(browser: browser, tab: tab, colour: colour) }
                    // The page is translated (Translate.swift).
                    if tab.translation != nil { TranslateSign(tab: tab, colour: colour) }
                    TitleAtRest(label: tab.label, rest: rest, shown: atRest, hovering: hovering,
                                size: prefs.sideTitle, colour: colour, roomy: true, live: live)
                }
            }
            .stepsBack(overCross && hovering && closable)
            // Pushed to the leading edge by its frame, not a Spacer: the
            // row's spacing before a Spacer kept the title 8 points further
            // from the right edge than the icon is from the left, and a long
            // title's ellipsis further still (idea 1032).
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 10)
            .padding(.trailing, status || peeking ? 0 : 10)
            .frame(height: layout.sideRow)

            if interactive {
                title.contentShape(Rectangle())
                    .modifier(TabPress(enabled: !editing && !pickedAmongOthers, active: live, selected: $selectedOnPress, pressing: $pressed) {
                        browser.clearTabSelection()
                        browser.select(tab)
                    })
            } else {
                title
            }

            if interactive, !editing, NextMeeting.calendar(tab) { MeetingWord(tab: tab, last: !status && !peeking) }

            if peeking, let page = peek {
                // Under the pointer the cross takes its place, unless the
                // ring or the speaker already holds the end of the row.
                PeekBadge(page: page, size: 16)
                    .opacity(hovering && !status ? 0 : 1)
            }

            if interactive, !editing {
                TabNumber(numbers: browser.tabNumbers, id: tab.id, trailing: status ? 0 : 28)
            }

            if status {
                ZStack {
                    if nav.loading {
                        Ring().transition(.opacity)
                    } else {
                        Speaker(tab: tab).transition(.opacity)
                    }
                }
                .frame(width: 15, height: 15)
                // The cross takes this place while the pointer is here; the
                // speaker moves one place in, clear of the cross's reach.
                .opacity(hovering && !speaker ? 0 : 1)
                .padding(.trailing, hovering && speaker ? max(23, crossKey.end - 6) : 0)
            }
        }
        .padding(.trailing, status || peeking ? 7 : 0)
        .frame(height: layout.sideRow)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The row's cross at its end, and the title fading out under it.
    private var withCross: some View {
        line
        // The title keeps its length under the pointer and fades out
        // beneath the cross, rather than being cut shorter, so its end
        // doesn't jump on each row the pointer passes.
        .mask {
            if hovering && closable && !editing && !status {
                HStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 16)
                    Color.clear.frame(width: crossKey.end + 6)
                }
            } else {
                Rectangle()
            }
        }
        .overlay(alignment: .trailing) {
            if !editing {
                // A pinned row is put down, not closed (see Browser.close),
                // and says so, as Arc's does; so is a grouped tab's page
                // while it is open (closeTab). Put down, its cross takes
                // the pin away.
                let key = crossKey
                let reach = max(30, key.end + 1)
                TabCross(shown: hovering && closable, symbol: end.symbol, glyph: 9.5, key: key, over: $overCross) { down in
                    Color.clear
                        .frame(width: reach, height: layout.sideRow)
                        .contentShape(Rectangle())
                        .modifier(Pressing(down: down))
                        .onTapGesture {
                            guard hovering && closable else { return }
                            if end == .removePin { browser.removePin(tab) } else { close() }
                        }
                        .offset(x: (30 - reach) / 2)
                }
                .padding(.trailing, 7)
            }
        }
    }

    /// Its ground and how it changes: the column's and the map's alike.
    private func appearance(_ content: some View) -> some View {
        content
        .animation(Motion.quick, value: nav.loading)
        .animation(Motion.quick, value: speaker)
        .animation(Motion.quick, value: tab.blockedPopups.isEmpty)
        .animation(Motion.quick, value: tab.translation == nil)
        .animation(Motion.quick, value: peeking)
        .background { if interactive { browser.warmth(on: tab.id) } }
        .background { ground.animation(Motion.quick, value: live) }
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Palette.ring, lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
    }

    /// Everything the row answers to: the column's own rows alone.
    private func controls(_ content: some View) -> some View {
        content
        .modifier(Shake(travel: shake))
        .modifier(Give(pressed: pressed && prefs.tabsGive))
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .modifier(OneClick(double: false) {
            guard !selectedOnPress, TabClick.flags.intersection([.command, .shift, .option]).isEmpty else { return }
            browser.clearTabSelection()
            if live { browser.beginTabEdit(tab) } else { browser.select(tab) }
        })
        .modifier(ModifiedTabClick { if !editing { browser.extendTabSelection(to: tab, modifiers: $0) } })
        .modifier(OptionClick { if !editing { browser.optionClick(tab) } })
        // The middle button, and with Split View on where a carried tab is
        // let go on it.
        .overlay { MiddleClick(tap: true, drop: prefs.splitView ? (browser, tab) : nil, act: close) }
        .onHover(perform: hover)
        .onAppear { Bench.rowAppeared(tab.id, hover: hover) }
        .onDisappear { Bench.rowDisappeared(tab.id) }
        // Another space's tab come into this row (Browser.rowKey).
        .onChange(of: tab.id) { was, now in
            Bench.rowDisappeared(was)
            Bench.rowAppeared(now, hover: hover)
        }
        .modifier(SpokenTab(tab, in: browser, live: live, editing: editing, end: end, rest: rest, peeked: peek != nil, close: close))
        .contextMenu { TabMenu(browser: browser, tab: tab, close: close) }
        .animation(nil, value: hovering)
        .animation(Motion.glide, value: editing)
        .animation(Motion.quick, value: dim)
        .onChange(of: refusals) { _, _ in
            guard editing else { return }
            shake = 0
            withAnimation(Motion.shake) { shake = 1 }
        }
        .transition(.row(from: .leading))
    }

    private func hover(_ over: Bool) {
        hovering = over
    }

    @ViewBuilder
    private var ground: some View {
        if live {
            ZStack(alignment: .leading) {
                // Under a pane of Liquid Glass, the glass is its ground: a
                // clear one here still gives the ground the row's size,
                // which says where the glass goes (LiveLensKey). With
                // nothing in it, the ground was nothing in size, in the
                // middle of the row, and the glass shrank to a grey disc
                // just after the title.
                if liquid { Color.clear } else { LiveGround() }
                if prefs.showsReading {
                    GeometryReader { geo in
                        ReadingFill(meter: tab.meter, width: geo.size.width)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
            // Where the tab in front is drawn, for the bench (`columnscroll`'s
            // "live"): the rows are lazy. Test runs only. Behind the ground,
            // so it measures the ground rather than giving it a size: inside
            // it, it hid a ground with nothing in it from every test.
            .background {
                if Store.testing && interactive {
                    LivePlace(tab: tab.id, places: SideBar.liveRows)
                }
            }
            .modifier(LiveTurn(tab: tab.id))
        } else if selected {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(greys.wash)
                .transition(.resting)
        } else if hovering {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(greys.hover)
                .transition(.resting)
        }
    }

    /// The row's ink: its title's and its small signs', whether or not it
    /// holds a page (see putAway).
    private var colour: Color {
        if live || prefs.highContrastText { return Palette.ink }
        return hovering ? Palette.ink : greys.muted
    }
}

/// A row that is an action rather than a page. Quiet until the pointer is on it.
struct Quiet: View {
    @Environment(\.greys) private var greys
    let icon: String
    let title: String
    var height: CGFloat = 28
    var size: CGFloat = 12.5
    /// The width a tab's icon has in the rows around it, so the titles line up.
    var mark: CGFloat = 16
    /// The icon alone, in the middle: the column of icons' new tab.
    var centred = false
    let act: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: act) {
            HStack(spacing: 8) {
                if centred { Spacer(minLength: 0) }
                Image(systemName: icon)
                    .font(.system(size: mark * 0.75))
                    .frame(width: mark)
                if !title.isEmpty {
                    Text(title)
                        .font(.system(size: size))
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(hovering ? Palette.ink : greys.muted)
            .padding(.leading, centred ? 0 : 10)
            .frame(height: height)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(hovering ? greys.hover : .clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(Gives(to: 0.98))
        .onHover { hovering = $0 }
        .hoverGround(hovering)
    }
}

/// The line between what is kept and the tabs that come and go, as Arc
/// draws it over its Today tabs, with Clear at its end under the pointer:
/// the tabs below it closed, everything above it left as it was.
struct KeepLine: View {
    static let height: CGFloat = 18
    /// How many are drawn in the column, for the bench (`columnscroll`):
    /// not the map's (inSpaceMap). Test runs only.
    @MainActor static var drawn = 0
    @Environment(\.inSpaceMap) private var inMap
    /// Whether there is anything under it to clear.
    let clears: Bool
    let act: () -> Void

    @State private var hovering = false
    @State private var onClear = false

    var body: some View {
        HStack(spacing: 6) {
            Rectangle()
                .fill(Palette.hairline)
                .frame(height: 1)
            if clears && hovering {
                Button(action: act) {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 8, weight: .semibold))
                        Text("Clear")
                            .font(.system(size: 12))
                    }
                    // Ink under the pointer, and the line's whole height
                    // to press: its own words were all there was. No
                    // taller, or it would take a press from the tabs on
                    // either side of the line.
                    .foregroundStyle(onClear ? Palette.ink : Palette.muted)
                    .frame(height: KeepLine.height)
                    .contentShape(Rectangle())
                }
                .buttonStyle(Gives(to: 0.94))
                .hovers($onClear)
                .shortcutHelp { "Close the tabs under the line. Pins and groups stay; \($0.display("file.reopen") ?? "Reopen Closed Tab") brings them all back." }
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: KeepLine.height)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onAppear { if Store.testing, !inMap { KeepLine.drawn += 1 } }
        .onDisappear { if Store.testing, !inMap { KeepLine.drawn -= 1 } }
        .animation(Motion.quick, value: hovering)
    }
}

/// The speaker at the end of a tab that plays sound, or that was muted and
/// so says it is: a press mutes the tab or lets it be heard again. Drawn as
/// it was before it could be pressed, with the cross's faint disc behind
/// it only while the pointer is on it.
struct Speaker: View {
    @ObservedObject var tab: Tab

    @State private var hovering = false

    var body: some View {
        Button(action: tab.toggleMute) {
            Image(systemName: tab.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.system(size: 8))
                .foregroundStyle(Palette.muted)
                .frame(width: 15, height: 15)
                .background(Palette.touched.opacity(hovering ? 1 : 0), in: Circle())
                .contentShape(Circle())
        }
        // No larger to land on than it is drawn: what is around it in a
        // tab's row is the row's own press, and the cross's.
        .buttonStyle(Gives(to: 0.85, dims: false))
        .onHover { hovering = $0 }
        .accessibilityLabel(tab.sound.says)
        .help(tab.sound.says)
        .animation(Motion.quick, value: hovering)
    }
}

/// A small square holding one symbol. Lit when what it opens is open.
struct Door: View {
    @Environment(\.greys) private var greys
    let icon: String
    /// The symbol's size; the button is the same 26 points whatever it is.
    var size: CGFloat = 12.5
    var on = false
    var help = ""
    /// The command this button does too (Shortcuts.swift): its key, as it
    /// stands in Settings › Shortcuts, joins the tooltip (shortcutHelp).
    var shortcut: String? = nil
    /// What holding the button down opens, as Back and Forward list the
    /// pages that way. Nil, or a nil menu, and a hold is just a slow click.
    var held: (() -> NSMenu?)? = nil
    /// Moves the symbol sideways in its button, for one whose ink isn't
    /// centred in its own box: the puzzle's weighs almost a point left.
    var nudge: CGFloat = 0
    /// In ink at rest rather than the ground's grey: something is set here.
    var strong = false
    let act: () -> Void

    @State private var hovering = false
    /// The hold opened its menu: the click that ends the press is the
    /// menu's, not the button's.
    @State private var opened = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        // One that can't be pressed doesn't light under the pointer.
        let lit = hovering && enabled
        Button {
            if opened { opened = false } else { act() }
        } label: {
            Image(systemName: icon)
                .font(.system(size: size))
                // At rest in the ground's own grey, as a tab's title is: the
                // plain ground's Palette.muted, but black or white let
                // through, so it stands off whatever it lies on. An opaque
                // mid grey vanished on glass with Transparency up, where the
                // ground is whatever is behind the window.
                .foregroundStyle(on || strong ? greys.ink : (lit ? greys.ink : greys.muted))
                .offset(x: nudge)
                .frame(width: 26, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(on ? greys.wash : (lit ? greys.hover : .clear))
                )
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        // One that can't be pressed (Back with nowhere to go back to) is
        // dimmed as every button is, and stays plain to see: its callers'
        // own 0.3 of the ground's grey all but hid it, and the row looked
        // as if it had lost a button (upstream #1633).
        .buttonStyle(Gives(to: 0.88))
        // What it does, for VoiceOver: it was the tooltip alone.
        .accessibilityLabel(help)
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.35).onEnded { _ in
                guard let menu = held?() else { return }
                opened = true
                // Opened under the pointer while the button is still down,
                // so dragging onto a row and letting go picks it, as in
                // Safari. popUp returns once the menu has closed.
                menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
                // The press ended inside the menu, so no click may reach the
                // button after all; don't let this one swallow the next.
                DispatchQueue.main.async { opened = false }
            },
            isEnabled: held != nil
        )
        // A right-click opens the same menu at once, as in Chrome.
        .overlay { if let held { RightClick(menu: held, door: shortcut) } }
        .onHover { hovering = $0 }
        .shortcutHelp(help, shortcut)
        .hoverGround(hovering)
        .animation(Motion.quick, value: on)
    }
}

/// A right-click over a door, and only that. SwiftUI has no right-click of
/// its own short of a context menu built when the view is drawn, which would
/// list the pages as they were then. This view answers the hit test only for
/// a right-click, so every other click and the hover fall through to the
/// button beneath.
struct RightClick: NSViewRepresentable {
    let menu: () -> NSMenu?
    /// The door's command, by which its menu's own command finds it.
    var door: String? = nil

    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ view: Catcher, context: Context) {
        view.pages = menu
        view.door = door
        Catcher.all.add(view)
    }

    final class Catcher: NSView {
        var pages: (() -> NSMenu?)?
        var door: String?

        fileprivate static let all = NSHashTable<Catcher>.weakObjects()

        /// The door of `command` in `window`, when it is there to be seen:
        /// not in a column folded away.
        static func shown(_ command: String, in window: NSWindow) -> Catcher? {
            all.allObjects.first { view in
                guard view.door == command, view.window === window, !view.isHiddenOrHasHiddenAncestor else { return false }
                // What the window shows reaches past a view's own bounds.
                let seen = view.visibleRect.intersection(view.bounds)
                guard seen.width > view.bounds.width / 2, seen.height > view.bounds.height / 2 else { return false }
                return sequence(first: view as NSView, next: \.superview).allSatisfy { $0.alphaValue > 0.1 }
            }
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard NSApp.currentEvent?.type == .rightMouseDown || DragStrip.probingRightClick else { return nil }
            return super.hitTest(point)
        }

        override func rightMouseDown(with event: NSEvent) {
            guard let menu = pages?() else { return }
            NSMenu.popUpContextMenu(menu, with: event, for: self)
        }

        /// The same menu, for the bench (`columnmenu`).
        override func menu(for event: NSEvent) -> NSMenu? { pages?() }
    }
}

/// A pinned square picked up and carried across the grid, its travel its
/// own: only the square being carried redraws as the hand moves, and the
/// grid only when it changes place.
struct PinCarried: ViewModifier {
    let index: Int
    let cells: [CGRect]
    /// Carried out over the tabs (see Carried.cross): true while they show
    /// where it would land, and the square then stays out of the grid's way.
    var cross: ((CGPoint) -> Bool)? = nil
    /// Let go: true when the tabs took it.
    var land: ((CGPoint?) -> Bool)? = nil
    /// Put down, let go or called off, in the same change as it is no longer
    /// held: true when it was let go among the squares, and goes where it
    /// was shown. Called off it goes nowhere: a square of the space's own
    /// held over the favourites would be shown by every space.
    var done: ((Bool) -> Void)? = nil
    /// A Button also fires its press when a carry is let go over it.
    var button = false
    let move: (Int) -> Void

    @State private var held = false
    @State private var from = 0
    @State private var travel: CGSize = .zero
    /// Put back by SwiftUI when the drag is called off as well as when it
    /// ends: the square's look changing under the hand calls it off, and the
    /// square stayed floating (see CarryGuard).
    @GestureState private var carrying = false
    @State private var ticket = UUID()

    func body(content: Content) -> some View {
        content
            // Read where the square is drawn this frame, partway through the
            // spring to its new cell, and only for the square in hand.
            .visualEffect { [held, travel, from, cells] content, proxy in
                guard held else { return content.offset(.zero) }
                let frame = proxy.frame(in: .named("pins"))
                return content.offset(PinCarried.offset(travel: travel, from: from, cells: cells,
                                                        now: CGPoint(x: frame.midX, y: frame.midY)))
            }
            // Under the hand exactly, as a row is (see Carried).
            .transaction { if held { $0.animation = nil } }
            .zIndex(held ? 1 : 0)
            .carriedShadow(held)
            .environment(\.carried, held)
            .gesture(carry, including: button ? .subviews : .all)
            .highPriorityGesture(carry, including: button ? .all : .subviews)
            .onChange(of: carrying) { _, now in if !now { callOff() } }
            // Its square gone with the button still down: nothing here will
            // hear the rest of the drag.
            .onDisappear { callOff() }
    }

    /// Measured in the grid's own space, not the square's: a square that
    /// has just been moved to a new cell would otherwise report the drag
    /// from where it now is, and shuttle between two cells.
    private var carry: some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .named("pins"))
            .updating($carrying) { _, carrying, _ in carrying = true }
            .onChanged { value in
                if !held {
                    held = true
                    from = index
                    CarryGuard.open(ticket, end: callOff)
                }
                travel = value.translation
                if cross?(value.location) == true { return }
                let target = PinCarried.target(travel: travel, from: from, cells: cells)
                if target != index {
                    withAnimation(Motion.settle) { move(target) }
                }
            }
            .onEnded { value in
                guard CarryGuard.close(ticket) else { return }
                let taken = land?(value.location) == true
                withAnimation(Motion.settle) {
                    held = false
                    travel = .zero
                    done?(!taken)
                }
            }
    }

    /// Called off rather than let go: back in its own cell, as nothing was
    /// moved while it was carried, and nothing is dropped across. (An
    /// extension's button moves as it goes: it stays where it had come.)
    private func callOff() {
        CarryGuard.close(ticket)
        guard held else { return }
        _ = land?(nil)
        withAnimation(Motion.settle) {
            held = false
            travel = .zero
            done?(false)
        }
    }

    /// The held square stays glued to the fingers; every other square is
    /// already where it belongs, because the move put it there. This only
    /// takes off what the held square got for free by changing cell under
    /// its own drag: as far as its centre is drawn `now`, which the spring
    /// to the new cell hasn't finished carrying yet.
    nonisolated static func offset(travel: CGSize, from: Int, cells: [CGRect], now: CGPoint) -> CGSize {
        guard cells.indices.contains(from) else { return .zero }
        let start = cells[from]
        return CGSize(width: travel.width - (now.x - start.midX), height: travel.height - (now.y - start.midY))
    }

    /// The cell the held square is over: the one whose centre is nearest to
    /// where the fingers have taken the square's own centre. Rows of
    /// different lengths have cells of different widths, so a count of
    /// steps along one axis would land in the wrong one.
    static func target(travel: CGSize, from: Int, cells: [CGRect]) -> Int {
        guard cells.indices.contains(from) else { return 0 }
        let start = cells[from]
        let point = CGPoint(x: start.midX + travel.width, y: start.midY + travel.height)
        func distance(_ cell: CGRect) -> CGFloat { hypot(cell.midX - point.x, cell.midY - point.y) }
        return cells.indices.min { distance(cells[$0]) < distance(cells[$1]) } ?? from
    }
}

/// Room left under the rows, laid out again on every frame of a change to it.
private struct EndInset: ViewModifier, Animatable {
    var bottom: CGFloat
    var animatableData: CGFloat { get { bottom } set { bottom = newValue } }
    func body(content: Content) -> some View { content.padding(.bottom, bottom) }
}

/// Down by y, drawn again on every frame of a change to it.
private struct Rise: GeometryEffect {
    var y: CGFloat
    var animatableData: CGFloat {
        get { y }
        set { y = newValue }
    }
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 0, y: y))
    }
}

/// The column away, as ⌘S puts it, from the lights' row: where Safari and
/// Arc keep theirs, beside the window's own buttons, so the column can be
/// folded without a key (Preferences.foldButton). Out over the page (the
/// pointer at the edge brought it), the same click keeps it out beside the
/// page, as ⌘S does there.
private struct FoldDoor: View {
    @ObservedObject var browser: Browser
    /// The column down the window's right side: the icon mirrored to it.
    let right: Bool

    var body: some View {
        Door(icon: right ? "sidebar.right" : "sidebar.left",
             help: browser.folded ? "Keep the Sidebar Out   ⌘S" : "Hide Sidebar   ⌘S") {
            browser.toggleFold()
        }
        .accessibilityLabel(browser.folded ? "Show Sidebar" : "Hide Sidebar")
    }
}

/// A VStack of rows whose gap comes only between rows that take room: a row
/// carried along its own (drawn at the hand, at no height in its place)
/// leaves no gap behind it, as the loose rows' plan has it (columnPlan).
/// In a VStack the gap stayed, and every row under it stood two points
/// lower while it was held and stepped back when it was let go.
struct RowStack: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        var width: CGFloat = 0
        var height: CGFloat = 0
        var laid = false
        for view in subviews {
            let size = view.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
            width = max(width, size.width)
            guard size.height > 0 else { continue }
            if laid { height += spacing }
            laid = true
            height += size.height
        }
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        var laid = false
        for view in subviews {
            let size = view.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            if size.height > 0, laid { y += spacing }
            // Centred across, as a VStack has its rows.
            view.place(at: CGPoint(x: bounds.minX + (bounds.width - size.width) / 2, y: y), anchor: .topLeading,
                       proposal: ProposedViewSize(width: bounds.width, height: size.height))
            if size.height > 0 {
                laid = true
                y += size.height
            }
        }
    }
}
