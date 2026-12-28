import SwiftUI

/// A split's one place in the row. In the column its pages are lines, one
/// under the other — two, three or four — joined by hairlines: halves side
/// by side in 232 points would cut most titles to a dozen letters. Across the top they sit side by
/// side, and the half under the pointer shows its cross at its own end,
/// making room for it as a tab does: one cross at a time, never two next to
/// each other. It had one cross at the end of the whole item, laid over the
/// right half's title, so the left half's cross was out on the right page
/// and the right one sat on its own words (#1030).
///
/// The page the keys go to wears the live grey, there at once as the other
/// half's fades (LiveTurn).
///
/// The pair reads as one thing: a faint ground of its own under both halves
/// and an outline round them, with a fine line between the halves while
/// neither is lit. In the column that ground stays grey while the pair is on
/// screen, and the page the keys go to is the card any tab you're on is: as
/// a faint grey on a card under both, it was the darker of the two and
/// hardly told apart. Across the top the whole pair is the card. Two lit
/// halves there, the live one and the one under the pointer, meet square
/// where they touch, so the two greys join with no notch between their
/// corners.
struct SplitTabItem: View {
    @ObservedObject var browser: Browser
    @ObservedObject var prefs: Preferences
    /// Its pages, in order: two to four. Each half watches its own.
    let pages: [Tab]
    /// Across the top: the item's width. Nil in the column, which is as wide
    /// as the column.
    let width: CGFloat?
    /// One line's height in the column; the whole strip's across the top.
    let height: CGFloat
    let live: Bool
    var focusedID: Tab.ID? = nil
    let interactive: Bool

    /// The split's own name (TabSplit.name): one line, whatever its pages.
    var name: String? = nil

    @Environment(\.greys) private var greys
    /// The page under the pointer. Not private: a test starts it on a half.
    @State var hovered: Tab.ID? = nil
    /// Carried and about to come apart: the half that stays dims.
    @ObservedObject private var separation = PairSeparation.shared

    private var stacked: Bool { width == nil }
    /// The whole pair a card, as the tab you're on is: across the top, and
    /// on one line under its name.
    private var raised: Bool { live && (!stacked || name != nil) }
    /// Its outline and the lines between its pages, for the ground they lie on.
    private var hairline: Color { raised ? greys.hairlineOnRaised : greys.hairlineOnTile }
    /// Across the top, the outline is as tall as a tab's pill (28 points)
    /// rather than the strip, so a pair stands as high as the tabs beside it.
    private var inset: CGFloat { stacked ? 0 : max(0, (height - SplitTabHalf.pillHeight) / 2) }
    private var focused: Tab.ID? { live ? (focusedID ?? browser.activeID) : nil }

