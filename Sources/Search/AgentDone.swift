import SwiftUI

// An agent done, with tabs of its own left in your window (live tabs: they
// stay when it goes, as a page you might still want): under each, where its
// line was, a line offering to close them in one go, or to keep them. A tab
// of its own you clicked or typed in is yours: never closed by this, said
// so, and kept. Closing them is otherwise up to you, as it always was; and
// agents are asked to close what they are done with themselves (close_tab).
//
// An agent that worked only in pages of its own, out of sight, and left
// nothing in your window: where its card with Stop was, "Done", with its
// Summary, until you put it away or the next agent comes (AgentDoneStatus).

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
    /// Agents done with nothing left in your window, one for each window.
    @Published private(set) var away: [Offer] = []

    /// An agent gone: its tabs still in your window, offered.
    func finished(client: String, tabs: [Tab], touched: Set<Tab.ID>, in browser: Browser, summary: AgentSummary) {
        guard !tabs.isEmpty else { return }
        // One agent at a time works in your rows: a newer offer replaces one there.
        all.removeAll { $0.browser === browser || $0.browser == nil }
        let ids = Set(tabs.map(\.id))
        all.append(Offer(client: client.isEmpty ? "Agent" : client, tabs: ids,
                         touched: touched.intersection(ids), browser: browser, summary: summary))
    }

    /// An agent gone, none of its tabs in your window: its summary where
    /// its card was, if it did anything.
    func finishedAway(client: String, in browser: Browser, summary: AgentSummary) {
        away.removeAll { $0.browser === browser || $0.browser == nil }
        guard !summary.isEmpty else { return }
        away.append(Offer(client: client.isEmpty ? "Agent" : client, tabs: [], touched: [], browser: browser, summary: summary))
    }

    /// The one done in this window, with nothing left in it.
    func away(in browser: Browser) -> Offer? { away.first { $0.browser === browser } }

    /// Put away, or another agent here now.
    func dismissAway(in browser: Browser) {
        guard away.contains(where: { $0.browser === browser }) else { return }
        away.removeAll { $0.browser === browser }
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
    var awayState: [[String: Any]] {
        away.map { ["client": $0.client, "summary": $0.summary.text(client: $0.client), "summaryOpen": $0.summaryOpen] }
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

/// An agent done in pages out of sight, where its card with Stop was: the
/// column's card, its icon, or the strip's pill (AgentStatus's styles), with
/// Summary over it and a cross to put it away.
struct AgentDoneStatus: View {
    @ObservedObject var browser: Browser
    let style: AgentStatus.Style
    @ObservedObject private var done = AgentDone.shared
    @ObservedObject private var agents = AgentControl.shared
    @Environment(\.greys) private var greys
    @State private var hovering = false

    /// Shown in the window: nothing of an agent's there now.
    static func shown(in browser: Browser) -> Bool {
        AgentControl.shared.shownIn != ObjectIdentifier(browser) && AgentDone.shared.away(in: browser) != nil
    }

    var body: some View {
        if Self.shown(in: browser), let offer = done.away(in: browser) {
            Group {
                switch style {
                case .icon:
                    IconButton("checkmark.circle", label: "\(offer.client) is done", glyph: 13, weight: .regular, size: 28, hit: 28,
                               wash: greys.hover, tip: "\(offer.client) is done. Click for what it did.") {
                        done.showSummary(true, for: offer)
                    }
                case .row: card(offer)
                case .door: pill(offer)
                }
            }
            .popover(isPresented: Binding(get: { offer.summaryOpen }, set: { done.showSummary($0, for: offer) }),
                     arrowEdge: style == .door ? .bottom : .trailing) {
                AgentSummaryPanel(offer: offer)
                    .frame(width: 380, height: 280)
            }
        }
    }

    private func summary(_ offer: AgentDone.Offer) -> some View {
        CardButton(title: "Summary", act: { done.showSummary(!offer.summaryOpen, for: offer) })
            .help("What \(offer.client) did: pages, fields changed and what it pressed")
    }

    private func cross(_ offer: AgentDone.Offer) -> some View {
        IconButton("xmark", label: "Put away", glyph: 9, weight: .semibold, size: 18, hit: 22, wash: greys.hover, tip: "Put away") {
            if let browser = offer.browser { done.dismissAway(in: browser) }
        }
    }

    private func card(_ offer: AgentDone.Offer) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle").font(.system(size: 12)).foregroundStyle(Palette.muted)
            VStack(alignment: .leading, spacing: 0) {
                Text(offer.client)
                    .font(.system(size: browser.prefs.sideTitle))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundStyle(hovering ? Palette.ink : Palette.muted)
                Text("Done").font(.system(size: 12)).foregroundStyle(Palette.muted).lineLimit(1)
            }
            .layoutPriority(-1)
            Spacer(minLength: 0)
            summary(offer)
            cross(offer)
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .frame(height: AgentDoneStatus.cardHeight(row: browser.layout.sideRow))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(hovering ? greys.hover : .clear))
        .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .onHover { hovering = $0 }
        .animation(Motion.quick, value: hovering)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(offer.client) is done")
    }

    private func pill(_ offer: AgentDone.Offer) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "checkmark.circle").font(.system(size: 10, weight: .medium)).foregroundStyle(Palette.muted)
            Text("\(offer.client) · Done")
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .foregroundStyle(hovering ? Palette.ink : Palette.soft)
            summary(offer).padding(.leading, 2)
            cross(offer)
        }
        .padding(.leading, 8)
        .padding(.trailing, 2)
        .padding(.vertical, 2)
        .background(Palette.ground.opacity(hovering ? 1 : 0.6), in: Capsule())
        .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1))
        .contentShape(Capsule())
        .fixedSize()
        .onHover { hovering = $0 }
        .animation(Motion.quick, value: hovering)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(offer.client) is done")
    }

    /// The card's height in the column: two lines, as the agent's with
    /// "Always allowed".
    static func cardHeight(row: CGFloat) -> CGFloat { AgentStatus.cardHeight(row: row, auto: true) }
}
