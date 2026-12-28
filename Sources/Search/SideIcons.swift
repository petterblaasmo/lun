import SwiftUI

// The column as icons only (idea 413, Settings › Appearance › Tabs, Icons
// only; off unless chosen). Each tab is its site's mark in a small tile, the
// pins as they always are, a fixed narrow width — and nothing that grows or
// slides out under the pointer, which is the one thing asked for against
// Chrome's (@eiyuuos on X, 25 Oct 2026): the title is a tooltip.
//
// What a row says beside its title, a tile says in a corner:
// - loading: the ring, in the mark's place, as on a pin;
// - sound playing or muted: a small speaker in the bottom corner, pressed to
//   mute or unmute, as the row's is;
// - recording (an extension, RecordingIndicator): a red dot in the top
//   corner;
// - the page's host, on every tile, and private: in the tooltip;
// - the close cross, on every tab's tile but a pin's, in its top-leading
//   corner and only once the pointer has stayed a moment (crossDwell):
//   passing over a 32 pt tile, or clicking it, must not close it.
// A pair (Split View) is one tile with both marks, one over the other; a
// group is a short heading with the group's first letter, its tiles held by
// a thin bracket.

extension Metrics {
    /// The column of icons: a tile's 32 and 10 either side.
    static let iconColumn: CGFloat = 52
    /// One tab's tile in it, and one pinned square's.
    static let iconTile: CGFloat = 32
    /// The band the three traffic lights take, stacked, at its top
    /// (Lights.stackTop and their own spacing, and the same air under them).
    static let iconLights: CGFloat = 80
}

/// What the tiles say, for the bench (`icons`): where each one is, its
/// tooltip, and whether it is a tile at all. Test runs only.
@MainActor
enum IconTiles {
    /// Each tab's tile as the one that speaks for it last measured it.
    static var frames: [Tab.ID: CGRect] {
        owner.compactMapValues { measured[$0]?.frame }
    }
    static var tips: [Tab.ID: String] {
        owner.compactMapValues { measured[$0]?.tip }
    }
    static var pairs: [Tab.ID: Tab.ID] = [:]
    /// Which of a tab's tiles speaks for it: the one that came last. When a
    /// tab joins a pair or leaves one, the old tile goes as the new comes,
    /// in either order, and keeps reporting while it animates away.
    private static var owner: [Tab.ID: UUID] = [:]
    /// What every tile up last said of itself, the old ones included.
    private static var measured: [UUID: (frame: CGRect, tip: String)] = [:]

    static func frame(of tile: UUID) -> CGRect? { measured[tile]?.frame }

    static func appeared(_ id: Tab.ID, tile: UUID) {
        guard Store.testing else { return }
        owner[id] = tile
    }

    static func seen(_ id: Tab.ID, tile: UUID, frame: CGRect, tip: String) {
        guard Store.testing else { return }
        // Measured before it said it appeared: it is the one.
        if owner[id] == nil { owner[id] = tile }
        measured[tile] = (frame, tip)
    }

    static func gone(_ id: Tab.ID, tile: UUID) {
        guard Store.testing else { return }
        measured[tile] = nil
        guard owner[id] == tile else { return }
        owner[id] = nil
        pairs[id] = nil
    }

    /// The tooltip: the title, then where the page is — on every tile, as
    /// a tile has no room to say it (X, 26 Nov) — and what a row would have
    /// said beside it.
    static func tip(_ tab: Tab, address: AtRest?) -> String {
        var lines = [tab.label.isEmpty ? "New Tab" : tab.label]
        if let address { lines.append(address.text) }
        var marks: [String] = []
        if tab.shy { marks.append("Private") }
        if tab.recording { marks.append("Recording") }
        marks += CaptureSign.words(tab)
        if !tab.loading && tab.muted { marks.append(tab.sound.site == nil ? "Muted" : "Site muted") } else if !tab.loading && tab.noisy { marks.append("Playing sound") }
        if !marks.isEmpty { lines.append(marks.joined(separator: " · ")) }
        return lines.joined(separator: "\n")
    }
}

