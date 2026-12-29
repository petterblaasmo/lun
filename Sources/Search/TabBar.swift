import Combine
import SwiftUI

/// The only chrome there is. Titles, one of them in a grey pill, and the pill
/// slides from the tab you left to the tab you picked rather than blinking out
/// of one and into the other.
struct TabBar: View {
    /// The room kept at the start for the window's buttons: none to speak of
    /// in full screen, where macOS takes them away (idea 184).
    private var lights: CGFloat { browser.fullScreen ? 12 : Metrics.lights }

    @ObservedObject var browser: Browser
    /// Where this window has its tabs (#502).
    private var layout: TabLayout { browser.layout }

    /// The live tab's glass, when it is glass (LiquidTab.swift).
    @StateObject private var lens = LensPanes()
    /// The height the tabs and the bar's buttons take, centred in the bar:
    /// above and below it the bar is title bar (see DragStrip.band).
    @MainActor static var band: CGFloat { Shared.prefs.cards ? Metrics.standingTab : 30 }

    /// Which tab is under the hand, where it started, and how far it has come.
    @State private var landing = false
    @State private var groupFrames: [UUID: GroupDropFrame] = [:]
    @State private var looseFrames = LooseFrames()
    /// A tab of the run is being carried along it (see Carried).
    @State private var carrying = false
    /// A tab carried along its run, and the place it would land there: the
    /// others make way by sliding over (stripShift), and the run is moved
    /// once, when it is let go. Moved at every tab it passed, each crossing
    /// published the window and laid it all out again.
    @State private var stripPlace: StripPlace?
    @State private var plussed = false
    /// What stands before the tabs besides the space's dot: the helm when
    /// it leads, the profile's badge once there are several profiles, and
    /// the address when it is in sight. The badge was left out, and the row
    /// was laid out 28 points wider than the window gave it.
    private var leading: CGFloat {
        (helmLeads ? Metrics.helm(browser.layout) - 8 + Metrics.tabGap : 0)
            + (browser.prefs.showsProfileDoor ? ProfileBadge.width + Metrics.tabGap : 0)
    }
    /// Back, forward and reload by the lights, when asked; with the address in
    /// a row of its own they are there, before it (AddressRow).
    private var helmLeads: Bool { browser.prefs.navigationLeft && browser.prefs.helmDoors > 0 && !browser.showsAddressRow }
    /// The space's name, as wide as it is drawn.
    @State private var spaceWidth: CGFloat = 0
    /// The tabs stand on the page's card rather than lying in the bar.
    private var stands: Bool { browser.standsOnCard }
    /// How much wider the run's tabs were laid out than they were worked out
    /// to be (see `measures`).
    @State private var unaccounted: CGFloat = 0
    /// How wide the doors at the far end are, extension buttons included.
    @State private var doors: CGFloat = 0
    /// The space whose run was last brought to its tab: another one is a
    /// space coming in, not a tab picked (see reveal).
    @State private var revealedSpace: UUID?
    /// The width the tabs had when one was closed from the row. The ones
    /// left keep it for a moment, so the next cross comes to where the last
    /// one was and tabs can be closed one after another without chasing it
    /// (see hold). Made wide again once the closing stops.
    @State private var held: CGFloat?
    @State private var holding = 0