    var body: some View {
        Group {
            if let name {
                SplitNameRow(browser: browser, prefs: prefs, name: name, pages: pages, focused: focused,
                             stacked: stacked, height: height, interactive: interactive,
                             leaving: pages.contains { $0.id == separation.leaving } ? separation.leaving : nil,
                             hovered: $hovered)
                    .frame(width: width)
            } else if stacked {
                VStack(spacing: 0) {
                    ForEach(pages.indices, id: \.self) { index in
                        half(at: index)
                    }
                }
                .overlay(alignment: .top) {
                    // A line between each two, gone while either is lit.
                    ZStack(alignment: .top) {
                        ForEach(1..<max(1, pages.count), id: \.self) { index in
                            Rectangle()
                                .fill(hairline)
                                .frame(height: 1)
                                .padding(.horizontal, 10)
                                .offset(y: CGFloat(index) * height - 0.5)
                                .opacity(lit(pages[index - 1]) || lit(pages[index]) ? 0 : 1)
                        }
                    }
                    .allowsHitTesting(false)
                }
            } else {
                HStack(spacing: 0) {
                    ForEach(pages.indices, id: \.self) { index in
                        if index > 0 {
                            Rectangle()
                                .fill(hairline)
                                .frame(width: 1)
                                .padding(.vertical, inset + 6)
                        }
                        half(at: index)
                    }
                }
                .frame(width: width, height: height)
                // Only leaving the whole item clears the half: the line
                // between two halves is no half's, and must not blink the
                // cross away on the way from one to the other.
                .onHover { if !$0 { hovered = nil } }
            }
        }
        .background {
            Group {
                if raised {
                    LiveGround().modifier(LiveTurn())
                } else {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(greys.tile)
                        .transition(.resting)
                }
            }
            .padding(.vertical, inset)
            .allowsHitTesting(false)
            .animation(Motion.quick, value: live)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(hairline, lineWidth: raised && greys.lifts ? 0 : 1)
                .padding(.vertical, inset)
                .allowsHitTesting(false)
                .animation(Motion.quick, value: live)
        }
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name ?? "Split tabs")
        .animation(Motion.quick, value: hovered)
    }

    /// A half wearing a grey: the live one, a selected one, the one under
    /// the pointer.
    private func lit(_ tab: Tab) -> Bool {
        focused == tab.id || hovered == tab.id || browser.selectedTabIDs.contains(tab.id)
    }

    private func half(at index: Int) -> some View {
        let tab = pages[index]
        let count = CGFloat(pages.count)
        return SplitTabHalf(
            browser: browser,
            prefs: prefs,
            tab: tab,
            nav: tab.nav,
            focused: focused == tab.id,
            stacked: stacked,
            first: index == 0,
            last: index == pages.count - 1,
            joinedBefore: !stacked && index > 0 && lit(pages[index - 1]),
            joinedAfter: !stacked && index < pages.count - 1 && lit(pages[index + 1]),
            height: height,
            titleRoom: width.map { ($0 - (count - 1)) / count - SplitTabHalf.fixed },
            interactive: interactive,
            hovered: $hovered
        )
        .frame(maxWidth: .infinity, maxHeight: stacked ? height : .infinity)
        .opacity(staying(tab) ? 0.35 : 1)
        .animation(Motion.quick, value: separation.leaving)
    }

    /// The other pages of the one a carried split is letting go of.
    private func staying(_ tab: Tab) -> Bool {
        guard let leaving = separation.leaving, leaving != tab.id else { return false }
        return pages.contains { $0.id == leaving }
    }
}

struct SplitTabHalf: View {
    /// A half's grey across the top: a tab's pill, 15 points of mark and 6
    /// above and below.
    static let pillHeight: CGFloat = 28
    /// A half's own parts across the top, end to end: its air at the left,
    /// the mark, the gap after it, its air at the right. Everything but the
    /// title.
    static let fixed: CGFloat = 9 + 13 + 5 + 4

    @Environment(\.greys) private var greys
    @ObservedObject var browser: Browser
    /// Where this window has its tabs (#502).
    private var layout: TabLayout { browser.layout }
    @ObservedObject var prefs: Preferences
    @ObservedObject var tab: Tab
    @ObservedObject var nav: Navigation
    let focused: Bool
    let stacked: Bool
    /// The top half in the column, the left one across the top.
    let first: Bool
    /// The bottom one in the column, the right one across the top.
    let last: Bool
    /// The half before (above, left of) this one is lit too: the corners
    /// where the two touch are square, so the greys meet without a notch.
    let joinedBefore: Bool
    /// The half after it is lit too.
    let joinedAfter: Bool
    private var joined: Bool { joinedBefore || joinedAfter }
    let height: CGFloat
    /// Across the top, what the title gets; nil in the column.
    let titleRoom: CGFloat?
    /// Too narrow for three letters or so of a title (Metrics.tabTitleRoom):
    /// the mark alone, as a narrow tab has, never the mark and a lone "…".
    private var narrow: Bool { titleRoom.map { $0 < Metrics.tabTitleRoom } ?? false }
    let interactive: Bool
    @Binding var hovered: Tab.ID?
    @State private var selectedOnPress = false
    /// On the cross itself: the rest of the half steps back (TabCross).
    @State private var overCross = false

    private var hovering: Bool { hovered == tab.id }
    private var title: String { tab.label.isEmpty ? "New Tab" : tab.label }
    private var playing: Bool { !nav.loading && (tab.noisy || tab.muted) }
    /// Never in a copy that takes no clicks (the map of every space's rows):
    /// a second field there takes the keys and ends the edit (see SideRow).
    private var editing: Bool { interactive && browser.editingTab == tab.id }
    /// Where the page is, said on the half you're on (Settings › Tabs › Show
    /// the address on the tab you're on).
    /// With room for the site's name beside its lock and port; else the
    /// title stands in for it. A warning is said however little room.
    private var rest: AtRest? {
        guard focused && !editing && !narrow, let said = AtRest.said(tab.restAddress, always: layout.saysAddressOnTab) else { return nil }
        guard let titleRoom, !said.warns else { return said }
        return titleRoom - AtRestLine.besideName(said, size: 12) >= Metrics.tabTitleRoom ? said : nil
    }
    private var atRest: Bool { rest != nil }
    private var dim: Bool { prefs.dimsSleepingTabs && tab.asleep && !focused && !hovering }
    /// The peek opened from it, up or waiting: at its line's end in the
    /// column, under the cross, and on its mark across the top.
    private var peek: Tab? { browser.peek(of: tab) }

