import SwiftUI

// Over the page of a split under the pointer, with Settings › Browsing ›
// Mouse and trackpad › Controls over a page in Split View on: a small
// capsule at its top with what was only in the divider's right-click menu
// and the Tabs menu. Move the page left or right (up or down where they lie
// one above the other), take it out of the split as a tab of its own, or
// close it; the others stay together. Each button does what its menu item
// does, so the two never disagree.

/// The capsule itself, over the top of one page of a split.
struct SplitPaneControls: View {
    @ObservedObject var browser: Browser
    let tab: Tab
    /// Where the page stands in its split, from the first, of `count`.
    let index: Int
    let count: Int

    var body: some View {
        HStack(spacing: 2) {
            let lying = browser.split(for: tab)?.axis == .vertical
            Door(icon: lying ? "chevron.up" : "chevron.left", help: lying ? "Move Up" : "Move Left") { browser.moveInSplit(tab, by: -1) }
                .disabled(index == 0)
                .opacity(index == 0 ? 0.35 : 1)
            Door(icon: lying ? "chevron.down" : "chevron.right", help: lying ? "Move Down" : "Move Right") { browser.moveInSplit(tab, by: 1) }
                .disabled(index == count - 1)
                .opacity(index == count - 1 ? 0.35 : 1)
            // Remove from Split View in the tab's menu; of a pair, the same
            // as Separate Split Tabs.
            Door(icon: "rectangle.portrait.and.arrow.right", help: "Remove from Split View") { browser.leaveSplit(tab, inRow: true) }
            // As the row's cross: a grouped page is put to sleep rather than closed.
            Door(icon: "xmark", help: browser.putsAway(tab) ? "Put to Sleep" : "Close Tab") { browser.closeTab(tab) }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .elevated(.float, in: Capsule(style: .continuous))
    }
}