    var body: some View {
        let _ = Bench.count("tabbar")
        // A GeometryReader is only here to measure the width. Its content is
        // put in a stack of its own and told to fill it: left to itself a
        // reader pins whatever it holds to the top corner, which is the row
        // riding at the very top of the strip while the traffic lights centre
        // themselves halfway down it.
        GeometryReader { geo in
            // The row's measures, worked out once for the whole body: asked
            // for wherever they were needed, each a walk of the whole row,
            // they were worked out nine times over on every redraw.
            let row = measures(in: geo.size.width)
            ZStack(alignment: .leading) {
                // The empty half of the strip is what you grab to move the
                // window; the tabs keep the run they sit on, and the buttons
                // theirs, only as tall as they are: above and below them is
                // title bar too.
                DragStrip(reserved: lights + dot + leading + (making ? min(NewSpaceCard.wide, row.room) : row.run) + Metrics.tabGap + Metrics.plusWidth, trailing: doors + 12,
                          band: making ? nil : TabBar.band, onDoubleClick: browser.newTab,
                          menu: { [weak b = browser] in b.map { ColumnMenu.make(for: $0, strip: true) } })
                // And the corner the lights sit in, which is title bar too —
                // with the stretch past the plus a full row still keeps
                // (Metrics.tabRowHold), where to take hold when tabs fill it.
                DragStrip()
                    .frame(width: lights)

                HStack(spacing: Metrics.tabGap) {
                    // Back, forward and reload by the lights, when asked.
                    if helmLeads { Helm(browser: browser) }
                    // The space on screen, first, when there are spaces.
                    // Above the tabs, for the name it shows over them a moment
                    // after a switch.
                    // The profile, once there is more than one (see Profiles.swift).
                    if browser.prefs.showsProfileDoor { ProfileBadge(browser: browser) }
                    if browser.isPrivate {
                        PrivateMark()
                            .padding(.trailing, 4)
                            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { spaceWidth = $0 }
                    } else if browser.prefs.usesSpaces {
                        SpaceName(browser: browser)
                            .padding(.trailing, 4)
                            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { spaceWidth = $0 }
                            .zIndex(1)
                    }

                    // The tabs, in a run of their own. While they fit, it is
                    // exactly as wide as they are and nothing about the row
                    // changes. Past what the window holds at their narrowest
                    // it takes the room there is and scrolls inside its own
                    // edges — never under the lights, never over the doors —
                    // keeping the tab you are on in view.
                    // The spaces, one above the other: up or down over the bar
                    // and the next one's tabs come in as these go, with nothing
                    // between them (see SpaceSwipe). Past the last, a new one.
                    ZStack(alignment: .leading) {
                        if making {
                            NewSpaceCard(browser: browser, inline: true, room: row.room)
                                .fixedSize()
                                .modifier(SwipeShift(offset: browser.spaceSwipeOffset))
                        } else {
                            ScrollViewReader { reader in
                                ScrollView(.horizontal, showsIndicators: false) {
                                    // Every tab's width, worked out once for the run
                                    // rather than by every tab: each working-out walks
                                    // the whole row, group by group, and with 300 tabs
                                    // asking one after another a redraw of the strip
                                    // took over a second.
                                    let each = row.each
                                    HStack(spacing: Metrics.tabGap) {
                                        if browser.prefs.usesTabGroups {
                                            let pins = browser.displayedTabs.filter { $0.pin != nil }
                                            let pinSteps = steps(pins, each: each)
                                            ForEach(Array(pins.enumerated()), id: \.element.id) { index, tab in
                                                topTab(tab, index: index, steps: pinSteps,
                                                       group: nil, strip: geo.size.width, each: each)
                                            }
                                            if pinLine { PinLine() }
                                            let ungrouped = browser.displayedTabs.filter { $0.pin == nil && browser.group(of: $0) == nil }
                                            // Groups inside groups are drawn flat across the
                                            // top, each its own band in the row's order; one
                                            // inside a folded group isn't drawn (shownTabGroups).
                                            let shownGroups = browser.shownTabGroups
                                            let spaced = GroupBand.spaced(shownGroups, looseAfter: !ungrouped.isEmpty)
                                            ForEach(shownGroups) { group in
                                                let members = browser.visibleTabs(in: group)
                                                // An open group's band, its name
                                                // to its last tab (GroupBand); a
                                                // folded one is drawn as before.
                                                let banded = !group.collapsed
                                                GroupHeading(browser: browser, group: group,
                                                             horizontal: true, dragSpace: "strip")
                                                    .background {
                                                        if banded {
                                                            GroupBand(group: group, piece: group.id, first: true, last: members.isEmpty)
                                                        }
                                                    }
                                                let memberSteps = steps(members, each: each)
                                                ForEach(Array(members.enumerated()), id: \.element.id) { index, tab in
                                                    topTab(tab, index: index, steps: memberSteps,
                                                           group: group.id, strip: geo.size.width, each: each,
                                                           band: banded ? group : nil, last: index == members.count - 1)
                                                }
                                                if spaced.contains(group.id) { GroupBand.Air() }
                                            }
                                            let ungroupedSteps = steps(ungrouped, each: each)
                                            ForEach(Array(ungrouped.enumerated()), id: \.element.id) { index, tab in
                                                topTab(tab, index: index, steps: ungroupedSteps,
                                                       group: nil, strip: geo.size.width, each: each)
                                            }
                                        } else {
                                            // Drawn before the first tab that isn't a pin,
                                            // rather than by splitting the run in two: the
                                            // index and the places each tab is given are what
                                            // carrying one along the row works from.
                                            let shown = browser.displayedTabs
                                            let firstLoose = shown.firstIndex { $0.pin == nil }
                                            let shownSteps = steps(shown, each: each)
                                            ForEach(Array(shown.enumerated()), id: \.element.id) { index, tab in
                                                if pinLine, index == firstLoose { PinLine() }
                                                topTab(tab, index: index, steps: shownSteps,
                                                       group: nil, strip: geo.size.width, each: each)
                                            }
                                        }
                                    }
                                    .frame(height: TabBar.band)
                                    // What the run's tabs really take, against
                                    // what they were worked out to (see measures).
                                    .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { laid in
                                        let missed = max(0, (laid - content(in: geo.size.width, each: each)).rounded(.up))
                                        if missed != unaccounted { unaccounted = missed }
                                        TabBar.laidOut = laid
                                    }
                                    .environment(\.rowCarrying, carrying)
                                    .onPreferenceChange(GroupDropFrames.self) { groupFrames = $0 }
                                }
                                .scrollDisabled(!row.overflowing)
                                // The run ends where its tabs do, so a tab
                                // carried past either end was cut off there.
                                // Not when it fills the row: its neighbours
                                // would show over the lights and the doors.
                                .scrollClipDisabled(carrying && !row.overflowing)
                                .frame(width: row.run)
                                .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { TabBar.runShown = $0 }
                                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named("strip")) }) { [looseFrames] in looseFrames.run = $0 }
                                // Only as tall as the tabs: a scroll view is
                                // AppKit's, over the strip that moves the
                                // window, and as tall as the bar it took every
                                // press above and below them too.
                                .frame(height: TabBar.band)
                                // The live tab as a pane of Liquid Glass, held
                                // to the run (LiquidTab.swift).
                                .liveLens(browser, panes: lens, spills: .vertical)
                                .onAppear {
                                    revealedSpace = browser.spaceID
                                    reveal(reader, in: geo.size.width)
                                }
                                .onChange(of: row.overflowing) { _, _ in reveal(reader, in: geo.size.width) }
                                .onChange(of: row.overflowing, initial: true) { _, now in TabBar.scrolls = now }
                                // Another space's run comes in on its tab,
                                // not gliding there from where the last was.
                                // The space too: a pin that stays in front into
                                // the next one is the same tab.
                                .onChange(of: [browser.spaceID, browser.activeID]) {
                                    let arrived = revealedSpace != browser.spaceID
                                    revealedSpace = browser.spaceID
                                    reveal(reader, in: geo.size.width, gliding: !arrived)
                                }
                            }
                                .modifier(SwipeShift(offset: browser.spaceSwipeOffset))
                        }
                        // Always there, out of sight above and below, the swipe
                        // only moving them: put there as it set off, the bar
                        // was made over, and the window worked out again where
                        // it can be dragged by, past every tab — up to a tenth
                        // of a second before the row moved. Drawn again only
                        // for the space a slide brings from further along
                        // (beside, Browser.mapDrawn).
                        SwipeSided(side: browser.mapDrawn) { _ in
                            if spaceAt > 0 {
                                page(beside(spaceAt - 1, -1), in: geo.size.width)
                                    .modifier(SwipeShift(offset: browser.spaceSwipeOffset, by: -layout.strip))
                                    .accessibilityHidden(true)
                            }
                            if spaceAt + 1 < browser.spaces.count {
                                page(beside(spaceAt + 1, 1), in: geo.size.width)
                                    .modifier(SwipeShift(offset: browser.spaceSwipeOffset, by: layout.strip))
                                    .accessibilityHidden(true)
                            }
                        }
                        // Past the first and the last, with profiles in one
                        // window, the other profiles' spaces as their windows
                        // have them (Browser.neighbour): crossing to one is
                        // the same slide (SpaceSwipe.leave).
                        SwipeSided(side: browser.besideDrawn) { _ in
                            ForEach([-1, 1], id: \.self) { step in
                                if let other = browser.neighbour(step),
                                   step < 0 ? spaceAt == 0 : spaceAt + 1 == browser.spaces.count {
                                    page(other.row, in: geo.size.width)
                                        .modifier(SwipeShift(offset: browser.spaceSwipeOffset, by: CGFloat(step) * layout.strip))
                                        .accessibilityHidden(true)
                                }
                            }
                        }
                        // The card for a new space, with its field, only while
                        // the fingers bring it.
                        if spaceAt + 1 >= browser.spaces.count, browser.drawsPage(after: spaceAt) {
                            SwipeCard(side: browser.swipeSide, browser: browser, width: row.room, inline: true)
                        }
                    }
                    .frame(width: making ? min(NewSpaceCard.wide, row.room) : row.run, height: layout.strip, alignment: stands && !making ? .bottomLeading : .leading)
                    // Only up and down: a neighbour's row may run wider than this one.
                    .mask(Rectangle().frame(width: 4000, height: layout.strip))

                    // The way to a new page, right after the tabs rather than
                    // at the end of their run, so it is there however far the
                    // run has scrolled. Out of sight until the pointer is up here.
                    Button { browser.launch() } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 12))
                            .foregroundStyle(plussed ? Palette.ink : Palette.muted)
                            .frame(width: 15, height: 15)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 6)
                            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(plussed ? Palette.hover : .clear)
                            )
                    }
                    .buttonStyle(Gives(to: 0.88, dims: false))
                    .accessibilityLabel("New Tab")
                    .shortcutHelp("New Tab", "file.newTab")
                    .hovers($plussed)
                    .padding(.leading, stands ? 4 : 0)

                    Spacer(minLength: 0)

                    // Back, forward, reload, and the bookmarks, at the far end
                    // of the row. The dropdown hangs from the last one.
                    HStack(spacing: Metrics.tabGap) {
                        // A coding agent allowed in this window: its pill and
                        // Stop, here rather than over the page (AgentBanner).
                        AgentStatus(browser: browser, style: .door)
                        AgentDoneStatus(browser: browser, style: .door)
                        // How the last launches went (LaunchNotice).
                        LaunchNoticePill()
                        // A newer Search waiting (UpdateNotice).
                        UpdateNoticePill(prefs: browser.prefs)
                        // A week as the default browser (DefaultForAWeek).
                        DefaultWeekPill(browser: browser, prefs: browser.prefs)
                        // Only while a download is running, and a moment after.
                        FetchDoor(browser: browser, fetches: browser.fetches)
                        // The site controls, Boost first in their card,
                        // where there is no address row under the tabs to
                        // have them (SiteDoor).
                        if !browser.showsAddressRow { SiteDoorHere(browser: browser) }
                        ExtensionSlot(browser: browser, puzzle: !browser.prefs.hidesExtensionsDoor)
                        if !browser.prefs.navigationLeft, browser.prefs.helmDoors > 0, !browser.showsAddressRow {
                            Helm(browser: browser).padding(.trailing, 8)
                        }
                        if !browser.prefs.hidesBookmarksDoor {
                            BookmarkDoor(browser: browser, arrowEdge: .bottom)
                        }
                        Door(icon: "chevron.down", help: "Search Tabs", shortcut: "tabs.search") { browser.summon() }
                    }
                    .background {
                        GeometryReader { box in
                            Color.clear
                                .onAppear { doors = box.size.width }
                                .onChange(of: box.size.width) { _, width in doors = width }
                        }
                    }
                }
                // The traffic lights are the system's. The row starts after
                // them and stays there — nothing here moves to get out of
                // their way, because nothing here was ever in it.
                .padding(.leading, lights)
                .padding(.trailing, 12)
                .coordinateSpace(name: "strip")
                .onGeometryChange(for: CGPoint.self, of: { $0.frame(in: .global).origin }) { [looseFrames] in looseFrames.origin = $0 }
                .overlay(alignment: .topLeading) { StripLandingLine(place: landingLine) }
                .overlay(alignment: .topLeading) {
                    SpringLight(browser: browser) { place in springSpots().first { $0.place == place }?.rect }
                }

                // Above the tabs is title bar too. The run's scroll view is
                // AppKit's and reaches up into the title bar however short
                // it is made, so it took every press there: a strip of its
                // own lies over it, from end to end (#1321).
                if !making {
                    DragStrip()
                        .frame(height: stands ? layout.strip - TabBar.band : (layout.strip - TabBar.band) / 2)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .frame(height: layout.strip)
        .onAppear { SpaceSwipe.shared.start(for: browser) }
        // A link dragged onto the row opens there.
        .onDrop(of: TabsDrop.types, delegate: TabsDrop(browser: browser, landing: $landing, place: groupPlace,
                                                       spot: { point in springSpots().first { $0.rect.contains(point) }?.place },
                                                       group: groupLevel))
        .background {
            ZStack {
                landing ? Palette.hover : Color.clear
                // The space's colour, if it has one, over whatever ground the
                // row lies on: the window's, or the one it brings along when
                // it comes down over the page. On glass the glass wears it.
                if !browser.glassUnder { SpaceWash(browser) }
                if browser.prefs.splitView {
                    SplitDropZone(browser: browser, tab: nil, kind: .strip)
                }
            }
        }
        // Another space's run comes in at once, not tab by tab (see SideBar).
        .transaction(value: browser.spaceID) {
            $0.animation = nil
            $0.disablesAnimations = true
        }
        .animation(Motion.quick, value: landing)
        // As in the column: a pick moves the row only where a folded group
        // shows the tab picked, or opens for it.
        .animation(Motion.glide, value: browser.rowsTurned)
        // The row makes room for the field on the same spring as everything
        // else. Without this the widths changed between one frame and the next
        // and the tabs appeared to jump aside.
        .animation(Motion.glide, value: browser.editingTab)
        .animation(Motion.settle, value: browser.tabs.map(\.id))
    }

    // MARK: - the spaces, one above the other

    private var making: Bool { browser.showsSpaces && browser.makingSpace }

    /// The space drawn beside this one while it moves: the one lying
    /// there, or while one slides in from further along, that one
    /// (SideBar.beside).
    private func beside(_ index: Int, _ side: Int) -> Int {
        guard side == browser.spaceStep, let other = browser.spaceComing,
              let at = browser.spaces.firstIndex(where: { $0.id == other }) else { return index }
        return at
    }

    /// Where the space on screen sits among them: one past the last while
    /// the row for a new one is up.
    private var spaceAt: Int {
        browser.makingSpace ? browser.spaces.count : (browser.spaces.firstIndex { $0.id == browser.spaceID } ?? 0)
    }

    /// Another space's row, drawn with the same pills as this one's so the
    /// two read as one bar while they pass — nothing to press until it is
    /// the one on screen. Past the last, the row for a new space.
    @ViewBuilder
    private func page(_ index: Int, in strip: CGFloat) -> some View {
        if index == browser.spaces.count {
            NewSpaceCard(browser: browser, inline: true, room: room(in: strip))
                .fixedSize()
                .allowsHitTesting(false)
        } else {
            page(browser.arrivingRow(browser.spaces[index].id), in: strip)
        }
    }

    /// A space's row beside this one's, nothing to press.
    @ViewBuilder
    private func page(_ row: Parked, in strip: CGFloat) -> some View {
        let groupsOn = browser.prefs.usesTabGroups
        // Its groups as they were left, folded or not (see Parked.drawn):
        // drawn flat, a folded group's tabs came out for the swipe.
        let (groups, loose) = row.drawn(groupsOn: groupsOn, splitView: browser.prefs.splitView)
        let pins = rowTabs(row.tabs, splits: row.splits).filter { $0.pin != nil }
        let shown = groupsOn ? pins + groups.flatMap(\.tabs) + loose : rowTabs(row.tabs, splits: row.splits)
        let each = width(in: strip, tabs: shown, splits: row.splits)
        let line = TabBar.showsPinLine(shown, groups: groups.count)
        let firstLoose = shown.firstIndex { $0.pin == nil }
        // Only the tabs there is room for, and a couple more: the rest
        // run on past the window's edge. All of a long space's made,
        // each swipe's start held the row still for up to a fifth of a
        // second.
        let fit = Set(shown.prefix(Int((strip / max(each + Metrics.tabGap, 1)).rounded(.up)) + 2).map(\.id))
        let pinsShown = pins.filter { fit.contains($0.id) }
        let groupsShown = groups.filter { $0.tabs.contains { fit.contains($0.id) } }
        let looseShown = loose.filter { fit.contains($0.id) }
        HStack(spacing: Metrics.tabGap) {
            if groupsOn {
                ForEach(pinsShown) { tab in
                    rowItem(tab, in: row.tabs, splits: row.splits, activeID: row.active,
                            width: each, room: strip - lights - 12,
                            height: stands ? TabBar.band : layout.strip, interactive: false)
                }
                if line { PinLine() }
                let spaced = GroupBand.spaced(groupsShown.map(\.group), looseAfter: !looseShown.isEmpty)
                ForEach(groupsShown) { drawn in
                    // The same band as the row on screen (GroupBand).
                    let members = drawn.tabs.filter { fit.contains($0.id) }
                    let banded = !drawn.group.collapsed
                    GroupHeading(browser: browser, group: drawn.group, horizontal: true)
                        .background {
                            if banded { GroupBand(group: drawn.group, piece: drawn.group.id, first: true, last: members.isEmpty) }
                        }
                    ForEach(members) { tab in
                        rowItem(tab, in: row.tabs, splits: row.splits, activeID: row.active,
                                width: each, room: strip - lights - 12,
                                height: stands ? TabBar.band : layout.strip, interactive: false)
                            .background {
                                if banded { GroupBand(group: drawn.group, piece: tab.id, last: tab.id == members.last?.id) }
                            }
                    }
                    if spaced.contains(drawn.group.id) { GroupBand.Air() }
                }
                ForEach(looseShown) { tab in
                    rowItem(tab, in: row.tabs, splits: row.splits, activeID: row.active,
                            width: each, room: strip - lights - 12,
                            height: stands ? TabBar.band : layout.strip, interactive: false)
                }
            } else {
                ForEach(Array(shown.enumerated()).filter { fit.contains($0.element.id) }, id: \.element.id) { index, tab in
                    if line, index == firstLoose { PinLine() }
                    rowItem(tab, in: row.tabs, splits: row.splits, activeID: row.active,
                            width: each, room: strip - lights - 12,
                            height: stands ? TabBar.band : layout.strip, interactive: false)
                }
            }
        }
        .frame(height: stands ? TabBar.band : layout.strip)
        .allowsHitTesting(false)
    }

    /// Brings the tab you are on into view once the run scrolls: at once
    /// when the window first shows it, on the strip's spring when you pick
    /// another. A turn of the run loop later, so the run has been laid out.
    private func reveal(_ reader: ScrollViewProxy, in strip: CGFloat, gliding: Bool = false) {
        guard overflowing(in: strip), let activeID = browser.activeID else { return }
        let id: Tab.ID
        if browser.prefs.splitView, let active = browser.tabs.first(where: { $0.id == activeID }) {
            id = browser.split(for: active)?.left ?? activeID
        } else {
            id = activeID
        }
        DispatchQueue.main.async {
            if gliding {
                withAnimation(Motion.glide) { reader.scrollTo(id) }
            } else {
                reader.scrollTo(id)
            }
        }
    }

    /// `each`: every loose tab's width (see `width(in:)`), worked out once
    /// for the run.
    /// `steps`: every place in the run the tab is carried along (see
    /// `steps(_:each:)`), worked out once for the run as `each` is.
    /// `band`: the open group it is drawn in, whose band it carries a piece
    /// of (GroupBand); `last`, the piece that ends it.
    private func topTab(_ tab: Tab, index: Int, steps: [CGFloat], group: UUID?, strip: CGFloat, each: CGFloat,
                        band: TabGroup? = nil, last: Bool = false) -> some View {
        let pair = browser.prefs.splitView ? browser.split(for: tab) : nil
        let isPairRepresentative = pair?.left == tab.id
        let run = runKey(tab, group: group)
        // A tab of a group shows nothing as it goes: it lands where it is
        // let go (Carried, GroupDropFrames).
        let places = !(browser.prefs.usesTabGroups && group != nil)
        let room = strip - lights - leading - 12
        let height = stands ? TabBar.band : layout.strip
        let shift = stripShift(index, run: run)
        return StripSlot(key: stripKey(tab, pair: pair, index: index, steps: steps, group: group, band: band, last: last,
                                       each: each, room: room, height: height, shift: shift)) {
            rowItem(tab, in: browser.tabs, splits: browser.splits, activeID: browser.markedID,
                    width: each, room: room, height: height, interactive: true)
                .background {
                    if browser.prefs.splitView && !isPairRepresentative {
                        SplitDropZone(browser: browser, tab: tab, kind: .strip)
                    }
                }
                .offset(x: shift)
                .modifier(Carried(index: index, steps: steps, vertical: false,
                                  space: "strip", onDropTab: { source, point in drop(source, at: point) },
                                  groupDestination: { source, point in destination(source, at: point) },
                                  loose: group == nil ? looseFrames : nil,
                                  outside: { lifted in browser.dragOut(tab, at: TabDrag.shared.pointer(in: browser), tearing: lifted) },
                                  browser: browser, tab: tab,
                                  limit: tab.pin == nil ? nil : { browser.pinPlace(tab, at: $0) },
                                  showPlace: places ? { showStripPlace(tab, run: run, from: index, to: $0, steps: steps) } : nil,
                                  holding: { now in
                                      carrying = now
                                      // Called off: the others back where they were.
                                      if !now, stripPlace != nil { withAnimation(Motion.settle) { stripPlace = nil } }
                                  },
                                  home: home) {
                    // In the same move as the run, on the same spring: each tab
                    // given its new place as it gives up the shift that showed
                    // it, and none moves.
                    stripPlace = nil
                    if browser.prefs.usesTabGroups && tab.pin == nil {
                        browser.move(tab, within: group, to: $0)
                    } else {
                        browser.moveDisplayedTab(tab, to: $0, byHand: true)
                    }
                })
                // After Carried: its piece stays where the tab's place is while
                // the tab itself goes with the hand.
                .background {
                    if let band { GroupBand(group: band, piece: tab.id, last: last) }
                }
                .modifier(RecordsItem(id: tab.id))
        }
        .id(tab.id)
    }

    /// What a tab across the top is drawn from that the tab and the settings
    /// don't tell it themselves (see StripKey).
    private func stripKey(_ tab: Tab, pair: TabSplit?, index: Int, steps: [CGFloat], group: UUID?, band: TabGroup?,
                          last: Bool, each: CGFloat, room: CGFloat, height: CGFloat, shift: CGFloat) -> StripKey {
        let paired = pair?.left == tab.id ? pair : nil
        let ids = paired?.tabs ?? [tab.id]
        return StripKey(
            tab: ObjectIdentifier(tab), index: index, steps: steps, shift: shift,
            each: each, room: room, height: height, group: group, band: band, last: last,
            // In the pair's order, not the row's: that is how they are drawn.
            pages: paired.map { $0.tabs.compactMap { id in browser.tabs.first { $0.id == id } }.map(ObjectIdentifier.init) } ?? [],
            splitName: paired?.name,
            focused: browser.markedID.flatMap { ids.contains($0) ? $0 : nil },
            pinned: tab.pin != nil, splitView: browser.prefs.splitView, inPair: pair != nil,
            grouping: browser.prefs.usesTabGroups,
            editing: browser.editingTab.map { ids.contains($0) } ?? false,
            lettering: browser.editingPin == tab.id,
            selected: browser.selectedTabIDs.contains(tab.id),
            pickedAmongOthers: browser.isPickedAmongOthers(tab),
            refusals: browser.refusals)
    }

    /// The run a tab is carried along (Carried's steps): across the top
    /// with groups on, the pins, each group's tabs and the rest apart; with
    /// them off, all one.
    private func runKey(_ tab: Tab, group: UUID?) -> String {
        guard browser.prefs.usesTabGroups else { return "all" }
        if tab.pin != nil { return "pins" }
        return group?.uuidString ?? "loose"
    }

    private func showStripPlace(_ tab: Tab, run: String, from: Int, to: Int, steps: [CGFloat]) {
        let now = from == to || !steps.indices.contains(from)
            ? nil : StripPlace(tab: tab.id, run: run, from: from, to: to, width: steps[from])
        guard now != stripPlace else { return }
        withAnimation(Motion.settle) { stripPlace = now }
    }

    /// How far the tab at `index` of `run` slides over to make way for the
    /// one carried (stripPlace): a place back towards where it was picked
    /// up from, for each tab between there and where it would land.
    private func stripShift(_ index: Int, run: String) -> CGFloat {
        guard let place = stripPlace, place.run == run, index != place.from else { return 0 }
        if place.to > place.from, index > place.from, index <= place.to { return -place.width }
        if place.to < place.from, index >= place.to, index < place.from { return place.width }
        return 0
    }

    /// Each place in a run: a pin's width, a pair's or a tab's, and the gap.
    private func steps(_ run: [Tab], each: CGFloat) -> [CGFloat] {
        let pairs = browser.prefs.splitView
            ? Dictionary(browser.splits.filter { $0.left != $0.right }.map { ($0.left, $0.lines) }, uniquingKeysWith: { first, _ in first })
            : [:]
        return run.map { tab in
            (tab.pin != nil ? Metrics.pinWidth : pairs[tab.id].map { splitItemWidth(base: each, pages: $0) } ?? each) + Metrics.tabGap
        }
    }

    @ViewBuilder
    private func rowItem(
        _ tab: Tab,
        in tabs: [Tab],
        splits: [TabSplit],
        activeID: Tab.ID?,
        width: CGFloat,
        room: CGFloat,
        height: CGFloat,
        interactive: Bool
    ) -> some View {
        let pair = browser.prefs.splitView ? splits.first(where: { $0.left == tab.id }) : nil
        let pages = pair.map { pair in pair.tabs.compactMap { id in tabs.first { $0.id == id } } } ?? []
        if let pair, pages.count >= 2 {
            let editingPair = pages.contains { browser.editingTab == $0.id }
            let pairedWidth = splitItemWidth(base: width, pages: pair.lines)
            let displayedWidth = interactive && editingPair ? min(340, room) : pairedWidth
            SplitTabItem(browser: browser, prefs: browser.prefs, pages: pages,
                         width: displayedWidth, height: height,
                         live: activeID.map { pair.contains($0) } ?? false,
                         focusedID: activeID,
                         interactive: interactive, name: pair.name)
        } else {
            TabPill(browser: browser, prefs: browser.prefs, tab: tab,
                    live: tab.id == activeID, width: width, room: room,
                    close: interactive ? { hold(width); browser.closeTab(tab) } : {})
        }
    }

    /// Keeps the tabs at `width` until half a second passes with nothing
    /// more closed from the row, then lets them take the room again.
    private func hold(_ width: CGFloat) {
        if held == nil { held = width }
        holding += 1
        let ticket = holding
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            guard ticket == holding else { return }
            withAnimation(Motion.settle) { held = nil }
        }
    }

    private func destination(_ tab: Tab, at point: CGPoint) -> GroupDropTarget? {
        guard browser.prefs.usesTabGroups, tab.pin == nil else { return nil }
        return GroupDropFrames.resolve(point, frames: groupFrames, groups: browser.tabGroups,
                                       excluding: tab.id, vertical: false)
    }

    private func drop(_ tab: Tab, at point: CGPoint) {
        if let target = destination(tab, at: point) {
            browser.move(tab, toGroup: target)
        } else if let out = leaving(tab, at: point) {
            browser.move(tab, outOfGroupBefore: out.before)
        }
    }

    /// What a group takes along the row, its name to its last tab.
    private func groupRun(_ group: UUID) -> CGRect {
        groupFrames.values.filter { $0.group == group }.reduce(CGRect.null) { $0.union($1.rect) }
    }

    /// Where a group carried by its name goes, let go at `point` of the row
    /// and not on a name: by how far along the groups it is, as down the
    /// column (SideBar.groupPlace).
    private func groupPlace(_ group: UUID, at point: CGPoint) -> GroupPlace? {
        let spans = browser.shownTabGroups.compactMap { shown -> (group: UUID, run: ClosedRange<CGFloat>)? in
            let run = groupRun(shown.id)
            return run.isNull ? nil : (shown.id, run.minX...run.maxX)
        }
        return GroupTree.landing(of: group, at: point.x, spans: spans, in: browser.tabGroups)
    }

    /// The group whose name or tabs `point` of the row is over.
    private func groupLevel(_ point: CGPoint) -> UUID? {
        browser.shownTabGroups.first { shown in
            let run = groupRun(shown.id)
            return !run.isNull && (run.minX...run.maxX).contains(point.x)
        }?.id
    }

    /// Every tab and group in sight along the row, and where: what a drag
    /// held over it opens, as down the column (SideBar.springSpots).
    private func springSpots() -> [(place: SpringPlace, rect: CGRect)] {
        let tabs = browser.displayedTabs.flatMap { tab -> [(place: SpringPlace, rect: CGRect)] in
            guard let rect = drawnAt(tab.id, group: browser.group(of: tab)) else { return [] }
            return browser.standing(tab.id, at: rect, stacked: false).map { (.tab($0.id), $0.rect) }
        }
        let groups = browser.shownTabGroups.compactMap { group in
            groupFrames[group.id].map { (place: SpringPlace.group(group.id), rect: $0.rect) }
        }
        return (tabs + groups).compactMap { spot in
            let shown = spot.rect.intersection(looseFrames.run)
            return shown.isEmpty ? nil : (spot.place, shown)
        }
    }

    /// Where along the row the line for it stands, in the gap beside a
    /// group; nil where that has scrolled out of sight.
    private func landingLine(_ line: GroupLanding.Line) -> CGPoint? {
        let run = groupRun(line.group)
        let x = line.below ? run.maxX + Metrics.tabGap / 2 : run.minX - Metrics.tabGap / 2
        let seen = x >= looseFrames.run.minX - Metrics.tabGap && x <= looseFrames.run.maxX + Metrics.tabGap
        return seen ? CGPoint(x: x, y: run.midY) : nil
    }

    /// Where an item of the row is drawn along it: a group's tab, or one in
    /// none, as all are with groups off.
    private func drawnAt(_ id: Tab.ID, group: UUID?) -> CGRect? {
        browser.prefs.usesTabGroups && group != nil ? groupFrames[id]?.rect : looseFrames.rects[id]
    }

    /// Where a tab, or one page of a pair, rests on the screen (Carried.home):
    /// nil where it has scrolled out of the row, or left it.
    private func home(_ tab: Tab) -> CGRect? {
        let key = browser.split(for: tab)?.left ?? tab.id
        guard browser.tabs.contains(where: { $0.id == tab.id }),
              let item = drawnAt(key, group: browser.group(of: tab)),
              let rect = browser.standing(key, at: item, stacked: false).first(where: { $0.id == tab.id })?.rect,
              looseFrames.run.minX <= rect.midX, rect.midX <= looseFrames.run.maxX else { return nil }
        return browser.onScreen(rect.offsetBy(dx: looseFrames.origin.x, dy: looseFrames.origin.y))
    }

    private func leaving(_ tab: Tab, at point: CGPoint) -> LooseDrop? {
        guard browser.prefs.usesTabGroups, tab.pin == nil else { return nil }
        let loose = Set(browser.tabs.filter { $0.pin == nil && browser.group(of: $0) == nil }.map(\.id))
        return GroupDropFrames.leaving(point, frames: groupFrames, loose: looseFrames.rects.filter { loose.contains($0.key) },
                                       groups: browser.tabGroups, source: tab.id, vertical: false)
    }

    private struct Measures {
        let each: CGFloat
        let room: CGFloat
        let content: CGFloat
        var run: CGFloat { min(content, room) }
        var overflowing: Bool { content > room + 0.5 }
    }

    /// The run is as wide as its tabs work out to, and what they took past
    /// that once laid out. A group's heading is its name's own width, and
    /// the name measured here could come out narrower than SwiftUI draws it
    /// (another macOS, another font): the run, a few points short, cut its
    /// last tab off flat with its cross out of reach, and since the row
    /// seemed to fit it didn't scroll either (#1295). What was missed is
    /// added, so the run either holds them all or scrolls.
    private func measures(in strip: CGFloat) -> Measures {
        // Never wider than they were held at, nor than the room allows now.
        let each = min(width(in: strip), held ?? .infinity)
        return Measures(each: each, room: room(in: strip), content: content(in: strip, each: each) + unaccounted)
    }

    /// The run's tabs as last laid out, and the run they are shown in, for
    /// the bench.
    static var laidOut: CGFloat = 0
    /// Each group band piece of a row drawn for the bench (GroupBand).
    static var drawnBands: [UUID: GroupBand.Drawn] = [:]
    /// Where each tab of a row drawn for the bench was laid out (RecordsItem).
    static var drawnItems: [UUID: CGRect] = [:]
    /// The tab in front's pill as last drawn, in the window. Test runs only.
    static let liveItems = LivePlaces()
    /// Each title of a row drawn for the bench (RecordsTitle), by its tab's
    /// id and which line: "title" or "rest", the address said at rest.
    static var drawnTitles: [String: DrawnTitle] = [:]
    struct DrawnTitle {
        var text: String
        var size: CGFloat
        var medium = false
        /// Cut in the middle, as a site's name is, rather than at the end.
        var middle = false
        /// Not faded out under the other line.
        var shown = true
        var width: CGFloat = 0
    }
    static var runShown: CGFloat = 0
    static var scrolls = false

    /// The line stands between the pins and the tabs that come and go, and
    /// only with something on both sides of it: at either end of the run it
    /// would be a line around nothing. A group heading counts as something,
    /// since it shows even when its group holds no visible tab.
    static func showsPinLine(_ tabs: [Tab], groups: Int = 0) -> Bool {
        tabs.contains { $0.pin != nil } && (groups > 0 || tabs.contains { $0.pin == nil })
    }

    /// The air after the open groups' bands something follows in this
    /// window's run (GroupBand.Air), for the widths.
    private var bandAir: CGFloat {
        guard browser.prefs.usesTabGroups else { return 0 }
        let loose = browser.displayedTabs.contains { $0.pin == nil && browser.group(of: $0) == nil }
        return CGFloat(GroupBand.spaced(browser.shownTabGroups, looseAfter: loose).count) * GroupBand.Air.space
    }

    /// Whether this window's own run carries the line.
    private var pinLine: Bool {
        TabBar.showsPinLine(browser.displayedTabs,
                            groups: browser.prefs.usesTabGroups ? browser.shownTabGroups.count : 0)
    }

    private func overflowing(in strip: CGFloat) -> Bool {
        measures(in: strip).overflowing
    }

    /// Everything in the run at the width the tabs get — and the address
    /// field's width for a tab being edited, which grows to take it.
    private func content(in strip: CGFloat, each: CGFloat) -> CGFloat {
        let displayed = browser.displayedTabs
        let pinned = CGFloat(displayed.filter { $0.pin != nil }.count)
        let ungrouped = displayed.filter { $0.pin == nil && browser.group(of: $0) == nil }
        let shownGroups = browser.shownTabGroups
        let grouped = shownGroups.flatMap { browser.visibleTabs(in: $0) }
        let looseTabs = browser.prefs.usesTabGroups ? ungrouped + grouped : displayed.filter { $0.pin == nil }
        let loose = CGFloat(looseTabs.count)
        let extra = pairWidthExtra(in: looseTabs, base: each, splits: browser.splits)
        let headers = browser.prefs.usesTabGroups ? CGFloat(shownGroups.count) : 0
        let headingWidth = browser.prefs.usesTabGroups
            ? shownGroups.reduce(CGFloat.zero) { $0 + GroupHeading.width(for: $1.name, numbered: browser.prefs.showsTabShortcuts && $1.collapsed) } : 0
        let shown = Int(pinned + loose + headers)
        var total = pinned * Metrics.pinWidth + loose * each + extra
            + headingWidth + CGFloat(max(0, shown - 1)) * Metrics.tabGap
            + (pinLine ? PinLine.space : 0) + bandAir
        if let id = browser.editingTab, let tab = browser.tabs.first(where: { $0.id == id }) {
            let splitWidth = browser.prefs.splitView ? browser.split(for: tab).map { splitItemWidth(base: each, pages: $0.lines) } : nil
            let oldWidth = splitWidth ?? (tab.pin != nil ? Metrics.pinWidth : each)
            total += min(340, strip - lights - leading - 12) - oldWidth
        }
        return total
    }

    /// The strip, less the lights, the helm when it leads, the plus, the
    /// stretch past it that moves the window (Metrics.tabRowHold), the doors
    /// at the far end and the air around them. The doors are measured;
    /// until they have been, the helm and the bookmarks stand in for them —
    /// unless the helm leads, when nothing at the far end may be a real zero.
    private func room(in strip: CGFloat) -> CGFloat {
        let far = doors > 0 || browser.prefs.navigationLeft || browser.showsAddressRow ? doors : Metrics.helm(browser.layout) + 26
        return max(0, strip - lights - dot - leading - 12 - Metrics.plusWidth - Metrics.tabRowHold - far - 3 * Metrics.tabGap)
    }

    /// What the space's dot takes before the tabs, when there are spaces.
    private var dot: CGFloat {
        browser.showsSpaces || browser.isPrivate ? spaceWidth + Metrics.tabGap : 0
    }

    /// Every loose tab is the same width, so the cross is always in the same
    /// place. Past a dozen or so they start giving ground; too narrow for a
    /// title they show their mark alone (Metrics.tabTitled), down to the
    /// mark and its air. Past that, the run scrolls. The pinned squares take
    /// their room off the top.
    private func width(in strip: CGFloat) -> CGFloat {
        let displayed = browser.displayedTabs
        let ungrouped = displayed.filter { $0.pin == nil && browser.group(of: $0) == nil }
        let shownGroups = browser.shownTabGroups
        let grouped = browser.prefs.usesTabGroups ? shownGroups.flatMap { browser.visibleTabs(in: $0) } : []
        let items = browser.prefs.usesTabGroups ? ungrouped + grouped : displayed
        let pins = displayed.filter { $0.pin != nil }.count
        if browser.prefs.usesTabGroups {
            let count = items.count
            guard count > 0 else { return Metrics.tabWidth }
            let extra = pairWidthExtra(in: items, base: Metrics.tabMinWidth, splits: browser.splits)
            let spent = CGFloat(pins) * Metrics.pinWidth + extra
                + shownGroups.reduce(CGFloat.zero) { $0 + GroupHeading.width(for: $1.name, numbered: browser.prefs.showsTabShortcuts && $1.collapsed) }
                + CGFloat(max(0, pins + count + shownGroups.count - 1)) * Metrics.tabGap
                + (pinLine ? PinLine.space : 0) + bandAir
            return max(Metrics.tabMinWidth, min(Metrics.tabWidth, (room(in: strip) - spent) / CGFloat(count)))
        }
        return width(in: strip, tabs: displayed, splits: browser.splits)
    }

    private func width(in strip: CGFloat, tabs: [Tab], splits: [TabSplit]) -> CGFloat {
        let pinned = CGFloat(tabs.filter { $0.pin != nil }.count)
        let looseTabs = tabs.filter { $0.pin == nil }
        let loose = CGFloat(looseTabs.count)
        guard loose > 0 else { return Metrics.tabWidth }
        let extra = pairWidthExtra(in: looseTabs, base: Metrics.tabMinWidth, splits: splits)
        let spent = pinned * Metrics.pinWidth
            + extra + CGFloat(max(0, tabs.count - 1)) * Metrics.tabGap
            + (TabBar.showsPinLine(tabs) ? PinLine.space : 0)
        return max(Metrics.tabMinWidth, min(Metrics.tabWidth, (room(in: strip) - spent) / loose))
    }

    private func rowTabs(_ tabs: [Tab], splits: [TabSplit]) -> [Tab] {
        guard browser.prefs.splitView else { return tabs }
        // A split's later pages share its first one's place.
        let later = Set(splits.flatMap { $0.tabs.dropFirst() })
        return tabs.filter { !later.contains($0.id) }
    }

    /// A split's item across the top: of two, half again as wide as a tab
    /// and a little more; each page past two adds about two thirds of one.
    /// Under its name (one line of it, TabSplit.lines) as wide as a tab,
    /// with room for its icons.
    private func splitItemWidth(base: CGFloat, pages: Int = 2) -> CGFloat {
        guard pages > 1 else { return max(base, 96) }
        let more = CGFloat(max(0, pages - 2))
        return min(210 + 90 * more, max(136 + 60 * more, base * (1.55 + 0.65 * more)))
    }

    private func pairWidthExtra(in tabs: [Tab], base: CGFloat, splits: [TabSplit]) -> CGFloat {
        guard browser.prefs.splitView else { return 0 }
        let ids = Set(tabs.map(\.id))
        return splits.reduce(CGFloat.zero) { total, pair in
            guard pair.left != pair.right, ids.contains(pair.left) else { return total }
            return total + splitItemWidth(base: base, pages: pair.lines) - base
        }
    }
}