    private var laidOut: some View {
        row
            .padding(.leading, stacked ? 0 : 9)
            .padding(.trailing, stacked ? 7 : 4)
            .frame(height: stacked ? height : Self.pillHeight)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { ground.animation(Motion.quick, value: focused).animation(Motion.quick, value: joined) }
            .frame(height: height)
            .contentShape(Rectangle())
    }

    /// Picked with ⌘ or ⇧: its edge.
    private func ringed(_ content: some View) -> some View {
        content.overlay {
            if browser.selectedTabIDs.contains(tab.id) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Palette.ring, lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
    }

    private var handled: some View {
        ringed(laidOut
            .modifier(OneClick(double: false) {
                guard !stacked || !selectedOnPress, TabClick.flags.intersection([.command, .shift, .option]).isEmpty else { return }
                browser.clearTabSelection()
                if focused { browser.beginTabEdit(tab) }
                else { browser.focusPane(tab) }
            })
            .modifier(ModifiedTabClick {
                if !editing { browser.extendTabSelection(to: tab, modifiers: $0) }
            })
            .modifier(OptionClick { if !editing { browser.optionClick(tab) } }))
            .overlay { MiddleClick(tap: true, drop: browser.prefs.splitView ? (browser, tab) : nil) { browser.closeTab(tab) } }
            .onHover { over in
                if over { hovered = tab.id }
                // In the column each line is on its own; across the top the
                // item clears it, so a half keeps its cross till another takes it.
                else if stacked, hovered == tab.id { hovered = nil }
            }
            .help(title)
            .modifier(SpokenTab(tab, in: browser, live: focused, editing: editing, half: true, rest: rest,
                                asking: browser.paneQuestions.contains { $0.tab == tab.id },
                                peeked: peek != nil) { browser.closeTab(tab) })
            .contextMenu { TabMenu(browser: browser, tab: tab, close: { browser.closeTab(tab) }) }
    }

    var body: some View {
        if interactive {
            handled
        } else {
            // One of the map's: only its picture (see SideRow's body).
            ringed(laidOut)
        }
    }

    /// The grey's shape: round, but across the top square on the side it
    /// shares with the other half while that one is lit too.
    private var shape: UnevenRoundedRectangle {
        let round: CGFloat = 10
        // Square where it meets a lit neighbour; round at the ends and
        // beside one that isn't.
        let before: CGFloat = !first && joinedBefore ? 0 : round
        let after: CGFloat = !last && joinedAfter ? 0 : round
        return UnevenRoundedRectangle(cornerRadii: .init(topLeading: before, bottomLeading: before,
                                                         bottomTrailing: after, topTrailing: after),
                                      style: .continuous)
    }

    @ViewBuilder
    private var ground: some View {
        if focused {
            ZStack(alignment: .leading) {
                // Outside the clip, or the card would lose its shadow.
                if stacked { LiveGround() }
                ZStack(alignment: .leading) {
                    if !stacked { Rectangle().fill(greys.washOnTile) }
                    if prefs.showsReading, !narrow {
                        GeometryReader { geo in
                            ReadingFill(meter: tab.meter, width: geo.size.width)
                        }
                    }
                }
                .clipShape(shape)
            }
            .modifier(LiveTurn())
        } else if browser.selectedTabIDs.contains(tab.id) {
            shape.fill(greys.washOnTile).transition(.resting)
        } else if hovering {
            shape.fill(greys.hoverOnTile).transition(.resting)
        }
    }

    private var row: some View {
        HStack(spacing: stacked ? 8 : 5) {
            titleContent
                .stepsBack(overCross && hovering)
                .padding(.leading, stacked ? 10 : 0)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: stacked ? height : 16)
                .contentShape(Rectangle())
                .modifier(TabPress(enabled: stacked && interactive && !editing && !browser.isPickedAmongOthers(tab), active: focused, selected: $selectedOnPress) {
                    browser.clearTabSelection()
                    browser.focusPane(tab)
                })
            if !editing {
                if interactive { TabNumber(numbers: browser.tabNumbers, id: tab.id) }
                status
                // In the column each line has its own cross at its own end,
                // one under the other. Across the top the half under the
                // pointer has its own, taking its place from the title, as a
                // tab's does (#1030).
                if interactive && stacked {
                    closeButton
                        .overlay(alignment: .trailing) {
                            if let peek { PeekBadge(page: peek, size: 16).opacity(hovering ? 0 : 1).allowsHitTesting(false) }
                        }
                }
                else if interactive && hovering && browser.editingTab == nil {
                    closeButton
                        .help(closing)
                        .transition(.opacity)
                }
            }
        }
    }

