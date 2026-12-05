import SwiftUI

// An agent done, with tabs of its own left in your window (live tabs: they
// stay when it goes, as a page you might still want): under each, where its
// line was, a line offering to close them in one go, or to keep them. A tab
// of its own you clicked or typed in is yours: never closed by this, said
// so, and kept. Closing them is otherwise up to you, as it always was; and
// agents are asked to close what they are done with themselves (close_tab).

@MainActor
final class AgentDone: ObservableObject {
    static let shared = AgentDone()

    @MainActor
    final class Offer: Identifiable {
        let id = UUID()
        let client: String
        let tabs: Set<Tab.ID>
        fileprivate(set) var touched: Set<Tab.ID>
        weak var browser: Browser?
        /// What it did (AgentSummary), and whether that is open over the line.
        let summary: AgentSummary
        fileprivate(set) var summaryOpen = false

        init(client: String, tabs: Set<Tab.ID>, touched: Set<Tab.ID>, browser: Browser, summary: AgentSummary) {
            self.client = client
            self.tabs = tabs
            self.touched = touched
            self.browser = browser
            self.summary = summary
        }

        /// Its tabs still open.
        var left: [Tab] { browser?.tabs.filter { tabs.contains($0.id) } ?? [] }
        /// The ones it may close: not yours.
        var closable: [Tab] { left.filter { !touched.contains($0.id) } }
    }

    @Published private(set) var all: [Offer] = []

    /// An agent gone: its tabs still in your window, offered.
    func finished(client: String, tabs: [Tab], touched: Set<Tab.ID>, in browser: Browser, summary: AgentSummary) {
        guard !tabs.isEmpty else { return }
        // One agent at a time works in your rows: a newer offer replaces one there.
        all.removeAll { $0.browser === browser || $0.browser == nil }
        let ids = Set(tabs.map(\.id))
        all.append(Offer(client: client.isEmpty ? "Agent" : client, tabs: ids,
                         touched: touched.intersection(ids), browser: browser, summary: summary))
    }

    /// Summary on the line, open or closed.
    func showSummary(_ open: Bool, for offer: Offer) {
        guard offer.summaryOpen != open else { return }
        offer.summaryOpen = open
        objectWillChange.send()
    }

    /// The offer a tab's line is, while the tab is open.
    func offer(for tab: Tab) -> Offer? {
        all.first { $0.tabs.contains(tab.id) && $0.browser?.tabs.contains(where: { $0 === tab }) == true }
    }

    /// A tab of an agent gone, used since: yours too.
    func touched(_ tab: Tab) {
        guard let offer = offer(for: tab), !offer.touched.contains(tab.id) else { return }
        offer.touched.insert(tab.id)
        objectWillChange.send()
    }

    /// Close: its tabs that aren't yours, the one on screen last, as Close
    /// Group does, so no other wakes only to be closed.
    func close(_ offer: Offer) {
        if let browser = offer.browser {
            let going = offer.closable
            for tab in going where !browser.visibleTabIDs.contains(tab.id) { browser.close(tab) }
            for tab in going where browser.visibleTabIDs.contains(tab.id) { browser.close(tab) }
        }
        all.removeAll { $0 === offer }
    }

    /// Keep: the tabs stay, the line goes.
    func keep(_ offer: Offer) {
        all.removeAll { $0 === offer }
    }

    /// What the stage takes from a page for it: the line, where the
    /// agent's own was.
    static func room(_ tab: Tab) -> CGFloat {
        guard !AgentControl.shared.lined.contains(tab.id), let offer = shared.offer(for: tab) else { return 0 }
        return AgentLine.height + (offer.summaryOpen ? DevPanel.height : 0)
    }

    /// For the bench.
    var state: [[String: Any]] {
        all.map { offer in
            ["client": offer.client, "left": offer.left.map { Bench.short($0) },
             "closable": offer.closable.map { Bench.short($0) }, "summary": offer.summary.text(client: offer.client),
             "summaryOpen": offer.summaryOpen]
        }
    }
}

/// The line: which agent, done, with how many tabs; Close and Keep.
struct AgentDoneLine: View {
    let offer: AgentDone.Offer
    @ObservedObject private var done = AgentDone.shared

    var body: some View {
        let left = offer.left.count
        let closable = offer.closable.count
        let yours = left - closable
        HStack(spacing: 12) {
            AgentLineChip(name: offer.client, busy: false)
            Text(words(left: left, yours: yours))
                .font(.system(size: 12))
                .foregroundStyle(LabColours.text)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(-1)
            Spacer(minLength: 0)
            summaryButton
            if closable > 0 {
                DevTextButton(title: closable == 1 ? "Close Tab" : "Close \(closable) Tabs") { done.close(offer) }
                    .help(yours > 0 ? "Close the agent's tabs you haven't used" : "Close the agent's tabs")
                    .fixedSize()
            }
            DevTextButton(title: "Keep") { done.keep(offer) }
                .help("Keep the tabs open")
                .fixedSize()
        }
        .font(.system(size: 12).monospacedDigit())
        .foregroundStyle(LabColours.muted)
        .padding(.leading, 10)
        .padding(.trailing, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LabColours.raised)
        .overlay(alignment: .top) { LabColours.line.frame(height: 1) }
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Coding agent done")
    }

    private var summaryButton: some View {
        let open = offer.summaryOpen
        return Button { done.showSummary(!open, for: offer) } label: {
            Text("Summary")
                .foregroundStyle(open ? LabColours.text : LabColours.muted)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                    .fill(open ? LabColours.fill : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(Gives())
        .fixedSize()
        .help(open ? "Close the summary" : "What the agent did: pages, fields changed and what it pressed")
    }

    private func words(left: Int, yours: Int) -> String {
        let tabs = left == 1 ? "1 tab" : "\(left) tabs"
        guard yours > 0 else { return "Done · \(tabs) left open" }
        return "Done · \(tabs) left open · \(yours == left ? (left == 1 ? "you used it" : "you used them all") : "\(yours) you used stay\(yours == 1 ? "s" : "")")"
    }
}