/// On a row drawn off screen for the bench, where a tab of the run was laid
/// out (TabBar.drawnItems); nothing on the window's own row.
private struct RecordsItem: ViewModifier {
    @Environment(\.recordsBands) private var records
    let id: UUID

    func body(content: Content) -> some View {
        if records {
            content.onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named("strip")) }) { rect in
                TabBar.drawnItems[id] = rect
            }
        } else {
            content
        }
    }
}

/// The line between what is kept and what comes and goes, standing up in the
/// strip as the column's own lies across it (see KeepLine in Side.swift). The
/// same hairline grey, as tall as a tab's mark, with the run's gap on either
/// side of it.
struct PinLine: View {
    static let width: CGFloat = 1
    /// What it takes out of the run: itself, and the gap the stack puts
    /// before it. The widths have to count it, or every tab is laid out as
    /// though the line weren't there and the run runs a line's width over.
    static let space: CGFloat = PinLine.width + Metrics.tabGap

    var body: some View {
        Rectangle()
            .fill(Palette.hairline)
            .frame(width: PinLine.width, height: 20)
    }
}

/// Back, forward, reload. They watch the live tab, not the window: whether
/// there is anywhere to go back to is the tab's to say, and it changes with
/// every page. Used here and, beside the traffic lights instead of at the
/// far end of the row, in the sidebar.
struct Helm: View {
    @ObservedObject var browser: Browser
    /// One above the other, for the column of icons.
    var vertical = false
    /// Their symbols, larger than the other doors' 12.5: these three are
    /// pressed the most, and stand by the window's 14 point buttons, where
    /// they looked small (#1361).
    static let symbol: CGFloat = 14.5

    var body: some View {
        if let tab = browser.active {
            Wheel(browser: browser, tab: tab, nav: tab.nav, vertical: vertical)
        } else {
            // Nowhere to go and nothing to reload: the doors stay in place,
            // dimmed as any button that can't be pressed (Door), so the row
            // doesn't shift when a tab arrives.
            Helm.stack(vertical) {
                if !browser.prefs.hidesBack { Door(icon: "chevron.left", size: Helm.symbol) {} }
                if !browser.prefs.hidesForward { Door(icon: "chevron.right", size: Helm.symbol) {} }
                if !browser.prefs.hidesReload { Door(icon: "arrow.clockwise", size: Helm.symbol) {} }
            }
            .disabled(true)
            .allowsHitTesting(false)
        }
    }

    static func stack<Content: View>(_ vertical: Bool, @ViewBuilder _ content: () -> Content) -> some View {
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
        return layout { content() }
    }

    private struct Wheel: View {
        let browser: Browser
        @ObservedObject var tab: Tab
        @ObservedObject var nav: Navigation
        var vertical = false

        var body: some View {
            let back = !tab.isBlank && nav.canGoBack
            let forward = !tab.isBlank && nav.canGoForward
            Helm.stack(vertical) {
                // Each can be hidden in Settings › Appearance (idea 815).
                // ⌘-click or the middle button: that page in a new tab (#722).
                if !browser.prefs.hidesBack {
                    Door(icon: "chevron.left", size: Helm.symbol, help: "Back", shortcut: "tabs.back", held: { Rewind.menu(tab, back: true, in: browser) }) {
                        browser.stepClicked(back: true, from: tab, modifiers: Rewind.held)
                    }
                    .overlay { if back { MiddleClick { browser.openStep(back: true, from: tab, foreground: Rewind.held.contains(.shift)) } } }
                    .disabled(!back)
                }
                if !browser.prefs.hidesForward {
                    Door(icon: "chevron.right", size: Helm.symbol, help: "Forward", shortcut: "tabs.forward", held: { Rewind.menu(tab, back: false, in: browser) }) {
                        browser.stepClicked(back: false, from: tab, modifiers: Rewind.held)
                    }
                    .overlay { if forward { MiddleClick { browser.openStep(back: false, from: tab, foreground: Rewind.held.contains(.shift)) } } }
                    .disabled(!forward)
                }
                // Reload, or stop while it is still coming.
                if !browser.prefs.hidesReload {
                Door(
                    icon: nav.loading ? "xmark" : "arrow.clockwise",
                    size: Helm.symbol,
                    // Stop's ⌘. is the Mac's own, not one of Settings › Shortcuts.
                    help: nav.loading ? "Stop   ⌘." : "Reload",
                    shortcut: nav.loading ? nil : "view.reload"
                ) {
                    if nav.loading { tab.stop() } else { browser.reload() }
                }
                .disabled(!tab.isWeb)
                // The menu's second item is the reason for it: ⇧⌘R has no
                // button. Nothing to offer while the door is Stop.
                .contextMenu {
                    if !nav.loading && tab.isWeb {
                        Button("Reload Page") { browser.reload() }
                            .shortcut("view.reload")
                        Button("Reload Page From Origin") { browser.reload(fromOrigin: true) }
                            .shortcut("view.reloadOrigin")
                    }
                }
                }
            }
            .animation(Motion.quick, value: back)
            .animation(Motion.quick, value: forward)
            .animation(Motion.quick, value: nav.loading)
        }
    }
}

/// Back or Forward held: every page that way, nearest at the top, each with
/// its site's mark, as Safari and Chrome list them. Picking one goes straight
/// there, however many steps away. Read when the menu opens, so it is never
/// a page behind.
@MainActor
enum Rewind {
    /// ⌘-clicked, the page opens in a new tab and this one stays put,
    /// behind or in front with ⇧⌘, as from Back itself (#722).
    static func menu(_ tab: Tab, back: Bool, in browser: Browser? = nil) -> NSMenu? {
        let pages = tab.pages(back: back)
        guard !pages.isEmpty else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        for page in pages {
            let title = page.title.flatMap { $0.isEmpty ? nil : $0 } ?? page.url.host() ?? page.url.absoluteString
            let item = Pick(title: title) { [weak tab, weak browser] in
                guard let tab else { return }
                let flags = held
                if flags.contains(.command), let browser {
                    browser.openFromHistory(page.url, from: tab, foreground: flags.contains(.shift))
                } else {
                    tab.go(to: page)
                }
            }
            item.toolTip = page.url.absoluteString
            if let image = Favicons.shared.cached(for: page.url, shy: tab.shy, account: tab.account)?.copy() as? NSImage {
                image.size = NSSize(width: 16, height: 16)
                item.image = image
            } else {
                item.image = NSImage(systemSymbolName: "globe", accessibilityDescription: nil)
            }
            menu.addItem(item)
        }
        return menu
    }

    /// Whether there is anything to list that way.
    static func any(back: Bool, in browser: Browser) -> Bool {
        browser.active.map { !$0.isBlank && !$0.pages(back: back).isEmpty } ?? false
    }

    /// Show Back History and Show Forward History (#1440): the same menu
    /// from the keys or the address field, the keys going to it at once.
    /// Nothing when there are no pages that way. A turn later, so a field it
    /// was picked in is gone, and the key that asked is done with.
    static func show(back: Bool, in browser: Browser) {
        // The run loop's turn, not the main queue's, which would stand still
        // for as long as the menu is open.
        RunLoop.main.perform {
            MainActor.assumeIsolated {
                guard let opening = opening(back: back, in: browser) else { return }
                opening.menu.popUp(positioning: nil, at: opening.at, in: opening.view)
            }
        }
    }

    /// That menu and where it opens, in the window's content view: under its
    /// button, or, with that hidden or away with the column, in the page's
    /// top left corner.
    static func opening(back: Bool, in browser: Browser) -> (menu: NSMenu, at: NSPoint, view: NSView)? {
        guard any(back: back, in: browser), let tab = browser.active, let window = browser.window, let view = window.contentView,
              let menu = menu(tab, back: back, in: browser)
        else { return nil }
        let button = RightClick.Catcher.shown(back ? "tabs.back" : "tabs.forward", in: window)
        let page = tab.built.flatMap { $0.window === window ? $0 : nil }
        let box = (button ?? page ?? view).convert((button ?? page ?? view).bounds, to: view)
        let left = box.minX + (button == nil ? 12 : 0)
        // Down from the button's foot, or from the page's top.
        let down: CGFloat = button == nil ? 12 : box.height + 4
        return (menu, NSPoint(x: left, y: view.isFlipped ? box.minY + down : box.maxY - down), view)
    }

    /// The keys held with the click being answered: the event's, or the
    /// keyboard's as it is now when there is no event.
    static var held: NSEvent.ModifierFlags {
        (NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags).intersection(.deviceIndependentFlagsMask)
    }

    /// A menu row that runs its own closure, its own target.
    private final class Pick: NSMenuItem {
        private let run: () -> Void

        init(title: String, run: @escaping () -> Void) {
            self.run = run
            super.init(title: title, action: #selector(fire), keyEquivalent: "")
            target = self
        }

        required init(coder: NSCoder) { fatalError() }

        @objc private func fire() { run() }
    }
}

/// A tab's place across the top, made again only when its key changes. The
/// pill in it was left alone already (TabPill's ==), but what is around it
/// was not: a pick made the drag (Carried), the drop zone, the group's band
/// and the layout of every other tab over again, hundreds of them.
private struct StripSlot<Content: View>: View, Equatable {
    let key: StripKey
    @ViewBuilder let content: () -> Content

    static func == (a: StripSlot, b: StripSlot) -> Bool { a.key == b.key }

    var body: some View {
        let _ = Bench.count("stripSlot")
        content()
    }
}

/// Everything topTab reads of the window to draw a tab and to carry it.
/// Something new read there has to be here too, or the tab stays as it was.
/// What it does with a drop holds these and nothing of the row: where the
/// run stands is asked of the Browser as the tab is let go, and the run's
/// name (runKey) is made of `grouping`, `pinned` and `group`.
/// Not here: what the pill, a pair and a group's heading watch for
/// themselves (the tab, the settings), and what comes with the environment.
struct StripKey: Equatable {
    let tab: ObjectIdentifier
    let index: Int
    /// Every place in the run, not how many: a pin put down keeps the count
    /// and moves the rest.
    let steps: [CGFloat]
    /// How far over it makes way for the tab carried (stripShift).
    let shift: CGFloat
    let each: CGFloat
    let room: CGFloat
    /// The band's when the tabs stand on the page's card, else the strip's.
    let height: CGFloat
    let group: UUID?
    /// The group itself, for its colour.
    let band: TabGroup?
    let last: Bool
    let pages: [ObjectIdentifier]
    let splitName: String?
    /// The page marked as the one on screen when it is this one, or either
    /// half of this pair: going from one half to the other changes it too.
    let focused: Tab.ID?
    let pinned: Bool
    let splitView: Bool
    let inPair: Bool
    let grouping: Bool
    let editing: Bool
    let lettering: Bool
    let selected: Bool
    /// Turns when another tab is picked beside it, with nothing else about
    /// this one changed (Browser.isPickedAmongOthers).
    let pickedAmongOthers: Bool
    /// For every tab, not the one being edited alone: one kept from before
    /// would shake the next tab whose address is typed.
    let refusals: Int
}

/// It doesn't watch the Browser, as a row in the column doesn't (SideRow).
private struct TabPill: View, Equatable {
    /// Black or white with alpha, so on a space's colour the pills take its
    /// tint rather than sit on it as grey patches (see Greys).
    @Environment(\.liquidTabs) private var liquid
    @Environment(\.greys) private var greys
    @Environment(\.rowCarrying) private var rowCarrying
    let browser: Browser
    /// Where this window has its tabs (#502).
    private var layout: TabLayout { browser.layout }
    @ObservedObject var prefs: Preferences
    @ObservedObject var tab: Tab
    @ObservedObject var nav: Navigation
    let live: Bool
    let width: CGFloat
    /// How much of the strip there is, for the field that grows over it.
    let room: CGFloat
    let close: () -> Void
    /// Its address being typed in the pill.
    private let editing: Bool
    /// Its letter being changed, pinned.
    private let lettering: Bool
    private let selected: Bool
    /// One of several picked: its press is the hand's, for a drag (TabPress).
    private let pickedAmongOthers: Bool
    /// Bumped when what was typed in a tab can't be gone to (see Shake).
    private let refusals: Int
    /// The peek opened from it, while it is up.
    private let peek: Tab?