/// One tab as a tile of the column of icons. Drawn again only for what it
/// shows, as a row is (SideRow): watching the whole window, every tile was
/// built again for a change none of them showed.
struct IconTile: View, Equatable {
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
    /// Half of a pair: the pair's tile draws the ground and the edge.
    var half = false
    /// Its split's own name (TabSplit.name), said before its title.
    var splitName: String? = nil
    /// Picked with ⌘ or ⇧.
    private let selected: Bool
    /// Picked along with others: its press leaves the pick be.
    private let pickedAmongOthers: Bool
    /// The peek opened from it, while it is up.
    private let peek: Tab?
    /// In a group, where its cross can be a minus (Browser.putsAway). The
    /// rest of that is the tab's own, read as the tile is drawn.
    private let grouped: Bool

    init(browser: Browser, prefs: Preferences, tab: Tab, live: Bool,
         close: @escaping () -> Void, interactive: Bool = true, half: Bool = false, splitName: String? = nil) {
        self.browser = browser
        self.prefs = prefs
        self.tab = tab
        nav = tab.nav
        self.live = live
        self.close = close
        self.interactive = interactive
        self.half = half
        self.splitName = splitName
        selected = browser.selectedTabIDs.contains(tab.id)
        pickedAmongOthers = browser.isPickedAmongOthers(tab)
        peek = browser.peek(of: tab)
        grouped = browser.group(of: tab) != nil
    }

    /// The close action is left out: it closes the same tab every time.
    static func == (a: IconTile, b: IconTile) -> Bool {
        a.browser === b.browser && a.prefs === b.prefs && a.tab === b.tab && a.live == b.live
            && a.interactive == b.interactive && a.half == b.half
            && a.selected == b.selected && a.pickedAmongOthers == b.pickedAmongOthers
            && a.peek === b.peek && a.grouped == b.grouped && a.splitName == b.splitName
    }

    @State private var hovering = false
    /// Over the cross itself, which reaches past the tile's corner.
    @State private var overCross = false
    /// The tab the pointer has stayed on long enough for its cross
    /// (crossDwell). Not only that it has: a change of space hands the tile
    /// under the pointer another tab (Browser.rowKey), which waits for its own.
    @State private var dwelledOn: Tab.ID?
    /// The cross shows and the pointer is on it: the mark steps back (TabCross).
    @State private var pointsAtCross = false
    @State private var selectedOnPress = false
    @State private var pressed = false
    /// This tile, for the bench's list of them (IconTiles).
    @State private var me = UUID()

    // The host on every tile, as a tile has no room to say it (7c1028f4).
    private var tip: String {
        let own = IconTiles.tip(tab, address: AtRest.said(tab.restAddress, always: true))
        return splitName.map { "\($0)\n\(own)" } ?? own
    }
    private var speaker: Bool { CornerSpeaker.shows(for: tab) }
    private var closable: Bool { interactive && tab.pin == nil }
    private var dwelled: Bool { dwelledOn == tab.id }
    /// The pointer is where the corner's cross would come for it.
    private var awaitsCross: Bool { closable && !middle && (hovering || overCross) }
    private var crossShows: Bool { awaitsCross && dwelled }
    /// Close button in the middle of the icon (#778): the tab you're on
    /// trades its mark for a big × the moment the pointer is over it, and a
    /// click there closes it, as before idea 1312. Off unless turned on. The
    /// tabs behind keep the corner's, their middle being the click that
    /// picks them.
    private var middle: Bool { prefs.iconCrossInMiddle && live }
    private var middleCrossShows: Bool { middle && closable && hovering }

    /// How long the pointer stays on a tile before its cross shows: a pass
    /// over the column, or a click for the tab or its address, is quicker.
    static let crossDwell: Duration = .milliseconds(500)
    static let usualDwell: @MainActor () async -> Void = { try? await Task.sleep(for: crossDwell) }
    /// The dwell, waited out. Set only by tests, whose pointer is as quick
    /// as they say on however slow a Mac.
    static var dwell = usualDwell
    /// The cross, in the tile's terms: a small disc on its top-leading
    /// corner, a little past it, as the speaker sits on the bottom-trailing
    /// one. It takes presses there only — never the middle, where a click
    /// is for the tab (picking it, or the field with its address on the one
    /// you're on).
    static let crossFrame = CGRect(x: -3, y: -3, width: 13, height: 13)