    @ViewBuilder
    private var titleContent: some View {
        if editing {
            TabAddressField(browser: browser, size: stacked ? prefs.sideTitle - 0.5 : 12.5)
                .frame(height: stacked ? prefs.sideMark : 16)
        } else {
            HStack(spacing: stacked ? 8 : 5) {
                if prefs.glyph == .icons || !tab.isBlank || narrow {
                    Mark(icon: prefs.glyph == .icons ? tab.icon : nil, letter: tab.monogram, size: stacked ? prefs.sideMark : 13, dim: dim, globe: prefs.glyph == .icons)
                        .frame(width: stacked ? prefs.sideMark - 1 : 13, height: stacked ? prefs.sideMark - 1 : 13)
                        .overlay(alignment: .topTrailing) {
                            if !stacked, let peek { PeekBadge(page: peek, size: 11).offset(x: 5, y: -4) }
                        }
                }
                if tab.shy {
                    Image(systemName: "eye.slash")
                        .font(.system(size: 9))
                        .foregroundStyle(greys.muted)
                }
                if !narrow {
                    if !tab.blockedPopups.isEmpty { PopupSign(browser: browser, tab: tab) }
                    if tab.translation != nil { TranslateSign(tab: tab) }
                }
                // The page is asking something, over its half of the stage.
                if browser.paneQuestions.contains(where: { $0.tab == tab.id }) {
                    Circle()
                        .fill(greys.muted)
                        .frame(width: 5, height: 5)
                        .accessibilityLabel("Asking a question")
                }
                if !narrow {
                    TitleAtRest(label: title, rest: rest, shown: atRest, hovering: hovering,
                                size: stacked ? prefs.sideTitle : 12,
                                colour: focused ? Palette.ink : hovering ? Palette.ink : greys.muted,
                                roomy: stacked, live: stacked && focused, record: stacked ? nil : tab.id)
                }
            }
        }
    }

    @ViewBuilder
    private var status: some View {
        if playing {
            Speaker(tab: tab)
                .padding(.trailing, stacked && hovering ? 3 : 0)
        } else if nav.loading && !(stacked && hovering) {
            Ring(size: 10)
                .padding(.trailing, 3)
        }
    }

    /// Which page the cross at the end of this half closes.
    private var closing: String {
        guard first || last else { return "Close this page" }
        let edge = browser.split(for: tab)?.axis.edges[first ? 0 : 1] ?? (first ? .left : .right)
        return switch edge {
        case .left, .right: "Close the \(edge.rawValue) page"
        case .top: "Close the upper page"
        case .bottom: "Close the lower page"
        }
    }

    private var closeButton: some View {
        // Across the top the halves are short of room: a smaller key, clear
        // of the title.
        let key = stacked ? CrossKey.fitted(height: height, middle: 14.5)
            : .fitted(height: Self.pillHeight, middle: 11.5, largest: 20)
        let reach = stacked ? max(26, 2 * (key.end - 14.5)) : 26
        return TabCross(shown: hovering, symbol: "xmark", key: key, over: $overCross) { down in
            CloseClick(armed: hovering, tab: tab.id, pressing: { down.wrappedValue = $0 }) { browser.closeTab(tab) }
                .frame(width: reach, height: stacked ? height : Self.pillHeight)
        }
        .padding(.leading, stacked ? max(0, key.end - 30) : 0)
    }
}