    init(browser: Browser, prefs: Preferences, tab: Tab, live: Bool, width: CGFloat, room: CGFloat,
         close: @escaping () -> Void) {
        self.browser = browser
        self.prefs = prefs
        self.tab = tab
        nav = tab.nav
        self.live = live
        self.width = width
        self.room = room
        self.close = close
        editing = browser.editingTab == tab.id
        lettering = browser.editingPin == tab.id
        selected = browser.selectedTabIDs.contains(tab.id)
        pickedAmongOthers = browser.isPickedAmongOthers(tab)
        refusals = browser.refusals
        peek = browser.peek(of: tab)
    }

    /// The close action is left out: it closes the same tab every time.
    static func == (a: TabPill, b: TabPill) -> Bool {
        a.browser === b.browser && a.prefs === b.prefs && a.tab === b.tab && a.live == b.live
            && a.width == b.width && a.room == b.room && a.editing == b.editing
            && a.lettering == b.lettering && a.selected == b.selected
            && a.pickedAmongOthers == b.pickedAmongOthers && a.refusals == b.refusals
            && a.peek === b.peek
    }

    @State private var hovering = false
    /// On the cross itself: the rest of the tab steps back (TabCross).
    @State private var overCross = false
    @State private var shake: CGFloat = 0
    @State private var pressed = false
    /// The press just made picked this tab (TabPress): the release has then
    /// nothing left to do but let the press go.
    @State private var selectedOnPress = false
    private var pinned: Bool { tab.pin != nil && !editing }
    /// Standing on the page's card (TabBar.stands): greys of the frame's own
    /// say so, as the bar is told them.
    private var stands: Bool { greys.lifts }
    /// Too narrow for a title: the site's mark alone, the title in the
    /// tooltip. A cross on something this small would be what a click to
    /// pick the tab lands on, so only the tab you're on, already picked,
    /// wears one, in place of its mark while the pointer is on it, as in
    /// Chrome.
    ///
    /// Too narrow is less room for the title than Metrics.tabTitleRoom,
    /// three letters or so: past that the title was a lone "…" beside the
    /// mark, which said nothing the mark alone doesn't.
    private var compact: Bool { !editing && !pinned && titleRoom < Metrics.tabTitleRoom }
    /// What the title gets: the tab, less its own parts (Metrics.tabFixed),
    /// less the signs before the title that stay while the page does. The
    /// shortcut numbers and the cross under the pointer come and go, and
    /// the tab doesn't change shape for them.
    private var titleRoom: CGFloat {
        var room = width - Metrics.tabFixed
        if tab.isBlank, prefs.glyph != .icons { room += Metrics.tabMark + Metrics.tabSpacing }
        if tab.bench && !tab.agent { room -= Metrics.tabGlyph + Metrics.tabSpacing }
        if tab.shy { room -= Metrics.tabGlyph + Metrics.tabSpacing }
        if tab.recording { room -= Metrics.tabGlyph + Metrics.tabSpacing }
        room -= CGFloat(CaptureSign.count(tab)) * (Metrics.tabGlyph + Metrics.tabSpacing)
        if !tab.blockedPopups.isEmpty { room -= Metrics.tabSign + Metrics.tabSpacing }
        if tab.translation != nil { room -= Metrics.tabSign + Metrics.tabSpacing }
        return room
    }
    /// A speaker to press at the end of the pill: the page plays sound, or
    /// was muted. The ring, while the page is still coming, goes first.
    private var speaker: Bool { !editing && !nav.loading && (tab.noisy || tab.muted) }
    /// Where the page is, said on the tab you're on (Settings › Tabs › Show
    /// the address on the tab you're on).
    /// Where there is room for the site's name beside its lock and port:
    /// a name cut down to "…" says nothing, so the title stands in for it.
    /// A warning is said however little room there is, the lock first.
    private var rest: AtRest? {
        guard live && !editing, let said = AtRest.said(tab.restAddress, always: layout.saysAddressOnTab) else { return nil }
        return said.warns || titleRoom - AtRestLine.besideName(said, size: 12.5) >= Metrics.tabTitleRoom ? said : nil
    }
    private var atRest: Bool { rest != nil }
    /// A grouped tab's page let go (Browser.putAway), or asleep: its icon
    /// dimmed whatever Dim sleeping tabs says, as its row's in the column
    /// is, so a press on its minus is seen to have done something (idea 950).
    private var dim: Bool {
        (prefs.dimsSleepingTabs || browser.group(of: tab) != nil) && tab.asleep && !live && !hovering
    }
    /// Its cross is a minus in a group, as in the column: closing it puts
    /// its page away and leaves the tab (Browser.closeTab). Read here, not
    /// when the row made the pill: the pill isn't made again when the tab
    /// lets its page go, and the cross only shows under the pointer.
    private var crossSymbol: String { browser.putsAway(tab) ? "minus" : "xmark" }
    private var crossHelp: String { browser.putsAway(tab) ? "Put to Sleep" : "Close Tab" }

    /// The cross's key, as tall as the pill or the card's tab leaves room for.
    private var crossKey: CrossKey {
        .fitted(height: stands ? TabBar.band : 28, middle: Metrics.tabTrail + Metrics.tabCloseSlot / 2)
    }

    /// A pinned tab is a square, an edited one is a field, everything else is
    /// its share of what is left.
    private var span: CGFloat {
        if editing { return min(340, room) }
        return pinned ? Metrics.pinWidth : width
    }

    var body: some View {
        Group {
            if pinned {
                Group {
                    if lettering {
                        PinField(browser: browser, tab: tab)
                    } else if nav.loading {
                        // Its page on the way, as a tab's ring says; the
                        // letter or icon comes back once it is there.
                        Ring(size: 11)
                    } else if prefs.glyph == .icons, let icon = tab.icon {
                        Mark(icon: icon, letter: tab.pin ?? "", size: 16, contrast: prefs.highContrastText)
                    } else {
                        Text(tab.pin ?? "")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(colour)
                    }
                }
                .modifier(NumberInPlace(numbers: browser.tabNumbers, id: tab.id, on: !lettering))
                .frame(width: 16, height: 16)
                // What its page counts as waiting (UnreadBadge): a pin shows
                // no title to say it in.
                .pinBadge(prefs.showsPinCounts ? tab.unread : nil, of: tab, shown: !lettering, icon: 16,
                          ring: live ? greys.pinLive : selected ? greys.wash : hovering ? greys.tileHover : greys.tile,
                          under: browser.tabNumbers)
                .padding(.horizontal, 7)
                .padding(.vertical, 6)
                .frame(width: span)
                .overlay(alignment: .topTrailing) {
                    if let peek, !lettering { PeekBadge(page: peek, size: 12).padding(1) }
                }
                .animation(Motion.quick, value: peek?.id)
            } else {
                loose
            }
        }
        .frame(height: stands ? TabBar.band : nil)
        .background { browser.warmth(on: tab.id) }
        .background { ground.animation(Motion.quick, value: live).animation(Motion.quick, value: rowCarrying) }
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Palette.ring, lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
        .modifier(Shake(travel: shake))
        .modifier(Give(pressed: pressed && prefs.tabsGive))
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        // The press brings the tab forward, as a row down the column's does:
        // on the release it was half a click late, which read as a pause on
        // every click, and the give under the hand came before the tab did.
        // A tab picked with ⌘ is the hand's for a drag, not a tab to choose.
        //
        // What is left to the release is the tab already on screen: its
        // address, and nothing at all on a pinned square.
        //
        // The second press of a double-click is the press's own to hear, not
        // a tap counting to two: a view carrying a single tap *and* a double
        // tap has to wait out the system's double-click delay before it can
        // conclude that a click was single — a preference, adjustable up to a
        // second. So each tab carries one click (see PinDouble).
        .modifier(TabPress(enabled: !editing && !lettering && !pickedAmongOthers, active: live,
                           selected: $selectedOnPress, pressing: $pressed, again: { opened in
            // A pin's square only: another tab has no page to go home to.
            guard pinned,
                  PinDouble.goesHome(clicks: 2, live: live, opened: opened, wandered: PinDouble.wandered(tab)) else { return }
            browser.clearTabSelection()
            browser.goHome(tab)
        }) {
            browser.clearTabSelection()
            browser.select(tab)
        })
        .modifier(OneClick(double: false) {
            guard !selectedOnPress, TabClick.flags.intersection([.command, .shift, .option]).isEmpty else { return }
            // A pinned square is already its page: a click on it does no more.
            guard !(live && pinned) else { return }
            browser.clearTabSelection()
            if live { browser.beginTabEdit(tab) } else { browser.select(tab) }
        })
        .modifier(ModifiedTabClick { if !editing { browser.extendTabSelection(to: tab, modifiers: $0) } })
        .modifier(OptionClick { if !editing { browser.optionClick(tab) } })
        // The square is 28 high in the middle of a card's band.
        .cornerSpeaker(tab, shown: pinned && !lettering, lift: stands ? (TabBar.band - 28) / 2 : 0)
        .overlay { MiddleClick(tap: true, act: close) }
        .onHover { hovering = $0 }
        .pinHelp(pinned || compact ? tab.label : "", of: tab)
        .modifier(SpokenTab(tab, in: browser, live: live, editing: editing || lettering, rest: rest,
                            unread: pinned && prefs.showsPinCounts ? tab.unread : nil,
                            peeked: peek != nil, close: close))
        .contextMenu { TabMenu(browser: browser, tab: tab, close: close) }
        .animation(nil, value: hovering)
        .animation(Motion.glide, value: editing)
        .animation(Motion.glide, value: tab.pin)
        .animation(Motion.quick, value: dim)
        .onChange(of: refusals) { _, _ in
            guard editing else { return }
            shake = 0
            withAnimation(Motion.shake) { shake = 1 }
        }
        // Arriving and leaving from the strip rather than from nowhere.
        .transition(.row(from: .leading))
    }

    /// On its icon's corner, not at its end as a row has it: the cross and the
    /// speaker are there, and a narrow tab has no more.
    private var peekOnMark: some View {
        ZStack {
            if let peek { PeekBadge(page: peek, size: 11) }
        }
        .offset(x: 5, y: -4)
        .animation(Motion.quick, value: peek?.id)
    }

    @ViewBuilder
    private var loose: some View {
        if compact {
            ZStack {
                if live && hovering {
                    // The cross, drawn over this with what takes its press.
                    Color.clear
                } else if nav.loading {
                    Ring()
                } else {
                    Mark(icon: prefs.glyph == .icons ? tab.icon : nil, letter: tab.monogram, size: 15, dim: dim,
                         contrast: prefs.highContrastText, globe: prefs.glyph == .icons)
                        .overlay(alignment: .bottomTrailing) { AgentMark(tab: tab) }
                        .overlay(alignment: .topTrailing) { peekOnMark }
                }
            }
            .modifier(NumberInPlace(numbers: browser.tabNumbers, id: tab.id, on: !(live && hovering)))
            .frame(width: 16, height: 16)
            // The cross alone; the rest of the tab still edits its address.
            .overlay {
                if live {
                    TabCross(shown: hovering, symbol: crossSymbol, key: CrossKey(side: 22, corner: 7), over: $overCross) { down in
                        CloseClick(armed: hovering, pressing: { down.wrappedValue = $0 }, act: close)
                            .frame(width: 22, height: 22)
                            .help(crossHelp)
                    }
                }
            }
            .padding(.vertical, 6)
            .frame(width: span)
        } else {
            titled
        }
    }

    private var titled: some View {
        HStack(spacing: Metrics.tabSpacing) {
            if editing {
                TabAddressField(browser: browser)
                    .frame(height: 16)
            } else {
                Group {
                    if !tab.isBlank || prefs.glyph == .icons {
                        Mark(icon: prefs.glyph == .icons ? tab.icon : nil, letter: tab.monogram, size: Metrics.tabMark, dim: dim,
                             contrast: prefs.highContrastText, globe: prefs.glyph == .icons)
                            .overlay(alignment: .bottomTrailing) { AgentMark(tab: tab) }
                            .overlay(alignment: .topTrailing) { peekOnMark }
                    }
                    if tab.bench, !tab.agent {
                        // A script's tab, not yours.
                        Image(systemName: "flask")
                            .font(.system(size: 9))
                            .foregroundStyle(colour.opacity(0.7))
                            .help("Opened by a script")
                    }
                    if tab.shy {
                        // Quiet, and only on the tabs that keep nothing.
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
                    // The camera and the microphone the page has, each to pause
                    // (CaptureSign.swift).
                    CaptureSign(tab: tab, colour: colour)
                    // A window the page asked for was refused (BlockedPopups).
                    PopupSign(browser: browser, tab: tab, colour: colour)
                    // The page is translated (Translate.swift).
                    TranslateSign(tab: tab, colour: colour)
                    TitleAtRest(label: tab.label, rest: rest, shown: atRest, hovering: hovering,
                                size: 13, colour: colour, roomy: false, live: live, record: tab.id)
                }
                .stepsBack(overCross)
            }

            Spacer(minLength: Metrics.tabSpring)

            if !editing { TabNumber(numbers: browser.tabNumbers, id: tab.id) }

            // The speaker, which can be pressed, is at the end of the pill on
            // its own, and one place in under the pointer, beside the cross
            // and clear of its reach.
            HStack(spacing: 0) {
                if speaker {
                    Speaker(tab: tab)
                        .padding(.trailing, hovering ? max(8, crossKey.end - Metrics.tabTrail - Metrics.tabCloseSlot + 2) : 0)
                        .transition(.opacity)
                }

                // Pinned to the right-hand end of the pill, not trailing the title.
                // One slot doing two jobs: the cross when the pointer is here, the
                // ring while the page is still coming, never both.
                ZStack {
                    if nav.loading, !hovering {
                        Ring().transition(.opacity)
                    }
                }
                .frame(width: editing || (speaker && !hovering) ? 0 : Metrics.tabCloseSlot, height: 15)
                .opacity(editing ? 0 : 1)
                // The cross is 15 points across because that is how big it should
                // look. What you have to hit is the whole right-hand end of the
                // tab: an overlay is not laid out, so it can reach past its own
                // frame without moving anything that is.
                //
                // A view of AppKit's own takes the click there, while the
                // cross shows (see CloseClick).
                .overlay {
                    if !editing {
                        let key = crossKey
                        let reach = max(30, key.end + 1)
                        TabCross(shown: hovering, symbol: crossSymbol, key: key, over: $overCross) { down in
                            CloseClick(armed: hovering, pressing: { down.wrappedValue = $0 }, act: close)
                                .frame(width: reach, height: max(28, key.side))
                                .offset(x: (30 - reach) / 2)
                                .help(hovering ? crossHelp : "")
                        }
                    }
                }
                .animation(nil, value: hovering)
                .animation(Motion.quick, value: nav.loading)
            }
        }
        .padding(.leading, Metrics.tabLead)
        .padding(.trailing, editing ? Metrics.tabLead : Metrics.tabTrail)
        .padding(.vertical, 6)
        .frame(width: span, alignment: .leading)
        .animation(Motion.quick, value: speaker)
        .animation(Motion.quick, value: tab.blockedPopups.isEmpty)
        .animation(Motion.quick, value: tab.translation == nil)
    }

    @ViewBuilder
    private var ground: some View {
        if live {
            // The grey fills from the left as you read down the page. It is
            // the one thing in the window that says how far in you are, and
            // it says it without adding anything to the window.
            ZStack(alignment: .leading) {
                // A pinned square among the faint grey of the others: the
                // darker grey the column's live pin wears too. Under a pane
                // of Liquid Glass, the glass is a tab's ground.
                if stands {
                    StandingTab().fill(Palette.ground)
                    // One surface with the page it stands on (DeepUnder).
                    if tab.liesDeep {
                        PageGround(browser: browser).clipShape(StandingTab())
                    }
                } else {
                    Rectangle().fill(pinned ? greys.pinLive : (liquid ? Color.clear : greys.wash))
                }
                // Not on a pinned square, nor a tab down to its mark. Thirty
                // points of grey filling from the left behind a single letter
                // says nothing about anything — it needs the width of a title
                // to read as progress at all.
                if !pinned && !compact && prefs.showsReading {
                    ReadingFill(meter: tab.meter, width: span)
                        .clipShape(StandingTab(radius: stands ? 10 : 0, flares: false))
                }
            }
            .clipShape(StandingGround(stands: stands))
            // Where the tab in front is drawn, for the bench (`agents`'s
            // "live"), as the column's rows record theirs. Test runs only.
            .background {
                if Store.testing {
                    LivePlace(tab: tab.id, places: TabBar.liveItems)
                }
            }
            .modifier(LiveTurn(tab: pinned ? nil : tab.id))
        } else if selected {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(greys.wash)
                .transition(.resting)
        } else if hovering, stands {
            StandingTab(flares: false).fill(greys.hover)
                .transition(.resting)
        } else if hovering {
            // A pin or a mark rests on the tile grey, which the plain hover
            // is fainter than: it takes the step above it instead.
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill((pinned || compact) && !stands ? greys.tileHover : greys.hover)
                .transition(.resting)
        } else if (pinned || compact) && !stands {
            // A letter with nothing behind it reads as debris. A pinned tab
            // keeps a faint ground of its own so the block of them reads as
            // one thing, and a tab down to its mark stands in the same place:
            // the title that said it was a tab is gone, and the same faint
            // grey says it for the mark. The live, selected and hovered
            // grounds above are unchanged, so a mark wears this one only
            // while it is none of those.
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(greys.tile)
                .transition(.resting)
        } else if rowCarrying {
            // So does every tab of the run while one is carried along it: a
            // tab just passed lies half under the one carried, its title at
            // its left under it too, and the half left showing was nothing,
            // so it seemed gone until the hand moved on (#898).
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(greys.tile)
        }
    }

    private var colour: Color {
        if live || prefs.highContrastText { return Palette.ink }
        return hovering ? Palette.ink : greys.muted
    }
}

/// What cuts the live tab's ground: its round corners lying in the bar, and
/// nothing standing on the card, whose curves at the foot are past its frame.
private struct StandingGround: Shape {
    let stands: Bool