    var body: some View {
        let _ = Bench.count("row")
        if interactive {
            controls(face)
        } else {
            // One of the map's: only its picture (see SideRow's body).
            face.cornerSpeaker(tab).transition(.row(from: .center))
        }
    }

    private var face: some View {
        ZStack {
            if middleCrossShows {
                // The cross, drawn over this with what takes its press.
                Color.clear
            } else if nav.loading {
                Ring()
            } else if tab.isBlank {
                Image(systemName: "plus.magnifyingglass")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(live ? Palette.ink : Palette.muted)
            } else {
                // The strip shows what the rows with titles would, letters
                // or icons; icons only has always shown icons.
                Mark(icon: layout.narrowStrip && prefs.glyph == .letters ? nil : tab.icon, letter: tab.monogram, size: 16)
                    .opacity(live || hovering ? 1 : 0.85)
                    .stepsBack(pointsAtCross && crossShows)
            }
        }
        .modifier(NumberInPlace(numbers: browser.tabNumbers, id: tab.id, on: interactive && !middleCrossShows))
        .frame(width: Metrics.iconTile, height: Metrics.iconTile)
        .overlay {
            if closable && middle {
                // No larger than this: the tile's corner is still the tab's.
                let side: CGFloat = 22
                TabCross(shown: middleCrossShows, symbol: browser.putsAway(tab) ? "minus" : "xmark",
                         key: CrossKey(side: side, corner: 7), over: $pointsAtCross) { down in
                    CloseClick(armed: middleCrossShows, pressing: { down.wrappedValue = $0 }, act: close)
                        .frame(width: side, height: side)
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            if tab.recording {
                Circle()
                    .fill(Palette.recording)
                    .frame(width: 6, height: 6)
                    .overlay(Circle().strokeBorder(Palette.ground, lineWidth: 1))
                    .padding(4)
                    .allowsHitTesting(false)
            } else if tab.capture.camera == .active || tab.capture.microphone == .active {
                // The camera or the microphone live (CaptureSign.swift).
                CaptureDot(tab: tab)
            } else if let page = peek {
                PeekBadge(page: page, size: 12).padding(1)
            }
        }
        .background { if interactive, !half { browser.warmth(on: tab.id) } }
        .background { if !half { ground.animation(Motion.quick, value: live) } }
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Palette.ring, lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
        .animation(Motion.quick, value: nav.loading)
        .animation(Motion.quick, value: speaker)
        .animation(Motion.quick, value: tab.recording)
    }

    private func controls(_ content: some View) -> some View {
        content
        .modifier(Give(pressed: pressed && prefs.tabsGive))
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .modifier(TabPress(enabled: !pickedAmongOthers, active: live, selected: $selectedOnPress, pressing: $pressed) {
            browser.clearTabSelection()
            browser.select(tab)
        })
        // Only after the dwell, and in the corner, so neither picking a
        // tile nor a click for its address can close it. Over the press
        // (TabPress), not under it: under it, pressing a tab behind's cross
        // brought that tab to the front before closing it. On a tab behind
        // only while the pointer is there: a long column would otherwise
        // hold one for every tile.
        .overlay(alignment: .topLeading) {
            if closable && !middle && (live || awaitsCross) { cross }
        }
        .modifier(OneClick(double: live) {
            guard !selectedOnPress, TabClick.flags.intersection([.command, .shift, .option]).isEmpty else { return }
            browser.clearTabSelection()
            // The tile you're on has no room for its address: a click opens
            // the field over the page, as ⌘L does in this column.
            if live { browser.beginTabEdit(tab) } else { browser.select(tab) }
        })
        .modifier(ModifiedTabClick { browser.extendTabSelection(to: tab, modifiers: $0) })
        .modifier(OptionClick { browser.optionClick(tab) })
        .cornerSpeaker(tab)
        .overlay { MiddleClick(tap: true, drop: prefs.splitView && !half ? (browser, tab) : nil, act: close) }
        .onHover { over in hovering = over }
        // Begun again for another tab in this tile, and for one just picked:
        // the second of two quick clicks must not meet its cross.
        .task(id: CrossWait(tab: tab.id, live: live, waits: awaitsCross)) {
            guard awaitsCross else { dwelledOn = nil; overCross = false; return }
            guard !dwelled else { return }
            await Self.dwell()
            if !Task.isCancelled { dwelledOn = tab.id }
        }
        .onAppear {
            Bench.rowAppeared(tab.id, hover: { hovering = $0 })
            IconTiles.appeared(tab.id, tile: me)
        }
        .onDisappear {
            Bench.rowDisappeared(tab.id)
            IconTiles.gone(tab.id, tile: me)
        }
        // Another space's tab come into this tile (Browser.rowKey): the
        // tile is the same, where it is too, and now stands for that tab.
        .onChange(of: tab.id) { was, now in
            let frame = IconTiles.frame(of: me)
            Bench.rowDisappeared(was)
            IconTiles.gone(was, tile: me)
            Bench.rowAppeared(now, hover: { hovering = $0 })
            IconTiles.appeared(now, tile: me)
            if let frame { IconTiles.seen(now, tile: me, frame: frame, tip: tip) }
        }
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { frame in
            IconTiles.seen(tab.id, tile: me, frame: frame, tip: tip)
        }
        .onChange(of: tip) { _, tip in
            if let frame = IconTiles.frame(of: me) { IconTiles.seen(tab.id, tile: me, frame: frame, tip: tip) }
        }
        // A tile has no address to open: its card hangs from it (ideas 1081, 1118).
        .modifier(SiteCardPanel.Square(id: tab.id))
        // The title, after the system's tooltip delay. Nothing else comes
        // out under the pointer: no title sliding out, no column widening.
        .help(tip)
        // The host as in the tooltip, there being no room to show it.
        .modifier(SpokenTab(tab, in: browser, live: live, half: half, rest: AtRest.said(tab.restAddress, always: true),
                            peeked: peek != nil, close: close))
        .contextMenu { TabMenu(browser: browser, tab: tab, close: close) }
        .animation(nil, value: hovering)
        .animation(Motion.quick, value: crossShows)
        .transition(.row(from: .center))
    }

    /// What the wait for the corner's cross is for.
    private struct CrossWait: Equatable {
        let tab: Tab.ID
        let live: Bool
        let waits: Bool
    }

    /// Put away rather than closed, in a group (Browser.closeTab).
    private var cross: some View {
        // Past the tile's corner, so a disc of its own and not a key set
        // into the tile.
        TabCross(shown: crossShows, symbol: browser.putsAway(tab) ? "minus" : "xmark", glyph: 6.5, weight: .bold,
                 key: CrossKey(side: Self.crossFrame.width, corner: Self.crossFrame.width / 2),
                 ground: Palette.ground, edge: Palette.hairline, over: $pointsAtCross) { down in
            CloseClick(armed: crossShows, pressing: { down.wrappedValue = $0 }, act: close)
                .frame(width: Self.crossFrame.width, height: Self.crossFrame.height)
        }
        .frame(width: Self.crossFrame.width, height: Self.crossFrame.height)
        .contentShape(Circle())
        .onHover { over in overCross = over && dwelled }
        .offset(x: Self.crossFrame.minX, y: Self.crossFrame.minY)
    }

    @ViewBuilder
    private var ground: some View {
        if live {
            LiveGround()
                .modifier(LiveTurn())
        } else if selected {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(greys.wash).transition(.resting)
        } else if hovering {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(greys.hover).transition(.resting)
        }
    }
}

extension View {
    /// `tab`'s speaker in the corner of its square or tile. Goes on after the
    /// square's own gestures, as the tile's cross does: under them a press on
    /// the speaker was the square's as well, and took you to the page.
    /// `lift`: how far up the square's own corner is, in a taller view.
    func cornerSpeaker(_ tab: Tab, shown: Bool = true, lift: CGFloat = 0) -> some View {
        let shown = shown && CornerSpeaker.shows(for: tab)
        return overlay(alignment: .bottomTrailing) { if shown { CornerSpeaker(tab: tab).padding(.bottom, lift) } }
            .animation(Motion.quick, value: shown)
    }
}

/// The speaker of a tile: small, in its bottom corner, on a disc of the
/// column's ground so it reads over any mark. A press mutes or unmutes, and
/// does nothing else: it answers the pointer itself, a button on a square
/// that is one too. A pinned square wears it as well, in the column and
/// across the top (idea 1328).
struct CornerSpeaker: View {
    @ObservedObject var tab: Tab
    @State private var hovering = false

    /// Whether a tile or a square of `tab` wears it: its page plays sound,
    /// or was muted, and isn't on its way (the ring has the place then).
    static func shows(for tab: Tab) -> Bool { !tab.loading && (tab.noisy || tab.muted) }

    var body: some View {
        Button(action: tab.toggleMute) {
            Image(systemName: tab.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.system(size: 6.5))
                .foregroundStyle(hovering ? Palette.ink : Palette.muted)
                .frame(width: 13, height: 13)
                .background(hovering ? Palette.fillHover : .clear, in: Circle())
                .background(Palette.ground, in: Circle())
                .overlay(Circle().strokeBorder(Palette.hairline, lineWidth: 0.5))
                .contentShape(Circle())
        }
        // As small to land on as it is drawn: the tile around it is the
        // tab's own press.
        .buttonStyle(Gives(to: 0.85, dims: false))
        .hovers($hovering)
        .accessibilityLabel(tab.sound.says)
        .help(tab.sound.says)
        .offset(x: 3, y: 3)
    }
}

/// A split as one tile: its marks, one over the other — two to four —
/// inside one edge. Each half is pressed on its own, as a half of a split's
/// row is.
struct IconPair: View {
    @ObservedObject var browser: Browser
    @ObservedObject var prefs: Preferences
    /// Its pages, in order. Each half watches its own.
    let pages: [Tab]
    let live: Bool
    var focusedID: Tab.ID? = nil
    let interactive: Bool
    /// The split's own name (TabSplit.name), said with each page's title.
    var name: String? = nil

    @Environment(\.greys) private var greys
    /// Carried and about to come apart: the half that stays dims.
    @ObservedObject private var separation = PairSeparation.shared

    private var focused: Tab.ID? { live ? (focusedID ?? browser.activeID) : nil }
    private var first: Tab.ID? { pages.first?.id }
    private var last: Tab.ID? { pages.last?.id }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(pages) { tab in half(tab) }
        }
        .animation(Motion.quick, value: separation.leaving)
        .background {
            // The split's own ground, lighter than the live grey that sits on
            // the half the keys go to.
            Group {
                if live {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(greys.wash).modifier(LiveTurn())
                } else {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(greys.tile).transition(.resting)
                }
            }
            .animation(Motion.quick, value: live)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Palette.hairline, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .onAppear { if interactive && Store.testing, let first, let last { IconTiles.pairs[first] = last } }
        .onDisappear {
            if interactive && Store.testing, let first, let last, IconTiles.pairs[first] == last { IconTiles.pairs[first] = nil }
        }
        // Another space's pair come into this place (Browser.rowKey).
        .onChange(of: [first, last]) { was, now in
            guard interactive && Store.testing else { return }
            if let a = was[0], let b = was[1], IconTiles.pairs[a] == b { IconTiles.pairs[a] = nil }
            if let a = now[0], let b = now[1] { IconTiles.pairs[a] = b }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name ?? "Split tabs")
    }

    private func half(_ tab: Tab) -> some View {
        IconTile(browser: browser, prefs: prefs, tab: tab, live: focused == tab.id,
                 close: { browser.closeTab(tab) }, interactive: interactive, half: true, splitName: name)
            .opacity(separation.leaving.map { leaving in leaving != tab.id && pages.contains { $0.id == leaving } } == true ? 0.35 : 1)
            .background {
                ZStack {
                    if focused == tab.id {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(greys.pinLive)
                            .padding(2)
                            .modifier(LiveTurn())
                    }
                }
                .animation(Motion.quick, value: focused)
            }
    }
}

/// A group in the column of icons: its first letter, small, where the row
/// had its name — pressed to fold or unfold it, the name in its tooltip,
/// its menu and drop as the heading's (GroupHeading).
struct IconGroupBracket: View {
    let folded: Bool

    var body: some View {
        // The bracket down the tiles' leading edge, from the heading to the
        // last of them: thin, the hairline's grey a little darker.
        Capsule()
            .fill(Palette.bracket)
            .frame(width: 2)
            .opacity(folded ? 0 : 1)
            .allowsHitTesting(false)
    }
}
