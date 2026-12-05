import Foundation

// Watch Beside, from an agent's line (AgentLine): the tab of yours the agent
// works in, beside the page you are on, so you see what it does without
// leaving your own. A pane of the stage for as long as you watch, never a
// split of the row: the agent's tab stays in its group and in its place,
// nothing of it is written to the session, and Separate or the button again
// puts it away. Following it (AgentFollow) is the other way to watch; one
// turns the other off.
//
// Shown while the page in front is a tab of yours that is in no split, with
// Split View on: beside an agent's own tab, or inside a split, there is no
// room for it.

@MainActor
final class AgentBeside: ObservableObject {
    static let shared = AgentBeside()

    /// The stage's pair, one for every window: never in `Browser.splits`.
    let id = UUID()
    /// Your page's share, and the agent's, as the divider last left them.
    @Published private(set) var sizes: [Double] = [0.55, 0.45]

    /// The agent's tab beside the page in front in this window, if any.
    static func tab(in browser: Browser) -> Tab? {
        guard browser.prefs.splitView, let active = browser.active, !active.bench, !active.shy,
              browser.split(for: active) == nil else { return nil }
        for session in AgentControl.shared.beside where session.browser === browser {
            if let tab = session.besideTab, tab !== active, browser.tabs.contains(where: { $0 === tab }) { return tab }
        }
        return nil
    }

    /// The pair the stage shows: your page, then the agent's.
    func pair(_ yours: Tab, _ agents: Tab) -> TabSplit {
        TabSplit(id: id, tabs: [yours.id, agents.id], sizes: sizes, focused: yours.id)
    }

    func isPair(_ split: TabSplit?) -> Bool { split?.id == id }

    /// The divider let go, or evened.
    func commit(_ sizes: [Double]) {
        guard sizes.count == 2, sizes != self.sizes else { return }
        self.sizes = TabSplit.clamp(sizes)
    }

    /// The agent moved to another tab, began or stopped, or went: the stage
    /// asks again.
    func changed() { objectWillChange.send() }

    /// Turned on from the agent's own tab: back to the tab of yours you were
    /// on last, with the agent's beside it.
    static func back(in browser: Browser, from agents: Tab) {
        guard browser.activeID == agents.id else { return }
        let yours = browser.tabs.filter { !$0.bench && !$0.shy && browser.split(for: $0) == nil && !$0.isBlank }
        if let last = yours.max(by: { $0.touched < $1.touched }) { browser.select(last) }
    }
}