    func path(in rect: CGRect) -> Path {
        stands ? Path(rect.insetBy(dx: -20, dy: 0)) : Path(roundedRect: rect, cornerRadius: 10, style: .continuous)
    }
}

/// The address, inside its own tab.
///
/// A field of its own rather than SwiftUI's, for one reason: the system paints
/// selected text as a solid block of accent colour, which over a pale grey pill
/// this size is the loudest thing in the window. Here it is a tenth of the ink.
/// A tab picked up and carried along its row, the others making way as it
/// passes them — across the top or down the column alike.
///
/// The hand's travel is the tab's own: every move of the pointer redraws the
/// one tab being carried, not the whole column or bar around it (with the
/// neighbouring spaces drawn beside it, that was every row and every square
/// of three spaces, each frame, and the tab trailed behind the hand). The row
/// only redraws when the tab actually changes place.
struct Carried: ViewModifier {
    let index: Int
    /// Every place in the row, in its order now: each item's length and the
    /// gap after it. Not one length for all: a pair is two lines tall down
    /// the column and wider than a tab across the top, and a tab carried
    /// past one moves by the pair's length, not its own. Worked out as one
    /// step for everything, the tab jumped a line away from the hand at each
    /// pair it passed, and changed places with it before reaching it.
    let steps: [CGFloat]
    let vertical: Bool
    /// The row's coordinate space, not the tab's: a tab that has just moved
    /// keeps its bearings (see the sidebar's grid).
    let space: String
    var onDrop: ((CGPoint) -> Void)? = nil
    /// A paired item can be picked up from either half; report that source.
    var onDropTab: ((Tab, CGPoint) -> Void)? = nil
    var groupDestination: ((Tab, CGPoint) -> GroupDropTarget?)? = nil
    /// Given to a tab in no group: where it is drawn is kept there, for a
    /// tab carried out of a group to land beside it (#1009), and for one
    /// carried off the row to come back (home).
    var loose: LooseFrames? = nil
    /// Let go outside the window, or lifted off the row (true: out of the
    /// row across the top, or out to the side of the column) and let go
    /// over the page: true when the tab was taken elsewhere — another window, or a new one (see Browser.dragOut).
    var outside: ((_ lifted: Bool) -> Bool)? = nil
    var browser: Browser? = nil
    var tab: Tab? = nil
    /// Carried over another block that would take it — the pins, for a
    /// tab; the tabs, for a pinned row — at this point in the row's space:
    /// true while that block shows where it would land, and the row then
    /// holds its place rather than moving along its own.
    var cross: ((CGPoint) -> Bool)? = nil
    /// Let go (nil: the drag was called off): true when that block took it.
    var land: ((CGPoint?) -> Bool)? = nil
    /// Over that block: faint, so the place it opened shows through.
    var faded = false
    /// The place it would stay in for the one it is carried to: a pin isn't
    /// shown where it won't hold (Browser.pinPlace).
    var limit: ((Int) -> Int)? = nil
    /// Called with the place it would take among its own rows, instead of
    /// `move`: the rows are not moved for it, the place shown where it
    /// would land (SideBar.showPlace), and they move once when it is let go.
    var showPlace: ((Int) -> Void)? = nil
    /// Told when the tab is picked up and when it is put down, called off
    /// or cancelled: the row it is carried along can show its tabs' shapes.
    var holding: ((Bool) -> Void)? = nil
    /// The row's tabs in its order, one for each of `steps`, given where a
    /// tab held lying across another becomes a split with it (see across,
    /// TabJoin): the loose tabs down the column.
    var row: [Tab]? = nil
    /// Where its parent places it down the run (the column's rows, placed
    /// by what their heights add up to: SideBar.loose), set as its top
    /// guide here. Held, it is placed at the hand instead, its place's
    /// spring not followed: nothing of where it is drawn is read, and the
    /// others glide. Without it, an item of a stack, as before: its frame
    /// read every frame while held (the visual effect below), and for the
    /// groups' drop, always.
    var place: CGFloat? = nil
    /// Tells where it is drawn for a tab let go over its group
    /// (GroupDropFrames). Not in the column, which works that out.
    var reportsGroup = true
    /// A tab of a group, with the hand (in `space`) level with its own
    /// group: true while it is carried along it as a loose row is, its
    /// place shown (showPlace) and taken when it is let go, rather than
    /// let go into a group or out of one where the hand is. Without it, a
    /// tab of a group showed nothing until it was let go, and the rows all
    /// moved at once.
    var staysIn: ((CGPoint) -> Bool)? = nil
    /// Where a tab of the row (one of a pair, by itself) rests on the
    /// screen, for the card it is carried as off the row (TabLift): made as
    /// large, held where it was taken, and gone back to. Nil out of sight.
    var home: ((Tab) -> CGRect?)? = nil
    let move: (Int) -> Void

    @State private var held = false
    @State private var from = 0
    /// Where in the row its leading edge was when it was picked up.
    @State private var start: CGFloat = 0
    @State private var travel: CGFloat = 0
    @State private var reordered = false
    /// The place last shown by showPlace, taken when it is let go.
    @State private var shown: Int?
    /// Off the row, with the hand: gone from here (away), and carried by TabLift.
    @State private var lifted = false
    /// Let go off the row and on its way back (TabLift.goHome): its place
    /// is kept empty until it is there.
    @State private var homing = false
    /// Where it was drawn in `space` when it was picked up, read once by the
    /// held item alone, so the others measure nothing as the row scrolls.
    @State private var origin: CGFloat?
    /// True while the drag lasts, and put back by SwiftUI when it is called
    /// off as well as when it ends (see CarryGuard).
    @GestureState private var carrying = false
    @State private var ticket = UUID()
    /// Cancelled with Escape: put down until the hand lets go, not picked
    /// up again by its next move.
    @State private var escaped = false
    /// Held lying across another tab, which shows the split letting go
    /// would make (JoinHint): faint, so that shows through.
    @State private var joining = false

    func body(content: Content) -> some View {
        placed(content)
            // Under the hand exactly. Its place in the row springs when it
            // passes another tab, and the offset springs back the same way —
            // until the next move of the hand cuts the offset's spring short
            // and leaves the place's running: the tab jumped a whole slot and
            // drifted back each time it passed one. Only the others glide.
            .transaction { if held { $0.animation = nil } }
            .zIndex(held ? 1 : 0)
            .carriedShadow(held)
            .opacity(homing || held && lifted ? away : held && (faded || joining) ? 0.4 : 1)
            .animation(nil, value: homing)
            .gesture(
                DragGesture(minimumDistance: 5, coordinateSpace: .named(space))
                    .updating($carrying) { _, carrying, _ in carrying = true }
                    .onChanged { value in
                        if !held {
                            guard !escaped else { return }
                            if homing { TabLift.shared.put(flying: true) }
                            held = true
                            from = index
                            start = Carried.leading(of: index, in: steps)
                            origin = place
                            CarryGuard.open(ticket, end: callOff)
                        }
                        travel = vertical ? value.translation.height : value.translation.width
                        // Asked every move, so the block it left lets go
                        // of it as soon as it is elsewhere.
                        let crossed = cross?(value.location) == true
                        // Over another block, the place it opened there is
                        // the one shown: none among its own rows.
                        if crossed { shown = nil }
                        var splitting = false
                        if let browser, let tab, browser.prefs.splitView {
                            splitting = TabDrag.shared.update(browser: browser, tab: tab,
                                                              translation: value.translation)
                        }
                        // After the update, which works out the half of a
                        // pair that was picked up.
                        lift(at: value.location, after: value.translation)
                        // Told every move, whatever comes of it below: what
                        // it lay across a moment ago is let go of as soon as
                        // it is elsewhere.
                        var onto: Tab?
                        defer {
                            if let browser, let tab, row != nil, browser.prefs.splitView {
                                TabDrag.shared.lies(across: onto, browser: browser, tab: tab)
                            }
                        }
                        if splitting || crossed { return }
                        // A tab of a group, or one over a group, lands where
                        // it is let go (see GroupDropFrames.resolve) rather
                        // than moving along the row as it goes.
                        if let browser, let tab, browser.prefs.usesTabGroups, tab.pin == nil,
                           browser.group(of: tab) != nil || groupDestination?(tab, value.location) != nil,
                           staysIn?(value.location) != true {
                            // The place it had opened among its rows closes:
                            // kept, the gap went on showing a place it would
                            // not land, and letting go moved it there first.
                            if let showPlace, shown != nil {
                                shown = nil
                                showPlace(index)
                            }
                            return
                        }
                        let slot = Carried.slot(at: start + travel, carrying: index, in: steps)
                        let target = limit?(slot) ?? slot
                        // Once for each place passed, whether the rows show
                        // it or move for it, not for each move of the hand.
                        // Off its row (lifted) it passes nobody.
                        if !lifted, target != (shown ?? index) { Touch.tap(.notch) }
                        if let showPlace {
                            shown = target == index ? nil : target
                            showPlace(target)
                        } else if target != index {
                            reordered = true
                            withAnimation(Motion.settle) { move(target) }
                        }
                        // After the move, and with no say in it: the rows
                        // make way when they always did.
                        if !lifted { onto = neighbour(at: start + travel) }
                    }
                    .onEnded { value in
                        escaped = false
                        // Already put down (see callOff): a press that
                        // came after can't be where it was let go.
                        guard CarryGuard.close(ticket) else { return TabLift.shared.put() }
                        // Let go off the row, and nothing took it.
                        var stays = false
                        // ⌥ held as it is let go: wherever the drop below
                        // moves it, a copy goes there instead.
                        let copy = tab.flatMap { tab in browser?.dragCopy(of: tab) }
                        defer { if let copy { browser?.letGo(copy) } }
                        // A place shown among its rows (showPlace), where it
                        // is put down: nothing more of where the hand is.
                        let shownPlace = shown != nil
                        if let browser, let tab, browser.prefs.splitView {
                            let finished = TabDrag.shared.finish(browser: browser, tab: tab)
                            let source = finished.source
                            // Let go over the pins, or out of them: theirs,
                            // before anything else here.
                            let cancelled: Bool
                            if case .cancelled = finished.drop { cancelled = true } else { cancelled = false }
                            let placed = !cancelled && shownPlace
                            if !cancelled { takeShown() }
                            if land?(cancelled ? nil : value.location) != true {
                                switch finished.drop {
                                case .stage(let target, let edge):
                                    browser.pair(source, with: target, at: edge)
                                case .onto(let target):
                                    // The split stands where the tab it was
                                    // let go on is, the carried one after it
                                    // (Browser.pair).
                                    browser.pair(source, with: target, onLeft: false)
                                case .strip(let target):
                                    if let destination = groupDestination?(source, value.location) {
                                        // Resolve before detaching: the old pair still owns its frame.
                                        browser.move(source, toGroup: destination, detaching: true)
                                    } else {
                                        browser.dropTabIntoStrip(source, before: target)
                                    }
                                case .outside:
                                    stays = !browser.dragOut(source, at: finished.point, tearing: lifted)
                                    if stays, !placed {
                                        if let onDropTab { onDropTab(source, value.location) }
                                        else if source.id == tab.id { onDrop?(value.location) }
                                    }
                                case .cancelled:
                                    stays = true
                                    if reordered { move(from) }
                                }
                            }
                        } else if takeShown(), land?(value.location) != true {
                            stays = outside?(lifted) != true
                            if stays, !shownPlace {
                                if let onDropTab, let tab { onDropTab(tab, value.location) }
                                else { onDrop?(value.location) }
                            }
                        }
                        if stays { goHome() } else { TabLift.shared.leave() }
                        withAnimation(Motion.settle) {
                            held = false
                            travel = 0
                            reordered = false
                        }
                        shown = nil
                    }
            )
            .onChange(of: carrying) { _, now in if !now { callOff() } }
            .onChange(of: held) { _, now in
                holding?(now)
                if !now {
                    lifted = false
                    joining = false
                }
            }
            // Its row gone with the button still down, by closing it or by
            // the drop itself: nothing here will hear the rest of the drag.
            .onDisappear { if lifted || homing { TabLift.shared.put(flying: homing) } }
            .onReceive(TabJoin.shared.$shown) { shown in
                guard row != nil, held || joining else { return }
                let mine = tab.map { TabDrag.shared.source(of: $0) ?? $0 }?.id
                let now = held && shown != nil && shown?.sourceID == mine
                if now != joining { joining = now }
            }
            .onReceive(TabDrag.shared.$cancelledID) { id in
                guard id == tab?.id, held else { return }
                CarryGuard.close(ticket)
                escaped = true
                goHome()
                if let tab { TabDrag.shared.callOff(tab) }
                _ = land?(nil)
                if reordered { move(from) }
                held = false
                travel = 0
                reordered = false
                shown = nil
            }
    }

    /// Placed by its parent (place): at its place, or held, at its place
    /// when it was picked up plus the hand's travel. Otherwise in a stack:
    /// moved by what it has travelled, less the ground its new place has
    /// given it, read from where it is drawn.
    @ViewBuilder
    private func placed(_ content: Content) -> some View {
        if let place {
            // Held, it is moved off its place, not laid out at the hand: as
            // its guide, carried up into the pins it was laid out above the
            // rows, the column grew to hold it, and it stayed under the pins
            // with a gap below it that grew with the hand.
            content
                .offset(y: held ? (origin ?? place) + travel - place : 0)
                .alignmentGuide(.top) { _ in -place }
        } else {
            tracked(content)
        }
    }

    private func tracked(_ content: Content) -> some View {
        // What it has travelled, less the ground its new place has already
        // given it: until its origin is read, the frame after pick-up, before
        // it has gone anywhere.
        let shift = held ? travel - (Carried.leading(of: index, in: steps) - start) : 0
        return content
            // Always attached and asked only while held. A reader added under
            // the hand at pick-up changed the view and called the drag off
            // (RowCarryTests' pair carry failed 8 of 8, 2026-11-07).
            .onGeometryChange(for: CGFloat?.self, of: { [held, vertical, space] proxy in
                guard held else { return nil }
                let frame = proxy.frame(in: .named(space))
                return vertical ? frame.minY : frame.minX
            }) { drawn in
                if origin == nil, let drawn { origin = drawn }
            }
            // Its place springs when it passes another tab, so the ground the
            // place has given it is where the place is drawn this frame, not
            // where the spring will end. Taken from the end, the tab fell a
            // place behind the hand at every tab it passed and drifted back.
            .visualEffect { [held, origin, travel, shift, vertical, space] content, proxy in
                var moved = shift
                if held, let origin {
                    let frame = proxy.frame(in: .named(space))
                    moved = origin + travel - (vertical ? frame.minY : frame.minX)
                }
                return content.offset(x: vertical ? 0 : moved, y: vertical ? moved : 0)
            }
            .onGeometryChange(for: CGRect?.self, of: { [keeps = loose != nil, space] proxy in
                keeps ? proxy.frame(in: .named(space)) : nil
            }) { rect in
                if let loose, let tab, let rect { loose.rects[tab.id] = rect }
            }
            .background {
                if reportsGroup, let browser, let tab, browser.prefs.usesTabGroups, let group = browser.group(of: tab) {
                    GeometryReader { geometry in
                        Color.clear.preference(key: GroupDropFrames.self,
                            value: [tab.id: GroupDropFrame(group: group, tab: tab.id,
                                                         rect: geometry.frame(in: .named(space)))])
                    }
                }
            }
    }

    /// Where the item at `index` starts in the row: the places before it.
    static func leading(of index: Int, in steps: [CGFloat]) -> CGFloat {
        steps.prefix(max(0, index)).reduce(0, +)
    }

    /// The place for the item at `index` with its leading edge at `edge`:
    /// past a neighbour once it has come half that neighbour's place, going
    /// either way. With every place the same, that is a move each half step,
    /// as it always was; a pair is passed at its middle, not after a tab's
    /// length.
    static func slot(at edge: CGFloat, carrying index: Int, in steps: [CGFloat]) -> Int {
        guard steps.indices.contains(index) else { return index }
        var others = steps
        others.remove(at: index)
        var slot = index
        var before = leading(of: slot, in: others)
        while slot < others.count, edge > before + others[slot] / 2 {
            before += others[slot]
            slot += 1
        }
        while slot > 0, edge < before - others[slot - 1] / 2 {
            slot -= 1
            before -= others[slot]
        }
        return slot
    }

    /// The neighbour the item at `index`, its leading edge at `edge`, lies
    /// across: its place among the others (the row without the carried one)
    /// and whether it is the one after. Nil round each resting place.
    ///
    /// A carried item is never over the middle of another: a neighbour makes
    /// way once the carried one has come half its length (see slot), and is
    /// then half under it from the other side. So the way from one resting
    /// place to the next is in three: the first of it and the last move the
    /// item and nothing else; the middle `share`, where it lies across half
    /// the neighbour or nearly, on either side of where that one makes way,
    /// is where letting go can put the two together (TabJoin). `holding`:
    /// the place already shown, kept for `slack` points more.
    ///
    /// It reads where the item is and has no say in `slot`.
    static func across(at edge: CGFloat, carrying index: Int, in steps: [CGFloat],
                       share: CGFloat = TabDrag.acrossShare, holding: Int? = nil,
                       slack: CGFloat = TabDrag.acrossSlack) -> (place: Int, after: Bool)? {
        guard steps.indices.contains(index) else { return nil }
        var others = steps
        others.remove(at: index)
        let slot = slot(at: edge, carrying: index, in: steps)
        // How far it is from its resting place, towards the one after.
        let away = edge - leading(of: slot, in: others)
        let after = away > 0
        let place = after ? slot : slot - 1
        guard others.indices.contains(place) else { return nil }
        // How far it goes before that neighbour makes way.
        let reach = others[place] / 2
        let from = reach * (1 - share) - (holding == place ? slack : 0)
        return abs(away) >= from ? (place, after) : nil
    }

