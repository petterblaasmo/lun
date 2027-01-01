import SwiftUI

// An agent done: where its row with Stop was, a quiet "Claude Code is
// done", a click away from what it did (AgentSummary). One for each agent,
// not one for the window: two agents done here each say so. Its pages
// signed in as you (open_tab with live) stay, as a page you might still
// want, listed under it as they were under its row, a click showing one in
// your stage; × closes them and puts it away. Its other pages went with it.
// Back and asking for the address one was left on, it gets that page again
// rather than the page a second time: an agent let go after five idle
// minutes, then opening the same Figma file, held it twice (takeBack).
// Done says so in the window only, never in a notification (AgentNeeds):
// the agent's chat says it too.
//
// Stopped by you, it says nothing unless it left pages to close: you know
// it is done. The next agent here puts every Done with nothing left away;
// one with pages stays until you close them. In every style, the column's
// row, its mark in a column of icons, and the strip's pill, it can be put
// away.

@MainActor
final class AgentDone: ObservableObject {
    static let shared = AgentDone()

    @MainActor
    final class Done: Identifiable {
        let id = UUID()
        /// What it calls itself: the same agent, back, is known by it.
        let client: String
        /// What the window called it (AgentSession.name).
        let name: String
        fileprivate(set) var pages: [Tab.ID]
        weak var browser: Browser?
        /// The space it worked in last: its row is there.
        let space: UUID?
        /// What it did (AgentSummary), and whether that is open.
        fileprivate(set) var summary: AgentSummary
        fileprivate(set) var summaryOpen = false

        init(client: String, name: String, pages: [Tab.ID], browser: Browser, space: UUID?, summary: AgentSummary) {
            self.client = client
            self.name = name
            self.pages = pages
            self.browser = browser
            self.space = space
            self.summary = summary
        }

        /// Its pages still open, in the order it opened them.
        var left: [Tab] {
            guard let browser else { return [] }
            return pages.compactMap { id in browser.agentPages.first { $0.id == id } }
        }

        /// Those of them its row lists in the space on screen.
        var leftHere: [Tab] { browser?.agentPagesHere(left, home: space) ?? [] }

        /// That space, if it isn't the one on screen and left no page here.
        var elsewhere: Space? {
            guard let browser, browser.agentSpaces.count > 1, leftHere.isEmpty else { return nil }
            return browser.agentSpaces.first { $0.id == space && $0.id != browser.washSpace.id }
        }

        /// "Claude Code is done · 2 pages".
        var line: String {
            let count = leftHere.count
            return "\(name) is done" + (count == 0 ? "" : count == 1 ? " · 1 page" : " · \(count) pages")
        }
    }

    /// Every agent done, oldest first: as many in a window as are done there.
    @Published private(set) var all: [Done] = []

    /// At most this many in a window: the oldest with nothing left goes.
    static let most = 3

    /// An agent gone: Done in its window, if it did anything or left a
    /// page; stopped by you, only if it left a page.
    func finished(client: String, name: String? = nil, pages: [Tab], in browser: Browser, space: UUID? = nil, summary: AgentSummary, stopped: Bool = false) {
        all.removeAll { $0.browser == nil }
        guard !pages.isEmpty || (!summary.isEmpty && !stopped) else { return }
        let client = client.isEmpty ? "Agent" : client
        all.append(Done(client: client, name: name ?? client, pages: pages.map(\.id), browser: browser, space: space, summary: summary))
        var here = dones(in: browser)
        while here.count > Self.most, let quiet = here.first(where: { $0.left.isEmpty }) ?? here.first {
            if quiet.left.isEmpty { all.removeAll { $0 === quiet } } else { close(quiet) }
            here = dones(in: browser)
        }
    }

    /// The agents done in a window, oldest first.
    func dones(in browser: Browser) -> [Done] { all.filter { $0.browser === browser } }

    /// The newest done there, for the bench.
    func done(in browser: Browser) -> Done? { dones(in: browser).last }

    /// Another agent here: every Done with nothing left goes.
    func arrived(in browser: Browser) {
        all.removeAll { $0.browser === browser && $0.left.isEmpty }
    }

    /// A page `client` left in a window signed in as you, still on `url`
    /// but for its fragment, with its Done: the one left last. Never one you
    /// are looking at in the stage, or have taken over.
    func left(by client: String, on url: URL, in browser: Browser, space: UUID? = nil) -> (done: Done, tab: Tab)? {
        let name = client.isEmpty ? "Agent" : client
        for done in dones(in: browser).reversed() where done.client == name {
            let free = done.left.last { tab in
                AgentRules.samePage(tab.pageAddress, url) && (space == nil || (tab.agentSpace ?? space) == space)
                    && AgentLab.shared.hosted !== tab && !AgentWatch.shared.shown(tab.id)
            }
            if let free { return (done, free) }
        }
        return nil
    }

    /// One of its pages its agent, back, works in again (open_tab with
    /// live on the address it was left on): no longer left. A Done with
    /// nothing left goes, as when any agent arrives.
    func takeBack(_ tab: Tab, from done: Done) {
        done.pages.removeAll { $0 == tab.id }
        if done.left.isEmpty { all.removeAll { $0 === done } } else { objectWillChange.send() }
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
            ["client": done.client, "name": done.name, "left": done.left.map { Bench.short($0) }, "line": done.line,
             "asleep": done.left.filter(\.asleep).map { Bench.short($0) },
             "summary": done.summary.text(client: done.name, left: done.left.count),
             "sentence": done.summary.sentence(left: done.left.count), "summaryOpen": done.summaryOpen]
        }
    }
}

