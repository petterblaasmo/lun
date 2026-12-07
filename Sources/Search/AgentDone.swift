import SwiftUI

// An agent done: where its card with Stop was, "Done", with its Summary.
// Its pages signed in as you (open_tab with live) stay, as a page you might
// still want, listed under it as they were under its card, a click showing
// one in your stage; one × closes them all and puts Done away. Its other
// pages went with it. Done says so in the window only, never in a
// notification (AgentNeeds): the agent's chat says it too.
//
// The next agent here puts a Done with nothing left away; one with pages
// left stays until you close them.

@MainActor
final class AgentDone: ObservableObject {
    static let shared = AgentDone()

    @MainActor
    final class Done: Identifiable {
        let id = UUID()
        let client: String
        fileprivate(set) var pages: [Tab.ID]
        weak var browser: Browser?
        /// What it did (AgentSummary), and whether that is open.
        fileprivate(set) var summary: AgentSummary
        fileprivate(set) var summaryOpen = false

        init(client: String, pages: [Tab.ID], browser: Browser, summary: AgentSummary) {
            self.client = client
            self.pages = pages
            self.browser = browser
            self.summary = summary
        }

        /// Its pages still open, in the order it opened them.
        var left: [Tab] {
            guard let browser else { return [] }
            return pages.compactMap { id in browser.agentPages.first { $0.id == id } }
        }
    }

    /// One for each window.
    @Published private(set) var all: [Done] = []

    /// An agent gone: Done in its window, if it did anything or left a page.
    /// A Done already there gives its pages still open to this one, so
    /// none is left with nowhere to close it from.
    func finished(client: String, pages: [Tab], in browser: Browser, summary: AgentSummary) {
        let before = done(in: browser)?.left.map(\.id) ?? []
        all.removeAll { $0.browser === browser || $0.browser == nil }
        let ids = before + pages.map(\.id).filter { !before.contains($0) }
        guard !ids.isEmpty || !summary.isEmpty else { return }
        all.append(Done(client: client.isEmpty ? "Agent" : client, pages: ids, browser: browser, summary: summary))
    }

    func done(in browser: Browser) -> Done? { all.first { $0.browser === browser } }

    /// Another agent here: a Done with nothing left goes.
    func arrived(in browser: Browser) {
        guard let done = done(in: browser), done.left.isEmpty else { return }
        all.removeAll { $0 === done }
    }

    /// Its ×: its pages closed, and Done put away.
    func close(_ done: Done) {
        if let browser = done.browser {
            for tab in done.left {
                AgentWatch.shared.close(tab.id)
                browser.closeAgentPage(tab)
            }
        }
        all.removeAll { $0 === done }
    }

    /// Summary, open or closed.
    func showSummary(_ open: Bool, for done: Done) {
        guard done.summaryOpen != open else { return }
        done.summaryOpen = open
        objectWillChange.send()
    }

    /// For the bench.
    var state: [[String: Any]] {
        all.map { done in
            ["client": done.client, "left": done.left.map { Bench.short($0) },
             "summary": done.summary.text(client: done.client), "summaryOpen": done.summaryOpen]
        }
    }
}

/// Done where its card with Stop was: the column's card with its pages
/// under it, its icon, or the strip's pill (AgentStatus's styles), with
/// Summary over it and × to close its pages and put it away.
struct AgentDoneStatus: View {
    @ObservedObject var browser: Browser
    let style: AgentStatus.Style
    @ObservedObject private var done = AgentDone.shared
    @ObservedObject private var agents = AgentControl.shared
    @Environment(\.greys) private var greys
    @State private var hovering = false

    /// Shown in the window: no agent's card there now, or pages of its
    /// left to close.
    static func shown(in browser: Browser) -> Bool {
        guard let done = AgentDone.shared.done(in: browser) else { return false }
        return AgentControl.shared.shownIn != ObjectIdentifier(browser) || !done.left.isEmpty
    }

    var body: some View {
        if Self.shown(in: browser), let each = done.done(in: browser) {
            Group {
                switch style {
                case .icon:
                    IconButton("checkmark.circle", label: "\(each.client) is done", glyph: 13, weight: .regular, size: 28, hit: 28,
                               wash: greys.hover, tip: "\(each.client) is done. Click for what it did.") {
                        done.showSummary(true, for: each)
                    }
                case .row: card(each)
                case .door: pill(each)
                }
            }
            .popover(isPresented: Binding(get: { each.summaryOpen }, set: { done.showSummary($0, for: each) }),
                     arrowEdge: style == .door ? .bottom : .trailing) {
                AgentSummaryPanel(done: each)
                    .frame(width: 380, height: 280)
            }
        }
    }

    private func summary(_ each: AgentDone.Done) -> some View {
        CardButton(title: "Summary", act: { done.showSummary(!each.summaryOpen, for: each) })
            .help("What \(each.client) did: pages, fields changed and what it pressed")
    }

    private func cross(_ each: AgentDone.Done) -> some View {
        let pages = each.left.count
        let tip = pages == 0 ? "Put away" : pages == 1 ? "Close its page" : "Close its \(pages) pages"
        return IconButton("xmark", label: tip, glyph: 9, weight: .semibold, size: 18, hit: 22, wash: greys.hover, tip: tip) {
            done.close(each)
        }
    }

    private func card(_ each: AgentDone.Done) -> some View {
        let pages = each.left
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle").font(.system(size: 12)).foregroundStyle(Palette.muted)
                VStack(alignment: .leading, spacing: 0) {
                    Text(each.client)
                        .font(.system(size: browser.prefs.sideTitle))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .foregroundStyle(hovering ? Palette.ink : Palette.muted)
                    Text("Done").font(.system(size: 12)).foregroundStyle(Palette.muted).lineLimit(1)
                }
                .layoutPriority(-1)
                Spacer(minLength: 0)
                summary(each)
                cross(each)
            }
            .frame(height: AgentDoneStatus.cardHeight(row: browser.layout.sideRow))
            if !pages.isEmpty {
                VStack(spacing: 0) {
                    ForEach(pages) { tab in
                        AgentPageRow(tab: tab, client: each.client, need: nil) { [browser] in
                            AgentLab.shared.watch(tab, client: each.client, in: browser)
                        }
                    }
                }
                .padding(.bottom, 4)
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(hovering ? greys.hover : .clear))
        .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .onHover { hovering = $0 }
        .animation(Motion.quick, value: hovering)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(each.client) is done")
    }

    private func pill(_ each: AgentDone.Done) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "checkmark.circle").font(.system(size: 10, weight: .medium)).foregroundStyle(Palette.muted)
            Text("\(each.client) · Done")
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .foregroundStyle(hovering ? Palette.ink : Palette.soft)
            summary(each).padding(.leading, 2)
            cross(each)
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
        .accessibilityLabel("\(each.client) is done")
    }

    /// The card's height in the column: two lines, as the agent's with
    /// "Always allowed".
    static func cardHeight(row: CGFloat) -> CGFloat { AgentStatus.cardHeight(row: row, auto: true) }

    /// With its pages' rows under it.
    @MainActor
    static func height(in browser: Browser, row: CGFloat) -> CGFloat {
        let pages = AgentDone.shared.done(in: browser)?.left.count ?? 0
        return cardHeight(row: row) + (pages > 0 ? CGFloat(pages) * AgentStatus.tabRow + 4 : 0)
    }
}