    /// The tab the carried one lies across with its edge at `edge` (see
    /// across): of a split, the page nearest it, which it would go beside.
    private func neighbour(at edge: CGFloat) -> Tab? {
        guard vertical, let row, let browser, row.count == steps.count, row.indices.contains(index) else { return nil }
        var others = row
        others.remove(at: index)
        let shown = TabJoin.shared.shown?.targetID
        let holding = shown.flatMap { id in
            others.firstIndex { $0.id == id || browser.split(for: $0)?.contains(id) == true }
        }
        guard let found = Carried.across(at: edge, carrying: index, in: steps, holding: holding) else { return nil }
        let tab = others[found.place]
        guard let pair = browser.split(for: tab) else { return tab }
        let near = found.after ? pair.left : pair.right
        return browser.tabs.first { $0.id == near }
    }

    /// Off to the side of the row, with some slack for a hand that wanders,
    /// or out of the window, where letting go takes the tab away: it goes on
    /// with the pointer in a window of its own. A pin can't leave, so nothing
    /// says it could.
    private func lift(at location: CGPoint, after translation: CGSize) {
        guard let browser, let tab else { return }
        let carried = TabDrag.shared.source(of: tab) ?? tab
        guard carried.pin == nil else { return }
        let slack: CGFloat = 8
        let point = TabDrag.shared.pointer(in: browser)
        // The column's rows are measured from inside its edges.
        let off = browser.isPastEdge(point) || (vertical
            ? location.x < -Metrics.sideInset - slack || location.x > browser.layout.columnWidth - Metrics.sideInset + slack
            : location.y < -slack || location.y > browser.layout.strip + slack)
        if off != lifted { lifted = off }
        if off {
            TabLift.shared.carry(carried, browser: browser, at: point, across: !vertical) {
                LiftCard(row: home?(carried), taken: CGPoint(x: point.x - translation.width, y: point.y + translation.height))
            }
        } else {
            TabLift.shared.put()
        }
    }

    /// Let go off the row where nothing takes it, or called off: the card
    /// goes back to the row's place, kept empty until it is there. On the
    /// row, there is no card and nothing to wait for.
    private func goHome() {
        guard TabLift.shared.carrying else { return }
        homing = true
        TabLift.shared.goHome({ home?($0) }) { homing = false }
    }

    /// How much of the row shows while its tab is carried off it, or on its
    /// way back: of a pair, the page that stayed is still there. Faint, it
    /// lay over the row it was level with, a second copy beside the card.
    private var away: Double {
        tab.flatMap { browser?.split(for: $0) } == nil ? 0 : 0.4
    }

    /// The drag taken away without onEnded (see CarryGuard): put down where
    /// it is, nothing dropped across, the split it may have been showing
    /// let go of. After a real end, held is already false and this is nothing.
    private func callOff() {
        CarryGuard.close(ticket)
        escaped = false
        guard held else { return }
        goHome()
        if let browser, let tab, browser.prefs.splitView { TabDrag.shared.callOff(tab) }
        _ = land?(nil)
        shown = nil
        withAnimation(Motion.settle) {
            held = false
            travel = 0
            reordered = false
        }
    }

    /// The place shown while it was carried (showPlace), taken now: the
    /// one move the rows make for the whole carry. Always true, to stand in
    /// a chain of conditions.
    @discardableResult
    private func takeShown() -> Bool {
        if let place = shown {
            shown = nil
            reordered = true
            withAnimation(Motion.settle) { move(place) }
        }
        return true
    }
}

/// A tab carried along a run across the top, and where it would land
/// there (TabBar.stripPlace).
struct StripPlace: Equatable {
    let tab: Tab.ID
    let run: String
    let from: Int
    let to: Int
    /// The carried tab's place: its width and the gap after it.
    let width: CGFloat
}

/// A tab is being carried along the run of tabs across the top: every tab of
/// it wears the faint grey of a pinned one, so a tab half under the one
/// carried still shows where it is.
private struct RowCarryingKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var rowCarrying: Bool {
        get { self[RowCarryingKey.self] }
        set { self[RowCarryingKey.self] = newValue }
    }
}

/// A tab or pin carried by hand (Carried, PinCarried) that never hears the
/// drag end (#846). SwiftUI calls a drag off, without a word to onEnded,
/// when what is drawn in the carried view changes under the hand: a square
/// whose page starts loading as the press that picks it up selects it (the
/// ring in place of its icon, a second or so in), or whose icon arrives.
/// The square kept its held state and stayed floating mid-drag, shadowed,
/// the block it was over still showing where it would land. Each carry now
/// ends twice over: when SwiftUI puts its @GestureState back, which it does
/// on a call-off too, and, should even that not come, at the next press of
/// the button anywhere in Search, which can't go down again before the
/// carry it was holding is over. A row is carried the same way and guarded
/// the same way.
@MainActor
enum CarryGuard {
    private static var carries: [UUID: () -> Void] = [:]
    private static var monitor: Any?
    /// A carry begins (FrontPill, which makes way for it).
    static let opened = PassthroughSubject<Void, Never>()

    /// Carries under way.
    static var count: Int { carries.count }

    static func open(_ id: UUID, end: @escaping () -> Void) {
        carries[id] = end
        opened.send()
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            MainActor.assumeIsolated { CarryGuard.endAll() }
            return event
        }
    }

    /// True when it was still open: not already ended here.
    @discardableResult
    static func close(_ id: UUID) -> Bool {
        guard carries.removeValue(forKey: id) != nil else { return false }
        if carries.isEmpty { stop() }
        return true
    }

    /// Every carry still open, ended where it is.
    static func endAll() {
        let stale = carries.values
        carries = [:]
        stop()
        for end in stale { end() }
    }

    private static func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

struct TabAddressField: NSViewRepresentable {
    @ObservedObject var browser: Browser
    /// A little under a title's; the column's grows with its titles.
    var size: CGFloat = 12.5

    func makeCoordinator() -> Coordinator { Coordinator(browser: browser) }

    func makeNSView(context: Context) -> NSTextField {
        // The caret kept clear of the field's end (RoomyField).
        let field = browser.renamingTab ? RoomyField() : WebsiteAddressField()
        field.delegate = context.coordinator
        if let addressField = field as? WebsiteAddressField {
            addressField.cell?.baseWritingDirection = .leftToRight
            addressField.canPasteAndGo = { [weak coordinator = context.coordinator] in
                guard let coordinator, let tab = coordinator.tab else { return false }
                return coordinator.browser.editingTab == tab && !coordinator.browser.renamingTab
            }
            addressField.pasteAndGo = { [weak coordinator = context.coordinator] url in
                coordinator?.browser.commitTabEdit(address: url)
            }
            addressField.copyExpandedAddress = { [weak coordinator = context.coordinator] text, selection in
                guard let coordinator, let id = coordinator.tab,
                      let page = coordinator.browser.tabs.first(where: { $0.id == id })?.address else { return nil }
                return Address.copied(text, selection: selection, from: page)
            }
        }
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: size)
        field.textColor = Palette.NS.ink
        field.cell?.usesSingleLineMode = true
        field.cell?.wraps = false
        // Without this the field editor stays as wide as the field: the text
        // past the edge is cut off, and the caret, Home/End and a click can't
        // reach it. Scrollable, the editor grows to the text and follows the caret.
        field.cell?.isScrollable = true
        field.lineBreakMode = .byClipping
        field.stringValue = browser.tabDraft
        if browser.renamingSplit { field.placeholderString = "Name of the split" }
        context.coordinator.tab = browser.editingTab
        context.coordinator.watch(field)
        // The site card stands under whichever field the address is in, and
        // the list of places once something is typed.
        SiteCardPanel.follow(browser, anchor: field)
        TabOffersPanel.follow(browser, anchor: field)
        return field
    }

    static func dismantleNSView(_ field: NSTextField, coordinator: Coordinator) {
        coordinator.unwatch()
    }

    /// The width it is offered, never the address's own. Left to its own,
    /// the field was as wide as the whole address and the row cut it off:
    /// a field that never runs out of room never scrolls, so the caret went
    /// on out of sight with ← and →, and so did what was typed at the end.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView field: NSTextField, context: Context) -> CGSize? {
        let natural = field.intrinsicContentSize
        guard let width = proposal.width, width.isFinite else { return nil }
        return CGSize(width: max(0, width), height: proposal.height ?? natural.height)
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        let coordinator = context.coordinator
        coordinator.browser = browser
        if field.font?.pointSize != size { field.font = .systemFont(ofSize: size) }
        if !coordinator.typing, field.stringValue != browser.tabDraft {
            field.stringValue = browser.tabDraft
        }
        guard !coordinator.claimed else { return }
        coordinator.claimed = true
        DispatchQueue.main.async {
            field.window?.makeFirstResponder(field)
            guard let editor = field.currentEditor() as? NSTextView else { return }
            editor.selectedTextAttributes = [
                .backgroundColor: Palette.NS.selectionInTab,
                .foregroundColor: Palette.NS.ink,
            ]
            editor.selectAll(nil)
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var browser: Browser
        /// The tab whose edit this field was made for. A field going away
        /// late, as its row settles, ends only its own edit: a double-click
        /// on another tab had begun that one's by then, and the old field's
        /// end took it, card and all (#1310).
        var tab: Tab.ID?
        var claimed = false
        var typing = false
        /// A key that takes letters off: the field mustn't put the same
        /// letters straight back as a completion, or it can't be shortened.
        private var deleting = false

        init(browser: Browser) { self.browser = browser }

        func controlTextDidChange(_ note: Notification) {
            guard let field = note.object as? NSTextField else { return }
            typing = true
            defer { typing = false }
            let text = field.stringValue
            let ending = browser.tabTyped(text)
            // The rest of a place you have been, typed in selected, as ⌘L's
            // field does: the next key replaces it and Return takes it.
            if !deleting, let ending, let editor = field.currentEditor() as? NSTextView {
                field.stringValue = text + ending
                editor.selectedRange = NSRange(location: (text as NSString).length, length: (ending as NSString).length)
            }
            deleting = false
            browser.tabDraft = field.stringValue
        }

        func control(
            _ control: NSControl,
            textView: NSTextView,
            doCommandBy command: Selector
        ) -> Bool {
            switch command {
            case #selector(NSResponder.insertNewline(_:)):
                // Returning true keeps the field editing, which is what lets a
                // refused address stay on screen instead of being thrown away.
                browser.commitTabEdit()
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                browser.cancelTabEdit()
                return true
            case #selector(NSResponder.moveDown(_:)) where !browser.tabOffers.isEmpty:
                browser.walkTab(1)
                return true
            case #selector(NSResponder.moveUp(_:)) where !browser.tabOffers.isEmpty:
                browser.walkTab(-1)
                return true
            case #selector(NSResponder.deleteBackward(_:)),
                 #selector(NSResponder.deleteForward(_:)),
                 #selector(NSResponder.deleteWordBackward(_:)),
                 #selector(NSResponder.deleteWordForward(_:)),
                 #selector(NSResponder.deleteToBeginningOfLine(_:)):
                deleting = true
                return false
            default:
                return false
            }
        }

        /// Clicking anywhere else keeps what was typed, as Return does.
        func controlTextDidEndEditing(_ note: Notification) {
            let browser = browser, tab = tab
            DispatchQueue.main.async { browser.finishTabEdit(of: tab) }
        }

        /// A press on something that takes no focus — the strip's empty
        /// stretch, the column below the rows — leaves the field focused and
        /// editing, so presses are watched for while it is there: one anywhere
        /// but in the field ends the edit the same way. The press itself goes
        /// on to what it was for.
        private var watcher: Any?

        @MainActor func watch(_ field: NSTextField) {
            guard watcher == nil else { return }
            watcher = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self, weak field] event in
                guard let self, let field, event.window === field.window,
                      !field.bounds.contains(field.convert(event.locationInWindow, from: nil))
                else { return event }
                let browser = self.browser, tab = self.tab
                DispatchQueue.main.async { browser.finishTabEdit(of: tab) }
                return event
            }
        }

        @MainActor func unwatch() {
            if let watcher { NSEvent.removeMonitor(watcher) }
            watcher = nil
        }
    }
}

/// What a right-click on any tab offers, wherever the tab is drawn: the
/// page, keeping it, where it is, its link, its sound and sleep, and closing
/// it, a divider between. The rarer half of each is a step in (Move to,
/// Copy, Close More), and a submenu with one line in it is that line.
struct TabMenu: View {
    @ObservedObject var browser: Browser
    @ObservedObject var tab: Tab
    let close: () -> Void

    var body: some View {
        let _ = Bench.count("tabmenu")
        // Right-clicked among tabs picked in the column: only what can be
        // done to all of them, and done to all of them. Rename, a pin's
        // letter or Site Settings… name one tab, so they wait for one.
        if browser.isPickedAmongOthers(tab) { manyMenu } else { singleMenu }
    }

    /// The name it was given (Rename) over its page's title: a square, and
    /// a favourite's tile above all, shows no title of its own, and its
    /// menu is where its name is seen.
    static func heading(_ tab: Tab) -> String {
        if let name = tab.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty { return name }
        return tab.title.isEmpty ? tab.label : tab.title
    }

    // MARK: - Move to

    /// Somewhere else a tab can be, in the order Move to lists them.
    private enum Place { case group, space, window, small, panel }

    /// "Move to" with a line for each place, or the one there is by itself.
    @ViewBuilder
    private func moveMenu(_ places: [Place], _ moving: [Tab]) -> some View {
        if places.count > 1 {
            Menu("Move to") {
                ForEach(places, id: \.self) { move(moving, to: $0, within: true) }
            }
        } else if let only = places.first {
            move(moving, to: only, within: false)
        }
    }

    /// `within`: inside Move to, whose name says the first half.
    @ViewBuilder
    private func move(_ moving: [Tab], to place: Place, within: Bool) -> some View {
        switch place {
        case .group: groupMenu(within: within)
        case .space: spaceMenu(moving, within: within)
        case .window: windowMenu(moving, within: within)
        case .small:
            Button(within ? "Small Window" : "Open in Small Window") { browser.openInLittleWindow(tab) }
                .disabled(!browser.liftable(tab))
        case .panel:
            Button(within ? "Side Panel" : "Open in Side Panel") { browser.openInSidePanel(tab) }
                .disabled(!tab.isWeb || tab.shy)
        }
    }

    /// A new one alone while there is none to go to, as windowMenu has it.
    @ViewBuilder
    private func groupMenu(within: Bool) -> some View {
        // Right-clicked among tabs picked in the column: all of them, as
        // a drag onto a group takes them (see carried).
        let moving = browser.carried(with: tab)
        // All of them at once, in their order: one step for ⌘Z.
        let make: () -> Void = { browser.addTabGroup(containing: [tab] + moving.filter { $0 !== tab }) }
        if browser.tabGroups.isEmpty {
            Button(within ? "New Group" : "Move to New Group") { make() }
        } else {
            Menu(within ? "Group" : "Move to Group") {
                Button("New Group") { make() }
                Divider()
                // Set in under the group holding it, as Move Folder To has it.
                ForEach(browser.tabGroups) { group in
                    Button(String(repeating: "    ", count: min(browser.groupDepth(group.id), Metrics.nestDeepest)) + group.name) {
                        browser.move(moving, toGroup: group.id)
                    }
                        .disabled(moving.allSatisfy { $0.groupID == group.id })
                }
                if moving.contains(where: { $0.groupID != nil }) {
                    Divider()
                    Button("Remove from Group") { browser.move(moving, toGroup: nil) }
                }
            }
        }
    }

    @ViewBuilder
    private func spaceMenu(_ moving: [Tab], within: Bool) -> some View {
        let make: () -> Void = {
            browser.askForSpace { space in
                send(moving, to: space.id) { browser.switchSpace(to: space.id, keepsPin: false) }
            }
        }
        if browser.spaces.count < 2 {
            Button(within ? "New Space…" : "Move to New Space…") { make() }
        } else {
            Menu(within ? "Space" : "Move to Space") {
                ForEach(browser.spaces.filter { $0.id != browser.spaceID }) { space in
                    Button {
                        send(moving, to: space.id)
                    } label: {
                        Label(space.name, systemImage: space.symbol)
                    }
                }
                Divider()
                Button("New Space…") { make() }
            }
            .help("Pages moved to a Space with different sign-ins reopen there.")
        }
    }

    /// One goes under its own name; several are counted, and asked about once.
    private func send(_ moving: [Tab], to space: UUID, then: (() -> Void)? = nil) {
        if moving.count == 1 {
            browser.move(moving[0], toSpace: space, then: then)
        } else {
            browser.move(moving, toSpace: space, then: then)
        }
    }

    /// Another window, or a new one (see Browser.moveToWindow). Several
    /// picked go only to a window there is.
    @ViewBuilder
    private func windowMenu(_ moving: [Tab], within: Bool) -> some View {
        let others = browser.movesTo
        if others.isEmpty {
            Button(within ? "New Window" : "Move to New Window") { browser.moveToWindow(moving, nil) }
                .disabled(browser.tabs.count < 2)
        } else {
            Menu(within ? "Window" : "Move to Window") {
                if moving.count == 1 {
                    Button("New Window") { browser.moveToWindow(moving, nil) }
                        .disabled(browser.tabs.count < 2)
                    Divider()
                }
                ForEach(Array(others.enumerated()), id: \.offset) { _, other in
                    Button(other.windowName) { browser.moveToWindow(moving, other) }
                }
            }
        }
    }

    /// Whether Move to can offer a space: a shared pin is in every one
    /// already, and an extension's page belongs to where it is.
    private func movesToSpace(_ tab: Tab) -> Bool {
        browser.showsSpaces && !tab.bench && !tab.everywhere
            && tab.address.flatMap { Browser.extensionHost(of: $0) } == nil
    }

    // MARK: - several tabs