/// Every agent done in the window, where its row with Stop was: the
/// column's quiet row with its pages under it, a check mark in a column of
/// icons, or a small pill in the strip. Each opens what it did, and each
/// can be put away.
struct AgentDoneStatus: View {
    @ObservedObject var browser: Browser
    let style: AgentStatus.Style
    @ObservedObject private var done = AgentDone.shared

    /// Shown in the window: any agent done there.
    static func shown(in browser: Browser) -> Bool { !AgentDone.shared.dones(in: browser).isEmpty }

    var body: some View {
        let dones = done.dones(in: browser)
        if !dones.isEmpty {
            let faces = ForEach(dones) { AgentDoneFace(done: $0, browser: browser, style: style) }
            if style == .door {
                HStack(spacing: 2) { faces }
            } else {
                VStack(spacing: style == .row ? 4 : 2) { faces }
            }
        }
    }

    /// One row's height in the column: the column's row.
    static func cardHeight(row: CGFloat) -> CGFloat { row }

    /// Every Done's in the column, each with its pages' rows and the gap
    /// above the next.
    @MainActor
    static func height(in browser: Browser, row: CGFloat, gap: CGFloat = 4) -> CGFloat {
        AgentDone.shared.dones(in: browser).reduce(0) { sum, each in
            if each.elsewhere != nil { return sum + AgentStatus.tabRow + gap }
            let pages = each.leftHere.count
            return sum + cardHeight(row: row) + (pages > 0 ? CGFloat(pages) * AgentStatus.tabRow + AgentStatus.foot : 0) + gap
        } - (AgentDone.shared.dones(in: browser).isEmpty ? 0 : gap)
    }
}

private struct AgentDoneFace: View {
    let done: AgentDone.Done
    @ObservedObject var browser: Browser
    let style: AgentStatus.Style
    @ObservedObject private var dones = AgentDone.shared
    @Environment(\.greys) private var greys
    @State private var hovering = false

    var body: some View {
        if let space = done.elsewhere {
            AgentElsewhere(name: done.name, space: space, state: .done, style: style) { [browser] in browser.goToSpace(space.id) }
        } else {
            here
        }
    }

    private var here: some View {
        Group {
            switch style {
            case .icon: icon
            case .row: row
            case .door: pill
            }
        }
        .popover(isPresented: Binding(get: { done.summaryOpen }, set: { dones.showSummary($0, for: done) }),
                 arrowEdge: style == .door ? .bottom : browser.prefs.sidePosition == .right ? .leading : .trailing) {
            AgentSummaryPanel(done: done, pages: style != .row)
                .frame(width: 340)
        }
    }

    private var open: () -> Void { { dones.showSummary(!done.summaryOpen, for: done) } }

    /// × with what it does: closes its pages, or puts it away.
    private var cross: some View {
        let pages = done.left.count
        let tip = pages == 0 ? "Dismiss" : pages == 1 ? "Close its page" : "Close its \(pages) pages"
        return IconButton("xmark", label: tip, glyph: 8, weight: .semibold, size: 15, hit: 22, round: true,
                          wash: Palette.fill, tip: tip) { dones.close(done) }
    }

    private var check: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(Palette.muted)
            .accessibilityHidden(true)
    }

    /// The column's: a check, "Claude Code is done", × under the pointer;
    /// a click on it opens what it did. Its pages under it.
    private var row: some View {
        let pages = done.leftHere
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button(action: open) {
                    HStack(spacing: 8) {
                        check.frame(width: AgentPageRow.icon)
                        Text(done.line)
                            .font(.system(size: browser.prefs.sideTitle))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .foregroundStyle(hovering || done.summaryOpen ? Palette.ink : Palette.muted)
                        Spacer(minLength: 0)
                    }
                    .frame(height: browser.layout.sideRow)
                    .contentShape(Rectangle())
                }
                .buttonStyle(Gives(to: 0.98))
                .focusable(false)
                .help("What \(done.name) did")
                if hovering { cross.transition(.opacity) }
            }
            .padding(.leading, 10)
            .padding(.trailing, 6)
            if !pages.isEmpty {
                VStack(spacing: 0) {
                    ForEach(pages) { tab in
                        AgentPageRow(tab: tab, client: done.name, need: nil) { [browser] in
                            AgentLab.shared.watch(tab, client: done.name, in: browser)
                        }
                    }
                }
                .padding(.bottom, AgentStatus.foot)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .hovers($hovering)
        .animation(Motion.quick, value: hovering)
        .contextMenu {
            Button("What It Did") { dones.showSummary(true, for: done) }
            Button(done.left.isEmpty ? "Dismiss" : "Close Its Pages") { dones.close(done) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(done.line)
    }

    /// The strip's: a check and the name, opening what it did, with its
    /// pages and ×.
    private var pill: some View {
        Button(action: open) {
            HStack(spacing: 5) {
                check
                Text(done.name)
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 140, alignment: .leading)
                    .foregroundStyle(hovering || done.summaryOpen ? Palette.ink : Palette.muted)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(hovering || done.summaryOpen ? greys.hover : .clear))
            .contentShape(Capsule())
            .fixedSize()
        }
        .buttonStyle(Gives(to: 0.95))
        .focusable(false)
        .hovers($hovering)
        .help("\(done.line). Click for what it did.")
        .accessibilityLabel(done.line)
        .accessibilityHint("Shows what it did")
    }

    /// In a column of icons: a check, opening what it did, with its pages
    /// and ×.
    private var icon: some View {
        IconButton("checkmark.circle", label: done.line, glyph: 13, weight: .regular, size: 28, hit: 28,
                   wash: greys.hover, on: done.summaryOpen, tip: "\(done.line). Click for what it did.", action: open)
    }
}
