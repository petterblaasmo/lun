import SwiftUI

/// A split under a name of its own (TabSplit.name): one line, with its
/// pages' icons and the name in place of their titles. A press on an icon
/// goes to that page, one on the name to the page last gone to. What lies
/// under it, the grey or the card of the tab you're on, is SplitTabItem's.
struct SplitNameRow: View {
    @Environment(\.greys) private var greys
    @ObservedObject var browser: Browser
    @ObservedObject var prefs: Preferences
    let name: String
    let pages: [Tab]
    /// The page the keys go to, while the split is on screen.
    let focused: Tab.ID?
    /// In the column rather than across the top.
    let stacked: Bool
    let height: CGFloat
    let interactive: Bool
    /// The page a carried split is letting go of (PairSeparation).
    let leaving: Tab.ID?
    @Binding var hovered: Tab.ID?
    @State private var selectedOnPress = false
    @State private var overCross = false

    private var front: Tab {
        let id = focused ?? browser.split(for: pages[0])?.focused
        return pages.first { $0.id == id } ?? pages[0]
    }
    private var hovering: Bool { hovered != nil }
    /// Never in a copy that takes no clicks, as in a half (SplitTabHalf).
    private var editing: Bool { interactive && pages.contains { browser.editingTab == $0.id } }
    private var selected: Bool { pages.contains { browser.selectedTabIDs.contains($0.id) } }
    private var titles: String { pages.map { $0.label.isEmpty ? "New Tab" : $0.label }.joined(separator: "\n") }

    var body: some View {
        if interactive {
            row
                .modifier(OneClick(double: false) {
                    guard !selectedOnPress, TabClick.flags.intersection([.command, .shift, .option]).isEmpty else { return }
                    browser.clearTabSelection()
                    if focused != nil { browser.beginTabEdit(front) } else { browser.focusPane(front) }
                })
                .modifier(ModifiedTabClick { if !editing { browser.extendTabSelection(to: front, modifiers: $0) } })
                .modifier(OptionClick { if !editing { browser.optionClick(front) } })
                .overlay { MiddleClick(tap: true, drop: prefs.splitView ? (browser, front) : nil) { close() } }
                .onHover { hovered = $0 ? front.id : nil }
                .contextMenu { TabMenu(browser: browser, tab: front, close: { browser.closeTab(front) }) }
        } else {
            row
        }
    }

    private var row: some View {
        HStack(spacing: stacked ? 8 : 5) {
            if editing {
                TabAddressField(browser: browser).frame(height: 16)
            } else {
                HStack(spacing: 4) {
                    ForEach(pages) { tab in
                        SplitNameMark(browser: browser, prefs: prefs, tab: tab, focused: focused == tab.id,
                                      rests: focused != nil && focused != tab.id || leaving != nil && leaving != tab.id,
                                      size: stacked ? 16 : 13, height: height, interactive: interactive,
                                      selected: $selectedOnPress)
                    }
                }
                FadingLine(text: name)
                    .font(.system(size: stacked ? prefs.sideTitle : 12, weight: focused != nil ? .medium : .regular))
                    .foregroundStyle(focused != nil || hovering ? Palette.ink : greys.muted)
                    .stepsBack(overCross && hovering)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: stacked ? height : 16)
                    .contentShape(Rectangle())
                    .modifier(TabPress(enabled: stacked && interactive && !browser.isPickedAmongOthers(front), active: focused != nil,
                                       selected: $selectedOnPress) {
                        browser.clearTabSelection()
                        browser.focusPane(front)
                    })
                    .help(titles)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(name)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { browser.focusPane(front) }
                    .accessibilityAction(named: "Close split") { close() }
                if interactive { TabNumber(numbers: browser.tabNumbers, id: pages[0].id) }
                ForEach(pages) { SplitNameSign(tab: $0, nav: $0.nav, hidden: stacked && hovering) }
                if interactive, stacked || hovering { cross }
            }
        }
        .padding(.leading, stacked ? 10 : 9)
        .padding(.trailing, stacked ? 7 : 4)
        .frame(height: stacked ? height : 28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
            if focused == nil, selected { shape.fill(greys.washOnTile) } else if focused == nil, hovering { shape.fill(greys.hoverOnTile) }
        }
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Palette.ring, lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
        .frame(height: height)
        .contentShape(Rectangle())
    }

    private var cross: some View {
        let key = stacked ? CrossKey.fitted(height: height, middle: 14.5) : .fitted(height: 28, middle: 11.5, largest: 20)
        let reach = stacked ? max(26, 2 * (key.end - 14.5)) : 26
        return TabCross(shown: hovering, symbol: "xmark", key: key, over: $overCross) { down in
            CloseClick(armed: hovering, tab: front.id, pressing: { down.wrappedValue = $0 }) { close() }
                .frame(width: reach, height: stacked ? height : 28)
        }
        .padding(.leading, stacked ? max(0, key.end - 30) : 0)
    }

    /// The whole split, as the row is one: pinned, put down (Browser.close),
    /// else every page closed.
    private func close() {
        guard browser.pinnedPair(of: pages[0]) == nil else { return browser.closeTab(front) }
        browser.focusPane(front)
        browser.closeSplit()
    }
}

/// One of its pages: the icon, quiet while another page of the split on
/// screen has the keys.
private struct SplitNameMark: View {
    @ObservedObject var browser: Browser
    @ObservedObject var prefs: Preferences
    @ObservedObject var tab: Tab
    let focused: Bool
    let rests: Bool
    let size: CGFloat
    let height: CGFloat
    let interactive: Bool
    @Binding var selected: Bool

    private var title: String { tab.label.isEmpty ? "New Tab" : tab.label }

    var body: some View {
        Mark(icon: prefs.glyph == .icons ? tab.icon : nil, letter: tab.monogram, size: size,
             dim: prefs.dimsSleepingTabs && tab.asleep, globe: prefs.glyph == .icons)
            .frame(width: min(size, 15), height: min(size, 15))
            .opacity(rests ? 0.45 : 1)
            .animation(Motion.quick, value: rests)
            .frame(height: height)
            .contentShape(Rectangle())
            .modifier(TabPress(enabled: interactive && !browser.isPickedAmongOthers(tab), active: focused, selected: $selected) {
                browser.clearTabSelection()
                browser.focusPane(tab)
            })
            .help(title)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityValue(focused ? "Focused page" : "")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { browser.focusPane(tab) }
    }
}

/// A page of it loading, or playing sound.
private struct SplitNameSign: View {
    @ObservedObject var tab: Tab
    @ObservedObject var nav: Navigation
    /// The ring makes room for the cross, as in a tab's row.
    let hidden: Bool

    var body: some View {
        if !nav.loading, tab.noisy || tab.muted {
            Speaker(tab: tab)
        } else if nav.loading, !hidden {
            Ring(size: 10)
        }
    }
}