    /// The menu for several picked tabs, in the shape and words of one's. An
    /// action shows only when every one of them can take it: three tabs and
    /// a pin get no Pin, rather than a Pin that leaves one out.
    @ViewBuilder
    private var manyMenu: some View {
        let picked = browser.pickedTabs
        let count = picked.count
        // ⌘R, ⇧⌘C and ⌘W are about the picked tabs, whichever is in front,
        // unless a peek is over them.
        let keyed = !browser.peekInFront
        // One asleep stays asleep, as for ⌘R (Browser.reloadTargets).
        Button("Reload \(count) Tabs") { for each in picked where !each.asleep { each.reload() } }
            .shortcut(keyed ? "view.reload" : nil)
            .disabled(picked.allSatisfy { $0.asleep || !$0.isWeb })
        Divider()
        let loose = picked.allSatisfy { $0.pin == nil && $0.isWeb && !$0.shy }
        let pinned = picked.allSatisfy { $0.pin != nil }
        if loose {
            // Rows or squares, as the space keeps them (Browser.pinMakesRow).
            Button("Pin \(count) Tabs") { for each in picked { browser.pin(each) } }
        } else if pinned {
            Button("Unpin \(count) Tabs") { for each in picked { browser.unpin(each) } }
            pickedFolderMenu(picked)
        }
        let places = placesForPicked(picked)
        moveMenu(places, picked)
        let splits = browser.prefs.splitView && !browser.pickedTabsArePaired
        if splits {
            Button("Open \(count) Tabs in Split View") { browser.pairPickedTabs(focus: tab) }
                .shortcut(browser.pickedSplit != nil ? "tabs.split" : nil)
                .disabled(browser.pickedSplit == nil)
        }
        // Not a second divider with nothing after the first, as for a pin and
        // a tab side by side already.
        if loose || pinned || splits || !places.isEmpty { Divider() }
        Button("Copy Addresses") { browser.copySelectedTabLinks() }
            .shortcut(keyed ? "tabs.copyAddress" : nil)
            .disabled(browser.selectedTabLinkCount == 0)
        Button("Copy Pages as Markdown") { browser.copyPickedMarkdown() }
            .disabled(browser.selectedTabLinkCount == 0)
        Divider()
        // Unmute when every one is muted; otherwise the ones still playing
        // are muted and the rest left as they are.
        let muted = picked.allSatisfy(\.muted)
        Button(muted ? "Unmute \(count) Tabs" : "Mute \(count) Tabs") {
            for each in picked where each.muted == muted { each.toggleMute() }
        }
        Button("Put \(count) Tabs to Sleep") {
            for each in picked where browser.awake(because: each, byHand: true) == nil { browser.sleep(each, byHand: true) }
        }
        .disabled(picked.allSatisfy { browser.awake(because: $0, byHand: true) != nil })
        Divider()
        Button("Close \(count) Tabs") { browser.closePickedTabs() }
            .shortcut(keyed ? "file.closeTab" : nil)
            .disabled(!picked.contains { browser.canClose($0) })
        Button("Close Other Tabs") { browser.closeOthers(but: picked) }
            .disabled(browser.tabs.count <= count)
    }

    private func placesForPicked(_ picked: [Tab]) -> [Place] {
        var places: [Place] = []
        if browser.prefs.usesTabGroups, picked.allSatisfy({ $0.pin == nil && !$0.shy && !$0.bench }) { places.append(.group) }
        if picked.allSatisfy({ movesToSpace($0) }) { places.append(.space) }
        // Into a window already open.
        if !browser.movesTo.isEmpty, picked.allSatisfy({ $0.pin == nil && !$0.bench }) { places.append(.window) }
        return places
    }

    /// Picked pinned rows, all of them into a folder, in their order (idea
    /// 1092): only when every one of them can go in one.
    @ViewBuilder
    private func pickedFolderMenu(_ picked: [Tab]) -> some View {
        if browser.layout.showsPinFolders && picked.allSatisfy({ browser.takesFolder($0) }), let first = picked.first {
            Button("New Folder with \(picked.count) Pins") {
                browser.undoableMove {
                    if let made = browser.newPinFolder(holding: first) { browser.movePins(picked, into: made) }
                }
            }
            let folders = browser.pinFolders
            if !folders.isEmpty {
                Menu("Move to Folder") {
                    ForEach(PinFolderMenu.entries(folders), id: \.folder.id) { entry in
                        Button(entry.title) { browser.movePins(picked, into: entry.folder.id) }
                            .disabled(picked.allSatisfy { $0.pinFolder == entry.folder.id })
                    }
                    if picked.contains(where: { $0.pinFolder != nil }) {
                        Divider()
                        Button("Remove from Folder") { browser.movePins(picked, into: nil) }
                    }
                }
            }
        }
    }

    // MARK: - one tab

    /// A command's id, for its key beside the line, while the key would do
    /// that very thing to this tab: it is the one in front, no peek over it
    /// and no other tab picked. On another tab's menu it would be untrue.
    private func key(_ id: String) -> String? {
        browser.tabInFront === tab && browser.pickedTabs.allSatisfy { $0 === tab } ? id : nil
    }

    @ViewBuilder
    private var singleMenu: some View {
        // A favourite's tile has no title: its menu starts with its name,
        // the one it was given or its page's.
        if tab.pin != nil, browser.layout.showsFavoriteTiles, !(tab.listed && browser.layout.showsPinRows) {
            Text(Self.heading(tab))
            Divider()
        }
        JoinMeeting(browser: browser, tab: tab)
        Button("Reload") { tab.reload() }
            .shortcut(key("view.reload"))
            .disabled(!tab.isWeb)
        Button("Duplicate") { browser.duplicate(tab) }
            .shortcut(key("tabs.duplicate"))
            .disabled(!tab.isWeb)
        // Under its split's name, no row shows the page's own.
        if browser.split(for: tab)?.name == nil {
            Button("Rename") { browser.beginTabRename(tab) }
                .shortcut(key("tabs.rename"))
        }
        Divider()
        if tab.pin == nil { pinLines } else { pinnedLines }
        Divider()
        if tab.pin != nil { folderLines }
        moveMenu(places, [tab])
        routeLine
        splitLines
        Divider()
        copyMenu
        // The Mac's own share picker, AirDrop in it (Sharing.swift). Its
        // own line for it takes no key, so on the tab in front this is
        // File › Share….
        if let link = tab.shareLink {
            if let id = key("file.share") {
                Button("Share…") { browser.share(in: browser.window) }
                    .shortcut(id)
            } else {
                ShareLink(item: link) { Text("Share…") }
            }
        } else {
            Button("Share…") {}.disabled(true)
        }
        OtherBrowsersMenu(tab)
        // The card a click on the tab you are on shows under its address.
        Button("Site Settings…") { browser.showSiteInformation(tab) }
            .disabled(!Browser.offersSiteInformation(tab))
        Divider()
        Button(tab.muted ? "Unmute Tab" : "Mute Tab") { tab.toggleMute() }
        CaptureMenuItems(tab: tab)
        // Its page let go of now, as it would be after half an hour unseen:
        // the row keeps its title and picture, and it loads again when gone
        // to. Not one that has to stay awake (#310).
        // The tab in front can't sleep while it is looked at: that one goes
        // back to the tab before it first, as Tabs › Put to Sleep does.
        let front = browser.tabInFront === tab && browser.frontSleep?.tab === tab
        Button("Put to Sleep") {
            if front { return browser.sleepFront() }
            browser.sleep(tab, byHand: true) { outcome in
                if outcome != "asleep" { browser.announce("Stays awake: \(outcome)") }
            }
        }
        .shortcut(key("tabs.sleep"))
        .disabled(!front && browser.awake(because: tab, byHand: true) != nil)
        // Why it can't be, and why it hasn't on its own: a line to read,
        // not to choose (Browser.awakeLine).
        if let line = browser.awakeLine(for: tab) {
            Button(line) {}
                .disabled(true)
        }
        // And what it holds in memory, to read as well (Heavy.menuLine).
        if let line = Heavy.menuLine(for: tab) {
            Button(line) {}
                .disabled(true)
        }
        Divider()
        closeLines
    }

    private var places: [Place] {
        var places: [Place] = []
        if browser.prefs.usesTabGroups && tab.pin == nil && !tab.shy && !tab.bench { places.append(.group) }
        if movesToSpace(tab) { places.append(.space) }
        if tab.pin == nil, !tab.bench { places += [.window, .small] }
        if browser.prefs.sitesInPanel { places.append(.panel) }
        return places
    }

    @ViewBuilder
    private var pinLines: some View {
        // A page in Split View pins the whole split, kept together, as
        // rows (see Browser.pin).
        if browser.pinnableSplit(tab) != nil {
            Button("Pin Split View") { browser.pin(tab) }
                .shortcut(key("tabs.pin"))
        } else {
            // A row or a square, as the space keeps them: one item, and
            // Show as Row or Show as Square on the pin for the other (#714).
            Button("Pin") { browser.pin(tab) }
                .shortcut(key("tabs.pin"))
                .disabled(!tab.isWeb || tab.shy)
        }
        // As in Arc: Pin keeps it in this space, this puts it in every one.
        if browser.prefs.sharesSquares && browser.pinnableSplit(tab) == nil {
            Button("Add to Favorites") { browser.addToFavorites(tab) }
                .disabled(!browser.favourable(tab))
        }
        bookmarkLines
    }

    @ViewBuilder
    private var bookmarkLines: some View {
        // This tab's page, without going to it; the card to name and file
        // it, as ⇧⌘B on the tab in front.
        Button(tab.address.map(browser.bookmarks.contains) == true ? "Edit Bookmark…" : "Add to Bookmarks") { browser.bookmark(tab) }
            .shortcut(key("bookmarks.add"))
            .disabled(!tab.isWeb)
    }

    @ViewBuilder
    private var pinnedLines: some View {
        let rows = browser.layout.showsPinRows
        // Only while it has wandered from the page it was pinned at. A
        // click on a row is the address, so the way home a square's
        // double-click is (Browser.goHome) is here instead.
        let home = tab.home.map { Browser.samePage($0, tab.address) }
        if rows && tab.listed && home == false {
            Button("Back to Pinned Page") { browser.goHome(tab) }
        }
        if tab.isWeb && home != true {
            Button("Replace Pinned Page with Current URL") { browser.rehome(tab) }
        }
        // A row wears its title, not its letter.
        if !(rows && tab.listed) {
            Button("Change Letter") { browser.editLetter(tab) }
        }
        // A split pinned whole is rows only. With Favorites on, a row of
        // the space's own becomes a square by Add to Favorites, below:
        // the squares are the favourites.
        if rows && browser.pinnedPair(of: tab) == nil
            && !(browser.pinsAsRows && tab.listed && !tab.everywhere) {
            Button(tab.listed ? "Show as Square" : "Show as Row") { browser.setListed(tab, !tab.listed) }
        }
        // With Favorites on, sharing is Arc's Add to Favorites, a square
        // in every space; off, Keep in Every Space, as it always was. A
        // pinned pair goes to every space whole, as rows: not as a
        // favourite, a square with room for one page, but one shared
        // before Favorites came on can still come back.
        let paired = browser.pinnedPair(of: tab) != nil
        if browser.prefs.showsSharedPins, !paired || !browser.prefs.sharesSquares || tab.everywhere {
            if browser.prefs.sharesSquares && !paired {
                if !tab.everywhere {
                    Button("Add to Favorites") { browser.addToFavorites(tab) }
                } else if tab.listed && rows {
                    Button("Only in This Space") { browser.keepHere(tab) }
                } else {
                    Button("Remove from Favorites") { browser.removeFromFavorites(tab) }
                }
            } else {
                Button(tab.everywhere ? "Only in This Space" : "Keep in Every Space") {
                    if tab.everywhere { browser.keepHere(tab) } else { browser.shareEverywhere(tab) }
                }
            }
        }
        ShowNextMeeting(tab: tab)
        bookmarkLines
        Button("Unpin") { browser.unpin(tab) }
            .shortcut(key(rows && tab.listed ? "tabs.pinRow" : "tabs.pin"))
        // Away for good in one go, where Unpin, finding the row and its
        // × took three (#834); ⇧⌘T brings it back as a tab. A pinned
        // pair goes together, so Delete on either is Close Both Pages
        // with its pins taken off (see unpin).
        Button("Delete") { browser.deletePin(tab) }
    }

    /// Settings › Tabs › Folders in pinned rows: a row of this space's own
    /// into a folder, a new one or one there is. New Live Folder… on a
    /// square too, where it lands at the top of the rows: it holds a feed,
    /// not this pin.
    @ViewBuilder
    private var folderLines: some View {
        if browser.layout.showsPinFolders && !browser.takesFolder(tab) {
            Button("New Live Folder…") { LiveFolders.ask(for: browser, in: nil) }
        }
        if browser.layout.showsPinFolders && browser.takesFolder(tab) {
            Button("New Folder") { browser.undoableMove { browser.newPinFolder(holding: tab) } }
            Button("New Live Folder…") { LiveFolders.ask(for: browser, in: tab.pinFolder) }
            let folders = browser.pinFolders
            if !folders.isEmpty {
                Menu("Move to Folder") {
                    ForEach(PinFolderMenu.entries(folders), id: \.folder.id) { entry in
                        Button(entry.title) { browser.movePin(tab, into: entry.folder.id) }
                            .disabled(tab.pinFolder == entry.folder.id)
                    }
                    if tab.pinFolder != nil {
                        Divider()
                        Button("Remove from Folder") { browser.movePin(tab, into: nil) }
                    }
                }
            }
        }
    }

    /// Settings › Spaces & Pins › Send links to a space, from here: the
    /// tab's site to the space it is in, or back out of it.
    @ViewBuilder
    private var routeLine: some View {
        if browser.prefs.usesSpaces, browser.prefs.sendsLinksToSpaces, !tab.shy, !tab.bench,
           let site = tab.address.flatMap(SpaceRoutes.site(of:)) {
            let space = browser.space
            if browser.prefs.spaceRoutes.contains(SpaceRoute(site: site, space: space.id)) {
                Button("Stop Opening \(site) in \(space.name)") { SpaceRoutes.remove(site) }
            } else {
                Button("Always Open \(site) in \(space.name)") { SpaceRoutes.set(site, to: space.id) }
            }
        }
    }

    @ViewBuilder
    private var splitLines: some View {
        if browser.prefs.splitView {
            if let pair = browser.split(for: tab) {
                Menu("Split View") {
                    Button("Swap Pages") {
                        browser.focusPane(tab)
                        browser.swapSplit()
                    }
                    .shortcut(key("tabs.swapSplit"))
                    Button("Rotate Split") {
                        browser.focusPane(tab)
                        browser.rotateSplit()
                    }
                    .shortcut(key("tabs.rotateSplit"))
                    // The divider's line, here too: the divider is three points
                    // wide, and not everyone thinks to click it.
                    Toggle("Scroll Together", isOn: Binding(
                        get: { pair.scrollsTogether },
                        set: { _ in
                            browser.focusPane(tab)
                            browser.toggleScrollTogether()
                        }))
                    Divider()
                    if pair.tabs.count > 2 {
                        // This page alone out of it; the others stay together.
                        Button("Remove from Split View") { browser.leaveSplit(tab, inRow: true) }
                    }
                    if pair.name != nil || browser.pinnedPair(of: tab) != nil {
                        Button("Rename Split…") { browser.beginSplitRename(tab) }
                    }
                    // The key that makes a split takes it apart (splitKey).
                    Button("Separate Split Tabs") { browser.detachSplit(tab) }
                        .shortcut(key("tabs.split"))
                    Button(pair.tabs.count > 2 ? "Close All Pages" : "Close Both Pages") {
                        browser.focusPane(tab)
                        browser.closeSplit()
                    }
                }
            } else {
                // Beside the page on screen; on that page itself, an empty
                // page beside it. On a split with room, one more page in it.
                let current = browser.active
                let adding = browser.activeSplit != nil && current?.id != tab.id
                Button(adding ? "Add to Split View" : "Open in Split View") { browser.openInSplit(tab) }
                    .shortcut(key("tabs.split"))
                    .disabled(tab.bench || (adding && current.map { !browser.canJoin(tab, beside: $0) } ?? true))
            }
        }
    }

    private var copyMenu: some View {
        Menu("Copy") {
            Button("Address") { browser.copyAddress(of: tab) }
                .shortcut(key("tabs.copyAddress"))
                .disabled(!tab.isWeb)
            Button("Clean Link") { browser.copyCleanLink(of: tab) }
                .shortcut(key("edit.copyCleanLink"))
                .disabled(!tab.isWeb)
            Button("Markdown Link") { browser.copyMarkdownLink(of: tab) }
                .shortcut(key("tabs.copyMarkdown"))
                .disabled(!tab.isWeb)
            Button("Page as Markdown") { browser.copyPageMarkdown(of: tab) }
                .shortcut(key("tabs.copyPage"))
                .disabled(!tab.isWeb)
        }
    }

    @ViewBuilder
    private var closeLines: some View {
        if browser.putsAway(tab) {
            // Closed for real, out of its group (idea 1189), where ⌘W only
            // lets its page go: no key beside it.
            Button("Close Tab") { browser.close(tab) }
        } else {
            Button("Close Tab", action: close)
                .shortcut(key("file.closeTab"))
                .disabled(!browser.canClose(tab))
        }
        Menu("Close More") {
            Button("Other Tabs") { browser.closeOthers(but: tab) }
                .shortcut(key("tabs.closeOthers"))
                .disabled(browser.tabs.count < 2)
            Button(browser.sidebar ? "Tabs Below" : "Tabs to the Right") { browser.closeTabsBelow(tab) }
                .disabled(browser.tabsBelow(tab).isEmpty)
            Divider()
            // ⇧⌘T, and the History menu's Recently Closed, where few think to
            // look for it: here too, where tabs are closed. Its key is true on
            // any tab's menu: it isn't about the tab.
            Button(browser.reopenTitle) { browser.reopen() }
                .shortcut("file.reopen")
                .disabled(!browser.hasClosed)
        }
    }
}

/// Observe the press without recognizing a hold that would take the row's drag.
struct TabPress: ViewModifier {
    let enabled: Bool
    let active: Bool
    @Binding var selected: Bool
    /// Told when the button goes down on the tab and comes back up, whatever
    /// the press goes on to do, for the tab to give under it (see Give).
    var pressing: Binding<Bool>? = nil
    /// The second press of a double-click, told whether the first one
    /// opened the tab (see PinDouble): answered from the press itself, as
    /// the first press makes the tab the one on screen and draws it anew,
    /// and a tap counting to two lost its first tap there.
    var again: ((Bool) -> Void)? = nil
    let act: () -> Void

    /// How far the hand may go before the press gives way to the row's
    /// drag, which starts at 5. A long press that never gave way (as this
    /// was first written, with no limit) kept the press to itself: the drag
    /// that carries a row or a pin waited for it to fail, which it only did
    /// at the release, so nothing moved under the hand — the row jumped to
    /// its place on letting go, and a pin held still a moment before
    /// letting go wasn't moved at all.
    static let travel: CGFloat = 4

    /// When the last press opened its tab, until the next press (or the
    /// release, after a drag). A tab carried from it onto the page asks (see
    /// TabDrag.begin): the page under the hand is then its own, with
    /// nothing to split.
    private(set) static var openedAt: TimeInterval?

    func body(content: Content) -> some View {
        _ = TabClick.watching
        return content.onLongPressGesture(minimumDuration: .infinity, maximumDistance: TabPress.travel, pressing: { down in
            pressing?.wrappedValue = down
            if !down {
                // Given way to a drag, the button still down: what the press
                // did stands until the release, so the release can't take
                // it for a fresh click on the tab now on screen.
                if NSEvent.pressedMouseButtons & 1 != 0 {
                    TabPress.untilRelease { selected = false; TabPress.openedAt = nil }
                    return
                }
                // The row's release handler must see which press selected it.
                // `openedAt` stays until the next press: an event made by a
                // test has no button down, and a drag it carries on with
                // still asks.
                DispatchQueue.main.async { selected = false }
                return
            }
            // Whether the press before this one, a double-click's first,
            // opened the tab.
            let opened = TabPress.openedAt.map { ProcessInfo.processInfo.systemUptime - $0 < NSEvent.doubleClickInterval } ?? false
            TabPress.openedAt = nil
            // Nor a press on the tab's cross, which is the cross's alone: the
            // tab came to the front to be closed, and the video playing in
            // the one you were on floated out of its page (#308).
            guard enabled, TabClick.flags.intersection([.command, .control, .shift, .option]).isEmpty,
                  !TabPress.otherButton, !TabClick.onCross else { return }
            if let again, TabClick.clicks == 2 {
                selected = false
                again(opened)
                return
            }
            selected = !active
            if selected {
                TabPress.openedAt = ProcessInfo.processInfo.systemUptime
                act()
            }
        }, perform: {})
    }

    /// The press is the right button's or the middle one's: the long press
    /// hears every button go down, and a right-click is the tab's menu, a
    /// middle-click its closing, never its selection.
    private static var otherButton: Bool {
        if let type = NSApp.currentEvent?.type { return type == .rightMouseDown || type == .otherMouseDown }
        let buttons = NSEvent.pressedMouseButtons
        return buttons != 0 && buttons & 1 == 0
    }

    /// Once, at the left button's release.
    private static func untilRelease(_ act: @escaping () -> Void) {
        var monitor: Any?
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { event in
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            DispatchQueue.main.async(execute: act)
            return event
        }
    }
}

/// Only whether the button is down on the view, by TabPress's means, for a
/// row whose click answers on release (View.pressed). Only while `enabled`:
/// otherwise the view carries no gesture more than it did.
struct Pressing: ViewModifier {
    @Binding var down: Bool
    var enabled = true

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            // Gives up once the hand travels, as TabPress does. Held on
            // however far it went, this kept the mouse from the drag that
            // carries the tab, which never began.
            content.onLongPressGesture(minimumDuration: .infinity, maximumDistance: TabPress.travel,
                                       pressing: { down = $0 }, perform: {})
        } else {
            content
        }
    }
}

/// A tab gives a little under the button and springs back when it is let
/// go, the life Arc's tabs have when clicked. Going down is quick, so the
/// click is answered at once; coming back is the settle spring. Only the
/// scale is animated, so the selection the press makes isn't slowed with
/// it. Nothing moves with Reduce Motion on.
struct Give: ViewModifier {
    let pressed: Bool
    /// How far it gives.
    var to: CGFloat = Motion.give

    func body(content: Content) -> some View {
        content.animation(pressed ? Motion.quick : Motion.settle) {
            $0.scaleEffect(pressed && !Motion.reduced ? to : 1)
        }
    }
}

/// A modified tap selects tabs; a drag stays with the row's drag gesture.
struct ModifiedTabClick: ViewModifier {
    let act: (NSEvent.ModifierFlags) -> Void

    func body(content: Content) -> some View {
        content.simultaneousGesture(TapGesture().onEnded {
            let modifiers = TabClick.flags
            if !modifiers.intersection([.command, .shift]).isEmpty { act(modifiers) }
        })
    }
}

/// The keys held with the click a tab is answering, read the same way by
/// the press, the click and the modified clicks, so they agree on a click:
/// one with ⌥ is OptionClick's, one with ⌘ or ⇧ ModifiedTabClick's. The
/// click's own keys, as the app was handed it: a tap gesture ends after
/// AppKit has let go of its event, so NSApp.currentEvent is gone by then.
/// Only a click just made counts (`fresh`); otherwise the keys held now.
@MainActor
enum TabClick {
    private static var last: (flags: NSEvent.ModifierFlags, at: TimeInterval)?
    /// The left button's last press: how many clicks AppKit counted it as.
    private static var down: (count: Int, at: TimeInterval)?
    /// How long a click's keys are its own: a press answers on the way down
    /// and a tap on the way up, well within this.
    static let fresh: TimeInterval = 0.5
    /// Watching the app's left-button events, from the first tab drawn.
    static let watching: Any? = NSEvent.addLocalMonitorForEvents(
        matching: [.leftMouseDown, .leftMouseUp, .leftMouseDragged]
    ) { event in
        MainActor.assumeIsolated { TabClick.note(event) }
        return event
    }

    /// The bench's hand tells its events itself: handed straight to a
    /// window, they pass no monitor.
    static func note(_ event: NSEvent) {
        last = (event.modifierFlags, event.timestamp)
        if event.type == .leftMouseDown { down = (event.clickCount, event.timestamp) }
    }

    static var flags: NSEvent.ModifierFlags {
        if let last, ProcessInfo.processInfo.systemUptime - last.at < fresh { return last.flags }
        return NSEvent.modifierFlags
    }

    /// The clicks the press just made is the latest of, as AppKit counts
    /// them (2 for a double-click's second), or 1 for none just made.
    static var clicks: Int {
        if let down, ProcessInfo.processInfo.systemUptime - down.at < fresh { return down.count }
        return 1
    }

    /// Whether the press just made went to a tab's cross (CloseClick).
    static var onCross: Bool {
        guard let down, let crossed = CloseClick.pressedAt else { return false }
        return down.at == crossed
    }

    /// For tests: no click remembered.
    static func forget() { last = nil; down = nil }
}

/// ⌥ and the click, nothing else held: Split View (Browser.optionClick).
/// Beside the tab's other gestures, as ModifiedTabClick is, so a pin that
/// answers only a double click still hears it once; those gestures and the
/// press (TabPress) leave a click with ⌥ to this one.
struct OptionClick: ViewModifier {
    let act: () -> Void

    func body(content: Content) -> some View {
        _ = TabClick.watching
        return content.simultaneousGesture(TapGesture().onEnded {
            if TabClick.flags.intersection([.command, .shift, .option, .control]) == .option { act() }
        })
    }
}

/// One gesture or the other, never the two together.
struct OneClick: ViewModifier {
    let double: Bool
    let act: () -> Void

    /// One gesture whose count changes, not two in turn: a pin becomes
    /// the one on screen as the button goes down (TabPress), and swapping
    /// one tap for the other then made the square anew under the hand, which
    /// dropped the drag that had picked it up.
    func body(content: Content) -> some View {
        _ = TabClick.watching
        // A click on the tab's cross is the cross's alone. SwiftUI still
        // hears the press the cross's own view took, and the tab came to
        // the front first: the video playing in the tab you were on floated
        // on leaving it, and closing the tab went back to that one before
        // the video was out, so it stayed out (#308).
        return content.onTapGesture(count: double ? 2 : 1) {
            guard !TabClick.onCross else { return }
            act()
        }
    }
}

/// A click on a tab's cross closes it — taken by a real view laid over the
/// cross rather than by a SwiftUI tap. Out over the page, in the strip folded
/// away with ⌘S, the tap never came: the cross showed under the pointer and
/// clicking it did nothing (Drice). A view of AppKit's own is handed the
/// press by AppKit itself, as the middle button's is (MiddleClick), and it
/// answers only while the cross is there to be pressed, only to the left
/// button; to anything else it isn't there, and the tab goes on as before.
struct CloseClick: NSViewRepresentable {
    let armed: Bool
    /// The tab whose cross it is, for a test to find it by.
    var tab: UUID? = nil
    /// Told when a release now would close the tab, and when it no longer
    /// would: the button up, or moved off with it down.
    var pressing: ((Bool) -> Void)? = nil
    let act: () -> Void

    func makeNSView(context: Context) -> NSView { Cross() }

    func updateNSView(_ view: NSView, context: Context) {
        (view as? Cross)?.armed = armed
        (view as? Cross)?.tab = tab
        (view as? Cross)?.pressing = pressing
        (view as? Cross)?.act = act
    }

    /// When the last press a cross took went down, as the event says, for
    /// the tab under it to leave that click alone (TabClick.onCross).
    private(set) static var pressedAt: TimeInterval?

    final class Cross: NSView {
        var armed = false
        var tab: UUID?
        var pressing: ((Bool) -> Void)?
        var act: () -> Void = {}
        private var pressed = false
        private var told = false

        private func tell(_ down: Bool) {
            guard down != told else { return }
            told = down
            pressing?(down)
        }

        /// Never the window's to drag from: the press is the cross's.
        override var mouseDownCanMoveWindow: Bool { false }

        /// Asked about every event over the cross, the pointer moving included;
        /// only a left press, while the cross shows, is this view's.
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard armed, let event = NSApp.currentEvent,
                  event.type == .leftMouseDown, event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
            else { return nil }
            let hit = super.hitTest(point)
            // Said here and not first in mouseDown: SwiftUI hears the press
            // before this view is handed it, and the tab answers it at once
            // (TabPress).
            if hit != nil { CloseClick.pressedAt = event.timestamp }
            return hit
        }

        override func mouseDown(with event: NSEvent) {
            pressed = true
            CloseClick.pressedAt = event.timestamp
            tell(true)
        }

        override func mouseDragged(with event: NSEvent) {
            guard pressed else { return }
            tell(bounds.contains(convert(event.locationInWindow, from: nil)))
        }

        /// On the release, and only if it is still over the cross: a press
        /// taken back by moving off before letting go closes nothing.
        override func mouseUp(with event: NSEvent) {
            guard pressed else { return }
            pressed = false
            tell(false)
            if bounds.contains(convert(event.locationInWindow, from: nil)) { act() }
        }
    }
}

/// The middle button on a tab closes it, as it does in every other browser.
///
/// SwiftUI has no gesture for that button, so this is a real view laid over
/// the tab — and a real view is asked first (see DragStrip). It says yes for
/// the middle button and nothing else: to a left click, a drag or a right
/// click it isn't there, and the tab's own gestures and menu go on as before.
struct MiddleClick: NSViewRepresentable {
    /// A ⌘-click (the left button, ⌘ alone held) taken too: a folder of the
    /// bookmarks bar, opened all at once as Chrome does (idea 959). Every
    /// other left click goes through to what is under it.
    var command = false
    /// A three-finger tap taken too, as the middle button (#1474): a tab's
    /// row, where a laptop has no middle button. macOS sends that tap as
    /// Look Up (`quickLook(with:)`) when the trackpad is set to it; a
    /// bookmark or a back button keeps Look Up's own nothing.
    var tap = false
    /// A row of the column a carried tab can be let go on, with Split View
    /// on: it covers the same row as SplitDropZone's marker would, and one
    /// view moved with the row as it scrolls does for both. The drag only
    /// reads where it is, so it still answers to its own button alone.
    var drop: (browser: Browser, tab: Tab)? = nil
    let act: () -> Void

    func makeNSView(context: Context) -> NSView { Catch() }

    func updateNSView(_ view: NSView, context: Context) {
        guard let view = view as? Catch else { return }
        view.act = act
        view.command = command
        view.tap = tap
        if let drop {
            if view.browser == nil { TabDrag.shared.register(view) }
            view.browser = drop.browser
            view.tab = drop.tab
        } else if view.browser != nil {
            TabDrag.shared.unregister(view)
            view.browser = nil
            view.tab = nil
        }
    }

    static func dismantleNSView(_ view: NSView, coordinator: ()) {
        if let view = view as? Catch { TabDrag.shared.unregister(view) }
    }

    final class Catch: NSView, TabDropTarget {
        var act: () -> Void = {}
        var command = false
        var tap = false
        weak var browser: Browser?
        weak var tab: Tab?
        let kind = SplitDropZone.Kind.strip
        private var pressed = false

        /// Whether it takes this event: the middle button's, with `command`
        /// a ⌘-click's, with `tap` a three-finger tap's.
        static func takes(_ event: NSEvent?, command: Bool, tap: Bool = false) -> Bool {
            guard let event else { return false }
            // The button's number only where there is one: other events
            // (Look Up's, a key's) throw when asked for it.
            let other = event.type == .otherMouseDown || event.type == .otherMouseUp
            return takes(event.type, button: other ? event.buttonNumber : 0,
                         flags: event.modifierFlags, command: command, tap: tap)
        }

        /// The same, from what the event says: an NSEvent of Look Up's type
        /// can't be made in a test.
        static func takes(_ type: NSEvent.EventType, button: Int, flags: NSEvent.ModifierFlags,
                          command: Bool, tap: Bool) -> Bool {
            switch type {
            case .otherMouseDown, .otherMouseUp:
                return button == 2
            case .leftMouseDown, .leftMouseUp:
                return command && flags.intersection([.command, .shift, .option, .control]) == .command
            case .quickLook:
                // Only the tap's own event: a force click's Look Up comes
                // with a left press, which goes on to the tab as before.
                return tap
            default:
                return false
            }
        }

        /// Asked about every event that lands on the tab, the pointer moving
        /// over it included; the one being delivered is the one to judge by.
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard Catch.takes(NSApp.currentEvent, command: command, tap: tap) else { return nil }
            return super.hitTest(point)
        }

        /// A tap has no press to take back: it closes at once, as its
        /// release would.
        override func quickLook(with event: NSEvent) {
            guard tap, event.type == .quickLook else { return super.quickLook(with: event) }
            act()
        }

        override func otherMouseDown(with event: NSEvent) {
            pressed = true
        }

        /// On the release, not the press, and only if it is still over the
        /// tab: a middle button pressed by mistake can be taken back the way
        /// a click on the cross can, by moving off before letting go.
        override func otherMouseUp(with event: NSEvent) {
            guard pressed else { return }
            pressed = false
            if bounds.contains(convert(event.locationInWindow, from: nil)) { act() }
        }

        /// A ⌘-click, taken back the same way.
        override func mouseDown(with event: NSEvent) {
            guard command else { return super.mouseDown(with: event) }
            pressed = true
        }

        override func mouseUp(with event: NSEvent) {
            guard command else { return super.mouseUp(with: event) }
            otherMouseUp(with: event)
        }
    }
}

/// An almost-closed ring, turning — the same one the canvas app uses, small
/// enough to sit inside a tab without becoming the loudest thing in it.
///
/// Turned by Core Animation rather than SwiftUI. A SwiftUI animation that
/// never ends has the whole window's view tree laid out and redrawn every
/// frame for as long as it runs — a fifth of a core, all the while a page
/// in some tab behind was still loading. A layer's own animation is played
/// by the render server and costs this process nothing.
struct Ring: NSViewRepresentable {
    var size: CGFloat = 10
    /// Another colour than the quiet grey, on a ground that isn't the window's.
    var colour: NSColor? = nil

    func makeNSView(context: Context) -> RingView { RingView() }
    func updateNSView(_ view: RingView, context: Context) { view.colour = colour }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: RingView, context: Context) -> CGSize? {
        CGSize(width: size, height: size)
    }

    final class RingView: NSView {
        private let ring = CAShapeLayer()
        var colour: NSColor? {
            didSet { if colour != oldValue { viewDidChangeEffectiveAppearance() } }
        }

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            ring.fillColor = nil
            ring.lineWidth = 1.4
            ring.lineCap = .round
            ring.strokeEnd = 0.78
            // Nothing but the turn moves: a new size or colour is there at
            // once, not eased into by Core Animation's own quarter second.
            ring.actions = ["bounds": NSNull(), "position": NSNull(), "path": NSNull(), "strokeColor": NSNull()]
            layer?.addSublayer(ring)
        }

        required init?(coder: NSCoder) { nil }

        /// Seen, never pressed: it sits in a tab, over the × while the page
        /// loads and in the middle of a tab down to its mark, and a real view
        /// would take the click meant for either.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            let inset = ring.lineWidth / 2
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            ring.frame = bounds
            ring.path = CGPath(ellipseIn: bounds.insetBy(dx: inset, dy: inset), transform: nil)
            CATransaction.commit()
        }

        /// The colour is resolved against the window's appearance, so it is
        /// set again whenever that changes.
        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            effectiveAppearance.performAsCurrentDrawingAppearance {
                ring.strokeColor = (colour ?? Palette.NS.muted.withAlphaComponent(0.7)).cgColor
            }
        }

        /// Turning only while it is in a window: a layer animation is dropped
        /// when the view leaves one, so it is added each time it arrives.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            viewDidChangeEffectiveAppearance()
            ring.removeAnimation(forKey: "turn")
            guard window != nil else { return }
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            // Clockwise, as the SwiftUI one turned: a layer's positive angle
            // is anticlockwise in a view that isn't flipped.
            turn.fromValue = 0
            turn.toValue = -2 * Double.pi
            if let turn = Motion.loop(.spin, turn) { ring.add(turn, forKey: "turn") }
        }
    }
}


/// The letter of a pinned tab, typed in the square itself.
///
/// A field of its own rather than SwiftUI's, for the same reason as the address
/// in a tab: the system paints selected text as a solid block of accent colour,
/// and over a thirty-point grey square that is the loudest thing on screen.
struct PinField: NSViewRepresentable {
    @ObservedObject var browser: Browser
    @ObservedObject var tab: Tab

    func makeCoordinator() -> Coordinator { Coordinator(browser: browser, tab: tab) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.delegate = context.coordinator
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.alignment = .center
        field.font = .systemFont(ofSize: 12, weight: .medium)
        field.textColor = Palette.NS.ink
        field.cell?.usesSingleLineMode = true
        field.cell?.wraps = false
        field.stringValue = tab.pin ?? ""
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        let coordinator = context.coordinator
        coordinator.browser = browser
        coordinator.tab = tab
        if !coordinator.typing, field.stringValue != tab.pin ?? "" {
            field.stringValue = tab.pin ?? ""
        }
        guard !coordinator.claimed else { return }
        coordinator.claimed = true
        DispatchQueue.main.async {
            field.window?.makeFirstResponder(field)
            guard let editor = field.currentEditor() as? NSTextView else { return }
            editor.selectedTextAttributes = [
                .backgroundColor: Palette.NS.selection,
                .foregroundColor: Palette.NS.ink,
            ]
            // The guessed letter arrives selected, so one keystroke replaces it
            // and doing nothing keeps it.
            editor.selectAll(nil)
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var browser: Browser
        var tab: Tab
        var claimed = false
        var typing = false

        init(browser: Browser, tab: Tab) {
            self.browser = browser
            self.tab = tab
        }

        func controlTextDidChange(_ note: Notification) {
            guard let field = note.object as? NSTextField else { return }
            typing = true
            browser.letter(field.stringValue, for: tab)
            // One character only, and shown as it will be worn.
            field.stringValue = tab.pin ?? ""
            typing = false
        }

        func control(
            _ control: NSControl,
            textView: NSTextView,
            doCommandBy command: Selector
        ) -> Bool {
            switch command {
            case #selector(NSResponder.insertNewline(_:)),
                 #selector(NSResponder.cancelOperation(_:)),
                 #selector(NSResponder.insertTab(_:)):
                browser.endPinEdit()
                return true
            default:
                return false
            }
        }

        func controlTextDidEndEditing(_ note: Notification) {
            let browser = browser
            DispatchQueue.main.async { browser.endPinEdit() }
        }
    }
}
